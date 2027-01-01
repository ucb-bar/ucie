// Models software that uses the mailbox over the register bus. It serves the
// sequences that drive the mailbox pins for an Adapter without registers. An
// item is done once software has read the result
class software_mailbox_driver extends uvm_driver #(mailbox_access);
  typedef bit [register_bus_types_pkg::DATA_BITS-1:0] word_t;

  uvm_sequencer #(register_bus_item) bus_sequencer;
  link_register_model model;

  // Shows the link reset by software, which clears the registers
  virtual adapter_register_if adapter_register_vif;
  local int unsigned resets_seen;

  `uvm_component_utils(software_mailbox_driver)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      forever @(adapter_register_vif.monitor_cb) if (is_in_reset()) resets_seen++;
    join_none
    forever begin
      seq_item_port.get_next_item(req);
      perform(req);
      seq_item_port.item_done();
    end
  endtask

  local task perform(mailbox_access access);
    word_t word = 1 << MAILBOX_TRIGGER;
    repeat (access.gap) @(adapter_register_vif.monitor_cb);
    trigger(access);

    // Checkers report an access that never ends
    do access_register(0, model.mailbox_control, word);
    while (word[MAILBOX_TRIGGER]);
    access_register(0, model.mailbox_data_low, word);
    access.result.data[0 +: link_register::WORD_BITS] = word;
    access_register(0, model.mailbox_data_high, word);
    access.result.data[link_register::WORD_BITS +: link_register::WORD_BITS] =
        word;
    access_register(0, model.header_log_1_low, word);
    access_register(0, model.header_log_1_high, word);
  endtask

  // Link reset in the meantime removes the request from the registers
  local task trigger(mailbox_access access);
    word_t word = 1 << MAILBOX_TRIGGER;
    int unsigned resets;
    do begin
      while (is_in_reset()) @(adapter_register_vif.monitor_cb);
      resets = resets_seen;
      write_request(access);
    end while (resets != resets_seen || is_in_reset());
    access_register(1, model.mailbox_control, word);
  endtask

  local function bit is_in_reset();
    return adapter_register_vif.monitor_cb.settings.link_reset !== 0 ||
           adapter_register_vif.monitor_cb.reset !== 0;
  endfunction

  local task write_request(mailbox_access access);
    bit [2 * link_register::WORD_BITS-1:0] index =
        access.address << MAILBOX_ADDRESS_LSB |
        access.byte_enable << MAILBOX_BYTE_ENABLE_LSB | access.opcode;
    word_t words[4];
    words[0] = index;
    words[1] = index >> link_register::WORD_BITS;
    words[2] = access.data;
    words[3] = access.data >> link_register::WORD_BITS;
    access_register(1, model.mailbox_index_low, words[0]);
    access_register(1, model.mailbox_index_high, words[1]);
    access_register(1, model.mailbox_data_low, words[2]);
    access_register(1, model.mailbox_data_high, words[3]);
  endtask

  local task access_register(bit is_write, link_register register,
                             ref word_t word);
    register_access_sequence access =
        register_access_sequence::type_id::create("access");
    access.is_write = is_write;
    access.address = register.get_address();
    access.data = word;
    access.start(bus_sequencer);
    word = access.data;
  endtask
endclass

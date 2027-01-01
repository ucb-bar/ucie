// Base class of the sequences that use the registers over the bus of software
// and from the remote
virtual class register_base_sequence extends adapter_base_sequence;
  typedef bit [register_bus_types_pkg::DATA_BITS-1:0] word_t;

  // Far beyond any timeout that software sets here
  localparam realtime PATIENCE = 100us;
  localparam int unsigned LOOKS_AT_DATA_PERCENT = 20;
  localparam int unsigned BROKEN_PERCENT = 10;
  localparam int unsigned ALL_ERRORS = 'h3F;
  localparam int unsigned MASKED_PERCENT = 40;

  // Timer of the Adapter starts and ends a few clocks away from the bus
  // access
  localparam int unsigned CLOCKS_AROUND = 6;

  localparam int unsigned CONTROLLER_RESET_LEAST = 4;
  localparam int unsigned CONTROLLER_RESET_MOST = 20;

  protected event triggered;
  protected bit   mailbox_is_stuck;

  uvm_sequencer #(register_bus_item) bus;
  link_register_model model;

  // Set by the test if it waits for the timeout of an access
  int unsigned timeout_cycles;

  function new(string name = "");
    super.new(name);
  endfunction

  protected task access(bit is_write, bit [ADDRESS_BITS-1:0] address,
                        ref word_t data,
                        input bit [BYTES-1:0] byte_enable = '1);
    register_access_sequence item =
        register_access_sequence::type_id::create("item");
    item.is_write = is_write;
    item.address = address;
    item.data = data;
    item.byte_enable = byte_enable;
    item.start(bus, this);
    data = item.data;
  endtask

  // Chooses the errors that reach the Protocol Layer, and their severity
  protected task choose_escalation();
    word_t severity = $urandom_range(ALL_ERRORS);
    write_choices(severity, random_mask(), random_mask());
    choose_reports();
  endtask

  // Protocol Layer may report each kind of error or not. Link Status shows
  // an error in both cases
  local task choose_reports();
    word_t reports = $urandom() & SETTING_BITS[SettingWordReport];
    access(1, model.notification_control.get_address(), reports);
  endtask

  protected task mask_all_errors();
    write_choices(ALL_ERRORS, ALL_ERRORS, ALL_ERRORS);
  endtask

  local task write_choices(word_t severity, word_t uncorrectable,
                           word_t correctable);
    access(1, model.uncorrectable_severity.get_address(), severity);
    access(1, model.uncorrectable_mask.get_address(), uncorrectable);
    access(1, model.correctable_mask.get_address(), correctable);
  endtask

  local function word_t random_mask();
    for (int unsigned i = 0; ALL_ERRORS >> i != 0; i++)
      random_mask[i] = happens(MASKED_PERCENT);
  endfunction

  protected task write_over(sideband_sequencer side, link_register register,
                            bit [BYTES-1:0] enables, bit is_long = 0);
    write_address(side, register.get_address(), enables, is_long);
  endtask

  protected task write_address(sideband_sequencer side,
                               bit [ADDRESS_BITS-1:0] address,
                               bit [BYTES-1:0] enables, bit is_long = 0);
    byte_write_sequence item =
        byte_write_sequence::type_id::create("item");
    if (!item.randomize()) `uvm_fatal("randomize", "write of some bytes")
    item.model = model;
    item.address = address;
    item.enables = enables;
    item.is_long = is_long;
    item.start(side, this);
  endtask

  protected task access_from_remote(int unsigned accesses, bit only_reads);
    access_over(p_sequencer.remote_sequencer, accesses, only_reads);
  endtask

  // In a test that permits it some of the requests are illegal
  protected task access_over(sideband_sequencer side, int unsigned accesses,
                             bit only_reads);
    known_register_sequence traffic =
        known_register_sequence::type_id::create("traffic");
    if (!traffic.randomize() with {accesses == local::accesses;})
      `uvm_fatal("randomize", "register accesses")
    traffic.only_reads = only_reads;
    traffic.model = model;
    if (side.cfg.error_injection_enabled)
      traffic.broken_percent = BROKEN_PERCENT;
    traffic.start(side, this);
  endtask

  // For a sequence that acts between the last write and the trigger
  protected virtual task act_before_trigger();
  endtask

  // One access with a random request, from the first write to the last read.
  // Without a result software gives up, and the checker reports it
  protected task use_mailbox(bit only_known_blocks = 0,
                             bit only_good_requests = 0);
    mailbox_access wanted = mailbox_access::type_id::create("wanted");
    word_t word;
    realtime triggered_at;
    if (!wanted.randomize() with {
          only_known_blocks -> address[23:20] == 0;
          only_good_requests -> flaw == MailboxFlawNone;
        }) `uvm_fatal("randomize", "mailbox access")
    write_request(wanted);
    act_before_trigger();
    word = 1 << MAILBOX_TRIGGER;
    access(1, model.mailbox_control.get_address(), word);
    ->triggered;
    triggered_at = $realtime;
    do begin
      if ($realtime - triggered_at > PATIENCE) begin
        mailbox_is_stuck = 1;
        return;
      end

      // Data may only change with the result
      if (happens(LOOKS_AT_DATA_PERCENT)) look_at_data();
      access(0, model.mailbox_control.get_address(), word);
    end while (word[MAILBOX_TRIGGER]);
    read_result();

    // Software may clear the status or leave it for the next access
    if ($urandom_range(1)) return;
    word &= ~word_t'(1 << MAILBOX_TRIGGER);
    access(1, model.mailbox_control.get_address(), word);
  endtask

  local task look_at_data();
    word_t word;
    access(0, $urandom_range(1) ? model.mailbox_data_low.get_address()
                                : model.mailbox_data_high.get_address(), word);
  endtask

  // Registers keep their values, so the checkers expect the values from
  // before the reset
  protected task reset_controller(string what_is_open);
    situation_log::note({"controller_reset_with_", what_is_open});
    clock_reset_vif.apply_controller_reset(
        $urandom_range(CONTROLLER_RESET_MOST, CONTROLLER_RESET_LEAST));
    wait_clocks(CONTROLLER_RESET_MOST);
  endtask

  protected function void expect_reset_with(string what_is_open);
    situation_log::expect_one({"controller_reset_with_", what_is_open});
  endfunction

  local task write_request(mailbox_access wanted);
    bit [2 * link_register::WORD_BITS-1:0] index;
    link_register registers[$] = '{
        model.mailbox_index_low, model.mailbox_index_high,
        model.mailbox_data_low, model.mailbox_data_high};
    index = wanted.address << MAILBOX_ADDRESS_LSB |
            wanted.byte_enable << MAILBOX_BYTE_ENABLE_LSB | wanted.opcode;
    registers.shuffle();
    foreach (registers[i]) begin
      word_t word = wanted.data[link_register::WORD_BITS +:
                                link_register::WORD_BITS];
      if (registers[i] == model.mailbox_index_low) word = index;
      if (registers[i] == model.mailbox_index_high)
        word = index >> link_register::WORD_BITS;
      if (registers[i] == model.mailbox_data_low) word = wanted.data;
      access(1, registers[i].get_address(), word);
    end
  endtask

  local task read_result();
    link_register registers[$] = '{
        model.mailbox_data_low, model.mailbox_data_high,
        model.header_log_1_low, model.header_log_1_high};
    registers.shuffle();
    foreach (registers[i]) begin
      word_t word;
      access(0, registers[i].get_address(), word);
    end
  endtask
endclass

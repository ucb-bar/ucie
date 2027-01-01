// Detects the mailbox accesses of software on the register bus, and reports
// them like the monitor of the mailbox pins
class mailbox_register_monitor extends uvm_component;
  typedef bit [link_register::WORD_BITS-1:0] word_t;
  typedef bit [2 * link_register::WORD_BITS-1:0] long_word_t;

  uvm_analysis_imp_bus_request #(register_bus_item, mailbox_register_monitor)
      bus_request_imp;
  uvm_analysis_imp_bus #(register_bus_item, mailbox_register_monitor) bus_imp;
  uvm_analysis_imp_order #(mailbox_access, mailbox_register_monitor) order_imp;
  uvm_analysis_port #(mailbox_access) started_port;
  uvm_analysis_port #(mailbox_access) finished_port;

  // Has the index and the data as software wrote them
  link_register_model model;
  register_value_checker value_checker;

  local mailbox_access open;
  local bit is_done;

  // Registers that software still has to read before the result is complete
  local bit is_unread[link_register];

  `uvm_component_utils(mailbox_register_monitor)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    bus_request_imp = new("bus_request_imp", this);
    bus_imp = new("bus_imp", this);
    order_imp = new("order_imp", this);
    started_port = new("started_port", this);
    finished_port = new("finished_port", this);
  endfunction

  // Trigger only counts once the previous access has ended
  virtual function void write_bus_request(register_bus_item item);
    if (open != null || !item.is_write || !item.byte_enable[0] ||
        !item.data[MAILBOX_TRIGGER] ||
        item.address != model.mailbox_control.get_address()) return;
    open = mailbox_access::type_id::create("open");
    fill(open, two_words(model.mailbox_index_high, model.mailbox_index_low),
         two_words(model.mailbox_data_high, model.mailbox_data_low));
    note_other_writer();
    open.is_at_registers = 1;
    is_done = 0;
    is_unread.delete();
    is_unread[model.mailbox_data_low] = 1;
    is_unread[model.mailbox_data_high] = 1;
    is_unread[model.header_log_1_low] = 1;
    is_unread[model.header_log_1_high] = 1;
    open.offered_at = $realtime;
    `uvm_info("request", open.convert2string(), UVM_HIGH)
    started_port.write(open);
  endfunction

  // Failed access doesn't change the data, but the remote may
  local function void note_others_data();
    if (value_checker.is_written_by_others(model.mailbox_data_low,
                                           open.offered_at) ||
        value_checker.is_written_by_others(model.mailbox_data_high,
                                           open.offered_at))
      open.data_was_written = 1;
    value_checker.get_data_writes(open.offered_at, open.later_writes);
  endfunction

  local function void fill(mailbox_access access, long_word_t index,
                           long_word_t data);
    access.opcode = sideband_opcode_e'(index);
    access.byte_enable = index >> MAILBOX_BYTE_ENABLE_LSB;
    access.address = index >> MAILBOX_ADDRESS_LSB;
    access.data = data;
  endfunction

  // Remote can write these registers too, and it is unknown which of two
  // writes at the same time is the last. The order may differ from register to
  // register
  local function void note_other_writer();
    link_register registers[4] = '{
        model.mailbox_index_low, model.mailbox_index_high,
        model.mailbox_data_low, model.mailbox_data_high};
    word_t known[4];
    word_t others[4];
    foreach (registers[i]) begin
      known[i] = registers[i].get_mirrored_value();
      others[i] = value_checker.get_other_value(registers[i]);
    end
    if (others == known) return;
    situation_log::note("mailbox_written_by_two");
    for (bit [4:0] choice = 1; !choice[4]; choice++) begin
      mailbox_access order = mailbox_access::type_id::create("order");
      word_t words[4];
      foreach (words[i]) words[i] = choice[i] ? others[i] : known[i];
      fill(order, {words[1], words[0]}, {words[3], words[2]});
      open.other_orders.push_back(order);
    end
  endfunction

  // Request shows which write was the last, unless it fits both
  virtual function void write_order(mailbox_access access);
    long_word_t index = index_of(access);
    bit [1:0] is_open;
    foreach (access.other_orders[i]) begin
      long_word_t other = index_of(access.other_orders[i]);
      foreach (is_open[j])
        is_open[j] |= other[j * link_register::WORD_BITS +:
                            link_register::WORD_BITS] !=
                      index[j * link_register::WORD_BITS +:
                            link_register::WORD_BITS];
    end
    situation_log::note("order_of_two_writes_sent");
    if (!is_open[0])
      value_checker.settle(model.mailbox_index_low, index, access.offered_at);
    if (!is_open[1])
      value_checker.settle(model.mailbox_index_high,
                           index >> link_register::WORD_BITS,
                           access.offered_at);
  endfunction

  local function long_word_t index_of(mailbox_access access);
    return access.address << MAILBOX_ADDRESS_LSB |
           access.byte_enable << MAILBOX_BYTE_ENABLE_LSB | access.opcode;
  endfunction

  local function long_word_t two_words(link_register high, link_register low);
    return high.get_mirrored_value() << link_register::WORD_BITS |
           low.get_mirrored_value();
  endfunction

  local function bit holds_data(link_register register);
    return register == model.mailbox_data_low ||
           register == model.mailbox_data_high;
  endfunction

  local function void note_data(link_register register,
                                register_bus_item item);
    long_word_t seen = open.data;
    if (item.is_write) open.data_was_written = 1;
    if (item.is_write || item.is_denied !== 0) return;
    if (register == model.mailbox_data_low)
      seen[0 +: link_register::WORD_BITS] = item.data;
    else seen[link_register::WORD_BITS +: link_register::WORD_BITS] = item.data;
    open.data_seen.push_back(seen);
  endfunction

  virtual function void write_bus(register_bus_item item);
    link_register register = model.find(item.address);
    if (open != null && register != null && holds_data(register))
      note_data(register, item);
    if (item.is_write || item.is_denied !== 0 || register == null ||
        open == null) return;
    if (register == model.mailbox_control && !is_done) begin
      is_done = !item.data[MAILBOX_TRIGGER];
      if (!is_done) open.last_seen_open = item.start_time;
      open.result.status = item.data >> MAILBOX_STATUS_LSB;
      open.ended_at = item.start_time;
      open.shown_at = $realtime;
    end
    if (!is_done) return;
    if (register == model.mailbox_data_low) open.read_at[0] = item.start_time;
    if (register == model.mailbox_data_high) open.read_at[1] = item.start_time;
    note_result(register, item.data);
  endfunction

  local function void note_result(link_register register,
                                  bit [link_register::WORD_BITS-1:0] data);
    if (register == model.mailbox_data_low)
      open.result.data[0 +: link_register::WORD_BITS] = data;
    if (register == model.mailbox_data_high)
      open.result.data[link_register::WORD_BITS +:
                       link_register::WORD_BITS] = data;
    if (register == model.header_log_1_low)
      open.result.header[0 +: link_register::WORD_BITS] = data;
    if (register == model.header_log_1_high)
      open.result.header[link_register::WORD_BITS +:
                         link_register::WORD_BITS] = data;
    is_unread.delete(register);
    if (is_unread.size() != 0) return;

    // Without a completion the log may still show an older access
    open.result.has_header = open.result.status != MailboxStatusSuccess;
    note_others_data();
    `uvm_info("result", open.result_text(), UVM_HIGH)
    finished_port.write(open);
    open = null;
  endfunction
endclass

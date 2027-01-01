typedef enum int {
  InterruptLinkEventCorrect,
  InterruptLinkErrorCorrect,
  InterruptTrainingCorrect,
  InterruptWordErrorCorrect
} interrupt_rule_e;

// Compares each interrupt with what software reads. The interrupt has to be
// high while a reason is present and enabled, and at no other time. The enables
// of a register are known from its last read until the next write to it
class interrupt_checker extends adapter_checker #(interrupt_rule_e);
  typedef bit [link_register::WORD_BITS-1:0] word_t;

  // Limit of the testbench for a register change to reach the pin
  localparam int unsigned SETTLE_CLOCKS = 8;

  uvm_analysis_imp_bus #(register_bus_item, interrupt_checker) bus_imp;
  uvm_analysis_imp_protocol #(sideband_packet, interrupt_checker) protocol_imp;
  link_register_model model;
  virtual interrupt_if interrupt_vif;

  local word_t   enables[bit [ADDRESS_BITS-1:0]];
  local realtime changed_at[INTERRUPTS];
  local logic [INTERRUPTS-1:0] past_level;

  // `has_read_no_event` means that software had read no event before a reset of
  // the controller. `reset_events` counts how often it then read one with its
  // interrupt
  local bit has_read_no_event;
  local bit awaits_reset_event;
  int unsigned reset_events;

  covergroup reasons with function sample(int unsigned reason, bit is_there,
                                          bit is_enabled);
    option.per_instance = 1;
    option.comment = "IRQ-REG-01 and 02, reasons";
    each: coverpoint reason { bins reasons[] = {[0:LINK_REASONS+1]}; }
    there: coverpoint is_there;
    enabled: coverpoint is_enabled;
    both: cross each, there, enabled;
  endgroup

  `uvm_component_utils(interrupt_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    bus_imp = new("bus_imp", this);
    protocol_imp = new("protocol_imp", this);
    reasons = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual interrupt_if)::get(this, "", "interrupts",
                                                   interrupt_vif))
      `uvm_fatal("no_interface", "no interrupt_if named interrupts")
  endfunction

  virtual function string rule_name(interrupt_rule_e rule);
    return rule.name();
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      super.run_phase(phase);
      forever begin
        @(interrupt_vif.level);
        foreach (changed_at[i])
          if (interrupt_vif.level[i] !== past_level[i]) changed_at[i] = $realtime;
        past_level = interrupt_vif.level;
      end
    join
  endtask

  // Enables keep their value through a reset of the controller
  virtual function void restart();
    if (!link.registers_survived) enables.delete();
    if (!link.registers_survived) awaits_reset_event = 0;
    else if (has_read_no_event) awaits_reset_event = 1;
  endfunction

  // Enables of the spec aren't sticky, and "Default is 0". Those of the
  // vendor registers are sticky
  virtual function void note_register_event(adapter_register_event item);
    if (item.settings.link_reset != item.past_settings.link_reset)
      enables[model.notification_control.get_address()] = 0;
  endfunction

  virtual function void note_message(sideband_packet packet);
    if (packet.direction == SidebandDirectionFromRemote) note_write(packet);
  endfunction

  virtual function void write_protocol(sideband_packet packet);
    note_write(packet);
  endfunction

  // Enables are read again after a write to any register
  local function void note_write(sideband_packet packet);
    if (is_register_request(packet.opcode) &&
        !is_register_read(packet.opcode)) enables.delete();
    if (is_completion(packet.opcode)) enables.delete();
  endfunction

  virtual function void write_bus(register_bus_item item);
    if (item.is_denied !== 0) return;
    if (item.is_write) begin
      enables.delete(item.address);
      return;
    end
    if (item.address == model.link_status.get_address())
      judge_link_status(item);
    else if (item.address == SHOWN_WORDS[ShownWordResultHigh])
      judge_one(item, InterruptTrainingCorrect, InterruptTraining,
                item.data[RESULT_WAITS], TRAIN_MODE);
    else if (item.address == ERROR_LOG)
      judge_one(item, InterruptWordErrorCorrect, InterruptWordError,
                item.data[0], ERROR_MASK);
    else if (item.address inside {model.notification_control.get_address(),
                                  TRAIN_MODE, ERROR_MASK})
      enables[item.address] = item.data;
  endfunction

  local function void judge_link_status(register_bus_item item);
    bit [ADDRESS_BITS-1:0] address = model.notification_control.get_address();
    bit is_event;
    bit is_error;
    if (!enables.exists(address)) return;
    foreach (REASON_BITS[i]) begin
      bit is_there = item.data[REASON_BITS[i]];
      bit is_enabled = enables[address][ENABLE_BITS[i]];
      reasons.sample(i, is_there, is_enabled);
      if (i < FIRST_ERROR_REASON) is_event |= is_there && is_enabled;
      else is_error |= is_there && is_enabled;
    end
    if (awaits_reset_event && is_event && is_link_down(link.rdi))
      reset_events++;
    awaits_reset_event = 0;
    has_read_no_event = !is_event;
    judge(item, InterruptLinkEventCorrect, InterruptLinkEvent, is_event,
          enables[address]);
    judge(item, InterruptLinkErrorCorrect, InterruptLinkError, is_error,
          enables[address]);
  endfunction

  // Mask of the word error disables the interrupt when it is set
  local function void judge_one(register_bus_item item, interrupt_rule_e rule,
                                interrupt_e index, bit is_there,
                                bit [ADDRESS_BITS-1:0] address);
    bit is_enabled;
    if (!enables.exists(address)) return;
    is_enabled = address == ERROR_MASK
        ? !enables[address][0] : enables[address][TRAINING_INTERRUPT_ENABLE];
    reasons.sample(index == InterruptTraining ? LINK_REASONS
                                               : LINK_REASONS + 1,
                   is_there, is_enabled);
    judge(item, rule, index, is_there && is_enabled, enables[address]);
  endfunction

  // Shortly after a change either level is correct
  protected virtual function void judge(register_bus_item item,
                                        interrupt_rule_e rule,
                                        interrupt_e index, bit expected,
                                        word_t enable);
    bit is_changing = changed_at[index] != 0 &&
                      changed_at[index] >= item.start_time -
                                           SETTLE_CLOCKS * cfg.clock_period;
    `AGENT_CHECK_RULE(rule, is_changing || seen_level(index) === expected,
                ("expected %0d with 0x%0h reading 0x%0h and 0x%0h enabled, %s",
                 expected, item.address, item.data, enable,
                 $sformatf("actual 0b%0b", seen_level(index))))
  endfunction

  protected virtual function logic seen_level(interrupt_e index);
    return interrupt_vif.level[index];
  endfunction
endclass

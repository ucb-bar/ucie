typedef enum int {
  CapabilityLogShowsSentCapability,
  CapabilityLogHasCause
} capability_log_rule_e;

// Checks the logs of the parameter exchange. "Hardware updates the bits
// corresponding to the data bits it sent", and software clears them with a 1
class capability_log_checker extends adapter_checker #(capability_log_rule_e);
  typedef struct {
    bit [link_register::WORD_BITS-1:0] logged;
    bit [link_register::WORD_BITS-1:0] known;
    realtime                           changed_at;
    int unsigned                       changes;
  } capability_log_s;

  uvm_analysis_imp_bus #(register_bus_item, capability_log_checker) bus_imp;
  link_register_model model;

  protected capability_log_s logs[link_register];

  // Link reset by software, and the last message that may be logged
  local bit is_held;
  local realtime message_at = -1s;

  `uvm_component_utils(capability_log_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    bus_imp = new("bus_imp", this);
  endfunction

  virtual function string rule_name(capability_log_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    if (link.registers_survived) return;
    start_over(model.advertised_adapter_low);
    start_over(model.advertised_adapter_high);
    start_over(model.finalized_adapter_low);
    start_over(model.finalized_adapter_high);
  endfunction

  local function void start_over(link_register register);
    logs[register].logged = '0;
    logs[register].known = '1;
    note_change(register);
  endfunction

  local function void note_change(link_register register);
    logs[register].changed_at = $realtime;
    logs[register].changes++;
  endfunction

  // Logs aren't sticky, so the link reset by software holds them at 0. A
  // message in the clocks before its end may be logged after it
  virtual function void note_register_event(adapter_register_event item);
    realtime race_time =
        adapter_env_config::RESET_RACE_CLOCKS * cfg.clock_period;
    is_held = item.settings.link_reset;
    if (is_held == item.past_settings.link_reset) return;
    foreach (logs[register]) begin
      start_over(register);
      if (!is_held && message_at + race_time > $realtime)
        logs[register].known = '0;
    end
  endfunction

  // Final message of a Downstream Port is logged, and Raw Format has no
  // such message. If the remote sends one anyway, it may be logged or not
  virtual function void note_message(sideband_packet packet);
    if (packet.message inside {SidebandMsgAdvCapAdapter, SidebandMsgFinCapAdapter})
      message_at = $realtime;
    if (is_held) return;
    if (packet.message == SidebandMsgAdvCapAdapter && packet.direction == SidebandDirectionToRemote)
    begin
      note_sent(model.advertised_adapter_low, packet.data[31:0]);
      note_sent(model.advertised_adapter_high, packet.data[63:32]);
    end
    if (packet.message == SidebandMsgFinCapAdapter) begin
      logs[model.finalized_adapter_low].known = '0;
      logs[model.finalized_adapter_high].known = '0;
    end
  endfunction

  local function void note_sent(link_register register,
                                bit [link_register::WORD_BITS-1:0] data);
    logs[register].logged |= data;
    logs[register].known |= data;
    note_change(register);
  endfunction

  virtual function void write_bus(register_bus_item item);
    link_register register = model.find(item.address);
    if (register == null || item.is_denied !== 0 || !logs.exists(register))
      return;
    if (item.is_write) follow_clear(register, item);
    else if (is_settled(register, item)) judge(register, item);
  endfunction

  // If a message and a write coincide, either may take effect last
  local function void follow_clear(link_register register,
                                   register_bus_item item);
    bit [link_register::WORD_BITS-1:0] cleared = item.data;
    foreach (item.byte_enable[i])
      if (!item.byte_enable[i])
        cleared[i * link_register::BYTE_BITS +: link_register::BYTE_BITS] = '0;
    if (is_settled(register, item)) logs[register].logged &= ~cleared;
    else logs[register].known &= ~cleared;
    note_change(register);
  endfunction

  protected function bit is_settled(link_register register,
                                    register_bus_item item);
    return item.start_time - logs[register].changed_at > cfg.reaction_time();
  endfunction

  // Register may show a message shortly before it is on the pins, so a bit
  // that should be 0 is checked later
  local function void judge(link_register register, register_bus_item item);
    capability_log_s expected = logs[register];
    bit [link_register::WORD_BITS-1:0] set = expected.logged & expected.known;
    if (set != 0)
      `AGENT_CHECK_RULE(CapabilityLogShowsSentCapability, (item.data & set) === set,
                  ("expected 0x%0h in %s, actual 0x%0h", set,
                   register.get_name(), item.data))
    fork
      begin
        #(cfg.reaction_time());
        if (logs[register].changes == expected.changes)
          `AGENT_CHECK_RULE(CapabilityLogHasCause,
                      (item.data & expected.known & ~set) === '0,
                      ("expected only 0x%0h in %s, actual 0x%0h", set,
                       register.get_name(), item.data))
      end
    join_none
  endfunction
endclass

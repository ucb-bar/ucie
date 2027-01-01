typedef enum int {
  TrainerFlagShown,
  TrainerFlagNotShownWithoutCause
} trainer_flag_rule_e;

// Checks the two flags that report a refused job and a lost result to software.
// Each stays set through every reset except the chip reset, until software
// clears it
class trainer_flag_checker extends adapter_checker #(trainer_flag_rule_e);
  // Limit of the testbench for a report of the PHY to show in a register
  localparam int unsigned FLAG_CLOCKS = 8;
  localparam int unsigned FLAGS = 2;
  localparam int unsigned FLAG_BITS[FLAGS] = '{3, 4};
  localparam int unsigned CLEAR_FLAGS = 3;

  typedef enum int {FlagIsClear, FlagIsSet, FlagIsOpen} flag_e;

  uvm_analysis_imp_bus #(register_bus_item, trainer_flag_checker) bus_imp;
  virtual phy_report_if phy_report_vif;

  local flag_e   flags[FLAGS];
  local realtime changed_at;
  local bit      in_link_reset;

  covergroup flags_read with function sample(int unsigned index, bit is_set,
                                             bit in_link_reset);
    option.per_instance = 1;
    option.comment = "flags of the software training";
    which: coverpoint index { bins each[] = {[0:FLAGS - 1]}; }
    value: coverpoint is_set;
    link_reset: coverpoint in_link_reset;
    both: cross which, value, link_reset;
  endgroup

  `uvm_component_utils(trainer_flag_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    bus_imp = new("bus_imp", this);
    flags_read = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual phy_report_if)::get(this, "", "phy_reports",
                                                    phy_report_vif))
      `uvm_fatal("no_interface", "no phy_report_if named phy_reports")
  endfunction

  virtual function string rule_name(trainer_flag_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    if (!link.registers_survived) set_all(FlagIsClear);
  endfunction

  local function void set_all(flag_e state);
    foreach (flags[i]) flags[i] = state;
    changed_at = $realtime;
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      super.run_phase(phase);
      forever begin
        @(posedge phy_report_vif.clock);
        if (phy_report_vif.refuses === 1) note_event(0);
        if (phy_report_vif.loses_result === 1) note_event(1);
      end
    join
  endtask

  local function void note_event(int unsigned index);
    flags[index] = FlagIsSet;
    changed_at = $realtime;
  endfunction

  virtual function void note_register_event(adapter_register_event item);
    in_link_reset = item.settings.link_reset;
  endfunction

  // Write from the sideband takes effect at an unknown moment
  virtual function void note_message(sideband_packet packet);
    if (is_register_request(packet.opcode) && !is_register_read(packet.opcode))
      set_all(FlagIsOpen);
  endfunction

  virtual function void write_bus(register_bus_item item);
    if (item.is_denied !== 0) return;
    if (item.address == TRAIN_CONTROL && item.is_write &&
        item.byte_enable[0] && item.data[CLEAR_FLAGS]) clear_all(item);
    if (item.address == SHOWN_WORDS[ShownWordTrainStatus] && !item.is_write &&
        item.start_time > changed_at + FLAG_CLOCKS * cfg.clock_period)
      foreach (flags[i])
        if (flags[i] != FlagIsOpen) judge(i, item.data[FLAG_BITS[i]]);
  endfunction

  // Event that coincides with the write may count before or after it
  local function void clear_all(register_bus_item item);
    bit is_unclear = item.start_time <=
                     changed_at + FLAG_CLOCKS * cfg.clock_period;
    foreach (flags[i])
      flags[i] = is_unclear && flags[i] != FlagIsClear ? FlagIsOpen : FlagIsClear;
    changed_at = $realtime;
  endfunction

  protected virtual function void judge(int unsigned index, logic actual);
    flags_read.sample(index, flags[index] == FlagIsSet, in_link_reset);
    if (flags[index] == FlagIsSet)
      `AGENT_CHECK_RULE(TrainerFlagShown, actual === 1,
                  ("expected flag %0d since %0t, actual 0b%0b", index, changed_at,
                   actual))
    else
      `AGENT_CHECK_RULE(TrainerFlagNotShownWithoutCause, actual === 0,
                  ("expected flag %0d clear since %0t, actual 0b%0b", index,
                   changed_at, actual))
  endfunction
endclass

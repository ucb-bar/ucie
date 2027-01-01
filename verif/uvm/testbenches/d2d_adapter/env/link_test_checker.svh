typedef enum int {
  LinkTestBusyFromStart,
  LinkTestBusyUntilTried,
  LinkTestBusyOverAfterRetrain,
  LinkTestStartCleared,
  LinkTestBusyOverOnceTried,
  LinkTestBusyReachesPhy,
  LinkTestChangeReachesPhy
} link_test_rule_e;

// Checks the link test that software requests for the next Retrain cycle, with
// the control register that requests it and the status register that shows
// whether it was tried
class link_test_checker extends adapter_checker #(link_test_rule_e);
  typedef enum int {BusyIdle, BusyWaits, BusyIsTried, BusyAny, BusyAnyTried} busy_e;
  typedef enum int {
    MomentInActive, MomentInRetrain, MomentAfterFailure, MomentWithoutLink, MomentInControllerReset
  } moment_e;

  // Limit of the testbench for an event of the PHY to show in a register
  localparam int unsigned START_CLOCKS = 8;

  uvm_analysis_imp_bus #(register_bus_item, link_test_checker) bus_imp;
  link_register_model model;
  virtual training_state_if training_state_vif;

  local busy_e   busy;
  local realtime changed_at;

  // Time at which the registers accepted the last Start
  local realtime asked_at = -1s;

  // Link reset by software, and the time at which it ended
  local bit      is_held;
  local realtime let_go_at = -1s;

  local realtime retrain_began = -1s;
  local bit      retrain_failed;
  local bit      was_seen_busy;

  // PHY reported that it has tried before the Retrain cycle ended
  local bit      was_ended_by_phy;

  // Last clock in which the PHY reported that it has tried
  local realtime done_at = -1s;

  // From PHYRETRAIN until the link is up again or down
  local bit is_retrain_cycle;

  // Fields of the request after each write, and their values at the last
  // start of a Retrain
  local bit [31:0] fields;
  local bit        fields_known;
  local bit [31:0] fields_at_retrain;
  local bit        has_retrained;
  local realtime   fields_written_at;

  covergroup starts with function sample(moment_e moment, busy_e state,
                                         bit is_unclear);
    option.per_instance = 1;
    option.comment = "RLT-REG-02, Start against the Retrain cycle";
    moments: coverpoint moment;
    earlier: coverpoint state { bins each[] = {BusyIdle, BusyWaits, BusyIsTried}; }
    both: cross moments, earlier {
      // Check attempt_outlasts_link fails every run that would hit these
      // bins
      ignore_bins attempt_without_link =
          binsof(moments) intersect {MomentAfterFailure, MomentWithoutLink} &&
          binsof(earlier) intersect {BusyIsTried};
    }
    left_open: coverpoint is_unclear;
  endgroup

  // Last request that this Retrain can accept is one in the last clock
  // before PHYRETRAIN
  covergroup entries with function sample(int clocks);
    option.per_instance = 1;
    option.comment = "RLT-REG-02, clocks from PHYRETRAIN to Start";
    distance: coverpoint clocks {
      bins each[] = {[-1:1]};
      bins earlier = {[-20:-2]};
      bins later = {[2:20]};
    }
  endgroup

  covergroup changes with function sample(bit is_changed);
    option.per_instance = 1;
    option.comment = "a change in the runtime test since the last Retrain";
    changed: coverpoint is_changed;
  endgroup

  `uvm_component_utils(link_test_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    bus_imp = new("bus_imp", this);
    starts = new();
    entries = new();
    changes = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual training_state_if)::get(
            this, "", "training_states", training_state_vif))
      `uvm_fatal("no_interface", "no training_state_if named training_states")
  endfunction

  virtual function string rule_name(link_test_rule_e rule);
    return rule.name();
  endfunction

  // Only a domain reset has to restore the registers. A request that hasn't
  // been tried yet survives a reset of the controller. A request that is being
  // tried ends, as in any other training that ends in RESET
  virtual function void restart();
    retrain_failed = 0;
    if (link.registers_survived) begin
      if (busy != BusyIdle && is_race(asked_at, link.reset_began)) begin
        change(BusyAny);
        fields_known = 0;
      end
      return;
    end
    change(BusyIdle);
    fields = 0;
    fields_known = 1;
  endfunction

  local function bit is_race(realtime moment, realtime end_of_race);
    return moment < end_of_race &&
           moment + adapter_env_config::RESET_RACE_CLOCKS * cfg.clock_period >
           end_of_race;
  endfunction

  // Neither register is sticky, so the link reset by software holds both at
  // their default of 0
  virtual function void note_register_event(adapter_register_event item);
    is_held = item.settings.link_reset;
    if (is_held == item.past_settings.link_reset) return;
    if (!is_held) let_go_at = $realtime;
    change(BusyIdle);
    fields = 0;
    fields_known = 1;
    fields_written_at = $realtime;
  endfunction

  local function void change(busy_e next);
    busy = next;
    changed_at = $realtime;
    was_seen_busy = 0;
    was_ended_by_phy = 0;
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      super.run_phase(phase);
      follow_training();
      follow_end();
    join
  endtask

  // "Else if no change is detected ... Busy bit in Runtime Link Test Status ...
  // must be cleared", so a request with the same fields that arrived in the
  // meantime has ended as well
  local task follow_end();
    forever begin
      @(posedge training_state_vif.clock);
      if (training_state_vif.link_test_is_done !== 1) continue;
      done_at = $realtime;
      if (busy == BusyIdle) continue;
      change(BusyIdle);
      was_ended_by_phy = 1;
    end
  endtask

  // PHY samples the registers as it enters PHYRETRAIN. The attempt ends
  // once the PHY reports it, or once the link is up again or down for any
  // reason. A training that never reached PHYRETRAIN has tried nothing
  //
  // Changed request is only tried with "the PHY_IN_RETRAIN variable" set, and
  // after a reset that takes another entry into PHYRETRAIN
  local task follow_training();
    forever begin
      @(training_state_vif.state or posedge training_state_vif.reset);
      if (training_state_vif.reset !== 0) has_retrained = 0;
      if (training_state_vif.state == MainStatePhyRetrain) begin
        retrain_began = $realtime;
        is_retrain_cycle = 1;
        fields_at_retrain = fields;
        has_retrained = fields_known;
        if (busy == BusyWaits) busy = BusyIsTried;
        if (busy == BusyAny) busy = BusyAnyTried;
      end
      if (!(training_state_vif.state inside {MainStateActive, MainStateTrainError, MainStateReset}))
        continue;
      is_retrain_cycle = 0;
      if (busy inside {BusyIsTried, BusyAnyTried}) change(BusyIdle);
    end
  endtask

  virtual function void note_rdi_change(logic [3:0] from, layer_event item);
    if (from == StatusRetrain && link.rdi != StatusRetrain)
      retrain_failed = is_link_down(link.rdi);
    if (is_active(link.rdi) || link.rdi == StatusRetrain) retrain_failed = 0;
    else fork
      judge_end_of_attempt();
    join_none
  endfunction

  // Our training state machine leaves the Retrain cycle in the clock in which
  // RDI goes down, so no Start can fall in between
  local task judge_end_of_attempt();
    uvm_wait_for_nba_region();
    if (busy == BusyIsTried)
      `uvm_error("attempt_outlasts_link", $sformatf(
          "expected no attempt with RDI in %s, actual one in %s",
          status_name(link.rdi), training_state_vif.state.name()))
  endtask

  virtual function void write_bus(register_bus_item item);
    link_register register = model.find(item.address);
    if (register == null || item.is_denied !== 0) return;
    if (register == model.link_test_control) begin
      if (item.is_write) begin
        note_fields(item);
      end else begin
        fields = item.data & LINK_TEST_FIELDS;
        fields_known = 1;
        if (has_retrained && training_state_vif.state != MainStatePhyRetrain &&
            item.start_time > retrain_began + START_CLOCKS * cfg.clock_period &&
            item.start_time > fields_written_at +
                              START_CLOCKS * cfg.clock_period)
          judge_change(training_state_vif.link_test_has_changed);
      end
      if (!item.is_write) judge_start(item);
      else if (item.byte_enable[0] && item.data[LINK_TEST_START])
        note_start(item);
    end
    if (register == model.link_test_status && !item.is_write) begin
      judge_busy(item);
      if (busy inside {BusyIdle, BusyWaits} && is_settled(item.start_time))
        judge_busy_pin(item, training_state_vif.link_test_is_busy);
    end
  endfunction

  // Bus shows a write a few clocks after the registers accepted it, and a
  // Retrain may have begun in between
  local function void note_fields(register_bus_item item);
    if (is_held) return;
    foreach (item.byte_enable[i])
      if (item.byte_enable[i]) fields[8 * i +: 8] = item.data[8 * i +: 8];
    fields &= LINK_TEST_FIELDS;
    fields_written_at = $realtime;
    if (item.start_time < let_go_at + 2 * cfg.clock_period) fields_known = 0;
    if (item.start_time < retrain_began) begin
      fields_at_retrain = fields;
      has_retrained &= fields_known;
    end
  endfunction

  // "If a change is detected in Runtime Link Test Control register relative to
  // the values at previous PHYRETRAIN entry", the PHY retrains again
  protected virtual function void judge_change(logic actual);
    bit expected = fields != fields_at_retrain;
    changes.sample(expected);
    `AGENT_CHECK_RULE(LinkTestChangeReachesPhy, actual === expected,
                ("expected a change 0b%0b from 0x%0h to 0x%0h, actual 0b%0b", expected,
                 fields_at_retrain, fields, actual))
  endfunction

  protected virtual function void judge_busy_pin(register_bus_item item,
                                                 logic actual);
    `AGENT_CHECK_RULE(LinkTestBusyReachesPhy, actual === item.data[LINK_TEST_BUSY],
                ("expected Busy 0b%0b at the PHY, actual 0b%0b",
                 item.data[LINK_TEST_BUSY], actual))
  endfunction

  // Registers may have accepted the Start before an event that was observed
  // before the end of the access. A Start in the same clock in which the PHY
  // reports that it has tried is a new request, which sets Busy again
  local function void note_start(register_bus_item item);
    realtime moment = item.start_time;
    bit is_unclear = moment < let_go_at + 2 * cfg.clock_period;
    if (is_held) return;
    if (!(busy inside {BusyAny, BusyAnyTried}))
      starts.sample(moment_now(), busy, is_unclear);
    entries.sample($rtoi((moment - retrain_began) / cfg.clock_period));
    asked_at = moment;
    if (is_unclear) change(BusyAny);
    else if (moment < done_at) return;
    else if (moment >= retrain_began) change(BusyWaits);
    else change(is_retrain_cycle ? BusyIsTried : BusyIdle);
  endfunction

  local function moment_e moment_now();
    if (training_state_vif.reset !== 0) return MomentInControllerReset;
    if (is_active(link.rdi)) return MomentInActive;
    if (link.rdi == StatusRetrain) return MomentInRetrain;
    return retrain_failed ? MomentAfterFailure : MomentWithoutLink;
  endfunction

  protected function bit is_being_tried();
    return busy == BusyIsTried;
  endfunction

  local function bit is_settled(realtime moment);
    return moment >= changed_at + START_CLOCKS * cfg.clock_period;
  endfunction

  protected virtual function void judge_busy(register_bus_item item);
    if (busy == BusyWaits && is_settled(item.start_time)) begin
      `AGENT_CHECK_RULE(LinkTestBusyFromStart, item.data[LINK_TEST_BUSY] === 1,
                  ("expected Busy %0t after Start with no retrain since, %s",
                   item.start_time - changed_at, "actual 0"))
      was_seen_busy = item.data[LINK_TEST_BUSY];
    end

    // The PHY reports the end once it has tried, which may be at any time
    if (busy == BusyIsTried && is_settled(item.start_time) &&
        training_state_vif.state inside {MainStatePhyRetrain, MainStateMbTrain} &&
        item.start_time > retrain_began + START_CLOCKS * cfg.clock_period)
      `AGENT_CHECK_RULE(LinkTestBusyUntilTried, item.data[LINK_TEST_BUSY] === 1,
                  ("expected Busy as long as the PHY tries, actual 0"))
    if (busy == BusyIdle && was_ended_by_phy && is_settled(item.start_time))
      `AGENT_CHECK_RULE(LinkTestBusyOverOnceTried, item.data[LINK_TEST_BUSY] === 0,
                  ("expected no Busy once the PHY has tried, actual 1"))
    if (busy == BusyIdle && !was_ended_by_phy && is_settled(item.start_time))
      `AGENT_CHECK_RULE(LinkTestBusyOverAfterRetrain, item.data[LINK_TEST_BUSY] === 0,
                  ("expected no Busy without an untried request, actual 1"))
  endfunction

  // "HW clears this bit to 0 after the Busy bit ... is set to 1"
  protected virtual function void judge_start(register_bus_item item);
    if (busy == BusyWaits && was_seen_busy)
      `AGENT_CHECK_RULE(LinkTestStartCleared, item.data[LINK_TEST_START] === 0,
                  ("expected Start cleared behind Busy, actual 0x%0h",
                   item.data))
  endfunction
endclass

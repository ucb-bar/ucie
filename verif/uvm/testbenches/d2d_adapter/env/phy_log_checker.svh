typedef enum int {
  PhyLogReportShown,
  PhyLogRecalibrationShown,
  PhyLogStatusKeepsFasterBitsClear,
  PhyLogStatesShown,
  PhyLogLanesShown,
  PhyLogTrainingTimeoutLogged,
  PhyLogHandshakeTimeoutLogged,
  PhyLogRemoteLinkErrorLogged,
  PhyLogRemoteLinkErrorReachesPhy,
  PhyLogInternalErrorHeld,
  PhyLogClearedLogStaysClear,
  PhyLogHasCause
} phy_log_rule_e;

// Compares the status register and the two error logs of the PHY with its
// reports
class phy_log_checker extends adapter_checker #(phy_log_rule_e);
  typedef bit [STATES_LOGGED-1:0][STATE_BITS-1:0] states_t;

  uvm_analysis_imp_bus #(register_bus_item, phy_log_checker) bus_imp;
  link_register_model model;
  virtual training_state_if training_state_vif;

  // Last four states with the latest one first, and the time since when
  // they are unchanged
  local states_t states;
  local realtime states_since;
  local bit      states_are_known;
  local realtime report_since;

  // Clock modes of the remote's last advertisement
  local bit [1:0] advertised;

  // Values of the last link before it failed. The log keeps them for software
  // until the next training starts
  local logic lanes_were_reversed;
  local logic width_was_degraded;

  protected logged_event stories[PHY_EVENTS];

  // Software cleared the bit after its cause, and no event has occurred since
  protected bit was_cleared[PHY_EVENTS];

  covergroup reports with function sample(training_report_s report);
    option.per_instance = 1;
    option.comment = "PHY status and error log, what the training found";
    mode: coverpoint report.remote_is_free_running;
    phase: coverpoint report.remote_wants_quadrature;
    recalibration: coverpoint report.recalibration;
    reversal: coverpoint report.is_reversed;
    degraded: coverpoint report.is_degraded;
  endgroup

  `uvm_component_utils(phy_log_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    bus_imp = new("bus_imp", this);
    foreach (stories[i])
      stories[i] = logged_event::type_id::create($sformatf("story_%0d", i));
    reports = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual training_state_if)::get(
            this, "", "training_states", training_state_vif))
      `uvm_fatal("no_interface", "no training_state_if named training_states")
  endfunction

  virtual function string rule_name(phy_log_rule_e rule);
    return rule.name();
  endfunction

  // Logs keep their bits through a reset of the link
  virtual function void restart();
    foreach (stories[i]) begin
      stories[i].settling_time = PHY_LOG_CLOCKS * cfg.clock_period;
      if (link.registers_survived) continue;
      stories[i].restart();
      was_cleared[i] = 0;
    end
    if (link.registers_survived) return;
    advertised = 0;
    states = '0;
    states_since = $realtime;
    states_are_known = 1;
    lanes_were_reversed = 0;
    width_was_degraded = 0;
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      super.run_phase(phase);
      follow_states();
      follow_report();
      follow_events();
    join
  endtask

  local task follow_states();
    forever begin
      @(training_state_vif.detailed_state);
      if ($isunknown(training_state_vif.detailed_state)) continue;
      if (states[0] == training_state_vif.detailed_state) continue;
      states = states << STATE_BITS | training_state_vif.detailed_state;
      states_since = $realtime;
    end
  endtask

  local task follow_report();
    forever begin
      @(training_state_vif.report or training_state_vif.is_terminated or
        training_state_vif.is_equalized or
        training_state_vif.state or training_state_vif.has_parameters);
      report_since = $realtime;
      if (training_state_vif.has_parameters === 1)
        advertised = {training_state_vif.report.remote_wants_quadrature,
                      training_state_vif.report.remote_is_free_running};
    end
  endtask

  // Link reset by software restores the default of 0
  virtual function void note_register_event(adapter_register_event item);
    if (!item.settings.link_reset) return;
    advertised = 0;
    report_since = $realtime;
  endfunction

  // Each of them counts as one event, however long the PHY shows it. Otherwise
  // software could never clear the bit
  local task follow_events();
    bit was_fatal;
    forever begin
      @(posedge training_state_vif.clock);
      if (training_state_vif.handshake_times_out) note(PhyEventHandshakeTimeout);
      if (training_state_vif.remote_wants_error) note(PhyEventRemoteLinkError);
      if (training_state_vif.sideband_has_fault) note(PhyEventInternalError);

      // Timeout has its own bit, so it doesn't count as an internal error
      if (training_state_vif.training_is_fatal && !was_fatal)
        note(training_state_vif.timeout_is_fatal ? PhyEventTrainingTimeout
                                       : PhyEventInternalError);
      was_fatal = training_state_vif.training_is_fatal;
      if (has_failed_link()) continue;
      lanes_were_reversed = training_state_vif.report.is_reversed;
      width_was_degraded = training_state_vif.report.is_degraded;
    end
  endtask

  local function void note(phy_event_e what);
    stories[what].note_cause();
    was_cleared[what] = 0;
  endfunction

  virtual function void write_bus(register_bus_item item);
    link_register register = model.find(item.address);
    if (register == null || item.is_denied !== 0) return;
    if (register == model.phy_log_1 && item.is_write && item.byte_enable[1])
      foreach (stories[i])
        if (item.data[PHY_EVENT_LSB + i]) begin
          was_cleared[i] |= stories[i].must_be_set(item.start_time);
          stories[i].clear(item.start_time);
        end
    if (item.is_write) return;
    if (register == model.phy_status) judge_status(item);
    if (register == model.phy_log_0) judge_log_0(item);
    if (register == model.phy_log_1) judge_log_1(item);
  endfunction

  local function bit was_settled(realtime since, register_bus_item item);
    return since < item.start_time - PHY_LOG_CLOCKS * cfg.clock_period;
  endfunction

  local function bit has_failed_link();
    return training_state_vif.state inside {MainStateReset, MainStateTrainError};
  endfunction

  local function void judge_status(register_bus_item item);
    logic [link_register::WORD_BITS-1:0] expected = '0;
    training_report_s report = training_state_vif.report;
    logic adjusts;
    if (!was_settled(report_since, item)) return;
    reports.sample(report);
    expected[STATUS_TERMINATION] = training_state_vif.is_terminated;
    expected[STATUS_EQUALIZER] = training_state_vif.is_equalized;

    // "This is remote partner's advertised value during MBINIT.PARAM", so it
    // stays until the next exchange, even through a reset of the controller
    expected[STATUS_CLOCK_PHASE:STATUS_CLOCK_MODE] = advertised;
    expected[STATUS_REVERSAL] = report.is_reversed;

    // No feature is operational on a link that has ended
    adjusts = training_state_vif.has_parameters && report.recalibration &&
              !has_failed_link();
    `AGENT_CHECK_RULE(PhyLogRecalibrationShown,
                item.data[STATUS_RECALIBRATION] === adjusts,
                ("expected 0b%0b, actual 0x%0h", adjusts, item.data))
    `AGENT_CHECK_RULE(PhyLogStatusKeepsFasterBitsClear,
                (item.data & FASTER_LINK_BITS) === 0,
                ("expected nothing of a faster link, actual 0x%0h", item.data))
    `AGENT_CHECK_RULE(PhyLogReportShown,
                (item.data & ~FASTER_LINK_BITS &
                 ~(1 << STATUS_RECALIBRATION)) === expected,
                ("expected 0x%0h, actual 0x%0h", expected, item.data))
  endfunction

  local function void judge_log_0(register_bus_item item);
    states_t shown = item.data;
    logic is_reversed = has_failed_link() ? lanes_were_reversed
                                          : training_state_vif.report.is_reversed;
    logic is_degraded = has_failed_link() ? width_was_degraded
                                          : training_state_vif.report.is_degraded;
    if (was_settled(report_since, item))
      `AGENT_CHECK_RULE(PhyLogLanesShown,
                  item.data[LOG_REVERSAL] === is_reversed &&
                  item.data[LOG_DEGRADED] === is_degraded,
                  ("expected reversed 0b%0b and degraded 0b%0b, actual 0x%0h",
                   is_reversed, is_degraded, item.data))
    if (!was_settled(states_since, item) || !states_are_known) return;
    `AGENT_CHECK_RULE(PhyLogStatesShown,
                shown[0] === states[0] && shown[2] === states[1] &&
                shown[3] === states[2],
                ("expected the last states 0x%0h, actual 0x%0h", states,
                 item.data))
  endfunction

  local function void judge_log_1(register_bus_item item);
    if (was_settled(states_since, item) && states_are_known)
      `AGENT_CHECK_RULE(PhyLogStatesShown,
                  item.data[0 +: STATE_BITS] === states[STATES_LOGGED-1],
                  ("expected the last states 0x%0h, actual 0x%0h", states,
                   item.data))
    foreach (stories[i]) judge_event(phy_event_e'(i), item);
    judge_error_pin(item);
  endfunction

  // PHY may only leave LinkError once software can read the cause
  local function void judge_error_pin(register_bus_item item);
    logged_event story = stories[PhyEventRemoteLinkError];
    bit is_set = story.must_be_set(item.start_time);
    if (!is_set && !(was_cleared[PhyEventRemoteLinkError] && story.must_be_clear()))
      return;
    compare_error_pin(training_state_vif.remote_error_is_logged, is_set);
  endfunction

  protected virtual function void compare_error_pin(logic actual, bit is_set);
    `AGENT_CHECK_RULE(PhyLogRemoteLinkErrorReachesPhy, actual === is_set,
                ("expected the log pin of the PHY 0b%0b, actual 0b%0b", is_set,
                 actual))
  endfunction

  local function phy_log_rule_e rule_of(phy_event_e what);
    case (what)
      PhyEventTrainingTimeout:  return PhyLogTrainingTimeoutLogged;
      PhyEventHandshakeTimeout: return PhyLogHandshakeTimeoutLogged;
      PhyEventRemoteLinkError:  return PhyLogRemoteLinkErrorLogged;
      default:                  return PhyLogInternalErrorHeld;
    endcase
  endfunction

  local function void judge_event(phy_event_e what, register_bus_item item);
    logic is_shown = item.data[PHY_EVENT_LSB + what];
    if (stories[what].must_be_set(item.start_time))
      `AGENT_CHECK_RULE(rule_of(what), is_shown === 1,
                  ("expected %s logged, actual 0x%0h", what.name(), item.data))
    else if (was_cleared[what] && stories[what].must_be_clear())
      `AGENT_CHECK_RULE(PhyLogClearedLogStaysClear, is_shown === 0,
                  ("expected %s cleared, actual 0x%0h", what.name(),
                   item.data))
    else if (stories[what].must_be_clear())
      `AGENT_CHECK_RULE(PhyLogHasCause, is_shown === 0,
                  ("expected no %s, actual 0x%0h", what.name(), item.data))
  endfunction
endclass

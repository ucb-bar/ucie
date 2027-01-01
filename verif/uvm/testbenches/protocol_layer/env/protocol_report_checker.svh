typedef enum int {
  ProtocolReportCorrectableReported,
  ProtocolReportCorrectableReportedEventually,
  ProtocolReportCorrectableCountedOnce,
  ProtocolReportCorrectableReportEnds,
  ProtocolReportNonfatalReported,
  ProtocolReportFatalReported,
  ProtocolReportUncorrectableReported,
  ProtocolReportUncorrectableReportedEventually,
  ProtocolReportUncorrectableCountedOnce,
  ProtocolReportUncorrectableReportEnds,
  ProtocolReportNegotiatedProtocolHeld,
  ProtocolReportStatusShown,
  ProtocolReportStallShown,
  ProtocolReportStallHasCause
} protocol_report_rule_e;

// Checks the reports to software. A report may appear in the clock of its cause
// or in the next one, but always with the same delay.
class protocol_report_checker extends
    protocol_checker #(protocol_report_rule_e);
  `uvm_component_utils(protocol_report_checker)

  // Whether each report always had this delay
  typedef enum int unsigned {ReportDelaySameClock, ReportDelayNextClock} report_delay_e;
  typedef bit delay_fits_t[report_delay_e];
  local delay_fits_t fits[protocol_report_rule_e];

  // For pl_error on a separate clock
  local crossing_event errors[protocol_report_rule_e];

  // No rule sets the delay of the status, so each pin may follow in the same
  // clock or in the next one. The last clock of a reset is unknown here.
  local bit has_past;

  // Whether a handshake is in progress, and whether status_stalled has reported
  // it. The pin may represent the request, the acknowledge or both.
  local bit in_stall;
  local bit stall_was_shown;

  // Stored in the last Reset with a link, and valid until a Reset without one
  local bit is_stored;
  local logic [3:0] protocol;
  local logic [3:0] format;

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function string rule_name(protocol_report_rule_e rule);
    return rule.name();
  endfunction

  virtual function void restart();
    super.restart();
    is_stored = 0;
    has_past = 0;
    in_stall = 0;
    errors[ProtocolReportCorrectableCountedOnce] = new();
    errors[ProtocolReportUncorrectableCountedOnce] = new();
  endfunction

  virtual function void check_clock(protocol_pins_s past, protocol_pins_s now);
    user_status_s status = now.user.status;
    user_status_s shown = past.user.status;
    report_enables_s was = past.user.enables;
    report_enables_s is = now.user.enables;

    // Only its own enable affects this report
    check_follows(ProtocolReportNonfatalReported, was.nonfatal == is.nonfatal,
                  past.fdi.pl_nferror && was.nonfatal,
                  now.fdi.pl_nferror && is.nonfatal, shown.nonfatal_error,
                  status.nonfatal_error);
    check_follows(ProtocolReportFatalReported, was.fatal == is.fatal,
                  past.fdi.pl_trainerror && was.fatal,
                  now.fdi.pl_trainerror && is.fatal, shown.fatal_error,
                  status.fatal_error);
    if (cfg.has_separate_clocks()) check_crossed_errors(past, now);
    else check_bad_words(past, now);
    check_protocol(past, now);
    check_stall(past, now);
    if (has_past)
      `AGENT_CHECK_RULE(ProtocolReportStatusShown,
                  shows_pins(status, now.fdi, past.fdi),
                  ("expected %s or %s, actual %s", describe_pins(now.fdi),
                   describe_pins(past.fdi), describe_status(status)))
    has_past = 1;
  endfunction

  // Stall may last only a few clocks and still has to be visible
  local function void check_stall(protocol_pins_s past, protocol_pins_s now);
    bit is_shown = now.user.status.stalled;
    bit is_stalling = has_stall(now.fdi);
    if (is_shown)
      `AGENT_CHECK_RULE(ProtocolReportStallHasCause, is_stalling || has_stall(past.fdi),
                  ("expected status_stalled in a stall only, actual without"))
    if (is_stalling && !in_stall) stall_was_shown = 0;
    if (is_shown) stall_was_shown = 1;
    if (in_stall && !has_stall(past.fdi)) begin
      `AGENT_CHECK_RULE(ProtocolReportStallShown, stall_was_shown,
                  ("expected status_stalled up for each stall, actual never"))
      in_stall = 0;
    end
    if (is_stalling) in_stall = 1;
  endfunction

  local function bit has_stall(layer_pins_s pins);
    return pins.pl_stallreq || pins.lp_stallack;
  endfunction

  // Both kinds of errors count as correctable. A corrupted word also counts as
  // uncorrectable, with or without a valid word, independent of the report
  // enables.
  local function void check_bad_words(protocol_pins_s past,
                                      protocol_pins_s now);
    bit [1:0] has_cause = {is_correctable(past), is_correctable(now)};
    check_follows(ProtocolReportCorrectableReported,
                  past.user.enables.correctable == now.user.enables.correctable,
                  has_cause[1], has_cause[0],
                  past.user.status.correctable_error,
                  now.user.status.correctable_error);
    check_follows(ProtocolReportUncorrectableReported, 1, past.fdi.pl_error,
                  now.fdi.pl_error, past.user.status.uncorrectable_error,
                  now.user.status.uncorrectable_error);
  endfunction

  local function bit is_correctable(protocol_pins_s pins);
    return (pins.fdi.pl_error || pins.fdi.pl_cerror) &&
           pins.user.enables.correctable;
  endfunction

  local function void check_follows(
      protocol_report_rule_e rule, bit is_steady, bit cause_before,
      bit cause_now, logic report_before, logic report);
    if (!fits.exists(rule)) forget_delay(rule);
    if (!is_steady) return;

    // Event in the clock in which its enable rose has to be reported in this
    // clock or not at all
    if (cause_before)
      `AGENT_CHECK_RULE(rule, report_before === 1 || report === 1,
                  ("expected a report for the clock before, actual none"))
    if (!cause_before && !cause_now && report === 0) return;
    if (report !== cause_now) fits[rule][ReportDelaySameClock] = 0;
    if (report !== cause_before) fits[rule][ReportDelayNextClock] = 0;
    `AGENT_CHECK_RULE(rule, fits[rule][ReportDelaySameClock] || fits[rule][ReportDelayNextClock],
                ("expected 0b%0b by the pins, or 0b%0b a clock ago, actual 0b%0b",
                 cause_now, cause_before, report))
    if (!fits[rule][ReportDelaySameClock] && !fits[rule][ReportDelayNextClock]) forget_delay(rule);
  endfunction

  local function void forget_delay(protocol_report_rule_e rule);
    fits[rule] = '{ReportDelaySameClock: 1, ReportDelayNextClock: 1};
  endfunction

  // One report may cover several earlier events, but no event has two reports
  local function void check_crossed_errors(protocol_pins_s past,
                                           protocol_pins_s now);
    user_status_s status = now.user.status;
    user_status_s shown = past.user.status;
    bit has_other_cause = now.fdi.pl_cerror || past.fdi.pl_cerror;
    if (!now.user.enables.correctable)
      errors[ProtocolReportCorrectableCountedOnce].end_wait();
    if (now.fdi.pl_cerror && past.fdi.pl_cerror &&
        now.user.enables.correctable && past.user.enables.correctable)
      `AGENT_CHECK_RULE(ProtocolReportCorrectableReported, status.correctable_error,
                  ("expected a report for pl_cerror, actual none"))

    // Corrupted word counts as both, so its two reports appear together
    if (shown.uncorrectable_error && now.user.enables.correctable &&
        past.user.enables.correctable)
      `AGENT_CHECK_RULE(ProtocolReportCorrectableReported,
                  shown.correctable_error || status.correctable_error,
                  ("expected a bad word reported as both, actual as one"))
    judge_crossed(ProtocolReportCorrectableCountedOnce, ProtocolReportCorrectableReportedEventually,
                  ProtocolReportCorrectableReportEnds, has_other_cause,
                  shown.correctable_error, status.correctable_error);
    judge_crossed(ProtocolReportUncorrectableCountedOnce,
                  ProtocolReportUncorrectableReportedEventually,
                  ProtocolReportUncorrectableReportEnds, 0, shown.uncorrectable_error,
                  status.uncorrectable_error);
  endfunction

  local function void judge_crossed(
      protocol_report_rule_e once, protocol_report_rule_e in_the_end,
      protocol_report_rule_e ends, bit has_other_cause, bit was_shown,
      bit is_shown);
    if (is_shown && !was_shown && !has_other_cause)
      `AGENT_CHECK_RULE(once, errors[once].take_report(cfg.patience()),
                  ("expected one report for each event, actual one more"))
    await(in_the_end, errors[once].is_waiting(), is_shown, "a report");
    if (is_shown) errors[once].end_wait();
    await(ends, is_shown && !has_other_cause, !is_shown, "the report to end");
  endfunction

  virtual function void check_receive_clock(protocol_pins_s past,
                                            protocol_pins_s now,
                                            protocol_words_s words);

    // Rising edge is a new event, regardless of the number of words. If the
    // clock was stopped between two events, the block detects only one.
    if (!cfg.has_separate_clocks() || !now.fdi.pl_error || past.fdi.pl_error)
      return;
    errors[ProtocolReportCorrectableCountedOnce].add(now.user.enables.correctable);
    errors[ProtocolReportUncorrectableCountedOnce].add(1);
  endfunction

  local function void check_protocol(protocol_pins_s past, protocol_pins_s now);
    user_status_s status = now.user.status;
    bit in_reset_state = now.fdi.pl_state_sts == StatusReset;
    bit is_sampled = in_reset_state && now.fdi.pl_inband_pres &&
                     now.fdi.pl_protocol_vld;
    bit is_shown = status.protocol_valid && status.protocol == protocol &&
                   status.format == format;

    // Due from the clock after the sample, so a value that was never stored is
    // detected as well
    if (is_stored)
      `AGENT_CHECK_RULE(ProtocolReportNegotiatedProtocolHeld, is_shown,
                  ("expected 0b%04b 0b%04b until a Reset without a link, %s",
                   protocol, format, $sformatf("actual 0b%0b 0b%04b 0b%04b",
                   status.protocol_valid, status.protocol, status.format)))
    if (in_reset_state && !now.fdi.pl_inband_pres) is_stored = 0;
    if (!is_sampled) return;
    is_stored = 1;
    protocol = now.fdi.pl_protocol;
    format = now.fdi.pl_protocol_flitfmt;
  endfunction

  local function string describe_pins(layer_pins_s pins);
    return $sformatf("0b%04b 0b%03b speed %0d 0b%0b width %0d", pins.pl_state_sts,
                     {pins.pl_phyinrecenter, pins.pl_phyinl1, pins.pl_phyinl2},
                     pins.pl_speedmode, pins.pl_max_speedmode, pins.pl_lnk_cfg);
  endfunction

  local function string describe_status(user_status_s status);
    return $sformatf("0b%04b 0b%03b speed %0d 0b%0b width %0d", status.link_state,
                     {status.phyinrecenter, status.phyinl1, status.phyinl2},
                     status.speedmode, status.max_speedmode, status.lnk_cfg);
  endfunction

  local function bit shows_pins(user_status_s status, layer_pins_s now,
                                layer_pins_s past);
    return status.link_state inside {now.pl_state_sts, past.pl_state_sts} &&
           status.phyinrecenter inside {now.pl_phyinrecenter,
                                        past.pl_phyinrecenter} &&
           status.phyinl1 inside {now.pl_phyinl1, past.pl_phyinl1} &&
           status.phyinl2 inside {now.pl_phyinl2, past.pl_phyinl2} &&
           status.speedmode inside {now.pl_speedmode, past.pl_speedmode} &&
           status.max_speedmode inside {now.pl_max_speedmode,
                                        past.pl_max_speedmode} &&
           status.lnk_cfg inside {now.pl_lnk_cfg, past.pl_lnk_cfg};
  endfunction
endclass

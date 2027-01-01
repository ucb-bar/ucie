// Report checker with one report changed by an injected fault
class faulty_report_checker extends phy_report_checker;
  typedef enum int {
    ReportErrorNone,
    ReportErrorPassesConfigEarly,
    ReportErrorHoldsConfigBack,
    ReportErrorDropsConfigClock,
    ReportErrorGatesAwakeAdapter,
    ReportErrorHidesLinkErrorRequest,
    ReportErrorInventsLinkErrorRequest,
    ReportErrorBlamesItself,
    ReportErrorBlamesTheRemote,
    ReportErrorLeavesStallWaiting,
    ReportErrorDrainsWithoutStall,
    ReportErrorIgnoresLiveTimeout,
    ReportErrorHidesMissedEdge,
    ReportErrorInventsMissedEdge,
    ReportErrorStaysUpAfterMissedEdge,
    ReportErrorHidesStall,
    ReportErrorInventsStall,
    ReportErrorDropsLate,
    ReportErrorKeepsQueueBeforeActive,
    ReportErrorDropsAtRetrain
  } report_error_e;

  local report_error_e error;
  local bit was_passing;
  local bit was_dropping;
  local bit was_retraining;
  local bit had_moment;

  `uvm_component_utils(faulty_report_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    string error_name;
    super.build_phase(phase);

    // Fault may belong to another checker
    if ($value$plusargs("error=%s", error_name))
      void'(enum_from_id #(report_error_e)::find(error_name, error));
  endfunction

  protected virtual function phy_report_s look();
    phy_report_s now = super.look();
    phy_report_s seen = now;
    bit drops = now.receiver_drops;
    case (error)
      ReportErrorPassesConfigEarly:       now.config_may_pass |= now.config_waits;
      ReportErrorHoldsConfigBack:         now.config_may_pass = 0;
      ReportErrorDropsConfigClock:        now.config_may_pass &= !was_passing;
      ReportErrorGatesAwakeAdapter:       now.clocks_ungated = 0;
      ReportErrorHidesLinkErrorRequest:   now.linkerror_request_seen = 0;
      ReportErrorInventsLinkErrorRequest: now.linkerror_request_seen |=
                                     now.status == StatusLinkError;
      ReportErrorBlamesItself:       now.only_remote_failed = 0;
      ReportErrorBlamesTheRemote:    now.only_remote_failed = 1;
      ReportErrorLeavesStallWaiting: now.drains_adapter = 0;
      ReportErrorDrainsWithoutStall: now.drains_adapter |=
                                     now.status == StatusLinkError;
      ReportErrorIgnoresLiveTimeout:      now.live_timeout |=
                                     now.status == StatusActive;
      ReportErrorHidesMissedEdge:   now.edge_is_missed = 0;
      ReportErrorInventsMissedEdge: now.edge_is_missed |=
                                     now.status == StatusActive &&
                                     $urandom_range(999) == 0;
      ReportErrorStaysUpAfterMissedEdge:
        if (now.status == StatusLinkError) now.status = StatusActive;
      ReportErrorHidesStall:   now.stall_told = 0;
      ReportErrorInventsStall: now.stall_told |= now.message_comes;

      // After a chip reset the signal is high from the start
      ReportErrorDropsLate:                now.receiver_drops &= was_dropping ||
                                     now.status == StatusReset;
      ReportErrorKeepsQueueBeforeActive: now.receiver_drops &=
                                     now.status != StatusReset;
      ReportErrorDropsAtRetrain:          now.receiver_drops |=
                                     now.status == StatusRetrain ||
                                     was_retraining;
      default: ;
    endcase
    was_passing = now.config_may_pass;
    was_dropping = drops;
    was_retraining = now.status == StatusRetrain;

    // With the clock available the traffic may pass
    had_moment |= now != seen &&
                  !(error == ReportErrorPassesConfigEarly && now.has_clock);
    return now;
  endfunction

  // Run may contain nothing that the fault can change
  function bit has_struck();
    return error == ReportErrorNone || had_moment;
  endfunction
endclass

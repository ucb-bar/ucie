class protocol_user_coverage extends uvm_subscriber #(protocol_user_event);
  `uvm_component_utils(protocol_user_coverage)

  localparam int unsigned QUICK = 1;
  localparam int unsigned SLOW = 8;

  covergroup sent_words with function sample(int unsigned waited_clocks,
                                             int unsigned gap_clocks);
    option.per_instance = 1;
    option.comment = "FDI-XFER-021 any pace of the user and of the Adapter";
    waited: coverpoint waited_clocks {
      bins at_once = {0};
      bins quick = {[QUICK:SLOW]};
      bins slow = {[SLOW+1:$]};
    }
    gap: coverpoint gap_clocks {
      bins back_to_back = {0};
      bins quick = {[QUICK:SLOW]};
      bins slow = {[SLOW+1:$]};
    }
    pace: cross waited, gap;
  endgroup

  covergroup words_taken_back with function sample(logic [3:0] state_seen);
    option.per_instance = 1;
    option.comment = {"FDI-STATE-081, FDI-STATE-093, FDI-STATE-100 the user ",
                      "flushes as well"};
    state: coverpoint state_seen {
      bins states[] = {StatusLinkReset, StatusDisabled, StatusLinkError,
                       StatusReset};
    }
  endgroup

  covergroup received_words with function sample(int unsigned gap_clocks);
    option.per_instance = 1;
    option.comment = "FDI-XFER-018, FDI-XFER-023, FDI-XFER-036 any pace";
    gap: coverpoint gap_clocks {
      bins back_to_back = {0};
      bins quick = {[QUICK:SLOW]};
      bins slow = {[SLOW+1:$]};
    }
  endgroup

  covergroup requests with function sample(user_requests_t requested);
    option.per_instance = 1;
    option.comment = "PROT-STATE-002, FDI-ERR-022 levels alone and together";
    levels: coverpoint requested {
      bins combinations[] = {[0:2**REQUESTS-1]};
    }
  endgroup

  covergroup reports with function sample(user_status_s status,
                                          report_enables_s enables);
    option.per_instance = 1;
    option.comment =
        "FDI-ERR-034, FDI-ERR-035, FDI-ERR-039, PROT-ERR-002 reports";
    correctable: coverpoint status.correctable_error { bins seen = {1}; }
    uncorrectable: coverpoint status.uncorrectable_error { bins seen = {1}; }
    nonfatal: coverpoint status.nonfatal_error { bins seen = {1}; }
    fatal: coverpoint status.fatal_error { bins seen = {1}; }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    sent_words = new();
    words_taken_back = new();
    received_words = new();
    requests = new();
    reports = new();
  endfunction

  virtual function void write(protocol_user_event t);
    case (t.kind)
      UserEventWordSent:        sent_words.sample(t.waited, t.gap);
      UserEventWordWithdrawn:   words_taken_back.sample(t.fdi_state);
      UserEventWordReceived:    received_words.sample(t.gap);
      UserEventRequestsChanged: requests.sample(t.now.requests);
      UserEventReportRaised:    reports.sample(t.now.status, t.now.enables);
      default:                  ;
    endcase
  endfunction
endclass

// Responses of the design around a LinkError. Once the design has reported a
// LinkError to the remote, by its request or its response, no other response of
// RDI may be sent until RDI has left LinkError. A response that was given
// before LinkError precedes that message, so no tolerance is required.
//
// Each {Req.LinkError} of the remote gets one {Rsp.LinkError}, as "All Link
// Management message requests have an associated response". The time limit is
// the design's entry into RESET, where its sideband stops, and at most the time
// limit of a state
class linkerror_answer_checker extends uvm_subscriber #(sideband_packet);
  uvm_analysis_imp_event #(layer_event, linkerror_answer_checker) event_imp;

  localparam logic [3:0] RESET_CODE = 0;

  // Request may arrive so late that the design is already entering RESET. The
  // response waits for one message on the wire, 160 UI with its data, then for
  // the gap of 32 UI, and takes 64 UI itself
  localparam realtime TIME_TO_ANSWER = 340ns;

  realtime residency_limit;

  local virtual control_if control_vif;
  local bit is_in_linkerror;
  local bit has_reported_failure;
  int unsigned linkerrors_reported;

  // Arrival time of each request without a response so far
  local realtime request_times[$];
  local realtime longest_answer;
  int unsigned answers_judged;
  int unsigned requests_cut_off;

  `uvm_component_utils(linkerror_answer_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_imp = new("event_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(control_vif.link_state);
      if (control_vif.link_state === RESET_CODE) stop_waiting();
    end
  endtask

  local function void stop_waiting();
    foreach (request_times[i])
      if ($realtime - request_times[i] > TIME_TO_ANSWER) report_no_answer();
      else requests_cut_off++;
    request_times.delete();
  endfunction

  local function void report_no_answer();
    `uvm_error("link_error_answered",
               "expected {Rsp.LinkError} to {Req.LinkError}, actual none")
  endfunction

  virtual function void write_event(layer_event t);
    if (t.kind == LayerEventResetStarted) request_times.delete();
    if (t.kind != LayerEventStatusChanged && t.kind != LayerEventResetStarted) return;
    is_in_linkerror = t.kind == LayerEventStatusChanged &&
                      t.now.pl_state_sts == StatusLinkError;
    has_reported_failure = 0;
  endfunction

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern) return;
    if (t.direction == SidebandDirectionFromRemote) begin
      if (t.message == SidebandMsgLinkMgmtRdiReqLinkError && counts_for_design(t) &&
          control_vif.link_state !== RESET_CODE) await_answer();
      return;
    end
    if (t.message == SidebandMsgLinkMgmtRdiRspLinkError) take_answer();
    if (is_in_linkerror) judge_order(t);
  endfunction

  local function void await_answer();
    request_times.push_back($realtime);
    fork
      begin
        realtime request_time = $realtime;
        #(residency_limit);
        if (request_times.size() > 0 && request_times[0] <= request_time) begin
          report_no_answer();
          void'(request_times.pop_front());
        end
      end
    join_none
  endfunction

  local function void take_answer();
    realtime request_time;
    if (request_times.size() == 0) begin
      `uvm_error("link_error_answered",
                 "expected one {Rsp.LinkError} to each request, actual more")
      return;
    end
    request_time = request_times.pop_front();
    judging_log::note(get_name());
    answers_judged++;
    if ($realtime - request_time > longest_answer)
      longest_answer = $realtime - request_time;
  endfunction

  local function void judge_order(sideband_packet t);
    if (t.message inside {SidebandMsgLinkMgmtRdiReqLinkError,
                          SidebandMsgLinkMgmtRdiRspLinkError}) begin
      if (!has_reported_failure) linkerrors_reported++;
      has_reported_failure = 1;
    end
    else if (has_reported_failure && t.message inside {
                 SidebandMsgLinkMgmtRdiRspActive, SidebandMsgLinkMgmtRdiRspL1,
                 SidebandMsgLinkMgmtRdiRspL2, SidebandMsgLinkMgmtRdiRspPmnak,
                 SidebandMsgLinkMgmtRdiRspRetrain, SidebandMsgLinkMgmtRdiRspLinkReset,
                 SidebandMsgLinkMgmtRdiRspDisable})
      `uvm_error("no_resp_after_link_error", $sformatf(
          "expected no response but Rsp.LinkError in LinkError, actual %s",
          t.convert2string()))
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("link_error_resps", $sformatf(
        {"%0d LinkErrors reported, %0d responses within %0t, ",
         "%0d truncated by RESET"},
        linkerrors_reported, answers_judged, longest_answer, requests_cut_off),
        UVM_LOW)
  endfunction
endclass

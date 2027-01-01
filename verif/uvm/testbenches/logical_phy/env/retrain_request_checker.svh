// Each {Req.Retrain} of the remote that arrives with RDI in Active or in PMNAK
// gets its {Rsp.Retrain}, as "On receiving {LinkMgmt.RDI.Req.Retrain}, the UCIe
// Module must transition local RDI to retrain [...]. Following that the UCIe
// Module responds with {LinkMgmt.RDI.Rsp.Retrain}".
//
// "All sideband requests that expect a response have an 8ms timeout". The spec
// sets that time for the requester and none for the responder, so the response
// has to be sent before the remote's timeout.
//
// "On RDI, the Stallreq/Ack mechanism must be used when exiting Active state to
// Retrain", so the time during which the local Adapter has `lp_stallack`
// pending doesn't count, up to the limit of that edge. `adapter_edge_watch`
// checks the time after that limit.
//
// No response is due once RDI shows LinkError, LinkReset or Disabled, or after
// a reset. A Stall isn't a response, as only a Retimer may send it
class retrain_request_checker extends uvm_subscriber #(sideband_packet);
  uvm_analysis_imp_event #(layer_event, retrain_request_checker) event_imp;

  // Remote's timeout for a response, 0 for no timeout
  realtime handshake_limit;

  local state_status_e status = StatusReset;

  // Pending requests, and how long each has waited for the local PHY and for
  // the local Adapter
  typedef struct {
    realtime local_wait;
    realtime for_adapter;
  } wait_s;
  local wait_s pending_requests[$];
  local realtime last_clock;
  local virtual control_if control_vif;
  local virtual rdi_if rdi_vif;
  local realtime longest_answer;
  int unsigned requests_seen;
  int unsigned answers_judged;
  int unsigned open_at_end;
  local int unsigned requests_exempted[state_status_e] = '{default: 0};
  local int unsigned cut_off_by_reset;
  int unsigned held_by_adapter;
  local realtime longest_for_adapter;

  `uvm_component_utils(retrain_request_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    event_imp = new("event_imp", this);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
    if (!uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "no rdi_if named vif")
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      layer_pins_s pins;
      @(control_vif.cb);
      pins = rdi_vif.monitor_cb.pins;
      if (handshake_limit != 0)
        count_time($realtime - last_clock,
                   pins.pl_stallreq === 1 && pins.lp_stallack === 0);
      last_clock = $realtime;
    end
  endtask

  local function void count_time(realtime passed, bit stall_edge_pending);
    foreach (pending_requests[i])
      if (stall_edge_pending && pending_requests[i].for_adapter < handshake_limit)
        pending_requests[i].for_adapter += passed;
      else pending_requests[i].local_wait += passed;
    while (pending_requests.size() > 0 && pending_requests[0].local_wait >= handshake_limit) begin
      judging_log::note(get_name());
      `uvm_error("retrain_answered", $sformatf(
          {"expected {Rsp.Retrain} within %0t of the remote's request, ",
           "actual none, with %0t for lp_stallack"},
          handshake_limit, pending_requests[0].for_adapter))
      void'(pending_requests.pop_front());
    end
  endfunction

  virtual function void write_event(layer_event t);
    if (t.kind == LayerEventResetStarted) begin
      cut_off_by_reset += pending_requests.size();
      pending_requests.delete();
      status = StatusReset;
    end
    if (t.kind != LayerEventStatusChanged) return;
    status = state_status_e'(t.now.pl_state_sts);
    if (status inside {StatusLinkError, StatusLinkReset, StatusDisabled})
    begin
      requests_exempted[status] += pending_requests.size();
      foreach (pending_requests[i]) note_adapter(pending_requests[i]);
      pending_requests.delete();
    end
  endfunction

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern) return;
    if (t.direction == SidebandDirectionFromRemote) begin
      if (t.message == SidebandMsgLinkMgmtRdiReqRetrain && counts_for_design(t) &&
          status inside {StatusActive, StatusActivePmnak}) await_answer();
    end
    else if (t.message == SidebandMsgLinkMgmtRdiRspRetrain && t.message_info == 0)
      take_answer();
  endfunction

  local function void await_answer();
    requests_seen++;
    pending_requests.push_back('{local_wait: 0, for_adapter: 0});
  endfunction

  local function void take_answer();
    wait_s waited;
    if (pending_requests.size() == 0) return;
    waited = pending_requests.pop_front();
    judging_log::note(get_name());
    answers_judged++;
    if (waited.local_wait > longest_answer) longest_answer = waited.local_wait;
    note_adapter(waited);
  endfunction

  // Counted only where the response would have been late without the exception
  local function void note_adapter(wait_s waited);
    if (waited.for_adapter > longest_for_adapter)
      longest_for_adapter = waited.for_adapter;
    if (handshake_limit != 0 &&
        waited.local_wait + waited.for_adapter >= handshake_limit)
      held_by_adapter++;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    open_at_end = pending_requests.size();
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("retrain_reqs", $sformatf(
        {"%0d requests of the remote, %0d responses within %0t, excused %0d by ",
         "LinkError, %0d by LinkReset, %0d by Disabled and %0d by a reset, ",
         "%0d open at the end. %0d past the limit only by the local Adapter's ",
         "lp_stallack, which took at most %0t"},
        requests_seen, answers_judged, longest_answer,
        requests_exempted[StatusLinkError], requests_exempted[StatusLinkReset],
        requests_exempted[StatusDisabled], cut_off_by_reset, open_at_end,
        held_by_adapter, longest_for_adapter), UVM_LOW)
  endfunction
endclass

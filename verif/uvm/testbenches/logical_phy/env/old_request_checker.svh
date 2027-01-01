// RDI may leave Reset for LinkReset or Disabled during a training only for a
// request of the same kind from that training. The spec requires a request.
// That the request has to belong to this training is an interpretation, because
// an older request belongs to a link that has ended. Such an older request may
// change RDI only before the LTSM starts again
class old_request_checker extends uvm_subscriber #(sideband_packet);
  uvm_analysis_imp_event #(layer_event, old_request_checker) event_imp;

  localparam logic [3:0] RESET_CODE = 0;
  local virtual control_if control_vif;

  // Set when the LTSM left RESET
  local bit is_training;

  // Indexed by the RDI code of the state
  local bit [15:0] requested_by_remote;
  local bit [15:0] requested_by_local;
  local realtime training_start;

  // State changes for a request, by the side that sent it, and changes without
  // a request in this training
  int unsigned moves_for_remote;
  int unsigned changes_for_design;
  int unsigned moves_in_reset;

  `uvm_component_utils(old_request_checker)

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
      is_training = control_vif.link_state !== RESET_CODE;
      if (!is_training) begin
        requested_by_remote = '0;
        requested_by_local = '0;
      end else if (training_start == 0) training_start = $realtime;
      if (!is_training) training_start = 0;
    end
  endtask

  virtual function void write(sideband_packet t);
    if (t.direction != SidebandDirectionFromRemote || t.is_clock_pattern || !is_training)
      return;
    if (t.message == SidebandMsgLinkMgmtRdiReqLinkReset)
      requested_by_remote[StatusLinkReset] = 1;
    if (t.message == SidebandMsgLinkMgmtRdiReqDisable)
      requested_by_remote[StatusDisabled] = 1;
  endfunction

  // Local Adapter may request the state as well
  virtual function void write_event(layer_event t);
    logic [3:0] now = t.now.pl_state_sts;

    // Adapter may withdraw its request before RDI has followed. A request
    // that it withdrew when the LTSM left RESET belonged to the old link
    if (is_training) begin
      note_own_request(t.now.lp_state_req);
      if (t.past_time > training_start) note_own_request(t.past.lp_state_req);
    end
    if (t.kind != LayerEventStatusChanged || t.past.pl_state_sts != StatusReset ||
        !(now inside {StatusLinkReset, StatusDisabled})) return;
    judging_log::note(get_name());
    if (!is_training) moves_in_reset++;
    else if (requested_by_remote[now]) moves_for_remote++;
    else if (requested_by_local[now]) changes_for_design++;
    else
      `uvm_error("stale_req_discarded", $sformatf(
          "expected RDI in Reset in state %0d of a training, actual %s, %s",
          control_vif.link_state, status_name(now),
          "without a request in it"))
  endfunction

  local function void note_own_request(logic [3:0] request);
    if (request === RequestLinkReset) requested_by_local[StatusLinkReset] = 1;
    if (request === RequestDisabled) requested_by_local[StatusDisabled] = 1;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("link_down_request_in_reset", $sformatf(
        {"in a training %0d times for the remote and %0d times for the design's ",
         "Adapter alone, and %0d times in RESET"}, moves_for_remote,
        changes_for_design, moves_in_reset), UVM_LOW)
  endfunction
endclass

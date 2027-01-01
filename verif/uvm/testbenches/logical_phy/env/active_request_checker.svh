// Once RDI shows pl_inband_pres and the local Adapter requests Active, "the
// Physical Layer must send the {LinkMgmt.RDI.Req.Active}". The spec defines no
// time limit, but LINKINIT ends in TRAINERROR at its timeout, so the message
// has to be sent before that. If the request is lost, the design waits until
// the timeout, which looks the same as a remote that doesn't respond
class active_request_checker extends uvm_subscriber #(sideband_packet);
  localparam logic [3:0] LINKINIT_CODE = 4;

  // Chosen for this testbench, because the spec has no value. The request
  // follows the wake and clock handshakes, so a request that arrives later than
  // this may not be sent in time
  localparam realtime LATEST_ASK = 1us;

  // Samples directly before the state pin may change
  localparam realtime SLACK = 5ns;

  // Time limit of a state in the design, 0 for no limit
  realtime residency_limit;

  int unsigned requests_seen;

  // Number of LINKINIT timeouts with the request of the local Adapter asserted
  int unsigned limits_judged;
  int unsigned requested_too_late;

  local virtual control_if control_vif;
  local virtual rdi_if rdi_vif;

  // Start of the Adapter's request, after a NOP in the same state of RDI
  local bit has_seen_nop;
  local realtime requested_since = -1;
  local logic [3:0] last_status;

  local realtime linkinit_since;
  local int unsigned visit;
  local bit is_sent;
  local realtime longest_wait;

  `uvm_component_utils(active_request_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(
            this, "", "control", control_vif) ||
        !uvm_config_db #(virtual rdi_if)::get(this, "", "vif", rdi_vif))
      `uvm_fatal("missing_interface", "an interface of the testbench is missing")
  endfunction

  virtual task run_phase(uvm_phase phase);
    fork
      forever begin
        @(rdi_vif.lp_state_req or rdi_vif.pl_state_sts or control_vif.reset);
        follow_request();
      end
      forever begin
        @(control_vif.link_state or control_vif.reset);
        visit++;
        if (control_vif.reset !== 0 || control_vif.link_state !== LINKINIT_CODE)
          continue;
        is_sent = 0;
        linkinit_since = $realtime;
        if (residency_limit > SLACK) fork
          judge_limit(residency_limit - SLACK);
        join_none
      end
    join
  endtask

  local function void follow_request();
    if (control_vif.reset !== 0 || rdi_vif.pl_state_sts !== last_status) begin
      has_seen_nop = 0;
      requested_since = -1;
    end
    last_status = rdi_vif.pl_state_sts;
    if (!(last_status inside {StatusReset, StatusRetrain})) return;
    if (rdi_vif.lp_state_req === RequestNop) has_seen_nop = 1;
    if (rdi_vif.lp_state_req !== RequestActive) requested_since = -1;
    else if (has_seen_nop && requested_since < 0) requested_since = $realtime;
  endfunction

  local task judge_limit(realtime limit);
    int unsigned began_in = visit;
    #(limit);
    if (visit != began_in || requested_since < 0) return;
    if (!is_sent && $realtime - requested_since < LATEST_ASK) begin
      requested_too_late++;
      return;
    end
    judging_log::note(get_name());
    limits_judged++;
    if (is_sent) return;
    `uvm_error("active_req_sent", $sformatf(
        {"expected {LinkMgmt.RDI.Req.Active} in LINKINIT, as requested by the local Adapter ",
         "since %0t, actual none in %0t"}, requested_since, limit))
  endtask

  virtual function void write(sideband_packet t);
    realtime since;
    if (t.is_clock_pattern || t.direction != SidebandDirectionToRemote ||
        t.message != SidebandMsgLinkMgmtRdiReqActive ||
        control_vif.link_state !== LINKINIT_CODE) return;
    is_sent = 1;
    requests_seen++;
    since = requested_since > linkinit_since ? requested_since : linkinit_since;
    if (t.start_time - since > longest_wait)
      longest_wait = t.start_time - since;
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("active_reqs", $sformatf(
        {"%0d requests for Active in LINKINIT, sent %0t at most after the local ",
         "Adapter's request. %0d limits checked, %0d requests of the Adapter too late"},
        requests_seen, longest_wait, limits_judged, requested_too_late), UVM_LOW)
  endfunction
endclass

`uvm_analysis_imp_decl(_on_rdi)
`uvm_analysis_imp_decl(_on_link)

// Register requests of the local Adapter for the remote. In RESET and SBINIT
// the PHY may refuse a request that it hasn't sent yet. The PHY then has to
// complete the request as an Unsupported Request and return the credit for the
// remote. Each request either reaches the remote or gets that completion. RDI
// allows requests for the PHY of the local die as well. Those get exactly one
// completion too, and nothing is sent to the remote
class access_refusal_checker extends uvm_component;
  uvm_analysis_imp_on_rdi #(sideband_packet, access_refusal_checker) rdi_imp;
  uvm_analysis_imp_on_link #(sideband_packet, access_refusal_checker) link_imp;

  localparam logic [3:0] RESET_CODE = 0;
  localparam logic [3:0] SBINIT_CODE = 1;
  localparam logic [3:0] ACTIVE_CODE = 5;

  // Request that the PHY keeps in place of a refusal may be sent once the
  // link is up
  localparam realtime LONGEST_WAIT = 10us;

  typedef struct {
    sideband_packet request;
    bit saw_link_down;
    bit is_local;
  } request_s;

  // Spec defines no time limit. The PHY can complete the request without
  // any other component
  localparam realtime LONGEST_LOCAL_ANSWER = 5us;

  // Checks the arrival of each request at the remote
  forwarding_checker sent;

  int unsigned requests_seen;
  int unsigned requests_refused;
  int unsigned local_requests;
  int unsigned local_answers;

  local virtual control_if control_vif;
  local request_s open[$];

  `uvm_component_utils(access_refusal_checker)

  covergroup refusals with function sample(sideband_opcode_e opcode,
                                           bit in_sbinit);
    option.per_instance = 1;
    option.comment = "requests that end at the local PHY";
    form: coverpoint opcode {
      bins requests[] = {SidebandOpcodeMemoryRead32, SidebandOpcodeMemoryWrite32,
                         SidebandOpcodeConfigurationRead32,
                         SidebandOpcodeConfigurationWrite32, SidebandOpcodeMemoryRead64,
                         SidebandOpcodeMemoryWrite64, SidebandOpcodeConfigurationRead64,
                         SidebandOpcodeConfigurationWrite64};
    }
    state: coverpoint in_sbinit;
  endgroup

  covergroup local_accesses with function sample(sideband_opcode_e opcode,
                                                 logic [3:0] state);
    option.per_instance = 1;
    option.comment = "requests for the PHY of the local die";
    form: coverpoint opcode {
      bins requests[] = {SidebandOpcodeMemoryRead32, SidebandOpcodeMemoryWrite32,
                         SidebandOpcodeConfigurationRead32,
                         SidebandOpcodeConfigurationWrite32, SidebandOpcodeMemoryRead64,
                         SidebandOpcodeMemoryWrite64, SidebandOpcodeConfigurationRead64,
                         SidebandOpcodeConfigurationWrite64, SidebandOpcodeDmsRead32,
                         SidebandOpcodeDmsWrite32,
                         SidebandOpcodeDmsRead64, SidebandOpcodeDmsWrite64};
    }
    in_state: coverpoint state {bins states[] = {[0:5]};}
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    rdi_imp = new("rdi_imp", this);
    link_imp = new("link_imp", this);
    refusals = new();
    local_accesses = new();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual task run_phase(uvm_phase phase);
    forever begin
      @(control_vif.link_state or control_vif.reset);
      if (control_vif.reset !== 0) open.delete();
      else if (is_down()) begin
        foreach (open[i]) open[i].saw_link_down = 1;
      end else if (control_vif.link_state === ACTIVE_CODE) fork
        judge_stale_requests();
      join_none
    end
  endtask

  local function bit is_down();
    return control_vif.link_state inside {RESET_CODE, SBINIT_CODE};
  endfunction

  virtual function void write_on_rdi(sideband_packet t);
    request_s next;
    if (t.direction != SidebandDirectionToRemote || !is_register_request(t.opcode) ||
        is_unreadable(t) || control_vif.reset !== 0) return;
    next.request = t;
    next.is_local = !t.destination[2];
    next.saw_link_down = is_down();
    open.push_back(next);
    if (!next.is_local) begin
      judging_log::note(get_name());
      requests_seen++;
      return;
    end
    local_requests++;
    fork
      await_local_answer(t);
    join_none
  endfunction

  local task await_local_answer(sideband_packet request);
    #(LONGEST_LOCAL_ANSWER);
    foreach (open[i])
      if (open[i].request == request) begin
        `uvm_error("local_access_answered", $sformatf(
            "expected a completion from the local PHY, actual none for %s",
            request.convert2string()))
        open.delete(i);
        return;
      end
  endtask

  local function void judge_local_answer(request_s pending_request, sideband_packet t);
    judging_log::note(get_name());
    local_answers++;
    local_accesses.sample(pending_request.request.opcode, control_vif.link_state);

    // The same for the registers of a management fabric, which this PHY doesn't
    // have. A second completion would have no request
    if (t.opcode != SidebandOpcodeCompletionWith64Data ||
        t.status != SidebandStatusUnsupportedRequest ||
        t.data != pending_request.request.header_seen ||
        t.byte_enable != pending_request.request.byte_enable || t.source != 0 ||
        t.destination != 0 || t.credit_return)
      `uvm_error("local_access_answered", $sformatf(
          "expected UR with %016h, be %02h, no route and no credit, actual %s",
          pending_request.request.header_seen, pending_request.request.byte_enable,
          $sformatf("%s, header %016h", t.convert2string(), t.header_seen)))
  endfunction

  virtual function void write_on_link(sideband_packet t);
    if (t.direction != SidebandDirectionToRemote || !is_register_request(t.opcode)) return;
    if (is_dms_request(t.opcode))
      `uvm_error("fabric_req_remains_pending", $sformatf(
          {"expected none at the remote, as they \"never target the remote ",
           "link partner\", actual %s"}, t.convert2string()))
    foreach (open[i])
      if (open[i].request.header_seen == t.header_seen) begin
        if (open[i].is_local)
          `uvm_error("local_access_stays", $sformatf(
              "expected nothing at the remote, actual %s",
              t.convert2string()))
        open.delete(i);
        return;
      end
  endfunction

  // 1 if a completion at the local Adapter belongs to one of these requests.
  // The remote can't complete a request that is still in the design
  function bit explains(sideband_packet t);
    if (!is_completion(t.opcode)) return 0;
    foreach (open[i])
      if (open[i].request.tag == t.tag) begin
        if (open[i].is_local) judge_local_answer(open[i], t);
        else judge_refusal(open[i], t);
        sent.forget(open[i].request);
        open.delete(i);
        return 1;
      end
    return 0;
  endfunction

  local function void judge_refusal(request_s refused, sideband_packet t);
    judging_log::note(get_name());
    requests_refused++;
    refusals.sample(refused.request.opcode, control_vif.link_state == SBINIT_CODE);
    if (!refused.saw_link_down)
      `uvm_error("refused_without_link", $sformatf(
          "expected %s at the remote, actual a refusal in state %0d",
          refused.request.convert2string(), control_vif.link_state))
    if (t.opcode != SidebandOpcodeCompletionWith64Data ||
        t.status != SidebandStatusUnsupportedRequest ||
        t.data != refused.request.header_seen || !t.credit_return)
      `uvm_error("refusal_as_completion", $sformatf(
          "expected UR, a credit and %016h, actual %s, credit 0b%0b, %016h",
          refused.request.header_seen, t.convert2string(), t.credit_return,
          t.data))
  endfunction

  local task judge_stale_requests();
    sideband_packet old[$];
    foreach (open[i]) if (!open[i].is_local) old.push_back(open[i].request);
    if (old.size() == 0) return;
    #(LONGEST_WAIT);
    if (control_vif.link_state !== ACTIVE_CODE) return;
    foreach (old[i])
      foreach (open[j])
        if (open[j].request == old[i])
          `uvm_error("access_has_outcome", $sformatf(
              "expected %s sent or refused, actual neither",
              old[i].convert2string()))
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("accesses_summary", $sformatf(
        "%0d requests of the local Adapter, %0d refused, %0d of %0d local ones completed",
        requests_seen, requests_refused, local_answers, local_requests),
        UVM_LOW)
  endfunction
endclass

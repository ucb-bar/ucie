// Checks that each Link Management request from the remote's Adapter gets
// exactly one answer from this die's Adapter. A Stall is not an answer, and a
// refusal answers a request for a power state. A Retrain ends no request, so an
// answer pending before it is still pending afterwards.
//
// Only a link that goes down ends a request without an answer. From the first
// sign of this until the next training starts nothing is judged.
class adapter_answer_checker extends uvm_component;
  localparam logic [7:0] ADAPTER_REQUEST = 8'h03;
  localparam logic [7:0] ADAPTER_ANSWER  = 8'h04;
  localparam logic [7:0] RDI_CODES []    = '{8'h01, 8'h02};
  localparam logic [7:0] PMNAK           = 8'h02;
  localparam logic [7:0] PM_KINDS  []    = '{8'h04, 8'h08};
  localparam logic [7:0] LINK_RESET      = 8'h09;
  localparam logic [7:0] LINK_ERROR      = 8'h0a;
  localparam logic [7:0] DISABLED        = 8'h0c;
  localparam string      TRAINING        = "SBINIT done req";
  localparam string      GIVES_UP        = "TRAINERROR Entry req";

  // Spec limits an answer only by the 8 ms timeout of the requester. The
  // shorter limit here is sufficient, as the Protocol Layers of this testbench
  // don't delay their Adapter.
  localparam realtime    ANSWER_LIMIT    = 20us;

  uvm_analysis_imp_packet_out #(sb_packet, adapter_answer_checker)
    packet_out_export;
  uvm_analysis_imp_packet_in #(sb_packet, adapter_answer_checker)
    packet_in_export;

  // Index 0 is this die's PHY and index 1 the remote's
  virtual phy_log_if phy_log_vif [2];

  // Arrival time of each request without an answer yet, by request type
  local realtime     owed [logic [7:0]][$];
  local bit          goes_down;
  local bit          waited;
  local int unsigned requests;
  local int unsigned answers;
  local int unsigned ended_by_link;
  local realtime     longest;

  `uvm_component_utils(adapter_answer_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_out_export = new("packet_out_export", this);
    packet_in_export  = new("packet_in_export", this);
  endfunction

  // Test removed a request of the remote from the wires and answers it in
  // place of this die
  function void note_lost_request(logic [7:0] kind);
    owed[kind].push_back($realtime);
  endfunction

  function int unsigned open_requests();
    foreach (owed[kind]) open_requests += owed[kind].size();
  endfunction

  function void write_packet_in(sb_packet packet);
    follow_link(packet);
    if (goes_down || !counts(packet, ADAPTER_REQUEST)) return;
    requests++;
    owed[packet.msgsubcode()].push_back($realtime);
  endfunction

  function void write_packet_out(sb_packet packet);
    logic [7:0] kind;
    follow_link(packet);
    if (goes_down || !counts(packet, ADAPTER_ANSWER)) return;
    kind = packet.msgsubcode();
    if (kind == PMNAK)
      foreach (PM_KINDS[i]) if (is_owed(PM_KINDS[i])) kind = PM_KINDS[i];
    if (!is_owed(kind)) begin
      `uvm_error("adapter_answer_unasked", $sformatf(
        "expected one answer to each request of the remote, actual one more: %s",
        packet.msg_name()))
      return;
    end
    answers++;
    if ($realtime - owed[kind][0] > longest)
      longest = $realtime - owed[kind][0];
    void'(owed[kind].pop_front());
  endfunction

  local function bit is_owed(logic [7:0] kind);
    return owed.exists(kind) && owed[kind].size() > 0;
  endfunction

  local function bit counts(sb_packet packet, logic [7:0] code);
    return packet.is_message() && !packet.has_data() && !packet.is_stall() &&
           packet.msgcode() == code;
  endfunction

  local function void follow_link(sb_packet packet);
    bit ends;
    if (!packet.is_message()) return;
    if (packet.msg_name() == TRAINING) begin
      forget();
      goes_down = 0;
      return;
    end
    ends = packet.msg_name() == GIVES_UP;
    if (!packet.has_data() && !packet.is_stall()) begin
      if (packet.msgcode() inside {RDI_CODES})
        ends |= packet.msgsubcode() inside {LINK_RESET, LINK_ERROR, DISABLED};
      if (packet.msgcode() inside {ADAPTER_REQUEST, ADAPTER_ANSWER})
        ends |= packet.msgsubcode() == LINK_ERROR;
    end
    if (!ends) return;
    forget();
    goes_down = 1;
  endfunction

  local function void forget();
    ended_by_link += open_requests();
    owed.delete();
  endfunction

  local function bit link_is_up();
    foreach (phy_log_vif[i])
      if (phy_log_vif[i].reset !== 1'b0 || phy_log_vif[i].rdi_state !== FdiStateActive)
        return 0;
    return !goes_down;
  endfunction

  // Request can arrive with the last packets of a run
  function void phase_ready_to_end(uvm_phase phase);
    if (phase.get_name() != "run" || waited || open_requests() == 0) return;
    waited = 1;
    phase.raise_objection(this, "an answer of the Adapter is pending");
    fork begin
      realtime start = $realtime;
      while (open_requests() > 0 && link_is_up() &&
             $realtime - start < ANSWER_LIMIT) #(10ns);
      phase.drop_objection(this, "an answer of the Adapter is pending");
    end join_none
  endfunction

  function void check_phase(uvm_phase phase);
    if (!link_is_up()) return;
    foreach (owed[kind]) foreach (owed[kind][i])
      `uvm_error("adapter_answer_owed", $sformatf(
        "expected an answer to request 0x%0h of %0.3f us on a link that is up",
        kind, owed[kind][i] / 1us))
  endfunction

  function void report_phase(uvm_phase phase);
    if (requests > 0)
      `uvm_info("adapter_answer_state", $sformatf(
        {"%0d requests of the remote's Adapter, %0d answers, the slowest after ",
         "%0.3f us, %0d ended with the link"}, requests, answers,
        longest / 1us, ended_by_link), UVM_LOW)
  endfunction
endclass

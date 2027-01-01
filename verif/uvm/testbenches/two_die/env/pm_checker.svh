// Checks one die when its remote or its own Protocol Layer requests power
// management. L1 and L2 are not built, so every request ends in PMNAK. The
// answer to the remote must be neither too early nor too late, and the link
// must never enter L1 or L2.
class pm_checker extends uvm_subscriber #(fdi_item);
  // Times of the spec for an answer and between two tries
  localparam realtime ANSWER_LIMIT = 2us;

  // Time that the local Protocol Layer has for the same request
  localparam realtime LEAST_WAIT   = 1us;

  // Die in Retrain has to answer immediately, for which the spec gives no
  // number. This limit leaves room for two other packets ahead of the answer.
  localparam realtime AT_ONCE      = 500ns;

  // Unsized, as VCS doesn't find a string built at run time in a sized array
  localparam string REQUESTS [] = '{
    "LinkMgmt.Adapter0.Req.L1", "LinkMgmt.Adapter0.Req.L2"};
  localparam string REFUSAL = "LinkMgmt.Adapter0.Rsp.PMNAK";

  // Messages of a die that accepts such a request
  localparam string GRANTS [] = '{
    "LinkMgmt.Adapter0.Rsp.L1", "LinkMgmt.Adapter0.Rsp.L2",
    "LinkMgmt.RDI.Req.L1", "LinkMgmt.RDI.Req.L2",
    "LinkMgmt.RDI.Rsp.L1", "LinkMgmt.RDI.Rsp.L2"};

  uvm_analysis_imp_packet_out #(sb_packet, pm_checker) packet_out_export;
  uvm_analysis_imp_packet_in #(sb_packet, pm_checker)  packet_in_export;

  // Number of requests of the remote, and of requests of this die that the
  // remote refused
  int unsigned asked;
  int unsigned refused;

  // Test sends requests for RDI in place of this die
  bit          asks_on_rdi;

  // Test sends Stalls in place of this die, which neither refuse nor grant
  // a request
  bit          bench_stalls;
  int unsigned turned_down;

  // Remote's request that this die still has to answer
  local bit         owes_answer;
  local realtime    asked_at;
  local fdi_state_e asked_in;

  // State changed between the request and its answer
  local bit         moved;
  local fdi_state_e state = FdiStateReset;
  local realtime    times      [$];
  local realtime    in_retrain [$];

  // State changed before the answer, so these requests have no limit
  local realtime    crossing   [$];

  `uvm_component_utils(pm_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_out_export = new("packet_out_export", this);
    packet_in_export  = new("packet_in_export", this);
  endfunction

  function void write_packet_in(sb_packet packet);
    if (packet.is_stall()) return;
    if (packet.msg_name() inside {REQUESTS}) begin
      if (owes_answer && !moved && $realtime - asked_at > ANSWER_LIMIT)
        `uvm_error("pm_answer_next", $sformatf(
          {"expected an answer to the request at %0.3f us before the next ",
           "one, actual none"}, asked_at / 1us))
      asked++;
      owes_answer = 1;
      asked_at    = $realtime;
      asked_in    = state;
      moved       = 0;
    end
    if (packet.msg_name() == REFUSAL) begin
      refused++;
    end
  endfunction

  function void write_packet_out(sb_packet packet);
    string name = packet.msg_name();
    if (packet.is_stall() && bench_stalls) return;
    if (name inside {GRANTS} && !asks_on_rdi)
      `uvm_error("pm_grant_sent", {"expected PMNAK only, this die sent ", name})
    if (name == REFUSAL) check_answer(packet);
  endfunction

  local function void check_answer(sb_packet packet);
    realtime elapsed = packet.start_time - asked_at;
    if (!owes_answer) begin
      `uvm_error("pm_order_wire", "expected no PMNAK without a request")
      return;
    end
    owes_answer = 0;
    if (asked_in == FdiStateRetrain) begin
      in_retrain.push_back(elapsed);
      check_time(elapsed, 0, AT_ONCE);
    end else if (!moved) begin
      times.push_back(elapsed);
      check_time(elapsed, LEAST_WAIT, ANSWER_LIMIT);
    end else crossing.push_back(elapsed);
  endfunction

  // Only time in one state counts, so a request interrupted by a retrain has no
  // limit here
  local function void check_time(realtime elapsed, realtime least, realtime most);
    if (elapsed < least || elapsed > most)
      `uvm_error("pm_answer_time", $sformatf(
        {"expected an answer %0.2f to %0.2f us after a request in %s, it took ",
         "%0.2f us"}, least / 1us, most / 1us, asked_in.name(), elapsed / 1us))
  endfunction

  function bit is_asked();
    return owes_answer;
  endfunction

  function int answered_in_retrain();
    return in_retrain.size();
  endfunction

  // Returns the number of requests that arrived before a change of state and
  // were answered after it
  function int answered_across();
    return crossing.size();
  endfunction

  function void write(fdi_item t);
    if (t.status == state) return;
    moved = 1;
    if (t.status inside {FdiStateL1, FdiStateL2})
      `uvm_error("pm_grant_on_fdi",
        {"expected the link to stay in ACTIVE, FDI went to ", t.status.name()})

    // Adapter of the design never enters these states, so it may refuse its
    // Protocol Layer without a message to the remote
    if (t.status == FdiStatePmnak) begin
      if (state != FdiStateActive || !(t.request inside {FdiStateL1, FdiStateL2}))
        `uvm_error("pm_order_fdi", $sformatf(
          {"expected PMNAK on FDI only from ACTIVE and for a request, it was entered ",
           "from %s with %s requested"}, state.name(), t.request.name()))
      turned_down++;
    end
    state = t.status;
  endfunction

  function void report_phase(uvm_phase phase);
    if (owes_answer && $realtime - asked_at > ANSWER_LIMIT)
      `uvm_error("pm_answer_at_end", "the last request never got an answer")
    report_times("ACTIVE", times);
    report_times("Retrain", in_retrain);
    report_times("a state that changed on the way", crossing);
  endfunction

  local function void report_times(string where, ref realtime elapsed [$]);
    if (elapsed.size() == 0) return;
    elapsed.sort();
    `uvm_info("power_management_refused", $sformatf(
      "%0d requests refused in %s, %0.2f to %0.2f us after they arrived",
      elapsed.size(), where, elapsed[0] / 1us, elapsed[$] / 1us), UVM_LOW)
  endfunction
endclass

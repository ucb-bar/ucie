// Checks how the Physical Layer of one die answers its remote's requests for
// power management on RDI. The local Adapter never accepts them, so each one
// gets PMNAK, not before 1 us of uninterrupted ACTIVE and within 2 us in any
// case.
class rdi_pm_checker extends uvm_subscriber #(fdi_item);
  localparam realtime ANSWER_LIMIT = 2us;

  // Time that the local Adapter has for the same request
  localparam realtime LEAST_WAIT   = 1us;

  // Unsized, as VCS doesn't find a string built at run time in a sized array
  localparam string REQUESTS [] = '{
    "LinkMgmt.RDI.Req.L1", "LinkMgmt.RDI.Req.L2"};
  localparam string REFUSAL = "LinkMgmt.RDI.Rsp.PMNAK";

  // Requests that end the state in which a die received a power management
  // request
  typedef enum int {PmEndRetrain, PmEndLinkReset, PmEndDisabled} pm_end_e;
  localparam string ENDS [] = '{
    "LinkMgmt.RDI.Req.Retrain", "LinkMgmt.RDI.Req.LinkReset",
    "LinkMgmt.RDI.Req.Disable"};

  uvm_analysis_imp_packet_out #(sb_packet, rdi_pm_checker) packet_out_export;
  uvm_analysis_imp_packet_in #(sb_packet, rdi_pm_checker)  packet_in_export;

  int unsigned asked;
  int unsigned refused;

  // Number of requests that this die sent while the remote's was still pending
  int unsigned crossed_by [pm_end_e];

  local bit         owes_answer;
  local realtime    asked_at;
  local fdi_state_e state = FdiStateReset;

  // State changed between the request and its answer
  local bit      moved;
  local realtime in_active [$];
  local realtime crossed   [$];
  local realtime refused_at;

  // Remote hasn't sent a request since then
  local bit         first_behind;

  // This die may send another request at any time
  covergroup cross_cg with function sample(pm_end_e end_kind);
    what_cp: coverpoint end_kind;
  endgroup

  // Remote has to wait for the answer, and may send its next request
  // directly after it
  covergroup behind_cg with function sample(pm_end_e end_kind, int gap_ns);
    what_cp: coverpoint end_kind;
    gap_cp: coverpoint gap_ns {
      bins next_packet = {[0:99]};
      bins few_packets = {[100:399]};
      bins later       = {[400:$]};
    }
    what_x_gap: cross what_cp, gap_cp;
  endgroup

  `uvm_component_utils(rdi_pm_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_out_export = new("packet_out_export", this);
    packet_in_export  = new("packet_in_export", this);
    cross_cg          = new();
    behind_cg         = new();
  endfunction

  function void write_packet_in(sb_packet packet);
    foreach (ENDS[i])
      if (packet.msg_name() == ENDS[i] && first_behind) begin
        behind_cg.sample(pm_end_e'(i), (packet.start_time - refused_at) / 1ns);
        first_behind = 0;
      end
    if (!(packet.msg_name() inside {REQUESTS})) return;
    asked++;
    owes_answer = 1;
    asked_at    = $realtime;
    moved       = state != FdiStateActive;
  endfunction

  function void write_packet_out(sb_packet packet);
    realtime elapsed = packet.start_time - asked_at;
    realtime least = moved ? 0 : LEAST_WAIT;
    foreach (ENDS[i])
      if (packet.msg_name() == ENDS[i] && owes_answer) begin
        cross_cg.sample(pm_end_e'(i));
        crossed_by[pm_end_e'(i)]++;
      end
    if (packet.msg_name() != REFUSAL) return;
    if (!owes_answer) begin
      `uvm_error("rdi_pm_order", "expected no PMNAK without a request")
      return;
    end
    owes_answer  = 0;
    refused_at   = $realtime;
    first_behind = 1;
    refused++;
    if (moved) crossed.push_back(elapsed);
    else in_active.push_back(elapsed);
    if (elapsed < least || elapsed > ANSWER_LIMIT)
      `uvm_error("rdi_pm_answer_time", $sformatf(
        "expected PMNAK %0.2f to %0.2f us after the request, it took %0.2f us",
        least / 1us, ANSWER_LIMIT / 1us, elapsed / 1us))
  endfunction

  function bit is_asked();
    return owes_answer;
  endfunction

  // Rule has no exception for a link that goes down in the meantime. A die
  // has no pending answer only after it restarts or gives up the link.
  function void write(fdi_item t);
    if (t.status == state) return;
    state = t.status;
    moved = 1;
    if (state inside {FdiStateReset, FdiStateLinkError}) owes_answer = 0;
  endfunction

  function void report_phase(uvm_phase phase);
    if (owes_answer && $realtime - asked_at > ANSWER_LIMIT)
      `uvm_error("rdi_pm_answer_at_end", "the last request never got an answer")
    report_times("in ACTIVE", in_active);
    report_times("with a change of state on the way", crossed);
  endfunction

  local function void report_times(string where, ref realtime elapsed [$]);
    if (elapsed.size() == 0) return;
    elapsed.sort();
    `uvm_info("rdi_pm", $sformatf(
      "%0d requests refused %s, %0.2f to %0.2f us after they arrived",
      elapsed.size(), where, elapsed[0] / 1us, elapsed[$] / 1us), UVM_LOW)
  endfunction
endclass

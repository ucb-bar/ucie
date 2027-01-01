// Checks one die as the sender of Track. While the remote recalibrates its
// receiver, Track has to follow the forwarded clock bit for bit and the clock
// must not stop in either clock mode. At any other time in ACTIVE Track stays
// low.
class recal_checker extends uvm_subscriber #(clk_gap_item);
  // Spec gives no time for the pattern to start or to stop. A start later
  // than this points to a change in the design and isn't an error. The time
  // counts from the last packet that directly follows the answer, as packets in
  // the queue are sent first. Two such packets are 40 ns apart. The time to
  // stop is chosen by the testbench, as slightly more than one sideband
  // message.
  localparam realtime START_NOTE  = 200ns;
  localparam realtime PAUSE       = 60ns;
  localparam realtime SETTLE_TIME = 100ns;

  localparam string INIT_REQ    = "RECAL.track pattern init req";
  localparam string INIT_RESP   = "RECAL.track pattern init resp";
  localparam string ADJUST_REQ  = "RECAL.track tx adjust req";
  localparam string ADJUST_RESP = "RECAL.track tx adjust resp";
  localparam string DONE_REQ    = "RECAL.track pattern done req";
  localparam string DONE_RESP   = "RECAL.track pattern done resp";

  // After these messages the die may leave ACTIVE, and Track is low in a
  // retrain. The list is unsized, as VCS doesn't find a string built at run
  // time in a sized array.
  localparam string LEAVING [] = '{
    "LinkMgmt.RDI.Req.Retrain", "LinkMgmt.RDI.Req.LinkReset",
    "LinkMgmt.RDI.Req.Disable"};
  localparam string ENTERING    = "LinkMgmt.RDI.Rsp.Active";

  // First request of a training, which can also follow a reset
  localparam string TRAINING    = "SBINIT done req";

  // Progress of a recalibration by its last message
  typedef enum int {RecalStepIdle, RecalStepAsked, RecalStepTracking, RecalStepAdjusting,
      RecalStepEnding} recal_step_e;

  uvm_analysis_imp_packet_out #(sb_packet, recal_checker) packet_out_export;
  uvm_analysis_imp_packet_in #(sb_packet, recal_checker)  packet_in_export;

  virtual link_if link_vif;

  // Number of recalibrations that ran from the first request to the last answer
  int unsigned    done;

  local recal_step_e step;
  local realtime     answered;

  // End of the answer, or of the last packet that directly follows it
  local realtime         last_sent;
  local longint unsigned right_before;

  // Edge count of Track when it last had to be idle
  local bit              active;
  local bit              quiet;
  local longint unsigned edges_before;

  // Longest start delay, from the answer and from the packets after it
  local realtime slowest_start;
  local realtime slowest_behind;

  // First rise of Track since the answer. From then on Track toggles with the
  // clock.
  local realtime started;
  local realtime gap_length;
  local bit      judged;
  local bit      cut;

  `uvm_component_utils(recal_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    packet_out_export = new("packet_out_export", this);
    packet_in_export  = new("packet_in_export", this);
  endfunction

  function void write_packet_in(sb_packet packet);
    if (!packet.is_message() || cut) return;
    if (packet.msg_name() inside {LEAVING}) leave();
    case (packet.msg_name())
      INIT_REQ: begin
        advance(packet, '{RecalStepIdle}, RecalStepAsked);
        check_quiet();
        quiet = 0;
      end
      ADJUST_REQ: advance(packet, '{RecalStepTracking}, RecalStepAdjusting);
      DONE_REQ: begin
        if (started > 0 && link_vif.clock_rests())
          gap_length = $realtime - link_vif.t_clk;
        check_pattern(1);
        advance(packet, '{RecalStepTracking, RecalStepAdjusting}, RecalStepEnding);
      end
      default: ;
    endcase
  endfunction

  function void write_packet_out(sb_packet packet);
    if (step inside {RecalStepTracking, RecalStepAdjusting} && started == 0 &&
        packet.start_time - last_sent < PAUSE) last_sent = $realtime;
    if (!packet.is_message()) return;
    if (cut && packet.msg_name() != TRAINING) return;
    if (packet.msg_name() inside {LEAVING}) leave();
    case (packet.msg_name())
      ENTERING: begin
        active = 1;
        fork
          watch_quiet();
        join_none
      end
      TRAINING: begin
        start_over();
      end
      INIT_RESP: begin
        advance(packet, '{RecalStepAsked}, RecalStepTracking);
        judged     = 0;
        gap_length = 0;
        answered   = $realtime;
        last_sent  = $realtime;
        started    = 0;
        fork
          watch_start();
        join_none
      end
      ADJUST_RESP: advance(packet, '{RecalStepAdjusting}, RecalStepTracking);
      DONE_RESP: begin
        advance(packet, '{RecalStepEnding}, RecalStepIdle);
        done++;
        fork
          watch_quiet();
        join_none
      end
      default: ;
    endcase
  endfunction

  // Reset of either die ends a recalibration without a message. Until the
  // next training nothing is expected
  function void cut_short();
    start_over();
    cut = 1;
  endfunction

  function bit is_cut();
    return cut;
  endfunction

  local function void start_over();
    step   = RecalStepIdle;
    active = 0;
    quiet  = 0;
    cut    = 0;
  endfunction

  local function void leave();
    check_pattern(0);
    check_quiet();
    active = 0;
    quiet  = 0;
  endfunction

  local function void advance(sb_packet packet, recal_step_e from [$], recal_step_e next_step);
    if (!(step inside {from}))
      `uvm_error("recal_order_step", $sformatf(
        "expected no %s after step %s", packet.msg_name(), step.name()))
    step = next_step;
  endfunction

  local task watch_start();
    @(posedge link_vif.rx_track iff link_vif.rx_track === 1'b1);
    started      = $realtime;
    right_before = link_vif.track_right;
  endtask

  // From Track's first edge until the remote requests the end, neither the
  // clock nor Track may miss an edge. Both have to have started by then. If the
  // link goes down first, they may never start.
  local function void check_pattern(bit has_to_run);
    realtime late   = started - answered;
    realtime behind = started - last_sent;
    realtime wrong  = link_vif.track_last_wrong - started;
    if (judged || !(step inside {RecalStepTracking, RecalStepAdjusting})) return;
    judged = 1;
    if (started == 0) begin
      if (has_to_run)
        `uvm_error("track_missing",
          "expected Track by the time the remote requests its end, actual none")
      return;
    end
    if (gap_length > 0)
      `uvm_error("recal_clock", $sformatf(
        "expected a clock with every bit of Track, it stopped for %0.1f ns",
        gap_length / 1ns))
    if (link_vif.track_right == right_before)
      `uvm_error("track_level",
                 "expected Track at the clock's level, never got it")
    else if (wrong > 0)
      `uvm_error("track_right_from_first_edge", $sformatf(
        "expected Track right from its first edge on, got it wrong %0.1f ns on",
        wrong / 1ns))
    if (behind > START_NOTE)
      `uvm_warning("track_start", $sformatf(
        {"Track started %0.1f ns after the last packet that followed the answer, ",
         "more than the usual %0.0f ns, and %0.1f ns after the answer"},
        behind / 1ns, START_NOTE / 1ns, late / 1ns))
    `uvm_info("track_lane", $sformatf(
      "Track started %0.1f ns after the answer, %0.1f ns after our last packet",
      late / 1ns, behind / 1ns), UVM_LOW)
    if (late > slowest_start) begin
      slowest_start  = late;
      slowest_behind = behind;
    end
  endfunction

  local task watch_quiet();
    #(SETTLE_TIME);
    edges_before = link_vif.track_edges;
    quiet        = active && step == RecalStepIdle;
  endtask

  local function void check_quiet();
    if (!quiet || link_vif.track_edges == edges_before) return;
    `uvm_error("track_busy", $sformatf(
      "expected Track quiet between recalibrations, actual %0d edges",
      link_vif.track_edges - edges_before))
  endfunction

  // Gap in the clock is reported at the edge that ends it. The one ahead of
  // the pattern began before it and is allowed.
  function void write(clk_gap_item t);
    if (!(step inside {RecalStepTracking, RecalStepAdjusting}) || judged) return;
    if (started > 0 && t.gap.start > started) gap_length = t.gap.length;
  endfunction

  function void report_phase(uvm_phase phase);
    check_quiet();
    check_pattern(1);
    if (step != RecalStepIdle)
      `uvm_error("recal_order_end",
        {"a recalibration never ended, it stopped in ", step.name()})
    if (done > 0)
      `uvm_info("recalibrations_checked", $sformatf(
        {"Track sent for %0d recalibrations, latest start %0.1f ns after the ",
         "answer and %0.1f ns after the last packet that followed it"}, done,
        slowest_start / 1ns, slowest_behind / 1ns), UVM_LOW)
  endfunction
endclass

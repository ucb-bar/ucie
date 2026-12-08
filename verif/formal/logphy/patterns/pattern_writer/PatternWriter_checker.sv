// Checks every UI the pattern writer sends against the spec patterns

module PatternWriter_checker
  import verif_cfg_pkg::*;
#(
  localparam int WORD_W = 12
) (
  input logic clk,
  input logic rst,
  input logic req_valid,
  input logic req_ready,
  input logic [1:0] req_type,
  input logic burst_enable,
  input logic [15:0] burst_count,
  input logic [15:0] idle_count,
  input logic [15:0] iteration_count,
  input logic quarter_rate,
  input logic complete,
  input logic out_valid,
  input logic out_ready,
  input logic [N_LANES*SER_RATIO-1:0] out_data,
  input logic [SER_RATIO-1:0] out_vld,
  input logic [SER_RATIO-1:0] out_clkp,
  input logic [SER_RATIO-1:0] out_clkn,
  input logic [SER_RATIO-1:0] out_trk,
  input logic drives_valid,
  input logic [N_LANES*SER_RATIO-1:0] lfsr_pattern,
  input logic lfsr_increment,
  input logic lfsr_reset,
  input logic lfsr_active
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [1:0] T_CLK = 2'd0, T_VAL = 2'd1, T_PLI = 2'd2,
                         T_LFSR = 2'd3;
  localparam int SER_LOG = $clog2(SER_RATIO);

  // Clock repair is 16 clock cycles then 8 cycles low, bit 0 first
  localparam logic [47:0] CLK_REPAIR = 48'h0000_5555_5555;
  // VALTRAIN is four 1s then four 0s
  localparam logic [7:0] VALTRAIN = 8'h0F;

  // A Per Lane ID word is 0101, the lane ID from bit 0, then 0101
  function automatic logic [15:0] per_lane_id(int lane);
    return {4'b1010, 8'(lane), 4'b1010};
  endfunction

  // Regular training sends 128 iterations, or 4K UI of LFSR
  function automatic logic [WORD_W-1:0] fixed_words(logic [1:0] t);
    case (t)
      T_CLK:  return WORD_W'(128 * 48 / SER_RATIO);
      T_VAL:  return WORD_W'(128 * 8 / SER_RATIO);
      T_PLI:  return WORD_W'(128 * 16 / SER_RATIO);
      default: return WORD_W'(4096 / SER_RATIO);
    endcase
  endfunction

  logic start, sent;
  assign start = req_valid && req_ready;
  assign sent = out_valid && out_ready;

  // A burst is Burst Count UI of pattern then Idle Count UI of zero, and
  // repeats Iteration Count times. Clock repair has no burst encoding.
  logic req_burst, req_whole;
  assign req_burst = burst_enable && req_type != T_CLK;
  assign req_whole = burst_count != 0 && iteration_count != 0 &&
                     burst_count[SER_LOG-1:0] == 0 &&
                     idle_count[SER_LOG-1:0] == 0;

  // What the writer crossing assumes of the writer
  PatternWriterEngine_props #(.ENGINE_IS_DUT(1'b1)) u_engine (
    .clk, .rst, .start(req_valid), .ready(req_ready), .complete,
    .acceptable(!req_burst || req_whole));

  // A reference transmitter. pos is the current place in the pattern, mod 48.
  logic active, in_gap, last_seg, last_word;
  logic [1:0] typ;
  logic [WORD_W-1:0] seg_words, burst_words, gap_words;
  logic [15:0] iters;
  logic [5:0] pos;
  logic [6:0] pos_next;
  assign pos_next = 7'(pos) + 7'(SER_RATIO);
  assign last_seg = seg_words == 1;
  assign last_word = active && !in_gap && last_seg && iters == 1;

  always_ff @(posedge clk)
    if (rst) begin
      active <= 1'b0;
    end else if (start) begin
      active <= 1'b1;
      typ <= req_type;
      in_gap <= 1'b0;
      pos <= '0;
      burst_words <= req_burst ? WORD_W'(burst_count >> SER_LOG)
                               : fixed_words(req_type);
      seg_words <= req_burst ? WORD_W'(burst_count >> SER_LOG)
                             : fixed_words(req_type);
      gap_words <= req_burst ? WORD_W'(idle_count >> SER_LOG) : '0;
      iters <= req_burst ? iteration_count : 16'd1;
    end else if (sent && active) begin
      if (!in_gap) pos <= 6'(pos_next >= 48 ? pos_next - 7'd48 : pos_next);
      if (!last_seg) begin
        seg_words <= seg_words - 1'b1;
      end else if (in_gap) begin
        in_gap <= 1'b0;
        seg_words <= burst_words;
      end else if (iters == 1) begin
        active <= 1'b0;
      end else begin
        iters <= iters - 1'b1;
        in_gap <= gap_words != 0;
        seg_words <= gap_words != 0 ? gap_words : burst_words;
      end
    end

  logic [N_LANES*SER_RATIO-1:0] want_data;
  logic [SER_RATIO-1:0] want_vld, want_clkp, want_clkn, want_trk;
  for (genvar i = 0; i < SER_RATIO; i++) begin : g_ui
    logic [6:0] u;
    logic clk_ui, p1, p2;
    assign u = 7'(pos) + 7'(i);
    assign clk_ui = CLK_REPAIR[u >= 48 ? u - 7'd48 : u];
    // Phase-1 starts high and Phase-2 trails it by one UI
    assign p1 = quarter_rate ? u[1] == 1'b0 : u[0] == 1'b0;
    assign p2 = quarter_rate ? u[1] != u[0] : u[0];
    assign want_vld[i] = typ == T_CLK ? 1'b0 : VALTRAIN[u[2:0]];
    assign want_clkp[i] = typ == T_CLK ? clk_ui : p1;
    assign want_clkn[i] = typ == T_CLK ? clk_ui : p2;
    assign want_trk[i] = typ == T_CLK ? clk_ui : 1'b0;
    for (genvar l = 0; l < N_LANES; l++) begin : g_lane
      localparam logic [15:0] PLI = per_lane_id(l);
      assign want_data[l*SER_RATIO + i] =
        typ == T_PLI ? PLI[u[3:0]] :
        typ == T_LFSR ? lfsr_pattern[l*SER_RATIO + i] : 1'b0;
    end
  end

  // ==========================================================================
  // Assume
  // ==========================================================================
  // The TX side keeps taking words
  assume_pw_ready_fair: assume property (s_eventually out_ready);
  // The scrambler moves only when told to
  assume_pw_lfsr_held: assume property (
    !lfsr_increment && !lfsr_reset |=> $stable(lfsr_pattern));

  // ==========================================================================
  // Assert
  // ==========================================================================
  // out_valid is high exactly while a pattern runs
  assert_pw_busy: assert property (out_valid == active);
  // No request is taken while one runs
  assert_pw_one_at_a_time: assert property (req_ready |-> !active);
  // Bursts go out in whole words, so other counts are refused
  assert_pw_refuse_partial: assert property (
    req_valid && req_burst && !req_whole |-> !req_ready);
  // Any other request is taken when idle
  assert_pw_accept_whole: assert property (
    req_valid && !active && (!req_burst || req_whole) |-> req_ready);
  // A request with no burst count, and a whole burst, are taken
  cover_pw_accept_single: cover property (
    req_valid && req_ready && !req_burst);
  cover_pw_accept_burst: cover property (
    req_valid && req_ready && req_burst && req_whole);

  // Every pattern word matches the reference, UI by UI
  assert_pw_pattern_word: assert property (
    active && !in_gap |->
      out_data == want_data && out_vld == want_vld &&
      out_clkp == want_clkp && out_clkn == want_clkn && out_trk == want_trk);
  // Gap words carry no data and no Valid
  assert_pw_gap_word: assert property (
    active && in_gap |-> out_data == '0 && out_vld == '0);
  // The clock keeps running in a gap so the remote can count it
  assert_pw_gap_clock: assert property (
    active && in_gap |->
      out_clkp == want_clkp && out_clkn == want_clkn && out_trk == '0);
  // complete marks exactly the last word sent
  assert_pw_complete: assert property (complete == (sent && last_word));
  // A stalled word holds while the rate does. The rate is free here, and
  // link_training_sm holds it through a run except across RESET, when the
  // transmitters are off. Every other rule holds with it free.
  assert_pw_hold: assert property (
    out_valid && !out_ready |=> out_valid &&
      ($stable(quarter_rate) ->
         $stable({out_data, out_vld, out_clkp, out_clkn, out_trk})));
  // Every word lowers (iters, in_gap, seg_words), so every pattern ends. A
  // plain liveness assert never proved, so progress is stated this way.
  assert_pw_progress: assert property (
    sent && active |=> !active || iters < $past(iters) ||
      iters == $past(iters) && (in_gap < $past(in_gap) ||
        in_gap == $past(in_gap) && seg_words < $past(seg_words)));
  // A running pattern always sends its next word
  assert_pw_sends: assert property (active |-> s_eventually sent);
  // Clock repair carries no Valid, so it owes no postamble
  assert_pw_drives_valid: assert property (
    active |-> drives_valid == (typ != T_CLK));

  // The scrambler resets only at the start of an LFSR pattern
  assert_pw_lfsr_reset: assert property (
    lfsr_reset == (start && req_type == T_LFSR));
  // lfsr_active is high exactly while an LFSR pattern runs
  assert_pw_lfsr_active: assert property (
    lfsr_active == (active && typ == T_LFSR));
  // It steps only on a sent pattern word, never in a gap
  assert_pw_lfsr_steps_on_word: assert property (
    lfsr_increment |-> sent && active && typ == T_LFSR && !in_gap);
  // It also steps on every sent pattern word except the last
  assert_pw_lfsr_steps_each_word: assert property (
    sent && active && typ == T_LFSR && !in_gap && !last_word |->
      lfsr_increment);

  // Induction helpers tying the model to the writer's counters
  localparam logic [5:0] CLK_POS [3] = '{6'(0), 6'(SER_RATIO % 48),
                                         6'(2 * SER_RATIO % 48)};
  // Pattern, gap and counts match the writer's registers (helper)
  assert_pw_inv_state: assert property (
    active |-> typ == dut.patternTypeReg && in_gap == dut.inIdleSpan &&
      iters == dut.itersLeft && iters != 0 &&
      burst_words == WORD_W'(dut.burstLimit) + 1'b1 &&
      gap_words == (dut.hasIdleSpan ? WORD_W'(dut.idleLimit) + 1'b1 : '0));
  // Words left in the segment match the writer's counter (helper)
  assert_pw_inv_count: assert property (
    active |-> seg_words != 0 && seg_words == 1'b1 + (in_gap
      ? WORD_W'(dut.idleLimit) - WORD_W'(dut.idleCounter)
      : WORD_W'(dut.burstLimit) - WORD_W'(dut.cycleCount)));
  // The pattern position matches the writer's phase (helper)
  assert_pw_inv_phase: assert property (
    active |-> (typ == T_CLK ? dut.patternPhase < 3 &&
                  pos == CLK_POS[dut.patternPhase]
                : pos[3:0] == 4'(int'(dut.patternPhase) * SER_RATIO)));

  // ==========================================================================
  // Cover
  // ==========================================================================
  // Each pattern runs to completion
  cover_pw_clk_repair_done: cover property (complete && typ == T_CLK);
  cover_pw_valtrain_done: cover property (complete && typ == T_VAL);
  cover_pw_per_lane_done: cover property (complete && typ == T_PLI);
  cover_pw_lfsr_done: cover property (complete && typ == T_LFSR);
  // The last gap of a Per Lane ID burst pattern
  cover_pw_burst_gap: cover property (
    sent && in_gap && last_seg && typ == T_PLI);
  // VALTRAIN at quarter rate
  cover_pw_quarter: cover property (sent && quarter_rate && typ == T_VAL);
  // A burst count that is not whole words is refused
  cover_pw_refused: cover property (req_valid && req_burst && !req_whole);
  // An LFSR word stalled
  cover_pw_stall: cover property (out_valid && !out_ready && typ == T_LFSR);

endmodule

bind PatternWriterView PatternWriter_checker u_checker (.*);

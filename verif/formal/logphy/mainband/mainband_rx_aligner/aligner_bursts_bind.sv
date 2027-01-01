// Checkers of tests with a known pattern, on the aligner alone. One of the two
// judges each test.
bind MainbandRxAlignerView first_start_fv u_first (
  .pick(), .mine(), .on(), .*);

bind MainbandRxAlignerView aligner_bursts_fv u_bursts (
  .tracked_lane(), .on(), .burst_count(),
  .iteration_count(),
  .idle_count(), .open(!u_first.mine), .begins(), .first_burst_ui(), .wrong(),
  .next_gap_ui(), .*);

// State of the design, for words of more than 8 UI. With 8 UI the design keeps
// other registers, and the rules prove without these helpers.
module aligner_helpers
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic word_valid,
  input logic [SER_RATIO-1:0] in_vld,
  input logic [SER_RATIO-1:0] out_vld,
  input logic [N_LANES*SER_RATIO-1:0] out_data,
  input logic [$clog2(SER_RATIO)-1:0] offset,
  input logic test_opens,
  input logic test_bursts,
  input logic test_ending,
  input logic test_two_left
);
  if (SER_RATIO > 8) begin : g_long
    // Positions at the end of the last word where a burst may start, and the
    // errors so far in the frame at each position
    logic [7:0] may_start, none_wrong, one_wrong, two_lost;
    assign may_start = {
      dut.mayStart_7, dut.mayStart_6, dut.mayStart_5, dut.mayStart_4,
      dut.mayStart_3, dut.mayStart_2, dut.mayStart_1, dut.mayStart_0};
    assign none_wrong = {
      dut.lateStarts_framesLate_r_21, dut.lateStarts_framesLate_r_18,
      dut.lateStarts_framesLate_r_15, dut.lateStarts_framesLate_r_12,
      dut.lateStarts_framesLate_r_9, dut.lateStarts_framesLate_r_6,
      dut.lateStarts_framesLate_r_3, dut.lateStarts_framesLate_r};
    assign one_wrong = {
      dut.lateStarts_framesLate_r_22, dut.lateStarts_framesLate_r_19,
      dut.lateStarts_framesLate_r_16, dut.lateStarts_framesLate_r_13,
      dut.lateStarts_framesLate_r_10, dut.lateStarts_framesLate_r_7,
      dut.lateStarts_framesLate_r_4, dut.lateStarts_framesLate_r_1};
    assign two_lost = {
      dut.lateStarts_framesLate_r_23, dut.lateStarts_framesLate_r_20,
      dut.lateStarts_framesLate_r_17, dut.lateStarts_framesLate_r_14,
      dut.lateStarts_framesLate_r_11, dut.lateStarts_framesLate_r_8,
      dut.lateStarts_framesLate_r_5, dut.lateStarts_framesLate_r_2};
    first_start_inv u_first_inv (
      .on_q(u_first.on_q), .had_word(u_first.had_word), .waits(u_first.waits),
      .crowded_q(u_first.crowded_q), .vld_1(u_first.previous_valid),
      .high_1(u_first.high_1), .high_2(u_first.high_2), .found(dut.foundBurst),
      .start_waits(dut.startWaits), .crowded_held(dut.crowdedHeld),
      .last_group(dut.lastGroup), .last_ui(dut.lastUi),
      .groups_before(dut.groupsBefore),
      .clk, .rst, .may_start, .none_wrong, .one_wrong, .two_lost);
    aligner_bursts_inv u_bursts_inv (
      .on_q(u_bursts.on_q), .on(u_bursts.on), .ui(u_bursts.burst_count),
      .asked(u_bursts.iteration_count), .words(u_bursts.burst_words),
      .pos(u_bursts.word_in_burst), .over(u_bursts.bursts_over), .saw(u_bursts.burst_seen),
      .runs(u_bursts.u_remote.runs), .at(u_bursts.u_remote.at),
      .at_now(u_bursts.u_remote.word_start_ui),
      .at_next(u_bursts.u_remote.next_word_start_ui),
          .period(u_bursts.u_remote.burst_period_ui),
      .gap_now(u_bursts.u_remote.gap_now), .nth(u_bursts.u_remote.nth),
      .nth_now(u_bursts.u_remote.nth_now),
      .runs_now(u_bursts.u_remote.runs_now),
      .first_grid(u_bursts.first_burst_ui[2:0]),
      .older(u_bursts.u_remote.earlier_valid[SER_RATIO-1:0]),
      .wrong_q(u_bursts.u_remote.wrong_q[SER_RATIO-1:0]),
      .gap(u_bursts.u_remote.gap), .idle(u_bursts.idle_count),
      .hit(u_bursts.u_remote.group_has_wrong_ui),
          .near_q(u_bursts.u_remote.wrong_ui_near_start_q),
      .fresh_q(u_bursts.u_remote.first_word_of_test_q),
      .found(dut.foundBurst), .waits(dut.startWaits),
      .usable(dut.usable), .next_starts(dut.nextStarts),
      .late_starts({dut.lateStarts_7, dut.lateStarts_6, dut.lateStarts_5,
                    dut.lateStarts_4, dut.lateStarts_3, dut.lateStarts_2,
                    dut.lateStarts_1, dut.lateStarts_0}),
      .leaves(u_bursts.leaves), .at_once(u_bursts.at_once),
      .from_ui(u_bursts.mask_from_ui),
      .mask(u_bursts.mask), .want_vld(u_bursts.wanted_valid),
      .want_data(u_bursts.wanted_data), .prev_lane(u_bursts.prev_tracked_data),
      .out_lane(out_data[u_bursts.tracked_lane*SER_RATIO +:
                         SER_RATIO]),
      .prev_lane_kept(u_fv.kept_data[u_bursts.tracked_lane*(SER_RATIO-1) +:
                                     SER_RATIO-1]),
      .lane_data(u_bursts.tracked_data), .as_it_starts(dut.asItStarts),
      .no_word(dut.newBurst && dut.startInOldWindow), .shift(dut.shift),
      .prev_valid(dut.prevValid), .last_group(dut.lastGroup),
      .clk, .rst, .word_valid, .in_vld, .offset, .test_opens, .test_bursts,
      .test_ending, .test_two_left, .may_start, .none_wrong, .one_wrong,
      .two_lost, .out_vld);
  end
endmodule
bind MainbandRxAlignerView aligner_helpers u_helpers (.*);

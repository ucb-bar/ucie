// Helper invariants on the clock crossing of pl_error, which the full proofs
// require. None of them is a rule of the spec, and each is proven. Only the
// bind at the end of this file connects internal signals of the block.

module protocol_layer_error_crossing_inv (
  input logic clk,
  input logic rx_clk,
  input logic rst,
  input logic rx_rst,
  input logic [3:0] rx_edges_since_clk,
  input logic start_tracking,
  input logic error_tracked,
  input logic [2:0] cycles_since_error,
  input logic tracked_error_reported,
  input logic report_q,
  input logic [2:0] new_event_count,
  input logic [2:0] cycles_since_activity,
  input logic [1:0][3:0] pending_reports,
  input logic correctable_report_visible,

  // Each event inverts the next of eight bits
  input logic error_q,
  input logic [7:0] flips,
  input logic [7:0] sync_stage_1,
  input logic [7:0] sync_stage_2,
  input logic [7:0] seen,

  // Ring value that the last report covers
  input logic [7:0] reported,
  input logic report
);

  // Bits are set one after the other and then cleared in the same order, so
  // the ring has 16 positions
  function automatic logic [7:0] next_ring(input logic [7:0] ring);
    return {ring[6:0], !ring[7]};
  endfunction
  function automatic logic is_ring(input logic [7:0] ring);
    return $onehot(ring ^ next_ring(ring));
  endfunction
  function automatic logic [3:0] ring_position(input logic [7:0] ring);
    return ring[7] ? 4'd8 + 4'($countones(~ring)) : 4'($countones(ring));
  endfunction

  // Ring values at the last two edges of the control clock. The first stage of
  // each synchronizer holds one of the two.
  logic [7:0] flips_q, flips_q2;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {flips_q, flips_q2} <= '0;
    else {flips_q, flips_q2} <= {flips, flips_q};
  end
  wire [3:0] new_flip_count = ring_position(flips) - ring_position(flips_q);
  wire [3:0] previous_flip_count =
    ring_position(flips_q) - ring_position(flips_q2);

  assert_error_crossing_inv_ring_encoding_valid: assert property (
      disable iff (rst)
      is_ring(flips) && is_ring(flips_q) && is_ring(flips_q2)
  );

  // Event requires two edges, so there are at most four events in one
  // control clock cycle and eight in two cycles, and no bit changes twice in
  // that time
  assert_error_crossing_inv_rx_edge_count_bounded: assert property (
      disable iff (rst) rx_edges_since_clk <= 4'd8
  );

  assert_error_crossing_inv_new_flips_bounded: assert property (
      disable iff (rst)
      {new_flip_count, 1'b0} <= 5'(rx_edges_since_clk) + 5'(error_q)
  );

  assert_error_crossing_inv_previous_flips_bounded: assert property (
      disable iff (rst)
      previous_flip_count <= 4'd4
  );

  assert_error_crossing_inv_stage_1_holds_recent_ring: assert property (
      disable iff (rst)
      ((sync_stage_1 ^ flips_q) & (sync_stage_1 ^ flips_q2)) == '0
  );

  // No bit changes twice in two control clock cycles, so a bit that changed at
  // the last edge still has its old value in the second stage. The number of
  // changes in transit is then independent of the value that the first stage
  // captures.
  assert_error_crossing_inv_stage_2_keeps_old_value: assert property (
      disable iff (rst)
      ((sync_stage_2 ^ flips_q2) & (flips_q ^ flips_q2)) == '0
  );

  logic [7:0] tracked_ring;
  always_ff @(posedge rx_clk or posedge rx_rst) begin
    if (rx_rst) tracked_ring <= '0;
    else if (!error_tracked && start_tracking) tracked_ring <= next_ring(flips);
  end
  wire [7:0] tracked_bit_mask =
    tracked_ring ^ {!tracked_ring[0], tracked_ring[7:1]};
  wire [7:0] tracked_bit_value = tracked_ring & tracked_bit_mask;
  wire [3:0] tracked_position = ring_position(tracked_ring);
  wire [3:0] flips_since_tracked = ring_position(flips) - tracked_position;
  wire [3:0] flips_q_since_tracked = ring_position(flips_q) - tracked_position;
  wire [3:0] flips_q2_since_tracked =
    ring_position(flips_q2) - tracked_position;

  assert_error_crossing_inv_tracked_ring_valid: assert property (
      is_ring(tracked_ring)
  );

  assert_error_crossing_inv_tracked_event_is_new: assert property (
      disable iff (rst || rx_rst)
      error_tracked && cycles_since_error == 3'd0 |->
        flips_since_tracked < new_flip_count
  );

  assert_error_crossing_inv_tracked_age_one_bounded: assert property (
      disable iff (rst)
      cycles_since_error == 3'd1 |-> flips_q_since_tracked <= 4'd3
  );

  assert_error_crossing_inv_tracked_age_two_bounded: assert property (
      disable iff (rst)
      cycles_since_error == 3'd2 |-> flips_q2_since_tracked <= 4'd3
  );

  // Old value of the bit was present for two edges and reaches the report
  // side, and the new value follows it
  assert_error_crossing_inv_old_value_in_history: assert property (
      disable iff (rst || rx_rst)
      error_tracked && cycles_since_error == 3'd0 |->
        (flips_q & tracked_bit_mask) != tracked_bit_value &&
        (flips_q2 & tracked_bit_mask) != tracked_bit_value
  );

  assert_error_crossing_inv_old_value_in_stage_2: assert property (
      disable iff (rst)
      cycles_since_error == 3'd1 |->
        (sync_stage_2 & tracked_bit_mask) != tracked_bit_value
  );

  assert_error_crossing_inv_old_value_in_stage_3: assert property (
      disable iff (rst)
      cycles_since_error == 3'd2 |->
        (seen & tracked_bit_mask) != tracked_bit_value
  );

  assert_error_crossing_inv_new_value_in_history: assert property (
      disable iff (rst)
      cycles_since_error == 3'd2 |->
        (flips_q & tracked_bit_mask) == tracked_bit_value &&
        (flips_q2 & tracked_bit_mask) == tracked_bit_value
  );

  assert_error_crossing_inv_new_value_in_stage_2: assert property (
      disable iff (rst)
      cycles_since_error == 3'd3 |->
        (sync_stage_2 & tracked_bit_mask) == tracked_bit_value
  );

  assert_error_crossing_inv_new_value_in_stage_3: assert property (
      disable iff (rst)
      cycles_since_error == 3'd4 |->
        (seen & tracked_bit_mask) == tracked_bit_value
  );

  // Reports are separated by a gap, so a visible report started in this cycle
  assert_error_crossing_inv_report_is_one_cycle: assert property (
      disable iff (rst) report |-> !report_q
  );

  assert_error_crossing_inv_report_is_counted: assert property (
      disable iff (rst)
      cycles_since_error >= 3'd2 && report_q |-> tracked_error_reported
  );

  assert_error_crossing_inv_unreported_value_differs: assert property (
      disable iff (rst)
      cycles_since_error >= 3'd3 && !tracked_error_reported &&
        !(report && !report_q) |->
        (reported & tracked_bit_mask) != tracked_bit_value
  );

  // Number of changes in transit from the ring to the last report, including
  // repeated changes of a bit. Every report completes at least one of them.
  wire [5:0] flips_in_transit = 6'($countones(reported ^ seen)) +
    6'($countones(seen ^ sync_stage_2)) +
    6'($countones(sync_stage_2 ^ sync_stage_1)) +
    6'($countones(sync_stage_1 ^ flips_q));

  assert_error_crossing_inv_flips_match_events: assert property (
      disable iff (rst)
      new_flip_count == 4'(new_event_count)
  );

  assert_error_crossing_inv_transit_within_pending: assert property (
      disable iff (rst)
      cycles_since_activity <= 3'd4 && pending_reports[0] != '1 |->
        flips_in_transit <= 6'(pending_reports[0])
  );

  assert_error_crossing_inv_stage_1_settled: assert property (
      disable iff (rst)
      cycles_since_activity >= 3'd2 |->
        flips_q2 == flips_q && sync_stage_1 == flips_q
  );

  assert_error_crossing_inv_stage_2_settled: assert property (
      disable iff (rst)
      cycles_since_activity >= 3'd3 |-> sync_stage_2 == flips_q
  );

  assert_error_crossing_inv_stage_3_settled: assert property (
      disable iff (rst)
      cycles_since_activity >= 3'd4 |-> seen == flips_q
  );

  assert_error_crossing_inv_reported_settled: assert property (
      disable iff (rst)
      cycles_since_activity >= 3'd5 |-> reported == flips_q
  );

  assert_error_crossing_inv_correctable_not_behind: assert property (
      disable iff (rst)
      pending_reports[1] >= pending_reports[0]
  );

  assert_error_crossing_inv_reports_start_together: assert property (
      disable iff (rst)
      correctable_report_visible |-> report
  );

endmodule

bind ProtocolLayerView protocol_layer_error_crossing_inv u_error_inv (
  .clk, .rx_clk, .rst(dom_rst), .rx_rst,
  .rx_edges_since_clk(u_clocks.rx_edge_count - u_clocks.rx_edge_count_q),
  .start_tracking(u_fv.start_tracking_error &&
                  u_fv.g_bad_word_crosses.error_event),
  .error_tracked(u_fv.g_bad_word_crosses.error_tracked),
  .cycles_since_error(u_fv.g_bad_word_crosses.cycles_since_error),
  .tracked_error_reported(u_fv.g_bad_word_crosses.tracked_error_reported),
  .report_q(u_fv.g_bad_word_crosses.uncorrectable_report_q),
  .new_event_count(u_fv.g_bad_word_crosses.new_event_count),
  .cycles_since_activity(u_fv.g_bad_word_crosses.cycles_since_activity),
  .pending_reports(u_fv.g_bad_word_crosses.pending_reports_q),
  .correctable_report_visible(u_fv.g_bad_word_crosses.visible_reports[1]),
  .error_q(dut.plErrorCrossing.flips_REG),
  .flips(dut.plErrorCrossing.flips),
  .sync_stage_1({
    dut.plErrorCrossing.seen_REG_21,
    dut.plErrorCrossing.seen_REG_18,
    dut.plErrorCrossing.seen_REG_15,
    dut.plErrorCrossing.seen_REG_12,
    dut.plErrorCrossing.seen_REG_9,
    dut.plErrorCrossing.seen_REG_6,
    dut.plErrorCrossing.seen_REG_3,
    dut.plErrorCrossing.seen_REG}),
  .sync_stage_2({
    dut.plErrorCrossing.seen_REG_22,
    dut.plErrorCrossing.seen_REG_19,
    dut.plErrorCrossing.seen_REG_16,
    dut.plErrorCrossing.seen_REG_13,
    dut.plErrorCrossing.seen_REG_10,
    dut.plErrorCrossing.seen_REG_7,
    dut.plErrorCrossing.seen_REG_4,
    dut.plErrorCrossing.seen_REG_1}),
  .seen(dut.plErrorCrossing.seen),
  .reported(dut.plErrorCrossing.reported),
  .report(status_errUncorrectable));

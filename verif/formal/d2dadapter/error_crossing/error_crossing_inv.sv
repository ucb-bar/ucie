// Proof helpers for the crossing. None is a rule of the spec, and each is
// proven itself.

module error_crossing_inv (
  input logic clk,
  input logic rx_clk,
  input logic rst,
  input logic rearm,

  // Edges of the receive clock since the last edge of the control clock
  input logic [3:0] edges,

  // Event that the checker has picked
  input logic pick,
  input logic picked,
  input logic [2:0] age,
  input logic answered,
  input logic report_q,

  // Each event flips the next of eight bits
  input logic error_q,
  input logic [7:0] flips,

  // The three synchronizer flops of each bit
  input logic [7:0] first,
  input logic [7:0] second,
  input logic [7:0] seen,

  // Value that the last report was based on
  input logic [7:0] reported,
  input logic report,
  input logic checker_error_q
);

  // Bits are set one after the other and then cleared in the same order, so
  // the ring has 16 positions
  function automatic logic [7:0] next(input logic [7:0] ring);
    return {ring[6:0], !ring[7]};
  endfunction
  function automatic logic is_ring(input logic [7:0] ring);
    return $onehot(ring ^ next(ring));
  endfunction
  function automatic logic [3:0] place(input logic [7:0] ring);
    return ring[7] ? 4'd8 + 4'($countones(~ring)) : 4'($countones(ring));
  endfunction

  // Ring at the last two edges of the control clock. The first flop of each
  // synchronizer holds one of the two values.
  logic [7:0] last, before_last;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {last, before_last} <= '0;
    else {last, before_last} <= {flips, last};
  end
  wire [3:0] new_flips = place(flips) - place(last);
  wire [3:0] last_flips = place(last) - place(before_last);

  assert_error_crossing_inv_ring_encoding_valid: assert property (
    disable iff (rst)
    is_ring(flips) && is_ring(last) && is_ring(before_last));

  // Event needs two edges, so at most four fall into one control clock and
  // eight into two. No bit flips twice in that time.
  assert_error_crossing_inv_rx_edge_count_bounded: assert property (
    disable iff (rst) edges <= 4'd8);

  assert_error_crossing_inv_new_flips_bounded: assert property (
    disable iff (rst)
    {new_flips, 1'b0} <= 5'(edges) + 5'd1);

  assert_error_crossing_inv_previous_flips_bounded: assert property (
    disable iff (rst)
    last_flips <= 4'd4);

  assert_error_crossing_inv_stage_1_holds_recent_ring: assert property (
    disable iff (rst)
    ((first ^ last) & (first ^ before_last)) == '0);

  // Ring right after the picked event, the bit that flipped and its value
  logic [7:0] picked_ring;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) picked_ring <= '0;
    else if (!picked && pick) picked_ring <= next(flips);
  end
  wire [7:0] mask = picked_ring ^ {!picked_ring[0], picked_ring[7:1]};
  wire [7:0] value = picked_ring & mask;
  wire [3:0] picked_place = place(picked_ring);
  wire [3:0] flips_after = place(flips) - picked_place;
  wire [3:0] last_after = place(last) - picked_place;
  wire [3:0] before_last_after = place(before_last) - picked_place;

  assert_error_crossing_inv_tracked_ring_valid: assert property (
    is_ring(picked_ring));

  assert_error_crossing_inv_tracked_event_is_new: assert property (
    disable iff (rst)
    picked && age == 3'd0 |-> flips_after < new_flips);

  assert_error_crossing_inv_tracked_age_one_bounded: assert property (
    disable iff (rst)
    age == 3'd1 |-> last_after <= 4'd3);

  assert_error_crossing_inv_tracked_age_two_bounded: assert property (
    disable iff (rst)
    age == 3'd2 |-> before_last_after <= 4'd3);

  // Old value of the bit was stable for two edges and reaches the report
  // side, followed by the new value
  assert_error_crossing_inv_old_value_in_history: assert property (
    disable iff (rst)
    picked && age == 3'd0 |->
      (last & mask) != value && (before_last & mask) != value);

  assert_error_crossing_inv_old_value_in_stage_2: assert property (
    disable iff (rst)
    age == 3'd1 |-> (second & mask) != value);

  assert_error_crossing_inv_old_value_in_stage_3: assert property (
    disable iff (rst)
    age == 3'd2 |-> (seen & mask) != value);

  assert_error_crossing_inv_new_value_in_history: assert property (
    disable iff (rst)
    age == 3'd2 |->
      (last & mask) == value && (before_last & mask) == value);

  assert_error_crossing_inv_new_value_in_stage_2: assert property (
    disable iff (rst)
    age == 3'd3 |-> (second & mask) == value);

  assert_error_crossing_inv_new_value_in_stage_3: assert property (
    disable iff (rst)
    age == 3'd4 |-> (seen & mask) == value);

  // Reports have a gap between them, so each one starts in the clock in which
  // it is high
  assert_error_crossing_inv_report_is_one_cycle: assert property (
    disable iff (rst) report |-> !report_q);

  assert_error_crossing_inv_report_is_counted: assert property (
    disable iff (rst)
    age >= 3'd2 && report_q |-> answered);

  // Value therefore differs from the reported one, unless a report has
  // followed
  assert_error_crossing_inv_unreported_value_differs: assert property (
    disable iff (rst)
    age >= 3'd3 && !answered && !(report && !report_q) |->
      (reported & mask) != value);

  assert_error_crossing_inv_same_row: assert property (
    error_q == checker_error_q);

endmodule

bind ErrorCrossingView error_crossing_inv u_inv (
  .clk, .rx_clk, .rst, .rearm,
  .edges(u_fv.rx_edges - u_fv.rx_seen),
  .pick(u_fv.pick_error && u_fv.new_error), .picked(u_fv.picked),
  .age(u_fv.age), .answered(u_fv.answered), .report_q(u_fv.report_q),
  .error_q(dut.flips_REG), .checker_error_q(u_fv.error_q),
  .flips(dut.flips),
  .first({dut.seen_REG_21, dut.seen_REG_18, dut.seen_REG_15,
          dut.seen_REG_12, dut.seen_REG_9, dut.seen_REG_6,
          dut.seen_REG_3, dut.seen_REG}),
  .second({dut.seen_REG_22, dut.seen_REG_19, dut.seen_REG_16,
           dut.seen_REG_13, dut.seen_REG_10, dut.seen_REG_7,
           dut.seen_REG_4, dut.seen_REG_1}),
  .seen(dut.seen), .reported(dut.reported), .report);

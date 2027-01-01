// Proof helpers for the pointers of the queue and the distances between them.
// They have no clock, as they hold for any clock edge.

module flit_record_queue_inv (
  input logic clk,
  input logic rx_clk,
  input logic rst,
  input logic out_valid,
  input logic keeps_rate,
  input logic [5:0] ins,
  input logic [5:0] outs,
  input logic [5:0] rx_edges,
  input logic [5:0] rx_base,
  input logic [5:0] any_place,
  input logic any_known,
  input logic [21:0] any_record,

  input logic [5:0] write,
  input logic [5:0] written,
  input logic [5:0] read,

  // The three synchronizer flops of each bit
  input logic [5:0] first,
  input logic [5:0] second,
  input logic [5:0] seen,

  // For a source above the rate
  input logic [6:0] wide_ins,
  input logic [6:0] wide_reads,
  input logic lost,
  input logic told,
  input logic [3:0] lost_for,
  input logic is_full,
  input logic [3:0] fast_edges,
  input logic [3:0] fast_seen
);

  // Place of the picked record, as the compiler gives each field a name of
  // its own
  logic [21:0] stored[16];
  `define RQ_RECORD(n) assign stored[n] = { \
    FlitRecordQueueView.dut.records_``n``_hasAck, \
    FlitRecordQueueView.dut.records_``n``_isNak, \
    FlitRecordQueueView.dut.records_``n``_number, \
    FlitRecordQueueView.dut.records_``n``_good, \
    FlitRecordQueueView.dut.records_``n``_nak, \
    FlitRecordQueueView.dut.records_``n``_ackDue, \
    FlitRecordQueueView.dut.records_``n``_inStep, \
    FlitRecordQueueView.dut.records_``n``_epoch};
  `RQ_RECORD(0)
  `RQ_RECORD(1)
  `RQ_RECORD(2)
  `RQ_RECORD(3)
  `RQ_RECORD(4)
  `RQ_RECORD(5)
  `RQ_RECORD(6)
  `RQ_RECORD(7)
  `RQ_RECORD(8)
  `RQ_RECORD(9)
  `RQ_RECORD(10)
  `RQ_RECORD(11)
  `RQ_RECORD(12)
  `RQ_RECORD(13)
  `RQ_RECORD(14)
  `RQ_RECORD(15)
  wire [21:0] any_stored = stored[any_place[3:0]];

  function automatic logic [5:0] gray(input logic [5:0] n);
    return n ^ {1'b0, n[5:1]};
  endfunction
  function automatic logic is_mix(input logic [5:0] bits,
      input logic [5:0] a, input logic [5:0] b);
    return ((bits ^ gray(a)) & (bits ^ gray(b))) == '0;
  endfunction

  // Records read so far, and the write counts at the last edges of `clk`
  logic [5:0] reads, w1, w2, w3, w4;
  assign reads = outs + 6'(out_valid);

  // Read count of a reader without delay
  logic [5:0] base;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {base, w1, w2, w3, w4} <= '0;
    else {base, w1, w2, w3, w4} <= {base + 6'(base != ins), ins, w1, w2, w3};
  end

  assert_record_queue_inv_write: assert property (
    disable iff (rst || !keeps_rate)
    write == ins && written == gray(ins));

  assert_record_queue_inv_read: assert property (
    disable iff (rst || !keeps_rate)
    read == reads);

  assert_record_queue_inv_write_count_bounded_by_edges: assert property (
    disable iff (rst || !keeps_rate)
    6'(ins - base) <= 6'(rx_edges - rx_base) &&
    6'(rx_edges - rx_base) <= 6'd4);

  // Each older value can lack one more edge of `clk`
  assert_record_queue_inv_pointers_ordered: assert property (
    disable iff (rst || !keeps_rate)
    6'(ins - w1) <= 6'(ins - base) && 6'(w1 - base) <= 6'd4 &&
    6'(w2 + 6'd1 - base) <= 6'd5 && 6'(w3 + 6'd2 - base) <= 6'd6 &&
    6'(w4 + 6'd3 - base) <= 6'd7 && 6'(w1 - w2) <= 6'd5 &&
    6'(w2 - w3) <= 6'd5 && 6'(w3 - w4) <= 6'd5);

  assert_record_queue_inv_synchronized_pointer_is_old_or_new: assert property (
    disable iff (rst || !keeps_rate)
    is_mix(first, w1, w2) && is_mix(second, w2, w3) && is_mix(seen, w3, w4));

  assert_record_queue_inv_read_count_near_synchronized_write: assert property (
    disable iff (rst || !keeps_rate)
    6'(w4 - reads) <= 6'd10);

  // Synchronizer is three edges late, and a bit that arrives late can make
  // the queue look empty. The looser bounds help to prove the tight one.
  for (genvar k = 7; k < 10; k++) begin : g_bound
    assert_record_queue_inv_read_lag_bounded: assert property (
      disable iff (rst || !keeps_rate)
      6'(base + 6'd3 - reads) <= 6'(k + 3));
  end

  // Record stays in its place until it is read
  assert_record_queue_inv_tracked_record_stored: assert property (
    disable iff (rst || !keeps_rate)
    6'(any_place - outs) < 6'(ins - outs) |->
    any_known && (any_place == outs && out_valid ||
      any_stored == any_record));

  //////////////////////////
  // Pointers at any rate //
  //////////////////////////
  // The low bits of `seen` can have any value while many records arrive at
  // once. The block of eight that it points to changes by one, and so by one
  // bit, and is correct.
  logic [6:0] v1, v2, v3, v4;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {v1, v2, v3, v4} <= '0;
    else {v1, v2, v3, v4} <= {wide_ins, v1, v2, v3};
  end

  assert_record_queue_inv_pointers_match_counts: assert property (
    disable iff (rst)
    write == wide_ins[5:0] && written == gray(wide_ins[5:0]) &&
    read == wide_reads[5:0]);

  assert_record_queue_inv_writes_per_stage_within_edges: assert property (
    disable iff (rst)
    7'(wide_ins - v1) <= 7'(4'(fast_edges - fast_seen)) &&
    4'(fast_edges - fast_seen) <= 4'd8 && 7'(v1 - v2) <= 7'd8 &&
    7'(v2 - v3) <= 7'd8 && 7'(v3 - v4) <= 7'd8);

  assert_record_queue_inv_synchronized_bits_old_or_new: assert property (
    disable iff (rst)
    is_mix(first, v1[5:0], v2[5:0]) && is_mix(second, v2[5:0], v3[5:0]) &&
    is_mix(seen, v3[5:0], v4[5:0]));

  // Read pointer never passes the write pointer, and the distance is
  // reported before it reaches 20
  assert_record_queue_inv_unreported_distance_below_20: assert property (
    disable iff (rst)
    told || is_full || 7'(v4 - wide_reads) < 7'd20);

  assert_record_queue_inv_overflow_already_reported: assert property (
    disable iff (rst)
    FlitRecordQueueView.dut.io_overflow_REG |-> told);

  // After a record is lost, the distance shrinks by the reads until the write
  // is visible. From then on it grows, or `seen` is exact and the loss is
  // reported.
  wire [4:0][6:0] shown = {v4, v3, v2, v1, wide_ins};
  for (genvar n = 0; n <= 4; n++) begin : g_lost
    assert_record_queue_inv_shown_distance_after_loss: assert property (
      disable iff (rst)
      lost && !told && !is_full && lost_for == 4'(n) |->
      7'(shown[n] - wide_reads) >= 7'(16 - n));
  end

  assert_record_queue_inv_distance_grows_until_reported: assert property (
    disable iff (rst)
    lost && !told && !is_full && lost_for > 4'd4 |->
    7'(v4 - wide_reads) >= 7'(8 + lost_for));

endmodule

bind FlitRecordQueueView flit_record_queue_inv u_inv (
  .clk, .rx_clk, .rst, .out_valid, .keeps_rate(u_fv.keeps_rate),
  .ins(u_fv.ins), .outs(u_fv.outs),
  .rx_edges(u_fv.rx_edges), .rx_base(u_fv.rx_base),
  .any_place(u_fv.any_place), .any_known(u_fv.any_known),
  .any_record(u_fv.any_record),
  .write(dut.write), .written(dut.written), .read(dut.read),
  .first({dut.seen_REG_15, dut.seen_REG_12, dut.seen_REG_9, dut.seen_REG_6,
      dut.seen_REG_3,
          dut.seen_REG}),
  .second({dut.seen_REG_16, dut.seen_REG_13, dut.seen_REG_10, dut.seen_REG_7,
      dut.seen_REG_4,
           dut.seen_REG_1}),
  .seen(dut.seen),
  .wide_ins(u_fv.wide_ins), .wide_reads(u_fv.wide_reads), .lost(u_fv.lost),
  .told(u_fv.told), .lost_for(u_fv.lost_for), .is_full(dut.isFull),
  .fast_edges(u_fv.fast_edges), .fast_seen(u_fv.fast_seen));

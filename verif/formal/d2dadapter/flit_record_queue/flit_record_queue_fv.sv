// Checks that each record of the receive side appears on the transmit clock
// once, complete and in order, even if the receive clock stops right after it.

module flit_record_queue_fv (
  input logic clk,
  input logic rx_clk,
  input logic rst,
  input logic in_valid,
  input logic in_bits_hasAck,
  input logic in_bits_isNak,
  input logic [7:0] in_bits_number,
  input logic [7:0] in_bits_good,
  input logic in_bits_nak,
  input logic in_bits_ackDue,
  input logic in_bits_inStep,
  input logic in_bits_epoch,
  input logic out_valid,
  input logic out_bits_hasAck,
  input logic out_bits_isNak,
  input logic [7:0] out_bits_number,
  input logic [7:0] out_bits_good,
  input logic out_bits_nak,
  input logic out_bits_ackDue,
  input logic out_bits_inStep,
  input logic out_bits_epoch,
  input logic overflow
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  wire [21:0] in_record = {in_bits_hasAck, in_bits_isNak, in_bits_number,
    in_bits_good, in_bits_nak, in_bits_ackDue, in_bits_inStep, in_bits_epoch};
  wire [21:0] out_record = {out_bits_hasAck, out_bits_isNak, out_bits_number,
    out_bits_good, out_bits_nak, out_bits_ackDue, out_bits_inStep,
    out_bits_epoch};

  // Both dies run from one reference clock, so over a long time the receive
  // clock has no more edges than the local clock. For a short time it can lead
  // by what the phase and the FIFO of the PHY allow. A flit may end on every
  // edge.
  localparam int MAX_LEAD = 4;

  // PHY of another vendor may deliver words much faster. The undriven flop
  // selects one of the two cases, and the ordering rules need the one with the
  // bounded rate.
  logic keeps_rate;
  always_ff @(posedge clk) keeps_rate <= keeps_rate;

  // Counts are never 64 apart, so six bits are enough
  logic [5:0] rx_edges, rx_base;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) rx_edges <= '0;
    else rx_edges <= rx_edges + 1'b1;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rx_base <= '0;
    else if (rx_base != rx_edges) rx_base <= rx_base + 1'b1;
  end

  assume_record_queue_rx_clock_lead_bounded: assume property (@(posedge rx_clk)
    keeps_rate |-> 6'(rx_edges - rx_base) < 6'(MAX_LEAD));

  // Records written and records read
  localparam int PLACES = 16;
  logic [5:0] ins, outs;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) ins <= '0;
    else if (in_valid) ins <= ins + 1'b1;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) outs <= '0;
    else if (out_valid) outs <= outs + 1'b1;
  end
  wire [5:0] waiting = ins - outs;

  // Record is written only to a place that has been read
  assert_record_queue_never_full: assert property (@(posedge rx_clk)
    keeps_rate && in_valid |-> waiting < 6'(PLACES));

  // With a flit on every edge, which is more than any width delivers, some
  // places remain free
  localparam int MOST = 12;

  assert_record_queue_entries_within_bound: assert property (
    keeps_rate |-> waiting <= 6'(MOST));

  assert_record_queue_no_output_when_empty: assert property (
      keeps_rate && out_valid |-> waiting != 0
  );

  assert_record_queue_overflow_only_when_full: assert property (
    keeps_rate |-> !overflow);

  // Undriven flop selects any one place in the order and keeps it
  logic [5:0] any_place;
  always_ff @(posedge clk) any_place <= any_place;
  logic [21:0] any_record;
  logic any_known;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) any_known <= 1'b0;
    else if (in_valid && ins == any_place) any_known <= 1'b1;
  end
  always_ff @(posedge rx_clk) begin
    if (in_valid && ins == any_place) any_record <= in_record;
  end

  assert_record_queue_in_order: assert property (
      keeps_rate && out_valid && outs == any_place |->
      any_known && out_record == any_record
  );

  // No record waits for more receive edges. The synchronizer, the read and the
  // records ahead of it take some local clocks.
  localparam int SOON = 6 + MAX_LEAD;
  logic [3:0] waited;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) waited <= '0;
    else if (waiting == 0 || out_valid) waited <= '0;
    else if (waited != '1) waited <= waited + 1'b1;
  end

  assert_record_queue_record_delivered_in_time: assert property (
    keeps_rate |-> int'(waited) <= SOON);

  ///////////////////////////
  // Source above the rate //
  ///////////////////////////
  // At most this many receive edges fall into one control clock, each with the
  // end of a flit, as in error_crossing. At 32 GT/s and a ratio of 8 there are
  // five.
  localparam int MOST_AT_ONCE = 8;
  logic [3:0] fast_edges, fast_seen;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) fast_edges <= '0;
    else fast_edges <= fast_edges + 4'd1;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) fast_seen <= '0;
    else fast_seen <= fast_edges;
  end

  assume_record_queue_at_most_8_writes_per_read_clock: assume property (
    @(posedge rx_clk)
    4'(fast_edges - fast_seen) < 4'(MOST_AT_ONCE));

  // Set once a record overwrites one that wasn't read yet
  logic [6:0] wide_ins, wide_reads;
  logic lost;
  always_ff @(posedge rx_clk or posedge rst) begin
    if (rst) {wide_ins, lost} <= '0;
    else if (in_valid) begin
      wide_ins <= wide_ins + 7'd1;
      if (7'(wide_ins - wide_reads) >= 7'(PLACES)) lost <= 1'b1;
    end
  end
  wire reads_on = FlitRecordQueueView.dut.some;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) wide_reads <= '0;
    else wide_reads <= wide_reads + 7'(reads_on);
  end
  logic told;
  logic [3:0] lost_for;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {told, lost_for} <= '0;
    end else begin
      told <= told || overflow;
      lost_for <= !lost || told || overflow ? '0 :
        lost_for + 4'(lost_for != '1);
    end
  end

  // Write is visible up to four clocks later. A single write in its clock is
  // visible with its exact pointer, and a lost record is then at least 12
  // places ahead. With up to eight writes in a clock the bits of the pointer
  // can arrive apart, and the visible value is up to 7 below the last value and
  // up to 15 above.
  //
  // Distances from 12 to 55 count as lost, so a distance from 19 to 40 is
  // certainly reported. This range is wider than eight, so the source can't
  // skip it. A pointer with one bit less has no such range. The limit covers
  // the clocks until the write is visible and until the distance is reached.
  localparam int TOLD_CLOCKS = 12;

  assert_record_queue_overflow_reported: assert property (
    lost_for <= 4'(TOLD_CLOCKS));

  // Input has no sequence number of 0, so the output has none
  assume_record_queue_record_numbers_not_zero: assume property (
    @(posedge rx_clk)
    in_valid |-> in_bits_good != 0 && (!in_bits_hasAck || in_bits_number != 0));

  assert_retry_tx_record_number: assert property (
      keeps_rate && out_valid && out_bits_hasAck |-> out_bits_number != 0
  );

  assert_retry_tx_record_good: assert property (
      keeps_rate && out_valid |-> out_bits_good != 0
  );

  cover_record_queue_overflow: cover property (lost && overflow);

  cover_record_queue_back_to_back_records: cover property (
    keeps_rate && out_valid [*4]);

  cover_record_queue_entries_within_bound: cover property (
    keeps_rate && waiting >= 6'(MAX_LEAD + 4));

  cover_record_queue_pointer_wraps: cover property (
      keeps_rate && out_valid && outs == 6'(PLACES + 1)
  );

endmodule

bind FlitRecordQueueView flit_record_queue_fv u_fv (.*);

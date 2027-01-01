// Queue that transfers received words to the chip clock. The chip gets each
// word once and in order, up to a LinkError. A LinkError can shut the receive
// path on the same rx_clk edge that delivers a word, and the flops that count
// the word may then disagree about it. The chip must never see any result of
// that disagreement.

module ucie_rx_queue_fv
  import verif_cfg_pkg::*;
#(
  localparam int PtrBits = $clog2(DEPTH) + 1
) (
  input logic clk,
  input logic rx_clk,
  input logic chip_clk,
  input logic rst,
  input logic chip_rst,
  input logic rx_rst,

  input logic in_valid,
  input logic [WORD_BITS-1:0] in_bits,
  input logic out_valid,
  input logic out_ready,
  input logic [WORD_BITS-1:0] out_bits,
  input logic overflow,

  input logic drop_next,
  input logic clear_next,
  input logic drop,
  input logic clear,

  // Write side. setup.tcl frees the three next values, so that the model of
  // a torn edge below can drive them.
  input logic enq_ready,
  input logic reader_is_up,
  input logic writer_is_up,

  // Queue's own read side, before `drop`
  input logic leave_valid,
  input logic word_leaves,
  input logic [PtrBits-1:0] count,
  input logic [PtrBits-1:0] write_gray,
  input logic [PtrBits-1:0] read_gray,
  input logic [PtrBits-1:0] count_next,
  input logic [PtrBits-1:0] gray_next,
  input logic ready_next
);

  default clocking cb @(posedge chip_clk); endclocking
  default disable iff (chip_rst);

  wire controller_rst = rst || chip_rst;

  // No word has arrived since the queue last restarted
  logic is_unused;

  ////////////////
  // Torn edges //
  ////////////////

  function automatic logic [PtrBits-1:0] to_gray(input logic [PtrBits-1:0] v);
    return v ^ (v >> 1);
  endfunction

  // Free. Whether the valid is captured while it changes on this edge, and
  // which bits then see the word
  logic torn;
  logic [PtrBits-1:0] sees_word_count, sees_word_gray;

  wire word_taken = in_valid && !overflow && enq_ready;
  wire [PtrBits-1:0] without_word = reader_is_up ? count : '0;
  wire [PtrBits-1:0] with_word = reader_is_up ? count + PtrBits'(1) : '0;
  wire [PtrBits-1:0] count_kept = word_taken ? with_word : without_word;

  assume_count: assume property (@(posedge rx_clk) disable iff (1'b0)
    count_next == (torn ? with_word & sees_word_count |
                          without_word & ~sees_word_count : count_kept));

  assume_gray: assume property (@(posedge rx_clk) disable iff (1'b0)
    gray_next == (torn ? to_gray(with_word) & sees_word_gray |
                         to_gray(without_word) & ~sees_word_gray :
                         to_gray(count_kept)));
  localparam logic [PtrBits-1:0] Full = {2'b11, {(PtrBits - 2){1'b0}}};

  assume_ready: assume property (@(posedge rx_clk) disable iff (1'b0)
    torn || ready_next ==
      (reader_is_up && gray_next != (read_gray ^ Full)));

  // setup.tcl cuts the design's own logic for these three, so prove.tcl shows
  // in a task without the cut that it does the same
  assert_next_count: assert property (@(posedge rx_clk) disable iff (1'b0)
    !torn |-> count_next == count_kept);

  assert_next_gray: assert property (@(posedge rx_clk) disable iff (1'b0)
    !torn |-> gray_next == to_gray(count_kept));

  assert_next_ready: assert property (@(posedge rx_clk) disable iff (1'b0)
    ready_next == (reader_is_up && gray_next != (read_gray ^ Full)) || torn);

  // Edge is torn only when the receive path of `drop` falls, so at the rise
  // of `drop` or later. Checked after the edge, as both may change at once.
  logic was_torn;
  wire write_side_restarts = rx_rst || clear;
  always_ff @(posedge rx_clk or posedge write_side_restarts) begin
    if (write_side_restarts) was_torn <= 1'b0;
    else was_torn <= was_torn || torn;
  end

  assume_torn_by_link_error: assume property (
      @(posedge clk or posedge rx_clk or posedge chip_clk) disable iff (rx_rst)
      was_torn && !clear |-> drop
  );

  assume_no_torn_edge_later: assume property (@(posedge rx_clk)
    disable iff (rx_rst) clear || is_unused && !in_valid |-> !torn);

  // Path shuts only once, so the torn edge is the last one with a word
  // (`assert_mainband_rx_gate_output_closed_on_rx_edges` of mainband_rx_gate)
  assume_torn_edge_is_last: assume property (@(posedge rx_clk)
    disable iff (rx_rst) was_torn |-> !torn && !in_valid);

  ////////////////////////////
  // Controller assumptions //
  ////////////////////////////

  // `drop` surrounds `clear`, and the next word arrives no earlier than the end
  // of `drop`. rdi_controller and logical_phy prove both.
  assume_drop_with_clear: assume property (@(posedge clk)
    disable iff (controller_rst) clear_next |-> drop && drop_next);
  wire starts_over = clear || controller_rst;
  always_ff @(posedge rx_clk or posedge starts_over) begin
    if (starts_over) is_unused <= 1'b1;
    else if (in_valid) is_unused <= 1'b0;
  end

  assume_drop_until_clear: assume property (@(posedge clk)
    disable iff (controller_rst) drop && !is_unused && !clear |-> drop_next);

  // Software sets how long LinkError lasts, so `clear` can be as short as one
  // clock
  localparam int LeastEdges = 8;

  // Counts alternating edges of the chip clock and rx_clk since the restart
  localparam int Turns = 6;
  logic [Turns:0] turn_done;
  logic [Turns-1:0][3:0] turn_age;
  assign turn_done[0] = 1'b1;
  for (genvar i = 0; i < Turns; i++) begin : g_turn
    wire turn_clk = i % 2 == 0 ? chip_clk : rx_clk;
    always_ff @(posedge turn_clk or posedge starts_over) begin
      if (starts_over) turn_age[i] <= '0;
      else if (turn_done[i] && !turn_done[i+1]) begin
        turn_age[i] <= turn_age[i] + 4'd1;
      end
    end
    assign turn_done[i+1] = turn_age[i] == 4'(LeastEdges);
  end

  // The two sides of the queue complete their handshake after a reset. No word
  // arrives before that, as training takes far longer.
  wire is_up = turn_done[2] && reader_is_up && enq_ready && writer_is_up;

  assume_word_after_training: assume property (@(posedge rx_clk)
    disable iff (1'b0) in_valid && (is_unused || rx_rst) |->
      is_up && !clear && !rx_rst);

  assume_drop_until_trained: assume property (@(posedge clk)
    disable iff (controller_rst) drop && !drop_next |-> is_up);

  assert_queue_comes_up: assert property (@(posedge rx_clk)
    disable iff (rx_rst) turn_done[Turns] && is_unused |-> is_up);

  assume_first_word: assume property (@(posedge rx_clk)
    disable iff (rx_rst) in_valid && is_unused |-> !drop);

  ///////////
  // Words //
  ///////////

  // Counts the chip clock edges since `drop` rose. After three flops and one
  // late capture nothing is output any more.
  localparam int StopEdges = 4;
  logic [2:0] stop_age;
  wire not_stopping = !drop || chip_rst;
  always_ff @(posedge chip_clk or posedge not_stopping) begin
    if (not_stopping) stop_age <= '0;
    else if (stop_age != 3'(StopEdges)) stop_age <= stop_age + 3'd1;
  end
  wire has_stopped = stop_age == 3'(StopEdges);

  // Counted continuously, so the difference is the number of words in the
  // queue. Words that a LinkError leaves in it are discarded.
  logic [PtrBits:0] received, passed_on;
  always_ff @(posedge rx_clk or posedge chip_rst) begin
    if (chip_rst) received <= '0;
    else if (word_taken && !torn && !rx_rst) begin
      received <= received + (PtrBits + 1)'(1);
    end
  end
  always_ff @(posedge chip_clk or posedge chip_rst) begin
    if (chip_rst) passed_on <= '0;
    else if (has_stopped) passed_on <= received;
    else if (out_valid && out_ready) begin
      passed_on <= passed_on + (PtrBits + 1)'(1);
    end
  end
  wire [PtrBits:0] waiting = received - passed_on;

  assert_stops_at_link_error: assert property (has_stopped |-> !out_valid);

  assert_no_word_invented: assert property (out_valid |-> waiting != '0);

  // One arbitrary word and its count
  logic watch, is_watching;
  logic [PtrBits:0] watched_count;
  logic [WORD_BITS-1:0] watched_word;
  always_ff @(posedge rx_clk or posedge chip_rst) begin
    if (chip_rst) is_watching <= 1'b0;
    else if (watch && word_taken && !torn && !rx_rst && !is_watching) begin
      is_watching <= 1'b1;
      watched_count <= received;
      watched_word <= in_bits;
    end
  end
  logic is_past;
  always_ff @(posedge chip_clk or posedge chip_rst) begin
    if (chip_rst) is_past <= 1'b0;
    else if (is_watching && (has_stopped ||
             out_valid && out_ready && passed_on == watched_count)) begin
      is_past <= 1'b1;
    end
  end

  assert_word_unchanged: assert property (
      out_valid && is_watching && !is_past && passed_on == watched_count |->
        out_bits == watched_word
  );

  // Word reaches the chip after three flops and the out_valid flop, plus one
  // edge for each late capture. The late capture model is loose when words
  // arrive faster than the chip clock edges.
  localparam int MostEdges = 8;
  logic [3:0] wait_age;
  always_ff @(posedge chip_clk or posedge chip_rst) begin
    if (chip_rst) wait_age <= '0;
    else if (waiting == '0 || out_valid || drop) wait_age <= '0;
    else if (wait_age != '1) wait_age <= wait_age + 4'd1;
  end

  assert_word_comes: assert property (wait_age <= 4'(MostEdges));

  //////////////
  // Overflow //
  //////////////

  // Queue content since the last restart, including dropped words. Free
  // space appears on the write side after RoomEdges of its own edges.
  localparam int RoomEdges = 5;
  logic [PtrBits:0] put_in, taken_out;
  logic [RoomEdges-1:0][PtrBits:0] taken_out_before;
  always_ff @(posedge rx_clk or posedge starts_over) begin
    if (starts_over) begin
      put_in <= '0;
      taken_out_before <= '0;
    end else begin
      if (word_taken) put_in <= put_in + (PtrBits + 1)'(1);
      taken_out_before <= {taken_out_before[RoomEdges-2:0], taken_out};
    end
  end
  always_ff @(posedge chip_clk or posedge starts_over) begin
    if (starts_over) taken_out <= '0;
    else if (word_leaves && !is_unused) begin
      taken_out <= taken_out + (PtrBits + 1)'(1);
    end
  end
  wire [PtrBits:0] seen_held = put_in - taken_out_before[RoomEdges-1];

  assert_overflow_is_real: assert property (@(posedge rx_clk)
    disable iff (rx_rst || chip_rst)
    in_valid && !enq_ready && !overflow |->
      seen_held >= (PtrBits + 1)'(DEPTH));

  // Unwanted words are still read out of the queue
  assert_drains_while_dropped: assert property (
      has_stopped && leave_valid |-> word_leaves
  );

  // Every lost word is reported to the chip. That no later word is accepted
  // after it is covered by assert_next_count.
  assert_loss_reported: assert property (@(posedge rx_clk)
    disable iff (rx_rst || chip_rst) in_valid && !enq_ready |=> overflow);

  assert_overflow_stays: assert property (@(posedge rx_clk)
    disable iff (rx_rst || chip_rst) overflow |=> overflow);

  ////////////
  // Covers //
  ////////////

  cover_full: cover property (waiting == (PtrBits + 1)'(DEPTH));

  cover_overflow: cover property (overflow);

  // Write count is wrong, and LinkError hides it
  cover_torn: cover property (@(posedge rx_clk)
    disable iff (rx_rst) torn && in_valid ##1
      write_gray != to_gray(count) && drop);

  // Word after a LinkError that tore an edge
  logic had_torn;
  always_ff @(posedge rx_clk or posedge controller_rst) begin
    if (controller_rst) had_torn <= 1'b0;
    else had_torn <= had_torn || torn && in_valid;
  end

  cover_word_after_link_error: cover property (
      had_torn && !drop && out_valid && out_ready
  );

  cover_word_at_the_last_edge: cover property (
      drop && stop_age == 3'(StopEdges - 1) && out_valid
  );

  cover_controller_reset_alone: cover property (
      rst && !chip_rst && waiting != '0 ##[1:$] !rst && !drop && out_valid
  );

endmodule

bind UcieRxQueueView ucie_rx_queue_fv u_fv (
  .enq_ready(dut.queue.source.io_enq_ready_0),
  .reader_is_up(dut.queue.source.sink_ready),
  .writer_is_up(dut.queue.sink.source_ready),
  .leave_valid(dut.queue.sink.io_deq_valid_0),
  .word_leaves(dut.queue.sink.io_deq_valid_0 && dut.queue.sink.io_deq_ready_0),
  .count(dut.queue.source.widx_widx_bin),
  .write_gray(dut.queue.source.widx_gray),
  .read_gray(dut.queue.source._ridx_ridx_gray_io_q),
  .count_next(dut.queue.source.widx_incremented),
  .gray_next(dut.queue.source.widx),
  .ready_next(dut.queue.source.ready),
  .*);

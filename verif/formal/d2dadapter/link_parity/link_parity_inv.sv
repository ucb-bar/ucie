// Proof helpers that relate the counts and sums of both sides to the model of
// the spec. The rules depend on them.

module link_parity_inv
  import verif_cfg_pkg::*;
#(
  localparam int BEATS = 256 / N_BYTES
) (
  input logic clk,
  input logic rst,
  input logic rx_clear,
  input logic tx_on,
  input logic [2:0] tx_inserts,
  input logic rx_on,
  input logic [2:0] rx_inserts,
  input logic [63:0] rx_errors
);

  default clocking cb @(posedge clk); endclocking

  wire [5:0] lane = LinkParityView.u_fv.lane;

  // Insert size is the one with which the count began
  wire stands = tx_on && !LinkParityView.u_fv.tx_moved &&
    LinkParityView.u_fv.fits(tx_inserts);
  logic [BEATS-1:0][N_BYTES-1:0] tx_sums, rx_sums;
  logic [1:0] tx_beat, rx_beat, tx_waits_at;
  if (BEATS == 4) begin : g_four
    assign tx_sums = {LinkParityView.tx.sums_3, LinkParityView.tx.sums_2,
      LinkParityView.tx.sums_1, LinkParityView.tx.sums_0};
    assign rx_sums = {LinkParityView.rx.sums_3, LinkParityView.rx.sums_2,
      LinkParityView.rx.sums_1, LinkParityView.rx.sums_0};
  end else if (BEATS == 2) begin : g_two
    assign tx_sums = {LinkParityView.tx.sums_1, LinkParityView.tx.sums_0};
    assign rx_sums = {LinkParityView.rx.sums_1, LinkParityView.rx.sums_0};
  end else begin : g_one
    assign tx_sums = LinkParityView.tx.sums_0;
    assign rx_sums = LinkParityView.rx.sums_0;
  end
  if (BEATS > 1) begin : g_beats
    assign tx_beat = 2'(LinkParityView.tx.beat);
    assign rx_beat = 2'(LinkParityView.rx.beat);
    assign tx_waits_at = 2'(LinkParityView.tx.waitingAt);
  end else assign {tx_beat, rx_beat, tx_waits_at} = '0;

  function automatic logic [18:0] bytes(input logic [2:0] code,
      input logic is_parity, input logic [9:0] round, input logic [1:0] beat);
    return (is_parity ? '0 : {3'b000, round, 6'b000000} << code) +
      (19'(beat) << $clog2(N_BYTES));
  endfunction

  assert_link_parity_inv_tx_count_matches_reference: assert property (
    disable iff (rst) stands |->
    LinkParityView.u_fv.tx_sent == bytes(tx_inserts,
      LinkParityView.tx.isParity, LinkParityView.tx.round, tx_beat));

  assert_link_parity_inv_tx_position_matches_reference: assert property (
    disable iff (rst) stands |->
    (9'(tx_beat) << $clog2(N_BYTES)) < (9'd64 << tx_inserts));

  assert_link_parity_inv_tx_state_cleared_when_disabled: assert property (
    disable iff (rst)
    ##1 $past(!tx_on) |-> tx_beat == 0 && LinkParityView.tx.round == 0 &&
    LinkParityView.u_fv.tx_sent == 0);

  assert_link_parity_inv_tx_parity_due_matches_reference: assert property (
    disable iff (rst)
    LinkParityView.u_fv.tx_due == LinkParityView.tx.isParity);

  assert_link_parity_inv_rx_count_matches_reference: assert property (
    disable iff (rst || rx_clear)
    LinkParityView.u_fv.rx_sent == bytes(rx_inserts,
      LinkParityView.rx.isParity, LinkParityView.rx.round, rx_beat));

  assert_link_parity_inv_rx_position_matches_reference: assert property (
    disable iff (rst || rx_clear)
    rx_on ? (9'(rx_beat) << $clog2(N_BYTES)) < (9'd64 << rx_inserts) :
    rx_beat == 0 && LinkParityView.rx.round == 0 &&
    !LinkParityView.rx.isParity);

  assert_link_parity_inv_rx_parity_due_matches_reference: assert property (
    disable iff (rst || rx_clear)
    LinkParityView.u_fv.rx_due == LinkParityView.rx.isParity);

  // Parity takes one round, the first
  assert_link_parity_inv_tx_round_matches_reference: assert property (
    disable iff (rst)
    LinkParityView.tx.isParity |-> LinkParityView.tx.round == 0);

  assert_link_parity_inv_rx_round_matches_reference: assert property (
    disable iff (rst || rx_clear)
    LinkParityView.rx.isParity |-> LinkParityView.rx.round == 0);

  // Sum of a parity beat is cleared when the beat is sent. The model clears
  // its sums only after the last one.
  for (genvar k = 0; k < 4; k++) begin : g_place
    wire [7:0] column = 8'(lane) + 8'(64 * k);
    wire [1:0] row = 2'(column / N_BYTES);
    wire [7:0] at = 8'(column % N_BYTES);
    wire tx_gone = LinkParityView.tx.isParity && row < tx_beat;
    wire rx_gone = LinkParityView.rx.isParity && row < rx_beat;
    wire tx_sum = tx_sums[row][at] ^ (LinkParityView.tx.waits &&
      tx_waits_at == row && ^LinkParityView.tx.word[8*at +: 8]);

    assert_link_parity_inv_tx_sum_matches_reference: assert property (
      disable iff (rst)
      tx_sum == (!tx_gone && LinkParityView.u_fv.tx_sum[k]));

    // Bytes that this insert size doesn't have. There is always at least one
    // word of parity.
    if (k > 0 && 64 * (k + 1) > N_BYTES) begin : g_unused
      assert_link_parity_inv_tx_unused_sums_are_zero: assert property (
        disable iff (rst)
        stands && 9'(column) >= (9'd64 << tx_inserts) |->
        !tx_sum && !LinkParityView.u_fv.tx_sum[k]);
    end

    assert_link_parity_inv_rx_unused_sums_are_zero: assert property (
      disable iff (rst || rx_clear)
      !rx_on || 9'(column) >= (9'd64 << rx_inserts) |->
      !rx_sums[row][at] && !LinkParityView.u_fv.rx_sum[k]);

    assert_link_parity_inv_rx_sum_matches_reference: assert property (
      disable iff (rst || rx_clear)
      rx_sums[row][at] == (!rx_gone && LinkParityView.u_fv.rx_sum[k]));
  end

  assert_link_parity_inv_tx_beats_left_match: assert property (disable iff (rst)
    LinkParityView.tx.isParity |-> LinkParityView.u_fv.beats == tx_beat);

  // Error is cleared in the middle of the next block
  assert_link_parity_inv_rx_error_hold_time_matches: assert property (
    disable iff (rst || rx_clear)
    rx_errors[lane] && rx_on &&
    !LinkParityView.rx.isParity |-> LinkParityView.rx.round <= 10'd512 &&
    19'(LinkParityView.u_fv.held) >= (LinkParityView.rx.round > 10'd256 ?
      19'd256 : 19'(LinkParityView.rx.round)));

  // Error is cleared by then, so the next one is at least the rest of the
  // block away
  assert_link_parity_inv_rx_away: assert property (disable iff (rst || rx_clear)
    !rx_errors[lane] && rx_on && (LinkParityView.rx.isParity ||
    LinkParityView.rx.round > 10'd512) |-> 10'(LinkParityView.u_fv.away) >=
    (LinkParityView.rx.isParity || LinkParityView.rx.round > 10'd768 ?
      10'd255 : LinkParityView.rx.round - 10'd513));

endmodule

bind LinkParityView link_parity_inv u_inv (.*);

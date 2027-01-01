// Checks both sides of the parity between the flits against the text of the
// spec, for any one bit of the parity log.

module link_parity_fv
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic tx_on,
  input logic [2:0] tx_inserts,
  input logic sink,
  input logic busy,
  input logic path_irdy,
  input logic path_valid,
  input logic [8*N_BYTES-1:0] path_data,
  input logic path_trdy,
  input logic rdi_irdy,
  input logic rdi_valid,
  input logic [8*N_BYTES-1:0] rdi_data,
  input logic rdi_trdy,
  input logic rx_clear,
  input logic rx_on,
  input logic [2:0] rx_inserts,
  input logic rx_valid,
  input logic [8*N_BYTES-1:0] rx_data,
  input logic rx_parity,
  input logic [63:0] rx_errors,

  // Undriven, selects the bit of the log that is checked
  input logic [5:0] lane
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  assume_link_parity_tracked_lane_stable: assume property ($stable(lane));

  //////////////
  // Settings //
  //////////////
  // The negotiation never starts a side with a reserved code or with less
  // parity than one word of RDI
  function automatic bit fits(input logic [2:0] code);
    return code < 3 && (64 << code) >= N_BYTES;
  endfunction

  assume_link_parity_rx_insert_size_fits_beat: assume property (
    rx_on |-> fits(rx_inserts));

  // Transmit side is switched off only after its gate has shut, which waits
  // for the last parity beat. The next insert size can arrive some clocks
  // earlier.
  logic was_on;
  logic [2:0] first_inserts;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {was_on, first_inserts} <= '0;
    end else begin
      was_on <= tx_on;
      if (!was_on) first_inserts <= tx_inserts;
    end
  end
  wire tx_moved = tx_on && was_on && tx_inserts != first_inserts;

  assume_link_parity_tx_setting_stable_while_enabled: assume property (
      tx_on && (tx_moved || !fits(tx_inserts)) && !sink |->
      !path_irdy && !busy
  );

  // Setting changes only while the gate is shut, which holds this side in
  // reset. The clock can be stopped then, so its first edge can sample the new
  // setting together with the end of the reset.
  assume_link_parity_rx_setting_stable_while_enabled: assume property (
      !$stable({rx_on, rx_inserts}) |-> rx_clear || $past(rx_clear)
  );

  ///////////////////
  // Transmit side //
  ///////////////////
  wire rdi_beat = rdi_irdy && rdi_valid && rdi_trdy;
  logic tx_due;
  logic [3:0] tx_here, tx_sum;
  logic [3:0][7:0] tx_at;
  logic [18:0] tx_sent;
  link_parity_model #(.N_BYTES(N_BYTES)) u_tx (
    .clk, .rst, .on(tx_on && !sink), .inserts(tx_inserts), .beat(rdi_beat),
    .data(rdi_data), .lane, .is_parity(tx_due), .here(tx_here), .at(tx_at),
    .parity(tx_sum), .sent(tx_sent));

  // Parity follows the last byte without a gap, whatever the flits do
  assert_link_parity_parity_sent_without_gap: assert property (
      tx_due |-> rdi_irdy && rdi_valid && !path_trdy
  );

  // Without parity RDI has the beats of the flits in the same clock
  assert_link_parity_path_unchanged_without_parity: assert property (
    !tx_due |-> rdi_irdy == path_irdy &&
    rdi_valid == path_valid && rdi_data == path_data &&
    path_trdy == rdi_trdy);

  // With the sink active RDI accepts no byte, and the next insert size can
  // already be present
  for (genvar k = 0; k < 4; k++) begin : g_tx_byte
    assert_link_parity_parity_byte_matches_spec: assert property (
        tx_on && !sink && tx_due && tx_here[k] |->
        rdi_data[8*tx_at[k] +: 8] == {7'h00, tx_sum[k]}
    );
  end

  // Mainband targets assume these properties, under the same name with the
  // prefix assume_amp_
  assert_link_parity_parity_starts_only_after_rdi_beat: assert property (
      ##1 $rose(busy) |-> $past(rdi_beat && tx_on && !sink)
  );

  assert_link_parity_no_parity_after_reset: assert property (
    @(posedge clk) disable iff (0)
    $past(rst) |-> !busy);

  assert_link_parity_no_parity_when_disabled: assert property (
      ##1 $past(!tx_on || sink) |-> !busy
  );

  assert_link_parity_parity_beat_held_until_accepted: assert property (
      ##1 $fell(busy) |-> $past(rdi_beat || !tx_on || sink)
  );

  // At most 256 bytes of parity, each beat as soon as RDI accepts it
  logic [2:0] beats;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) beats <= '0;
    else beats <= !busy ? '0 : beats + 3'(rdi_beat);
  end

  assert_link_parity_at_most_256_bytes_of_parity: assert property (
    busy |-> beats < 3'(256 / N_BYTES));

  assert_link_parity_busy_matches_parity_beat: assert property (busy == tx_due);

  //////////////////
  // Receive side //
  //////////////////
  wire rx_cut = rst || rx_clear;
  wire rx_beat = rx_on && rx_valid;
  logic rx_due;
  logic [3:0] rx_here, rx_sum, rx_bad;
  logic [3:0][7:0] rx_at;
  logic [18:0] rx_sent;
  link_parity_model #(.N_BYTES(N_BYTES)) u_rx (
    .clk, .rst(rx_cut), .on(rx_on), .inserts(rx_inserts), .beat(rx_beat),
    .data(rx_data), .lane, .is_parity(rx_due), .here(rx_here), .at(rx_at),
    .parity(rx_sum), .sent(rx_sent));

  // Flit paths receive everything except the parity
  assert_link_parity_parity_beat_recognized: assert property (
    disable iff (rx_cut)
    rx_parity == rx_due);

  // Bits 7 to 1 are reserved, so only bit 0 counts
  for (genvar k = 0; k < 4; k++) begin : g_rx_byte
    assign rx_bad[k] = rx_here[k] && rx_data[8*rx_at[k]] != rx_sum[k];
  end
  wire wrong = !rx_cut && rx_beat && rx_due && |rx_bad;

  // Error is reported even if the gate shuts directly after the word
  assert_link_parity_parity_error_reported: assert property (
    wrong |=> rx_errors[lane]);

  assert_link_parity_no_false_parity_error: assert property (
      ##1 $rose(rx_errors[lane]) |-> $past(wrong)
  );

  // Control clock samples each error, as it is held for many words and is
  // cleared before the next parity
  localparam int HELD = 256;
  logic [8:0] held;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) held <= '0;
    else held <= !rx_errors[lane] ? '0 : held + 9'(rx_beat && held != '1);
  end

  assert_link_parity_error_held_long_enough: assert property (
      ##1 $fell(rx_errors[lane]) |-> $past(held) >= 9'(HELD)
  );

  // Error also stays low for as long
  logic [8:0] away;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) away <= '1;
    else away <= rx_errors[lane] ? '0 : away + 9'(rx_beat && away != '1);
  end

  assert_link_parity_error_stable_while_clock_rests: assert property (
      ##1 $rose(rx_errors[lane]) |-> $past(away) >= 9'(HELD - 1)
  );

  assert_link_parity_error_cleared_before_next_parity: assert property (
    disable iff (rx_cut)
    rx_due && rx_sent == 0 |-> !rx_errors[lane]);

  ////////////
  // Covers //
  ////////////
  cover_link_parity_tx_parity_beat: cover property (
    rdi_beat && busy ##1 !busy && rdi_beat);

  cover_link_parity_parity_beat_waits_for_rdi: cover property (
    busy && !rdi_trdy ##1 busy && rdi_beat);

  cover_link_parity_rx_parity_beat: cover property (
    rx_beat && rx_due && rx_sum[0] && !wrong);

  cover_link_parity_parity_error_reported: cover property (
    wrong ##1 rx_errors[lane]);

endmodule

bind LinkParityView link_parity_fv u_fv (.lane(), .*);

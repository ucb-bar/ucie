// Every word passes the Adapter once, in order and unchanged, in both
// directions and for any number of words

module d2d_adapter_mainband_fv #(
  parameter int W = 512,
  parameter bit ONE_CLOCK = 1'b1
) (
  input logic clk,
  input logic rst,

  // Each direction has its own clock, which is the same one in a build with one
  // clock
  input logic tx_clk,
  input logic tx_rst,
  input logic rx_clk,
  input logic rx_rst,
  input logic [3:0] rdi_sts,
  input logic [3:0] fdi_sts,
  input logic fdi_lp_irdy,
  input logic fdi_lp_valid,
  input logic [W-1:0] fdi_lp_data,
  input logic fdi_pl_trdy,
  input logic fdi_pl_stallreq,
  input logic fdi_lp_stallack,
  input logic rdi_lp_irdy,
  input logic rdi_lp_valid,
  input logic [W-1:0] rdi_lp_data,
  input logic rdi_pl_trdy,
  input logic rdi_pl_stallreq,
  input logic rdi_lp_stallack,
  input logic rdi_pl_valid,
  input logic [W-1:0] rdi_pl_data,
  input logic rdi_pl_error,
  input logic fdi_pl_valid,
  input logic [W-1:0] fdi_pl_data,
  input logic fdi_pl_error,
  input logic fdi_pl_rx_active_req,
  input logic fdi_lp_rx_active_sts,

  // Flit Format is in use, so words on FDI aren't those of RDI at the same
  // edge
  input logic flits_in_use
);

  localparam logic [3:0] STS_RESET = 4'b0000, STS_ACTIVE = 4'b0001,
    STS_PMNAK = 4'b0011, STS_LINKRESET = 4'b1001, STS_RETRAIN = 4'b1011,
    STS_DISABLED = 4'b1100, STS_LINKERROR = 4'b1010;
  wire rdi_active = rdi_sts inside {STS_ACTIVE, STS_PMNAK};
  wire fdi_active = fdi_sts inside {STS_ACTIVE, STS_PMNAK};
  wire rdi_up = rdi_active || rdi_sts == STS_RETRAIN;

  // Link ends as RDI goes down. For the next one FDI enters Active from
  // Reset, after the handshake of the two Adapters. Until then its state still
  // belongs to the old Link, even if RDI passes through Active in between.
  //
  // Both states change on `clk`, so `clk` stores this. The transmit clock may
  // stop while RDI is down or FDI is in Reset, and would miss it.
  logic link_over_q, fdi_in_reset_q;
  wire link_was_over = link_over_q && !(fdi_active && fdi_in_reset_q);
  wire link_over = !rdi_up || link_was_over;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {link_over_q, fdi_in_reset_q} <= '1;
    else {link_over_q, fdi_in_reset_q} <= {link_over, fdi_sts == STS_RESET};
  end

  ///////////////////
  // Transmit path //
  ///////////////////
  wire tx_offer = rdi_lp_irdy && rdi_lp_valid;
  wire tx_out = tx_offer && rdi_pl_trdy;

  // Link that goes down drops the words inside, and none of them may appear
  // in the next bring-up. A Retrain loses nothing.
  word_order_props #(.WIDTH(W)) u_transmit (
    .clk(tx_clk), .rst(tx_rst),
    .in_valid(fdi_lp_irdy && fdi_lp_valid),
    .in_accepted(fdi_lp_irdy && fdi_lp_valid && fdi_pl_trdy),
    .in_bits(fdi_lp_data), .out_valid(tx_offer), .out_accepted(tx_out),
    .out_bits(rdi_lp_data), .may_drop(link_over),
    .restart(link_over && rdi_sts != STS_LINKERROR),
    .paused(!rdi_active || rdi_pl_stallreq || rdi_lp_stallack), .pick());

  // Data counts only when it is accepted, so the Protocol Layer may change its
  // offer while it waits. The Adapter itself changes nothing.
  wire fdi_offer = fdi_lp_irdy && fdi_lp_valid;

  assert_adapter_mainband_data_held: assert property (
      @(posedge tx_clk) disable iff (tx_rst)
      tx_offer && !rdi_pl_trdy ##1 tx_offer && $changed(rdi_lp_data) |->
        $changed(fdi_lp_data)
  );

  // PHY may require that data holds while it isn't ready. This is true if
  // the Protocol Layer holds its data, as a word that waits on RDI always still
  // waits on FDI.
  //
  // In LinkError the upper layer has to clear its words whether `pl_trdy` is
  // high or not, so an offer may be withdrawn there. That only happens with
  // separate clocks.
  //
  // State of RDI changes with the control clock and counts at its next
  // edge, so an offer withdrawn in another state is reported there.
  wire in_linkerror = rdi_sts == STS_LINKERROR;
  wire may_withdraw = verif_cfg_pkg::SEPARATE != 0 && in_linkerror;
  logic withdrawn;
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) withdrawn <= 1'b0;
    else if (tx_offer && !rdi_pl_trdy && !may_withdraw &&
             !(fdi_offer && !fdi_pl_trdy)) withdrawn <= 1'b1;
  end

  assert_adapter_mainband_waits_on_fdi: assert property (
      @(posedge clk) disable iff (rst) !withdrawn
  );

  // Word is transferred on RDI with `lp_irdy`, `lp_valid` and `pl_trdy`, and
  // the Adapter creates none itself. After a stall it raises `lp_irdy` without
  // a word, to check whether the PHY continues. Data that the Protocol Layer
  // offers with `lp_valid` but without `lp_irdy` must not count as a word then.
  assert_adapter_mainband_offer_is_remote: assert property (
      @(posedge tx_clk) disable iff (tx_rst)
      tx_offer |-> fdi_offer && rdi_lp_data == fdi_lp_data
  );
  wire asks_phy = rdi_active && rdi_lp_irdy && !fdi_lp_irdy;

  cover_adapter_mainband_data_while_requesting_phy: cover property (
      @(posedge tx_clk) disable iff (tx_rst) asks_phy && fdi_lp_valid
  );

  cover_adapter_mainband_requests_then_word: cover property (
      @(posedge tx_clk) disable iff (tx_rst)
      asks_phy && rdi_pl_trdy ##[1:4] tx_out
  );

  // `lp_valid` without `lp_irdy` is no offer, and only the Protocol Layer may
  // cause it. A real offer that the Adapter accepts has to continue to RDI.
  assert_adapter_mainband_valid_alone: assert property (
      @(posedge tx_clk) disable iff (tx_rst)
      rdi_lp_valid && !rdi_lp_irdy |-> fdi_lp_valid && !fdi_lp_irdy
  );

  assert_adapter_mainband_taken_offered: assert property (
      @(posedge tx_clk) disable iff (tx_rst)
      !link_over && fdi_active && fdi_offer && fdi_pl_trdy |-> tx_offer
  );

  // Word of a Link that has ended has no destination, and FDI flushes it. If
  // `pl_trdy` of the PHY is still high, the PHY accepts the word itself and may
  // drop it.
  assert_adapter_mainband_taken_flushed: assert property (
      @(posedge tx_clk) disable iff (tx_rst)
      link_over && !in_linkerror && !rdi_pl_trdy && fdi_offer && fdi_pl_trdy |->
        !rdi_lp_valid
  );

  // The same in LinkError with one shared clock. A dropped word isn't offered
  // on RDI in that clock. With separate clocks the gate to RDI shuts some
  // clocks later. A flushed word may still be offered there, and the rule is
  // that RDI never accepts it, as below.
  if (verif_cfg_pkg::SEPARATE == 0) begin : g_flushed_in_error
    assert_adapter_mainband_taken_flushed_error: assert property (
        @(posedge tx_clk) disable iff (tx_rst)
        in_linkerror && !rdi_pl_trdy && fdi_offer && fdi_pl_trdy |->
          !rdi_lp_valid
    );
  end

  // Word flushed there is dropped, so RDI accepts neither it nor a later one
  // while it stays in LinkError
  logic flushed_q;
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) begin
      flushed_q <= 1'b0;
    end else begin
      flushed_q <= in_linkerror && (flushed_q ||
        fdi_offer && fdi_pl_trdy && !tx_out);
    end
  end

  assert_adapter_mainband_flushed_not_sent: assert property (
      @(posedge tx_clk) disable iff (tx_rst)
      in_linkerror && flushed_q |-> !tx_out
  );

  cover_adapter_mainband_flushed_offered: cover property (
      @(posedge tx_clk) disable iff (tx_rst)
      in_linkerror && fdi_offer && fdi_pl_trdy && !rdi_pl_trdy && tx_offer
  );

  // Only a Link that goes to LinkError may still offer a word
  assert_adapter_mainband_quiet_until_active: assert property (
      @(posedge tx_clk) disable iff (tx_rst)
      link_over && rdi_sts != STS_LINKERROR |-> !rdi_lp_valid
  );

  cover_adapter_mainband_taken_flushed: cover property (
      @(posedge tx_clk) disable iff (tx_rst)
      link_over && !rdi_pl_trdy && fdi_offer && fdi_pl_trdy
  );

  // No word is dropped while RDI could still accept it
  assert_adapter_mainband_taken_passed: assert property (
      @(posedge tx_clk) disable iff (tx_rst)
      rdi_active && !rdi_pl_stallreq && !rdi_lp_stallack && fdi_offer &&
      fdi_pl_trdy |-> tx_out
  );

  // Nothing is stored inside. A word that FDI accepts is therefore sent on RDI
  // at that edge, or it belongs to a Link that has ended and is dropped. RDI
  // accepts no other word, so none is sent twice or after it was dropped.
  wire handed_over = fdi_offer && fdi_pl_trdy;

  assert_adapter_mainband_sent_or_dropped: assert property (
      @(posedge tx_clk) disable iff (tx_rst)
      handed_over && !flits_in_use |-> tx_out || link_over
  );

  assert_adapter_mainband_sent_once: assert property (
      @(posedge tx_clk) disable iff (tx_rst)
      tx_out && !flits_in_use |-> handed_over
  );
  if (verif_cfg_pkg::SEPARATE != 0) begin : g_withdrawn
    cover_adapter_mainband_dropped_on_offer: cover property (
        @(posedge tx_clk) disable iff (tx_rst)
        handed_over && tx_offer && !rdi_pl_trdy
    );
  end

  // Word that FDI accepted and RDI didn't is lost. FDI therefore has to go
  // down after it, with no other word and no Retrain before that.
  wire word_sunk = fdi_active && fdi_offer && fdi_pl_trdy && !tx_out;
  logic sunk_q;
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) sunk_q <= 1'b0;
    else sunk_q <= fdi_active && (sunk_q || word_sunk);
  end

  assert_adapter_mainband_none_after_sunk: assert property (
      @(posedge tx_clk) disable iff (tx_rst) sunk_q |-> !tx_out
  );

  assert_adapter_mainband_sunk_no_retrain: assert property (
      @(posedge tx_clk) disable iff (tx_rst) sunk_q |-> fdi_sts != STS_RETRAIN
  );

  assert_adapter_mainband_sunk_goes_down: assert property (
      @(posedge tx_clk) disable iff (tx_rst)
      word_sunk |-> s_eventually !fdi_active
  );

  assert_adapter_inv_sunk_is_stale: assert property (
      @(posedge tx_clk) disable iff (tx_rst) word_sunk |-> link_over
  );

  cover_adapter_mainband_word_discarded_then_inactive: cover property (
      @(posedge tx_clk) disable iff (tx_rst) word_sunk ##[1:$] !fdi_active
  );

  cover_adapter_mainband_sunk_in_error: cover property (
      @(posedge tx_clk) disable iff (tx_rst)
      word_sunk && rdi_sts == STS_LINKERROR
  );

  // "While pl_stallreq is asserted, any data presented on the interface must be
  // accepted", also with RDI already in Reset or passing through Active
  wire drained = link_over && fdi_active && fdi_pl_stallreq &&
    !fdi_lp_stallack && fdi_offer && fdi_pl_trdy;

  cover_adapter_mainband_drain_in_reset: cover property (
      @(posedge tx_clk) disable iff (tx_rst) drained && rdi_sts == STS_RESET
  );

  cover_adapter_mainband_drain_in_pass: cover property (
      @(posedge tx_clk) disable iff (tx_rst) drained && rdi_active
  );

  cover_adapter_mainband_stale_active: cover property (
      @(posedge tx_clk) disable iff (tx_rst)
      link_over && rdi_active && fdi_active
  );

  cover_adapter_mainband_stale_retrain: cover property (
      @(posedge tx_clk) disable iff (tx_rst)
      link_over && rdi_sts == STS_RETRAIN && fdi_active && fdi_offer
  );

  cover_adapter_mainband_valid_alone: cover property (
      @(posedge tx_clk) disable iff (tx_rst) rdi_lp_valid && !rdi_lp_irdy
  );

  // "After lp_stallack is asserted, de-assert pl_trdy", then "De-assert
  // pl_stallreq", however the stall ends. The spec gives no number of cycles.
  assert_adapter_mainband_trdy_before_release: assert property (
      @(posedge tx_clk) disable iff (tx_rst)
      $fell(fdi_pl_stallreq) |-> !fdi_pl_trdy
  );

  // State may change before that, but not before `pl_trdy` falls. LinkError
  // "must provide pl_trdy to the upper layer to drain the packets".
  assert_adapter_mainband_trdy_before_move: assert property (
      @(posedge tx_clk) disable iff (tx_rst)
      fdi_lp_stallack && $fell(fdi_active) && fdi_sts != STS_LINKERROR |->
        !fdi_pl_trdy
  );

  // Until then it may still follow `pl_trdy` of RDI. After that it stays low,
  // as the handshake ends only when `lp_stallack` falls.
  assert_adapter_mainband_trdy_stays_down: assert property (
      @(posedge tx_clk) disable iff (tx_rst)
      fdi_lp_stallack && !fdi_pl_stallreq |-> !fdi_pl_trdy
  );

  cover_adapter_mainband_trdy_in_stall: cover property (
      @(posedge tx_clk) disable iff (tx_rst)
      fdi_pl_trdy && fdi_lp_stallack ##[1:$] $fell(fdi_pl_stallreq)
  );

  cover_adapter_mainband_transmit_stream: cover property (
      @(posedge tx_clk) disable iff (tx_rst)
      tx_out [*4]
  );

  cover_adapter_mainband_transmit_after_retrain: cover property (
      @(posedge tx_clk) disable iff (tx_rst)
      rdi_sts == STS_RETRAIN ##[1:$] tx_out
  );

  //////////////////
  // Receive path //
  //////////////////
  // A bad word is passed on with an error mark or not at all. Only the good
  // words count, and a bad one without the mark is one too many.
  wire receiver_open = fdi_pl_rx_active_req && fdi_lp_rx_active_sts;
  wire rx_in = rdi_pl_valid && !rdi_pl_error && receiver_open;
  wire rx_out = fdi_pl_valid && !fdi_pl_error;
  word_order_props #(.WIDTH(W)) u_receive (
    .clk(rx_clk), .rst(rx_rst), .in_valid(rx_in), .in_accepted(rx_in),
    .in_bits(rdi_pl_data), .out_valid(rx_out), .out_accepted(rx_out),
    .out_bits(fdi_pl_data), .may_drop(!receiver_open),
    .restart(!receiver_open), .paused(1'b0),
    .pick());

  cover_adapter_mainband_receive_before_active: cover property (
      @(posedge rx_clk) disable iff (rx_rst)
      rx_out && fdi_sts == STS_RESET
  );

  cover_adapter_mainband_receive_after_retrain: cover property (
      @(posedge rx_clk) disable iff (rx_rst)
      rdi_sts == STS_RETRAIN ##[1:$] rx_out
  );

  // Raw Format has no stage in this path, so a word is that of RDI at the same
  // edge, with the same data and the same error mark. `u_receive_path_end`
  // checks when each word of RDI has to be on FDI.
  assert_adapter_mainband_receive_same_edge: assert property (
      @(posedge rx_clk) disable iff (rx_rst)
      fdi_pl_valid && !flits_in_use |->
        rdi_pl_valid && fdi_pl_data == rdi_pl_data &&
        fdi_pl_error == rdi_pl_error
  );

  // Retrain loses no word either. The receiver closes with nothing inside,
  // and no word arrives after that.
  localparam int WORD_COUNT_WIDTH = 4;
  logic [WORD_COUNT_WIDTH-1:0] inside_q;
  wire [WORD_COUNT_WIDTH-1:0] inside_now = inside_q + WORD_COUNT_WIDTH'(rx_in) -
    WORD_COUNT_WIDTH'(rx_out);
  logic word_lost;
  always_ff @(posedge rx_clk or posedge rx_rst) begin
    if (rx_rst) begin
      inside_q <= '0;
      word_lost <= 1'b0;
    end else if (!fdi_active && !receiver_open) begin
      inside_q <= '0;
      word_lost <= 1'b0;
    end else begin
      inside_q <= receiver_open ? inside_now : '0;
      word_lost <= word_lost || !receiver_open &&
        (inside_q != '0 || rdi_pl_valid && !rdi_pl_error);
    end
  end

  assert_adapter_mainband_retrain_loses_none: assert property (
      @(posedge rx_clk) disable iff (rx_rst)
      fdi_sts == STS_RETRAIN && $past(fdi_active) |-> !word_lost
  );

  ////////////
  // Errors //
  ////////////
  // An error on FDI needs one on RDI before it that wasn't shown yet
  logic [WORD_COUNT_WIDTH-1:0] errors_q;
  wire error_in = rdi_pl_error && receiver_open;
  always_ff @(posedge rx_clk or posedge rx_rst) begin
    if (rx_rst) errors_q <= '0;
    else if (!receiver_open) begin
      errors_q <= '0;
    end else begin
      errors_q <= errors_q + WORD_COUNT_WIDTH'(error_in) -
        WORD_COUNT_WIDTH'(fdi_pl_error);
    end
  end

  assert_adapter_mainband_error_real: assert property (
      @(posedge rx_clk) disable iff (rx_rst)
      fdi_pl_error |-> errors_q != '0 || error_in
  );

  // "It is pipeline matched with the receive data path"
  assert_adapter_mainband_error_same_edge: assert property (
      @(posedge rx_clk) disable iff (rx_rst)
      fdi_pl_error && !flits_in_use |-> rdi_pl_error
  );

  // Each error on RDI is shown, but several inside may be shown as one. The
  // path opens with an edge of the control clock, however many edges of the
  // receive clock are in between. Only an error before that edge may be lost.
  logic open_on_clk;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) open_on_clk <= 1'b0;
    else open_on_clk <= receiver_open;
  end
  wire way_open = receiver_open && (ONE_CLOCK || open_on_clk);

  // Receive clock may stop right after the error, so the end is checked
  // with the control clock, which always runs
  logic error_owed;
  wire not_open = rx_rst || !receiver_open;
  always_ff @(posedge rx_clk or posedge not_open) begin
    if (not_open) begin
      error_owed <= 1'b0;
    end else begin
      error_owed <= (error_owed || rdi_pl_error && way_open) &&
        !fdi_pl_error;
    end
  end

  assert_adapter_mainband_error_shown_on_clk: assert property (
      @(posedge clk) disable iff (rst)
      error_owed |-> s_eventually (!error_owed || fdi_pl_error)
  );
  if (!ONE_CLOCK) begin : g_way
    cover_adapter_mainband_error_before_clk: cover property (
        @(posedge rx_clk) disable iff (rx_rst)
        rdi_pl_error && receiver_open && !way_open
    );
  end

  cover_adapter_mainband_error_closed: cover property (
      @(posedge rx_clk) disable iff (rx_rst)
      rdi_pl_error && !receiver_open
  );

  cover_adapter_mainband_error_with_word: cover property (
      @(posedge rx_clk) disable iff (rx_rst)
      fdi_pl_error && fdi_pl_valid
  );

  cover_adapter_mainband_error_alone: cover property (
      @(posedge rx_clk) disable iff (rx_rst)
      fdi_pl_error && !fdi_pl_valid
  );

endmodule

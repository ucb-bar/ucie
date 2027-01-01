// pl_stallreq/lp_stallack four-phase handshake on FDI. The data may have
// its own clock. RDI has a separate file, as this Physical Layer always changes
// state while the handshake is up there, and an Adapter may also end it first.

module fdi_stall_props
  import spec_fdi_pkg::*;
#(
  parameter bit PROTOCOL_IS_DUT = 1'b1,

  // With two clocks, rules that need both signals in one cycle are omitted
  parameter bit ONE_CLOCK = 1'b1,

  // First cycles of pl_stallreq in which a word may still start
  parameter int MAX_STOP_CYCLES = 2
) (
  input logic clk,
  input logic rst,
  input logic tx_clk,
  input logic tx_rst,
  input logic [3:0] pl_state_sts,
  input logic pl_stallreq,
  input logic lp_stallack,
  input logic lp_irdy,
  input logic lp_valid,
  input logic pl_trdy
);

  default clocking cb @(posedge clk); endclocking

  // Reset may arrive at any time and changes every signal, so the rules skip
  // the cycle after it, which the reset rules check
  logic rst_q, tx_rst_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rst_q <= 1'b1;
    else rst_q <= 1'b0;
  end

  // Just out of reset, which may end before the clock has ticked
  wire from_rst = rst_q && !rst || $past(rst);
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) tx_rst_q <= 1'b1;
    else tx_rst_q <= 1'b0;
  end
  wire from_tx_rst = tx_rst_q && !tx_rst ||
    $past(tx_rst, 1, 1'b1, @(posedge tx_clk));
  default disable iff (rst || rst_q);

  wire word_offered = lp_irdy && lp_valid;

  //////////////////////////
  // Protocol Layer rules //
  //////////////////////////
  property p_ack_low_in_reset; from_rst |-> !lp_stallack; endproperty
  // Flop separates the two signals, so the acknowledge follows by a cycle
  property p_ack_rises_after_req; $rose(lp_stallack) |->
      $past(pl_stallreq); endproperty
  property p_ack_falls_after_req_falls; $fell(lp_stallack) |->
      !$past(pl_stallreq); endproperty
  property p_ack_quiet; lp_stallack |-> !lp_valid && !lp_irdy; endproperty
  // Every word is complete, so the stream is at a clean boundary once no offer
  // is pending. The cleanup in LinkError may withdraw an offer.
  property p_ack_clean;
    $rose(lp_stallack) && is_active(pl_state_sts) |->
      !$past(word_offered && !pl_trdy);
  endproperty
  property p_ack_eventually; pl_stallreq |->
      s_eventually lp_stallack; endproperty

  // Adapter may rely on this only while it accepts offers. Without this
  // rule an Adapter that stops accepting words would never be detected as hung.
  property p_ack_comes_once_drained;
    pl_stallreq |-> s_eventually (lp_stallack || word_offered && !pl_trdy);
  endproperty

  // Flop of this design samples the request, so a word may start in the cycle
  // in which the request rises and in the next one. The spec gives no number,
  // and a build with another Protocol Layer implementation states its own.
  wire word_begins = word_offered && !$past(word_offered && !pl_trdy);
  property p_no_new_word_after_req;
    pl_stallreq [*MAX_STOP_CYCLES + 1] |-> !word_begins;
  endproperty
  property p_ack_released_eventually; !pl_stallreq |->
      s_eventually !lp_stallack; endproperty

  ///////////////////
  // Adapter rules //
  ///////////////////
  property p_req_low_in_reset; from_rst |-> !pl_stallreq; endproperty
  property p_req_rises_with_ack_low; $rose(pl_stallreq) |->
      !lp_stallack; endproperty
  property p_req_falls_with_ack_high; $fell(pl_stallreq) |->
      lp_stallack; endproperty

  // Assumptions also rely on the acknowledge of the previous cycle.
  // Otherwise an acknowledge in the same cycle as the request would stop the
  // request, and no check would notice.
  property p_req_rise_seen;
    $rose(pl_stallreq) |-> !lp_stallack || !$past(lp_stallack);
  endproperty
  property p_req_fall_seen;
    $fell(pl_stallreq) |-> lp_stallack || $past(lp_stallack);
  endproperty

  // Protocol Layer has stalled and no word has been accepted since. The
  // state may change while the acknowledge is high or after the handshake has
  // ended.
  logic stalled_q;
  wire stalled = lp_stallack || stalled_q && !pl_trdy;
  if (ONE_CLOCK) begin : g_stalled
    always_ff @(posedge clk or posedge rst) begin
      if (rst) stalled_q <= 1'b0;
      else stalled_q <= stalled;
    end
  end else begin : g_stalled_crosses
    // Cleared immediately, as pl_trdy may rise and fall between two edges of
    // clk
    wire word_admitted = pl_trdy && !lp_stallack;
    always_ff @(posedge clk or posedge rst or posedge word_admitted) begin
      if (rst || word_admitted) stalled_q <= 1'b0;
      else stalled_q <= stalled;
    end
  end
  property p_active_exit_after_stall;
    is_active($past(pl_state_sts)) && !is_active(pl_state_sts) &&
      pl_state_sts != STS_LINKERROR |-> $past(stalled);
  endproperty

  // Stall serves a transition out of Active, so none starts in any other
  // state. The spec would allow one in LinkError, so the Protocol Layer does
  // not rely on this.
  property p_req_only_in_active;
    $rose(pl_stallreq) |-> is_active($past(pl_state_sts));
  endproperty

  // Next transition waits for the end of the handshake, except into
  // LinkError
  property p_state_change_after_handshake;
    !is_active($past(pl_state_sts)) && pl_state_sts != $past(pl_state_sts) &&
      pl_state_sts != STS_LINKERROR |-> $past(!pl_stallreq && !lp_stallack);
  endproperty

  // Protocol Layer has to clean up in LinkError also without pl_trdy. After
  // two round trips of LinkError to its transmitter, no word is on offer and a
  // stall is acknowledged. The Adapter needs both before RDI leaves LinkError.
  logic recently_outside, recently_outside_or_not_stalled;
  linkerror_round_model u_outside (
    .clk, .rst, .tx_clk, .tx_rst,
    .now(pl_state_sts != STS_LINKERROR), .recently_high(recently_outside));
  linkerror_round_model u_not_stalled (
    .clk, .rst, .tx_clk, .tx_rst,
    .now(pl_state_sts != STS_LINKERROR || !pl_stallreq),
    .recently_high(recently_outside_or_not_stalled));
  property p_offer_ends_in_linkerror; !recently_outside |->
      !word_offered; endproperty
  property p_stall_answered_in_linkerror; !recently_outside_or_not_stalled |->
      lp_stallack; endproperty

  // Rule of this design, as the spec does not define FDI on three clocks.
  // After an exit outside the stall a word may be offered until the transmitter
  // observes it. No offer may remain in Reset without LinkError, so the change
  // to Reset waits for that.
  logic was_active, was_handshake_acked, exit_outside_stall_q,
      linkerror_since_active_q, recently_active;
  wire active = is_active(pl_state_sts);
  wire exit_outside_stall = !active &&
    (exit_outside_stall_q ||
        was_active && !(was_handshake_acked && pl_stallreq));
  wire linkerror_since_active = !active && (linkerror_since_active_q ||
      pl_state_sts == STS_LINKERROR);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {was_active, was_handshake_acked, exit_outside_stall_q,
      linkerror_since_active_q} <= '0;
    end else begin
      {was_active, was_handshake_acked, exit_outside_stall_q,
          linkerror_since_active_q} <=
        {active, pl_stallreq &&
            lp_stallack, exit_outside_stall, linkerror_since_active};
    end
  end
  if (ONE_CLOCK) begin : g_seen_at_once
    assign recently_active = 1'b0;
  end else begin : g_seen_late
    crossing_round_model #(.EDGES(CROSSING_EDGES)) u_active (
      .from_clk(clk), .from_rst(rst), .now(active), .to_clk(tx_clk),
      .to_rst(tx_rst), .recently_high(recently_active));
  end
  property p_reset_waits;
    pl_state_sts == STS_RESET && exit_outside_stall &&
        !linkerror_since_active |->
      !recently_active;
  endproperty

  // This Adapter always changes state inside the stall and so satisfies the
  // rule above. The rule applies to this Adapter only, as another order is also
  // allowed.
  property p_exit_inside;
    was_active && !active && pl_state_sts != STS_LINKERROR |->
      was_handshake_acked && pl_stallreq;
  endproperty

  // Waiting word is accepted, otherwise the Protocol Layer can never
  // acknowledge
  property p_drains;
    pl_stallreq && word_offered && !lp_stallack |->
      s_eventually (pl_trdy || lp_stallack || !word_offered);
  endproperty
  property p_req_released_eventually; lp_stallack |->
      s_eventually !pl_stallreq; endproperty

  if (PROTOCOL_IS_DUT) begin : g_protocol
    assert_fdi_stall_ack_low_in_reset: assert property (
        disable iff (1'b0) p_ack_low_in_reset
    );

    assert_fdi_stall_ack_rises_after_req: assert property (
        p_ack_rises_after_req
    );

    assert_fdi_stall_ack_falls_after_req_falls: assert property (
        p_ack_falls_after_req_falls
    );

    assert_fdi_stall_ack_eventually: assert property (p_ack_eventually);

    assert_fdi_stall_ack_released_eventually: assert property (
        p_ack_released_eventually
    );

    assert_fdi_stall_ack_at_clean_boundary: assert property (
        @(posedge tx_clk) disable iff (tx_rst || tx_rst_q) p_ack_clean
    );

    assert_fdi_stall_offer_ends_in_linkerror: assert property (
        p_offer_ends_in_linkerror
    );

    assert_fdi_stall_answered_in_linkerror: assert property (
        p_stall_answered_in_linkerror
    );

    cover_fdi_stall_offer_ends_in_linkerror: cover property (
        @(posedge tx_clk) disable iff (tx_rst || tx_rst_q)
        pl_state_sts == STS_LINKERROR && word_offered && !pl_trdy ##1
          pl_state_sts == STS_LINKERROR && !word_offered
    );

    cover_fdi_stall_waits_in_linkerror: cover property (
        pl_state_sts == STS_LINKERROR && pl_stallreq && !lp_stallack ##1
          pl_state_sts == STS_LINKERROR && lp_stallack
    );

    cover_fdi_stall_linkerror_lasts: cover property (
        !recently_outside_or_not_stalled
    );

    assume_fdi_stall_req_low_in_reset: assume property (
        disable iff (1'b0) p_req_low_in_reset
    );

    assume_fdi_stall_req_rises_with_ack_low: assume property (p_req_rise_seen);

    assume_fdi_stall_req_falls_with_ack_high: assume property (p_req_fall_seen);

    assume_fdi_stall_offer_drained_eventually: assume property (
        @(posedge tx_clk) disable iff (tx_rst || tx_rst_q) p_drains
    );

    assume_fdi_stall_req_released_eventually: assume property (
        p_req_released_eventually
    );
    if (ONE_CLOCK) begin : g_one_clock
      assert_fdi_stall_no_offer_while_acked: assert property (
          @(posedge tx_clk) disable iff (tx_rst || tx_rst_q) p_ack_quiet
      );

      assert_fdi_stall_no_new_word_after_req: assert property (
          p_no_new_word_after_req
      );

      assume_fdi_stall_active_exit_after_stall: assume property (
          p_active_exit_after_stall
      );

      assume_fdi_stall_state_change_after_handshake: assume property (
          p_state_change_after_handshake
      );
    end else begin : g_crosses
      // Spec names no clock here, so every edge of either one counts
      assert_fdi_stall_no_offer_while_acked: assert property (
          @(posedge clk or posedge tx_clk) p_ack_quiet
      );

      // Sampled on both clocks, as it would be too late when clk pauses
      assume_fdi_stall_active_exit_after_stall: assume property (
          @(posedge clk or posedge tx_clk) p_active_exit_after_stall
      );

      assume_fdi_stall_state_change_after_handshake: assume property (
          @(posedge clk or posedge tx_clk) p_state_change_after_handshake
      );

      assume_fdi_stall_reset_waits_for_offer_end: assume property (
          @(posedge clk or posedge tx_clk) p_reset_waits
      );

      cover_fdi_stall_active_again_with_offer: cover property (
          @(posedge tx_clk) disable iff (tx_rst || tx_rst_q)
          is_active(pl_state_sts) ##1 !is_active(pl_state_sts) [*1:$] ##1
          is_active(pl_state_sts) && !word_offered ##1
          is_active(pl_state_sts) [*0:$]
              ##1 word_offered && is_active(pl_state_sts)
      );
    end
  end else begin : g_adapter
    assume_fdi_stall_ack_low_in_reset: assume property (
        disable iff (1'b0) p_ack_low_in_reset
    );

    assume_fdi_stall_ack_rises_after_req: assume property (
        p_ack_rises_after_req
    );

    assume_fdi_stall_ack_falls_after_req_falls: assume property (
        p_ack_falls_after_req_falls
    );

    assume_fdi_stall_ack_eventually: assume property (
        @(posedge tx_clk) disable iff (tx_rst || tx_rst_q)
          p_ack_comes_once_drained
    );

    assume_fdi_stall_ack_released_eventually: assume property (
        p_ack_released_eventually
    );

    assume_fdi_stall_ack_at_clean_boundary: assume property (
        @(posedge tx_clk) disable iff (tx_rst || tx_rst_q) p_ack_clean
    );

    assert_fdi_stall_req_low_in_reset: assert property (
        disable iff (1'b0) p_req_low_in_reset
    );

    assert_fdi_stall_req_rises_with_ack_low: assert property (
        p_req_rises_with_ack_low
    );

    assert_fdi_stall_req_falls_with_ack_high: assert property (
        p_req_falls_with_ack_high
    );

    assert_fdi_stall_offer_drained_eventually: assert property (
        @(posedge tx_clk) disable iff (tx_rst || tx_rst_q) p_drains
    );

    assert_fdi_stall_req_released_eventually: assert property (
        p_req_released_eventually
    );

    assert_fdi_stall_req_only_in_active: assert property (p_req_only_in_active);
    if (ONE_CLOCK) begin : g_one_clock
      assume_fdi_stall_no_offer_while_acked: assume property (
          @(posedge tx_clk) disable iff (tx_rst || tx_rst_q) p_ack_quiet
      );

      // Adapter that doesn't rely on a number sets 0 and assumes nothing
      if (MAX_STOP_CYCLES > 0) begin : g_stops
        assume_fdi_stall_no_new_word_after_req: assume property (
            p_no_new_word_after_req
        );
      end

      assert_fdi_stall_active_exit_after_stall: assert property (
          p_active_exit_after_stall
      );

      assert_fdi_stall_state_change_after_handshake: assert property (
          p_state_change_after_handshake
      );
    end else begin : g_crosses
      // Spec names no clock here, so every edge of either one counts
      assume_fdi_stall_no_offer_while_acked: assume property (
          @(posedge clk or posedge tx_clk) p_ack_quiet
      );

      assert_fdi_stall_active_exit_after_stall: assert property (
          @(posedge clk or posedge tx_clk) p_active_exit_after_stall
      );

      assert_fdi_stall_state_change_after_handshake: assert property (
          @(posedge clk or posedge tx_clk) p_state_change_after_handshake
      );

      assert_fdi_stall_reset_waits_for_offer_end: assert property (
          @(posedge clk or posedge tx_clk) p_reset_waits
      );

      assert_fdi_stall_active_exit_during_handshake: assert property (
          @(posedge clk or posedge tx_clk) p_exit_inside
      );
    end
  end

  // Adapter that keeps a word waiting during the stall is not excluded above
  localparam int LONG_WAIT_CYCLES = 4;

  cover_fdi_stall_offer_pending_in_stall: cover property (
      (pl_stallreq && !lp_stallack && word_offered &&
          !pl_trdy) [*LONG_WAIT_CYCLES]
  );

  cover_fdi_stall_handshake: cover property ($fell(lp_stallack));

  cover_fdi_stall_second_handshake: cover property (
      $fell(lp_stallack) ##[1:$] $rose(lp_stallack)
  );

  // The two possible orders of a state change
  cover_fdi_stall_retrain_during_handshake: cover property (
      is_active($past(pl_state_sts)) && pl_state_sts == STS_RETRAIN &&
      pl_stallreq && lp_stallack
  );

  cover_fdi_stall_retrain_after_handshake: cover property (
      is_active($past(pl_state_sts)) && pl_state_sts == STS_RETRAIN &&
      !pl_stallreq && !lp_stallack
  );

  // LinkError during the handshake, which still ends
  cover_fdi_stall_linkerror_during_stall: cover property (
      is_active($past(pl_state_sts)) && pl_state_sts == STS_LINKERROR &&
      pl_stallreq && !lp_stallack ##[1:$] $fell(lp_stallack)
  );

  // Acknowledge that rises and falls while tx_clk doesn't tick
  if (!ONE_CLOCK) begin : g_between_edges
    logic tx_edge_mark;
    always_ff @(posedge tx_clk or posedge tx_rst) begin
      if (tx_rst) tx_edge_mark <= 1'b0;
      else tx_edge_mark <= !tx_edge_mark;
    end

    cover_fdi_stall_acked_between_tx_edges: cover property (
        (!tx_rst && $stable(tx_edge_mark)) throughout
          ($rose(lp_stallack) ##1 $fell(lp_stallack) [->1])
    );
  end

endmodule

// Whether a level on clk was high within the last two round trips to tx_clk and
// back. A gate that is opening opens during the first round trip and closes
// during the second. Edges of both clocks are counted, so tx_clk may be slow or
// pause.
module linkerror_round_model
  import spec_fdi_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic tx_clk,
  input logic tx_rst,
  input logic now,
  output logic recently_high
);

  logic arrived, returned, arrived_again;
  crossing_window_model #(.EDGES(CROSSING_EDGES)) u_there (
    .from_clk(clk), .from_rst(1'b0), .now(now || rst), .to_clk(tx_clk),
    .to_rst(tx_rst), .recently_high(arrived));
  crossing_window_model #(.EDGES(CROSSING_EDGES)) u_back (
    .from_clk(tx_clk), .from_rst(1'b0), .now(arrived), .to_clk(clk),
    .to_rst(rst), .recently_high(returned));
  crossing_window_model #(.EDGES(CROSSING_EDGES)) u_there_again (
    .from_clk(clk), .from_rst(1'b0), .now(returned), .to_clk(tx_clk),
    .to_rst(tx_rst), .recently_high(arrived_again));
  crossing_window_model #(.EDGES(CROSSING_EDGES)) u_back_again (
    .from_clk(tx_clk), .from_rst(1'b0), .now(arrived_again), .to_clk(clk),
    .to_rst(rst), .recently_high);

endmodule

// Data transfer from the Protocol Layer to the Adapter on FDI, bound on the
// transmit clock. When the Protocol Layer is the DUT its rules are asserted and
// the Adapter's are assumed, and vice versa.

module fdi_transfer_props
  import spec_fdi_pkg::*;
#(
  parameter bit PROTOCOL_IS_DUT = 1'b1,
  parameter int N_BYTES = 64,

  // State is on the same clock as the data. With two clocks each side
  // observes the other's changes late, so rules that relate the two are
  // omitted.
  parameter bit ONE_CLOCK = 1'b1
) (
  input logic clk,
  input logic rst,

  // Control clock, which is the same clock where FDI has a single one
  input logic ctrl_clk,
  input logic ctrl_rst,
  input logic [3:0] pl_state_sts,
  input logic pl_stallreq,
  input logic lp_stallack,
  input logic lp_irdy,
  input logic lp_valid,
  input logic [8*N_BYTES-1:0] lp_data,
  input logic [7:0] lp_stream,
  input logic pl_trdy
);

  default clocking cb @(posedge clk); endclocking

  // Reset may arrive at any time and changes every signal, so the rules skip
  // the cycle after it, which the reset rules check
  logic rst_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rst_q <= 1'b1;
    else rst_q <= 1'b0;
  end

  // Just out of reset, which may end before the clock has ticked
  wire from_rst = rst_q && !rst || $past(rst);
  default disable iff (rst || rst_q);

  wire word_offered = lp_irdy && lp_valid;
  wire word_accepted = word_offered && pl_trdy;

  //////////////////////////
  // Protocol Layer rules //
  //////////////////////////
  property p_outputs_low_in_reset; from_rst |->
      !lp_irdy && !lp_valid; endproperty
  property p_data_zero_in_reset; from_rst |-> lp_data == '0; endproperty

  property p_stream_id; lp_valid |-> lp_stream == STREAM_ID; endproperty
  // Out of reset, only a stream ID that is tied to its value may be nonzero
  property p_stream_id_in_reset;
    from_rst |-> lp_stream inside {'0, STREAM_ID};
  endproperty
  logic is_stream_id_tied;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) is_stream_id_tied <= 1'b0;
    else if (rst_q) is_stream_id_tied <= lp_stream == STREAM_ID;
  end
  property p_tied_stream_id_stable; is_stream_id_tied |->
      lp_stream == STREAM_ID; endproperty

  // After LinkError lp_irdy may stay high into Reset, until it has fallen once
  logic irdy_may_remain;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      irdy_may_remain <= 1'b0;
    end else begin
      irdy_may_remain <= pl_state_sts == STS_LINKERROR ||
        irdy_may_remain && pl_state_sts == STS_RESET && lp_irdy;
    end
  end
  property p_no_irdy_in_reset_state;
    pl_state_sts == STS_RESET && !irdy_may_remain |-> !lp_irdy;
  endproperty

  // State has to be sampled first, so a word may be offered in the first
  // cycle outside Active, and not after that
  logic was_active;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) was_active <= 1'b0;
    else was_active <= is_active(pl_state_sts);
  end
  property p_no_transfer_outside_active;
    !is_active(pl_state_sts) && !was_active &&
      !(pl_state_sts == STS_RESET && irdy_may_remain) |-> !lp_irdy && !lp_valid;
  endproperty

  // Adapter relies on this. lp_irdy may announce a word before it is
  // offered.
  property p_no_offer_outside_active;
    !is_active(pl_state_sts) && !was_active &&
      !(pl_state_sts == STS_RESET && irdy_may_remain) |-> !word_offered;
  endproperty
  property p_irdy_falls_eventually_in_reset_state;
    pl_state_sts == STS_RESET && lp_irdy |->
      s_eventually (!lp_irdy || pl_state_sts != STS_RESET);
  endproperty

  ///////////////////
  // Adapter rules //
  ///////////////////
  property p_trdy_low_in_reset; from_rst |-> !pl_trdy; endproperty
  property p_trdy_only_in_allowed_state;
    pl_trdy |-> is_active(pl_state_sts) ||
      pl_state_sts == STS_LINKERROR && (pl_stallreq || lp_stallack);
  endproperty

  // Offer is held unchanged until it is accepted or Active ends. A
  // transmitter on its own clock observes that end up to one round trip late,
  // when FDI may already be Active again.
  logic recently_left;
  if (ONE_CLOCK) begin : g_seen_next_cycle
    assign recently_left = !was_active;
  end else begin : g_seen_late
    logic recently_inactive;
    crossing_round_model #(.EDGES(CROSSING_EDGES)) u_inactive (
      .from_clk(ctrl_clk), .from_rst(ctrl_rst), .now(!is_active(pl_state_sts)),
      .to_clk(clk), .to_rst(rst), .recently_high(recently_inactive));
    logic was_active_on_ctrl;
    always_ff @(posedge ctrl_clk or posedge ctrl_rst) begin
      if (ctrl_rst) was_active_on_ctrl <= 1'b0;
      else was_active_on_ctrl <= is_active(pl_state_sts);
    end
    logic in_round_trip, in_round_trip_q;
    crossing_round_model #(.EDGES(CROSSING_EDGES)) u_left (
      .from_clk(ctrl_clk), .from_rst(ctrl_rst),
      .now(was_active_on_ctrl && !is_active(pl_state_sts)),
      .to_clk(clk), .to_rst(rst), .recently_high(in_round_trip));
    always_ff @(posedge clk or posedge rst) begin
      if (rst) in_round_trip_q <= 1'b0;
      else in_round_trip_q <= in_round_trip;
    end

    // Offer may end late only within a round trip after FDI has left Active,
    // plus one cycle for an offer from its last cycle. Also only while the
    // transmitter may not yet have observed the time outside Active.
    assign recently_left = recently_inactive &&
        (in_round_trip || in_round_trip_q);
  end
  adapter_to_rdi_tx_props #(
    .ADAPTER_IS_DUT(PROTOCOL_IS_DUT), .DATA_IS_HELD(PROTOCOL_IS_DUT),
    .W(8 * N_BYTES + $bits(lp_stream))
  ) u_hold (
    .clk, .rst, .lp_irdy, .lp_valid, .lp_data({lp_stream, lp_data}), .pl_trdy,
    .clear(!is_active(pl_state_sts) || recently_left));

  if (PROTOCOL_IS_DUT) begin : g_protocol
    assert_fdi_transfer_outputs_low_in_reset: assert property (
        disable iff (1'b0) p_outputs_low_in_reset
    );

    assert_fdi_transfer_data_zero_in_reset: assert property (
        disable iff (1'b0) p_data_zero_in_reset
    );

    assert_fdi_transfer_stream_id: assert property (p_stream_id);

    assert_fdi_transfer_stream_id_in_reset: assert property (disable iff (1'b0)
      p_stream_id_in_reset);

    assert_fdi_transfer_tied_stream_id_stable: assert property (
        p_tied_stream_id_stable
    );

    assume_fdi_transfer_trdy_low_in_reset: assume property (
        disable iff (1'b0) p_trdy_low_in_reset
    );
    if (ONE_CLOCK) begin : g_one_clock
      assert_fdi_transfer_no_transfer_outside_active: assert property (
          p_no_transfer_outside_active
      );

      // This Protocol Layer never drives lp_irdy high in Reset, so the rule
      // about its fall there has nothing to check
      assert_fdi_transfer_no_irdy_in_reset_state: assert property (
          p_no_irdy_in_reset_state
      );

      assume_fdi_transfer_trdy_only_in_allowed_state: assume property (
          p_trdy_only_in_allowed_state
      );
    end else begin : g_crosses
      cover_fdi_transfer_offer_withdrawn_late: cover property (
          word_offered && !pl_trdy ##1
            !word_offered && recently_left
      );

      // Active is left and entered again before the transmitter observes it
      cover_fdi_transfer_offer_withdrawn_in_next_active: cover property (
          word_offered && !pl_trdy ##1
            !word_offered && recently_left && is_active(pl_state_sts)
      );
    end
  end else begin : g_adapter
    assume_fdi_transfer_outputs_low_in_reset: assume property (
        disable iff (1'b0) p_outputs_low_in_reset
    );

    assume_fdi_transfer_data_zero_in_reset: assume property (
        disable iff (1'b0) p_data_zero_in_reset
    );

    assume_fdi_transfer_stream_id: assume property (p_stream_id);

    assume_fdi_transfer_stream_id_in_reset: assume property (disable iff (1'b0)
      p_stream_id_in_reset);

    assume_fdi_transfer_tied_stream_id_stable: assume property (
        p_tied_stream_id_stable
    );

    assert_fdi_transfer_trdy_low_in_reset: assert property (
        disable iff (1'b0) p_trdy_low_in_reset
    );
    if (ONE_CLOCK) begin : g_one_clock
      assume_fdi_transfer_no_offer_outside_active: assume property (
          p_no_offer_outside_active
      );

      assume_fdi_transfer_no_irdy_in_reset_state: assume property (
          p_no_irdy_in_reset_state
      );

      assume_fdi_transfer_irdy_falls_eventually_in_reset_state: assume property
          (
              p_irdy_falls_eventually_in_reset_state
          );
    end

    // With two clocks a late offer may remain outside Active, and must not be
    // accepted there
    assert_fdi_transfer_trdy_only_in_allowed_state: assert property (
        p_trdy_only_in_allowed_state
    );
  end

  cover_fdi_transfer_transfers_back_to_back: cover property (
      word_accepted ##1 word_accepted
  );

  cover_fdi_transfer_offer_waits_for_trdy: cover property (
      word_offered && !pl_trdy ##1 word_offered && !pl_trdy ##1 word_accepted
  );

endmodule

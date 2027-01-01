// Checks how the TX domain gates pl_trdy and follows Active, with its Active,
// gate and drain inputs free to change at any time

module mainband_tx_domain_trdy_fv (
  input logic clk,
  input logic rst,
  input logic ctrl_mainbandActive,
  input logic ctrl_trdyEnable,
  input logic ctrl_stallDrain,
  input logic trdy_open,
  input logic word_active,
  input logic word_clear,
  input logic tx_ready,
  input logic lp_valid,
  input logic lp_irdy,
  input logic pattern_cross_reqBits_mode_burstMode,
  input logic ctrl_inLinkInit,
  input logic ctrl_inPatternState,
  input logic ctrl_rxClkCalSendFwClkPattern,
  input logic ctrl_rxClkCalSendTrkPattern,
  input logic ctrl_isActive,
  input logic ctrl_continuous,
  input logic ctrl_quarterRate,
  input logic ctrl_negotiatedBy8,
  input logic [2:0] ctrl_localTxFunctionalLanes,
  input logic ctrl_scramblerResetLfsr,
  input logic pl_trdy
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  tx_domain_to_rdi_props #(.DOMAIN_IS_DUT(1'b1),
      .HAS_SEPARATE_CLOCKS(1'b1)) u_to_rdi (
    .clk, .rst, .pl_trdy, .trdy_enable(ctrl_trdyEnable), .trdy_open);

  // Serializer keeps accepting words
  assume_mainband_tx_trdy_serializer_ready_fair: assume property (
      s_eventually tx_ready
  );

  // Offer is accepted while the gate copy is open in Active or a drain, the
  // modes are stable and the lanes are free for data, as the LTSM leaves them
  // in Active
  wire lanes_free_for_data = !pattern_cross_reqBits_mode_burstMode &&
      !ctrl_inLinkInit &&
    !ctrl_inPatternState &&
    !ctrl_rxClkCalSendFwClkPattern && !ctrl_rxClkCalSendTrkPattern;
  wire modes_steady = $stable({ctrl_mainbandActive, ctrl_stallDrain,
      ctrl_isActive,
    ctrl_continuous, ctrl_quarterRate, ctrl_negotiatedBy8,
    ctrl_localTxFunctionalLanes}) && !ctrl_scramblerResetLfsr;
  wire offer_must_be_accepted = trdy_open && (ctrl_mainbandActive ||
      ctrl_stallDrain) &&
    lanes_free_for_data && modes_steady && lp_valid && lp_irdy;

  assert_mainband_tx_trdy_offer_accepted: assert property (
      offer_must_be_accepted |->
          s_eventually (pl_trdy || !offer_must_be_accepted)
  );

  // pl_trdy also rises without an offer, which shows the Adapter after a stall
  // that RDI continues
  wire trdy_expected = trdy_open && (ctrl_mainbandActive || ctrl_stallDrain) &&
    lanes_free_for_data && modes_steady && !(lp_valid && lp_irdy);

  assert_mainband_tx_trdy_without_offer: assert property (
      trdy_expected |-> s_eventually (pl_trdy || !trdy_expected)
  );

  // Cycles since reset, saturating at 4, so $past never samples a cycle in
  // reset
  logic [2:0] cycles_since_reset;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_since_reset <= '0;
    else if (cycles_since_reset != 3'd4) begin
      cycles_since_reset <= cycles_since_reset + 3'd1;
    end
  end

  // Lanes follow Active in both directions through its Sync3, which may add
  // one cycle. Every other TX target holds Active stable, and an Active stuck
  // high would keep retrain patterns off the lanes.
  assert_mainband_tx_trdy_active_follows_through_sync: assert property (
      cycles_since_reset < 3'd3 ? !word_active
                 : word_active == $past(ctrl_mainbandActive, 3) ||
                   (cycles_since_reset == 3'd4 ?
                       word_active == $past(ctrl_mainbandActive, 4)
                                : !word_active)
  );

  assert_mainband_tx_trdy_clear_outside_active: assert property (
      word_clear == !word_active
  );

  // Adapter offer is accepted only in Active or to drain a LinkError
  wire may_accept_data = ctrl_mainbandActive || ctrl_stallDrain;

  assert_mainband_tx_trdy_only_in_active_or_drain: assert property (
      pl_trdy |-> cycles_since_reset >= 3'd3 && $past(may_accept_data, 3) ||
                  cycles_since_reset == 3'd4 && $past(may_accept_data, 4)
  );

  cover_mainband_tx_trdy_active_fall: cover property ($fell(word_active));

  cover_mainband_tx_trdy_active_again: cover property (
      $fell(word_active) ##[1:$] $rose(word_active)
  );

  // pl_trdy rises, and falls as the gate closes
  cover_mainband_tx_trdy_gate_open: cover property (pl_trdy && trdy_open);

  cover_mainband_tx_trdy_falls_with_gate: cover property (
      $past(pl_trdy) && !pl_trdy && !trdy_open
  );

  // Drain of a LinkError, with Active low
  cover_mainband_tx_trdy_drain_accepts: cover property (
      pl_trdy && ctrl_stallDrain && !ctrl_mainbandActive
  );

endmodule

bind MainbandTxDomainView mainband_tx_domain_trdy_fv u_fv (.*);

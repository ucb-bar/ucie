// Interface checkers at the Adapter's pins. The rules of the PHY and the
// Protocol Layer are assumed, and the Adapter's own rules are checked with
// flits as well.

bind D2DAdapterView rdi_status_props #(
  .RDI_IS_DUT(1'b0), .HAS_POWER_STATES(1'b0)
) u_rdi_status (.clk, .rst(dom_rst), .rdi_state(rdi_plStateSts));

bind D2DAdapterView rdi_stall_props #(
  .RDI_IS_DUT(1'b0)
) u_rdi_stall (
  .clk, .rst(dom_rst), .rdi_state(rdi_plStateSts), .req(rdi_plStallReq),
  .ack(rdi_lpStallAck));

bind D2DAdapterView rdi_phy_props #(
  .RDI_IS_DUT(1'b0), .HAS_WAIT_RULES(1'b0), .HAS_DATA_RULES(1'b0),
  .MIN_RETRAIN_CYCLES(6)
) u_rdi_phy (
  .clk, .rst(dom_rst), .tx_clk(clk), .tx_rst(dom_rst), .rx_clk(clk),
  .rx_rst(dom_rst), .rdi_state(rdi_plStateSts), .inband_pres(rdi_plInbandPres),
  .trdy(rdi_plTrdy), .valid(rdi_plValid), .error(rdi_plError),
  .trainerror(rdi_plTrainError), .cerror(rdi_plCError),
  .nferror(rdi_plNfError), .phyinrecenter(rdi_plPhyInRecenter),
  .max_speedmode(rdi_plMaxSpeedmode), .lnk_cfg(rdi_plLnkCfg),
  .stall_req(rdi_plStallReq), .stall_ack(rdi_lpStallAck),
  .clk_req(rdi_plClkReq), .clk_ack(rdi_lpClkAck),
  .lp_state_req(rdi_lpStateReq), .lp_linkerror(rdi_lpLinkError),
  .lp_offer(rdi_lpIrdy && rdi_lpValid), .link_error_min(24'd16));

// Protocol Layer of another vendor may request a power state
bind D2DAdapterView fdi_state_props #(
  .PROTOCOL_IS_DUT(1'b0), .NO_POWER_REQUEST(1'b0),

  // These covers are in the protocol_layer target
  .COVER_AND_BACK(1'b0)
) u_fdi_state (
  .clk, .rst(dom_rst), .lp_state_req(fdi_lpStateReq),
  .lp_linkerror(fdi_lpLinkError), .pl_state_sts(fdi_plStateSts),
  .pl_inband_pres(fdi_plInbandPres));

bind D2DAdapterView req_ack_handshake_props #(
  .REQUESTER_IS_DUT(1'b1)
) u_rx_active (
  .clk, .rst(dom_rst), .req(fdi_plRxActiveReq), .ack(fdi_lpRxActiveSts));

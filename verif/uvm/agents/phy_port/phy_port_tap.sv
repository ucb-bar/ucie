// Bound into each die. While the agent responds, its pins replace those of the
// PHY, and the PHY is held at the old rate for as long as the agent requires
module phy_port_tap (
  input logic       clock,
  input logic       reset,
  input logic [3:0] rate,
  input logic       rate_req,
  input logic       rate_ack,
  input logic       lock,
  input logic       switch_req,
  input logic       switch_ack,
  input logic [3:0] local_rate,
  input logic       local_lock,
  input logic       local_switch_ack,
  input logic       local_clk_chosen,
  input logic       local_clk_on
);
  phy_port_if pins (.*);

  always @(pins.answering)
    if (pins.answering) begin
      force UcieTL.controller.io_phyFacingIo_phy_freqAck = pins.ack;
      force UcieTL.controller.io_phyFacingIo_phy_pllLock =
        pins.keep_previous_lock ? pins.previous_lock : pins.show_lock & pins.local_lock;
      force UcieTL.controller.io_phyFacingIo_phy_rxClkFromTxQAck =
        pins.switched;
    end else begin
      release UcieTL.controller.io_phyFacingIo_phy_freqAck;
      release UcieTL.controller.io_phyFacingIo_phy_pllLock;
      release UcieTL.controller.io_phyFacingIo_phy_rxClkFromTxQAck;
    end

  // Forced after the synchronizer of the block, which leaves the controller's
  // pin unchanged
  always @(pins.keep_previous_lock)
    if (pins.keep_previous_lock) force UcieTL.clkRegs.freqSelSync = pins.stale_rate;
    else release UcieTL.clkRegs.freqSelSync;
endmodule

bind UcieTL phy_port_tap u_phy_port (
  .clock          (controller.auto_clock_in_clock),
  .reset          (controller.controllerInReset),
  .rate           (controller.io_phyFacingIo_phy_freqSel),
  .rate_req       (controller.io_phyFacingIo_phy_freqReq),
  .rate_ack       (controller.io_phyFacingIo_phy_freqAck),
  .lock           (controller.io_phyFacingIo_phy_pllLock),
  .switch_req     (controller.io_phyFacingIo_phy_rxClkFromTxQReq),
  .switch_ack     (controller.io_phyFacingIo_phy_rxClkFromTxQAck),
  .local_rate       (clkRegs.freqSelSync),
  .local_lock       (signals.io_pllLock),
  .local_switch_ack (signals.io_rxClkFromTxQAck),
  .local_clk_chosen (clkRegs.io_rxClkFromTxQ),
  .local_clk_on     (clkRegs.io_rxClkEn && clkRegs.io_rxDividerRstb)
);

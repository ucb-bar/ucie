// Bound into each die. While the agent answers, its pins replace those of the
// design's PHY, which is held at the old rate as long as the agent requires.
module phy_port_tap (
  input logic       clock,
  input logic       reset,
  input logic [3:0] rate,
  input logic       rate_req,
  input logic       rate_ack,
  input logic       lock,
  input logic       switch_req,
  input logic       switch_ack,
  input logic [3:0] own_rate,
  input logic       own_lock,
  input logic       own_switch_ack,
  input logic       own_clk_chosen,
  input logic       own_clk_on
);
  phy_port_if pins (.*);

  always @(pins.answering)
    if (pins.answering) begin
      force UcieTL.controller.io_phyFacingIo_phy_freqAck = pins.ack;
      force UcieTL.controller.io_phyFacingIo_phy_pllLock =
        pins.keep_old ? pins.old_lock : pins.show_lock & pins.own_lock;
      force UcieTL.controller.io_phyFacingIo_phy_rxClkFromTxQAck =
        pins.switched;
    end else begin
      release UcieTL.controller.io_phyFacingIo_phy_freqAck;
      release UcieTL.controller.io_phyFacingIo_phy_pllLock;
      release UcieTL.controller.io_phyFacingIo_phy_rxClkFromTxQAck;
    end

  // Forced after the block's synchronizer, so the controller's pin isn't
  // affected
  always @(pins.keep_old)
    if (pins.keep_old) force UcieTL.clkRegs.freqSelSync = pins.old_rate;
    else release UcieTL.clkRegs.freqSelSync;
endmodule

bind UcieTL phy_port_tap u_phy_port (
  .clock          (controller.auto_clock_in_clock),
  .reset          (controller.ucieDigital_logicalPhy.reset),
  .rate           (controller.io_phyFacingIo_phy_freqSel),
  .rate_req       (controller.io_phyFacingIo_phy_freqReq),
  .rate_ack       (controller.io_phyFacingIo_phy_freqAck),
  .lock           (controller.io_phyFacingIo_phy_pllLock),
  .switch_req     (controller.io_phyFacingIo_phy_rxClkFromTxQReq),
  .switch_ack     (controller.io_phyFacingIo_phy_rxClkFromTxQAck),
  .own_rate       (clkRegs.freqSelSync),
  .own_lock       (signals.io_pllLock),
  .own_switch_ack (signals.io_rxClkFromTxQAck),
  .own_clk_chosen (clkRegs.io_rxClkFromTxQ),
  .own_clk_on     (clkRegs.io_rxClkEn && clkRegs.io_rxDividerRstb)
);

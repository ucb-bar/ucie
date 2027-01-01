// Bound into each die. While an agent sends words, they replace those of the
// TileLink side, and no arriving word reaches that side.
module word_tap (
  input logic                                 tx_clock,
  input logic                                 tx_ready,
  input logic                                 tx_valid,
  input logic [word_agent_pkg::WORD_BITS-1:0] tx_data,
  input logic                                 rx_clock,
  input logic                                 rx_valid,
  input logic [word_agent_pkg::WORD_BITS-1:0] rx_data,
  input logic                                 chip_clock,
  input logic                                 engine_gives,
  input logic                                 engine_gets,
  input logic [word_agent_pkg::WORD_BITS-1:0] engine_gives_data,
  input logic [word_agent_pkg::WORD_BITS-1:0] engine_gets_data,
  input logic                                 rdi_gives,
  input logic                                 rx_reset,
  input logic                                 rx_drop,

  // Valid of both directions at the PHY, one word at a time
  input logic [word_agent_pkg::LANE_BITS-1:0] phy_tx_valid,
  input logic [word_agent_pkg::LANE_BITS-1:0] phy_rx_valid,

  // Adapter's two sides
  input logic       fdi_stall,
  input logic [3:0] fdi_state,
  input logic       rdi_stall,
  input logic [3:0] rdi_state,
  input logic                                 rdi_ready
);
  localparam logic [3:0] ACTIVE = 4'h1;

  word_if pins (.*);

  // Stall is required before the state changes, not before the request. A
  // remote may therefore still send after it has requested LinkReset or
  // Disabled, until the answer. This Adapter stalls earlier, so its Physical
  // Layer receives the agent's words directly.
  wire late_words = pins.driving && pins.sends_on && fdi_stall === 1'b1 &&
                    fdi_state === ACTIVE && rdi_state === ACTIVE;
  wire late_ready = rdi_ready === 1'b1 && rdi_stall === 1'b0;

  // Valid doesn't depend on ready, as a Physical Layer may assert ready only
  // after it samples a word
  wire late_valid = pins.valid && rdi_stall === 1'b0;

  always @(late_words)
    if (late_words) begin
      force UcieTL.controller.io_chipFacingIo_mainbandTx_ready = late_ready;
      force UcieTL.controller.ucieDigital_logicalPhy.io_rdi_lpIrdy = late_valid;
      force UcieTL.controller.ucieDigital_logicalPhy.io_rdi_lpValid = late_valid;
      force UcieTL.controller.ucieDigital_logicalPhy.io_rdi_lpData = pins.data;
    end else begin
      release UcieTL.controller.io_chipFacingIo_mainbandTx_ready;
      release UcieTL.controller.ucieDigital_logicalPhy.io_rdi_lpIrdy;
      release UcieTL.controller.ucieDigital_logicalPhy.io_rdi_lpValid;
      release UcieTL.controller.ucieDigital_logicalPhy.io_rdi_lpData;
    end

  always @(pins.driving)
    if (pins.driving) begin
      force UcieTL.controller.io_chipFacingIo_mainbandTx_valid     = pins.valid;
      force UcieTL.controller.io_chipFacingIo_mainbandTx_bits_data = pins.data;
      force UcieTL.protocols_engine.io_rx_valid                    = 1'b0;
    end else begin
      release UcieTL.controller.io_chipFacingIo_mainbandTx_valid;
      release UcieTL.controller.io_chipFacingIo_mainbandTx_bits_data;
      release UcieTL.protocols_engine.io_rx_valid;
    end
endmodule

bind UcieTL word_tap u_words (
  .tx_clock (controller.io_chipFacingIo_clkRst_txDivClk),
  .tx_ready (controller.io_chipFacingIo_mainbandTx_ready),
  .tx_valid (controller.io_chipFacingIo_mainbandTx_valid),
  .tx_data  (controller.io_chipFacingIo_mainbandTx_bits_data),
  .rx_clock (controller.io_chipFacingIo_clkRst_rxDivClk),
  .rx_valid (controller.io_chipFacingIo_mainbandRx_valid),
  .rx_data  (controller.io_chipFacingIo_mainbandRx_bits_data),
  .chip_clock   (protocols_engine.clock),
  .engine_gives (protocols_engine.io_tx_valid && protocols_engine.io_tx_ready),
  .engine_gets  (protocols_engine.io_rx_valid),
  .engine_gives_data (512'(protocols_engine.io_tx_bits)),
  .engine_gets_data  (512'(protocols_engine.io_rx_bits)),
  .rdi_gives    (controller.ucieDigital_logicalPhy.io_rdi_plValid),
  .rx_reset     (controller.io_chipFacingIo_clkRst_rxDivRst),
  .rx_drop      (controller.io_chipFacingIo_rxDrop),
  .phy_tx_valid (phy.io_tx_valid),
  .phy_rx_valid (phy.io_rx_valid),
  .fdi_stall    (controller.ucieDigital_d2dAdapter.io_fdi_plStallReq),
  .fdi_state    (controller.ucieDigital_d2dAdapter.io_fdi_plStateSts),
  .rdi_stall    (controller.ucieDigital_logicalPhy.io_rdi_plStallReq),
  .rdi_state    (controller.ucieDigital_logicalPhy.io_rdi_plStateSts),
  .rdi_ready    (controller.ucieDigital_logicalPhy.io_rdi_plTrdy)
);

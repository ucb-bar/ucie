// Replaces the mainband Lanes of the design's PHY, to check that the controller
// works with any PHY that meets its stated requirements. This model has no eye,
// so a pass is never evidence of margin or of 32 GT/s on a chip.
`timescale 1ps/100fs
module Phy
  import ideal_phy_pkg::*;
(
`include "ideal_phy_ports.svh"
);
  logic [WORD_UI-1:0] tx_words  [SideLaneCount];
  logic               tx_enable [SideLaneCount];
  wire                tx_bumps  [SideLaneCount];
  logic [WORD_UI-1:0] rx_words  [SideLaneCount];
  logic               rx_enable [SideLaneCount];
  logic               rx_bumps  [SideLaneCount];

  assign tx_words = '{
    io_tx_data_0, io_tx_data_1, io_tx_data_2, io_tx_data_3, io_tx_data_4,
    io_tx_data_5, io_tx_data_6, io_tx_data_7, io_tx_data_8, io_tx_data_9,
    io_tx_data_10, io_tx_data_11, io_tx_data_12, io_tx_data_13, io_tx_data_14,
    io_tx_data_15, io_tx_valid, io_tx_track, io_tx_clkp, io_tx_clkn
  };

  // Driver with every leg off releases its Lane
  assign tx_enable = '{
    |io_regs_txctl_0_tile_ENP, |io_regs_txctl_1_tile_ENP,
    |io_regs_txctl_2_tile_ENP, |io_regs_txctl_3_tile_ENP,
    |io_regs_txctl_4_tile_ENP, |io_regs_txctl_5_tile_ENP,
    |io_regs_txctl_6_tile_ENP, |io_regs_txctl_7_tile_ENP,
    |io_regs_txctl_8_tile_ENP, |io_regs_txctl_9_tile_ENP,
    |io_regs_txctl_10_tile_ENP, |io_regs_txctl_11_tile_ENP,
    |io_regs_txctl_12_tile_ENP, |io_regs_txctl_13_tile_ENP,
    |io_regs_txctl_14_tile_ENP, |io_regs_txctl_15_tile_ENP,
    |io_regs_txctl_16_tile_ENP, |io_regs_txctl_17_tile_ENP,
    |io_regs_txctl_18_tile_ENP, |io_regs_txctl_19_tile_ENP
  };
  assign {
    io_top_txData_0, io_top_txData_1, io_top_txData_2, io_top_txData_3,
    io_top_txData_4, io_top_txData_5, io_top_txData_6, io_top_txData_7,
    io_top_txData_8, io_top_txData_9, io_top_txData_10, io_top_txData_11,
    io_top_txData_12, io_top_txData_13, io_top_txData_14, io_top_txData_15,
    io_top_txValid, io_top_txTrack, io_top_txClkP, io_top_txClkN
  } = {>>{tx_bumps}};

  assign rx_bumps = '{
    io_top_rxData_0, io_top_rxData_1, io_top_rxData_2, io_top_rxData_3,
    io_top_rxData_4, io_top_rxData_5, io_top_rxData_6, io_top_rxData_7,
    io_top_rxData_8, io_top_rxData_9, io_top_rxData_10, io_top_rxData_11,
    io_top_rxData_12, io_top_rxData_13, io_top_rxData_14, io_top_rxData_15,
    io_top_rxValid, io_top_rxTrack, io_top_rxClkP, io_top_rxClkN
  };
  assign io_rx_data_0 = rx_words[0];
  assign io_rx_data_1 = rx_words[1];
  assign io_rx_data_2 = rx_words[2];
  assign io_rx_data_3 = rx_words[3];
  assign io_rx_data_4 = rx_words[4];
  assign io_rx_data_5 = rx_words[5];
  assign io_rx_data_6 = rx_words[6];
  assign io_rx_data_7 = rx_words[7];
  assign io_rx_data_8 = rx_words[8];
  assign io_rx_data_9 = rx_words[9];
  assign io_rx_data_10 = rx_words[10];
  assign io_rx_data_11 = rx_words[11];
  assign io_rx_data_12 = rx_words[12];
  assign io_rx_data_13 = rx_words[13];
  assign io_rx_data_14 = rx_words[14];
  assign io_rx_data_15 = rx_words[15];
  assign io_rx_valid = rx_words[SideLaneValid];
  assign io_rx_track = rx_words[SideLaneTrack];
  assign io_rx_clkp = rx_words[SideLaneClkP];

  // Design's PHY has its receivers always on and leaves these outputs open,
  // so they don't reach its ports
`define IDEAL_RX_ON(NAME) UcieTL.controller.io_phyFacingIo_phy_lanes_mbRx``NAME
  assign rx_enable = '{
    `IDEAL_RX_ON(DataEn_0), `IDEAL_RX_ON(DataEn_1), `IDEAL_RX_ON(DataEn_2), `IDEAL_RX_ON(DataEn_3),
    `IDEAL_RX_ON(DataEn_4), `IDEAL_RX_ON(DataEn_5), `IDEAL_RX_ON(DataEn_6), `IDEAL_RX_ON(DataEn_7),
    `IDEAL_RX_ON(DataEn_8), `IDEAL_RX_ON(DataEn_9), `IDEAL_RX_ON(DataEn_10),
        `IDEAL_RX_ON(DataEn_11),
    `IDEAL_RX_ON(DataEn_12), `IDEAL_RX_ON(DataEn_13), `IDEAL_RX_ON(DataEn_14),
        `IDEAL_RX_ON(DataEn_15),
    `IDEAL_RX_ON(ValidEn), `IDEAL_RX_ON(TrackEn), `IDEAL_RX_ON(ClkEn), `IDEAL_RX_ON(ClkEn)
  };
`undef IDEAL_RX_ON

  ideal_sender sender (
    .div_clk (io_clkRst_txDivClk),
    .words   (tx_words),
    .enable  (tx_enable),
    .bumps   (tx_bumps)
  );

  ideal_receiver receiver (
    .bumps             (rx_bumps),
    .enable            (rx_enable),
    .own_div_clk       (io_clkRst_txDivClk),
    .use_own_clk       (io_clkRst_rxClkFromTxQ),
    .clk_en            (io_clkRst_rxClkEn),
    .divider_rstb      (io_clkRst_rxDividerRstb),
    .datapath_rst      (io_clkRst_rxDatapathRst),
    .words             (rx_words),
    .div_clk           (io_clkRst_rxDivClk),
    .datapath_rst_sync (io_clkRst_rxDatapathRstSync)
  );

  // Clock tile and the sideband of the design's PHY stay in use
  phy_core core (
    .*,
    .io_rx_data_0 (), .io_rx_data_1 (), .io_rx_data_2 (), .io_rx_data_3 (),
    .io_rx_data_4 (), .io_rx_data_5 (), .io_rx_data_6 (), .io_rx_data_7 (),
    .io_rx_data_8 (), .io_rx_data_9 (), .io_rx_data_10 (), .io_rx_data_11 (),
    .io_rx_data_12 (), .io_rx_data_13 (), .io_rx_data_14 (), .io_rx_data_15 (),
    .io_rx_valid (), .io_rx_track (), .io_rx_clkp (), .io_top_txData_0 (),
    .io_top_txData_1 (), .io_top_txData_2 (), .io_top_txData_3 (),
    .io_top_txData_4 (), .io_top_txData_5 (), .io_top_txData_6 (),
    .io_top_txData_7 (), .io_top_txData_8 (), .io_top_txData_9 (),
    .io_top_txData_10 (), .io_top_txData_11 (), .io_top_txData_12 (),
    .io_top_txData_13 (), .io_top_txData_14 (), .io_top_txData_15 (),
    .io_top_txValid (), .io_top_txTrack (), .io_top_txClkP (),
    .io_top_txClkN (), .io_clkRst_rxDivClk (), .io_clkRst_rxDatapathRstSync ()
  );
endmodule

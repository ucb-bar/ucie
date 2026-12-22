module ucie_clk_dist_network(
    input txClk,
    input txClkQ,

    output txClkDivClk,
    output rxClkDivClk,

    input rxClk,
    // Selects TxClkQ for the RX clock instead of the forwarded clock.
    input rxClkFromTxQ,
    // The RX clock gate's enable, and its reset: active high, asynchronous.
    input rxClkGateEn,
    input rxClkGateRst,
    output [19:0] txLaneClk,
    output [18:0] rxLaneClk,

    // The tester's lanes (TX data debug, loopback TX, loopback RX). The TX
    // data debug lane takes the PSIJ trainer PLL with txDebugClkFromPsijPll.
    output [2:0] testTxLaneClk,

    // The clocking tile's bypass, sideband bypass and reference clocks, each
    // from its bump's clock receiver.
    input bypassClk,
    input digitalBypassClk,
    output tileBypassClk,
    output tileDigitalBypassClk,
    input sidebandBypassClk,
    input refClk,
    output tileSidebandBypassClk,
    output tileRefClk,

    // The clocking tile's PLL outputs, back into the tile: each PLL's output
    // to the TX clock generator and both dividers.
    input pll8Clk,
    input pll12Clk,
    output tileTxClkGenPll8Clk,
    output tileTxClkGenPll12Clk,
    output tilePhyTestDivPll8Clk,
    output tilePhyTestDivPll12Clk,
    output tileSbDivPll8Clk,
    output tileSbDivPll12Clk,
    // The clocking tile's own clocks between its macros, sensed only.
    input txClkGenTxClk,
    input txClkGenTxClkQ,
    input txDelayLineVout,

    // The tester's observation dividers: the clock into each, and what comes
    // back out of them. `txClkDiv16` and `rxClkDiv16` are the global dividers'
    // outputs, which the TX and RX observation dividers take.
    output txClkQDebugDivClk,
    output txDebugDivClk,
    output rxDebugDivClk,
    // The TX global divider's output into the digital: the TX word clock, out
    // of a buffer beside the divider so the divider drives no long wire.
    output txWordClk,
    input txClkQDiv16,
    input txClkDiv16,
    input txClkDiv256,
    input rxClkDiv16,
    input rxClkDiv256,

    // The PSIJ tracker's reference: the RX clock from the tree's root into a
    // divide by 16, and the divided clock back out to the tracker.
    output psijTrackerRefDivClk,
    input psijTrackerRefDiv16,
    output psijTrackerRefClk,

    // The PSIJ trainer PLL's reference clock, and its output into its
    // observation divider and the TX data debug lane's clock mux.
    output psijPllRefClk,
    input psijPllClk,
    output psijPllDebugDivClk,
    input psijPllDiv16,
    input txDebugClkFromPsijPll,

    // The clocks the tester's two observation muxes take, one copy per mux.
    output [1:0] muxTxClkQDiv16,
    output [1:0] muxPsijPllDiv16,
    output [1:0] muxDigitalBypassClk,
    output [1:0] muxSidebandBypassClk,
    output [1:0] muxRefClk,
    output [1:0] muxTxClkDiv256,
    output [1:0] muxRxClkDiv256
);
    // Lane map for numLanes = 16, both directions: 0..15 data, 16 valid, 17
    // track, 18 and 19 the two forwarded-clock lanes. The TX clock lanes run off
    // the quadrature phase so the transmitted clock is centered in the data eye;
    // everything else on TX runs off the in-phase clock. RX has no tile on the
    // N clock lane; every other RX lane, the P clock lane's deserializer
    // included, runs off the RX clock.
    // The RX clock mux, at the root of the RX tree, and the RX clock gate
    // after it.
    wire rxClkMux = rxClkFromTxQ ? txClkQ : rxClk;
    wire rxClkSel;
    clk_sync_gate_rst rx_gate (
        .clk_in(rxClkMux),
        .enable(rxClkGateEn),
        .rst(rxClkGateRst),
        .clk_gated(rxClkSel)
    );

    localparam integer TXCLKP_LANE = 18;
    localparam integer TXCLKN_LANE = 19;

    // Each lane's clock before distribution. The two forwarded-clock lanes run
    // off the quadrature phase, everything else off the in-phase clock.
    wire [19:0] txLaneSrc;
    generate
        for (genvar i = 0; i < 20; i++) begin
            assign txLaneSrc[i] =
                (i == TXCLKP_LANE || i == TXCLKN_LANE) ? txClkQ : txClk;
        end
    endgenerate

`ifdef UCIE_CLK_SKEW
    // Under the analog models the network is a real tree, and its arms are not
    // the same length: each lane picks up its own static delay, drawn once per
    // elaboration. That skew is what a per-lane delay trim exists to absorb,
    // so a sweep run against a skewless fanout cannot show the trim doing
    // anything -- every lane trains to the same code whatever the models
    // underneath say.
    //
    // `clocking_distribution_model` fans one clock out to sixteen, so the
    // lanes are grouped by the clock they take: the data lanes off the
    // in-phase clock, valid and track off the same but through their own arm,
    // and the two forwarded-clock lanes off the quadrature clock. On RX the
    // P clock lane shares valid and track's arm. Outputs beyond what a group
    // needs are left unused.
    //
    // Off by default, including under the analog models: the tree is eighty
    // analog clock nets and costs several times the run time of the fanout.
    // A sweep that is demonstrating per-lane trim turns it on; everything
    // else, digital or analog, takes the plain fanout below.
    clocking_distribution_model #(
        .propagation_delay_mu(`CLK_DIST_DELAY_MU),
        .propagation_delay_sigma(`CLK_DIST_DELAY_SIGMA)
    ) tx_data_dist (.clk_in(txClk), .clk_out(txLaneClk[15:0]));

    wire [15:0] tx_aux;
    clocking_distribution_model #(
        .propagation_delay_mu(`CLK_DIST_DELAY_MU),
        .propagation_delay_sigma(`CLK_DIST_DELAY_SIGMA)
    ) tx_aux_dist (.clk_in(txClk), .clk_out(tx_aux));
    assign txLaneClk[16] = tx_aux[0];
    assign txLaneClk[17] = tx_aux[1];

    wire [15:0] tx_q;
    clocking_distribution_model #(
        .propagation_delay_mu(`CLK_DIST_DELAY_MU),
        .propagation_delay_sigma(`CLK_DIST_DELAY_SIGMA)
    ) tx_q_dist (.clk_in(txClkQ), .clk_out(tx_q));
    assign txLaneClk[TXCLKP_LANE] = tx_q[0];
    assign txLaneClk[TXCLKN_LANE] = tx_q[1];

    clocking_distribution_model #(
        .propagation_delay_mu(`CLK_DIST_DELAY_MU),
        .propagation_delay_sigma(`CLK_DIST_DELAY_SIGMA)
    ) rx_data_dist (.clk_in(rxClkSel), .clk_out(rxLaneClk[15:0]));

    wire [15:0] rx_aux;
    clocking_distribution_model #(
        .propagation_delay_mu(`CLK_DIST_DELAY_MU),
        .propagation_delay_sigma(`CLK_DIST_DELAY_SIGMA)
    ) rx_aux_dist (.clk_in(rxClkSel), .clk_out(rx_aux));
    assign rxLaneClk[16] = rx_aux[0];
    assign rxLaneClk[17] = rx_aux[1];
    assign rxLaneClk[18] = rx_aux[2];
`else
    assign txLaneClk = txLaneSrc;
    generate
        for (genvar i = 0; i < 19; i++) begin
            assign rxLaneClk[i] = rxClkSel;
        end
    endgenerate
`endif

    // The divider clocks take the tree's nominal delay and none of its spread,
    // so the global dividers sit in the middle of the lane spread rather than
    // at one edge of it.
    assign txClkDivClk = txClk;
    assign rxClkDivClk = rxClkSel;

    assign testTxLaneClk = {txClk, txClk, txDebugClkFromPsijPll ? psijPllClk : txClk};

    assign tileBypassClk = bypassClk;
    assign tileDigitalBypassClk = digitalBypassClk;
    assign tileSidebandBypassClk = sidebandBypassClk;
    assign tileRefClk = refClk;

    assign tileTxClkGenPll8Clk = pll8Clk;
    assign tileTxClkGenPll12Clk = pll12Clk;
    assign tilePhyTestDivPll8Clk = pll8Clk;
    assign tilePhyTestDivPll12Clk = pll12Clk;
    assign tileSbDivPll8Clk = pll8Clk;
    assign tileSbDivPll12Clk = pll12Clk;

    assign txClkQDebugDivClk = txClkQ;
    assign txDebugDivClk = txClkDiv16;
    assign txWordClk = txClkDiv16;
    assign rxDebugDivClk = rxClkDiv16;

    // The tracker's reference takes the tree's nominal delay, as the
    // dividers' clocks do.
    assign psijTrackerRefDivClk = rxClkSel;
    assign psijTrackerRefClk = psijTrackerRefDiv16;

    assign psijPllRefClk = refClk;
    assign psijPllDebugDivClk = psijPllClk;

    assign muxTxClkQDiv16 = {2{txClkQDiv16}};
    assign muxPsijPllDiv16 = {2{psijPllDiv16}};
    assign muxDigitalBypassClk = {2{digitalBypassClk}};
    assign muxSidebandBypassClk = {2{sidebandBypassClk}};
    assign muxRefClk = {2{refClk}};
    assign muxTxClkDiv256 = {2{txClkDiv256}};
    assign muxRxClkDiv256 = {2{rxClkDiv256}};
endmodule

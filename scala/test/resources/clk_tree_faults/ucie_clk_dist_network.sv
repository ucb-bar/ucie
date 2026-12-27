// Test model of the lane clock distribution network, ucie_clk_dist_network,
// with the faults a clock tree can have. A test that asks compiles it in place
// of the behavioral model, scala/resources/vsrc/ucie_clk_dist_network.sv, with
// `clk_tree_faults_pkg.sv` beside it (`ClkTreeFaults` in
// `ClkTreeFaultSpec.scala`); every other run keeps that one.
//
// Same pins and the same clocks as the behavioral model (its plain fanout, not
// `UCIE_CLK_SKEW`), plus:
//
//   - Lost pulses. Each leaf of the tree (a lane tile's clock, a global
//     divider's clock, the PSIJ tracker's reference divider's) can lose whole
//     pulses: while the bench's count for it in `clk_tree_faults_pkg::lose` is
//     above 0, the leaf stays low from its source's next fall, for that many
//     of its source's pulses, then follows its source again. The divider
//     behind it has then counted that many edges fewer than every other one:
//     on silicon, a pulse too narrow for some dividers to count (a runt at the
//     RX clock mux, or out of a park or restart) or a divider that misses an
//     edge. With every count at 0, as out of reset, each leaf is the
//     behavioral model's.
//   - A pulse monitor on the RX clock mux's output and on the RX clock gate's
//     output: it prints every high or low pulse narrower than three quarters
//     of both its neighbours of the same level, and how narrow.
//
// Leaf codes (`clk_tree_faults_pkg`): 0 to 18 the RX lane clocks, 19 the
// global RX divider's clock, 20 the PSIJ tracker's reference divider's clock,
// 32 to 51 the TX lane clocks, 52 the global TX divider's clock. An instance
// under a path with "dieB" in it is die 1; any other, die 0.

module ucie_clk_dist_network (
    input txClk,
    input txClkQ,

    output txClkDivClk,
    output rxClkDivClk,

    input rxClk,
    input rxClkFromTxQ,
    input rxClkGateEn,
    input rxClkGateRst,
    output [19:0] txLaneClk,
    output [18:0] rxLaneClk,

    output [2:0] testTxLaneClk,

    input bypassClk,
    input digitalBypassClk,
    output tileBypassClk,
    output tileDigitalBypassClk,
    input sidebandBypassClk,
    input refClk,
    output tileSidebandBypassClk,
    output tileRefClk,

    input pll8Clk,
    input pll12Clk,
    output tileTxClkGenPll8Clk,
    output tileTxClkGenPll12Clk,
    output tilePhyTestDivPll8Clk,
    output tilePhyTestDivPll12Clk,
    output tileSbDivPll8Clk,
    output tileSbDivPll12Clk,
    input txClkGenTxClk,
    input txClkGenTxClkQ,
    input txDelayLineVout,

    output txClkQDebugDivClk,
    output txDebugDivClk,
    output rxDebugDivClk,
    output txWordClk,
    input txClkQDiv16,
    input txClkDiv16,
    input txClkDiv256,
    input rxClkDiv16,
    input rxClkDiv256,

    output psijTrackerRefDivClk,
    input psijTrackerRefDiv16,
    output psijTrackerRefClk,

    output psijPllRefClk,
    input psijPllClk,
    output psijPllDebugDivClk,
    input psijPllDiv16,
    input txDebugClkFromPsijPll,

    output [1:0] muxTxClkQDiv16,
    output [1:0] muxPsijPllDiv16,
    output [1:0] muxDigitalBypassClk,
    output [1:0] muxSidebandBypassClk,
    output [1:0] muxRefClk,
    output [1:0] muxTxClkDiv256,
    output [1:0] muxRxClkDiv256
);
    timeunit 1ps;
    timeprecision 1fs;

    // The RX clock mux and gate, as in the behavioral model.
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

    // Each leaf's source, then the leaf after its faults.
    generate
        for (genvar i = 0; i < 19; i++) begin : g_rx
            clk_tree_fault_leaf #(.ID(i)) leaf (.src(rxClkSel), .out(rxLaneClk[i]));
        end
        for (genvar i = 0; i < 20; i++) begin : g_tx
            clk_tree_fault_leaf #(.ID(32 + i)) leaf (
                .src((i == TXCLKP_LANE || i == TXCLKN_LANE) ? txClkQ : txClk),
                .out(txLaneClk[i])
            );
        end
    endgenerate
    clk_tree_fault_leaf #(.ID(19)) g_rx_div (.src(rxClkSel), .out(rxClkDivClk));
    clk_tree_fault_leaf #(.ID(20)) g_psij_ref (.src(rxClkSel), .out(psijTrackerRefDivClk));
    clk_tree_fault_leaf #(.ID(52)) g_tx_div (.src(txClk), .out(txClkDivClk));

    // Narrow pulses at the RX clock mux and after the RX clock gate.
    clk_tree_pulse_monitor mon_mux (.clk(rxClkMux));
    clk_tree_pulse_monitor mon_gate (.clk(rxClkSel));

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

// One leaf: `src`, less the pulses the bench takes away. The hold starts and
// ends only while `src` is low, so it never cuts a pulse.
module clk_tree_fault_leaf #(
    parameter int ID = 0
) (
    input src,
    output out
);
    timeunit 1ps;
    timeprecision 1fs;

    int die = 0;
    initial begin
        string path;
        path = $sformatf("%m");
        for (int i = 0; i + 3 < path.len(); i++)
            if (path.substr(i, i + 3) == "dieB") die = 1;
    end

    bit hold = 1'b0;
    always @(negedge src) begin
        if (!hold && clk_tree_faults_pkg::lose[die][ID] > 0)
            $display("clktree: die %0d leaf %0d loses its next %0d pulses from %0t",
                     die, ID, clk_tree_faults_pkg::lose[die][ID], $realtime);
        hold = clk_tree_faults_pkg::lose[die][ID] > 0;
    end
    always @(posedge src)
        if (hold) clk_tree_faults_pkg::lose[die][ID]--;

    assign out = src & !hold;
endmodule

// Prints each pulse narrower than three quarters of both neighbours of its
// level, a runt, with the time it ended, and counts them in `runts`. Only
// whole 0 and 1 levels count: a pulse that meets an x or z (a driver
// tri-stated, an input not yet driven) is not measured, nor are the ones
// either side of it.
module clk_tree_pulse_monitor (input clk);
    timeunit 1ps;
    timeprecision 1fs;

    int runts = 0;
    logic last = 1'bx;
    realtime t_rise = -1.0, t_fall = -1.0;
    // Widths of the last three pulses of each level, oldest first, and when
    // each ended.
    realtime hi[3] = '{-1.0, -1.0, -1.0};
    realtime lo[3] = '{-1.0, -1.0, -1.0};
    realtime hi_end[3] = '{-1.0, -1.0, -1.0};
    realtime lo_end[3] = '{-1.0, -1.0, -1.0};

    function automatic void check(string level, realtime w[3], realtime e[3]);
        if (w[0] > 0.0 && w[1] > 0.0 && w[2] > 0.0 &&
            w[1] < 0.75 * w[0] && w[1] < 0.75 * w[2]) begin
            runts++;
            $display("clktree: %m: runt %s pulse %0.1f ps between %0.1f and %0.1f ps ones, ended at %0t",
                     level, w[1], w[0], w[2], e[1]);
        end
    endfunction

    always @(clk) begin
        if (clk === 1'b1 && last === 1'b0) begin
            if (t_fall >= 0.0) begin
                lo = '{lo[1], lo[2], $realtime - t_fall};
                lo_end = '{lo_end[1], lo_end[2], $realtime};
                check("low", lo, lo_end);
            end
            t_rise = $realtime;
        end else if (clk === 1'b0 && last === 1'b1) begin
            if (t_rise >= 0.0) begin
                hi = '{hi[1], hi[2], $realtime - t_rise};
                hi_end = '{hi_end[1], hi_end[2], $realtime};
                check("high", hi, hi_end);
            end
            t_fall = $realtime;
        end else if (clk !== 1'b0 && clk !== 1'b1) begin
            t_rise = -1.0;
            t_fall = -1.0;
            hi = '{-1.0, -1.0, -1.0};
            lo = '{-1.0, -1.0, -1.0};
        end
        last = clk;
    end
endmodule

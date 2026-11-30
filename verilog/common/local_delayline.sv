`timescale 1ps/100fs

// Per-lane trim: on a TX tile's high speed clock, and on an RX data tile's
// received data. `dl_ctrl` is thermometer coded, so the delay follows the
// number of taps enabled rather than the value of the bus.
//
// A transport delay, as in `global_delayline`: `DCDL_DELAY_OFS` alone is at
// least a UI, and a delayed `assign` is inertial, so it would swallow every
// clock phase and data bit shorter than the delay.
module local_delayline #(
    parameter integer CTRL_BITWIDTH = 32,
    parameter real    DELAY_OFS     = `DCDL_DELAY_OFS,
    parameter real    DELAY_STEP    = `DCDL_DELAY_STEP
)(
    input  logic [CTRL_BITWIDTH-1:0] dl_ctrl,
    input  logic clk_in,
    output logic clk_out
);

    always @(clk_in)
        clk_out <= #(DELAY_OFS + $countones(dl_ctrl) * DELAY_STEP) clk_in;

endmodule

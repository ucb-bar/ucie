// Functional model of UCIE_RX_CJ/RX_CKP (forwarded-clock RX tile), for digital integration.
//
// RX_CKP is the RX data tile RX_EDIT_DCC with one addition: the front end's single-ended output
// (OUT, the same node that feeds the comparators through OUTN/OUTP) is buffered by two INV16
// inverters (INV16_Tap_Cell) and leaves the tile as CLK_OUT. With the forwarded clock on D2D_RX,
// CLK_OUT is that clock, recovered to full CMOS swing, and is meant to clock the RX lanes.
//
//     D2D_RX -> front end -> OUT -> INV16 -> INV16 -> CLK_OUT        (not inverted)
//
// Every other pin is RX_EDIT_DCC's, under the same name, and does the same, so this model
// instantiates RX_EDIT_DCC for them. The supplies VDD and VSS are not ports here. Pins that exist
// only for probing are left out, as in RX_EDIT_DCC.v.
//
// CLK_OUT follows D2D_RX after T_CKOUT, as a transport delay. A z on D2D_RX reads as 0 when any
// RES_ON bit is high (termination to VSS), else x, as in RX_EDIT_DCC.v.
//
// T_CKOUT default 19 ps: D2D_RX to the front end's output, measured on the post-layout RX lane
// (StarRC SPF, TT 0.75 V 27C, 24 Gb/s PRBS31 from the TX through the channel). The path to
// CLK_OUT has the same number of stages after OUT as the path to OUTP. The CLK_OUT buffer itself
// was not simulated, and its delay depends on the load on CLK_OUT. Other corners: SS 0.675 V
// 125C 26 ps, SS -40C 29 ps, FF 0.825 V -40C 16 ps, FF 125C 17 ps.
//
// Needs RX_EDIT_DCC.v and, unless +define+RX_NO_DCC or +define+TRX_NO_DCC, dcc.v in the
// compile list.

`timescale 1ps/1fs

module RX_CKP #(
    parameter real T_CKOUT     = 19.0,  // D2D_RX -> CLK_OUT (ps), see above
    parameter real DCC_DUTY_IN = 50.0,  // Passed to RX_EDIT_DCC / dcc
    parameter real DCC_STEP    = 0.15,
    parameter real DCC_OFFSET  = 0.0
) (
    input         D2D_RX,      // Serial input (pad): the forwarded clock
    output        CLK_OUT,     // Buffered front-end output: the recovered clock
    input         CLK_IN_RX,   // Clock in for the data path (full rate: data rate / 2)
    input         RESET,       // Active high; holds all dividers at 0
    output        CLK16,       // Divided clock (CLK / 16)
    output [15:0] O_ST5,       // Parallel data: rising-edge (odd) samples
    output [15:0] E_ST5,       // Parallel data: falling-edge (even) samples
    input  [31:0] Dctrl,       // Delay-line control, thermometer
    input  [5:0]  RES_ON,      // Termination enables (only used to resolve a z input)
    input  [7:0]  VREF,        // Offset-loop DAC code (no logic effect)
    // dcc control, passed straight to the dcc instance (see dcc.v)
    input  [82:0] en_n,
    input  [78:0] en_p_b,
    input  [1:0]  cap_sel,
    input  [1:0]  cap_sel_b,
    input         sense_en,
    input         sense_en_b,
    input  [6:0]  rdac_code,
    input         cmp_swap,
    input         cmp_swap_b,
    input         cmp_clk,
    output        cmp_q
);

// ---------------------------------------------------------------- clock tap
`ifdef VERILATOR
// Two-state simulators (Verilator) take the z comparison below for a tristate port.
wire din = D2D_RX;
`else
wire din = (D2D_RX === 1'b1) ? 1'b1 :
           (D2D_RX === 1'b0) ? 1'b0 :
           (D2D_RX === 1'bz && (|RES_ON) === 1'b1) ? 1'b0 : 1'bx;
`endif

reg clk_out;
always @(din) clk_out <= #(T_CKOUT) din;   // transport delay
assign CLK_OUT = clk_out;

// ---------------------------------------------------------------- the data tile
RX_EDIT_DCC #(
    .DCC_DUTY_IN(DCC_DUTY_IN), .DCC_STEP(DCC_STEP), .DCC_OFFSET(DCC_OFFSET)
) lane (
    .D2D_RX(D2D_RX), .CLK_IN_RX(CLK_IN_RX), .RESET(RESET), .CLK16(CLK16),
    .O_ST5(O_ST5), .E_ST5(E_ST5), .Dctrl(Dctrl), .RES_ON(RES_ON), .VREF(VREF),
    .en_n(en_n), .en_p_b(en_p_b), .cap_sel(cap_sel), .cap_sel_b(cap_sel_b),
    .sense_en(sense_en), .sense_en_b(sense_en_b), .rdac_code(rdac_code),
    .cmp_swap(cmp_swap), .cmp_swap_b(cmp_swap_b), .cmp_clk(cmp_clk), .cmp_q(cmp_q)
);

endmodule

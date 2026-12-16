// Functional model of RX_with_psij_tracker_top, for digital integration: the RX data tile
// RX_EDIT_DCC with the PSIJ tracker psij_tracker_top_split built in. The tracker's
// local_delayline_Dctrl drives the tile's delay line, which has no Dctrl pins of its own, and the
// tracker's replica (clk_dirty) runs on the tile's CLK_IN_RX. Every other pin is the tile's or the
// tracker's, under the same name. The supplies are not ports here.
//
// Needs RX_EDIT_DCC.v and psij_tracker_top_split.v in the compile list, and dcc.v as
// RX_EDIT_DCC.v does.

`timescale 1ps/1fs

module RX_with_psij_tracker_top (
    input         D2D_RX,
    input         CLK_IN_RX,
    input         RESET,
    output        CLK16,
    output [15:0] O_ST5,
    output [15:0] E_ST5,
    input  [5:0]  RES_ON,
    input  [7:0]  VREF,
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
    output        cmp_q,
    // The tracker
    input         clk_clean_divided,
    input  [63:0] global_delayline_Dctrl,
    input         psij_digital_arst,
    input         psij_digital_auto_enable,
    input  [4:0]  psij_digital_code_manual,
    input  [5:0]  psij_digital_gain,
    input         psij_digital_early_invert,
    output [4:0]  psij_digital_code_monitor,
    output        bbpd_early_out
);

wire [31:0] dctrl;

psij_tracker_top_split tracker (
    .clk_dirty(CLK_IN_RX),
    .clk_clean_divided(clk_clean_divided),
    .global_delayline_Dctrl(global_delayline_Dctrl),
    .psij_digital_arst(psij_digital_arst),
    .psij_digital_auto_enable(psij_digital_auto_enable),
    .psij_digital_code_manual(psij_digital_code_manual),
    .psij_digital_gain(psij_digital_gain),
    .psij_digital_early_invert(psij_digital_early_invert),
    .local_delayline_Dctrl(dctrl),
    .psij_digital_code_monitor(psij_digital_code_monitor),
    .bbpd_early_out(bbpd_early_out)
);

RX_EDIT_DCC lane (
    .D2D_RX(D2D_RX), .CLK_IN_RX(CLK_IN_RX), .RESET(RESET), .CLK16(CLK16),
    .O_ST5(O_ST5), .E_ST5(E_ST5), .Dctrl(dctrl), .RES_ON(RES_ON), .VREF(VREF),
    .en_n(en_n), .en_p_b(en_p_b), .cap_sel(cap_sel), .cap_sel_b(cap_sel_b),
    .sense_en(sense_en), .sense_en_b(sense_en_b), .rdac_code(rdac_code),
    .cmp_swap(cmp_swap), .cmp_swap_b(cmp_swap_b), .cmp_clk(cmp_clk), .cmp_q(cmp_q)
);

endmodule

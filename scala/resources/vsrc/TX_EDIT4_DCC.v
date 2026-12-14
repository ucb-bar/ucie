// Functional model of TX_EDIT4_DCC (32:1 serializing D2D transmitter), for digital
// integration. It follows the schematic stage by stage, so the bit order, the clock edges and the
// frame alignment come out as in the circuit; analog behaviour (swing, equalization, jitter, duty
// cycle) is not modelled. The supplies VDD, VDDQ and VSS are not ports here. Pins that exist only
// for probing (CLK2..CLKB8, *_ST1..*_ST4, INP, INN, SER, ...) are left out.
//
// Clock path:  CLK_IN_TX -> delay line (Dctrl) -> dcc -> s2d -> buffers -> CLK (full rate)
//              CLK -> /2 -> /4 -> /8 -> /16 = CLK16. The dividers are reset (output 0) while RESET is
//              high; after it falls each one toggles on the rising edge of its input clock.
// Data path:   E_ST5/O_ST5 are captured on the rising edge of CLK16, serialized 32:1 and sent on
//              D2D_TX, one bit per half period of CLK (data rate = 2 x clock frequency):
//
//                  O_ST5[0] E_ST5[0] O_ST5[1] E_ST5[1] ... O_ST5[15] E_ST5[15]
//
//              In every CLK period the O bit is sent while CLK is high and the E bit while CLK is low
//              (the last mux passes its EVEN input, wired to O_ST5, while CLK = 1).
// Driver:      D2D_TX is the data, not inverted. A 1 is driven when any ENP bit is high, a 0 when any
//              ENN bit is high; with neither, D2D_TX is z (ENP = ENN = 0 -> z). ENP_EQ/ENN_EQ (FFE tap
//              strength) do not change the logic value.
//
// The digital side should launch E_ST5/O_ST5 from CLK16 (e.g. on its falling edge) so that they are
// stable at the rising edge of CLK16.
//
// Needs dcc.v (module dcc) in the compile list, unless the dcc is left
// out with +define+TX_NO_DCC (this block only) or +define+TRX_NO_DCC (TX and RX): then the
// clock passes straight through, the dcc pins stay as ports but do nothing, and cmp_q is 0.
//
// The delays are rounded. Under Verilator the pad is two-state, and the latches' @* are written
// out as lists (with timing on, an @* around a delay runs in Verilator as a loop that never
// waits).

`timescale 1ps/1fs

module TX_EDIT4_DCC #(
    parameter real T_DCDL0    = 20.0,  // Delay line, all Dctrl bits 0 (ps)
    parameter real T_DCDL_LSB = 0.6,   // Extra delay per Dctrl bit set (ps)
    parameter real T_CLKBUF   = 50.0,  // dcc + s2d + clock buffers to CLK (ps)
    parameter real T_DIV2     = 2.0,   // CLK  rise -> CLK2  (ps)
    parameter real T_DIV4     = 10.0,  // CLK2 rise -> CLK4  (ps)
    parameter real T_DIV8     = 15.0,  // CLK4 rise -> CLK8  (ps)
    parameter real T_DIV16    = 20.0,  // CLK8 rise -> CLK16 (ps)
    parameter real T_GATE     = 3.0,   // Clock-to-output of each flop/latch (ps)        [placeholder]
    parameter real T_DRV      = 30.0,  // CLK edge -> D2D_TX (ps)
    parameter real DCC_DUTY_IN = 50.0, // Passed to the dcc model
    parameter real DCC_STEP    = 0.15,
    parameter real DCC_OFFSET  = 0.0
) (
    input         CLK_IN_TX,   // Clock in (full rate: data rate / 2)
    input         RESET,       // Active high; holds all dividers at 0
    input  [15:0] O_ST5,       // Parallel data: sent first in each pair (while CLK = 1)
    input  [15:0] E_ST5,       // Parallel data: sent second in each pair (while CLK = 0)
    output        CLK16,       // Divided clock (CLK / 16); data captured on its rising edge
    output        D2D_TX,      // Serial output (pad)
    input  [31:0] Dctrl,       // Delay-line control, thermometer (each set bit adds one cap)
    input  [8:0]  ENP,         // Driver pull-up segment enables, active high
    input  [8:0]  ENN,         // Driver pull-down segment enables, active high
    input  [3:0]  ENP_EQ,      // Equalizer enables (no logic effect)
    input  [3:0]  ENN_EQ,      // Equalizer enables (no logic effect)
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

// ---------------------------------------------------------------- clock path
function integer ones32(input [31:0] v);
    integer k;
    begin
        ones32 = 0;
        for (k = 0; k < 32; k = k + 1) if (v[k] === 1'b1) ones32 = ones32 + 1;
    end
endfunction

real t_dcdl;
always @* t_dcdl = T_DCDL0 + T_DCDL_LSB * ones32(Dctrl);

// Transport delays (every edge kept, however long the delay): see TX_EDIT4_DCC_tdly.
wire dcdl_out;
TX_EDIT4_DCC_tdly u_dcdl (.in(CLK_IN_TX), .d(t_dcdl), .out(dcdl_out));

wire clk_single;
`ifdef TRX_NO_DCC
  `ifndef TX_EDIT4_DCC_BYPASS_DCC
    `define TX_EDIT4_DCC_BYPASS_DCC
  `endif
`endif
`ifdef TX_NO_DCC
  `ifndef TX_EDIT4_DCC_BYPASS_DCC
    `define TX_EDIT4_DCC_BYPASS_DCC
  `endif
`endif
`ifdef TX_EDIT4_DCC_BYPASS_DCC
// dcc left out (+define+TX_NO_DCC or +define+TRX_NO_DCC): the clock passes straight
// through, the dcc control inputs are ignored and cmp_q is 0. dcc.v is not needed.
assign clk_single = dcdl_out;
assign cmp_q      = 1'b0;
`else
dcc #(.DUTY_IN(DCC_DUTY_IN), .STEP(DCC_STEP), .OFFSET(DCC_OFFSET)) u_dcc (
    .vin(dcdl_out), .vout(clk_single),
    .en_n(en_n), .en_p_b(en_p_b), .cap_sel(cap_sel), .cap_sel_b(cap_sel_b),
    .sense_en(sense_en), .sense_en_b(sense_en_b), .rdac_code(rdac_code),
    .cmp_swap(cmp_swap), .cmp_swap_b(cmp_swap_b), .cmp_clk(cmp_clk), .cmp_q(cmp_q)
);
`endif

wire clk;                                              // CLK (CLKB = ~CLK)
TX_EDIT4_DCC_tdly u_clkbuf (.in(clk_single), .d(T_CLKBUF), .out(clk));

// Dividers: reset to 0, toggle on the rising edge of the input clock.
reg clk2, clk4, clk8, clk16;
always @(posedge clk   or posedge RESET) clk2  <= #(T_DIV2) RESET ? 1'b0 : ~clk2;
always @(posedge clk2  or posedge RESET) clk4  <= #(T_DIV4) RESET ? 1'b0 : ~clk4;
always @(posedge clk4  or posedge RESET) clk8  <= #(T_DIV8) RESET ? 1'b0 : ~clk8;
always @(posedge clk8  or posedge RESET) clk16 <= #(T_DIV16) RESET ? 1'b0 : ~clk16;
assign CLK16 = clk16;

// ---------------------------------------------------------------- serializer
// Two identical branches. Branch A carries O_ST5 (the schematic's "E" branch: SER32_16 port E_ST5
// is wired to the top-level net O_ST5) and reaches the last mux on its CLK = 1 input; branch B
// carries E_ST5 and reaches it on its CLK = 0 input.
wire a_st1, b_st1;
TX_EDIT4_DCC_branch #(.TD(T_GATE)) u_a (.clk2(clk2), .clk4(clk4), .clk8(clk8), .clk16(clk16), .d(O_ST5), .st1(a_st1));
TX_EDIT4_DCC_branch #(.TD(T_GATE)) u_b (.clk2(clk2), .clk4(clk4), .clk8(clk8), .clk16(clk16), .d(E_ST5), .st1(b_st1));

// SER_for_2to1: both inputs are latched on the rising edge of CLK; the CLK = 1 half sends branch A
// (EVEN1 latch), the CLK = 0 half sends branch B (ODD1 -> ODD2 latches).
reg a_l1, b_l1, b_l2;
always @(clk or a_st1) if (!clk) a_l1 <= #(T_GATE) a_st1;
always @(clk or b_st1) if (!clk) b_l1 <= #(T_GATE) b_st1;
always @(clk or b_l1) if ( clk) b_l2 <= #(T_GATE) b_l1;
wire ser = clk ? a_l1 : b_l2;

// Driver_Pre_Driver: pull-up = INP & ENP[k], pull-down = INN & ENN[k], INP = ser, INN = ~ser.
wire up = (ser === 1'b1) && (|ENP);
wire dn = (ser === 1'b0) && (|ENN);
wire unknown = (ser !== 1'b0 && ser !== 1'b1) && ((|ENP) || (|ENN));
`ifdef VERILATOR
// No tristate output under two-state simulation (Verilator): an undriven pad reads 0.
wire drv = up ? 1'b1 : 1'b0;
`else
wire drv = unknown ? 1'bx : up ? 1'b1 : dn ? 1'b0 : 1'bz;
`endif
// Transport delay, not "assign #d": T_DRV is about half a 16 GHz period (a 32 Gb/s UI), and an
// inertial delay would swallow every bit shorter than T_DRV.
TX_EDIT4_DCC_tdly u_drv (.in(drv), .d(T_DRV), .out(D2D_TX));

endmodule


// One branch of the tree, 16 bits -> 1 (SER32_16, SER16_8, SER8_4, SER4_2_Edit2).
// Output order within a frame: d[0], d[1], ..., d[15], one bit per CLK period.
module TX_EDIT4_DCC_branch #(parameter real TD = 3.0) (
    input         clk2, clk4, clk8, clk16,
    input  [15:0] d,
    output        st1
);
wire [7:0] st4;
wire [3:0] st3;
wire [1:0] st2;
genvar i;
generate
    for (i = 0; i < 8; i = i + 1) begin : g32   // SER32_16, CLK = CLK16
        TX_EDIT4_DCC_serdig #(.TD(TD)) u (.clk(clk16),  .odd(d[i]),   .even(d[i+8]),   .out(st4[i]));
    end
    for (i = 0; i < 4; i = i + 1) begin : g16   // SER16_8, CLK = CLKB8
        TX_EDIT4_DCC_serdig #(.TD(TD)) u (.clk(~clk8),  .odd(st4[i]), .even(st4[i+4]), .out(st3[i]));
    end
    for (i = 0; i < 2; i = i + 1) begin : g8    // SER8_4, CLK = CLKB4
        TX_EDIT4_DCC_serdig #(.TD(TD)) u (.clk(~clk4),  .odd(st3[i]), .even(st3[i+2]), .out(st2[i]));
    end
endgenerate
// SER4_2_Edit2 (SER_for_4to2_Edit2), its CLK pin on CLKB2: latched on the rising edge of CLK2,
// st2[0] is sent while CLK2 is high, st2[1] while CLK2 is low.
reg ev2, od1, od2;
wire c = ~clk2;
always @(c or st2[0]) if ( c) ev2 <= #(TD) st2[0];
always @(c or st2[1]) if ( c) od1 <= #(TD) st2[1];
always @(c or od1) if (!c) od2 <= #(TD) od1;
assign st1 = c ? od2 : ev2;
endmodule


// SER_Digital: DFF (rise) on both inputs, a falling-edge DFF delays EVEN by half a period,
// MUX2 selects ODD while CLK is low and the delayed EVEN while CLK is high.
// Output order: odd, then even.
module TX_EDIT4_DCC_serdig #(parameter real TD = 3.0) (
    input  clk, odd, even,
    output out
);
reg odd_d, even_d, even_n;
always @(posedge clk) begin
    odd_d  <= #(TD) odd;
    even_d <= #(TD) even;
end
always @(negedge clk) even_n <= #(TD) even_d;
assign out = clk ? even_n : odd_d;
endmodule


// Transport delay: every edge of `in` comes out `d` later, in order, however short the pulse. Not
// "q <= #d in": Verilator evaluates the right-hand side when the delay ends, so that idiom loses every
// pulse shorter than d, and T_CLKBUF (50 ps) is longer than half a 16 GHz period.
module TX_EDIT4_DCC_tdly (
    input       in,
    input  real d,
    output reg  out
);
real  due_q [$];
logic val_q [$];
always @(in) begin
    real t;
    t = $realtime + d;
    if (due_q.size() != 0 && t < due_q[due_q.size() - 1]) t = due_q[due_q.size() - 1];
    due_q.push_back(t);
    val_q.push_back(in);
end
always begin
    wait (due_q.size() != 0);
    /* verilator lint_off ZERODLY */
    if (due_q[0] > $realtime) #(due_q[0] - $realtime);
    /* verilator lint_on ZERODLY */
    out = val_q.pop_front();
    void'(due_q.pop_front());
end
endmodule

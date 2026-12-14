// Functional model of RX_EDIT_DCC (1:32 deserializing D2D receiver), for digital
// integration. It follows the schematic stage by stage, so the bit order, the clock edges and the
// frame alignment come out as in the circuit; analog behaviour (termination, offset loop, VREF DACs,
// sensitivity, jitter) is not modelled. The supplies VDD and VSS are not ports here. Pins that exist
// only for probing (CLK2..CLK8, ODD, EVEN, *_ST2..*_ST4, OUTP, OUTN, ...) are left out.
//
// Clock path:  CLK_IN_RX -> delay line (Dctrl) -> dcc -> s2d -> buffers -> CLK (full rate)
//              CLK -> /2 -> /4 -> /8 -> /16 = CLK16. The dividers are reset (output 0) while RESET is
//              high; after it falls each one toggles on the rising edge of its input clock.
// Sampling:    the ODD comparator decides on the rising edge of CLK, the EVEN comparator on the
//              falling edge. D2D_RX is not inverted (D2D_RX = 1 -> bit 1). If D2D_RX changes inside
//              the aperture (T_SETUP before to T_HOLD after the edge) the decision is x, so a badly
//              placed RX clock shows up as x on O_ST5/E_ST5.
// Data path:   with the arrival order O0 E0 O1 E1 ... O15 E15 (O = rising-edge sample),
//
//                  O_ST5[k] = k-th odd bit,  E_ST5[k] = k-th even bit   (k = 0 .. 15)
//
//              O_ST5/E_ST5 change on the FALLING edge of CLK16 (DES_Digital_16to32 uses negative-edge flip-flops);
//              read them on the rising edge of CLK16.
// Input:       a z on D2D_RX reads as 0 when any RES_ON bit is high (termination to VSS), else x.
//              VREF (offset-loop DAC code) does not change the logic value.
//
// Which 32 received bits form one word depends on the phase of the RX dividers, i.e. on when RESET
// was released relative to the incoming data; the model shows the same word boundary as the circuit.
//
// Needs dcc.v (module dcc) in the compile list, unless the dcc is left
// out with +define+RX_NO_DCC (this block only) or +define+TRX_NO_DCC (TX and RX): then the
// clock passes straight through, the dcc pins stay as ports but do nothing, and cmp_q is 0.
//
// The delays are rounded. Under Verilator the pad is two-state, and the input latch's @* is
// written out as a list (with timing on, Verilator runs an @* around a delay as a loop that
// never waits). The comparators' aperture watches the level they compare (din) rather than the
// pad, so a terminated lane tri-stated at 0 is no change. See also +define+RX_APERTURE_RANDOM
// (below).

`timescale 1ps/1fs

module RX_EDIT_DCC #(
    parameter real T_DCDL0    = 20.0,  // Delay line, all Dctrl bits 0 (ps)
    parameter real T_DCDL_LSB = 0.6,   // Extra delay per Dctrl bit set (ps)
    parameter real T_CLKBUF   = 50.0,  // dcc + s2d + clock buffers to CLK (ps)
    parameter real T_DIV2     = 2.0,   // CLK  rise -> CLK2  (ps)
    parameter real T_DIV4     = 10.0,  // CLK2 rise -> CLK4  (ps)
    parameter real T_DIV8     = 15.0,  // CLK4 rise -> CLK8  (ps)
    parameter real T_DIV16    = 20.0,  // CLK8 rise -> CLK16 (ps)
    parameter real T_GATE     = 3.0,   // Clock-to-output of each flop/latch (ps)        [placeholder]
    parameter real T_SETUP    = 3.0,   // Comparator aperture before the clock edge (ps)  [placeholder]
    parameter real T_HOLD     = 3.0,   // Comparator aperture after the clock edge (ps)   [placeholder]
    parameter real T_DEC      = 10.0,  // Comparator + SR latch decision delay (ps), >= 0 [placeholder]
    parameter real DCC_DUTY_IN = 50.0, // Passed to the dcc model
    parameter real DCC_STEP    = 0.15,
    parameter real DCC_OFFSET  = 0.0
) (
    input         D2D_RX,      // Serial input (pad)
    input         CLK_IN_RX,   // Clock in (full rate: data rate / 2)
    input         RESET,       // Active high; holds all dividers at 0
    output        CLK16,       // Divided clock (CLK / 16)
    output [15:0] O_ST5,       // Parallel data: rising-edge (odd) samples
    output [15:0] E_ST5,       // Parallel data: falling-edge (even) samples
    input  [31:0] Dctrl,       // Delay-line control, thermometer (each set bit adds one cap)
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

// Transport delays (every edge kept, however long the delay): see RX_EDIT_DCC_tdly.
wire dcdl_out;
RX_EDIT_DCC_tdly u_dcdl (.in(CLK_IN_RX), .d(t_dcdl), .out(dcdl_out));

wire clk_single;
`ifdef TRX_NO_DCC
  `ifndef RX_EDIT_DCC_BYPASS_DCC
    `define RX_EDIT_DCC_BYPASS_DCC
  `endif
`endif
`ifdef RX_NO_DCC
  `ifndef RX_EDIT_DCC_BYPASS_DCC
    `define RX_EDIT_DCC_BYPASS_DCC
  `endif
`endif
`ifdef RX_EDIT_DCC_BYPASS_DCC
// dcc left out (+define+RX_NO_DCC or +define+TRX_NO_DCC): the clock passes straight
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
RX_EDIT_DCC_tdly u_clkbuf (.in(clk_single), .d(T_CLKBUF), .out(clk));

reg clk2, clk4, clk8, clk16;
always @(posedge clk   or posedge RESET) clk2  <= #(T_DIV2) RESET ? 1'b0 : ~clk2;
always @(posedge clk2  or posedge RESET) clk4  <= #(T_DIV4) RESET ? 1'b0 : ~clk4;
always @(posedge clk4  or posedge RESET) clk8  <= #(T_DIV8) RESET ? 1'b0 : ~clk8;
always @(posedge clk8  or posedge RESET) clk16 <= #(T_DIV16) RESET ? 1'b0 : ~clk16;
assign CLK16 = clk16;

// ---------------------------------------------------------------- front end + comparators
`ifdef VERILATOR
// Two-state simulators (Verilator) take the z comparison below for a tristate port.
wire din = D2D_RX;
`else
wire din = (D2D_RX === 1'b1) ? 1'b1 :
           (D2D_RX === 1'b0) ? 1'b0 :
           (D2D_RX === 1'bz && (|RES_ON) === 1'b1) ? 1'b0 : 1'bx;
`endif

// Comparators: a decision is x when the level they compare (din) changed within T_SETUP before
// or T_HOLD after the edge. A partner that tri-states a lane it held low leaves a terminated
// input at the same level, so that is no change.
//
// With +define+RX_APERTURE_RANDOM such a decision is a random bit instead, as a comparator
// resolves on silicon. Only for a test that samples on edges on purpose, such as a training
// sweep, where an x would reach logic that cannot take it, and that checks the margin of the
// sampling point it settles on by other means. Off, sampling on an edge shows up as x.
`ifdef RX_APERTURE_RANDOM
`define RX_EDIT_DCC_APERTURE_BIT ($urandom & 1)
`else
`define RX_EDIT_DCC_APERTURE_BIT 1'bx
`endif
realtime t_chg, t_o, t_e;
initial t_chg = -1.0e9;
always @(din) t_chg = $realtime;

// The decision is taken at the end of the aperture and held in odd_v / even_v until the next one,
// since under Verilator the right-hand side of "q <= #d x" is read when the delay ends: "x" here
// must not change in those T_DEC.
reg odd, even, odd_dly;
reg odd_v, even_v;
always @(posedge clk) begin                            // Comparator (CLK)  + SR latch
    t_o = $realtime;
    #(T_HOLD);
    odd_v = (t_chg > t_o - T_SETUP) ? `RX_EDIT_DCC_APERTURE_BIT : din;
    odd <= #(T_DEC) odd_v;
end
always @(negedge clk) begin                            // Comparator (CLKB) + SR latch
    t_e = $realtime;
    #(T_HOLD);
    even_v = (t_chg > t_e - T_SETUP) ? `RX_EDIT_DCC_APERTURE_BIT : din;
    even <= #(T_DEC) even_v;
end
always @(clk or odd) if (!clk) odd_dly <= #(T_GATE) odd;          // DES_ODD_Digital latch (C2MOS + keeper): ODD -> ODD_IN

// ---------------------------------------------------------------- deserializer
// Each DES_Digital cell (rising- and falling-edge flip-flops): OLD = input at the rising edge, NEW = input at the falling edge,
// both updated on the falling edge.
wire o0_st2, o1_st2, e0_st2, e1_st2;
RX_EDIT_DCC_des #(.TD(T_GATE)) u_o2 (.c(clk2), .d(odd_dly), .q_old(o0_st2), .q_new(o1_st2));  // DES_Digital_1to2 (odd)
RX_EDIT_DCC_des #(.TD(T_GATE)) u_e2 (.c(clk2), .d(even),    .q_old(e0_st2), .q_new(e1_st2));  // DES_Digital_1to2 (even)

wire [3:0] o_st3, e_st3;                                // index = position in the 4-bit group
RX_EDIT_DCC_des #(.TD(T_GATE)) u_o30 (.c(clk4), .d(o0_st2), .q_old(o_st3[0]), .q_new(o_st3[2]));
RX_EDIT_DCC_des #(.TD(T_GATE)) u_o31 (.c(clk4), .d(o1_st2), .q_old(o_st3[1]), .q_new(o_st3[3]));
RX_EDIT_DCC_des #(.TD(T_GATE)) u_e30 (.c(clk4), .d(e0_st2), .q_old(e_st3[0]), .q_new(e_st3[2]));
RX_EDIT_DCC_des #(.TD(T_GATE)) u_e31 (.c(clk4), .d(e1_st2), .q_old(e_st3[1]), .q_new(e_st3[3]));

wire [7:0] o_st4, e_st4;
genvar i;
generate
    for (i = 0; i < 4; i = i + 1) begin : g8to16       // DES_Digital_8to16, CLK8
        RX_EDIT_DCC_des #(.TD(T_GATE)) uo (.c(clk8), .d(o_st3[i]), .q_old(o_st4[i]), .q_new(o_st4[i+4]));
        RX_EDIT_DCC_des #(.TD(T_GATE)) ue (.c(clk8), .d(e_st3[i]), .q_old(e_st4[i]), .q_new(e_st4[i+4]));
    end
    for (i = 0; i < 8; i = i + 1) begin : g16to32      // DES_Digital_16to32, CLK16
        RX_EDIT_DCC_des #(.TD(T_GATE)) uo (.c(clk16), .d(o_st4[i]), .q_old(O_ST5[i]), .q_new(O_ST5[i+8]));
        RX_EDIT_DCC_des #(.TD(T_GATE)) ue (.c(clk16), .d(e_st4[i]), .q_old(E_ST5[i]), .q_new(E_ST5[i+8]));
    end
endgenerate

endmodule


// 1:2 deserializer cell (DES_Digital).
module RX_EDIT_DCC_des #(parameter real TD = 3.0) (
    input      c, d,
    output reg q_old, q_new
);
reg m;
always @(posedge c) m <= #(TD) d;
always @(negedge c) begin
    q_old <= #(TD) m;
    q_new <= #(TD) d;
end
endmodule


// Transport delay: every edge of `in` comes out `d` later, in order, however short the pulse. Not
// "q <= #d in": Verilator evaluates the right-hand side when the delay ends, so that idiom loses every
// pulse shorter than d, and T_CLKBUF (50 ps) is longer than half a 16 GHz period.
module RX_EDIT_DCC_tdly (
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

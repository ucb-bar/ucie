// Functional model of UCIE_RX_CJ/Divider16_RX (divide-by-16 clock divider), for digital
// integration. It follows the circuit stage by stage; analog behaviour (swing, duty-cycle
// distortion, jitter) is not modelled. The supplies VDD and VSS are not ports here.
//
// Circuit:  CLK_Single -> s2d -> Clock_Buffer (INV4 + INV10) -> CLK_IN / CLK_INB
//           -> INV4 -> divider clock (in phase with CLK_Single)
//           -> Divider (/2) -> CLK2 -> Divider_Single_Clock (/2) -> CLK4 -> /2 -> CLK8 -> /2 -> CLK16
//           (Clock_Buffer_Diff_Edit2 on CLK_IN/CLK_INB and the INV3/INV6 instances on the divider
//           outputs are loads with unused outputs; they only set the delays below)
//
// All numbers are POST-LAYOUT: Spectre on the extracted netlist, TT, 0.75 V, 27 C, 12 GHz and
// 16 GHz input, no load on CLK16 beyond the dummy inverters in the cell, which mimic the real
// load. Layout parasitics roughly double every delay compared with the schematic (schematic
// values in brackets).
//
// Intended start-up: CLK_Single is gated (parked at 0 or at VDD), a RESET pulse 0 -> 1 -> 0 is
// applied, then the clock starts. CLK16 rises 143.1 ps (12 GHz) / 142.6 ps (16 GHz) [70.6] after
// the first CLK_Single RISING edge (with the clock parked at VDD that is the edge after its first
// fall) and then runs at CLK_Single / 16. Checked in Spectre for both parking levels;
// tb_Divider16_RX.v reproduces this sequence. The model matches every CLK16 edge within 0.4 ps at
// 12 GHz; at 16 GHz it is 1.3 ps late on average (max 1.6 ps), because the input buffer is
// ~1.2 ps faster with the faster 16 GHz input edges.
//
// Behaviour:
//   - CLK16 duty cycle: 50.2 % at 12 and 16 GHz (the model gives ~50 %).
//   - RESET is active high and asynchronous. While it is high, CLK2..CLK16 are all 0.
//   - RESET pulse width (Spectre, worst case: all four divider outputs high before the pulse, clock
//     parked at 0 or at VDD, 5 ps edges, width at the 50 % points): 80 ps or more clears every
//     stage; 60 ps clears only some or none of them and 40 ps or less clears none (the internal
//     reset net is heavily loaded). Use RESET high for >= 400 ps (5x margin; only TT was
//     simulated). The model prints a warning and sets the divider state to X when RESET is high for
//     less than T_RST_MIN.
//   - After RESET falls, every stage toggles on the RISING edge of its input clock.
//   - Reset release vs. clock edge (Spectre sweep, 1 ps resolution near the boundary, 50 %
//     points): an edge is still taken when RESET falls up to +29 ps (12 GHz) / +27 ps (16 GHz)
//     [+14 / +12] AFTER the CLK_Single rising edge, because the clock reaches the divider ~40 ps
//     late. The model (T_IN_R - T_RST_REL = 29.5 ps: +29 ps taken, +30 ps next edge, at both
//     frequencies) matches at 12 GHz and is up to 2 ps late at 16 GHz. Within ~3 ps of that
//     boundary the circuit also starts late (CLK2 up to 16 ps later than normal), which the model
//     does not show. Keep RESET away from that window if the start phase must be deterministic;
//     with the gated-clock start-up above the window is never hit.
//
// Delays (ps, 50 % to 50 %, post-layout). Rise/fall refer to the output edge; every stage is
// triggered by the rising edge of its input:
//   CLK_Single -> divider clock  39.5 / 39.8  [20.5 / 20.7]  (38.3 / 38.9 with a 16 GHz input)
//   clock      -> CLK2           20.8 / 22.4  [ 9.0 / 10.1]  (includes 1.2 ps of wire delay that
//                                the internal probe points miss, so that the end-to-end delay
//                                matches the CLK16 pin: 142.8 ps in steady state at 12 GHz)
//   CLK2       -> CLK4           26.2 / 28.7  [11.8 / 13.3]
//   CLK4       -> CLK8           28.3 / 30.5  [13.5 / 15.1]
//   CLK8       -> CLK16          28.0 / 30.4  [15.2 / 16.8]
//   T_RST_REL is a fitted value (it sets the reset boundary above), not a measured delay.

`timescale 1ps/1fs

module Divider16_RX #(
    parameter real T_IN_R    = 39.5,  // CLK_Single -> divider clock, rising output (ps)
    parameter real T_IN_F    = 39.8,  // CLK_Single -> divider clock, falling output (ps)
    parameter real T_D2_R    = 20.8,  // clock rise -> CLK2 rise (ps)
    parameter real T_D2_F    = 22.4,  // clock rise -> CLK2 fall (ps)
    parameter real T_D4_R    = 26.2,  // CLK2 rise  -> CLK4 rise (ps)
    parameter real T_D4_F    = 28.7,  // CLK2 rise  -> CLK4 fall (ps)
    parameter real T_D8_R    = 28.3,  // CLK4 rise  -> CLK8 rise (ps)
    parameter real T_D8_F    = 30.5,  // CLK4 rise  -> CLK8 fall (ps)
    parameter real T_D16_R   = 28.0,  // CLK8 rise  -> CLK16 rise (ps)
    parameter real T_D16_F   = 30.4,  // CLK8 rise  -> CLK16 fall (ps)
    parameter real T_RST_REL = 10.0,  // RESET fall -> internal reset released (ps)
    parameter real T_RST_MIN = 80.0   // shortest RESET pulse that clears the divider (ps)
) (
    input  CLK_Single,  // Clock in (full rate), single-ended
    input  RESET,       // Active high, asynchronous; holds CLK2..CLK16 at 0
    output CLK16        // CLK_Single / 16
);

// All delays are transport delays (non-blocking assignment with intra-assignment delay), not
// "assign #d": the input buffer delay (~40 ps) is longer than half a 16 GHz period, and an inertial
// delay would swallow every clock pulse.

// Input buffer (s2d + Clock_Buffer + INV4): the divider clock follows CLK_Single.
reg clkin;
always @(CLK_Single) clkin <= #(CLK_Single ? T_IN_R : T_IN_F) CLK_Single;

// Internal reset (RESET -> INV -> INV): asserted at once, released T_RST_REL later.
`ifdef VERILATOR
// Under Verilator a net assigned with a rise/fall delay pair is never released: RESET, or its
// copy T_RST_REL later.
reg rst_hold = 1'b0;
always @(RESET) rst_hold <= #(T_RST_REL) RESET;
wire rst = RESET | rst_hold;
`else
wire rst;
assign #(0, T_RST_REL) rst = RESET;
`endif

// Divide-by-2 stages: async reset to 0, toggle on the rising edge of the input clock. The state
// flips at the clock edge; the output follows it with the stage delay.
reg q2, q4, q8, q16;
reg clk2, clk4, clk8, clk16;

always @(posedge clkin or posedge rst) q2  <= rst ? 1'b0 : ~q2;
always @(q2)  clk2  <= #(q2  ? T_D2_R  : T_D2_F)  q2;

always @(posedge clk2  or posedge rst) q4  <= rst ? 1'b0 : ~q4;
always @(q4)  clk4  <= #(q4  ? T_D4_R  : T_D4_F)  q4;

always @(posedge clk4  or posedge rst) q8  <= rst ? 1'b0 : ~q8;
always @(q8)  clk8  <= #(q8  ? T_D8_R  : T_D8_F)  q8;

always @(posedge clk8  or posedge rst) q16 <= rst ? 1'b0 : ~q16;
always @(q16) clk16 <= #(q16 ? T_D16_R : T_D16_F) q16;

// RESET width check: shorter than T_RST_MIN does not clear the divider in the circuit (see
// above), so the state becomes unknown. RESET's rising edge clears it again: a pulse that rises
// again before `rst` releases leaves `rst` high throughout, with no edge to clear the state,
// though a reset held from then on clears the circuit. (VCS makes such a pulse at time 0, while
// it initializes the flop that drives RESET.)
real t_rst_rise = -1.0e12;
always @(posedge RESET) begin
    t_rst_rise = $realtime;
    q2 = 1'b0; q4 = 1'b0; q8 = 1'b0; q16 = 1'b0;
end
always @(negedge RESET)
    if ($realtime - t_rst_rise < T_RST_MIN) begin
        $display("WARNING: %m: RESET high for only %.1f ps (< %.1f ps): divider state unknown",
                 $realtime - t_rst_rise, T_RST_MIN);
        q2 = 1'bx; q4 = 1'bx; q8 = 1'bx; q16 = 1'bx;
    end

assign CLK16 = clk16;

endmodule

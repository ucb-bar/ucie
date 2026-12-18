//==================================================================================================
// zq_cal_ctrl -- ZQ calibration controller for the ZQ_CAL macro
//==================================================================================================
//
// WHAT THIS BLOCK DOES
// --------------------
// The PHY's lanes have a 50 ohm RX termination to ground and a TX driver with 30 ohm pull-up and
// pull-down. Their on-chip resistances move with process, voltage and temperature, so they are
// calibrated against ONE precision external 50 ohm resistor that sits between the ZQ pad
// (macro pin IO_signal) and VDDQ on the board.
//
// The macro ZQ_CAL holds replicas of the lane circuits, three resistor-ladder references and three
// clocked comparators. This controller turns replica segments on and off, strobes the comparators
// and searches, one step at a time, for the code that makes each replica match its target. It
// produces three codes:
//
//   RES_ON_CODE[5:0]      termination code (binary)            target R_term = 50 ohm
//   ENP_CODE[NSEG-1:0]    pull-up segment enables (thermometer) target R_pu   = 30 ohm
//   ENN_CODE[NSEG-1:0]    pull-down segment enables (thermometer) target R_pd = 30 ohm
//
// Software reads these codes (and done / sat) through the register interface and writes them into
// every lane's TX/RX settings. This block does NOT drive the lanes itself.
//
// THE THREE STEPS (all references are fractions of VDDQ, so the result does not depend on VDDQ)
// --------------------------------------------------------------------------------------------
//   Step 1  TERM  VDDQ --[ext 50 ohm]-- pad --[term replica, RES_ON_PAD]-- VSS
//                 Comparator RES_ON_OUT: pad vs Vref1 = 1/2 VDDQ.
//                 The pad sits at exactly VDDQ/2 when the replica equals 50 ohm.
//   Step 2  PU    VDDQ --[pull-up replica, ENP]-- PULL_UP_Voltage --[term copy, RES_ON_INT]-- VSS
//                 RES_ON_INT carries the step-1 result, so the load is a calibrated 50 ohm, just
//                 like a far-end RX termination (the "TX sends 1" condition).
//                 Comparator ENP_OUT: PULL_UP_Voltage vs Vref3 = 11/18 VDDQ  (R_pu = 31.8 ohm).
//   Step 3  PD    VDDQ --[ext 50 ohm]-- pad --[pull-down replica, ENN]-- VSS   (pad term is OFF)
//                 Comparator ENN_OUT: pad vs Vref2 = 2/5 VDDQ  (R_pd = 33.3 ohm at this node,
//                 which corresponds to ~30 ohm at the ~0 V "TX sends 0" operating point).
//
//   Why 31.8 and 33.3 ohm and not 30 ohm: a step keeps the first code whose resistance is at or
//   below the target (see "end of a pass" below), which biases the result low by up to one step.
//   Placing the references about half a step above 30 ohm centres the results on 30 ohm.
//
// CODE FORMATS
// ------------
//   RES_ON (TERM)  binary, 6 bits, code 0..63. Bit weights in parallel resistor units are
//                  33/16/8/4/2/1 (bit 5 is 33 units, not 32). Higher code = more units = LOWER R.
//                  Code 0 = all units off (open).
//   ENP / ENN      thermometer, NSEG bits (default 9), code 0..NSEG. Code n turns on bits 0..n-1,
//                  e.g. code 6 with NSEG = 9 -> 9'b000111111. Higher code = stronger = LOWER R.
//
// ONE DECISION (the inner loop; every step and every pass repeats it)
// ------------------------------------------------------------------
//   1. Change the code by one (or load the start code).
//   2. S_SETTLE: wait SETTLE clk_sys cycles (75 = 150 ns at 500 MHz) for the analog node to settle.
//   3. S_STROBE: CLK is high for exactly one clk_sys cycle; the comparators decide while CLK = 1
//      and their SR latches hold the result after CLK falls.
//   4. S_SYNC:   the comparator outputs are asynchronous to clk_sys, so they pass a 2-FF
//      synchronizer (cmp_meta -> cmp_sync). cmp_meta captures the output on the clock edge that
//      ends the CLK pulse; the decision uses cmp_sync two cycles later (SYNC_WAIT = 2).
//   5. S_DECIDE: count up, count down, or end the pass.
//   One decision = SETTLE + 4 = 79 cycles = 158 ns. A full calibration takes about 65-115
//   decisions, i.e. 10-20 us (most of it is step 1, which counts up from code 0).
//
//      clk_sys edge     e0     e1     e2     e3
//      state      SETTLE | STROBE | SYNC | SYNC | DECIDE
//      CLK        _______/~~~~~~~~\___________________      (high from e0 to e1)
//      cmp_meta                   ^ e1: captures the comparator output (end of the CLK pulse)
//      cmp_sync                          ^ e2
//      cmp_s                                    ^ e3: decision value used by S_DECIDE
//
// COMPARATOR CONVENTION AND COUNT DIRECTION
// -----------------------------------------
//   cmp_act = 1 means "replica node is ABOVE its reference" (after polarity and SWAP correction).
//     TERM: pad above VDDQ/2   -> term R too high          -> more units      -> count UP
//     PU:   node above 11/18   -> pull-up too strong       -> fewer segments  -> count DOWN
//     PD:   pad above 2/5      -> pull-down too weak       -> more segments   -> count UP
//   The macro comparator gives OUT = 1 when INP > INN, and with SWAP = 0 the macro connects
//   INP = node, INN = reference, so CMP_INV = 3'b000. Set a CMP_INV bit only if a comparator has
//   the opposite polarity (bit 0 = TERM, bit 1 = PU, bit 2 = PD).
//
// END OF A PASS
// -------------
//   A pass ends the first time the count direction reverses: the target lies between the last two
//   codes. The pass keeps the LARGER (stronger, lower-R) of these two codes:
//     counting up, then told to go down  -> keep the current code        (cross_code = code)
//     counting down, then told to go up  -> keep the code one above       (cross_code = code + 1)
//   If the code reaches its limit (TERM 0 or 63, PU/PD 0 or NSEG) while the comparator still asks
//   to go further, the pass stops at the limit and sets the step's bit in sat[2:0] ("saturated":
//   the target is outside the code range). sat is a warning for software; the code is still the
//   best one available. Typical causes in silicon: a missing / open external resistor or ZQ bump
//   (TERM and PD end at code 0; PU then has no load, because its load copies the TERM code, so it
//   saturates too: sat = 3'b111), a pad shorted to VDDQ (TERM and PD end at their maximum,
//   sat = 3'b101), or not enough code range.
//
// OFFSET CANCELLATION WITH SWAP (SWAP_EN = 1, default): every step runs two passes
// -------------------------------------------------------------------------------
//   pass A: SWAP = 0. Comparator INP = node, INN = reference.
//   pass B: SWAP = 1. The macro's switches exchange the inputs (INP = reference, INN = node).
//           The controller inverts the raw comparator output while SWAP = 1, so cmp_act keeps its
//           "node above reference" meaning.
//   Why: near the targets the nodes move only slightly per ohm, so even a small comparator input
//   offset alone would move the result by more than the window the codes must land in.
//   A comparator offset Vos moves the crossing to ref + Vos in pass A and to ref - Vos in pass B.
//   The step result is the rounded mean: code = (code_A + code_B + AVG_UP) / 2, which removes the
//   offset. AVG_UP = 1 rounds a half code up (stronger), consistent with the single-pass rule.
//   Pass B starts from code_A, so it usually needs only 2-4 decisions. The next step uses the
//   averaged code. sat is set if either pass hits a limit. SWAP_EN = 0 gives a single pass with
//   SWAP held at 0.
//   TERM averages the code value; the bit-5 weight of 33 units makes the 31 -> 32 step 2 units,
//   which only matters if the two passes straddle code 32.
//
// START, DONE, RESET
// ------------------
//   rst_n  asynchronous, active low. Resets everything; the block then waits in S_IDLE.
//   start  rising edge starts a full calibration from the *_INIT codes (all 0 by default).
//          start may come from another clock domain (register bus), so it passes a 2-FF
//          synchronizer (start_meta -> start_sync) before the edge detector; without it, an
//          asynchronous edge could be seen by some FSM flops and not by others. Drive start as a
//          level (write 1, later write 0) or as a pulse at least 2 clk_sys cycles (4 ns) long.
//          A new rising edge restarts the calibration at any time.
//   done   goes high when step 3 ends and stays high until the next start. *_CODE hold their
//          final values after done. While busy, *_CODE show the code being tried.
//
// MANUAL MODE (man_en = 1): software drives the macro itself
// ----------------------------------------------------------
//   While man_en is high the FSM is held in S_IDLE (start edges are ignored; the codes, done and
//   sat keep their values), and the macro drives come from the man_* inputs instead:
//   RES_ON_PAD, RES_ON_INT, ENP, ENN through their usual register stage, and CLK and SWAP as the
//   D inputs of the same two flops that drive them in automatic mode, so they still leave the
//   block straight from those flops. cmp_out is cmp_sync, the synchronized raw comparator outputs
//   {ENN_OUT, ENP_OUT, RES_ON_OUT}, not corrected for SWAP. Software then runs the search itself:
//   set the drives, wait at least 150 ns, raise and lower man_clk, read cmp_out. Back in automatic
//   mode the FSM clears CLK and SWAP in S_IDLE and waits for a start edge. With man_en low the
//   block behaves exactly as without the manual inputs.
//
// MACRO DRIVES
// ------------
//   RES_ON_PAD, RES_ON_INT, ENP, ENN carry the active code ONLY during their own step and are 0
//   otherwise (idle, other steps, after done). So the replicas draw no current when the
//   calibration is not running, and the pad termination and the pad pull-down are never on at the
//   same time. They pass one extra register stage so that multi-bit code changes reach the macro
//   without glitches; the one-cycle lag is hidden inside SETTLE.
//   CLK and SWAP come straight from their flops and must NOT get an extra register stage: the
//   comparator output is captured on the edge that ends the CLK pulse.
//   The macro has no reference-ladder enable: its ladders draw a small current from VDDQ always.
//
// IMPLEMENTATION NOTES
// --------------------
//   * clk_sys = 500 MHz. SETTLE = 75 gives 150 ns per code change. If clk_sys changes, keep
//     SETTLE * T_clk >= 150 ns (wait_cnt is 8 bits, SETTLE <= 255).
//   * cmp_meta/cmp_sync and start_meta/start_sync are synchronizers: use synchronizer cells or
//     dont_touch them, place each pair close together, and keep logic out from between them.
//   * The controller clock port is named clk_sys (not clk) so that it is not a case-only twin of
//     the macro pin CLK, and the module is zq_cal_ctrl (not zq_cal) so that it is not a case-only
//     twin of the macro ZQ_CAL, for tools that compare names without case.
//   * Size: ~80 flops, one 6-state FSM, three up/down counters.
//==================================================================================================

`timescale 1ps/1fs

module zq_cal_ctrl #(
    parameter integer NSEG      = 9,    // PU / PD thermometer segments (1..15); the macro has 9
    parameter integer SETTLE    = 75,   // clk_sys cycles from a code change to the strobe (1..255);
                                        // 75 = 150 ns at 500 MHz
    parameter [5:0]   TERM_INIT = 6'd0, // start codes of the three steps
    parameter [3:0]   PU_INIT   = 4'd0,
    parameter [3:0]   PD_INIT   = 4'd0,
    parameter [2:0]   CMP_INV   = 3'b000, // per-comparator polarity flip {PD, PU, TERM}; 0 for ZQ_CAL
    parameter         SWAP_EN   = 1'b1, // 1: two passes per step (inputs swapped in the 2nd), averaged
    parameter         AVG_UP    = 1'b1  // rounding of an odd code sum: 1 = larger (stronger) code
) (
    // ---- system side ----
    input            clk_sys,    // controller clock, 500 MHz
    input            rst_n,      // asynchronous reset, active low
    input            start,      // rising edge starts a calibration (synchronized inside)

    // ---- analog ZQ_CAL macro: port names = macro pin names, so they connect by name ----
    // comparator outputs (asynchronous; synchronized inside). 1 = (INP > INN)
    input            RES_ON_OUT, // TERM comparator: pad (IO_signal) vs Vref1 = 1/2 VDDQ
    input            ENP_OUT,    // PU comparator:   PULL_UP_Voltage   vs Vref3 = 11/18 VDDQ
    input            ENN_OUT,    // PD comparator:   pad (IO_signal)   vs Vref2 = 2/5 VDDQ
    // replica drives (registered; each is 0 outside its own step and after done)
    output reg [5:0]      RES_ON_PAD, // step 1: termination replica on the pad
    output reg [5:0]      RES_ON_INT, // step 2: termination copy on PULL_UP_Voltage
    output reg [NSEG-1:0] ENP,        // step 2: pull-up replica on PULL_UP_Voltage
    output reg [NSEG-1:0] ENN,        // step 3: pull-down replica on the pad
    output                CLK,        // comparator strobe for all three comparators, 1 cycle high
    output                SWAP,       // 1: the macro's switches exchange every comparator's inputs

    // ---- results for the register interface (software reads them, then writes the lanes) ----
    output     [5:0]      RES_ON_CODE, // termination code, binary, unit weights 33/16/8/4/2/1
    output [NSEG-1:0]     ENP_CODE,    // pull-up enables, thermometer (bit 0 first)
    output [NSEG-1:0]     ENN_CODE,    // pull-down enables, thermometer (bit 0 first)
    output                term_cal_en, // status: step 1 running
    output                pu_cal_en,   // status: step 2 running
    output                pd_cal_en,   // status: step 3 running
    output reg            done,        // calibration finished; held until the next start
    output reg [2:0]      sat,         // {PD, PU, TERM}: that step hit a code limit (warning)

    // ---- manual mode: software drives the macro (see MANUAL MODE above) ----
    input                 man_en,         // 1: FSM held idle, the macro driven from man_*
    input                 man_clk,        // CLK while man_en
    input                 man_swap,       // SWAP while man_en
    input      [5:0]      man_res_on_pad, // RES_ON_PAD while man_en
    input      [5:0]      man_res_on_int, // RES_ON_INT while man_en
    input  [NSEG-1:0]     man_enp,        // ENP while man_en
    input  [NSEG-1:0]     man_enn,        // ENN while man_en
    output     [2:0]      cmp_out         // synchronized raw comparator outputs {PD, PU, TERM}
);

//--------------------------------------------------------------------------------------------------
// State encoding
//--------------------------------------------------------------------------------------------------
localparam [2:0] S_IDLE   = 3'd0,   // after reset: nothing runs, all drives 0
                 S_SETTLE = 3'd1,   // waiting SETTLE cycles after a code change
                 S_STROBE = 3'd2,   // CLK = 1 for this one cycle
                 S_DECIDE = 3'd3,   // count up / down or end the pass
                 S_DONE   = 3'd4,   // calibration finished (done = 1)
                 S_SYNC   = 3'd5;   // waiting for the comparator synchronizer
localparam [7:0] SYNC_WAIT = 8'd2;  // cycles from the end of the CLK pulse to using cmp_sync
localparam [1:0] P_TERM = 2'd0,     // phase = which step is running
                 P_PU   = 2'd1,
                 P_PD   = 2'd2;

//--------------------------------------------------------------------------------------------------
// Registers
//--------------------------------------------------------------------------------------------------
reg [2:0] state;
reg [1:0] phase;
reg [7:0] wait_cnt;     // down-counter for S_SETTLE and S_SYNC
reg [5:0] term_code;    // step 1 code (0..63)
reg [3:0] pu_code;      // step 2 code (0..NSEG)
reg [3:0] pd_code;      // step 3 code (0..NSEG)
reg       cmp_s;        // synchronized, polarity-corrected comparator decision ("node above ref")
reg       first;        // 1 = first decision of this pass (no previous direction yet)
reg       prev_up;      // direction of the previous decision (1 = up)
reg       start_meta, start_sync;   // 2-FF synchronizer for start
reg       start_d;      // start_sync delayed by one cycle, for the rising-edge detector
reg [5:0] code_a;       // result of pass A, kept for the average after pass B
reg       cmp_clk;      // drives CLK
reg       cmp_swap;     // drives SWAP; 1 during pass B

wire start_rise = start_sync & ~start_d;   // one-cycle pulse on a (synchronized) start edge

wire clk = clk_sys;     // short internal name

//--------------------------------------------------------------------------------------------------
// 2-FF synchronizers: the comparator outputs {PD, PU, TERM} and start
//--------------------------------------------------------------------------------------------------
reg [2:0] cmp_meta, cmp_sync;
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        cmp_meta   <= 3'b000;
        cmp_sync   <= 3'b000;
        start_meta <= 1'b0;
        start_sync <= 1'b0;
    end else begin
        cmp_meta   <= {ENN_OUT, ENP_OUT, RES_ON_OUT};
        cmp_sync   <= cmp_meta;
        start_meta <= start;
        start_sync <= start_meta;
    end
end
assign cmp_out = cmp_sync;
wire cmp_term = cmp_sync[0];
wire cmp_pu   = cmp_sync[1];
wire cmp_pd   = cmp_sync[2];

assign CLK  = cmp_clk;   // straight from the flop: glitch-free, and no extra register stage (the
assign SWAP = cmp_swap;  // comparator is captured on the edge that ends this pulse)

wire [5:0]      res_on_c = term_code;
wire [NSEG-1:0] enp_c, enn_c;          // thermometer versions of pu_code / pd_code

//--------------------------------------------------------------------------------------------------
// Combinational decision logic
//--------------------------------------------------------------------------------------------------
// Comparator of the running step, corrected to "node above reference": XOR with CMP_INV for the
// comparator's polarity and with cmp_swap because the inputs are exchanged in pass B.
wire cmp_act = ((phase == P_TERM) ? (cmp_term ^ CMP_INV[0]) :
                (phase == P_PU)   ? (cmp_pu   ^ CMP_INV[1]) :
                                    (cmp_pd   ^ CMP_INV[2])) ^ cmp_swap;

// Count direction (1 = up). TERM and PD count up when the node is above the reference; PU counts
// down (a high node means the pull-up is too strong).
wire up = (phase == P_PU) ? ~cmp_s : cmp_s;

// Code of the running step and its upper limit.
wire [5:0] code    = (phase == P_TERM) ? term_code :
                     (phase == P_PU)   ? {2'b00, pu_code} : {2'b00, pd_code};
wire [5:0] max_val = (phase == P_TERM) ? 6'd63 : NSEG[5:0];
wire at_max = (code == max_val);
wire at_min = (code == 6'd0);

// Result of a pass that ends at a crossing: the larger (stronger) of the two codes around it.
wire [5:0] cross_code = up ? code + 6'd1 : code;
// Rounded mean of pass A and pass B (bit [6:1] of the sum = divide by 2):
wire [6:0] avg_sum    = {1'b0, code_a} + {1'b0, cross_code} + {6'd0, AVG_UP};  // B ended at a crossing
wire [6:0] avg_sum_l  = {1'b0, code_a} + {1'b0, code}       + {6'd0, AVG_UP};  // B ended at a limit

//--------------------------------------------------------------------------------------------------
// Tasks (shorthand for groups of register updates used inside the FSM; not separate hardware)
//--------------------------------------------------------------------------------------------------
// Load a new code into the counter of the running step.
task set_code(input [5:0] v);
    begin
        case (phase)
            P_TERM:  term_code <= v;
            P_PU:    pu_code   <= v[3:0];
            default: pd_code   <= v[3:0];
        endcase
    end
endtask

// End of one pass with result c. s = 1 if the pass stopped at a code limit (sets sat).
// After pass A: remember c, start pass B from c with SWAP = 1.
// After pass B (or the only pass when SWAP_EN = 0): store the final code and go to the next step.
task end_pass(input [5:0] c, input [5:0] avg, input s);
    begin
        if (s) sat[phase] <= 1'b1;
        if (SWAP_EN && !cmp_swap) begin             // pass A done -> pass B
            code_a   <= c;
            set_code(c);
            cmp_swap <= 1'b1;
            first    <= 1'b1;
            wait_cnt <= SETTLE[7:0];                // let the node settle after the swap
            state    <= S_SETTLE;
        end else begin                              // step done
            set_code(SWAP_EN ? avg : c);
            cmp_swap <= 1'b0;
            next_phase;
        end
    end
endtask

// Go to the next step, or finish after step 3 (PD).
task next_phase;
    begin
        first    <= 1'b1;
        wait_cnt <= SETTLE[7:0];
        if (phase == P_PD) begin
            state <= S_DONE;
        end else begin
            phase <= phase + 2'd1;
            state <= S_SETTLE;
        end
    end
endtask

//--------------------------------------------------------------------------------------------------
// Main FSM
//--------------------------------------------------------------------------------------------------
//   S_IDLE --start--> S_SETTLE --(SETTLE cycles)--> S_STROBE --> S_SYNC --(2 cycles)--> S_DECIDE
//                        ^                                                                 |
//                        |  code +/- 1, or next pass / next step                           |
//                        +-----------------------------------------------------------------+
//   after step 3 (PD):  S_DECIDE --> S_DONE (done = 1)
//   A start edge in any state restarts from step 1.
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        state     <= S_IDLE;
        phase     <= P_TERM;
        wait_cnt  <= 8'd0;
        term_code <= TERM_INIT;
        pu_code   <= PU_INIT;
        pd_code   <= PD_INIT;
        cmp_s     <= 1'b0;
        cmp_clk   <= 1'b0;
        cmp_swap  <= 1'b0;
        code_a    <= 6'd0;
        first     <= 1'b1;
        prev_up   <= 1'b0;
        done      <= 1'b0;
        sat       <= 3'b000;
        start_d   <= 1'b0;
    end else if (man_en) begin                      // manual mode: software drives CLK and SWAP
        start_d  <= start_sync;
        state    <= S_IDLE;
        cmp_clk  <= man_clk;
        cmp_swap <= man_swap;
    end else begin
        start_d <= start_sync;
        if (start_rise) begin                       // (re)start from the initial codes
            state     <= S_SETTLE;
            phase     <= P_TERM;
            wait_cnt  <= SETTLE[7:0];
            term_code <= TERM_INIT;
            pu_code   <= PU_INIT;
            pd_code   <= PD_INIT;
            cmp_clk   <= 1'b0;
            cmp_swap  <= 1'b0;
            first     <= 1'b1;
            done      <= 1'b0;
            sat       <= 3'b000;
        end else begin
            case (state)
                S_SETTLE: begin                     // wait for the analog node, then raise CLK
                    if (wait_cnt <= 8'd1) begin
                        state   <= S_STROBE;
                        cmp_clk <= 1'b1;
                    end
                    wait_cnt <= wait_cnt - 8'd1;
                end
                S_STROBE: begin                     // end of the CLK pulse: cmp_meta captures now
                    cmp_clk  <= 1'b0;
                    wait_cnt <= SYNC_WAIT;
                    state    <= S_SYNC;
                end
                S_SYNC: begin                       // wait for the 2-FF synchronizer, then sample
                    if (wait_cnt <= 8'd1) begin
                        cmp_s <= cmp_act;
                        state <= S_DECIDE;
                    end
                    wait_cnt <= wait_cnt - 8'd1;
                end
                S_DECIDE: begin
                    if (!first && (up != prev_up)) begin
                        // direction reversed: the target is crossed -> end of pass
                        end_pass(cross_code, avg_sum[6:1], 1'b0);
                    end else if ((up && at_max) || (!up && at_min)) begin
                        // limit reached without a crossing -> end of pass, saturated
                        end_pass(code, avg_sum_l[6:1], 1'b1);
                    end else begin
                        // keep searching: one code up or down, then settle again
                        set_code(up ? code + 6'd1 : code - 6'd1);
                        first    <= 1'b0;
                        prev_up  <= up;
                        wait_cnt <= SETTLE[7:0];
                        state    <= S_SETTLE;
                    end
                end
                S_DONE: done <= 1'b1;
                S_IDLE: begin                       // wait for start; CLK and SWAP low, as after
                    cmp_clk  <= 1'b0;               // reset, also on leaving manual mode
                    cmp_swap <= 1'b0;
                end
                default: ;
            endcase
        end
    end
end

//--------------------------------------------------------------------------------------------------
// Results for the register interface
//--------------------------------------------------------------------------------------------------
assign RES_ON_CODE = res_on_c;
assign ENP_CODE    = enp_c;
assign ENN_CODE    = enn_c;

// Thermometer encoding: code n -> bits 0..n-1 high.
genvar gi;
generate
    for (gi = 0; gi < NSEG; gi = gi + 1) begin : g_therm
        assign enp_c[gi] = (pu_code > gi);
        assign enn_c[gi] = (pd_code > gi);
    end
endgenerate

// Step flags: high while that step runs (any state except IDLE and DONE).
assign term_cal_en = (state != S_IDLE) && (state != S_DONE) && (phase == P_TERM);
assign pu_cal_en   = (state != S_IDLE) && (state != S_DONE) && (phase == P_PU);
assign pd_cal_en   = (state != S_IDLE) && (state != S_DONE) && (phase == P_PD);

//--------------------------------------------------------------------------------------------------
// Macro drives: the code of a replica only during its own step, else 0. One register stage for
// glitch-free multi-bit changes (the one-cycle lag is hidden in SETTLE).
//--------------------------------------------------------------------------------------------------
always @(posedge clk or negedge rst_n) begin
    if (!rst_n) begin
        RES_ON_PAD <= 6'd0;
        RES_ON_INT <= 6'd0;
        ENP        <= {NSEG{1'b0}};
        ENN        <= {NSEG{1'b0}};
    end else if (man_en) begin
        RES_ON_PAD <= man_res_on_pad;
        RES_ON_INT <= man_res_on_int;
        ENP        <= man_enp;
        ENN        <= man_enn;
    end else begin
        RES_ON_PAD <= term_cal_en ? res_on_c : 6'd0;
        RES_ON_INT <= pu_cal_en   ? res_on_c : 6'd0;
        ENP        <= pu_cal_en   ? enp_c    : {NSEG{1'b0}};
        ENN        <= pd_cal_en   ? enn_c    : {NSEG{1'b0}};
    end
end

endmodule

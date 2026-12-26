// Timed model of the PSIJ tracker, psij_tracker_top_split, for the PSIJ
// tracking bench. A test that asks compiles it in place of the functional
// model, scala/resources/vsrc/psij_tracker_top_split.v (`PsijSupplyModel` in
// `PsijTrackingSpec.scala`); every other run keeps that one.
//
// Same pins and the same digital as the functional model: a 4-bit replica
// divider with no reset, a detector that samples it on the rising edge of the
// delayed reference, and the 9-bit accumulator that updates on that edge's
// falling edge. This adds the delays, all assumed (round, generic, not from
// silicon):
//   - Replica delay line on clk_dirty: REPLICA_T0 + REPLICA_TAP per code, the
//     curve of the lane's own line in RX_EDIT_DCC.v (20 ps + 0.6 ps a tap),
//     so that the replica matches the lane.
//   - Replica divider: its output REPLICA_DIV after the edge it counts.
//   - The internal delay line on the reference (global_delayline_Dctrl):
//     ref_t0 + REF_TAP per set bit. ref_t0 starts at REF_T0; a bench may write
//     it, to move the replica-to-reference offset by less than a period.
//     REF_TAP is `PSIJ_REF_TAP_PS` (2 ps by default). 64 taps of 2 ps span
//     128 ps, a little over the RX clock's 125 ps period at 16 GT/s; at 1.6 ps
//     they span 102 ps, which leaves part of each period out of reach. Which
//     of the replica's 16 periods the reference meets is up to the two
//     dividers and the reference divider's phase select.
//   - Detector: decides on the edge times, with no aperture. A replica edge at
//     the very instant of the reference's counts as after it.
// The delay lines' own supply sensitivity is left out, in the replica and the
// lane alike: the supply acts on the RX tree in front of clk_dirty
// (clocking_distribution_model.sv beside this file), which the replica sees.
//
// `PSIJ_REPLICA_DIV_INIT` sets the replica divider's state at power-up (0, as
// the functional model, by default). The divider has no reset, so on silicon
// that state, and its phase against the reference divider, is arbitrary. A
// bench may also write `replica_div`, to start the replica in another state.

`timescale 1ps/1fs

`ifndef PSIJ_REPLICA_DIV_INIT
`define PSIJ_REPLICA_DIV_INIT 0
`endif
`ifndef PSIJ_REF_TAP_PS
`define PSIJ_REF_TAP_PS 2.0
`endif

module psij_tracker_top_split #(
    parameter real REPLICA_T0 = 20.0,   // replica line at code 0 (ps)
    parameter real REPLICA_TAP = 0.6,   // replica line per code (ps)
    parameter real REPLICA_DIV = 140.0, // replica divider, edge to output (ps)
    parameter real REF_T0 = 20.0,       // reference line, no bit set (ps)
    parameter real REF_TAP = `PSIJ_REF_TAP_PS  // reference line per set bit (ps)
) (
    input         clk_dirty,
    input         clk_clean_divided,
    input  [63:0] global_delayline_Dctrl,
    input         psij_digital_arst,
    input         psij_digital_auto_enable,
    input  [4:0]  psij_digital_code_manual,
    input  [5:0]  psij_digital_gain,
    input         psij_digital_early_invert,
    output [31:0] local_delayline_Dctrl,
    output [4:0]  psij_digital_code_monitor,
    output        bbpd_early_out
);
  // Rank of each local_delayline_Dctrl bit, bit 0 first, as the functional
  // model has it.
  localparam int RANK_OF_BIT [32] = '{
    30, 17, 20, 23, 25,  1,  7, 31, 28, 11,  2,  5,  9, 18, 13,  3,
    10, 21, 19,  8, 15, 22,  6, 29, 14,  4,  0, 26, 12, 24, 16, 27
  };

  initial $display("psij supply model: %m: timed tracker, replica divider starts at %0d, %0.2f ps a reference tap",
                   `PSIJ_REPLICA_DIV_INIT, REF_TAP);

  reg [8:0] acc = 9'd256;
  wire [4:0] code = acc[8:4];

  // Replica: the line, then the divider.
  real t_replica;
  always @* t_replica = REPLICA_T0 + REPLICA_TAP * code;
  wire replica_clk;
  psij_tdly u_replica (.in(clk_dirty), .d(t_replica), .out(replica_clk));
  reg [3:0] replica_div = 4'(`PSIJ_REPLICA_DIV_INIT);
  always @(posedge replica_clk) replica_div <= replica_div + 4'd1;
  real t_div = REPLICA_DIV;
  wire replica_div16;
  psij_tdly u_div (.in(replica_div[3]), .d(t_div), .out(replica_div16));

  // Reference: the internal line.
  real ref_t0 = REF_T0;
  real t_ref;
  always @* t_ref = ref_t0 + REF_TAP * $countones(global_delayline_Dctrl);
  wire ref_clk;
  psij_tdly u_ref (.in(clk_clean_divided), .d(t_ref), .out(ref_clk));

  // Detector: 1 when the replica's divided clock is high at the reference's
  // rising edge. Decided from the edges' times once every edge at that instant
  // has landed, so no event order decides a tie.
  realtime t_replica_edge = -1.0e9;
  reg replica_before = 1'b0;
  always @(replica_div16) begin
    t_replica_edge = $realtime;
    replica_before = !replica_div16;
  end
  reg early = 1'b0;
  always @(posedge ref_clk) begin : detect
    realtime t;
    t = $realtime;
    #0.001;
    early <= (t_replica_edge >= t) ? replica_before : replica_div16;
  end

  wire up = early ^ psij_digital_early_invert;
  wire [9:0] gain = {4'd0, psij_digital_gain};
  wire [9:0] raised = {1'b0, acc} + gain;
  always @(negedge ref_clk or posedge psij_digital_arst)
    if (psij_digital_arst) acc <= 9'd256;
    else if (!psij_digital_auto_enable) acc <= {psij_digital_code_manual, 4'd0};
    else if (up) acc <= raised[9] ? 9'h1ff : raised[8:0];
    else acc <= ({1'b0, acc} < gain) ? 9'd0 : acc - gain[8:0];

  generate
    for (genvar i = 0; i < 32; i++) begin : g_dctrl
      assign local_delayline_Dctrl[i] = RANK_OF_BIT[i] < code;
    end
  endgenerate
  assign psij_digital_code_monitor = code;
  assign bbpd_early_out = early;
endmodule

// Transport delay: every edge of `in` comes out `d` later, in order, with `d`
// taken as the edge arrives.
module psij_tdly (
    input      in,
    input real d,
    output reg out
);
  real due_q[$];
  logic val_q[$];
  initial out = 1'b0;
  always @(in) begin
    real t;
    t = $realtime + d;
    if (due_q.size() != 0 && t < due_q[due_q.size() - 1]) t = due_q[due_q.size() - 1];
    due_q.push_back(t);
    val_q.push_back(in);
  end
  always begin
    wait (due_q.size() != 0);
    if (due_q[0] > $realtime) #(due_q[0] - $realtime);
    out = val_q.pop_front();
    void'(due_q.pop_front());
  end
endmodule

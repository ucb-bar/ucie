// Functional model of the PSIJ tracker, psij_tracker_top_split, for digital
// integration. No delays are modelled: the replica delay line, the divider,
// the internal global delay line and the phase detector act at once, so the
// closed loop only toggles between codes. Use the model to check wiring, reset
// and manual mode. The supplies VDD_clean, VDD_dirty and VSS are not ports.
//
// The cell:
//   - The replica's output, divided by 16, meets the reference after the
//     internal global delay line in a bang-bang phase detector: 1 when the
//     replica is early. The divider has no reset.
//   - A 9-bit accumulator holds the code with 4 fractional bits. It updates on
//     the falling edge of the delayed reference: with auto_enable low it loads
//     code_manual, otherwise it adds gain/16 codes when early ^ early_invert,
//     else subtracts them, saturating at 0 and 31 15/16.
//   - arst (active high, asynchronous) sets the code to 16.
//   - Code k sets the local_delayline_Dctrl bits of ranks 0 to k-1. Bit 7 has
//     rank 31, so it is never set.
module psij_tracker_top_split (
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
  // Rank of each local_delayline_Dctrl bit, bit 0 first.
  localparam int RANK_OF_BIT [32] = '{
    30, 17, 20, 23, 25,  1,  7, 31, 28, 11,  2,  5,  9, 18, 13,  3,
    10, 21, 19,  8, 15, 22,  6, 29, 14,  4,  0, 26, 12, 24, 16, 27
  };

  reg [3:0] replica_div = 4'd0;
  always @(posedge clk_dirty) replica_div <= replica_div + 4'd1;

  reg early = 1'b0;
  always @(posedge clk_clean_divided) early <= replica_div[3];

  reg [8:0] acc = 9'd256;
  wire up = early ^ psij_digital_early_invert;
  wire [9:0] gain = {4'd0, psij_digital_gain};
  wire [9:0] raised = {1'b0, acc} + gain;
  always @(negedge clk_clean_divided or posedge psij_digital_arst)
    if (psij_digital_arst) acc <= 9'd256;
    else if (!psij_digital_auto_enable) acc <= {psij_digital_code_manual, 4'd0};
    else if (up) acc <= raised[9] ? 9'h1ff : raised[8:0];
    else acc <= ({1'b0, acc} < gain) ? 9'd0 : acc - gain[8:0];

  wire [4:0] code = acc[8:4];
  generate
    for (genvar i = 0; i < 32; i++) begin : g_dctrl
      assign local_delayline_Dctrl[i] = RANK_OF_BIT[i] < code;
    end
  endgenerate
  assign psij_digital_code_monitor = code;
  assign bbpd_early_out = early;
endmodule

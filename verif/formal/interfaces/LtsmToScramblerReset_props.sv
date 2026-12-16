// What the LTSM promises the scrambler reset crossing. link_training_sm asserts
// it and scrambler_reset_crossing assumes it.

module LtsmToScramblerReset_props #(
  parameter bit LTSM_IS_DUT = 1'b1,
  parameter int SPACE = 32
) (
  input logic clk,
  input logic rst,
  // One cycle on the move into LINKINIT
  input logic pulse
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Control clocks since the last pulse, saturating, and far back out of
  // reset
  logic [5:0] since_pulse;
  always_ff @(posedge clk or posedge rst)
    if (rst) since_pulse <= '1;
    else if (pulse) since_pulse <= '0;
    else if (since_pulse != '1) since_pulse <= since_pulse + 6'd1;

  // Pulses are far enough apart for the crossing to finish each one, since
  // a whole training sequence lies between two LINKINIT entries
  property p_spacing;
    pulse |-> since_pulse >= SPACE;
  endproperty

  if (LTSM_IS_DUT) begin : g_ltsm
    assert_lsr_spacing: assert property (p_spacing);
    cover_lsr_second: cover property (pulse && since_pulse != '1);
  end else begin : g_crossing
    assume_lsr_spacing: assume property (p_spacing);
  end

endmodule

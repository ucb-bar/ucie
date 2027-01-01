// Guarantees of the LTSM to the scrambler reset crossing. link_training_sm
// asserts them and scrambler_reset_crossing assumes them.

module ltsm_to_scrambler_reset_props #(
  parameter bit LTSM_IS_DUT = 1'b1,
  parameter int MIN_PULSE_SPACING = 48
) (
  input logic clk,
  input logic rst,

  // One cycle on the transition into LINKINIT
  input logic pulse
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Control clock cycles since the last pulse, saturating, and at a large value
  // out of reset
  logic [5:0] cycles_since_pulse;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_since_pulse <= '1;
    else if (pulse) cycles_since_pulse <= '0;
    else if (cycles_since_pulse != '1) begin
      cycles_since_pulse <= cycles_since_pulse + 6'd1;
    end
  end

  // Pulses are far enough apart for the crossing to finish each one, since a
  // whole training sequence lies between two LINKINIT entries
  property p_spaced;
    pulse |-> cycles_since_pulse >= MIN_PULSE_SPACING;
  endproperty

  if (LTSM_IS_DUT) begin : g_ltsm
    assert_scrambler_reset_pulses_spaced: assert property (p_spaced);

    cover_scrambler_reset_second_pulse: cover property (
        pulse && cycles_since_pulse != '1
    );
  end else begin : g_crossing
    assume_scrambler_reset_pulses_spaced: assume property (p_spaced);
  end

endmodule

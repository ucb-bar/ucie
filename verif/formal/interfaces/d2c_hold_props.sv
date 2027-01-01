// Rules for the hold that keeps the tuner from changing a timing parameter. The
// hold must cover what the spec requires, stay inside the test and be low while
// the tuner has work to do.

module d2c_hold_props #(
  // Only a sweep has a gap, and only the Rx point test responder requests a
  // phase
  parameter bit HAS_SWEEP_GAP = 1'b0,
  parameter bit HAS_PHASE_REQUEST = 1'b0,

  // Abandoned test ends immediately and does not run to its close
  parameter bit MAY_ABANDON_TEST = 1'b0
) (
  input logic clk,
  input logic rst,

  // Spec requires the parameter to be stable from hold_required_start to
  // hold_required_end, both cycles included
  input logic hold_required_start,
  input logic hold_required_end,

  // Caller abandoned the test, so from this cycle nothing is required
  input logic test_abandoned,

  // Test runs from test_start to test_end, both cycles included
  input logic test_start,
  input logic test_end,

  // From the cycle after sweep_gap_start until sweep_gap_end, the tuner moves
  // the parameter for the next step
  input logic sweep_gap_start,
  input logic sweep_gap_end,

  // Phase request the tuner has not yet answered
  input logic phase_pending,
  input logic hold
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic hold_required_q, test_active_q, sweep_gap_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      hold_required_q <= 1'b0;
      test_active_q <= 1'b0;
      sweep_gap_q <= 1'b0;
    end else begin
      hold_required_q <= (hold_required_q ||
          hold_required_start) && !hold_required_end && !test_abandoned;
      test_active_q <= (test_active_q || test_start) && !test_end &&
                !(MAY_ABANDON_TEST && test_abandoned);
      sweep_gap_q <= (sweep_gap_q || sweep_gap_start) && !sweep_gap_end;
    end
  end

  // Tuner changes nothing while the remote measures or this side compares
  assert_d2c_hold_covers_required_interval: assert property (
      (hold_required_start || hold_required_q) && !test_abandoned |-> hold
  );

  // No hold outside a test
  assert_d2c_hold_only_during_test: assert property (
      hold |-> test_start || test_active_q
  );

  cover_d2c_hold_deasserted: cover property (hold ##1 !hold);

  if (HAS_SWEEP_GAP) begin : g_gap
    // Between the steps of a sweep the tuner moves the phase
    assert_d2c_hold_low_between_sweep_steps: assert property (
        sweep_gap_q && !sweep_gap_end |-> !hold
    );

    cover_d2c_hold_low_between_sweep_steps: cover property (
        sweep_gap_q && !sweep_gap_end ##[1:4] hold
    );
  end

  if (HAS_PHASE_REQUEST) begin : g_phase
    // Phase request is answered by moving the phase, so no hold then
    assert_d2c_hold_low_while_phase_pending: assert property (
        phase_pending |-> !hold
    );

    cover_d2c_hold_after_phase_request: cover property (
        phase_pending ##[1:$] hold
    );
  end

endmodule

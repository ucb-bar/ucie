// When an engine needs the tuner to leave a timing parameter alone. The hold
// must cover what the spec needs, stay inside the test, and drop wherever the
// tuner has work to do.

module D2CHold_props #(
  // Only a sweep has a gap, and only the Rx point test responder asks for
  // a phase
  parameter bit HAS_GAP = 1'b0,
  parameter bit HAS_PHASE = 1'b0
) (
  input logic clk,
  input logic rst,
  // The spec needs the parameter steady from need_open to need_close,
  // both cycles included
  input logic need_open,
  input logic need_close,
  // The caller gave the test up, so from this cycle nothing is needed
  input logic abandon,
  // The test runs from test_open to test_close, both cycles included
  input logic test_open,
  input logic test_close,
  // From the cycle after gap_open until gap_close, the tuner moves the
  // parameter for the next step
  input logic gap_open,
  input logic gap_close,
  // A phase request the tuner has not yet answered
  input logic phase_pending,
  input logic hold
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic need_q, test_q, gap_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      need_q <= 1'b0;
      test_q <= 1'b0;
      gap_q <= 1'b0;
    end else begin
      need_q <= (need_q || need_open) && !need_close && !abandon;
      test_q <= (test_q || test_open) && !test_close;
      gap_q <= (gap_q || gap_open) && !gap_close;
    end
  end

  // The tuner changes nothing while the remote measures or we compare
  assert_hold_covers: assert property (
    (need_open || need_q) && !abandon |-> hold);

  // Outside a test the tuner is free
  assert_hold_in_test: assert property (hold |-> test_open || test_q);

  cover_hold_ends: cover property (hold ##1 !hold);

  if (HAS_GAP) begin : g_gap
    // Between the steps of a sweep the tuner moves the phase
    assert_hold_gap: assert property (gap_q && !gap_close |-> !hold);
    cover_hold_gap: cover property (gap_q && !gap_close ##[1:4] hold);
  end

  if (HAS_PHASE) begin : g_phase
    // A phase request is answered by moving the phase, so no hold then
    assert_hold_phase: assert property (phase_pending |-> !hold);
    cover_hold_after_phase: cover property (phase_pending ##[1:$] hold);
  end

endmodule

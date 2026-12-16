// A Data to Clock engine stays off the sideband and away from its pattern
// writer or reader unless it is started or still finishing a test. For a
// responder that test is the one the remote began, from the start req to the
// End resp, which the caller passes in. d2c_engines asserts this, and
// link_training_sm assumes it for the requesters. rst is the engine's own
// reset, which the LTSM raises in RESET.

module D2CQuiet_props #(
  parameter bit ENGINE_IS_DUT = 1'b1,
  parameter bit RESPONDER = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic done,
  // A responder's test the remote began, unused for a requester
  input logic remote_test,
  input logic tx_valid,
  input logic rx_ready,
  // It claims the pattern writer or reader, whichever it drives
  input logic using_pattern
);

  default clocking cb @(posedge clk); endclocking

  // A requester's test runs from the cycle after its start up to its done
  logic busy, in_test;
  always_ff @(posedge clk or posedge rst)
    if (rst) busy <= 1'b0;
    else if (busy) busy <= !done;
    else if (start) busy <= 1'b1;
  assign in_test = RESPONDER ? remote_test : busy;

  // Checked in reset too. No test is open there, since the LTSM resets the
  // engines in RESET and starts none.
  property p_quiet;
    !start && !in_test |-> !tx_valid && !rx_ready;
  endproperty
  // A responder lets the pattern engine go only with its done, the cycle
  // after its End resp
  property p_pattern_free;
    !start && !in_test && !(RESPONDER && done) |-> !using_pattern;
  endproperty

  if (ENGINE_IS_DUT) begin : g_engine
    assert_dq_quiet: assert property (p_quiet);
    assert_dq_pattern_free: assert property (p_pattern_free);
  end else begin : g_ltsm
    assume_dq_quiet: assume property (p_quiet);
    assume_dq_pattern_free: assume property (p_pattern_free);
  end

endmodule

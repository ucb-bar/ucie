// Data to Clock engine does not use the sideband, its pattern writer or its
// pattern reader unless it is started or still finishing a test. For a
// responder that test is the one that the remote began, from the start req to
// the End resp, which the caller passes in. d2c_engines asserts this, and
// link_training_sm assumes it for the requesters. rst is the reset of the
// engine, which the LTSM asserts in RESET.

module d2c_quiet_props #(
  parameter bit ENGINE_IS_DUT = 1'b1,
  parameter bit IS_RESPONDER = 1'b0,

  // Dropping start ends a responder's test, as the remote may leave it
  // unfinished
  parameter bit MAY_ABANDON_TEST = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic done,

  // Responder's test that the remote began, unused for a requester
  input logic remote_test,
  input logic tx_valid,
  input logic rx_ready,

  // Engine claims the pattern writer or reader, whichever it drives
  input logic using_pattern
);

  default clocking cb @(posedge clk); endclocking

  // Requester's test runs from the cycle after its start up to its done
  logic requester_test_active, test_active;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) requester_test_active <= 1'b0;
    else if (requester_test_active) requester_test_active <= !done;
    else if (start) requester_test_active <= 1'b1;
  end
  assign test_active = IS_RESPONDER ? remote_test &&
      !MAY_ABANDON_TEST : requester_test_active;

  d2c_fresh_props #(.ENGINE_IS_DUT(ENGINE_IS_DUT)) u_fresh (
    .clk, .rst, .start, .tx_valid, .rx_ready, .using_pattern);

  // Checked in reset too. No test is open there, since the LTSM resets the
  // engines in RESET and starts none.
  property p_sideband_use_between_tests;
    !start && !test_active |-> !tx_valid && !rx_ready;
  endproperty

  // Responder releases the pattern engine only with its done, in the cycle
  // after its End resp, or in the cycle after a drop that ends its test
  property p_pattern_engine_use_between_tests;
    !start && !test_active && !(IS_RESPONDER && done) &&
      !(MAY_ABANDON_TEST && $past(start)) |-> !using_pattern;
  endproperty

  if (ENGINE_IS_DUT) begin : g_engine
    assert_d2c_idle_no_sideband_use_between_tests: assert property (
        p_sideband_use_between_tests
    );

    assert_d2c_idle_no_pattern_engine_use_between_tests: assert property (
        p_pattern_engine_use_between_tests
    );
  end else begin : g_ltsm
    assume_d2c_idle_no_sideband_use_between_tests: assume property (
        p_sideband_use_between_tests
    );

    assume_d2c_idle_no_pattern_engine_use_between_tests: assume property (
        p_pattern_engine_use_between_tests
    );
  end

endmodule

// Engine that has not been started since its reset has no test to finish,
// including a responder, whatever the remote sends
module d2c_fresh_props #(
  parameter bit ENGINE_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic tx_valid,
  input logic rx_ready,
  input logic using_pattern
);

  default clocking cb @(posedge clk); endclocking

  logic started;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) started <= 1'b0;
    else started <= started || start;
  end
  property p_activity_before_first_start;
    !started && !start |-> !tx_valid && !rx_ready && !using_pattern;
  endproperty

  if (ENGINE_IS_DUT) begin : g_engine
    assert_d2c_idle_no_activity_before_first_start: assert property (
        p_activity_before_first_start
    );
  end else begin : g_ltsm
    assume_d2c_idle_no_activity_before_first_start: assume property (
        p_activity_before_first_start
    );
  end

endmodule

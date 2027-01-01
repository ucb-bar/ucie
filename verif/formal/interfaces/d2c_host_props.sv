// Start and done handshake between a training state machine, the host, and
// one Data to Clock engine. A start begins a test, which runs until done. A
// requester's host keeps the test and pattern unchanged from the start on. The
// remote drives a responder's tests, and the host holds start for a whole
// substate, so the host only guarantees that the pattern is unchanged while
// start is high. The responder of the Tx point test drops its test when start
// drops, as the remote may leave LINKSPEED in the middle of it. The engine
// answers only during a test and delivers any results by done. d2c_engines
// asserts the engine side and assumes the host side, and mbinit and mbtrain do
// the opposite. The two-die simulation covers the remote finishing its last
// test before the substate ends.

module d2c_host_props #(
  parameter bit HOST_IS_DUT = 1'b1,
  parameter bit HAS_RESULTS = 1'b0,

  // Results are a pulse before done, not a level held up to it
  parameter bit RESULTS_BEFORE_DONE = 1'b0,

  // Responder, whose test the remote runs
  parameter bit IS_RESPONDER = 1'b0,

  // Dropped start ends the test
  parameter bit MAY_ABANDON_TEST = 1'b0,

  // 0 where the host does not observe done, as it does not depend on when the
  // test ends
  parameter bit HAS_DONE = 1'b1
) (
  input logic clk,
  input logic rst,

  // Host's controller has given up training, and neither side guarantees
  // anything until reset
  input logic stop,
  input logic start,
  input logic [1:0] pattern,
  input logic done,
  input logic results_valid
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst || stop);

  // Test runs from the cycle after its start up to its done. results_seen
  // marks results delivered in it.
  logic test_active, results_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      test_active <= 1'b0;
      results_seen <= 1'b0;
    end else if (test_active) begin
      if (done || MAY_ABANDON_TEST && !start) begin
        test_active <= 1'b0;
        results_seen <= 1'b0;
      end else if (results_valid) results_seen <= 1'b1;
    end else if (start) test_active <= 1'b1;
  end

  // Start arrives only between tests, or is held from the start that began
  // the test. The pattern is unchanged while start is high.
  property p_start_only_between_tests;
    $rose(start) |-> !test_active;
  endproperty
  property p_pattern_stable_during_start;
    start |-> !$past(start) || $stable(pattern);
  endproperty

  // Test sends VALTRAIN, Per Lane ID or LFSR. Only MBINIT.REPAIRCLK sends the
  // clock repair pattern, and not in a test.
  property p_pattern_has_valid;
    start |-> pattern != 2'd0;
  endproperty

  // Engine is done only in a test
  property p_done_only_during_test;
    done |-> test_active && (start || !MAY_ABANDON_TEST);
  endproperty

  // Results arrive in a test, no later than done, and done arrives with them or
  // after
  property p_results_only_during_test;
    results_valid |-> test_active && !(RESULTS_BEFORE_DONE && done);
  endproperty
  property p_done_with_or_after_results;
    done |-> results_seen || !RESULTS_BEFORE_DONE && results_valid;
  endproperty

  if (HOST_IS_DUT) begin : g_host
    if (!IS_RESPONDER) begin : g_req
      assert_d2c_host_start_only_between_tests: assert property (
          p_start_only_between_tests
      );
    end

    assert_d2c_host_pattern_stable_during_start: assert property (
        p_pattern_stable_during_start
    );

    assert_d2c_host_pattern_has_valid: assert property (p_pattern_has_valid);
    if (HAS_DONE) begin : g_done
      assume_d2c_host_done_only_during_test: assume property (
          p_done_only_during_test
      );
    end
    if (HAS_RESULTS) begin : g_res
      assume_d2c_host_results_only_during_test: assume property (
          p_results_only_during_test
      );
      if (HAS_DONE) begin : g_after
        assume_d2c_host_done_with_or_after_results: assume property (
            p_done_with_or_after_results
        );
      end
    end
  end else begin : g_engine
    if (!IS_RESPONDER) begin : g_req
      assume_d2c_host_start_only_between_tests: assume property (
          p_start_only_between_tests
      );
    end

    assume_d2c_host_pattern_stable_during_start: assume property (
        p_pattern_stable_during_start
    );

    assume_d2c_host_pattern_has_valid: assume property (p_pattern_has_valid);

    assert_d2c_host_done_only_during_test: assert property (
        p_done_only_during_test
    );
    if (HAS_RESULTS) begin : g_res
      assert_d2c_host_results_only_during_test: assert property (
          p_results_only_during_test
      );

      assert_d2c_host_done_with_or_after_results: assert property (
          p_done_with_or_after_results
      );
    end
  end

endmodule

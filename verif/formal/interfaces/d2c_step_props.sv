// How often an engine reports results. MBTrainSM passes each rise to the
// Trainer as one result, so a point test or an Rx eye sweep reports results
// once per test, and a Tx eye sweep once per step, waiting for the Trainer's
// Repeat before the next step. The responder to the remote's Rx eye sweep also
// reports per step. d2c_engines asserts this, and link_training_sm and mbtrain
// assume it.

module d2c_step_props #(
  parameter bit ENGINE_IS_DUT = 1'b1,

  // Tx eye sweep, whose steps follow the Trainer's decisions
  parameter bit HAS_DECISION = 1'b0,

  // For a responder. Its host holds start over a whole substate, so only a
  // start outside a test begins a new one.
  parameter bit IS_RESPONDER = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic done,
  input logic results_valid,

  // Trainer's decision, a Repeat or a Finish, for a Tx eye sweep
  input logic sweep_decision_accepted,
  input logic sweep_decision_is_finish
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Test runs from the cycle after its start up to its done. results_given
  // marks results since the test or the step began.
  logic results_valid_q, test_active, results_given;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      results_valid_q <= 1'b0;
      test_active <= 1'b0;
      results_given <= 1'b0;
    end else begin
      results_valid_q <= results_valid;
      if (test_active && done) test_active <= 1'b0;
      else if (start) test_active <= 1'b1;
      if (start && (!IS_RESPONDER || !test_active) ||
          sweep_decision_accepted && !sweep_decision_is_finish) begin
        results_given <= 1'b0;
      end else if (results_valid && !results_valid_q) results_given <= 1'b1;
    end
  end

  // Results and done appear only in a test, and results_valid rises once per
  // test or step
  property p_results_once_per_step;
    (results_valid || done |->
        test_active) and (results_valid && !results_valid_q |-> !results_given);
  endproperty

  // Finish was accepted in this test. The host may hold start until the test
  // ends.
  logic finish_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) finish_seen <= 1'b0;
    else if (sweep_decision_accepted && sweep_decision_is_finish) begin
      finish_seen <= 1'b1;
    end else if (start && !test_active) finish_seen <= 1'b0;
  end

  // Decision is accepted only while the step's results are valid, and the
  // test ends only after a Finish
  property p_decision_only_with_results;
    (sweep_decision_accepted |-> results_valid) and (done |-> finish_seen);
  endproperty

  if (ENGINE_IS_DUT) begin : g_engine
    assert_d2c_step_results_once_per_step: assert property (
        p_results_once_per_step
    );
    if (HAS_DECISION) begin : g_dec
      assert_d2c_step_decision_only_with_results: assert property (
          p_decision_only_with_results
      );

      // Step after a Repeat reports its results
      cover_d2c_step_results_after_repeat: cover property (
          sweep_decision_accepted && !sweep_decision_is_finish
              ##[1:$] results_valid && !results_valid_q
      );
    end
  end else begin : g_host
    assume_d2c_step_results_once_per_step: assume property (
        p_results_once_per_step
    );
    if (HAS_DECISION) begin : g_dec
      assume_d2c_step_decision_only_with_results: assume property (
          p_decision_only_with_results
      );
    end
  end

endmodule

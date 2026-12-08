// How often an engine gives results. MBTrainSM passes each rise to the Trainer
// as one result, so a point test or an Rx eye sweep gives results once per
// test, and a Tx eye sweep once per step, waiting for the Trainer's Repeat
// before the next one. The responder to the remote's Rx eye sweep also reports
// per step. d2c_engines asserts this, and link_training_sm and mbtrain assume
// it.

module D2CStep_props #(
  parameter bit ENGINE_IS_DUT = 1'b1,
  // A Tx eye sweep, whose steps follow the Trainer's decisions
  parameter bit HAS_DECISION = 1'b0,
  // A responder. Its host holds start over a whole substate, so a test begins
  // only at a start outside one.
  parameter bit RESPONDER = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic done,
  input logic res_valid,
  // The Trainer's decision, a Repeat or a Finish, for a Tx eye sweep
  input logic dec_fire,
  input logic dec_finish
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // A test runs from the cycle after its start up to its done. given marks
  // results since the test or the step began.
  logic res_q, busy, given;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      res_q <= 1'b0;
      busy <= 1'b0;
      given <= 1'b0;
    end else begin
      res_q <= res_valid;
      if (busy && done) busy <= 1'b0;
      else if (start) busy <= 1'b1;
      if (start && (!RESPONDER || !busy) || dec_fire && !dec_finish)
        given <= 1'b0;
      else if (res_valid && !res_q) given <= 1'b1;
    end

  // Results and done show only in a test, and results rise once per test or
  // step
  property p_res_once;
    (res_valid || done |-> busy) and (res_valid && !res_q |-> !given);
  endproperty
  // A Finish taken in this test. The host may hold start until the test ends.
  logic finished;
  always_ff @(posedge clk or posedge rst)
    if (rst) finished <= 1'b0;
    else if (dec_fire && dec_finish) finished <= 1'b1;
    else if (start && !busy) finished <= 1'b0;

  // A decision is taken only while the step's results stand, and the test
  // ends only after a Finish
  property p_dec_with_res;
    (dec_fire |-> res_valid) and (done |-> finished);
  endproperty

  if (ENGINE_IS_DUT) begin : g_engine
    assert_dstep_res_once: assert property (p_res_once);
    if (HAS_DECISION) begin : g_dec
      assert_dstep_dec_with_res: assert property (p_dec_with_res);
      // A step after a repeat gives its results
      cover_dstep_next: cover property (
        dec_fire && !dec_finish ##[1:$] res_valid && !res_q);
    end
  end else begin : g_host
    assume_dstep_res_once: assume property (p_res_once);
    if (HAS_DECISION) begin : g_dec
      assume_dstep_dec_with_res: assume property (p_dec_with_res);
    end
  end

endmodule

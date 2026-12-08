// The four-phase req/ack handshake RDI and FDI use for wake and clocks. The
// side under test gets its rules as asserts, and the other side's as assumes.

module ReqAckHandshake_props #(
  parameter bit REQUESTER_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic req,
  input logic ack
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Every signal comes out of reset driven to 0
  logic in_reset;
  always_ff @(posedge clk) in_reset <= rst;

  if (REQUESTER_IS_DUT) begin : g_dut_req
    assert_hs_req_reset: assert property (disable iff (1'b0)
      in_reset && !rst |-> !req);
    assume_hs_ack_reset: assume property (disable iff (1'b0)
      in_reset && !rst |-> !ack);

    // A full handshake, so the request stays up until it is acknowledged
    assert_hs_req_held: assert property (req && !ack |=> req);
    // A new request waits for the last acknowledge to drop
    assert_hs_req_after_ack: assert property (!req && ack |=> !req);

    // The acknowledge rises at least one cycle after the request
    assume_hs_ack_bubble: assume property (
      $rose(ack) |-> $past(req) && $past(req, 2));
    // The acknowledge drops only after the request has
    assume_hs_ack_held: assume property (ack && req |=> ack);
    // Every implementation answers, and lets go once the request drops
    assume_hs_ack_live: assume property (req |-> s_eventually ack);
    assume_hs_ack_release: assume property (!req |-> s_eventually !ack);
  end else begin : g_dut_resp
    assume_hs_req_reset: assume property (disable iff (1'b0)
      in_reset && !rst |-> !req);
    assert_hs_ack_reset: assert property (disable iff (1'b0)
      in_reset && !rst |-> !ack);

    assume_hs_req_held: assume property (req && !ack |=> req);
    assume_hs_req_after_ack: assume property (!req && ack |=> !req);

    assert_hs_ack_bubble: assert property (
      $rose(ack) |-> $past(req) && $past(req, 2));
    assert_hs_ack_held: assert property (ack && req |=> ack);
    assert_hs_ack_live: assert property (req |-> s_eventually ack);
    assert_hs_ack_release: assert property (!req |-> s_eventually !ack);
  end

  // A whole handshake, and one that holds for a while once acknowledged
  cover_hs_done: cover property ($fell(ack));
  cover_hs_hold: cover property (req && ack ##1 req && ack ##1 req && ack);
  // A new request soon after the last acknowledge drops
  cover_hs_back_to_back: cover property ($fell(ack) ##[1:2] req);

endmodule

// What a ReqAckRequester promises its caller
module ReqAckRequester_props #(
  parameter int TIMEOUT = 0
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic release_req,
  input logic done,
  input logic idle,
  input logic timed_out,
  input logic req,
  input logic ack
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // The request rises only when asked for, and drops only when released
  assert_hsq_rise: assert property ($rose(req) |-> $past(start));
  assert_hsq_fall: assert property (
    $fell(req) |-> $past(release_req || !start));
  // Done is the acknowledged request, from the cycle after the acknowledge
  assert_hsq_done: assert property (done == (req && $past(req && ack)));
  // Idle is the handshake fully back down
  assert_hsq_idle: assert property (idle |-> !req && !ack);
  assert_hsq_idle_back: assert property (
    !req && !ack && $past(!req && !ack) |-> idle);
  // A request asked for and not released completes
  assert_hsq_done_live: assert property (
    start && !release_req |-> s_eventually (done || release_req || !start));

  cover_hsq_done: cover property (done);
  cover_hsq_released: cover property ($fell(req) && start && release_req);
  cover_hsq_withdrawn: cover property ($fell(req) && !start);

  if (TIMEOUT > 0) begin : g_timeout
    // Cycles in a row the other side has owed an edge, up to the previous
    // one
    int unsigned owed;
    always_ff @(posedge clk or posedge rst)
      if (rst) owed <= 0;
      else if (req == ack) owed <= 0;
      else if (owed < TIMEOUT) owed <= owed + 1;

    // A timeout is reported only after TIMEOUT - 1 cycles owed, and then
    // always. It never drops the request, which assert_hsq_fall covers.
    assert_hsq_timeout_only: assert property (
      timed_out |-> owed >= TIMEOUT - 1);
    assert_hsq_timeout_due: assert property (
      req != ack && owed >= TIMEOUT - 1 |-> timed_out);
    cover_hsq_timeout_req: cover property (timed_out && req);
    cover_hsq_timeout_release: cover property (timed_out && !req);
  end else begin : g_no_timeout
    assert_hsq_no_timeout: assert property (!timed_out);
  end

endmodule

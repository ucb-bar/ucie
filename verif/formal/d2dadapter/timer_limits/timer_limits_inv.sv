// Timer of the Adapter can run for as long as nothing ends the wait, for
// instance with the timeout set to 0, which means never. It then has to stop at
// its largest value. If it wrapped to 0, it would measure an old wait as a new
// one.
//
// No run from reset is long enough to reach this, so the proof starts from any
// state. Only this file uses names from inside the design, all of them in its
// binds.

module timer_limits_inv #(
  parameter int WIDTH = 1
) (
  input logic clk,
  input logic rst,

  // Wait continues, and nothing restarts the timer
  input logic is_counting,
  input logic [WIDTH-1:0] count
);

  localparam logic [WIDTH-1:0] LARGEST = '1;

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  assert_timer_limits_inv_stays_at_limit: assert property (
      is_counting && count == LARGEST |=> count == LARGEST
  );

  assert_timer_limits_inv_reaches_limit: assert property (
      is_counting && count == LARGEST - 1'b1 |=> count == LARGEST
  );

endmodule

bind StallRequester timer_limits_inv #(
  .WIDTH($bits(io_ctrl_timedOut_cycles))
) u_stall_limit_inv (
  .clk(clock), .rst(reset),
  .is_counting(handshakeOutstanding), .count(io_ctrl_timedOut_cycles));

bind AdapterInitSM timer_limits_inv #(
  .WIDTH($bits(paramTimer))
) u_exchange_limit_inv (
  .clk(clock), .rst(reset),
  .is_counting(paramWaiting), .count(paramTimer));

bind AdapterLSMRequester timer_limits_inv #(
  .WIDTH($bits(requestTimer))
) u_request_limit_inv (
  .clk(clock), .rst(reset),
  .is_counting(requestWaiting), .count(requestTimer));

bind AdapterLSM timer_limits_inv #(
  .WIDTH($bits(rspHoldExpired_cycles))
) u_response_hold_limit_inv (
  .clk(clock), .rst(reset),
  .is_counting(rspHold), .count(rspHoldExpired_cycles));

bind AdapterLSM timer_limits_inv #(
  .WIDTH($bits(peerActiveTimer))
) u_remote_active_limit_inv (
  .clk(clock), .rst(reset),
  .is_counting(peerActiveWaiting), .count(peerActiveTimer));

// While the mailbox waits for an answer the timer runs once the request has
// left. Before that it runs for as long as the request can't be sent.
bind SidebandMailboxController timer_limits_inv #(
  .WIDTH($bits(timeoutCounter))
) u_mailbox_limit_inv (
  .clk(clock), .rst(reset),
  .is_counting(!accessEnds && !timeoutExpired &&
    (awaitsAnswer ?
      requestIsOut && !terminalCompletion && !stallCompletion &&
        !(requestLeft_valid && requestLeft_bits == requestTag) :
      offerStalled)),
  .count(timeoutCounter));

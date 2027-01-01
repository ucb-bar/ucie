// Pins between one die's controller and its PHY for the rate of the Lanes
// and for the switch of the receive clock. The interface observes them, and
// drives the agent's values in place of the PHY.
`timescale 1ps/100fs
interface phy_port_if (
  input logic       clock,
  input logic       reset,
  input logic [3:0] rate,
  input logic       rate_req,
  input logic       rate_ack,
  input logic       lock,
  input logic       switch_req,
  input logic       switch_ack,

  // Same pins as driven by the design's PHY
  input logic [3:0] own_rate,
  input logic       own_lock,
  input logic       own_switch_ack,

  // Receive clock that the clock block has selected, and whether it is
  // running
  input logic       own_clk_chosen,
  input logic       own_clk_on
);
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  // Time of the controller's last reset
  realtime reset_start;
  always @(posedge reset) reset_start = $realtime;

  // Last rate requested from the PHY, or 4 GT/s, the rate after reset
  logic [3:0] asked_rate = '0;
  always @(posedge clock) if (rate_req === 1'b1) asked_rate <= rate;

  // Switch of the receiver is complete once the new clock runs. The design's
  // PHY reports this several words later, which isn't required of other PHYs.
  logic       switch_done = 1'b0;
  always @(own_clk_chosen or own_clk_on)
    if (own_clk_on === 1'b1) switch_done = own_clk_chosen;

  bit   answering;
  logic ack      = 1'b0;
  logic switched = 1'b0;

  // PHY keeps its old rate from the request until it changes to the new one
  bit         keep_old;
  logic [3:0] old_rate;
  logic       old_lock;
  bit         show_lock = 1'b1;

  // Time at which the receiver last returned to the remote's clock, and the
  // PHY's delays of the last two answers
  realtime asked_over;
  realtime asked_back;
  realtime switched_back;
  realtime over_after;
  realtime back_after;
  always @(posedge switch_req) asked_over = $realtime;
  always @(negedge switch_req) asked_back = $realtime;
  always @(posedge switch_ack) over_after = $realtime - asked_over;
  always @(negedge switch_ack) begin
    switched_back = $realtime;
    back_after    = switched_back - asked_back;
  end

  // State required of the PHY when a training starts
  wire     at_slowest = own_rate === '0 && !keep_old && lock === 1'b1;
  realtime slowest_since;
  always @(posedge at_slowest) slowest_since = $realtime;

  clocking cb @(posedge clock);
    default input #1step output #0;
    input  rate, rate_req, rate_ack, lock, switch_req, switch_done, reset;
    output ack, switched;
  endclocking

  always @(own_rate) if (!keep_old) old_rate = own_rate;
  always @(posedge clock) if (!rate_req) old_lock <= lock;

  // No delay, as the design's PHY follows the rate within a few cycles
  always @(posedge rate_req) if (answering) keep_old = 1'b1;

  // PHY that changes only by a request keeps its rate without one
  bit         by_request;
  always @(rate)
    if (answering && by_request && !rate_req) keep_old = rate !== asked_rate;

  // PHY may take any time from request to answer, so the rate must not
  // change
  rate_holds: assert property (
    @(posedge clock) disable iff (reset !== 1'b0)
    rate_req || rate_ack |=> $stable(rate))
    else `uvm_error("rate_stable_during_handshake", $sformatf(
      "expected the rate to hold until the answer ends, it changed to %0d",
      $sampled(rate)))

  request_holds: assert property (
    @(posedge clock) disable iff (reset !== 1'b0)
    rate_req && !rate_ack |=> rate_req)
    else `uvm_error("rate_req_held_until_answer",
      "expected the request to wait for its answer")

  request_with_rate: assert property (
    @(posedge clock) disable iff (reset !== 1'b0)
    !$stable(rate) |-> $rose(rate_req))
    else `uvm_error("rate_req_missing", $sformatf(
      "expected a request with the new rate %0d, actual none", $sampled(rate)))

  // PHY isn't reset with the controller, so the rate has to be requested
  // again after a reset, once the answer to an older request has ended
  localparam int ASK_CYCLES = 8;
  bit has_to_ask;
  int ask_cycles;
  logic old_reset;
  always @(posedge clock) begin
    old_reset <= reset;
    if (reset !== 1'b0 || rate_req === 1'b1) has_to_ask <= 0;
    else if (old_reset === 1'b1) has_to_ask <= rate != asked_rate;
    if (!has_to_ask || rate_ack === 1'b1) ask_cycles <= 0;
    else ask_cycles <= ask_cycles + 1;
  end
  asked_for_rate: assert property (
    @(posedge clock) disable iff (reset !== 1'b0)
    ask_cycles != ASK_CYCLES)
    else `uvm_error("rate_req_after_reset", $sformatf(
      "expected a request after the reset, the last requested rate was %0d",
      asked_rate))

  // Answer that is still high would also count for the next request. A PHY
  // may answer in the same cycle as the request, so the cycle before it is
  // checked.
  request_after_answer: assert property (
    @(posedge clock) disable iff (reset !== 1'b0)
    $rose(rate_req) |-> !$past(rate_ack))
    else `uvm_error("rate_req_after_answer_is_gone",
                    "expected no request before the last answer has ended")

  // If the request were withdrawn early, the PHY could switch when no block
  // waits for it any more
  switch_request_holds: assert property (
    @(posedge clock) disable iff (reset !== 1'b0)
    switch_req && !switch_ack |=> switch_req)
    else `uvm_error("clock_switch_req_held",
      "expected the request for our own receive clock to wait for its answer")
endinterface

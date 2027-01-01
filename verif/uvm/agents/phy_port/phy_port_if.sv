// Pins between controller and PHY of one die for the rate of the Lanes and for
// the switch of the receive clock. The interface monitors the pins and holds
// the levels that the agent drives in place of the PHY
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

  // Levels of the actual PHY on the same pins
  input logic [3:0] local_rate,
  input logic       local_lock,
  input logic       local_switch_ack,

  // Receive clock that the clock block selected, and whether that clock
  // runs
  input logic       local_clk_chosen,
  input logic       local_clk_on
);
  import uvm_pkg::*;
  `include "uvm_macros.svh"

  // Start of the controller's last reset
  realtime reset_start;
  always @(posedge reset) reset_start = $realtime;

  // Last requested rate, or 4 GT/s after power-up
  logic [3:0] rate_requested_by_remote = '0;
  always @(posedge clock) if (rate_req === 1'b1) rate_requested_by_remote <= rate;

  // Receiver has finished a switch once the new clock runs. The actual PHY
  // reports this several words later, but another PHY may report it earlier
  logic       switch_done = 1'b0;
  always @(local_clk_chosen or local_clk_on)
    if (local_clk_on === 1'b1) switch_done = local_clk_chosen;

  bit         answering;
  logic       ack        = 1'b0;
  logic       switched   = 1'b0;

  // PHY stays at its old rate from the request until it takes the new one
  bit         keep_previous_lock;
  logic [3:0] stale_rate;
  logic       previous_lock;
  bit         show_lock  = 1'b1;

  // Time of the Receiver's last switch back to the remote's clock, and the
  // duration of the PHY's last two responses
  realtime request_end_time;
  realtime request_return_time;
  realtime switched_back;
  realtime above_threshold_after_start;
  realtime back_after;
  always @(posedge switch_req) request_end_time = $realtime;
  always @(negedge switch_req) request_return_time = $realtime;
  always @(posedge switch_ack) above_threshold_after_start = $realtime - request_end_time;
  always @(negedge switch_ack) begin
    switched_back = $realtime;
    back_after    = switched_back - request_return_time;
  end

  // Condition of the PHY for the start of a training
  wire     at_slowest = local_rate === '0 && !keep_previous_lock && lock === 1'b1;
  realtime slowest_since;
  always @(posedge at_slowest) slowest_since = $realtime;

  clocking cb @(posedge clock);
    default input #1step output #0;
    input  rate, rate_req, rate_ack, lock, switch_req, switch_done, reset;
    output ack, switched;
  endclocking

  always @(local_rate) if (!keep_previous_lock) stale_rate = local_rate;
  always @(posedge clock) if (!rate_req) previous_lock <= lock;

  // Zero delay, because the actual PHY follows the rate within a few cycles
  always @(posedge rate_req) if (answering) keep_previous_lock = 1'b1;

  // PHY that needs a request keeps its old rate if the rate changes without
  // one
  bit         by_request;
  always @(rate)
    if (answering && by_request && !rate_req) keep_previous_lock =
        rate !== rate_requested_by_remote;

  // PHY may take any time from request to response, so the rate must be
  // stable
  property rate_holds;
    @(posedge clock) disable iff (reset !== 1'b0)
    rate_req || rate_ack |=> $stable(rate);
  endproperty
  assert property (rate_holds)
    else `uvm_error("rate_changed", $sformatf(
      "expected the rate to hold until the response has ended, actual rate %0d",
      $sampled(rate)))

  property request_holds;
    @(posedge clock) disable iff (reset !== 1'b0)
    rate_req && !rate_ack |=> rate_req;
  endproperty
  assert property (request_holds)
    else `uvm_error("rate_req_change", "expected the request to wait for its answer")

  property request_with_rate;
    @(posedge clock) disable iff (reset !== 1'b0)
    !$stable(rate) |-> $rose(rate_req);
  endproperty
  assert property (request_with_rate)
    else `uvm_error("rate_req_change", $sformatf(
      "expected a request with the new rate %0d, got none", $sampled(rate)))

  // PHY isn't reset with the controller, so a new request is required after
  // the reset once the response to an older request is cleared
  localparam int ASK_CYCLES = 8;
  bit has_to_send_request;
  int request_hold_cycles;
  logic stale_reset;
  always @(posedge clock) begin
    stale_reset <= reset;
    if (reset !== 1'b0 || rate_req === 1'b1) has_to_send_request <= 0;
    else if (stale_reset === 1'b1) has_to_send_request <= rate != rate_requested_by_remote;
    if (!has_to_send_request || rate_ack === 1'b1) request_hold_cycles <= 0;
    else request_hold_cycles <= request_hold_cycles + 1;
  end
  property rate_request_pending;
    @(posedge clock) disable iff (reset !== 1'b0)
    request_hold_cycles != ASK_CYCLES;
  endproperty
  assert property (rate_request_pending)
    else `uvm_error("rate_req_change", $sformatf(
      "expected a request after the reset, last requested rate %0d",
      rate_requested_by_remote))

  // Response that is still asserted would count for the next request too. A
  // PHY may respond in the cycle of the request, so the previous cycle counts
  property request_after_answer;
    @(posedge clock) disable iff (reset !== 1'b0)
    $rose(rate_req) |-> !$past(rate_ack);
  endproperty
  assert property (request_after_answer)
    else `uvm_error("rate_req_change",
                    "expected no request before the last response has ended")

  // If the controller withdrew its request early, the PHY could switch while
  // the controller no longer waits for it
  property switch_request_holds;
    @(posedge clock) disable iff (reset !== 1'b0)
    switch_req && !switch_ack |=> switch_req;
  endproperty
  assert property (switch_request_holds)
    else `uvm_error("switch_req_change",
      "expected the request for the design's receive clock to wait for its response")
endinterface

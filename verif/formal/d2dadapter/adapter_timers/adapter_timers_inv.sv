// Ties the counters inside the three blocks to those of the checker. None of
// these is a rule of the spec, and each is proven on its own. Only this file
// uses internal names of the design, all through its bind.

module adapter_timers_inv #(
  parameter int RETRY_WAIT_CYCLES = 0,
  parameter int PMNAK_WAIT_CYCLES = 0,
  parameter int LINKERROR_CYCLES = 0,
  parameter int WIDTH = 1
) (
  input logic clk,
  input logic rst,

  // Signals of the checker
  input logic power_open,
  input logic power_left,
  input logic power_is_l2,
  input logic retry_waits,
  input logic [WIDTH-1:0] nak_age,
  input logic answer_owed,
  input logic [WIDTH-1:0] active_time,
  input logic [WIDTH-1:0] stayed,
  input logic [1:0] queued,
  input logic pmnak_queued,
  input logic in_error,

  // Signals of the design
  input logic is_open,
  input logic has_left,
  input logic is_l2,
  input logic [1:0] is_queued,
  input logic retry_held,
  input logic [WIDTH-1:0] retry_left,
  input logic is_pending,
  input logic is_nak_queued,
  input logic is_nak_due,
  input logic [WIDTH-1:0] floor_left,
  input logic [WIDTH-1:0] error_count
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  assert_adapter_timers_inv_request: assert property (
      {is_open, has_left} == {power_open, power_left} &&
        (!is_open || is_l2 == power_is_l2) && (is_open || !has_left)
  );

  assert_adapter_timers_inv_request_queued: assert property (
      is_queued == queued
  );

  // Design releases the request one clock after the end of the wait
  assert_adapter_timers_inv_retry_left: assert property (
      retry_waits ?
        retry_held && retry_left == WIDTH'(RETRY_WAIT_CYCLES) - nak_age &&
          nak_age inside {[1:RETRY_WAIT_CYCLES-1]} :
        retry_left == '0 && nak_age == '0
  );

  assert_adapter_timers_inv_answer: assert property (
      is_pending == answer_owed && is_nak_queued == pmnak_queued
  );

  assert_adapter_timers_inv_floor_left: assert property (
      answer_owed |->
        active_time <= WIDTH'(PMNAK_WAIT_CYCLES) &&
        is_nak_due == (active_time == WIDTH'(PMNAK_WAIT_CYCLES)) &&
        floor_left == (is_nak_due ? '0 :
                       WIDTH'(PMNAK_WAIT_CYCLES - 1) - active_time)
  );

  // Count of the design stops one short, as it is compared within the clock
  assert_adapter_timers_inv_error_count: assert property (
      in_error |-> stayed <= WIDTH'(LINKERROR_CYCLES) &&
        error_count == (stayed == WIDTH'(LINKERROR_CYCLES) ?
                        WIDTH'(LINKERROR_CYCLES - 1) : stayed)
  );

endmodule

bind AdapterTimersView adapter_timers_fv u_fv (.*);
bind AdapterTimersView adapter_timers_inv #(
  .RETRY_WAIT_CYCLES(u_fv.RETRY_WAIT_CYCLES),
      .PMNAK_WAIT_CYCLES(u_fv.PMNAK_WAIT_CYCLES),
  .LINKERROR_CYCLES(u_fv.LINKERROR_CYCLES), .WIDTH(u_fv.WIDTH)
) u_inv (
  .clk, .rst, .power_open(u_fv.power_open), .power_left(u_fv.power_left),
  .power_is_l2(u_fv.power_is_l2), .retry_waits(u_fv.retry_waits),
  .nak_age(u_fv.nak_age), .answer_owed(u_fv.answer_owed),
  .active_time(u_fv.active_time), .stayed(u_fv.stayed),
  .queued(u_fv.queued), .pmnak_queued(u_fv.pmnak_queued),
  .in_error(u_fv.in_error),
  .is_open(requester.sentReqPm), .has_left(requester.leftReqPm),
  .is_l2(requester.sentReqL2),

  // Waiting messages, in the order of the design
  .is_queued({requester.waiting_4, requester.waiting_3}),
  .retry_held(requester.retryHeld),
  .retry_left(requester.retryLeft),
  .is_pending(responder.pmReqPending),
  .is_nak_queued(responder.waiting_5),
  .is_nak_due(responder.pmNakDue),
  .floor_left(responder.pmFloorLeft),
  .error_count(state.linkErrorCount));

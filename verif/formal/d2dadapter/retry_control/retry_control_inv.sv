// Proof helpers that relate the timers and the Link start to those of the
// checker

module retry_control_inv (
  input logic clk,
  input logic rst,
  input logic io_halt,
  input logic start_over,
  input logic [23:0] halted,
  input logic [23:0] silent_in_active
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  assert_retry_control_inv_pending_reset_tracked: assert property (
      RetryControlView.dut.owed == start_over
  );

  assert_retry_control_inv_timer_matches_halt_time: assert property (
      io_halt && !RetryControlView.dut.drained |->
      RetryControlView.dut.timer == halted
  );

  assert_retry_control_inv_timer_zero_without_halt: assert property (
      ##1 !$past(io_halt) |-> RetryControlView.dut.timer == 0 &&
      !RetryControlView.dut.drained && !RetryControlView.dut.over
  );

  assert_retry_control_inv_drain_end_held: assert property (
      RetryControlView.dut.over |-> RetryControlView.dut.drained
  );

  assert_retry_control_inv_silent: assert property (
      RetryControlView.dut.io_ackTimeout_cycles == silent_in_active
  );

endmodule

bind RetryControlView retry_control_inv u_inv (
  .clk, .rst, .io_halt, .start_over(u_fv.start_over), .halted(u_fv.halted),
  .silent_in_active(u_fv.silent_in_active));

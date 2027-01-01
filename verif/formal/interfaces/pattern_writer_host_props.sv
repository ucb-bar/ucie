// Guarantees of the pattern writer crossing's host to its requesters. The
// host's target asserts them and each requester's target assumes them.
//
// Writer is not reset with the LTSM. RESET ends a run in flight, which then
// never completes, and after any run the host may stay busy for a while to
// clear what the last one left. A requester that is reset with the LTSM ties
// ltsm_in_reset low, and can't rely on a ready host before it has seen one.

module pattern_writer_host_props #(
  parameter bit HOST_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic ltsm_in_reset,
  input logic req_valid,
  input logic req_ready,
  input logic complete
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Request is open from when it is accepted until its complete or RESET
  logic req_pending, run_ending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) req_pending <= 1'b0;
    else if (ltsm_in_reset) req_pending <= 1'b0;
    else if (req_valid && req_ready) req_pending <= 1'b1;
    else if (complete) req_pending <= 1'b0;
  end

  // Host is still clearing a run from before RESET, at most once for each
  // run
  logic run_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) run_seen <= 1'b0;
    else if (req_valid && req_ready) run_seen <= 1'b1;
    else if (run_ending && req_ready) run_seen <= 1'b0;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) run_ending <= !HOST_IS_DUT;
    else if (run_ending && req_ready) run_ending <= 1'b0;
    else if (ltsm_in_reset && run_seen) run_ending <= 1'b1;
  end

  // One pattern at a time
  property p_ready_only_when_idle;
    req_ready |-> !req_pending;
  endproperty

  // Idle host takes any request
  property p_ready_when_idle;
    !req_pending && !run_ending |-> req_ready;
  endproperty

  // Host ending a run becomes ready again
  property p_ready_eventually;
    !req_pending |-> s_eventually req_ready;
  endproperty

  // complete arrives only for the open request, never for one that RESET ended
  property p_complete_only_for_pending_req;
    complete |-> req_pending;
  endproperty

  if (HOST_IS_DUT) begin : g_host
    assert_pattern_writer_host_ready_only_when_idle: assert property (
        p_ready_only_when_idle
    );

    assert_pattern_writer_host_ready_when_idle: assert property (
        p_ready_when_idle
    );

    assert_pattern_writer_host_ready_eventually: assert property (
        p_ready_eventually
    );

    assert_pattern_writer_host_complete_only_for_pending_req: assert property (
        p_complete_only_for_pending_req
    );
  end else begin : g_requester
    assume_pattern_writer_host_ready_only_when_idle: assume property (
        p_ready_only_when_idle
    );

    assume_pattern_writer_host_ready_when_idle: assume property (
        p_ready_when_idle
    );

    assume_pattern_writer_host_ready_eventually: assume property (
        p_ready_eventually
    );

    assume_pattern_writer_host_complete_only_for_pending_req: assume property (
        p_complete_only_for_pending_req
    );
  end

endmodule

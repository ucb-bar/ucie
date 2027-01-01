// Guarantees of the pattern writer to the module that starts it. pattern_writer
// asserts them and the writer crossing assumes them. `acceptable` means that
// the request can run with the current burst settings, which the crossing
// cannot see as they come from registers.

module pattern_writer_engine_props #(
  parameter bit ENGINE_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic ready,
  input logic complete,
  input logic stop,
  input logic acceptable
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Busy from an accepted start until its complete, or until it is stopped
  logic pattern_active;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) pattern_active <= 1'b0;
    else if (stop) pattern_active <= 1'b0;
    else if (start && ready) pattern_active <= 1'b1;
    else if (complete) pattern_active <= 1'b0;
  end

  // One pattern at a time
  property p_ready_only_when_idle;
    ready |-> !pattern_active;
  endproperty

  // Idle writer takes any request it can run
  property p_idle_writer_accepts_legal_req;
    start && !pattern_active && acceptable |-> ready;
  endproperty

  // Request that it cannot run is rejected, such as a partial burst
  property p_illegal_req_not_accepted;
    start && !acceptable |-> !ready;
  endproperty

  // Nothing is started during a stop, which the crossing guarantees to the
  // writer
  property p_no_start_during_stop;
    stop |-> !start;
  endproperty

  // complete arrives only for a running pattern
  property p_complete_only_while_busy;
    complete |-> pattern_active;
  endproperty

  if (ENGINE_IS_DUT) begin : g_engine
    assert_pattern_writer_engine_ready_only_when_idle: assert property (
        p_ready_only_when_idle
    );

    assert_pattern_writer_engine_idle_writer_accepts_legal_req: assert property
        (
            p_idle_writer_accepts_legal_req
        );

    assert_pattern_writer_engine_illegal_req_not_accepted: assert property (
        p_illegal_req_not_accepted
    );

    assert_pattern_writer_engine_complete_only_while_busy: assert property (
        p_complete_only_while_busy
    );

    assume_pattern_writer_engine_no_start_during_stop: assume property (
        p_no_start_during_stop
    );
  end else begin : g_user
    assume_pattern_writer_engine_ready_only_when_idle: assume property (
        p_ready_only_when_idle
    );

    assume_pattern_writer_engine_idle_writer_accepts_legal_req: assume property
        (
            p_idle_writer_accepts_legal_req
        );

    assume_pattern_writer_engine_illegal_req_not_accepted: assume property (
        p_illegal_req_not_accepted
    );

    assume_pattern_writer_engine_complete_only_while_busy: assume property (
        p_complete_only_while_busy
    );

    assert_pattern_writer_engine_no_start_during_stop: assert property (
        p_no_start_during_stop
    );
  end

endmodule

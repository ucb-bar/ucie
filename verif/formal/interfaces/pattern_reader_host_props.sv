// Guarantees of the pattern reader crossing's host to its requesters. The
// target of the host asserts them and the target of each requester assumes
// them.

module pattern_reader_host_props #(
  parameter bit HOST_IS_DUT = 1'b1,
  parameter int N_LANES = 16
) (
  input logic clk,
  input logic rst,
  input logic ltsm_in_reset,
  input logic req_valid,
  input logic req_ready,
  input logic done,
  input logic resp_valid,
  input logic resp_ready,
  input logic [N_LANES-1:0] resp_lanes,
  input logic resp_aggregate,
  input logic resp_valid_lane,
  input logic verdict_final
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Window as the requester sees it. A request opens it once the host is
  // ready, and the host is ready only when the reader will receive the first
  // word that the remote sends. A request may be dropped before that. A read,
  // an LTSM reset, or a drop of done after it was raised closes the window.
  logic req_accepted, window_open, done_seen;
  assign req_accepted = req_valid && req_ready;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      window_open <= 1'b0;
      done_seen <= 1'b0;
    end else if (req_accepted && !ltsm_in_reset) begin
      window_open <= 1'b1;
      done_seen <= 1'b0;
    end else if (resp_valid && resp_ready || ltsm_in_reset ||
                 done_seen && !done) begin
      window_open <= 1'b0;
      done_seen <= 1'b0;
    end else if (window_open && done) begin
      done_seen <= 1'b1;
    end
  end

  // One window at a time
  property p_one_window_at_a_time;
    req_ready |-> !window_open;
  endproperty

  // Held request is eventually answered
  property p_ready_eventually;
    req_valid && !window_open |->
      s_eventually (req_ready || !req_valid || ltsm_in_reset);
  endproperty

  // Verdict is offered while done is held in an open window
  property p_resp_valid_with_done;
    resp_valid == (window_open && done);
  endproperty

  // Final flag of the last verdict is low when the next request is ready
  property p_final_flag_low_at_next_window;
    req_accepted |-> !verdict_final ##1 !verdict_final;
  endproperty

  // Final verdict, both flag and value, is stable until the next request is
  // raised
  property p_final_verdict_stable;
    verdict_final && !(req_valid && !window_open) |=>
      verdict_final && $stable(resp_lanes) && $stable(resp_aggregate) &&
      $stable(resp_valid_lane);
  endproperty

  if (HOST_IS_DUT) begin : g_host
    // Host guarantees a bound, which is stronger than an eventual answer
    logic [8:0] wait_cycles;
    always_ff @(posedge clk or posedge rst) begin
      if (rst) wait_cycles <= '0;
      else if (!req_valid || window_open || req_ready || ltsm_in_reset) begin
        wait_cycles <= '0;
      end else if (wait_cycles != '1) wait_cycles <= wait_cycles + 9'd1;
    end

    assert_pattern_reader_host_one_window_at_a_time: assert property (
        p_one_window_at_a_time
    );

    assert_pattern_reader_host_ready_eventually: assert property (
        wait_cycles != '1
    );

    assert_pattern_reader_host_resp_valid_with_done: assert property (
        p_resp_valid_with_done
    );

    assert_pattern_reader_host_final_flag_low_at_next_window: assert property (
        p_final_flag_low_at_next_window
    );

    assert_pattern_reader_host_final_verdict_stable: assert property (
        p_final_verdict_stable
    );
  end else begin : g_requester
    assume_pattern_reader_host_one_window_at_a_time: assume property (
        p_one_window_at_a_time
    );

    assume_pattern_reader_host_ready_eventually: assume property (
        p_ready_eventually
    );

    assume_pattern_reader_host_resp_valid_with_done: assume property (
        p_resp_valid_with_done
    );

    assume_pattern_reader_host_final_flag_low_at_next_window: assume property (
        p_final_flag_low_at_next_window
    );

    assume_pattern_reader_host_final_verdict_stable: assume property (
        p_final_verdict_stable
    );
  end

endmodule

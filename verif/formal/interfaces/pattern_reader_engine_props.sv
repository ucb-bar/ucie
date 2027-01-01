// Pattern reader's handshake as seen by the module that starts it.
// pattern_reader asserts it and the reader crossing assumes it. When results
// may change is stated separately on each side, since the crossing must also
// allow for a late lane map change.

module pattern_reader_engine_props #(
  parameter bit ENGINE_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic start,
  input logic done,
  input logic resp_ready,
  input logic req_ready,
  input logic resp_valid,
  input logic verdict_final
);

  default disable iff (rst);

  // Start opens a window, even over one that is already open. done turns it
  // into a pending verdict, and a read clears that.
  logic window_open, verdict_pending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      window_open <= 1'b0;
      verdict_pending <= 1'b0;
    end else if (start) begin
      window_open <= 1'b1;
      verdict_pending <= 1'b0;
    end else if (window_open && done) begin
      window_open <= 1'b0;
      verdict_pending <= 1'b1;
    end else if (verdict_pending && resp_ready) begin
      verdict_pending <= 1'b0;
    end
  end

  // ready means that no window is open and no verdict is pending
  property p_ready_only_when_idle;
    req_ready == (!window_open && !verdict_pending);
  endproperty

  // Verdict is valid from done until it is read
  property p_resp_valid_until_read;
    resp_valid == verdict_pending;
  endproperty

  // verdict_final is high whenever no window is open
  property p_verdict_final_without_window;
    verdict_final == !window_open;
  endproperty

  if (ENGINE_IS_DUT) begin : g_engine
    assert_pattern_reader_engine_ready_only_when_idle: assert property (
        @(posedge clk) p_ready_only_when_idle
    );

    assert_pattern_reader_engine_resp_valid_until_read: assert property (
        @(posedge clk) p_resp_valid_until_read
    );

    assert_pattern_reader_engine_verdict_final_without_window: assert property (
        @(posedge clk) p_verdict_final_without_window
    );
  end else begin : g_user
    // Every term is a flop on this clock, so these hold on every step. If they
    // were checked only at the next edge, a trace could stop the clock on a
    // reader that never sampled its start.
    assume_pattern_reader_engine_ready_only_when_idle: assume property (
        p_ready_only_when_idle
    );

    assume_pattern_reader_engine_resp_valid_until_read: assume property (
        p_resp_valid_until_read
    );

    assume_pattern_reader_engine_verdict_final_without_window: assume property (
        p_verdict_final_without_window
    );
  end

endmodule

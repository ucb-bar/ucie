// What the pattern reader crossing's host promises its requesters. The host's
// target asserts it and each requester's target assumes it.

module PatternReaderHost_props #(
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
  input logic verdict_final
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // The window as the requester sees it. A request opens it. A read, an
  // LTSM reset, or done dropped after it was raised closes it.
  logic fire, armed, done_seen;
  assign fire = req_valid && req_ready;
  always_ff @(posedge clk or posedge rst)
    if (rst) begin
      armed <= 1'b0;
      done_seen <= 1'b0;
    end else if (fire) begin
      armed <= 1'b1;
      done_seen <= 1'b0;
    end else if (resp_valid && resp_ready || ltsm_in_reset ||
                 done_seen && !done) begin
      armed <= 1'b0;
      done_seen <= 1'b0;
    end else if (armed && done) begin
      done_seen <= 1'b1;
    end

  // One window at a time
  property p_ready;
    req_ready == !armed;
  endproperty
  // The verdict is offered while done is held in an open window
  property p_resp;
    resp_valid == (armed && done);
  endproperty
  // A request clears the last verdict's final flag
  property p_final_clear;
    fire |=> !verdict_final;
  endproperty
  // A final verdict holds, flag and verdict, until the next request
  property p_final_hold;
    verdict_final && !fire |=>
      verdict_final && $stable(resp_lanes) && $stable(resp_aggregate);
  endproperty

  if (HOST_IS_DUT) begin : g_host
    assert_prh_ready: assert property (p_ready);
    assert_prh_resp: assert property (p_resp);
    assert_prh_final_clear: assert property (p_final_clear);
    assert_prh_final_hold: assert property (p_final_hold);
  end else begin : g_requester
    assume_prh_ready: assume property (p_ready);
    assume_prh_resp: assume property (p_resp);
    assume_prh_final_clear: assume property (p_final_clear);
    assume_prh_final_hold: assume property (p_final_hold);
  end

endmodule

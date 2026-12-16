// What the pattern writer crossing's host promises its requesters. The host's
// target asserts it and each requester's target assumes it.

module PatternWriterHost_props #(
  parameter bit HOST_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic req_valid,
  input logic req_ready,
  input logic complete
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // A request is open from when it is taken until its complete
  logic open;
  always_ff @(posedge clk or posedge rst)
    if (rst) open <= 1'b0;
    else if (req_valid && req_ready) open <= 1'b1;
    else if (complete) open <= 1'b0;

  // One pattern at a time
  property p_ready;
    req_ready == !open;
  endproperty
  // complete only for the open request
  property p_complete;
    complete |-> open;
  endproperty

  if (HOST_IS_DUT) begin : g_host
    assert_pwh_ready: assert property (p_ready);
    assert_pwh_complete: assert property (p_complete);
  end else begin : g_requester
    assume_pwh_ready: assume property (p_ready);
    assume_pwh_complete: assume property (p_complete);
  end

endmodule

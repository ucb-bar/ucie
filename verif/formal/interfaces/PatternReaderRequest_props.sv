// The kinds of window a pattern reader client may ask for. Each client's target
// asserts it and pattern_reader assumes it. link_training_sm assumes it of its
// clients and asserts it on the LTSM's output.

module PatternReaderRequest_props #(
  parameter bit CLIENT_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic req_valid,
  input logic [1:0] req_type,
  input logic req_aggregate,
  input logic req_consecutive
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [1:0] T_CLK = 2'd0, T_LFSR = 2'd3;

  // Consecutive counts are per lane and never on LFSR data, and clock
  // repair always counts consecutive passes (MBINIT.REPAIRCLK)
  property p_kinds;
    req_valid |->
      (req_consecutive -> !req_aggregate && req_type != T_LFSR) &&
      (req_type == T_CLK -> req_consecutive);
  endproperty

  if (CLIENT_IS_DUT) begin : g_client
    assert_prq_kinds: assert property (p_kinds);
  end else begin : g_reader
    assume_prq_kinds: assume property (p_kinds);
  end

endmodule

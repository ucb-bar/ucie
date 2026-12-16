// A pattern writer client holds its claim from the request the writer takes
// until its complete, since the LTSM routes the writer only to the claiming
// client. mbinit and d2c_engines assert this for all five clients, and
// link_training_sm assumes it.

module PatternWriterClient_props #(
  parameter bit CLIENT_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic using_writer,
  input logic req_valid,
  input logic req_ready,
  input logic complete
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // From the request taken up to its complete
  logic armed;
  always_ff @(posedge clk or posedge rst)
    if (rst) armed <= 1'b0;
    else if (req_valid && req_ready) armed <= 1'b1;
    else if (complete) armed <= 1'b0;

  property p_hold;
    req_valid || armed |-> using_writer;
  endproperty

  if (CLIENT_IS_DUT) begin : g_client
    assert_pwc_hold: assert property (p_hold);
  end else begin : g_ltsm
    assume_pwc_hold: assume property (p_hold);
  end

endmodule

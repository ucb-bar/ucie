// A pattern reader client holds its claim from its request until it takes the
// response, since the LTSM routes the reader only to the claiming client.
// mbinit and d2c_engines assert this for all five clients, and link_training_sm
// assumes it.

module PatternReaderClient_props #(
  parameter bit CLIENT_IS_DUT = 1'b1
) (
  input logic clk,
  input logic rst,
  input logic using_reader,
  input logic req_valid,
  input logic req_ready,
  input logic resp_valid,
  input logic resp_ready
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // From the request taken up to the response taken
  logic armed;
  always_ff @(posedge clk or posedge rst)
    if (rst) armed <= 1'b0;
    else if (req_valid && req_ready) armed <= 1'b1;
    else if (resp_valid && resp_ready) armed <= 1'b0;

  property p_hold;
    req_valid || armed |-> using_reader;
  endproperty

  if (CLIENT_IS_DUT) begin : g_client
    assert_prc_hold: assert property (p_hold);
  end else begin : g_ltsm
    assume_prc_hold: assume property (p_hold);
  end

endmodule

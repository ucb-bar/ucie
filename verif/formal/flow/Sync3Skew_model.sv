// Models a metastable first flop in each synchronizer. formal.tcl frees that
// flop with stopat and sync3_skew.py binds one of these to it. Each bit then
// takes d from one edge ago, a clean capture, or two edges ago, a late one, so
// bits can land a cycle apart.

module Sync3Skew_model #(
  parameter int W = 1,
  parameter bit ASYNC = 1'b1,
  // The synchronizer's reset value
  parameter bit INIT = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic [W-1:0] d,
  input logic [W-1:0] q
);

  // Our own copies of d one and two edges ago, reset like the synchronizers
  logic [W-1:0] d1, d2;
  if (ASYNC) begin : g_async
    always_ff @(posedge clk or posedge rst)
      if (rst) begin
        d1 <= {W{INIT}};
        d2 <= {W{INIT}};
      end else begin
        d1 <= d;
        d2 <= d1;
      end
  end else begin : g_sync
    always_ff @(posedge clk)
      if (rst) begin
        d1 <= {W{INIT}};
        d2 <= {W{INIT}};
      end else begin
        d1 <= d;
        d2 <= d1;
      end
  end

  for (genvar i = 0; i < W; i++) begin : g_bit
    assume_skew_late_one: assume property (q[i] == d1[i] || q[i] == d2[i]);
  end

endmodule

// Models a metastable first flop in each synchronizer. formal.tcl frees that
// flop with stopat, and sync3_skew.py binds one instance of this model to it.
// Each bit then takes `d` from one edge ago, a clean capture, or from two edges
// ago, a late capture, so bits can arrive a cycle apart. If `d` is logic
// instead of a flop it can also be captured during a change. `glitch` marks an
// edge that may capture any value.

module sync3_skew_model #(
  parameter int W = 1,
  parameter bit ASYNC = 1'b1,

  // Synchronizer's reset value
  parameter bit INIT = 1'b0
) (
  input logic clk,
  input logic rst,
  input logic glitch,
  input logic [W-1:0] d,
  input logic [W-1:0] q
);

  // Copies of d one and two edges ago, reset like the synchronizers
  logic [W-1:0] d1, d2;
  logic g1;
  if (ASYNC) begin : g_async
    always_ff @(posedge clk or posedge rst) begin
      if (rst) begin
        d1 <= {W{INIT}};
        d2 <= {W{INIT}};
        g1 <= 1'b0;
      end else begin
        d1 <= d;
        d2 <= d1;
        g1 <= glitch;
      end
    end
  end else begin : g_sync
    always_ff @(posedge clk) begin
      if (rst) begin
        d1 <= {W{INIT}};
        d2 <= {W{INIT}};
        g1 <= 1'b0;
      end else begin
        d1 <= d;
        d2 <= d1;
        g1 <= glitch;
      end
    end
  end

  for (genvar i = 0; i < W; i++) begin : g_bit
    assume_skew_late_one: assume property (
        q[i] == d1[i] || q[i] == d2[i] || g1
    );
  end

endmodule

// mux16to1 is gray coded
module mux16to1 (
  input [15:0] Q,
  input [3:0] sel,
  output clk_divided
);
  wire [3:0] k = {sel[3], ^sel[3:2], ^sel[3:1], ^sel[3:0]};  // Gray to binary
  assign clk_divided = Q[k];
endmodule

module mux4to1 (
  input  [3:0] Q,
  input  [1:0] sel,
  output       clk_divided
);
  assign clk_divided = Q[sel];
endmodule

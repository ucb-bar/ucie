module mux2to1 (
  input  [1:0] Q,
  input  [0:0] sel,
  output       clk_divided
);
  assign clk_divided = Q[sel];
endmodule

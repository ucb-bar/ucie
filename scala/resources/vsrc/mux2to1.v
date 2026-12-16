// 2:1 clock mux: clk_divided = Q[sel], delayed by DELAY_PS.
module mux2to1 #(
  parameter real DELAY_PS = 20.0
) (
  input  [1:0] Q,
  input  [0:0] sel,
  output        clk_divided
);
  timeunit 1ps;
  timeprecision 1fs;
  wire d0 = Q[sel];
  reg  d1;
  initial d1 = 1'b0;
  always @(d0) d1 <= #(DELAY_PS) d0;
  assign clk_divided = d1;
endmodule

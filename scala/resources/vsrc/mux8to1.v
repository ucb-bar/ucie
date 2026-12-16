// 8:1 clock mux: clk_divided = Q[sel], delayed by DELAY_PS.
module mux8to1 #(
  parameter real DELAY_PS = 50.0
) (
  input  [7:0] Q,
  input  [2:0] sel,
  output        clk_divided
);
  timeunit 1ps;
  timeprecision 1fs;
  wire d0 = Q[sel];
  reg  d1, d2, d3;
  initial {d1, d2, d3} = 3'b0;
  always @(d0) d1 <= #(DELAY_PS / 3) d0;   // level 1
  always @(d1) d2 <= #(DELAY_PS / 3) d1;   // level 2
  always @(d2) d3 <= #(DELAY_PS / 3) d2;   // level 3
  assign clk_divided = d3;
endmodule

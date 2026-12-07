// 4:1 clock mux: clk_divided = Q[sel], delayed by DELAY_PS.
module mux4to1 #(
  parameter real DELAY_PS = 35.0
) (
  input  [3:0] Q,
  input  [1:0] sel,
  output        clk_divided
);
  timeunit 1ps;
  timeprecision 1fs;
  wire d0 = Q[sel];
  reg  d1, d2;
  initial {d1, d2} = 2'b0;
  always @(d0) d1 <= #(DELAY_PS / 2) d0;   // level 1
  always @(d1) d2 <= #(DELAY_PS / 2) d1;   // level 2
  assign clk_divided = d2;
endmodule

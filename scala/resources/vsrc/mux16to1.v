// 16:1 clock mux: clk_divided = Q[sel], delayed by DELAY_PS.
module mux16to1 #(
  parameter real DELAY_PS = 65.0
) (
  input  [15:0] Q,
  input  [3:0] sel,
  output        clk_divided
);
  timeunit 1ps;
  timeprecision 1fs;
  wire [3:0] k = {sel[3], ^sel[3:2], ^sel[3:1], ^sel[3:0]};  // Gray to binary
  wire d0 = Q[k];
  reg  d1, d2, d3, d4;
  initial {d1, d2, d3, d4} = 4'b0;
  always @(d0) d1 <= #(DELAY_PS / 4) d0;   // level 1
  always @(d1) d2 <= #(DELAY_PS / 4) d1;   // level 2
  always @(d2) d3 <= #(DELAY_PS / 4) d2;   // level 3
  always @(d3) d4 <= #(DELAY_PS / 4) d3;   // level 4
  assign clk_divided = d4;
endmodule

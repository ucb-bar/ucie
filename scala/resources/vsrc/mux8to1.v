// Behavioral model of `mux8to1`, the analog clocking IP's 8:1 clock mux (a
// tree of seven CKMUX2D4 cells in three levels), with supply pins omitted.
// sel = k selects Q[k]; the output is not inverted. Delay (about 44 ps at TT)
// and glitches when `sel` changes are not modelled.
module mux8to1 (
  input  [7:0] Q,
  input  [2:0] sel,
  output       clk_divided
);
  assign clk_divided = Q[sel];
endmodule

// Stand-in for the N forwarded-clock bump's termination and ESD clamp until
// its cell is delivered. `RES_ON` enables termination legs to VSS, as on an RX
// tile; neither does anything to a logic value, so the model is empty.
module rx_termination (
  input D2D_RX,
  input [5:0] RES_ON
);
endmodule

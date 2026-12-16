// Functional model of sb_rx, a sideband RX bump's receiver: the bump's ESD clamp and a buffer, so
// it does not invert. VDD and VSS are not ports here.
module sb_rx (
  input  D2D_RX,
  output Vout
);
  assign Vout = D2D_RX;
endmodule

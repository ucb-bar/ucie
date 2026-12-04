// Stand-in for the sideband RX bump receiver until its cell is delivered: the
// bump's ESD clamp and a buffer, so it does not invert.
module sb_receiver (
  input Vin,
  output Vout
);
  assign Vout = Vin;
endmodule

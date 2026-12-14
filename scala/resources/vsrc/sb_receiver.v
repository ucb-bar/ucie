// The sideband RX bump receiver: the bump's ESD clamp and a buffer, so it does not invert.
module sb_receiver (
  input Vin,
  output Vout
);
  assign Vout = Vin;
endmodule

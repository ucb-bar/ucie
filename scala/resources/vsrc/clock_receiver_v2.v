module clock_receiver_v2(
  input Vin,
  output Vout
);
  // Pad ESD clamp, AC-coupled terminated input stage and four inverter
  // stages: not inverting.
  assign Vout = Vin;
endmodule

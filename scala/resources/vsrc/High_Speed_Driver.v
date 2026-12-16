// Functional model of High_Speed_Driver, a 50 ohm pad driver: a pre-driver, the output stage and
// the bump's ESD clamp. It has no enable or impedance control, and does not invert. VDD and VSS
// are not ports here.
module High_Speed_Driver (
  input  IN,
  output IO_signal
);
  assign IO_signal = IN;
endmodule

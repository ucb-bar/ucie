// Functional model of SIDEBAND_TX, a sideband bump's driver: a 2:1 serializer, a pad driver and
// the bump's ESD clamp, in one cell. VDD and VSS are not ports here.
//
// Two flops take EVEN and ODD on the rising edge of CLK, and a third retakes EVEN on the falling
// edge. A mux passes that third flop while CLK is high and ODD while it is low. So of a pair taken
// on one rising edge, ODD goes out first, in the low half of that cycle, and EVEN in the high half
// of the next. The cell does not invert.
module SIDEBAND_TX (
  input  CLK,
  input  EVEN,
  input  ODD,
  output IO_signal
);
  // The initial values are for simulation, so an idle bump reads 0 rather than X.
  reg even_q = 1'b0;
  reg odd_q = 1'b0;
  reg even_neg = 1'b0;

  always @(posedge CLK) begin
    even_q <= EVEN;
    odd_q <= ODD;
  end

  always @(negedge CLK) even_neg <= even_q;

  assign IO_signal = CLK ? even_neg : odd_q;
endmodule

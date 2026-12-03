// Behavioral model of `global_delayline_v6`, the global delay line on the TX
// quadrature clock (TxClkQ): `Vin` delayed by a fixed offset plus one tap for
// each set bit of `Dctrl`.
module global_delayline_v6(
  input [63:0] Dctrl,
  input Vin,
  output Vout
);
  // A tap is under 2 ps, finer than some harnesses' default precision. Set
  // here rather than with `timescale, which would apply to later files too.
  timeunit 1ps;
  timeprecision 1fs;

  localparam real TAP_PS = 1.6;     // one tap
  localparam real OFS_PS = 820.0;   // the line with every tap off

  integer taps;
  integer i;
  always @(*) begin
    taps = 0;
    for (i = 0; i < 64; i = i + 1) taps = taps + Dctrl[i];
  end
  real delay;
  always @(*) delay = taps * TAP_PS + OFS_PS;

  reg q_delayed = 1'b0;
  always @(Vin) q_delayed <= #(delay) Vin;
  assign Vout = q_delayed;
endmodule

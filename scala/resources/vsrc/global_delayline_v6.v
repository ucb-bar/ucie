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

  // Each change of `Vin` reaches `Vout` `delay` later, in a process of its own
  // that takes the level and the delay as the change happens. Verilator got
  // `q_delayed <= #(delay) Vin` wrong: it inverted the clock whenever the delay
  // modulo the clock period was over half a period, or the delay fell by more
  // than that while the clock ran. The level and delay go in as task arguments:
  // Xcelium never ran a `fork` that declared them, and Verilator looped on one
  // that declared them inside its `begin`.
  reg q_delayed = 1'b0;
  task automatic launch(input logic v, input real d);
    fork
      begin
        #(d);
        q_delayed <= v;
      end
    join_none
  endtask
  always @(Vin) launch(Vin, delay);
  assign Vout = q_delayed;
endmodule

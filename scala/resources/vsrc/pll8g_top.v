// Behavioral model of the 8 GHz PLL, `pll8g_top`.
//
// Multiplies the ref clock by 80 whenever its RDAC, `Dbias`, is nonzero:
// zero powers it off. It runs at once, with no wake-up. The loop's settings,
// `reset` among them, are ignored, and the codes it reports read zero. The
// cell has no lock output; the RTL ties lock high.
module pll8g_top(
  input clk_ref,
  input reset,
  input auto_en,
  input [15:0] kp,
  input [15:0] ki,
  input [7:0] code_init,
  input [19:0] code_byp,
  input [8:0] Dbias,
  input [5:0] Dcoarse,
  input [5:0] Dcoarseb,
  output [19:0] code_full,
  output [7:0] code_int,
  output clk_out
);
  // Every delay here is in picoseconds, well below the 100 ps precision some
  // harnesses compile with by default, so the module sets its own unit and
  // precision. Declared here rather than with `timescale, which would carry
  // over into every file compiled after this one.
  timeunit 1ps;
  timeprecision 1fs;

  // Takes its half period from the ref clock's.
  real ref_last = -1.0;
  real ref_period = 10000.0;
  always @(posedge clk_ref) begin
    if (ref_last >= 0.0) ref_period = $realtime - ref_last;
    ref_last = $realtime;
  end

  // Running: the RDAC on. An X on it counts as off.
  wire running = (|Dbias) === 1'b1;

  reg clk = 1'b0;
  always begin
    if (!running) @(running);
    else #(ref_period / 160.0) clk = ~clk;   // x80
  end

  assign clk_out = clk;
  assign code_full = 20'd0;
  assign code_int = 8'd0;
endmodule

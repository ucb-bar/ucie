// Behavioral model of the TX sideband divider, `sb_div_core`
// (dw_2026_tsmc7_ucie3_misc_clocking_ip, schematic netlisted Dec 1 2026).
//
// As in the cell:
//   - `mux2to1`: `PLL_sel` high picks PLLclk_8G, low PLLclk_12G.
//   - `divide5_fast` on it, and `divide3_fast` (/15) and `divide2` (/10) on
//     the /5. All free running, with NO reset. The fast dividers are high 2
//     cycles in 5 and 1 in 3 of their input, so /5 is high 2 source cycles of
//     5 and /15 5 of 15; /10 is even.
//   - `mux4to1`: `sb_sel` 0 /5, 1 /10, 2 `clk_bypass`, 3 /15.
//   - `clk_sync_gate_rst`: `sbClkEn` through three flops on the rising edge of
//     the selected clock, the first two cleared by `rst`, the third not; then
//     an ICG (CKLNQD4), whose latch is open while the clock is low.
//   - `INVD24`: `SbClk` is the gated clock inverted, so it idles high.
//
// `rst` (active high, asynchronous) stops `SbClk` through clock edges only:
// it clears the first two flops at once, and the third flop and the ICG
// latch follow on the next edges. It does not touch the dividers.
//
// Zero delay. The dividers start at 0 here; in the cell their phase at
// power-up is arbitrary.
//
// SbClk must be 800 MHz. While the gate is open (third sync flop high), the
// model stops the simulation on any other setting: the valid ones are
// PLL_sel 1, sb_sel 01 (8 GHz / 10); PLL_sel 0, sb_sel 11 (12 GHz / 15); and
// sb_sel 10 with an 800 MHz clk_bypass (period checked to +/-5 %). The PLL
// clocks' frequencies are not checked.
module sb_div_core(
  input PLLclk_8G,
  input PLLclk_12G,
  input PLL_sel,
  input clk_bypass,
  input [1:0] sb_sel,
  input sbClkEn,
  input rst,
  output SbClk
);
  timeunit 1ps;
  timeprecision 1fs;

  wire clk_in = PLL_sel ? PLLclk_8G : PLLclk_12G;

  // divide5_fast: D0 = NOR(out, D2); D0 -> D1 -> D2 -> out.
  reg d5_1 = 1'b0;
  reg d5_2 = 1'b0;
  reg clk_div5 = 1'b0;
  always @(posedge clk_in) begin
    d5_1 <= !(clk_div5 | d5_2);
    d5_2 <= d5_1;
    clk_div5 <= d5_2;
  end

  // divide3_fast off the /5: D0 = NOR(Q0, out); D0 -> Q0 -> out.
  reg d3_q0 = 1'b0;
  reg clk_div15 = 1'b0;
  always @(posedge clk_div5) begin
    d3_q0 <= !(d3_q0 | clk_div15);
    clk_div15 <= d3_q0;
  end

  // divide2 off the /5.
  reg clk_div10 = 1'b0;
  always @(posedge clk_div5) clk_div10 <= ~clk_div10;

  wire clk_divided = (sb_sel == 2'd0) ? clk_div5 :
                     (sb_sel == 2'd1) ? clk_div10 :
                     (sb_sel == 2'd2) ? clk_bypass : clk_div15;

  // clk_sync_gate_rst.
  reg s1 = 1'b0;
  reg s2 = 1'b0;
  reg s3 = 1'b0;
  always @(posedge clk_divided or posedge rst) begin
    if (rst) begin
      s1 <= 1'b0;
      s2 <= 1'b0;
    end else begin
      s1 <= sbClkEn;
      s2 <= s1;
    end
  end
  always @(posedge clk_divided) s3 <= s2;

  reg en_l = 1'b0;
  /* verilator lint_off LATCH */
  always @(*) if (!clk_divided) en_l = s3;
  /* verilator lint_on LATCH */

  assign SbClk = !(clk_divided & en_l);

  // 800 MHz only.
  localparam real T_SB_PS = 1250.0;
  realtime t_byp = 0, t_byp_period = 0;
  always @(posedge clk_bypass) begin
    if (t_byp > 0) t_byp_period = $realtime - t_byp;
    t_byp = $realtime;
  end
  always @(posedge clk_divided) begin
    if (s3) begin
      if (sb_sel == 2'd2) begin
        if (t_byp_period > 0 &&
            (t_byp_period < 0.95 * T_SB_PS || t_byp_period > 1.05 * T_SB_PS))
          $fatal(1, "sb_div_core: bypass (sb_sel 10) with a %.1f ps clk_bypass is invalid for 800 MHz SbClk; clk_bypass must be 800 MHz",
                 t_byp_period);
      end else if (!((PLL_sel == 1'b1 && sb_sel == 2'd1) || (PLL_sel == 1'b0 && sb_sel == 2'd3)))
        $fatal(1, "sb_div_core: PLL_sel %0d, sb_sel %b (%0s / %0d) is invalid for 800 MHz SbClk; use PLL_sel 1, sb_sel 01 (8 GHz / 10) or PLL_sel 0, sb_sel 11 (12 GHz / 15)",
               PLL_sel, sb_sel, PLL_sel ? "8 GHz" : "12 GHz",
               (sb_sel == 2'd0) ? 5 : (sb_sel == 2'd1) ? 10 : 15);
    end
  end
endmodule

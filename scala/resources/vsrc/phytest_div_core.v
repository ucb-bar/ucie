// Behavioral model of the PHY test clock divider, `phytest_div_core`
// (dw_2026_tsmc7_ucie3_misc_clocking_ip, schematic netlisted Dec 2 2026).
//
// As in the cell:
//   - `mux2to1`: `PLL_sel` high picks PLLclk_8G, low PLLclk_12G.
//   - `divide3_fast` on it, then two `divide2` (/6, /12) and a
//     `divide5_fast` (/15) off the /3; `divide8` (three `divide2`) on the
//     source. All free running, with NO reset. The fast dividers are high 1
//     cycle in 3 and 2 in 5 of their input, so /15 is high 6 source cycles of
//     15; /6, /8 and /12 are even.
//   - `mux4to1`: `sel[1:0]` 0 /6, 1 /8, 2 /15, 3 /12; then `mux2to1`:
//     `sel[2]` 1 the divided clock, 0 `clk_bypass`.
//   - `clk_sync_gate_rst` (as in `sb_div_core`): `phyTestClkEn` through three
//     flops on the rising edge of the selected clock, the first two cleared by
//     `rst`, the third not; then an ICG (CKLNQD4), whose latch is open while
//     the clock is low.
//   - `INVD24`: `PhyTestClk` is the gated clock inverted, so it idles high
//     (duty: /15 60 %, the others 50 %).
//
// `rst` (active high, asynchronous) stops `PhyTestClk` through clock edges
// only: it clears the first two flops at once, and the third flop and the ICG
// latch follow on the next edges. It does not touch the dividers.
//
// Zero delay. The dividers start at 0 here; in the cell their phase at
// power-up is arbitrary.
module phytest_div_core(
  input PLLclk_8G,
  input PLLclk_12G,
  input PLL_sel,
  input clk_bypass,
  input [2:0] sel,
  input phyTestClkEn,
  input rst,
  output PhyTestClk
);
  timeunit 1ps;
  timeprecision 1fs;

  wire clk_in = PLL_sel ? PLLclk_8G : PLLclk_12G;

  // divide3_fast: D0 = NOR(Q0, out); D0 -> Q0 -> out.
  reg d3_q0 = 1'b0;
  reg clk_div3 = 1'b0;
  always @(posedge clk_in) begin
    d3_q0 <= !(d3_q0 | clk_div3);
    clk_div3 <= d3_q0;
  end

  // divide2 twice off the /3: /6, /12.
  reg clk_div6 = 1'b0;
  reg clk_div12 = 1'b0;
  always @(posedge clk_div3) clk_div6 <= ~clk_div6;
  always @(posedge clk_div6) clk_div12 <= ~clk_div12;

  // divide5_fast off the /3: /15. D0 = NOR(out, D2); D0 -> D1 -> D2 -> out.
  reg d5_1 = 1'b0;
  reg d5_2 = 1'b0;
  reg clk_div15 = 1'b0;
  always @(posedge clk_div3) begin
    d5_1 <= !(clk_div15 | d5_2);
    d5_2 <= d5_1;
    clk_div15 <= d5_2;
  end

  // divide8: three divide2 on the source.
  reg d8_0 = 1'b0;
  reg d8_1 = 1'b0;
  reg clk_div8 = 1'b0;
  always @(posedge clk_in) d8_0 <= ~d8_0;
  always @(posedge d8_0) d8_1 <= ~d8_1;
  always @(posedge d8_1) clk_div8 <= ~clk_div8;

  wire clk_mux1 = (sel[1:0] == 2'd0) ? clk_div6 :
                  (sel[1:0] == 2'd1) ? clk_div8 :
                  (sel[1:0] == 2'd2) ? clk_div15 : clk_div12;
  wire clk_divided = sel[2] ? clk_mux1 : clk_bypass;

  // clk_sync_gate_rst.
  reg s1 = 1'b0;
  reg s2 = 1'b0;
  reg s3 = 1'b0;
  always @(posedge clk_divided or posedge rst) begin
    if (rst) begin
      s1 <= 1'b0;
      s2 <= 1'b0;
    end else begin
      s1 <= phyTestClkEn;
      s2 <= s1;
    end
  end
  always @(posedge clk_divided) s3 <= s2;

  reg en_l = 1'b0;
  /* verilator lint_off LATCH */
  always @(*) if (!clk_divided) en_l = s3;
  /* verilator lint_on LATCH */

  assign PhyTestClk = !(clk_divided & en_l);
endmodule

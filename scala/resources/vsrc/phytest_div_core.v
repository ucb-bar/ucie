// PHY test clock divider: divides the 8 or 12 GHz PLL clock by 6/8/12/15 (or bypass) to the gated PhyTestClk.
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

// Behavioral model of the TX sideband divider, `sb_div_core`.
//
// As in the cell: a PLL mux, `PLL_sel` high for PLLclk_8G and low for
// PLLclk_12G, then a /5, and /15 and /10 off it, a /3 and a /2, all free
// running. `sb_sel` picks /5, /10, the bypass pin or /15 (0 to 3). The /5 and
// /3 are the cell's fast dividers, high two cycles in five and one in three,
// so /5 is high 2 source cycles of the 5 and /15 5 of the 15; /10 is even.
//
// The gate is `phytest_div_core`'s: `sbClkEn` through three flops on the muxed
// clock's falling edge, and `SbClk` the gated clock inverted, high while shut.
//
// `rst`, active high and asynchronous, clears every flop: the dividers go back
// to their starting count and the gate shuts.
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
  wire clk_in = PLL_sel ? PLLclk_8G : PLLclk_12G;

  // /5.
  reg d5_1 = 1'b0;
  reg d5_2 = 1'b0;
  reg clk_div5 = 1'b0;
  always @(posedge clk_in or posedge rst) begin
    if (rst) begin
      d5_1 <= 1'b0;
      d5_2 <= 1'b0;
      clk_div5 <= 1'b0;
    end else begin
      d5_1 <= !(clk_div5 | d5_2);
      d5_2 <= d5_1;
      clk_div5 <= d5_2;
    end
  end
  // /15, a /3 off the /5.
  reg d3_q0 = 1'b0;
  reg clk_div15 = 1'b0;
  always @(posedge clk_div5 or posedge rst) begin
    if (rst) begin
      d3_q0 <= 1'b0;
      clk_div15 <= 1'b0;
    end else begin
      d3_q0 <= !(d3_q0 | clk_div15);
      clk_div15 <= d3_q0;
    end
  end
  // /10, a /2 off the /5.
  reg clk_div10 = 1'b0;
  always @(posedge clk_div5 or posedge rst) begin
    if (rst) clk_div10 <= 1'b0;
    else clk_div10 <= ~clk_div10;
  end

  wire clk_muxed = (sb_sel == 2'd0) ? clk_div5 :
                   (sb_sel == 2'd1) ? clk_div10 :
                   (sb_sel == 2'd2) ? clk_bypass : clk_div15;

  reg en_1 = 1'b0;
  reg en_2 = 1'b0;
  reg en_3 = 1'b0;
  always @(negedge clk_muxed or posedge rst) begin
    if (rst) begin
      en_1 <= 1'b0;
      en_2 <= 1'b0;
      en_3 <= 1'b0;
    end else begin
      en_1 <= sbClkEn;
      en_2 <= en_1;
      en_3 <= en_2;
    end
  end
  assign SbClk = !(clk_muxed & en_3);
endmodule

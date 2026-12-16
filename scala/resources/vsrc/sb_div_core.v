// Sideband clock divider: divides the 8 or 12 GHz PLL clock by 5/10/15 (or bypass) to the gated 800 MHz SbClk.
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

  // 800 MHz only. The bypass rate check times real periods, so a simulation
  // that steps its clocks without them (ChiselSim's lockstep harnesses) turns
  // it off with UCIE_UNTIMED_CLOCKS.
  localparam real T_SB_PS = 1250.0;
`ifdef UCIE_UNTIMED_CLOCKS
  localparam bit CHECK_BYPASS_RATE = 1'b0;
`else
  localparam bit CHECK_BYPASS_RATE = 1'b1;
`endif
  // A test that sweeps the pins one bit at a time (UCIE_PIN_SWEEP) passes
  // through settings the cell can't use; it reports them instead of stopping.
`ifdef UCIE_PIN_SWEEP
  localparam bit RULES_FATAL = 1'b0;
`else
  localparam bit RULES_FATAL = 1'b1;
`endif
  realtime t_byp = 0, t_byp_period = 0;
  always @(posedge clk_bypass) begin
    if (t_byp > 0) t_byp_period = $realtime - t_byp;
    t_byp = $realtime;
  end
  always @(posedge clk_divided) begin
    if (s3) begin
      if (sb_sel == 2'd2) begin
        if (CHECK_BYPASS_RATE && t_byp_period > 0 &&
            (t_byp_period < 0.95 * T_SB_PS || t_byp_period > 1.05 * T_SB_PS))
          if (RULES_FATAL)
            $fatal(1, "sb_div_core: bypass (sb_sel 10) with a %.1f ps clk_bypass is invalid for 800 MHz SbClk; clk_bypass must be 800 MHz",
                   t_byp_period);
          else
            $display("sb_div_core: bypass with a %.1f ps clk_bypass (invalid, pin sweep)", t_byp_period);
      end else if (!((PLL_sel == 1'b1 && sb_sel == 2'd1) || (PLL_sel == 1'b0 && sb_sel == 2'd3)))
        if (RULES_FATAL)
          $fatal(1, "sb_div_core: PLL_sel %0d, sb_sel %b (%0s / %0d) is invalid for 800 MHz SbClk; use PLL_sel 1, sb_sel 01 (8 GHz / 10) or PLL_sel 0, sb_sel 11 (12 GHz / 15)",
                 PLL_sel, sb_sel, PLL_sel ? "8 GHz" : "12 GHz",
                 (sb_sel == 2'd0) ? 5 : (sb_sel == 2'd1) ? 10 : 15);
        else
          $display("sb_div_core: PLL_sel %0d, sb_sel %b (invalid, pin sweep)", PLL_sel, sb_sel);
    end
  end
endmodule

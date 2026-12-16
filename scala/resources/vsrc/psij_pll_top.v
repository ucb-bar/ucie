// Functional model of the PSIJ trainer PLL, psij_pll_top, for digital
// integration: pll8g_top's model, with the canceller left out. The loop and
// the DCO are pll8g_top's, with byp_en as the inverse of its auto_en. The
// correction is 0, stage stays in LISTEN, and the canceller's readbacks read
// 0. Needs pll8g_top.v. The supplies VDD, VDD_digital and VSS are not ports.
module psij_pll_top (
  input         clk_ref,
  input         reset,
  input         byp_en,
  input  [15:0] kp,
  input  [15:0] ki,
  input  [7:0]  code_init,
  input  [19:0] code_byp,
  input  [8:0]  Dbias,
  input  [5:0]  Dcoarse,
  input  [5:0]  Dcoarseb,
  input         lms_en,
  input         trn_auto,
  input  [31:0] w0_manual,
  input         trk_en,
  input         freeze,
  input  [2:0]  phis_sel,
  input  [3:0]  mu_sh0,
  input  [3:0]  mu_sh1,
  input         gear_en,
  input  [1:0]  trk_sel,
  input  [1:0]  listen_sel,
  input  [2:0]  thr_k,
  input  [2:0]  mon_sel,
  input         mon_hold,
  output [7:0]  code_int,
  output [11:0] code_frac,
  output [1:0]  stage,
  output [18:0] u_out,
  output [31:0] w0,
  output [18:0] a_out,
  output [18:0] b_out,
  output [31:0] mon,
  output        clk_out
);
  wire [19:0] code_full;
  pll8g_top pll (
    .clk_ref(clk_ref), .reset(reset), .auto_en(~byp_en), .kp(kp), .ki(ki),
    .code_init(code_init), .code_byp(code_byp), .Dbias(Dbias),
    .Dcoarse(Dcoarse), .Dcoarseb(Dcoarseb), .code_full(code_full),
    .code_int(code_int), .clk_out(clk_out));

  assign code_frac = code_full[11:0];
  assign stage = 2'd0;
  assign u_out = 19'd0;
  assign w0 = 32'd0;
  assign a_out = 19'd0;
  assign b_out = 19'd0;
  assign mon = 32'd0;
endmodule

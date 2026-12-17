// 12 GHz bang-bang PLL (BBPD, PI controller, DSM-dithered DCO, /120 feedback) with optional DCO phase noise.
module pll12g_top #(
  parameter real F_SCALE = 1.0,      // scales the whole tuning table
  parameter integer DBIAS_MIN = 82,  // below this the DCO does not start
  parameter real BBPD_RST_PS = 20.0, // PFD reset pulse
  parameter real DUTY = 0.5,           // clk_out high time / period
  parameter integer PN_EN = 0,          // 1 = DCO phase noise on
  parameter real PN_WHITE_DBC = -113.0, // dBc/Hz at 100 MHz (1/f^2)
  parameter real PN_FLICKER_DBC = -6.0, // dBc/Hz at 10 kHz (1/f^3)
  parameter integer PN_SEED = 1
) (
  input clk_ref,
  input reset,
  input auto_en,
  input [15:0] kp,
  input [15:0] ki,
  input [7:0] code_init,
  input [19:0] code_byp,
  input [8:0] Dbias,
  output [19:0] code_full,
  output [7:0] code_int,
  output clk_out
);
  timeunit 1ps;
  timeprecision 1fs;

  wire clk_out_div2, clk_bad, clk_dsm, late_latched, dsm_enable;
  wire clk_ref_dig = ~clk_ref;
  wire [11:0] code_frac;

  pll12g_divide2 u_div2 (.clk_in(clk_out), .clk_divided(clk_out_div2));
  pll12g_divide60 u_div60 (.clk_in(clk_out_div2), .clk_divided(clk_bad));
  pll12g_divide6 u_div6 (.clk_in(clk_out_div2), .clk_divided(clk_dsm));

  pll12g_bbpd #(.RST_PS(BBPD_RST_PS)) u_bbpd (
    .clk_ref(clk_ref), .clk_bad(clk_bad), .late_latched(late_latched));

  pll12g_pi_matrix_ctrl u_ctrl (
    .clk(clk_ref_dig), .rst(reset), .bbpd(late_latched), .kp(kp), .ki(ki),
    .code_init(code_init), .auto_en(auto_en), .code_byp(code_byp),
    .code_int(code_int), .code_frac(code_frac), .code_full(code_full));

  pll12g_dsm1_dither u_dsm (
    .clk(clk_dsm), .rst(reset), .din(code_frac), .din_clk(clk_ref_dig), .dout(dsm_enable));

  pll12g_dco #(.DUTY(DUTY), .F_SCALE(F_SCALE), .DBIAS_MIN(DBIAS_MIN),
              .PN_EN(PN_EN), .PN_WHITE_DBC(PN_WHITE_DBC),
              .PN_FLICKER_DBC(PN_FLICKER_DBC), .PN_SEED(PN_SEED)) u_dco (
    .Dbias(Dbias), .code(code_int),
    .dsm_enable(dsm_enable), .clk_out(clk_out));
endmodule

// Divider2: clk_in / 2.
module pll12g_divide2 (
  input clk_in,
  output reg clk_divided
);
  timeunit 1ps;
  timeprecision 1fs;
  initial clk_divided = 1'b0;
  always @(posedge clk_in) clk_divided <= ~clk_divided;
endmodule

// divide60: clk_in / 60, 50% duty.
module pll12g_divide60 (
  input clk_in,
  output reg clk_divided
);
  timeunit 1ps;
  timeprecision 1fs;
  reg [5:0] cnt;
  initial {cnt, clk_divided} = '0;
  always @(posedge clk_in) begin
    cnt <= (cnt == 6'd59) ? 6'd0 : cnt + 6'd1;
    clk_divided <= (cnt == 6'd59) || (cnt < 6'd29);
  end
endmodule

// divide6: clk_in / 6, 50% duty (/3 then /2).
module pll12g_divide6 (
  input clk_in,
  output reg clk_divided
);
  timeunit 1ps;
  timeprecision 1fs;
  reg [2:0] cnt;
  initial {cnt, clk_divided} = '0;
  always @(posedge clk_in) begin
    cnt <= (cnt == 3'd5) ? 3'd0 : cnt + 3'd1;
    clk_divided <= (cnt == 3'd5) || (cnt < 3'd2);
  end
endmodule

// BBPD: two PFD flops cleared by their AND, then an arbiter + SR latch.
// late_latched = 1: clk_ref came first, so the feedback is late.
module pll12g_bbpd #(
  parameter real RST_PS = 20.0  // PFD reset pulse
) (
  input clk_ref,
  input clk_bad,
  output reg late_latched
);
  timeunit 1ps;
  timeprecision 1fs;
  reg ref_pfd, bad_pfd, clear;
  initial {ref_pfd, bad_pfd, clear, late_latched} = '0;
  always @(posedge clk_ref or posedge clear)
    if (clear) ref_pfd <= 1'b0; else ref_pfd <= 1'b1;
  always @(posedge clk_bad or posedge clear)
    if (clear) bad_pfd <= 1'b0; else bad_pfd <= 1'b1;
  always @(ref_pfd or bad_pfd) clear <= #(RST_PS) ref_pfd & bad_pfd;
  /* verilator lint_off LATCH */
  always @(ref_pfd or bad_pfd)
    if (ref_pfd && !bad_pfd) late_latched = 1'b1;
    else if (bad_pfd && !ref_pfd) late_latched = 1'b0;
  /* verilator lint_on LATCH */
endmodule

// pi_matrix_ctrl: PI loop filter. Codes are Q8.12, kp/ki Q.12.
//   integ <- clamp(integ +/- ki, kp, 143 - kp)
//   code   = clamp(integ +/- kp, 0, 143)
// Look-ahead: both candidates (integ +/- kp) are registered and the live
// BBPD output picks one, so a decision reaches the DCO without waiting for
// the next clk edge. auto_en goes through a 2-flop synchronizer. Bypass is
// bumpless: the integrator tracks code_byp. Async active-high reset.
// The row/rowplus1/col matrix decode is left out: the number of cells on
// equals the code, so code_int drives the DCO directly.
module pll12g_pi_matrix_ctrl (
  input clk,              // inverted ref
  input rst,
  input bbpd,             // 1 = late
  input [15:0] kp,
  input [15:0] ki,
  input [7:0] code_init,
  input auto_en,
  input [19:0] code_byp,
  output [7:0] code_int,  // live, bbpd-selected
  output [11:0] code_frac,
  output [19:0] code_full
);
  timeunit 1ps;
  timeprecision 1fs;
  localparam integer FB = 12;
  localparam integer W = 22;
  localparam signed [W-1:0] CMIN = 0;
  localparam signed [W-1:0] CMAX = 143 << FB;

  wire signed [W-1:0] KP = {6'b0, kp};
  wire signed [W-1:0] KI = {6'b0, ki};
  wire signed [W-1:0] CINI = {2'b0, code_init, 12'b0};
  wire signed [W-1:0] BYP = {2'b0, code_byp};

  function automatic signed [W-1:0] clamp(input signed [W-1:0] x, lo, hi);
    clamp = (x > hi) ? hi : (x < lo) ? lo : x;
  endfunction

  reg signed [W-1:0] integ_rel;  // integrator - code_init
  reg [19:0] code_q;
  reg [7:0] int_up_q, int_dn_q;
  reg init_q;                    // shows code_init until the first clock
  reg [1:0] auto_s;

  wire auto = auto_s[1];
  wire range_ok = (CMIN + KP) <= (CMAX - KP);
  wire signed [W-1:0] ilo = range_ok ? CMIN + KP : CMIN;
  wire signed [W-1:0] ihi = range_ok ? CMAX - KP : CMAX;
  wire signed [W-1:0] integ = CINI + integ_rel;
  wire signed [W-1:0] integ_n = clamp(bbpd ? integ + KI : integ - KI, ilo, ihi);
  wire signed [W-1:0] byp_c = clamp(BYP, CMIN, CMAX);
  wire signed [W-1:0] code_n = auto ? clamp(bbpd ? integ_n + KP : integ_n - KP, CMIN, CMAX) : byp_c;
  wire signed [W-1:0] integ_x = auto ? integ_n : clamp(BYP, ilo, ihi);
  wire signed [W-1:0] up_n = auto ? clamp(integ_n + KP, CMIN, CMAX) : byp_c;
  wire signed [W-1:0] dn_n = auto ? clamp(integ_n - KP, CMIN, CMAX) : byp_c;

  always @(posedge clk or posedge rst) begin
    if (rst) begin
      integ_rel <= '0;
      code_q <= '0;
      int_up_q <= '0;
      int_dn_q <= '0;
      init_q <= 1'b1;
      auto_s <= 2'b11;
    end else begin
      auto_s <= {auto_s[0], auto_en};
      integ_rel <= integ_x - CINI;
      code_q <= code_n[19:0];
      int_up_q <= up_n[19:12];
      int_dn_q <= dn_n[19:12];
      init_q <= 1'b0;
    end
  end

  assign code_full = init_q ? {code_init, 12'b0} : code_q;
  assign code_frac = code_full[11:0];
  assign code_int = init_q ? code_init : (bbpd ? int_up_q : int_dn_q);

  /* verilator lint_off UNUSEDSIGNAL */
  wire unused = ^{code_n[W-1:20], up_n[11:0], dn_n[11:0], up_n[W-1:20], dn_n[W-1:20]};
  /* verilator lint_on UNUSEDSIGNAL */
endmodule

// dsm1_dither: first-order DSM, acc <- acc + din - dout, dout = acc >= 1/2.
// din is captured 1 cycle after a 2-flop-synchronized din_clk rising edge.
module pll12g_dsm1_dither (
  input clk,         // DCO / 8
  input rst,
  input [11:0] din,  // Q0.12
  input din_clk,
  output reg dout
);
  timeunit 1ps;
  timeprecision 1fs;
  reg [2:0] sync_q;
  reg [11:0] din_q;
  reg signed [14:0] acc;
  wire signed [14:0] acc_n = acc + $signed({3'b0, din_q}) - (dout ? 15'sd4096 : 15'sd0);
  always @(posedge clk or posedge rst) begin
    if (rst) begin
      sync_q <= '0;
      din_q <= '0;
      acc <= '0;
      dout <= 1'b0;
    end else begin
      sync_q <= {sync_q[1:0], din_clk};
      if (sync_q[1] && !sync_q[2]) din_q <= din;
      acc <= acc_n;
      dout <= (acc_n >= 15'sd2048);
    end
  end
endmodule

// DCO: no coarse band. f is linear in the fine code between the code-0 and
// code-143 frequencies, f_lo(Dbias) and f_hi(Dbias):
//   f = F_SCALE * (f_lo + (f_hi - f_lo) * (code + dsm_enable) / 143)
// f_lo and f_hi are piecewise linear in Dbias (RDAC, Vbias = VDD * (511 -
// Dbias) / 512), approximating simulation at nominal supply and typical
// corner (coarsely rounded):
//   - high Dbias: bias current saturated, about 12.3-12.6 GHz, which misses
//     12.0 GHz from 100 MHz x 120;
//   - Dbias ~136-150: the knee, where Dbias acts as a coarse tune; at Dbias
//     142 the fine range is about 11.9-12.4 GHz, roughly 4 MHz per code, so
//     12.0 GHz locks near code 40;
//   - below the knee, f falls to a few GHz; off below DBIAS_MIN.
// reset does not stop the DCO: during reset it runs at code_init.
//
// Phase noise (PN_EN = 1), on the edges that also clock the dividers, so the
// loop sees it:
//   white FM, L = A / f^2: independent Gaussian jitter on every period,
//     sigma_T = sqrt(A / f0^3) (0.17 ps at -113 dBc/Hz @ 100 MHz, 12 GHz).
//   flicker FM, L = B / f^3: fractional frequency noise with S_y = h / f,
//     h = 2B / f0^2, made from first-order lowpassed noise sources with
//     corners 1 kHz to 10 MHz, two per decade, each of variance h * ln(sqrt(10)).
module pll12g_dco #(
  parameter real F_SCALE = 1.0,
  parameter integer DBIAS_MIN = 82,
  parameter real DUTY = 0.5,
  parameter integer PN_EN = 0,
  parameter real PN_WHITE_DBC = -113.0,
  parameter real PN_FLICKER_DBC = -6.0,
  parameter integer PN_SEED = 1
) (
  input [8:0] Dbias,
  input [7:0] code,
  input dsm_enable,
  output reg clk_out
);
  timeunit 1ps;
  timeprecision 1fs;

  // Own random generator (xorshift64), so PN_SEED works the same in every
  // simulator and other $urandom users don't change the noise.
  reg [63:0] rng;  // seeded below, before any draw
  function automatic real uniform();  // (0, 1]
    rng = rng ^ (rng << 13);
    rng = rng ^ (rng >> 7);
    rng = rng ^ (rng << 17);
    uniform = ($itor(rng[63:32]) + 1.0) / 4294967296.0;
  endfunction

  // Standard normal sample (Box-Muller).
  function automatic real gauss();
    real u1, u2;
    u1 = uniform();
    u2 = uniform();
    gauss = $sqrt(-2.0 * $ln(u1)) * $cos(6.283185307179586 * u2);
  endfunction

  localparam real F0_HZ = 12.0e9;  // nominal, sets the noise scaling
  localparam integer NFL = 9;     // flicker sources: 1 kHz .. 10 MHz
  real fl_a [NFL];                // per-period decay
  real fl_s [NFL];                // stationary sigma
  real fl_y [NFL];                // state, fractional frequency
  real y_fl;                      // sum of the flicker sources
  real sig_half_ps;               // white jitter per half period
  integer i;
  initial begin
    real a_w, b_fl, h, fc;
    rng = 64'h9E3779B97F4A7C15 ^ {32'b0, PN_SEED};  // never zero for 32-bit seeds
    a_w = (10.0 ** (PN_WHITE_DBC / 10.0)) * 1.0e16;     // L = A / f^2, at 100 MHz
    b_fl = (10.0 ** (PN_FLICKER_DBC / 10.0)) * 1.0e12;  // L = B / f^3, at 10 kHz
    sig_half_ps = $sqrt(a_w / (F0_HZ * F0_HZ * F0_HZ) / 2.0) * 1.0e12;
    h = 2.0 * b_fl / (F0_HZ * F0_HZ);
    y_fl = 0.0;
    for (i = 0; i < NFL; i = i + 1) begin
      fc = 1.0e3 * (10.0 ** ($itor(i) / 2.0));
      fl_a[i] = $exp(-6.283185307179586 * fc / F0_HZ);
      fl_s[i] = $sqrt(h * $ln(10.0) / 2.0);
      fl_y[i] = (PN_EN != 0) ? fl_s[i] * gauss() : 0.0;  // start stationary
      y_fl = y_fl + fl_y[i];
    end
  end

  // Advances the flicker sources by one period.
  task automatic flicker_step();
    y_fl = 0.0;
    for (i = 0; i < NFL; i = i + 1) begin
      fl_y[i] = fl_a[i] * fl_y[i] + $sqrt(1.0 - fl_a[i] * fl_a[i]) * fl_s[i] * gauss();
      y_fl = y_fl + fl_y[i];
    end
  endtask

  // Code-0 and code-143 frequencies, MHz, against Dbias.
  function automatic real f_lo(input real x);
    if (x < 95.0) f_lo = 2450.0 + (x - 88.0) * 100.0;
    else if (x < 102.0) f_lo = 3150.0 + (x - 95.0) * 121.4286;
    else if (x < 108.0) f_lo = 4000.0 + (x - 102.0) * 141.6667;
    else if (x < 122.0) f_lo = 4850.0 + (x - 108.0) * 185.7143;
    else if (x < 136.0) f_lo = 7450.0 + (x - 122.0) * 232.1429;
    else if (x < 142.0) f_lo = 10700.0 + (x - 136.0) * 191.6667;
    else if (x < 149.0) f_lo = 11850.0 + (x - 142.0) * 50.0;
    else if (x < 156.0) f_lo = 12200.0 + (x - 149.0) * 14.2857;
    else if (x < 170.0) f_lo = 12300.0 + (x - 156.0) * 0.0;
    else if (x < 204.0) f_lo = 12300.0 + (x - 170.0) * 1.4706;
    else f_lo = 12350.0;
  endfunction
  function automatic real f_hi(input real x);
    if (x < 95.0) f_hi = 2850.0 + (x - 88.0) * 114.2857;
    else if (x < 102.0) f_hi = 3650.0 + (x - 95.0) * 135.7143;
    else if (x < 108.0) f_hi = 4600.0 + (x - 102.0) * 166.6667;
    else if (x < 122.0) f_hi = 5600.0 + (x - 108.0) * 207.1429;
    else if (x < 136.0) f_hi = 8500.0 + (x - 122.0) * 235.7143;
    else if (x < 142.0) f_hi = 11800.0 + (x - 136.0) * 100.0;
    else if (x < 149.0) f_hi = 12400.0 + (x - 142.0) * 21.4286;
    else if (x < 156.0) f_hi = 12550.0 + (x - 149.0) * 0.0;
    else if (x < 170.0) f_hi = 12550.0 + (x - 156.0) * 3.5714;
    else if (x < 204.0) f_hi = 12600.0 + (x - 170.0) * 0.0;
    else f_hi = 12600.0;
  endfunction

  wire running = ({23'b0, Dbias} >= DBIAS_MIN) === 1'b1;  // X counts as off
  real f_mhz, half_ps;
  initial clk_out = 1'b0;
  always begin
    if (!running) begin
      clk_out = 1'b0;
      @(running);
    end else begin
      f_mhz = F_SCALE * (f_lo($itor(Dbias)) + (f_hi($itor(Dbias)) - f_lo($itor(Dbias)))
                         * ($itor(code) + $itor(dsm_enable)) / 143.0);
      if (f_mhz < 500.0) f_mhz = 500.0;
      half_ps = 5.0e5 / f_mhz;
      // This interval ends the high phase if clk_out is high, else the low one.
      half_ps = half_ps * 2.0 * (clk_out ? DUTY : 1.0 - DUTY);
      if (PN_EN != 0) begin
        if (!clk_out) flicker_step();  // once per period
        half_ps = half_ps / (1.0 + y_fl) + sig_half_ps * gauss();
      end
      /* verilator lint_off ZERODLY */
      #(half_ps) clk_out = ~clk_out;
      /* verilator lint_on ZERODLY */
    end
  end

endmodule

// Behavioral model of the 8 GHz bang-bang PLL, `pll8g_top`.
//
//   clk_ref -> BBPD <- divide80 <- DCO -> clk_out
//                |                  ^
//                v                  |
//   ~clk_ref -> PI controller -> code_int, + DSM dither (clk_out / 8)
//
// One module per instance in the cell's netlist, prefixed pll8g_. The BBPD,
// dividers, PI controller and DSM follow the cell's RTL/netlist. The DCO is a
// coarse table + linear fine gain, with optional phase noise (PN_EN).
module pll8g_top #(
  parameter real KDCO_MHZ  = 0.835,  // fine gain, MHz per code (Iris doc, post-layout)
  parameter integer CODE_MID = 72,   // code the coarse table was measured at
  parameter integer DBIAS_MIN = 96,  // below this the DCO does not start
  parameter real BBPD_RST_PS = 20.0, // PFD reset pulse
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
  input [5:0] Dcoarse,
  input [5:0] Dcoarseb,
  output [19:0] code_full,
  output [7:0] code_int,
  output clk_out
);
  timeunit 1ps;
  timeprecision 1fs;

  wire clk_bad, clk_dsm, late_latched, dsm_enable;
  wire clk_ref_dig = ~clk_ref;
  wire [11:0] code_frac;

  pll8g_divide80 u_div80 (.clk_in(clk_out), .clk_divided(clk_bad));
  pll8g_divide8 u_div8 (.clk_in(clk_out), .clk_divided(clk_dsm));

  pll8g_bbpd #(.RST_PS(BBPD_RST_PS)) u_bbpd (
    .clk_ref(clk_ref), .clk_bad(clk_bad), .late_latched(late_latched));

  pll8g_pi_matrix_ctrl u_ctrl (
    .clk(clk_ref_dig), .rst(reset), .bbpd(late_latched), .kp(kp), .ki(ki),
    .code_init(code_init), .auto_en(auto_en), .code_byp(code_byp),
    .code_int(code_int), .code_frac(code_frac), .code_full(code_full));

  pll8g_dsm1_dither u_dsm (
    .clk(clk_dsm), .rst(reset), .din(code_frac), .din_clk(clk_ref_dig), .dout(dsm_enable));

  pll8g_dco #(.KDCO_MHZ(KDCO_MHZ), .CODE_MID(CODE_MID), .DBIAS_MIN(DBIAS_MIN),
              .PN_EN(PN_EN), .PN_WHITE_DBC(PN_WHITE_DBC),
              .PN_FLICKER_DBC(PN_FLICKER_DBC), .PN_SEED(PN_SEED)) u_dco (
    .Dbias(Dbias), .Dcoarse(Dcoarse), .Dcoarseb(Dcoarseb), .code(code_int),
    .dsm_enable(dsm_enable), .clk_out(clk_out));
endmodule

// divide80: clk_in / 80, 50% duty.
module pll8g_divide80 (
  input clk_in,
  output reg clk_divided
);
  timeunit 1ps;
  timeprecision 1fs;
  reg [6:0] cnt;
  initial {cnt, clk_divided} = '0;
  always @(posedge clk_in) begin
    cnt <= (cnt == 7'd79) ? 7'd0 : cnt + 7'd1;
    clk_divided <= (cnt == 7'd79) || (cnt < 7'd39);
  end
endmodule

// divide8: clk_in / 8, 50% duty (three /2 stages).
module pll8g_divide8 (
  input clk_in,
  output clk_divided
);
  timeunit 1ps;
  timeprecision 1fs;
  reg [2:0] cnt;
  initial cnt = '0;
  always @(posedge clk_in) cnt <= cnt + 3'd1;
  assign clk_divided = cnt[2];
endmodule

// BBPD: two PFD flops cleared by their AND, then an arbiter + SR latch.
// late_latched = 1: clk_ref came first, so the feedback is late.
module pll8g_bbpd #(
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
module pll8g_pi_matrix_ctrl (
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
module pll8g_dsm1_dither (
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

// DCO: f = F(Dcoarse) + KDCO * (code + dsm_enable - CODE_MID).
// F(Dcoarse) is TT post-layout at code 72, Dbias 374 (Dec 3 sweep), indexed by
// the number of bits set (only thermometer codes were simulated).
// Dcoarseb must be ~Dcoarse (asserted below).
// Dbias (RDAC, Vbias = VDD * (511 - Dbias) / 512) scales f by dbias_scale():
// flat above ~224, slowing toward the cutoff, off below DBIAS_MIN. reset does
// not stop the DCO: during reset it runs at code_init.
//
// Phase noise (PN_EN = 1), on the edges that also clock the dividers, so the
// loop sees it:
//   white FM, L = A / f^2: independent Gaussian jitter on every period,
//     sigma_T = sqrt(A / f0^3) (0.31 ps at -113 dBc/Hz @ 100 MHz, 8 GHz).
//   flicker FM, L = B / f^3: fractional frequency noise with S_y = h / f,
//     h = 2B / f0^2, made from first-order lowpassed noise sources with
//     corners 1 kHz to 10 MHz, two per decade, each of variance h * ln(sqrt(10)).
module pll8g_dco #(
  parameter real KDCO_MHZ = 0.835,
  parameter integer CODE_MID = 72,
  parameter integer DBIAS_MIN = 96,
  parameter integer PN_EN = 0,
  parameter real PN_WHITE_DBC = -113.0,
  parameter real PN_FLICKER_DBC = -6.0,
  parameter integer PN_SEED = 1
) (
  input [8:0] Dbias,
  input [5:0] Dcoarse,
  input [5:0] Dcoarseb,
  input [7:0] code,
  input dsm_enable,
  output reg clk_out
);
  timeunit 1ps;
  timeprecision 1fs;

  function automatic real coarse_mhz(input [5:0] dc);
    case ($countones(dc))
      0: coarse_mhz = 6949.5;
      1: coarse_mhz = 7193.1;
      2: coarse_mhz = 7455.2;
      3: coarse_mhz = 7737.6;
      4: coarse_mhz = 8040.1;
      5: coarse_mhz = 8367.8;
      default: coarse_mhz = 8722.6;
    endcase
  endfunction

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

  localparam real F0_HZ = 8.0e9;  // nominal, sets the noise scaling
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

  // f(Dbias) / f(374), Dec 3 sweep at code 72, Dcoarse 111100, linearly
  // interpolated. 96 was still slowing at the end of the run: approximate.
  function automatic real dbias_scale(input [8:0] d);
    real x;
    x = $itor(d);
    if (x < 128.0)      dbias_scale = (5100.0 + (x - 96.0) / 32.0 * (7996.5 - 5100.0)) / 8040.1;
    else if (x < 160.0) dbias_scale = (7996.5 + (x - 128.0) / 32.0 * (8031.9 - 7996.5)) / 8040.1;
    else if (x < 192.0) dbias_scale = (8031.9 + (x - 160.0) / 32.0 * (8035.7 - 8031.9)) / 8040.1;
    else if (x < 224.0) dbias_scale = (8035.7 + (x - 192.0) / 32.0 * (8038.7 - 8035.7)) / 8040.1;
    else if (x < 256.0) dbias_scale = (8038.7 + (x - 224.0) / 32.0 * (8039.5 - 8038.7)) / 8040.1;
    else if (x < 374.0) dbias_scale = (8039.5 + (x - 256.0) / 118.0 * (8040.1 - 8039.5)) / 8040.1;
    else                dbias_scale = (8040.1 + (x - 374.0) / 137.0 * (8040.9 - 8040.1)) / 8040.1;
  endfunction

  wire running = ({23'b0, Dbias} >= DBIAS_MIN) === 1'b1;  // X counts as off
  real f_mhz, half_ps;
  initial clk_out = 1'b0;
  always begin
    if (!running) begin
      clk_out = 1'b0;
      @(running);
    end else begin
      f_mhz = (coarse_mhz(Dcoarse) + KDCO_MHZ * ($itor(code) + $itor(dsm_enable) - $itor(CODE_MID)))
              * dbias_scale(Dbias);
      half_ps = 5.0e5 / f_mhz;
      if (PN_EN != 0) begin
        if (!clk_out) flicker_step();  // once per period
        half_ps = half_ps / (1.0 + y_fl) + sig_half_ps * gauss();
      end
      /* verilator lint_off ZERODLY */
      #(half_ps) clk_out = ~clk_out;
      /* verilator lint_on ZERODLY */
    end
  end

  // Dcoarseb must be the complement of Dcoarse. Checked 1 ps after start-up
  // (the pins may be tied, and never change) and after any change, so both
  // have settled; skipped while either is X.
  task automatic check_dcoarseb;
    if (!$isunknown({Dcoarse, Dcoarseb}))
      assert (Dcoarseb == ~Dcoarse)
      else $error("pll8g_dco: Dcoarseb %b is not ~Dcoarse %b", Dcoarseb, Dcoarse);
  endtask
  initial begin
    #1;
    check_dcoarseb;
  end
  always @(Dcoarse or Dcoarseb) begin
    #1;
    check_dcoarseb;
  end
endmodule

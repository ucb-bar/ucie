package edu.berkeley.cs.uciedigital.phy.macros

import chisel3._
import chisel3.experimental.ExtModule
import org.chipsalliance.cde.config.Parameters
import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.Utils
import edu.berkeley.cs.uciedigital.phy.macros.clocking._

/** One simulation of the 16-lane link.
  *
  * @param seed
  *   draws the tree skews and the channel mismatches
  * @param bits
  *   bits counted per lane at each sweep position
  * @param marginBits
  *   bits per lane whose timing margins are logged, before and after the deskew
  *   (the bathtubs' data)
  * @param jitter
  *   per-lane random jitter on the TX data, TX clock and RX clock arms
  * @param pllPn
  *   the PLL model's DCO phase noise on
  * @param treeRjPs
  *   clock tree branch random jitter, ps rms per edge (TT 0.105, SS 0.15)
  */
case class MultiLaneRun(
    seed: Int,
    bits: Long,
    marginBits: Long = 100000,
    jitter: Boolean = true,
    pllPn: Boolean = true,
    treeRjPs: Double = 0.105
)

// A 16-lane forwarded-clock link: the one-lane link (OneLaneLinkSpec) with 16
// TX data lanes and 16 RX data lanes on one clock lane, each data lane on its
// own clock tree arms and channel:
//   ref -> PLL -> main_clk_sel_core -> global delay line (TxClkQ only)
//     -> global_delayline_gate
//       TxClk  -> TX tree arm i -> TX data lane i (PRBS7) -> channel i -> RX
//                 data lane i
//       TxClkQ -> TX clock lane -> clock channel -> RX clock lane -> RX tree
//                 arm i -> RX data lane i's sampling clock
//
// Each run draws, from its seed, per data lane i:
//   - the TX and RX tree arms' skew: N(0, 0.3 ps), clipped to +/-0.5 ps (the
//     extracted tree's per-lane mismatch at TT, its routing spread trimmed);
//   - channel i's delay against the clock channel's: uniform within
//     +/-0.07 UI.
// One global TxClkQ position cannot centre every lane; each TX data lane's
// local delay line (0.6 ps a tap, 32 taps) can. Training, from error counts
// only (as the RX can see them):
//   1. Phase sweep: every TxClkQ position (phase code and global delay line),
//      local delay lines at mid code, BITS bits per lane at each.
//   2. Common position: the error-free one (all lanes) with the largest
//      worst-lane timing margin.
//   3. Deskew: lane i's eye centre is the middle of its error-free run of
//      positions (by measured TxClkQ phase) around the common position; its
//      local delay line moves its data by that offset.
// Margins of MARGIN_BITS bits per lane are logged at the common position
// before and after the deskew (`margins_pre.csv`, `margins.csv`).
//
// Bit errors and jitter as in OneLaneLinkSpec: a bit is good only if the RX
// sampling edge lands within the middle 0.785 UI of the bit at the pad.
class SixteenLaneLinkBench(r: LinkRate, run: MultiLaneRun) extends ExtModule {
  val refClk = IO(Output(Clock()))
  val pllReset = IO(Output(Bool()))
  val pllAutoEn = IO(Output(Bool()))
  val pllCodeByp = IO(Output(UInt(20.W)))
  val pllDbias = IO(Output(UInt(9.W)))
  val pllClk = IO(Input(Clock()))
  val mainClkSel = IO(Output(UInt(2.W)))
  val txClkSel = IO(Output(UInt(2.W)))
  val q2Sel = IO(Output(Bool()))
  val q2S2D = IO(Output(Bool()))
  val q4Sel = IO(Output(UInt(2.W)))
  val q4S2D = IO(Output(Bool()))
  val gDctrl = IO(Output(UInt(64.W)))
  val clkEn = IO(Output(Bool()))
  val edgeSel = IO(Output(Bool()))
  val gateRst = IO(Output(Bool()))
  val gateInTxClk = IO(Input(Clock()))
  val gateInTxClkQ = IO(Input(Clock()))
  val gateOutTxClk = IO(Input(Clock()))
  val gateOutTxClkQ = IO(Input(Clock()))
  val txLaneClkD = IO(Output(UInt(16.W)))
  val txLaneClkC = IO(Output(Clock()))
  val txRst = IO(Output(Bool()))
  val txO = IO(Output(UInt(256.W)))
  val txE = IO(Output(UInt(256.W)))
  val txDctrlD = IO(Output(UInt(512.W)))
  val txDctrlC = IO(Output(UInt(32.W)))
  val txClk16D = IO(Input(UInt(16.W)))
  val txDoutD = IO(Input(UInt(16.W)))
  val txDoutC = IO(Input(Bool()))
  val rxDinD = IO(Output(UInt(16.W)))
  val rxDinC = IO(Output(Bool()))
  val rxClkOut = IO(Input(Clock()))
  val rxLaneClk = IO(Output(UInt(16.W)))
  val rxRst = IO(Output(Bool()))
  val rxDctrl = IO(Output(UInt(32.W)))
  val rxClkGateEn = IO(Output(Bool()))
  val rxClk16 = IO(Input(UInt(16.W)))
  val rxO = IO(Input(UInt(256.W)))
  val rxE = IO(Input(UInt(256.W)))

  private val s = r.settings
  private val sv = SixteenLaneLinkBench.template
    .replace("@F_REF@", r.fRefMhz.toString)
    .replace("@NDIV@", r.nDiv.toString)
    .replace("@DIV@", r.div.toString)
    .replace("@MAINSEL@", if (r.use12G) "0" else "1")
    .replace("@CODE_BYP@", s.codeByp.toString)
    .replace("@DBIAS@", s.dbias.toString)
    .replace("@LOCK_US@", r.lockUs.toString)
    .replace("@SEED@", run.seed.toString)
    .replace("@RATE@", r.name)
    .replace("@BITS@", run.bits.toString)
    .replace("@MARGIN_BITS@", run.marginBits.toString)
    .replace("@JIT@", if (run.jitter) "1" else "0")
    .replace("@J_TREE@", run.treeRjPs.toString)

  setInline("SixteenLaneLinkBench.sv", sv)
}

object SixteenLaneLinkBench {
  val template = """
module SixteenLaneLinkDelay #(parameter longint SEED = 64'd1) (
  input logic in, input real d, input real rj, output logic out);
  // Transport delay plus independent Gaussian jitter (rj ps rms) on every
  // edge: every edge kept, in order, however long the delay.
  timeunit 1ps;
  timeprecision 1fs;
  real due_q [$];
  logic val_q [$];
  longint unsigned rng = SEED * 64'h9E3779B97F4A7C15 + 64'd7;
  function automatic real urand();
    rng = rng ^ (rng << 13);
    rng = rng ^ (rng >> 7);
    rng = rng ^ (rng << 17);
    return real'(rng >> 11) / 9007199254740992.0;
  endfunction
  function automatic real gauss();
    real u1, u2;
    u1 = urand();
    if (u1 < 1.0e-12) u1 = 1.0e-12;
    u2 = urand();
    return $sqrt(-2.0 * $ln(u1)) * $cos(6.283185307179586 * u2);
  endfunction
  initial out = 1'b0;
  always @(in) begin
    real t;
    t = $realtime + d + ((rj > 0.0) ? rj * gauss() : 0.0);
    if (due_q.size() != 0 && t < due_q[due_q.size() - 1]) t = due_q[due_q.size() - 1];
    due_q.push_back(t);
    val_q.push_back(in);
  end
  always begin
    wait (due_q.size() != 0);
    /* verilator lint_off ZERODLY */
    if (due_q[0] > $realtime) #(due_q[0] - $realtime);
    /* verilator lint_on ZERODLY */
    out = val_q.pop_front();
    void'(due_q.pop_front());
  end
endmodule

module SixteenLaneLinkBench(
  output reg refClk,
  output reg pllReset,
  output reg pllAutoEn,
  output reg [19:0] pllCodeByp,
  output reg [8:0] pllDbias,
  input pllClk,
  output reg [1:0] mainClkSel,
  output reg [1:0] txClkSel,
  output reg q2Sel,
  output reg q2S2D,
  output reg [1:0] q4Sel,
  output reg q4S2D,
  output reg [63:0] gDctrl,
  output reg clkEn,
  output reg edgeSel,
  output reg gateRst,
  input gateInTxClk,
  input gateInTxClkQ,
  input gateOutTxClk,
  input gateOutTxClkQ,
  output [15:0] txLaneClkD,
  output txLaneClkC,
  output reg txRst,
  output [255:0] txO,
  output [255:0] txE,
  output [511:0] txDctrlD,
  output reg [31:0] txDctrlC,
  input [15:0] txClk16D,
  input [15:0] txDoutD,
  input txDoutC,
  output [15:0] rxDinD,
  output rxDinC,
  input rxClkOut,
  output [15:0] rxLaneClk,
  output reg rxRst,
  output reg [31:0] rxDctrl,
  output reg rxClkGateEn,
  input [15:0] rxClk16,
  input [255:0] rxO,
  input [255:0] rxE
);
  timeunit 1ps;
  timeprecision 1fs;

  localparam integer NL = 16;
  localparam real F_REF_MHZ = @F_REF@;
  localparam integer NDIV = @NDIV@;
  localparam integer DIV = @DIV@;
  localparam real T_MAIN = 1.0e6 / (F_REF_MHZ * NDIV);  // main clock period
  localparam real T_OUT = T_MAIN * DIV;                  // TX clock period
  localparam real UI = T_OUT / 2.0;                      // both edges carry a bit
  localparam real TAP_G = 1.62;   // global delay line, ps a tap (model)
  localparam real LINE_MAX = 1000.0;
  // TX_EDIT4_DCC / RX_EDIT_DCC model delays (their defaults).
  localparam real T_DCDL0 = 20.7;
  localparam real T_DCDL_LSB = 0.60;
  localparam real T_CLKBUF = 49.6;
  localparam real T_DRV = 29.3;
  // Clock tree arms and channels (nominal), skew and mismatch.
  localparam real MU_TX = 93.0;
  localparam real MU_RX = 93.0;
  localparam real CH = 50.0;
  localparam real SIGMA = 0.3;
  localparam real SKEW_CLIP = 0.5;
  localparam real CH_MM_UI = 0.07;
  // Random jitter per lane arm, ps rms (see OneLaneLinkSpec for the sources):
  // clock tree branch (ctree_sim post-layout pnoise), global delay line,
  // main_clk_sel_core, gate (rj_ip post-layout pnoise), local delay line
  // 0.080, DCC 0.022, S2D 0.050 (iris_design.tex).
  localparam integer JIT = @JIT@;
  // Clock tree branch, per edge: the full tree number is uncorrelated between
  // data and clock (TX data and TXQ share no repeater stage; the root driver
  // and everything upstream are common, in the PLL model's phase noise). TT
  // 0.105 ps nominal; ucie1 ss_cworst_m40 0.15 ps as the corner case (ucie
  // clocking verification, ctree_sim <tree>_s78/sim/*_repINVD24_pnoise).
  localparam real J_TREE_TX = @J_TREE@, J_TREE_TXQ = @J_TREE@, J_TREE_RX = @J_TREE@;
  localparam real J_GDL = 0.347, J_LDL = 0.080, J_DCC = 0.022, J_S2D = 0.050;
  // IP random jitter, post-layout pss + sampled pnoise, 1 kHz-4 GHz, TT 25C
  // 0.75 V, input floor removed in quadrature, worse edge polarity (ucie
  // clocking verification, rj_ip/rj_summary.txt, Dec 5):
  //   global delay line gdl6 297/323 (code 0), 312/347 (32), 329/370 (64) fs
  //     rise/fall: code 32's fall, 0.347 (trannoise at code 32 read 1.7-2.7x
  //     higher, open; pnoise used)
  //   global_delayline_gate v11: TxClk 199/262, TxClkQ 190/265 fs
  //   main_clk_sel_core after the TxClk/TxClkQ split (clk_main, ~185-199 fs,
  //     is shared and left out): /1 ~180/190 and ~180/210 (trannoise),
  //     /2 387/398 and 382/393, /4 416/422 and 418/420 fs (TxClk, TxClkQ)
  //   muxes (mux2/4/8 107/126, 143/176, 177/216 fs) are not in this bench's
  //     clock path.
  localparam real J_GATE_D = 0.262, J_GATE_C = 0.265;
  localparam real J_MCS_D = (DIV == 1) ? 0.190 : (DIV == 2) ? 0.398 : 0.422;
  localparam real J_MCS_C = (DIV == 1) ? 0.210 : (DIV == 2) ? 0.393 : 0.420;
  // TX final 2:1 serializer + predrivers + driver, CLK edge to the D2D_TX
  // crossing: 43.2 fs (schematic pss + sampled pnoise, 1 kHz-4 GHz, TT;
  // trannoise 40-43 fs; delay-line-design session, rj_txrx/tx). On both TX
  // lanes (data and clock).
  localparam real J_SER = 0.0432;
  // RX AFE + comparator + SR latch, input-referred timing noise of the
  // decision: 52 fs, the worse data polarity (rising 52.4, falling 45.5,
  // pooled 49.1 fs; schematic trannoise delay-ramp CDF, TT; rj_txrx/rx).
  localparam real J_SMP = 0.052;
  localparam real RJ_TXD = JIT * $sqrt(J_TREE_TX ** 2 + J_MCS_D ** 2 + J_GATE_D ** 2 + J_SER ** 2 + J_LDL ** 2 + J_DCC ** 2 + J_S2D ** 2);
  localparam real RJ_TXC = JIT * $sqrt(J_GDL ** 2 + J_MCS_C ** 2 + J_GATE_C ** 2 + J_TREE_TXQ ** 2 + J_SER ** 2 + J_LDL ** 2 + J_DCC ** 2 + J_S2D ** 2);
  localparam real RJ_RX = JIT * $sqrt(J_TREE_RX ** 2 + J_SMP ** 2 + J_LDL ** 2 + J_DCC ** 2 + J_S2D ** 2);
  // Bit-error window: the sampling edge must be within the middle EYE_UI.
  localparam real EYE_UI = 0.785;
  localparam real GUARD = (1.0 - EYE_UI) / 2.0 * UI;
  localparam longint BITS = @BITS@;
  localparam longint MARGIN_BITS = @MARGIN_BITS@;
  localparam integer MAXPOS = 512;

  // Waveform: 200 ns at the trained code, at the very end (Verilator traces
  // from $dumpvars to the finish and ignores $dumpoff).
  task automatic dump_window;
    $dumpfile("waveform.vcd");
    $dumpvars(1);
    #(200000.0);
  endtask

  // ---- Reference clock ----
  initial refClk = 1'b0;
  always #(5.0e5 / F_REF_MHZ) refClk = ~refClk;

  // ---- Random numbers (xorshift64; Verilator ignores $urandom's seed) ----
  longint unsigned rng = 64'd@SEED@ * 64'h9E3779B97F4A7C15 + 64'd1;
  function automatic real urand();
    rng = rng ^ (rng << 13);
    rng = rng ^ (rng >> 7);
    rng = rng ^ (rng << 17);
    return real'(rng >> 11) / 9007199254740992.0;
  endfunction
  function automatic real gauss();
    real u1, u2;
    u1 = urand();
    if (u1 < 1.0e-12) u1 = 1.0e-12;
    u2 = urand();
    return $sqrt(-2.0 * $ln(u1)) * $cos(6.283185307179586 * u2);
  endfunction
  function automatic real skew();
    real v;
    v = SIGMA * gauss();
    if (v > SKEW_CLIP) v = SKEW_CLIP;
    if (v < -SKEW_CLIP) v = -SKEW_CLIP;
    return v;
  endfunction
  function automatic [63:0] therm64(input integer n);
    therm64 = (n >= 64) ? '1 : ((64'b1 << n) - 64'd1);
  endfunction
  function automatic [31:0] therm32(input integer n);
    therm32 = (n >= 32) ? '1 : ((32'b1 << n) - 32'd1);
  endfunction

  // ---- Per-lane state ----
  real d_txd [NL];
  real d_chd [NL];
  real d_rx [NL];
  real s_txd [NL];
  real s_rx [NL];
  real m_ch [NL];
  integer n_txd [NL];  // local delay line codes (thermometer counts)
  real d_txc = MU_TX, d_chc = CH;
  real s_txc;
  real rj_txd = 0.0, rj_txc = 0.0, rj_rx = 0.0;
  integer n_rx = 16;
  bit counting = 1'b0, logging = 1'b0;
  integer fdm;
  longint terr [NL];
  longint tbits [NL];
  longint perr [NL];
  longint pbits [NL];
  longint pad_seen [NL];
  longint pad_bad [NL];
  real tmin_l [NL];
  real tmin_r [NL];
  integer hv [NL];
  reg [6:0] hist [NL];
  reg [31:0] dctrl_l [NL];

  // TX clock lane and clock channel
  SixteenLaneLinkDelay #(.SEED(64'd@SEED@ * 64 + 1)) u_txc (.in(gateOutTxClkQ), .d(d_txc), .rj(rj_txc), .out(txLaneClkC));
  SixteenLaneLinkDelay #(.SEED(64'd@SEED@ * 64 + 2)) u_chc (.in(txDoutC), .d(d_chc), .rj(0.0), .out(rxDinC));

  for (genvar i = 0; i < NL; i++) begin : ln
    SixteenLaneLinkDelay #(.SEED(64'd@SEED@ * 64 + 3 + 3 * i)) u_txd (.in(gateOutTxClk), .d(d_txd[i]), .rj(rj_txd), .out(txLaneClkD[i]));
    SixteenLaneLinkDelay #(.SEED(64'd@SEED@ * 64 + 4 + 3 * i)) u_chd (.in(txDoutD[i]), .d(d_chd[i]), .rj(0.0), .out(rxDinD[i]));
    SixteenLaneLinkDelay #(.SEED(64'd@SEED@ * 64 + 5 + 3 * i)) u_rx (.in(rxClkOut), .d(d_rx[i]), .rj(rj_rx), .out(rxLaneClk[i]));
    assign txDctrlD[32 * i +: 32] = dctrl_l[i];

    // PRBS7 (x^7 + x^6 + 1), each lane from its own starting state.
    reg [6:0] lfsr = 7'h7F ^ 7'(i * 9);
    reg [15:0] o = '0, e = '0;
    assign txO[16 * i +: 16] = o;
    assign txE[16 * i +: 16] = e;
    always @(negedge txClk16D[i]) begin
      for (int k = 0; k < 16; k++) begin
        logic b0, b1;
        b0 = lfsr[6] ^ lfsr[5];
        lfsr = {lfsr[5:0], b0};
        b1 = lfsr[6] ^ lfsr[5];
        lfsr = {lfsr[5:0], b1};
        o[k] = b0;
        e[k] = b1;
      end
    end

    // Bit timing: bit boundaries at the RX pad, from the TX data lane's clock
    // edges (each starts a bit) + delay line + clock buffers + driver +
    // channel; sampling instants after the RX lane's delay line and buffers.
    real bq [$];
    real bq2 [$];
    real sq [$];
    always @(txLaneClkD[i]) begin
      real b;
      b = $realtime + T_DCDL0 + T_DCDL_LSB * n_txd[i] + T_CLKBUF + T_DRV + d_chd[i];
      bq.push_back(b);
      bq2.push_back(b);
      if (bq2.size() > 4096) void'(bq2.pop_front());
    end
    always @(rxDinD[i]) begin
      while (bq2.size() != 0 && bq2[0] < $realtime - 0.05) void'(bq2.pop_front());
      if (counting) begin
        pad_seen[i]++;
        if (bq2.size() == 0 || bq2[0] > $realtime + 0.05) pad_bad[i]++;
      end
    end
    always @(rxLaneClk[i]) begin
      sq.push_back($realtime + T_DCDL0 + T_DCDL_LSB * n_rx + T_CLKBUF);
      while (sq.size() != 0 && bq.size() >= 2 && bq[bq.size() - 1] > sq[0]) begin
        real ml, mr;
        while (bq.size() >= 2 && bq[1] <= sq[0]) void'(bq.pop_front());
        if (bq[0] <= sq[0] && counting) begin
          ml = sq[0] - bq[0];
          mr = bq[1] - sq[0];
          tbits[i]++;
          if (ml < GUARD || mr < GUARD) terr[i]++;
          if (ml < tmin_l[i]) tmin_l[i] = ml;
          if (mr < tmin_r[i]) tmin_r[i] = mr;
          if (logging) $fwrite(fdm, "%0d,%.4f,%.4f\n", i, ml, mr);
        end
        void'(sq.pop_front());
      end
      if (bq.size() > 4096) void'(bq.pop_front());
    end

    // PRBS7 check, no word alignment needed.
    always @(posedge rxClk16[i]) begin
      if (counting)
        for (int k = 0; k < 32; k++) begin
          logic b, ex;
          b = k[0] ? rxE[16 * i + (k >> 1)] : rxO[16 * i + (k >> 1)];
          if (hv[i] >= 7) begin
            ex = hist[i][6] ^ hist[i][5];
            pbits[i]++;
            if (b !== ex) perr[i]++;
            hist[i] = {hist[i][5:0], ex};
          end else begin
            hist[i] = {hist[i][5:0], (b === 1'b1)};
            if (b === 1'b0 || b === 1'b1) hv[i]++;
          end
        end
    end
  end

  // Count at least `nb` bits on every lane.
  task automatic count_bits(input longint nb);
    longint mn;
    @(posedge rxClk16[0]);
    #1;
    for (int i = 0; i < NL; i++) begin
      hv[i] = 0;
      perr[i] = 0;
      pbits[i] = 0;
      terr[i] = 0;
      tbits[i] = 0;
      tmin_l[i] = 1.0e9;
      tmin_r[i] = 1.0e9;
    end
    counting = 1'b1;
    do begin
      @(posedge rxClk16[0]);
      mn = tbits[0];
      for (int i = 1; i < NL; i++) if (tbits[i] < mn) mn = tbits[i];
    end while (mn < nb);
    #1;
    counting = 1'b0;
  endtask

  // ---- clkGateEdgeSel and the measured TxClkQ phase (as OneLaneLinkSpec) ----
  real gdq [$];
  real gfq [$];
  real gqq [$];
  bit collecting = 1'b0;
  always @(posedge gateInTxClk) if (collecting) gdq.push_back($realtime);
  always @(negedge gateInTxClk) if (collecting) gfq.push_back($realtime);
  always @(posedge gateInTxClkQ) if (collecting) gqq.push_back($realtime);
  real m0, m1, ph_meas;
  task automatic set_edge_sel;
    real ph_sum;
    integer ph_n;
    integer j, jf;
    real ph, per, h, ph_ref;
    #(LINE_MAX + 4 * T_OUT);
    gdq.delete();
    gfq.delete();
    gqq.delete();
    collecting = 1'b1;
    #(10 * T_OUT);
    collecting = 1'b0;
    m0 = 1.0e9;
    m1 = 1.0e9;
    ph_sum = 0.0;
    ph_n = 0;
    for (int i = 0; i < gqq.size(); i++) begin
      j = -1;
      for (int k = 0; k + 1 < gdq.size(); k++)
        if (gdq[k] <= gqq[i] && gqq[i] < gdq[k + 1]) j = k;
      if (j >= 0) begin
        ph = gqq[i] - gdq[j];
        per = gdq[j + 1] - gdq[j];
        // Average on the circle: near the wrap the samples straddle 0 and
        // T_OUT, and a plain mean of them would land in between.
        if (ph_n == 0) ph_ref = ph;
        ph_sum += ph_ref + wrap(ph - ph_ref);
        ph_n++;
        jf = -1;
        for (int k = 0; k < gfq.size(); k++)
          if (jf < 0 && gfq[k] > gdq[j]) jf = k;
        h = (jf >= 0) ? gfq[jf] - gdq[j] : per / 2;
        if (ph < m0) m0 = ph;
        if (per - ph < m0) m0 = per - ph;
        if (m1 >= 0.0) m1 = (ph >= h) ? -1.0 : ((h - ph < m1) ? h - ph : m1);
      end
    end
    edgeSel = m1 > m0;
    if (ph_n > 0) begin
      ph_meas = ph_sum / ph_n;
      while (ph_meas >= T_OUT) ph_meas -= T_OUT;
      while (ph_meas < 0.0) ph_meas += T_OUT;
    end else ph_meas = -1.0;
  endtask

  // ---- TxClkQ position: phase code (half main clock cycles) + global taps ----
  // TxClkQ lags by 2 * rotate + !S2DSel main clock half cycles: an odd h
  // takes rotation (h - 1) / 2 with S2DSel low. At /1 p is the tap count.
  integer ndc, npos, cur_h = -1;
  function automatic real pos_ps(input integer p);
    if (DIV == 1) return p * TAP_G;
    return (p / ndc) * (T_MAIN / 2.0) + (p % ndc) * TAP_G;
  endfunction
  function automatic integer code_g(input integer p);
    return (DIV == 1) ? p : p % ndc;
  endfunction
  function automatic integer code_h(input integer p);
    return (DIV == 1) ? 0 : p / ndc;
  endfunction
  task automatic set_pos(input integer p);
    integer h, dc, rot;
    bit s2d;
    h = code_h(p);
    dc = code_g(p);
    if (h != cur_h) begin
      // A new rotation makes runts at the gate's input: shut it first.
      clkEn = 1'b0;
      #(LINE_MAX + 12 * T_OUT);
      // Switch at a random point of the main clock cycle: whether the S2DSel
      // switch slips the quadrature divider depends on that instant, and the
      // bench's own timing would otherwise make the slip the same every time.
      #(urand() * T_MAIN);
      if (h % 2 == 0) begin
        rot = h / 2;
        s2d = 1'b1;
      end else begin
        rot = (h - 1) / 2;
        s2d = 1'b0;
      end
      q2Sel = rot[0];
      q4Sel = rot[1:0];
      q2S2D = s2d;
      q4S2D = s2d;
      gDctrl = therm64(dc);
      set_edge_sel;
      clkEn = 1'b1;
      cur_h = h;
      #(LINE_MAX + 60 * T_OUT);
    end else begin
      gDctrl = therm64(dc);
      set_edge_sel;
      #(40 * T_OUT);
    end
  endtask
  // Position p at its intended phase: position 0's measured phase plus
  // pos_ps(p), modulo the TX clock period. An S2DSel switch can slip the
  // quadrature divider by a main clock cycle (no reset), so a phase code alone
  // does not fix the phase: re-apply the code until the measured phase is
  // right.
  real ph0;
  integer slips = 0;
  task automatic reach_pos(input integer p);
    integer tries;
    real dph;
    tries = 0;
    do begin
      if (tries > 0) begin
        set_pos((p + ndc) % npos);
        cur_h = -1;
        slips++;
      end
      set_pos(p);
      if (p == 0 && tries == 0) ph0 = ph_meas;
      dph = wrap(ph_meas - ph0 - pos_ps(p));
      if (dph < 0.0) dph = -dph;
      tries++;
    end while (dph > 3.0 && tries < 16);
    if (dph > 3.0) $fatal(1, "could not reach position %0d's phase (%.2f ps, wanted %.2f)", p, ph_meas, ph0 + pos_ps(p) - ((ph0 + pos_ps(p) >= T_OUT) ? T_OUT : 0.0));
  endtask

  task automatic set_local(input integer i, input integer d);
    n_txd[i] = d;
    dctrl_l[i] = therm32(d);
  endtask

  // ---- Bring-up ----
  integer pll_edges = 0;
  always @(posedge pllClk) pll_edges++;
  real f_pll;
  integer fd;
  initial begin
    pllReset = 1'b1;
    pllAutoEn = 1'b0;
    pllCodeByp = 20'd@CODE_BYP@;
    pllDbias = 9'd@DBIAS@;
    mainClkSel = 2'd@MAINSEL@;
    txClkSel = (DIV == 1) ? 2'd1 : (DIV == 2) ? 2'd0 : 2'd3;
    q2Sel = 1'b0;
    q2S2D = 1'b1;
    q4Sel = 2'd0;
    q4S2D = 1'b1;
    gDctrl = '0;
    clkEn = 1'b0;
    edgeSel = 1'b0;
    gateRst = 1'b1;
    txRst = 1'b1;
    rxRst = 1'b1;
    txDctrlC = therm32(16);
    rxDctrl = therm32(n_rx);
    rxClkGateEn = 1'b1;
    ndc = int'($ceil((T_MAIN / 2.0) / TAP_G));
    npos = (DIV == 1) ? 65 : 2 * DIV * ndc;
    if (npos > MAXPOS) $fatal(1, "too many positions");

    // This run's skews and channel mismatches.
    s_txc = skew();
    d_txc = MU_TX + s_txc;
    for (int i = 0; i < NL; i++) begin
      s_txd[i] = skew();
      s_rx[i] = skew();
      m_ch[i] = (2.0 * urand() - 1.0) * CH_MM_UI * UI;
      d_txd[i] = MU_TX + s_txd[i];
      d_rx[i] = MU_RX + s_rx[i];
      d_chd[i] = CH + m_ch[i];
      set_local(i, 16);
      pad_seen[i] = 0;
      pad_bad[i] = 0;
    end

    // PLL: reset at the bypass code, then the loop from there.
    #(2.0e5);
    pllReset = 1'b0;
    #(1.0e5);
    pllAutoEn = 1'b1;
    #(@LOCK_US@ * 1.0e6);
    pll_edges = 0;
    #(1.0e6);
    f_pll = pll_edges;
    $display("@RATE@: PLL at %.1f MHz (target %.1f); UI %.2f ps; error window %.3f UI (guard %.2f ps a side); RJ %.3f / %.3f / %.3f ps rms (TX data / TX clock / RX arm)",
             f_pll, F_REF_MHZ * NDIV, UI, EYE_UI, GUARD, RJ_TXD, RJ_TXC, RJ_RX);
    if (f_pll < 0.998 * F_REF_MHZ * NDIV || f_pll > 1.002 * F_REF_MHZ * NDIV)
      $fatal(1, "PLL not locked");
    fd = $fopen("lanes.csv", "w");
    $fwrite(fd, "lane,skew_txd_ps,skew_rx_ps,skew_txc_ps,ch_mismatch_ps,ch_mismatch_ui\n");
    for (int i = 0; i < NL; i++)
      $fwrite(fd, "%0d,%.4f,%.4f,%.4f,%.4f,%.5f\n", i, s_txd[i], s_rx[i], s_txc, m_ch[i], m_ch[i] / UI);
    $fclose(fd);
    gateRst = 1'b0;
    txRst = 1'b0;
    rxRst = 1'b0;
    rj_txd = RJ_TXD;
    rj_txc = RJ_TXC;
    rj_rx = RJ_RX;
    #(2000.0);
    train();
    $display("TEST PASSED");
    $finish;
  end

  // ---- Training ----
  longint te_s [MAXPOS * NL];
  real mm_s [MAXPOS * NL];
  real ph_s [MAXPOS];
  function automatic real wrap(input real x);
    real y;
    y = x;
    while (y > T_OUT / 2.0) y -= T_OUT;
    while (y <= -T_OUT / 2.0) y += T_OUT;
    return y;
  endfunction

  // Log `nb` bits' margins per lane into `name`; returns the worst lane's
  // worst-case margin and the total timing errors.
  task automatic log_margins(input string name, input longint nb, output real worst, output longint errs);
    fdm = $fopen(name, "w");
    $fwrite(fdm, "lane,margin_l_ps,margin_r_ps\n");
    logging = 1'b1;
    count_bits(nb);
    logging = 1'b0;
    $fclose(fdm);
    worst = 1.0e9;
    errs = 0;
    for (int i = 0; i < NL; i++) begin
      if (tmin_l[i] < worst) worst = tmin_l[i];
      if (tmin_r[i] < worst) worst = tmin_r[i];
      errs += terr[i];
    end
  endtask

  // Back to position p at the phase measured there in the sweep (the S2DSel
  // switch can slip the quadrature divider).
  task automatic goto_pos(input integer p);
    integer tries;
    real dph;
    tries = 0;
    do begin
      if (tries > 0) begin
        set_pos((p + ndc) % npos);
        cur_h = -1;
      end
      set_pos(p);
      dph = wrap(ph_meas - ph_s[p]);
      if (dph < 0.0) dph = -dph;
      tries++;
    end while (dph > 3.0 && tries < 16);
    if (dph > 3.0) $fatal(1, "could not get back to position %0d's phase (%.2f vs %.2f ps)", p, ph_meas, ph_s[p]);
  endtask

  // Positions in order of measured phase relative to position p0.
  integer nsort;
  integer ord [MAXPOS];
  real rel [MAXPOS];
  task automatic sort_from(input integer p0);
    nsort = 0;
    for (int p = 0; p < npos; p++) begin
      int k;
      rel[p] = wrap(ph_s[p] - ph_s[p0]);
      k = nsort;
      while (k > 0 && rel[ord[k - 1]] > rel[p]) begin
        ord[k] = ord[k - 1];
        k--;
      end
      ord[k] = p;
      nsort++;
    end
  endtask
  // Lane i's error-free run (indices into ord) around position p0, and
  // whether it is bounded: an erroring position next to each end, no more
  // than GAP_MAX away in phase (at /1 the sweep does not cover a whole
  // period, so the wrapped ends are not neighbours).
  localparam real GAP_MAX = 3.0 * TAP_G;
  task automatic run_of(input integer p0, input integer i, output integer kl, output integer kr,
                        output bit bounded);
    integer kb;
    kb = 0;
    for (int k = 0; k < nsort; k++) if (ord[k] == p0) kb = k;
    kl = kb;
    kr = kb;
    while (kl > 0 && te_s[ord[kl - 1] * NL + i] == 0 && rel[ord[kl]] - rel[ord[kl - 1]] <= GAP_MAX) kl--;
    while (kr < nsort - 1 && te_s[ord[kr + 1] * NL + i] == 0 && rel[ord[kr + 1]] - rel[ord[kr]] <= GAP_MAX) kr++;
    bounded = kl > 0 && kr < nsort - 1 && te_s[ord[kl - 1] * NL + i] != 0 && te_s[ord[kr + 1] * NL + i] != 0 &&
              rel[ord[kl]] - rel[ord[kl - 1]] <= GAP_MAX && rel[ord[kr + 1]] - rel[ord[kr]] <= GAP_MAX;
  endtask

  task automatic train;
    integer bp;
    real bw, w, worst_pre, worst_post;
    longint e_pre, e_post;
    real cen [NL];
    integer dlt [NL];
    longint tot;

    // 1. Phase sweep, all lanes at once.
    fd = $fopen("sweep.csv", "w");
    $fwrite(fd, "pos,phase_h,gdl_code,pos_ps,phase_meas_ps,lane,timing_errors,bits,min_margin_l_ps,min_margin_r_ps,prbs_errors,prbs_bits\n");
    tot = 0;
    for (int p = 0; p < npos; p++) begin
      reach_pos(p);
      count_bits(BITS);
      ph_s[p] = ph_meas;
      for (int i = 0; i < NL; i++) begin
        te_s[p * NL + i] = terr[i];
        mm_s[p * NL + i] = (tmin_l[i] < tmin_r[i]) ? tmin_l[i] : tmin_r[i];
        tot += tbits[i];
        $fwrite(fd, "%0d,%0d,%0d,%.3f,%.3f,%0d,%0d,%0d,%.3f,%.3f,%0d,%0d\n", p, code_h(p), code_g(p), pos_ps(p),
                ph_meas, i, terr[i], tbits[i], tmin_l[i], tmin_r[i], perr[i], pbits[i]);
        if (terr[i] == 0 && perr[i] != 0)
          $fatal(1, "pos %0d lane %0d: no timing error but %0d PRBS7 errors", p, i, perr[i]);
      end
    end
    $fclose(fd);
    for (int i = 0; i < NL; i++)
      if (pad_bad[i] != 0) $fatal(1, "lane %0d: %0d of %0d pad transitions off the predicted bit boundaries", i, pad_bad[i], pad_seen[i]);

    // 2. Common position: all lanes error-free, largest worst-lane margin,
    // and every lane's error-free run around it bounded by errors on both
    // sides within the sweep (else its eye centre is unknown). Positions are
    // taken in order of measured phase relative to the candidate.
    bp = -1;
    bw = -1.0;
    for (int p = 0; p < npos; p++) begin
      bit ok;
      ok = 1'b1;
      w = 1.0e9;
      for (int i = 0; i < NL; i++) begin
        if (te_s[p * NL + i] != 0) ok = 1'b0;
        if (mm_s[p * NL + i] < w) w = mm_s[p * NL + i];
      end
      if (ok && w > bw) begin
        sort_from(p);
        for (int i = 0; i < NL; i++) begin
          integer kl, kr;
          bit bd;
          run_of(p, i, kl, kr, bd);
          if (!bd) ok = 1'b0;
        end
        if (ok) begin
          bw = w;
          bp = p;
        end
      end
    end
    if (bp < 0) $fatal(1, "no position error-free on all lanes with every lane's eye bounded");
    $display("@RATE@ sweep: %0d phase-code re-applications to undo divider slips", slips);
    $display("@RATE@ sweep: %0d positions x %0d bits x %0d lanes (%0d bits in all); common position %0d (phase %0d, global DL code %0d), worst-lane margin %.2f ps (%.3f UI)",
             npos, BITS, NL, tot, bp, code_h(bp), code_g(bp), bw, bw / UI);
    // Before the deskew: margins at the common position.
    goto_pos(bp);
    log_margins("margins_pre.csv", MARGIN_BITS, worst_pre, e_pre);
    $display("@RATE@ before deskew: worst-lane margin %.2f ps (%.3f UI), %0d timing errors in %0d bits per lane",
             worst_pre, worst_pre / UI, e_pre, MARGIN_BITS);

    // 3. Deskew: lane i's error-free run around the common position gives
    // its eye centre.
    sort_from(bp);
    fd = $fopen("deskew.csv", "w");
    $fwrite(fd, "lane,eye_left_ps,eye_right_ps,centre_ps,local_code\n");
    for (int i = 0; i < NL; i++) begin
      integer kl, kr;
      bit bd;
      run_of(bp, i, kl, kr, bd);
      cen[i] = (rel[ord[kl]] + rel[ord[kr]]) / 2.0;
      // Eye centre later than the common position: the data is late, so
      // take taps out of its local delay line.
      dlt[i] = -int'(cen[i] / T_DCDL_LSB);
      if (16 + dlt[i] > 32) dlt[i] = 16;
      if (16 + dlt[i] < 0) dlt[i] = -16;
      set_local(i, 16 + dlt[i]);
      $fwrite(fd, "%0d,%.3f,%.3f,%.3f,%0d\n", i, rel[ord[kl]], rel[ord[kr]], cen[i], 16 + dlt[i]);
    end
    $fclose(fd);
    #(40 * T_OUT);

    // After the deskew.
    log_margins("margins.csv", MARGIN_BITS, worst_post, e_post);
    $display("@RATE@ after deskew: worst-lane margin %.2f ps (%.3f UI), %0d timing errors in %0d bits per lane",
             worst_post, worst_post / UI, e_post, MARGIN_BITS);
    fd = $fopen("summary.csv", "w");
    $fwrite(fd, "rate,common_pos,phase_h,gdl_code,phase_meas_ps,ui_ps,guard_ps,t_out_ps,worst_margin_pre_ps,errors_pre,worst_margin_post_ps,errors_post,margin_bits,rj_txd_ps,rj_txc_ps,rj_rx_ps\n");
    $fwrite(fd, "@RATE@,%0d,%0d,%0d,%.3f,%.3f,%.3f,%.3f,%.3f,%0d,%.3f,%0d,%0d,%.4f,%.4f,%.4f\n", bp, code_h(bp), code_g(bp), ph_s[bp], UI,
            GUARD, T_OUT, worst_pre, e_pre, worst_post, e_post, MARGIN_BITS, RJ_TXD, RJ_TXC, RJ_RX);
    $fclose(fd);
    if (e_post != 0) $fatal(1, "errors after the deskew");
    dump_window();
  endtask
endmodule
"""
}

// Wired as on the chip: `ClockingTile`'s clock path, 16 TX data lanes and the
// TX clock lane, the RX clock lane and 16 RX data lanes, through the bench's
// clock tree arms and channels.
class SixteenLaneLinkHarness(r: LinkRate, run: MultiLaneRun) extends RawModule {
  implicit val includeDefaultModels: Boolean = true
  val nl = 16
  val bench = Module(new SixteenLaneLinkBench(r, run))
  val gen = Module(new MainClkSelCore)
  val line = Module(new GlobalDelayline)
  val gate = Module(new GlobalDelaylineGate)
  val txD = Seq.fill(nl)(Module(new VerilogTxLane))
  val txC = Module(new VerilogTxLane)
  val rxD = Seq.fill(nl)(Module(new VerilogRxDataLane))
  val rxC = Module(new VerilogRxClkLane)
  val s = r.settings
  val pllParams: Map[String, chisel3.experimental.Param] =
    if (run.pllPn)
      Map(
        "PN_EN" -> chisel3.experimental.IntParam(1),
        "PN_SEED" -> chisel3.experimental.IntParam(run.seed)
      )
    else Map.empty

  val pll = Module(new Pll8g(pllParams))
  require(!r.use12G, "the 16-lane link runs on the 8 GHz PLL")
  pll.io.clk_ref := bench.refClk
  pll.io.reset := bench.pllReset
  pll.io.auto_en := bench.pllAutoEn
  pll.io.kp := s.kp.U
  pll.io.ki := s.ki.U
  pll.io.code_init := s.codeInit.U
  pll.io.code_byp := bench.pllCodeByp
  pll.io.Dbias := bench.pllDbias
  pll.io.Dcoarse := s.dcoarse.U
  pll.io.Dcoarseb := (~s.dcoarse.U(6.W)).asUInt
  bench.pllClk := pll.io.clk_out

  gen.io.PLLclk_8G := pll.io.clk_out
  gen.io.PLLclk_12G := false.B.asClock
  gen.io.clk_bypass := false.B.asClock
  gen.io.mainClkSel := bench.mainClkSel
  gen.io.TxClkSel := bench.txClkSel
  gen.io.TxClkQSel := bench.txClkSel
  gen.io.TxClkQDiv2PhaseSel := bench.q2Sel
  gen.io.TxClkQDiv2PhaseS2DSel := bench.q2S2D
  gen.io.TxClkQDiv2PhaseS2DSel_B := !bench.q2S2D
  gen.io.TxClkQDiv4PhaseSel := bench.q4Sel
  gen.io.TxClkQDiv4PhaseS2DSel := bench.q4S2D
  gen.io.TxClkQDiv4PhaseS2DSel_B := !bench.q4S2D

  line.io.Dctrl := bench.gDctrl
  line.io.Vin := gen.io.TxClkQ
  gate.io.TxClk := gen.io.TxClk
  gate.io.TxClkQ := line.io.Vout
  gate.io.clkEn := bench.clkEn
  gate.io.clkGateEdgeSel := bench.edgeSel
  gate.io.rst := bench.gateRst
  bench.gateInTxClk := gen.io.TxClk
  bench.gateInTxClkQ := line.io.Vout
  bench.gateOutTxClk := gate.io.TxClk_out
  bench.gateOutTxClkQ := gate.io.TxClkQ_out

  // TX lanes: drivers on, equalizer off, corrector at mid code, not sensing.
  for (tx <- txD :+ txC) {
    tx.io.RESET := bench.txRst.asAsyncReset
    tx.io.ENP := ((1 << TxLane.DriverSegments) - 1).U
    tx.io.ENN := ((1 << TxLane.DriverSegments) - 1).U
    tx.io.ENP_EQ := 0.U
    tx.io.ENN_EQ := 0.U
    tx.io.en_n := ((BigInt(1) << Dcc.PullDownSwitches) - 1).U
    tx.io.en_p_b := 0.U
    tx.io.cap_sel := 0.U
    tx.io.cap_sel_b := 3.U
    tx.io.sense_en := false.B
    tx.io.sense_en_b := true.B
    tx.io.rdac_code := Dcc.RdacMid.U
    tx.io.cmp_swap := false.B
    tx.io.cmp_swap_b := true.B
    tx.io.cmp_clk := false.B
  }
  for ((tx, i) <- txD.zipWithIndex) {
    tx.io.CLK_IN_TX := bench.txLaneClkD(i).asClock
    tx.io.O_ST5 := bench.txO(16 * i + 15, 16 * i)
    tx.io.E_ST5 := bench.txE(16 * i + 15, 16 * i)
    tx.io.Dctrl := bench.txDctrlD(32 * i + 31, 32 * i)
  }
  bench.txClk16D := VecInit(txD.map(_.io.CLK16)).asUInt
  bench.txDoutD := VecInit(txD.map(_.io.D2D_TX)).asUInt
  // The clock lane sends its own clock: 1 while CLK is high, 0 while low.
  txC.io.CLK_IN_TX := bench.txLaneClkC
  txC.io.O_ST5 := "hFFFF".U
  txC.io.E_ST5 := 0.U
  txC.io.Dctrl := bench.txDctrlC
  bench.txDoutC := txC.io.D2D_TX

  for (rx <- rxD.map(_.io) :+ rxC.io) {
    rx.RESET := bench.rxRst.asAsyncReset
    rx.RES_ON := 0.U
    rx.VREF := 0.U
    rx.en_n := ((BigInt(1) << Dcc.PullDownSwitches) - 1).U
    rx.en_p_b := 0.U
    rx.cap_sel := 0.U
    rx.cap_sel_b := 3.U
    rx.sense_en := false.B
    rx.sense_en_b := true.B
    rx.rdac_code := Dcc.RdacMid.U
    rx.cmp_swap := false.B
    rx.cmp_swap_b := true.B
    rx.cmp_clk := false.B
  }
  rxC.io.D2D_RX := bench.rxDinC
  rxC.io.CLK_IN_RX := false.B.asClock
  rxC.io.Dctrl := 0.U
  rxC.io.clk_gate_en := bench.rxClkGateEn
  bench.rxClkOut := rxC.io.clkout
  for ((rx, i) <- rxD.zipWithIndex) {
    rx.io.D2D_RX := bench.rxDinD(i)
    rx.io.CLK_IN_RX := bench.rxLaneClk(i).asClock
    rx.io.Dctrl := bench.rxDctrl
  }
  bench.rxClk16 := VecInit(rxD.map(_.io.CLK16)).asUInt
  bench.rxO := VecInit(rxD.map(_.io.O_ST5)).asUInt
  bench.rxE := VecInit(rxD.map(_.io.E_ST5)).asUInt
}

object SixteenLaneLinkSpec {
  // 8 GHz PLL only, as OneLaneLinkSpec.
  val rates = OneLaneLinkSpec.rates
  def seed(i: Int) = 1 + 10 * i
  // ONELANE_SWEEP_BITS (per lane, per position), ONELANE_MARGIN_BITS;
  // ONELANE_JITTER=0 and ONELANE_PLL_PN=0 turn the jitter off.
  def env(k: String, d: String) = sys.env.getOrElse(k, d)
  // Default sweep bits 4096 / divide ratio: similar sim time at each rate.
  def sweepBits(r: LinkRate) =
    sys.env
      .get("ONELANE_SWEEP_BITS")
      .map(_.toDouble.toLong)
      .getOrElse(4096L / r.div)
  val marginBits = env("ONELANE_MARGIN_BITS", "1e5").toDouble.toLong
  val jitter = env("ONELANE_JITTER", "1") != "0"
  val pllPn = env("ONELANE_PLL_PN", "1") != "0"
  // ONELANE_TREE_CORNER=SS: the clock tree's ss_cworst_m40 jitter.
  val treeRjPs =
    if (env("ONELANE_TREE_CORNER", "TT").toUpperCase == "SS") 0.15 else 0.105
  def dir(r: LinkRate) = Utils.buildRoot / s"SixteenLaneLink_${r.name}"
}

class SixteenLaneLinkSpec extends AnyFunSpec {
  implicit val p: Parameters = Parameters.empty
  import SixteenLaneLinkSpec._

  describe("16-lane link: phase sweep, common position, per-lane deskew") {
    rates.zipWithIndex.foreach { case (r, i) =>
      it(
        s"should deskew all 16 lanes error-free at ${r.name} using Verilator"
      ) {
        Utils.simulate(
          new SixteenLaneLinkHarness(
            r,
            MultiLaneRun(
              seed(i),
              sweepBits(r),
              marginBits,
              jitter = jitter,
              pllPn = pllPn,
              treeRjPs = treeRjPs
            )
          ),
          Utils.writeVerilatorSimScript,
          dir(r)
        )
      }
    }
  }
}

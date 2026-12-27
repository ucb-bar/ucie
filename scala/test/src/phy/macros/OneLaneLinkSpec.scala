package edu.berkeley.cs.uciedigital.phy.macros

import chisel3._
import chisel3.experimental.ExtModule
import org.chipsalliance.cde.config.Parameters
import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.Utils
import edu.berkeley.cs.uciedigital.phy.macros.clocking._

/** One rate of the one-lane link: the PLL, its reference and divide ratio, the
  * TX clock ratio (`TxClkSel` /1, /2 or /4), and whether the main clock is the
  * 8 GHz PLL doubled (`mainClkSel` X2).
  */
case class LinkRate(
    name: String,
    use12G: Boolean,
    fRefMhz: Double,
    nDiv: Int,
    div: Int,
    lockUs: Double,
    x2: Boolean = false
) {
  def settings =
    if (use12G) ClockingTile.pll12Settings else ClockingTile.pll8Settings
}

/** One simulation of the link.
  *
  * @param seed
  *   draws the tree skew and the channel mismatch
  * @param bits
  *   bits counted at each sweep point
  * @param marginBits
  *   bits whose timing margins are logged at the best position (the bathtub's
  *   data)
  * @param jitter
  *   per-lane random jitter on the TX data, TX clock and RX clock arms (the
  *   component budget in the bench), else none
  * @param pllPn
  *   the PLL model's DCO phase noise on
  * @param treeRjPs
  *   clock tree branch random jitter, ps rms per edge (typical 0.1, slow 0.15)
  */
case class LinkRun(
    seed: Int,
    bits: Long,
    marginBits: Long = 100000,
    jitter: Boolean = true,
    pllPn: Boolean = true,
    treeRjPs: Double = 0.1
)

// One data lane of a forwarded-clock link, from the reference clock to the
// RX samplers, with both paths as on the chip:
//   ref -> PLL -> main_clk_sel_core -> global delay line (TxClkQ only)
//     -> global_delayline_gate -> clock tree arm
//       data:  -> TX data lane (PRBS7)  -> channel -> RX data lane (samples)
//       clock: -> TX clock lane (1010)  -> channel -> RX clock lane -> RX
//                 clock gate -> RX tree arm -> the RX data lane's sampling
//                 clock
//
// Each run draws, from its seed:
//   - the tree arms' skew, per lane: N(0, SIGMA), clipped to +/-0.5 ps, so no
//     two lanes differ by more than 1 ps (SIGMA 0.3 ps: a typical
//     per-lane tree mismatch, with the routing spread taken as trimmed);
//   - the data channel's delay against the clock channel's: uniform within
//     +/-0.08 UI.
//
// Bit errors. A received bit is good only if the RX sampling edge (inside the
// RX data lane, after its delay line and clock buffers) lands within the
// middle 0.785 UI of that bit as it arrives at the RX pad (a typical horizontal
// opening of the TX + channel eye), that is at least
// (1 - 0.785) / 2 UI from both of the bit's boundaries; otherwise the error
// counter goes up by one. The boundaries come from the TX data lane's clock
// edges and the known TX lane, driver and channel delays, cross-checked
// against every transition seen at the pad. PRBS7 (generated and checked
// here, self-synchronizing so the RX word boundary does not matter) checks
// in addition that the data come through the RX lane intact.
//
// The phase sweep: every TxClkQ position (phase code and global delay
// line), with the TX data lane's local delay line at mid code, BITS bits at
// each. The best position is the error-free one with the largest worst-case
// timing margin; there the margins of MARGIN_BITS bits are logged for the
// bathtub (shifting the sampling point by x moves every bit's left margin by
// +x and its right one by -x). Writes `sweep.csv`, `best.csv` and
// `margins.csv`.
class OneLaneLinkBench(r: LinkRate, run: LinkRun) extends ExtModule {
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
  val txLaneClkD = IO(Output(Clock()))
  val txLaneClkC = IO(Output(Clock()))
  val txRst = IO(Output(Bool()))
  val txO = IO(Output(UInt(16.W)))
  val txE = IO(Output(UInt(16.W)))
  val txDctrlD = IO(Output(UInt(32.W)))
  val txDctrlC = IO(Output(UInt(32.W)))
  val txClk16D = IO(Input(Bool()))
  val txDoutD = IO(Input(Bool()))
  val txDoutC = IO(Input(Bool()))
  val rxDinD = IO(Output(Bool()))
  val rxDinC = IO(Output(Bool()))
  val rxClkOut = IO(Input(Clock()))
  val rxLaneClk = IO(Output(Clock()))
  val rxRst = IO(Output(Bool()))
  val rxDctrl = IO(Output(UInt(32.W)))
  val rxClkGateEn = IO(Output(Bool()))
  val rxClk16 = IO(Input(Bool()))
  val rxO = IO(Input(UInt(16.W)))
  val rxE = IO(Input(UInt(16.W)))

  private val s = r.settings
  private val sv = OneLaneLinkBench.template
    .replace("@F_REF@", r.fRefMhz.toString)
    .replace("@NDIV@", r.nDiv.toString)
    .replace("@DIV@", r.div.toString)
    .replace("@MAINSEL@", if (r.use12G) "0" else if (r.x2) "2" else "1")
    .replace("@MULT@", if (r.x2) "2" else "1")
    .replace("@CODE_BYP@", s.codeByp.toString)
    .replace("@DBIAS@", s.dbias.toString)
    .replace("@LOCK_US@", r.lockUs.toString)
    .replace("@SEED@", run.seed.toString)
    .replace("@RATE@", r.name)
    .replace("@BITS@", run.bits.toString)
    .replace("@MARGIN_BITS@", run.marginBits.toString)
    .replace("@JIT@", if (run.jitter) "1" else "0")
    .replace("@J_TREE@", run.treeRjPs.toString)

  setInline("OneLaneLinkBench.sv", sv)
}

object OneLaneLinkBench {
  val template = """
module OneLaneLinkDelay #(parameter longint SEED = 64'd1) (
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

module OneLaneLinkBench(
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
  output txLaneClkD,
  output txLaneClkC,
  output reg txRst,
  output reg [15:0] txO,
  output reg [15:0] txE,
  output reg [31:0] txDctrlD,
  output reg [31:0] txDctrlC,
  input txClk16D,
  input txDoutD,
  input txDoutC,
  output rxDinD,
  output rxDinC,
  input rxClkOut,
  output rxLaneClk,
  output reg rxRst,
  output reg [31:0] rxDctrl,
  output reg rxClkGateEn,
  input rxClk16,
  input [15:0] rxO,
  input [15:0] rxE
);
  timeunit 1ps;
  timeprecision 1fs;

  localparam real F_REF_MHZ = @F_REF@;
  localparam integer NDIV = @NDIV@;
  localparam integer DIV = @DIV@;
  localparam integer MULT = @MULT@;                      // 2: X2 doubler
  localparam real T_MAIN = 1.0e6 / (F_REF_MHZ * NDIV * MULT);  // main clock period
  localparam real T_OUT = T_MAIN * DIV;                  // TX clock period
  localparam real UI = T_OUT / 2.0;                      // both edges carry a bit
  localparam real TAP_G = 1.6;   // global delay line, ps a tap (model)
  localparam real LINE_MAX = 1000.0;
  // TX_EDIT4_DCC / RX_EDIT_DCC model delays (their defaults).
  localparam real T_DCDL0 = 20.0;
  localparam real T_DCDL_LSB = 0.6;
  localparam real T_CLKBUF = 50.0;
  localparam real T_DRV = 30.0;
  // Clock tree arms and channel (nominal), skew and mismatch.
  localparam real MU_TX = 95.0;
  localparam real MU_RX = 95.0;
  localparam real CH = 50.0;
  localparam real SIGMA = 0.3;
  localparam real SKEW_CLIP = 0.5;
  localparam real CH_MM_UI = 0.08;
  localparam real TXQ_OFS = 0.0;  // systematic TXQ-vs-TX tree offset, if modelled
  // Random jitter per lane arm, ps rms per edge, root-sum-square of its parts
  // (typical corner, rounded). Each part is independent between arms; jitter
  // common to data and clock (reference, PLL, clock front end) comes from the
  // PLL model's phase noise instead.
  localparam integer JIT = @JIT@;
  // Clock tree branch: TX data and TX quadrature trees share no stage, so the
  // whole branch is uncorrelated between data and clock.
  localparam real J_TREE_TX = @J_TREE@, J_TREE_TXQ = @J_TREE@, J_TREE_RX = @J_TREE@;
  // Global delay line, local delay line, DCC, S2D.
  localparam real J_GDL = 0.35, J_LDL = 0.08, J_DCC = 0.02, J_S2D = 0.05;
  // Clock gate, and main_clk_sel_core after the TxClk / TxClkQ split, per arm.
  localparam real J_GATE_D = 0.25, J_GATE_C = 0.25;
  localparam real J_MCS_D = (DIV == 1) ? 0.2 : 0.4;
  localparam real J_MCS_C = (DIV == 1) ? 0.2 : 0.4;
  // TX final serializer + driver (both TX lanes); RX front end + sampler.
  localparam real J_SER = 0.04;
  localparam real J_SMP = 0.05;
  localparam real RJ_TXD = JIT * $sqrt(J_TREE_TX ** 2 + J_MCS_D ** 2 + J_GATE_D ** 2 + J_SER ** 2 + J_LDL ** 2 + J_DCC ** 2 + J_S2D ** 2);
  localparam real RJ_TXC = JIT * $sqrt(J_GDL ** 2 + J_MCS_C ** 2 + J_GATE_C ** 2 + J_TREE_TXQ ** 2 + J_SER ** 2 + J_LDL ** 2 + J_DCC ** 2 + J_S2D ** 2);
  localparam real RJ_RX = JIT * $sqrt(J_TREE_RX ** 2 + J_SMP ** 2 + J_LDL ** 2 + J_DCC ** 2 + J_S2D ** 2);
  // Bit-error window: the sampling edge must be within the middle EYE_UI.
  localparam real EYE_UI = 0.785;
  localparam real GUARD = (1.0 - EYE_UI) / 2.0 * UI;
  localparam longint BITS = @BITS@;
  localparam longint MARGIN_BITS = @MARGIN_BITS@;

  // Waveform: 200 ns at the best code, at the very end (Verilator traces
  // from $dumpvars to the finish and ignores $dumpoff, so it goes last).
  task automatic dump_window;
    $dumpfile("waveform.vcd");
    $dumpvars(1);
    #(200000.0);
  endtask

  // ---- Reference clock ----
  initial refClk = 1'b0;
  always #(5.0e5 / F_REF_MHZ) refClk = ~refClk;

  // ---- Clock tree arms and channel ----
  real d_txd = MU_TX, d_txc = MU_TX, d_chd = CH, d_chc = CH, d_rx = MU_RX;
  real rj_txd = 0.0, rj_txc = 0.0, rj_rx = 0.0, rj_ch = 0.0;
  OneLaneLinkDelay #(.SEED(64'd@SEED@ * 8 + 1)) u_txd (.in(gateOutTxClk), .d(d_txd), .rj(rj_txd), .out(txLaneClkD));
  OneLaneLinkDelay #(.SEED(64'd@SEED@ * 8 + 2)) u_txc (.in(gateOutTxClkQ), .d(d_txc), .rj(rj_txc), .out(txLaneClkC));
  OneLaneLinkDelay #(.SEED(64'd@SEED@ * 8 + 3)) u_chd (.in(txDoutD), .d(d_chd), .rj(rj_ch), .out(rxDinD));
  OneLaneLinkDelay #(.SEED(64'd@SEED@ * 8 + 4)) u_chc (.in(txDoutC), .d(d_chc), .rj(rj_ch), .out(rxDinC));
  OneLaneLinkDelay #(.SEED(64'd@SEED@ * 8 + 5)) u_rx (.in(rxClkOut), .d(d_rx), .rj(rj_rx), .out(rxLaneClk));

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
  integer n_txd = 16, n_rx = 16;  // local delay line codes (thermometer counts)

  // ---- PRBS7 (x^7 + x^6 + 1), sent on the TX data lane ----
  // Words are launched on the falling edge of the TX lane's CLK16 and taken
  // on its rising edge, O_ST5[k] then E_ST5[k].
  reg [6:0] lfsr = 7'h7F;
  always @(negedge txClk16D) begin
    for (int k = 0; k < 16; k++) begin
      logic b0, b1;
      b0 = lfsr[6] ^ lfsr[5];
      lfsr = {lfsr[5:0], b0};
      b1 = lfsr[6] ^ lfsr[5];
      lfsr = {lfsr[5:0], b1};
      txO[k] = b0;
      txE[k] = b1;
    end
  end

  // ---- Bit timing: is each sampling edge inside the middle 0.785 UI? ----
  // Bit boundaries at the RX pad, from the TX data lane's clock edges (each
  // one starts a bit): + delay line + clock buffers + driver + channel.
  real bq [$];   // boundaries, for the timing check
  real bq2 [$];  // the same, for the cross-check against the pad
  real sq [$];   // sampling instants
  bit counting = 1'b0, logging = 1'b0;
  integer fdm;
  longint terr = 0, tbits = 0, pad_seen = 0, pad_bad = 0;
  real tmin_l = 1.0e9, tmin_r = 1.0e9;  // smallest margins seen while counting
  always @(txLaneClkD) begin
    real b;
    b = $realtime + T_DCDL0 + T_DCDL_LSB * n_txd + T_CLKBUF + T_DRV + d_chd;
    bq.push_back(b);
    bq2.push_back(b);
    if (bq2.size() > 4096) void'(bq2.pop_front());
  end
  // The pad's transitions must each fall on a predicted boundary.
  // Checked while counting only: codes are settled then (a local delay line
  // code change can race an edge in the same time step).
  always @(rxDinD) begin
    while (bq2.size() != 0 && bq2[0] < $realtime - 0.05) void'(bq2.pop_front());
    if (counting) begin
      pad_seen++;
      if (bq2.size() == 0 || bq2[0] > $realtime + 0.05) pad_bad++;
    end
  end
  // Sampling edges (both: odd on rising, even on falling), after the RX
  // lane's delay line and clock buffers.
  always @(rxLaneClk) begin
    sq.push_back($realtime + T_DCDL0 + T_DCDL_LSB * n_rx + T_CLKBUF);
    // Check each sample whose bit's end is already known.
    while (sq.size() != 0 && bq.size() >= 2 && bq[bq.size() - 1] > sq[0]) begin
      real ml, mr;
      while (bq.size() >= 2 && bq[1] <= sq[0]) void'(bq.pop_front());
      if (bq[0] <= sq[0] && counting) begin
        ml = sq[0] - bq[0];
        mr = bq[1] - sq[0];
        tbits++;
        if (ml < GUARD || mr < GUARD) terr++;
        if (logging) $fwrite(fdm, "%.4f,%.4f\n", ml, mr);
        if (ml < tmin_l) tmin_l = ml;
        if (mr < tmin_r) tmin_r = mr;
      end
      void'(sq.pop_front());
    end
    if (bq.size() > 4096) void'(bq.pop_front());
  end

  // ---- RX: PRBS7 check ----
  // No word alignment needed: each bit must be the XOR of the bits 7 and 6
  // before it. A wrong or x bit counts once; the expected value goes into the
  // history in its place.
  longint perr = 0, pbits = 0;
  integer hv = 0;
  reg [6:0] hist = 7'h0;
  always @(posedge rxClk16) begin
    if (counting)
      for (int k = 0; k < 32; k++) begin
        logic b, ex;
        b = k[0] ? rxE[k >> 1] : rxO[k >> 1];
        if (hv >= 7) begin
          ex = hist[6] ^ hist[5];
          pbits++;
          if (b !== ex) perr++;
          hist = {hist[5:0], ex};
        end else begin
          hist = {hist[5:0], (b === 1'b1)};
          if (b === 1'b0 || b === 1'b1) hv++;
        end
      end
  end

  // Count `nb` bits (timing check) and the PRBS7 errors meanwhile.
  task automatic count_bits(input longint nb);
    @(posedge rxClk16);
    #1;
    hv = 0;
    perr = 0;
    pbits = 0;
    terr = 0;
    tbits = 0;
    tmin_l = 1.0e9;
    tmin_r = 1.0e9;
    counting = 1'b1;
    while (tbits < nb) @(posedge rxClk16);
    #1;
    counting = 1'b0;
  endtask

  // ---- clkGateEdgeSel from the phase at the gate (TxClkQuadratureSpec) ----
  real gdq [$];
  real gfq [$];
  real gqq [$];
  bit collecting = 1'b0;
  always @(posedge gateInTxClk) if (collecting) gdq.push_back($realtime);
  always @(negedge gateInTxClk) if (collecting) gfq.push_back($realtime);
  always @(posedge gateInTxClkQ) if (collecting) gqq.push_back($realtime);
  real m0, m1;
  // The measured phase of TxClkQ behind TxClk at the gate's input (mean over
  // the edges seen, 0 to T_OUT): the S2DSel switch can slip the quadrature
  // divider by a main clock cycle, so a code does not fix the phase.
  real ph_meas;
  task automatic set_edge_sel;
    real ph_sum;
    integer ph_n;
    integer j, jf;
    real ph, per, h, ph_ref, d;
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
        // the period, and a plain mean of them would land in between.
        if (ph_n == 0) ph_ref = ph;
        d = ph - ph_ref;
        while (d > T_OUT / 2.0) d -= T_OUT;
        while (d <= -T_OUT / 2.0) d += T_OUT;
        ph_sum += ph_ref + d;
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
  // Position p = h * ndc + dc: h half main clock cycles of rotation (/2, /4
  // only; TxClkQ lags by 2 * rotate + !S2DSel main clock half cycles, so an
  // odd h takes rotation (h - 1) / 2 with S2DSel low), dc global delay line
  // taps, ndc taps
  // covering half a main clock cycle. At /1 the phase code does nothing and
  // p is the tap count, 0 to 64.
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

  // ---- Bring-up ----
  integer pll_edges = 0;
  always @(posedge pllClk) pll_edges++;
  real f_pll, s_txd, s_txc, s_rx, m_ch;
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
    txDctrlD = therm32(16);
    txDctrlC = therm32(16);
    rxDctrl = therm32(n_rx);
    rxClkGateEn = 1'b1;
    txO = '0;
    txE = '0;
    ndc = int'($ceil((T_MAIN / 2.0) / TAP_G));
    npos = (DIV == 1) ? 65 : 2 * DIV * ndc;

    // This run's skew and channel mismatch.
    s_txd = skew();
    s_txc = skew();
    s_rx = skew();
    m_ch = (2.0 * urand() - 1.0) * CH_MM_UI * UI;
    d_txd = MU_TX + s_txd;
    d_txc = MU_TX + s_txc + TXQ_OFS;
    d_chd = CH + m_ch / 2.0;
    d_chc = CH - m_ch / 2.0;
    d_rx = MU_RX + s_rx;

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
    $display("@RATE@: seed @SEED@: skew TX data %0.2f, TX clock %0.2f, RX %0.2f ps; channel mismatch %0.2f ps (%0.3f UI)",
             s_txd, s_txc, s_rx, m_ch, m_ch / UI);
    if (f_pll < 0.998 * F_REF_MHZ * NDIV || f_pll > 1.002 * F_REF_MHZ * NDIV)
      $fatal(1, "PLL not locked");
    gateRst = 1'b0;
    txRst = 1'b0;
    rxRst = 1'b0;
    rj_txd = RJ_TXD;
    rj_txc = RJ_TXC;
    rj_rx = RJ_RX;
    #(2000.0);
    sweep();
    $display("TEST PASSED");
    $finish;
  end

  // ---- Phase sweep ----
  task automatic sweep;
    integer bi;
    integer pv [$];
    real mv [$];
    real phv [$];
    real dph;
    integer tries;
    longint tev [$];
    longint tot;
    fd = $fopen("sweep.csv", "w");
    $fwrite(fd, "pos,phase_h,gdl_code,pos_ps,phase_meas_ps,timing_errors,bits,min_margin_l_ps,min_margin_r_ps,prbs_errors,prbs_bits\n");
    tot = 0;
    for (int p = 0; p < npos; p++) begin
      set_pos(p);
      count_bits(BITS);
      tot += tbits;
      pv.push_back(p);
      phv.push_back(ph_meas);
      tev.push_back(terr);
      mv.push_back((tmin_l < tmin_r) ? tmin_l : tmin_r);
      $fwrite(fd, "%0d,%0d,%0d,%.3f,%.3f,%0d,%0d,%.3f,%.3f,%0d,%0d\n", p, code_h(p), code_g(p),
              pos_ps(p), ph_meas, terr, tbits, tmin_l, tmin_r, perr, pbits);
      // An error-free point by timing must also be error-free by PRBS7.
      if (terr == 0 && perr != 0)
        $fatal(1, "pos %0d: no timing error but %0d PRBS7 errors", p, perr);
    end
    $fclose(fd);
    if (pad_bad != 0) $fatal(1, "%0d of %0d pad transitions off the predicted bit boundaries", pad_bad, pad_seen);
    // Best: the error-free position with the largest worst-case timing
    // margin (the smaller of the sampling edge's distances to the bit's two
    // boundaries, over every bit counted there): the middle of an eye.
    bi = -1;
    for (int i = 0; i < pv.size(); i++)
      if (tev[i] == 0 && (bi < 0 || mv[i] > mv[bi])) bi = i;
    if (bi < 0) $fatal(1, "no error-free position in the sweep");
    fd = $fopen("best.csv", "w");
    $fwrite(fd, "pos,phase_h,gdl_code,pos_ps,phase_meas_ps,min_margin_ps,ui_ps,guard_ps,t_out_ps\n");
    $fwrite(fd, "%0d,%0d,%0d,%.3f,%.3f,%.3f,%.3f,%.3f,%.3f\n", pv[bi], code_h(pv[bi]), code_g(pv[bi]),
            pos_ps(pv[bi]), phv[bi], mv[bi], UI, GUARD, T_OUT);
    $fclose(fd);
    $display("@RATE@ sweep: %0d positions x %0d bits (%0d bits in all); pad transitions %0d, all on predicted boundaries",
             pv.size(), BITS, tot, pad_seen);
    $display("@RATE@ sweep: best pos %0d (phase %0d, global DL code %0d); worst-case margin %.2f ps (%.3f UI)",
             pv[bi], code_h(pv[bi]), code_g(pv[bi]), mv[bi], mv[bi] / UI);
    // Every bit's margins at the best position, for the bathtub. Back at its
    // code, the quadrature divider may have slipped: re-apply the code (by
    // way of another phase step) until the measured phase is the sweep's.
    tries = 0;
    do begin
      if (tries > 0) begin
        set_pos((pv[bi] + ndc) % npos);
        cur_h = -1;
      end
      set_pos(pv[bi]);
      dph = ph_meas - phv[bi];
      while (dph > T_OUT / 2.0) dph -= T_OUT;
      while (dph <= -T_OUT / 2.0) dph += T_OUT;
      if (dph < 0.0) dph = -dph;
      tries++;
    end while (dph > 3.0 && tries < 16);
    if (dph > 3.0) $fatal(1, "could not get back to the best position's phase (%.2f vs %.2f ps)", ph_meas, phv[bi]);
    $display("@RATE@: back at the best position's phase after %0d tries", tries);
    fdm = $fopen("margins.csv", "w");
    $fwrite(fdm, "margin_l_ps,margin_r_ps\n");
    logging = 1'b1;
    count_bits(MARGIN_BITS);
    logging = 1'b0;
    $fclose(fdm);
    $display("@RATE@: %0d bits' margins at the best position in margins.csv; %0d timing errors there", tbits, terr);
    if (terr != 0) $fatal(1, "errors at the best position");
    dump_window();
  endtask

endmodule
"""
}

// Wired as on the chip: `ClockingTile`'s clock path, then one TX data lane and
// the TX clock lane, the RX clock lane with the RX clock gate and one RX data
// lane, through the bench's clock tree arms and channel.
class OneLaneLinkHarness(r: LinkRate, run: LinkRun) extends RawModule {
  implicit val includeDefaultModels: Boolean = true
  val bench = Module(new OneLaneLinkBench(r, run))
  val gen = Module(new MainClkSelCore)
  val line = Module(new GlobalDelayline)
  val gate = Module(new GlobalDelaylineGate)
  val txD = Module(new VerilogTxLane)
  val txC = Module(new VerilogTxLane)
  val rxD = Module(new VerilogRxDataLane)
  val rxC = Module(new VerilogRxClkLane)
  val rxGate = Module(new ClkSyncGateRst)
  val s = r.settings
  // DCO phase noise on (the model's -113 dBc/Hz white at 100 MHz, -6 dBc/Hz
  // flicker at 10 kHz): common to the data and clock paths, so only what
  // differs over their delay difference reaches the sampler.
  val pllParams: Map[String, chisel3.experimental.Param] =
    if (run.pllPn)
      Map(
        "PN_EN" -> chisel3.experimental.IntParam(1),
        "PN_SEED" -> chisel3.experimental.IntParam(run.seed)
      )
    else Map.empty

  val pllClk = if (r.use12G) {
    val pll = Module(new Pll12g(pllParams))
    pll.io.clk_ref := bench.refClk
    pll.io.reset := bench.pllReset
    pll.io.auto_en := bench.pllAutoEn
    pll.io.kp := s.kp.U
    pll.io.ki := s.ki.U
    pll.io.code_init := s.codeInit.U
    pll.io.code_byp := bench.pllCodeByp
    pll.io.Dbias := bench.pllDbias
    pll.io.clk_out
  } else {
    val pll = Module(new Pll8g(pllParams))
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
    pll.io.clk_out
  }
  bench.pllClk := pllClk

  gen.io.PLLclk_8G := (if (r.use12G) false.B.asClock else pllClk)
  gen.io.PLLclk_12G := (if (r.use12G) pllClk else false.B.asClock)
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
  for (tx <- Seq(txD, txC)) {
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
  txD.io.CLK_IN_TX := bench.txLaneClkD
  txD.io.O_ST5 := bench.txO
  txD.io.E_ST5 := bench.txE
  txD.io.Dctrl := bench.txDctrlD
  bench.txClk16D := txD.io.CLK16
  bench.txDoutD := txD.io.D2D_TX
  // The clock lane sends its own clock: 1 while CLK is high, 0 while low.
  txC.io.CLK_IN_TX := bench.txLaneClkC
  txC.io.O_ST5 := "hFFFF".U
  txC.io.E_ST5 := 0.U
  txC.io.Dctrl := bench.txDctrlC
  bench.txDoutC := txC.io.D2D_TX

  for (rx <- Seq(rxD.io, rxC.io)) {
    rx.RESET := bench.rxRst.asAsyncReset
    rx.RES_ON := 0.U
    rx.VREF := RxDataLane.VrefUnterminated.U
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
  // The RX clock gate, on the TX gate's reset as on the chip.
  rxGate.io.clk_in := rxC.io.CLK_OUT
  rxGate.io.enable := bench.rxClkGateEn
  rxGate.io.rst := bench.gateRst
  bench.rxClkOut := rxGate.io.clk_gated
  rxD.io.D2D_RX := bench.rxDinD
  rxD.io.CLK_IN_RX := bench.rxLaneClk
  rxD.io.Dctrl := bench.rxDctrl
  bench.rxClk16 := rxD.io.CLK16
  bench.rxO := rxD.io.O_ST5
  bench.rxE := rxD.io.E_ST5
}

object OneLaneLinkSpec {
  val rates = Seq(
    LinkRate("16G_8GHz_div1", false, 100.0, 80, 1, 15.0),
    LinkRate("8G_8GHz_div2", false, 100.0, 80, 2, 15.0),
    LinkRate("4G_8GHz_div4", false, 100.0, 80, 4, 15.0)
  )
  // 32 Gb/s: the 8 GHz PLL doubled to 16 GHz by main_clk_sel_core's X2, /1.
  val ratesX2 = Seq(
    LinkRate("32G_8GHz_x2_div1", false, 100.0, 80, 1, 15.0, x2 = true)
  )
  // The 12 GHz PLL (Dbias at its knee, 100 MHz x 120): 24, 12 and 6 Gb/s at
  // /1, /2, /4. It locks in 25-45 us, so the bench waits 60.
  val rates12 = Seq(
    LinkRate("24G_12GHz_div1", true, 100.0, 120, 1, 60.0),
    LinkRate("12G_12GHz_div2", true, 100.0, 120, 2, 60.0),
    LinkRate("6G_12GHz_div4", true, 100.0, 120, 4, 60.0)
  )
  def seed(i: Int) = 1 + 10 * i
  // Bit counts and jitter from the environment, so long runs need no edit:
  // ONELANE_SWEEP_BITS (per sweep point); ONELANE_JITTER=0 and
  // ONELANE_PLL_PN=0 turn the jitter off.
  def env(k: String, d: String) = sys.env.getOrElse(k, d)
  val sweepBits = env("ONELANE_SWEEP_BITS", "4096").toDouble.toLong
  val jitter = env("ONELANE_JITTER", "1") != "0"
  val pllPn = env("ONELANE_PLL_PN", "1") != "0"
  // ONELANE_TREE_CORNER=SS: the clock tree's slow-corner jitter.
  val treeRjPs =
    if (env("ONELANE_TREE_CORNER", "TT").toUpperCase == "SS") 0.15 else 0.1
  def dir(r: LinkRate, what: String) =
    Utils.buildRoot / s"OneLaneLink_${what}_${r.name}"
}

// The phase sweep, which finds the best TxClkQ position and logs the
// bathtub's data there.
class OneLaneLinkSpec extends AnyFunSpec {
  implicit val p: Parameters = Parameters.empty
  import OneLaneLinkSpec._

  describe("one-lane link, phase sweep (phase code x global delay line)") {
    (rates ++ ratesX2 ++ rates12).zipWithIndex.foreach { case (r, i) =>
      it(
        s"should find an error-free best position and log its margins at ${r.name} using Verilator"
      ) {
        Utils.simulate(
          new OneLaneLinkHarness(
            r,
            LinkRun(
              seed(i),
              sweepBits,
              jitter = jitter,
              pllPn = pllPn,
              treeRjPs = treeRjPs
            )
          ),
          Utils.writeVerilatorSimScript,
          dir(r, "phase")
        )
      }
    }
  }
}

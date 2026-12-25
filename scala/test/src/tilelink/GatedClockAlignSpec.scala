package edu.berkeley.cs.uciedigital.tilelink

import org.scalatest.funspec.AnyFunSpec
import org.chipsalliance.cde.config.Parameters
import edu.berkeley.cs.uciedigital.Utils

/** One two-die run of the gated-clock procedure (bring-up guide, step 11).
  *
  * `ofsA` and `ofsB` move each die's global delay line fixed delay from the
  * model's (`GatedAlign.modelLineDelayPs`), as process, voltage and temperature
  * move it on silicon: TxClkQ's lag behind TxClk moves by the same amount at
  * every setting.
  */
case class GatedAlignCase(
    name: String,
    ofsA: Double,
    ofsB: Double,
    // Program the shipped 34 taps and edge select 1 instead of the pick, with
    // no sweep: the link must not come up (with `strobeWords`, not carry
    // traffic at 16 GT/s).
    useDefault: Boolean = false,
    // Program the pick as rate table entry 0 (the reset clocking, /1) with
    // `clkPhaseFromTable`, instead of the direct registers.
    viaTable: Boolean = false,
    // Both dies opt into strobe mode in ACTIVE with this many words of
    // postamble. MBINIT then runs at 4 GT/s from rate table entry 0, checked
    // first with the gated check, and the link trains to 16 GT/s on entry 3,
    // which takes the pick (swept with alternating parks, as ACTIVE parks).
    strobeWords: Option[Int] = None,
    // With `strobeWords`: the software trainer instead of the hardware tuner.
    // It owns the 16 GT/s phase, so entry 3 carries none: the bench checks
    // that its phase still puts every ACTIVE burst's first edge in its first
    // UI.
    swTrainer: Boolean = false,
    // The least distance, in ps, the gate's race may be from the chosen
    // setting, at the gate's pins.
    raceFloorPs: Double = 10.0,
    // MBINIT at 4 GT/s from rate table entry 0: the sweep covers the even
    // coarse codes, and the pick goes in entry 0. The link then trains to 16
    // GT/s, its clock running free.
    mbinitDiv4: Boolean = false,
    // A die whose run the procedure must flag as cut by the end of the line:
    // no setting at this rate is a centre.
    expectLineEnd: Set[Char] = Set.empty
)

object GatedAlign {

  /** The behavioral delay line's fixed delay and tap (`global_delayline_v6`).
    */
  val modelLineDelayPs: Double = 825.0
  val tapPs: Double = 1.6

  /** The sweep: every other tap at coarse phase 0 (inert at /1). */
  val step: Int = 2

  /** The /4 sweep: the even coarse codes in delay order, every eighth tap. */
  val div4Codes: Seq[Int] = Seq(0, 6, 4, 2)
  val div4TapStep: Int = 8
  val div4Taps: Seq[Int] = 0 until 64 by div4TapStep

  /** /4 off 8 GHz: the UI, the TX period, and two coarse steps. */
  val div4UiPs: Double = 250.0
  val div4PeriodPs: Double = 500.0
  val div4CodeStepPs: Double = 125.0

  /** Repeats of the gated check at the chosen setting, each with the gate
    * reopened after a divider restart.
    */
  val verifyReps: Int = 3

  /** REPAIRCLK's lags at 16 GT/s over the bench's channel, modulo a UI: see
    * `ga_repair_taps`. Measured from REPAIRCLK's sample report at the data
    * phase (track 8.1 ps after an edge, P clock 7.5 ps before one, both lags
    * 78.1 ps).
    */
  val repairLagA: Double = 25.75
  val repairLagB: Double = 51.75

  /** Paths into each die. */
  def die(d: Char): String = s"TwoDieSimTop.harness.die${d}_ucieTL"

  /** The lag the model gives at /1 off the 8 GHz bypass clock: the line's delay
    * plus half a period for its inversion, modulo the period.
    */
  def lagPs(ofs: Double, taps: Int): Double = {
    val t = 125.0
    val l = (modelLineDelayPs + ofs + taps * tapPs + t / 2) % t
    if (l < 0) l + t else l
  }

  /** A reference copy of the generated `gate_check_pick`, to check the
    * SystemVerilog one against.
    */
  def pick(running: BigInt, g0: BigInt, g1: BigInt, step: Int): BigInt = {
    def runOf(g: BigInt): (Int, Int) = {
      var (len, start, bestLen, bestStart) = (0, 0, 0, 0)
      for (t <- 0 until 64 if t % step == 0) {
        if (g.testBit(t)) {
          if (len == 0) start = t
          len += 1
          if (len > bestLen) { bestLen = len; bestStart = start }
        } else len = 0
      }
      (bestLen, bestStart)
    }
    val (l0, s0) = runOf(g0)
    val (l1, s1) = runOf(g1)
    val (edge, len, start) = if (l0 > l1) (0, l0, s0) else (1, l1, s1)
    if (len == 0) BigInt(0)
    else {
      val first = start
      val last = start + (len - 1) * step
      val mid = start + ((len - 1) * step) / 2
      def end(p: Int, inLine: Boolean): Int =
        if (!inLine) Codegen.gatePickEndLine
        else if (running.testBit(p)) Codegen.gatePickEndRace
        else Codegen.gatePickEndData
      val low = end(first - step, first >= step)
      val high = end(last + step, last + step <= 63)
      (BigInt(mid) << Codegen.gatePickTapsLsb) |
        (BigInt(edge) << Codegen.gatePickEdgeBit) |
        (BigInt(last - first) << Codegen.gatePickWidthLsb) |
        (BigInt(low) << Codegen.gatePickLowEndLsb) |
        (BigInt(high) << Codegen.gatePickHighEndLsb) |
        (BigInt(1) << Codegen.gatePickFoundBit)
    }
  }

  def field(p: BigInt, lsb: Int, bits: Int): Int =
    ((p >> lsb) & ((BigInt(1) << bits) - 1)).toInt

  /** Per die `d`: the TX gate's inputs, where the bench measures the lag and
    * how close each TxClkQ rise comes to the TxClk edge the selected edge
    * select's flop changes on (a rise for 0, a fall for 1). The model's gate
    * has no setup or hold, so this is the margin silicon's race would eat.
    */
  def gateItems(d: Char): String = {
    val g = s"${die(d)}.phy.clkTile.txClkGate"
    s"""
realtime gate_${d}_rise = -1.0e9, gate_${d}_fall = -1.0e9, gate_${d}_period = 1.0e9;
realtime gate_${d}_lag = -1.0, gate_${d}_race = 1.0e9;
bit gate_${d}_watch = 1'b0;
always @(posedge $g.TxClk) begin
  if (gate_${d}_rise > 0.0) gate_${d}_period = $$realtime - gate_${d}_rise;
  gate_${d}_rise = $$realtime;
end
always @(negedge $g.TxClk) gate_${d}_fall = $$realtime;
always @(posedge $g.TxClkQ) begin
  realtime x, m;
  gate_${d}_lag = $$realtime - gate_${d}_rise;
  x = $g.clkGateEdgeSel ? $$realtime - gate_${d}_fall : gate_${d}_lag;
  m = x < gate_${d}_period - x ? x : gate_${d}_period - x;
  if (gate_${d}_watch && m < gate_${d}_race) gate_${d}_race = m;
end
"""
  }

  /** Per die `d`: each burst the partner sends after a park, at `d`'s RX valid
    * tile, in MBINIT (REPAIRVAL to REPAIRMB), MBTRAIN and ACTIVE. A rise on the
    * pad more than 4 UI after the last sampling edge starts a burst, and the
    * tile's next sampling edge must come within the burst's first UI, at least
    * `floor` before its end (`floor` capped at a quarter UI). The UI is half
    * the TX clock period, measured at the gate's input. With
    * `hold_data_check_in_sweep`, bursts while either die is in DATATRAINCENTER1
    * are left out: the software trainer sweeps bad phases there on purpose.
    * LINKSPEED and ACTIVE then check the phase it settles on.
    */
  def burstItems(d: Char, floorPs: Double): String = {
    val p = s"bs_$d"
    val rxv = s"${die(d)}.phy.rxvalid.verilogBlackBox"
    val ltsm = s"${die(d)}.controller.ucieDigital_logicalPhy.ltsm"
    val g = s"${die(d)}.phy.clkTile.txClkGate"
    s"""
realtime ${p}_t0 = -1.0e9, ${p}_clk = -1.0e9, ${p}_tx = -1.0e9, ${p}_ui = 1.0e9;
realtime ${p}_margin = 1.0e9;
int ${p}_n = 0, ${p}_late = 0, ${p}_close = 0;
bit ${p}_open = 1'b0;
always @(posedge $g.TxClk) begin
  if (${p}_tx > 0.0) ${p}_ui = ($$realtime - ${p}_tx) / 2.0;
  ${p}_tx = $$realtime;
end
function automatic bit ${p}_state_ok(input [4:0] s);
  if (hold_data_check_in_sweep && (`LTSM_A.io_currentState == 5'h0f || `LTSM_B.io_currentState == 5'h0f))
    return 1'b0;
  return (s >= 5'h05 && s <= 5'h07) || (s >= 5'h08 && s <= 5'h13) || s == 5'h17;
endfunction
always @($rxv.D2D_RX)
  if ($rxv.D2D_RX === 1'b1 && ${p}_state_ok($ltsm.io_currentState) &&
      $$realtime - ${p}_clk > 4.0 * ${p}_ui) begin
    ${p}_t0 = $$realtime;
    ${p}_open = 1'b1;
  end
always @($rxv.clk) begin
  if (${p}_open) begin
    realtime dt, lim;
    ${p}_open = 1'b0;
    dt = $$realtime - ${p}_t0;
    lim = ${p}_ui / 4.0 < $floorPs ? ${p}_ui / 4.0 : $floorPs;
    if (${p}_ui - dt < ${p}_margin) ${p}_margin = ${p}_ui - dt;
    if (dt >= ${p}_ui) ${p}_late++;
    else if (${p}_ui - dt < lim) ${p}_close++;
    if (${p}_n < 3 || dt >= ${p}_ui - lim)
      $$display("  %0.3f us: burst %0d at $d in LTSM 0x%0h: first sample %0.1f ps into it, UI %0.1f ps%s",
                $$realtime / 1e6, ${p}_n, $ltsm.io_currentState, dt, ${p}_ui,
                dt >= ${p}_ui ? ", after its first UI" : (${p}_ui - dt < lim ? ", too close to its end" : ""));
    ${p}_n++;
  end
  ${p}_clk = $$realtime;
end
"""
  }
}

/** The procedure on two dies at the reset clocking (/1 off the 8 GHz bypass
  * pin, 16 GT/s), each die's line moved by its case's offset. See
  * [[GatedClockAlignSpec]].
  */
class GatedAlignTestDriver(c: GatedAlignCase) extends TwoDieTestDriver {
  override def desiredName: String = s"GatedAlign_${c.name}"
  override def timeoutCycles: Int = 2500000

  val numLanes = UcieTLParams().numLanes
  private val n = Codegen.gateCheckPackets
  private val st = GatedAlign.step
  private val floor = sampleFloorPs

  private def defparams: String =
    Seq('A' -> c.ofsA, 'B' -> c.ofsB)
      .map { case (d, o) =>
        f"defparam ${GatedAlign.die(d)}.phy.clkTile.txDelayLine.OFS_PS = ${GatedAlign.modelLineDelayPs + o}%.2f;"
      }
      .mkString("\n")

  private def topItems: String = s"""
// Each die's line fixed delay, as silicon moves it
$defparams

${GatedAlign.gateItems('A')}
${GatedAlign.gateItems('B')}
${GatedAlign.burstItems('A', floor)}
${GatedAlign.burstItems('B', floor)}

// The lag at each gate against the model's: the line's delay, its
// inversion's half period, modulo the period, at /1.
task automatic ga_check_lag(input string d, input real lag, input real ofs, input int taps);
  real want, diff;
  want = ${GatedAlign.modelLineDelayPs} + ofs + taps * ${GatedAlign.tapPs} + 62.5;
  while (want >= 125.0) want = want - 125.0;
  diff = lag - want;
  if (diff > 62.5) diff = diff - 125.0;
  if (diff < -62.5) diff = diff + 125.0;
  $$display("ga_lag %s %0.2f ps at %0d taps, the model with the line moved %0.1f ps gives %0.2f", d, lag, taps, ofs, want);
  if (diff > 0.5 || diff < -0.5) $$fatal(1, "die %s's lag is not the moved line's: the offset did not take", d);
endtask

// One point of the procedure on both dies at once, each TX at its own
// setting: `reps` times, each with the gate reopened behind a divider
// restart. `ab` is whether every repeat of A's TX arrived whole at B, `ba`
// the reverse. The generated report prints each verdict; the bench reads the
// same counts to sweep on.
task automatic ga_point(input [63:0] e_a, input [63:0] c_a, input [63:0] t_a, input [63:0] e_b,
                        input [63:0] c_b, input [63:0] t_b, input [63:0] gating, input int reps,
                        output bit ab, output bit ba);
  bit ok_ab, ok_ba;
  ab = 1'b1;
  ba = 1'b1;
  for (int r = 0; r < reps; r++) begin
    fork
      dieA.set_fwd_clk_phase(e_a, c_a, t_a);
      dieB.set_fwd_clk_phase(e_b, c_b, t_b);
    join
    fork
      dieA.gate_check_rx_arm($n);
      dieB.gate_check_rx_arm($n);
    join
    fork
      dieA.gate_check_tx_send($n, gating);
      dieB.gate_check_tx_send($n, gating);
    join
    fork
      dieB.gate_check_report(100000 + gating * 10000 + e_a * 1000 + c_a * 100 + t_a, $n);
      dieA.gate_check_report(200000 + gating * 10000 + e_b * 1000 + c_b * 100 + t_b, $n);
    join
    fork
      dieB.ga_whole($n, ok_ab);
      dieA.ga_whole($n, ok_ba);
    join
    fork
      dieA.gate_check_tx_done();
      dieB.gate_check_tx_done();
    join
    ab = ab & ok_ab;
    ba = ba & ok_ba;
  end
endtask

// The sweep's points, in delay order: coarse code, taps, and the mask bit.
int ga_np;
int ga_pc[64], ga_pt[64], ga_pb[64];

// The sweep, both directions at once: each point once with the clock running
// (`gating` 0) and once gated at each edge select.
task automatic ga_sweep(input [63:0] gating, output reg [63:0] run_ab, output reg [63:0] g0_ab,
                        output reg [63:0] g1_ab, output reg [63:0] run_ba, output reg [63:0] g0_ba,
                        output reg [63:0] g1_ba);
  bit ab, ba;
  run_ab = 0; g0_ab = 0; g1_ab = 0; run_ba = 0; g0_ba = 0; g1_ba = 0;
  for (int i = 0; i < ga_np; i++) begin
    int c, t, b;
    c = ga_pc[i];
    t = ga_pt[i];
    b = ga_pb[i];
    ga_point(1, c, t, 1, c, t, 0, 1, ab, ba);
    run_ab[b] = ab;
    run_ba[b] = ba;
    ga_point(0, c, t, 0, c, t, gating, 1, ab, ba);
    g0_ab[b] = ab;
    g0_ba[b] = ba;
    ga_point(1, c, t, 1, c, t, gating, 1, ab, ba);
    g1_ab[b] = ab;
    g1_ba[b] = ba;
  end
  $$display("ga_masks AB %h %h %h BA %h %h %h", run_ab, g0_ab, g1_ab, run_ba, g0_ba, g1_ba);
  for (int k = 0; k < 6; k++) begin
    string row;
    reg [63:0] m;
    m = k == 0 ? run_ab : k == 1 ? g0_ab : k == 2 ? g1_ab : k == 3 ? run_ba : k == 4 ? g0_ba : g1_ba;
    row = "";
    for (int i = 0; i < ga_np; i++) row = {row, m[ga_pb[i]] ? "#" : "."};
    $$display("  %s %s: %s", k < 3 ? "A->B" : "B->A",
              k % 3 == 0 ? "running      " : k % 3 == 1 ? "gated, edge 0" : "gated, edge 1", row);
  end
endtask

// At /4 the coarse codes span the TX period, so the points close a circle:
// the line starts after a point that fails at both edge selects. `idx` is
// the picked point.
task automatic ga_rot_pick(input string d, input reg [63:0] run, input reg [63:0] g0, input reg [63:0] g1,
                           output reg [63:0] p, output int idx);
  int r;
  reg [63:0] rr, r0, r1;
  r = 0;
  for (int i = 0; i < ga_np; i++)
    if (!g0[i] && !g1[i]) begin
      r = (i + 1) % ga_np;
      break;
    end
  rr = 0;
  r0 = 0;
  r1 = 0;
  for (int i = 0; i < ga_np; i++) begin
    rr[i] = run[(i + r) % ga_np];
    r0[i] = g0[(i + r) % ga_np];
    r1[i] = g1[(i + r) % ga_np];
  end
  p = dieA.gate_check_pick(rr, r0, r1, 1);
  idx = (((p >> `GATE_PICK_TAPS_LSB) & 64'h7f) + r) % ga_np;
  $$display("ga_rot %s %0d %h", d, r, p);
  // Divided by 4 a sample's place is known only to half a UI (section 1.4),
  // so with a data edge below the run, take the point a quarter UI above
  // that edge, as step 9 places a /4 phase, not the run's middle. Delays
  // from the nominal tap and coarse step; the point is a swept one.
  begin
    int mid, width, first, lo, best;
    real edge_d, target, bd;
    mid = (p >> `GATE_PICK_TAPS_LSB) & 64'h7f;
    width = (p >> `GATE_PICK_WIDTH_LSB) & 64'h7f;
    lo = (p >> `GATE_PICK_LOW_END_LSB) & 64'h3;
    first = mid - width / 2;
    if (lo == `GATE_PICK_END_DATA && first > 0) begin
      edge_d = (ga_rot_delay(first - 1, r) + ga_rot_delay(first, r)) / 2.0;
      target = edge_d + ${GatedAlign.div4UiPs / 4};
      best = first;
      bd = 1.0e9;
      for (int j = first; j <= first + width; j++)
        if ((ga_rot_delay(j, r) - target) * (ga_rot_delay(j, r) - target) < bd) begin
          bd = (ga_rot_delay(j, r) - target) * (ga_rot_delay(j, r) - target);
          best = j;
        end
      idx = (best + r) % ga_np;
      $$display("ga_quarter %s: data edge at %0.1f ps, point %0d at %0.1f ps", d, edge_d, idx, ga_rot_delay(best, r));
    end
  end
endtask

// A /4 point's nominal delay in the rotated line: 125 ps a code in delay
// order, 1.6 ps a tap, past the circle's end for the points wrapped round.
function automatic real ga_rot_delay(input int j, input int r);
  int o;
  o = (j + r) % ga_np;
  return (o / ${GatedAlign.div4Taps.length}) * ${GatedAlign.div4CodeStepPs} + ga_pt[o] * ${GatedAlign.tapPs} +
         (o < r ? ${GatedAlign.div4PeriodPs} : 0.0);
endfunction

// The /4 setting on die A whose lag at the gate is `want`: the even code and
// taps nearest it, measured.
task automatic ga_match_lag(input real want, output int c, output int t);
  real best, l0, d;
  best = 1.0e9;
  c = 0;
  t = 0;
  for (int k = 0; k < 8; k += 2) begin
    dieA.set_fwd_clk_phase(1, k, 0);
    #(2000);
    l0 = gate_A_lag;
    d = want - l0;
    while (d < 0.0) d = d + ${GatedAlign.div4PeriodPs};
    while (d >= ${GatedAlign.div4PeriodPs}) d = d - ${GatedAlign.div4PeriodPs};
    for (int tt = 0; tt < 64; tt++) begin
      real e;
      e = d - tt * ${GatedAlign.tapPs};
      if (e < 0.0) e = -e;
      if (e < best) begin
        best = e;
        c = k;
        t = tt;
      end
    end
  end
  $$display("ga_match_lag %0.1f ps: coarse %0d, %0d taps, %0.1f ps off", want, c, t, best);
endtask

// The pick's fields, printed for the host log.
function automatic string ga_end_name(input int k);
  if (k == `GATE_PICK_END_RACE) return "race";
  if (k == `GATE_PICK_END_DATA) return "data edge";
  return "line end";
endfunction
task automatic ga_show_pick(input string d, input reg [63:0] p, output int taps, output int sel);
  int width, lo, hi;
  taps = (p >> `GATE_PICK_TAPS_LSB) & 64'h7f;
  sel = (p >> `GATE_PICK_EDGE_BIT) & 64'h1;
  width = (p >> `GATE_PICK_WIDTH_LSB) & 64'h7f;
  lo = (p >> `GATE_PICK_LOW_END_LSB) & 64'h3;
  hi = (p >> `GATE_PICK_HIGH_END_LSB) & 64'h3;
  $$display("ga_pick %s %h: %0d taps at edge select %0d, run %0d taps wide (%0.1f ps), ends %s and %s", d, p, taps, sel, width,
            width * ${GatedAlign.tapPs}, ga_end_name(lo), ga_end_name(hi));
  if (((p >> `GATE_PICK_FOUND_BIT) & 64'h1) == 0) $$fatal(1, "no point passed for die %s's TX", d);
endtask

// REPAIRCLK's own phase (section 8.5), from the lag measured at the gate. In
// REPAIRCLK each die samples its partner's track and P clock pattern on its
// own TX quadrature clock, so its track samples move with its own lag and its
// P clock samples with the two dies' difference. At 16 GT/s over this channel
// the data phase leaves them about 8 ps from an edge; these lags, modulo a UI
// (A ${GatedAlign.repairLagA}, B ${GatedAlign.repairLagB} ps), put every one about 18 ps clear. The bench
// sets them for MBINIT's first state; the procedure is not about them.
task automatic ga_repair_taps(input real lag, input int taps, input real target, output int rt);
  real shift;
  shift = target - lag;
  while (shift > 31.25) shift = shift - 62.5;
  while (shift < -31.25) shift = shift + 62.5;
  rt = taps + $$rtoi(shift / ${GatedAlign.tapPs} + (shift >= 0.0 ? 0.5 : -0.5));
  if (rt > 63) rt = rt - 39;
  if (rt < 0) rt = rt + 39;
endtask

task automatic ga_report_bursts();
  $$display("ga_bursts A %0d %0d %0d %0.1f B %0d %0d %0d %0.1f", bs_A_n, bs_A_late, bs_A_close, bs_A_margin,
            bs_B_n, bs_B_late, bs_B_close, bs_B_margin);
  $$display("  bursts from B at A: %0d, %0d after their first UI, %0d too close to its end, least %0.1f ps before its end",
            bs_A_n, bs_A_late, bs_A_close, bs_A_margin);
  $$display("  bursts from A at B: %0d, %0d after their first UI, %0d too close to its end, least %0.1f ps before its end",
            bs_B_n, bs_B_late, bs_B_close, bs_B_margin);
endtask
"""

  private def dieItems: String = """
// Whether the last gated-clock check was whole, from the counts
// `gate_check_report` reads: the bench's own copy of the verdict.
task automatic ga_whole(input [63:0] n, output bit ok);
  reg [63:0] pk, e, ovf;
  `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, pk);
  `READ_UCIE(regDrv, `RX_TEST_FIFO_OVERFLOW, ovf);
  ok = pk >= n && ovf == 0;
  for (int l = 0; l <= `TRACK_LANE && ok; l++) begin
    `READ_UCIE(regDrv, `RX_BIT_ERRORS + l * `RX_BIT_ERRORS_WIDTH, e);
    if (e != 0) ok = 1'b0;
  end
endtask
"""

  private def body: String = {
    val strobe = c.strobeWords.isDefined
    // ACTIVE parks high and low in turn, so the trained rate's sweep does too
    val gating = if (strobe) 2 else 1
    val sb = new StringBuilder
    sb.append(s"""
begin : gated_align
  reg [63:0] run_ab, g0_ab, g1_ab, run_ba, g0_ba, g1_ba, pick_a, pick_b;
  int ta, ea, ca, tb, eb, cb;
  bit ab, ba, up_a, up_b;
  ca = 0;
  cb = 0;
  $$display("== lines moved: A ${c.ofsA} ps, B ${c.ofsB} ps");
  // The sweep crosses the data edges on purpose; the bench judges the pick.
  data_sampling_hold = 1'b1;
  fork
    begin dieA.setup_ucie(); dieA.seed_lfsrs(); end
    begin dieB.setup_ucie(); dieB.seed_lfsrs(); end
  join

  // The shipped setting first: 34 taps, edge select 1.
  ga_point(${Codegen.digitalClkGateEdgeSel}, 0, ${Codegen.digitalGlobalDelayTaps},
           ${Codegen.digitalClkGateEdgeSel}, 0, ${Codegen.digitalGlobalDelayTaps}, $gating, 1, ab, ba);
  #(2000);
  ga_check_lag("A", gate_A_lag, ${c.ofsA}, ${Codegen.digitalGlobalDelayTaps});
  ga_check_lag("B", gate_B_lag, ${c.ofsB}, ${Codegen.digitalGlobalDelayTaps});
  $$display("ga_default AB %0d BA %0d", ab, ba);
""")
    if (c.mbinitDiv4)
      sb.append(s"""
  // MBINIT's rate here: 4 GT/s, /4 off the bypass pin, and entry 0's shipped
  // phase, coarse 0, 25 taps, edge select 1
  fork
    dieA.set_main_clk(64'd3, 64'd2);
    dieB.set_main_clk(64'd3, 64'd2);
  join
  ga_point(1, 0, 25, 1, 0, 25, 1, 1, ab, ba);
  $$display("ga_default4 AB %0d BA %0d", ab, ba);
  // Every even coarse code, then the odd ones would follow on silicon (one
  // slips the divider); every eighth tap. In delay order: each even code is
  // 125 ps earlier, so 0, 6, 4, 2.
  ga_np = ${GatedAlign.div4Codes.length * GatedAlign.div4Taps.length};
  for (int k = 0; k < ${GatedAlign.div4Codes.length}; k++)
    for (int j = 0; j < ${GatedAlign.div4Taps.length}; j++) begin
      int codes[${GatedAlign.div4Codes.length}] = '{${GatedAlign.div4Codes
          .mkString(", ")}};
      ga_pc[k * ${GatedAlign.div4Taps.length} + j] = codes[k];
      ga_pt[k * ${GatedAlign.div4Taps.length} + j] = j * ${GatedAlign.div4TapStep};
      ga_pb[k * ${GatedAlign.div4Taps.length} + j] = k * ${GatedAlign.div4Taps.length} + j;
    end
  ga_sweep($gating, run_ab, g0_ab, g1_ab, run_ba, g0_ba, g1_ba);
  begin
    int ia, ib;
    ga_rot_pick("A", run_ab, g0_ab, g1_ab, pick_a, ia);
    ga_rot_pick("B", run_ba, g0_ba, g1_ba, pick_b, ib);
    ca = ga_pc[ia];
    ta = ga_pt[ia];
    ea = (pick_a >> `GATE_PICK_EDGE_BIT) & 64'h1;
    cb = ga_pc[ib];
    tb = ga_pt[ib];
    eb = (pick_b >> `GATE_PICK_EDGE_BIT) & 64'h1;
    $$display("ga_pick4 A coarse %0d taps %0d edge %0d B coarse %0d taps %0d edge %0d", ca, ta, ea, cb, tb, eb);
  end
""")
    else if (c.useDefault)
      sb.append(s"""
  ta = ${Codegen.digitalGlobalDelayTaps};
  ea = ${Codegen.digitalClkGateEdgeSel};
  tb = ta;
  eb = ea;
""")
    else
      sb.append(s"""
  // Every other tap at coarse phase 0, inert at /1; mask bit t for t taps
  ga_np = ${64 / st};
  for (int i = 0; i < ga_np; i++) begin
    ga_pc[i] = 0;
    ga_pt[i] = i * $st;
    ga_pb[i] = i * $st;
  end
  ga_sweep($gating, run_ab, g0_ab, g1_ab, run_ba, g0_ba, g1_ba);
  // A's TX is scored at B, B's at A
  pick_a = dieA.gate_check_pick(run_ab, g0_ab, g1_ab, $st);
  pick_b = dieB.gate_check_pick(run_ba, g0_ba, g1_ba, $st);
  ga_show_pick("A", pick_a, ta, ea);
  ga_show_pick("B", pick_b, tb, eb);
""")
    sb.append(s"""
  // The chosen setting, checked again with every repeat reopening the gate,
  // and the samples' margins checked from here on.
  data_sampling_hold = 1'b0;
  // The race margin watches the chosen setting alone, from its first apply
  fork
    dieA.set_fwd_clk_phase(64'(ea), 64'(ca), 64'(ta));
    dieB.set_fwd_clk_phase(64'(eb), 64'(cb), 64'(tb));
  join
  #(2000);
  gate_A_watch = 1'b1;
  gate_B_watch = 1'b1;
  ga_point(ea, ca, ta, eb, cb, tb, $gating, ${GatedAlign.verifyReps}, ab, ba);
  $$display("ga_verify AB %0d BA %0d", ab, ba);
""")
    if (strobe)
      sb.append(s"""
  ga_point(ea, ca, ta, eb, cb, tb, 1, ${GatedAlign.verifyReps}, ab, ba);
  $$display("ga_verify_low AB %0d BA %0d", ab, ba);
""")
    sb.append(s"""
  #(2000);
  gate_A_watch = 1'b0;
  gate_B_watch = 1'b0;
""")
    if (!c.mbinitDiv4)
      sb.append(s"""
  ga_check_lag("A", gate_A_lag, ${c.ofsA}, ta);
  ga_check_lag("B", gate_B_lag, ${c.ofsB}, tb);
""")
    sb.append(s"""
  $$display("ga_race A %0.1f B %0.1f", gate_A_race, gate_B_race);
""")
    if (!c.useDefault)
      sb.append("""
  if (!(ab && ba)) $fatal(1, "the chosen setting did not pass the gated check on every repeat");
""")
    if (strobe) {
      // MBINIT at 4 GT/s on entry 0's shipped phase, checked the same way
      // first, on the direct registers, before the table takes over
      sb.append(s"""
  // MBINIT's rate: 4 GT/s, /4 off the bypass pin, at entry 0's phase
  fork
    dieA.set_main_clk(64'd3, 64'd2);
    dieB.set_main_clk(64'd3, 64'd2);
  join
  data_sampling_hold = 1'b1;
  ga_point(1, 0, 25, 1, 0, 25, 1, ${GatedAlign.verifyReps}, ab, ba);
  data_sampling_hold = 1'b0;
  $$display("ga_mbinit_4 AB %0d BA %0d", ab, ba);
  if (!(ab && ba)) $$fatal(1, "entry 0's phase did not pass the gated check at 4 GT/s");
""")
      val entry3 =
        if (c.swTrainer)
          ("64'd0", "64'd0", "64'd0", "64'd0")
        else ("64'(ta)", "64'(ea)", "64'(tb)", "64'(eb)")
      sb.append(s"""
  // The rate table: entry 0 at 4 GT/s, entry 3 at 16 GT/s${
          if (c.swTrainer) " with no phase (the trainer's)"
          else " with the pick"
        }
  fork
    begin
      ${
          if (c.swTrainer) ""
          else "dieA.write_reg(`CLK_PHASE_FROM_TABLE, 64'h1);"
        }
      dieA.set_rate_cfg_with_phase(64'd0, 64'd3, 64'd2, 64'd0, 64'd0, 64'd25, 64'd1);
      dieA.set_rate_cfg_with_phase(64'd3, 64'd3, 64'd0, 64'd0, 64'd0, ${entry3._1}, ${entry3._2});
      dieA.set_freq_sel_auto(64'd1);
    end
    begin
      ${
          if (c.swTrainer) ""
          else "dieB.write_reg(`CLK_PHASE_FROM_TABLE, 64'h1);"
        }
      dieB.set_rate_cfg_with_phase(64'd0, 64'd3, 64'd2, 64'd0, 64'd0, 64'd25, 64'd1);
      dieB.set_rate_cfg_with_phase(64'd3, 64'd3, 64'd0, 64'd0, 64'd0, ${entry3._3}, ${entry3._4});
      dieB.set_freq_sel_auto(64'd1);
    end
  join
  #(20000);
  $$display("  tiles: A /%0d %0d taps edge %0d, B /%0d %0d taps edge %0d",
            1 << `TILE_A.TxClkDiv, $$countones(`TILE_A.PhaseSel), `TILE_A.ClkGateEdgeSel,
            1 << `TILE_B.TxClkDiv, $$countones(`TILE_B.PhaseSel), `TILE_B.ClkGateEdgeSel);
  if (`TILE_A.TxClkDiv != 2 || `TILE_B.TxClkDiv != 2 || $$countones(`TILE_A.PhaseSel) != 25)
    $$fatal(1, "entry 0 is not on the tiles");
""")
      if (c.swTrainer)
        sb.append(s"""
  // Software training with strobe mode: each die opts in, then runs the
  // generated bring-up, whose trainer moves the 16 GT/s phase.
  hold_data_check_in_sweep = 1'b1;
  fork
    begin dieA.set_strobe_in_active(64'd${c.strobeWords.get}); dieA.setup_ucie_digital_sw_trained(64'd3); end
    begin dieB.set_strobe_in_active(64'd${c.strobeWords.get}); dieB.setup_ucie_digital_sw_trained(64'd3); end
  join
  wait_link_up(64'd1200000000, up_a, up_b);
""")
      else
        sb.append(s"""
  dieA.ctrl_strobe = 1'b1;
  dieB.ctrl_strobe = 1'b1;
  dieA.ctrl_strobe_words = 64'd${c.strobeWords.get};
  dieB.ctrl_strobe_words = 64'd${c.strobeWords.get};
""")
    } else if (c.mbinitDiv4)
      sb.append("""
  // REPAIRCLK's phases (section 8.5): B's line is the model's, and entry 0's
  // shipped phase leaves REPAIRCLK's samples well clear on such a pair, so B
  // keeps it and A takes the setting whose lag matches B's there.
  data_sampling_hold = 1'b1;
  begin
    int rc, rt;
    real lb;
    dieB.set_fwd_clk_phase(1, 0, 25);
    #(2000);
    lb = gate_B_lag;
    ga_match_lag(lb, rc, rt);
    dieA.set_repair_clk_phase(64'd1, 64'(rc), 64'(rt), 64'd1);
    dieB.set_repair_clk_phase(64'd1, 64'd0, 64'd25, 64'd1);
    $display("  REPAIRCLK phases: A coarse %0d %0d taps, B coarse 0 25 taps", rc, rt);
  end
  fork
    dieA.set_fwd_clk_phase(64'(ea), 64'(ca), 64'(ta));
    dieB.set_fwd_clk_phase(64'(eb), 64'(cb), 64'(tb));
  join
  data_sampling_hold = 1'b0;
  // Entry 0 at 4 GT/s with the pick, the table in charge of the phase, and
  // entry 3 at 16 GT/s with the shipped phase: the clock runs free there
  fork
    begin
      dieA.write_reg(`CLK_PHASE_FROM_TABLE, 64'h1);
      dieA.set_rate_cfg_with_phase(64'd0, 64'd3, 64'd2, 64'd0, 64'(ca), 64'(ta), 64'(ea));
      dieA.set_rate_cfg_with_phase(64'd3, 64'd3, 64'd0, 64'd0, 64'd0, 64'd34, 64'd1);
      dieA.set_freq_sel_auto(64'd1);
    end
    begin
      dieB.write_reg(`CLK_PHASE_FROM_TABLE, 64'h1);
      dieB.set_rate_cfg_with_phase(64'd0, 64'd3, 64'd2, 64'd0, 64'(cb), 64'(tb), 64'(eb));
      dieB.set_rate_cfg_with_phase(64'd3, 64'd3, 64'd0, 64'd0, 64'd0, 64'd34, 64'd1);
      dieB.set_freq_sel_auto(64'd1);
    end
  join
  #(20000);
  $display("  tiles from entry 0: A /%0d coarse %0d %0d taps edge %0d, B /%0d coarse %0d %0d taps edge %0d",
           1 << `TILE_A.TxClkDiv, `TILE_A.TxClkPhase, $countones(`TILE_A.PhaseSel), `TILE_A.ClkGateEdgeSel,
           1 << `TILE_B.TxClkDiv, `TILE_B.TxClkPhase, $countones(`TILE_B.PhaseSel), `TILE_B.ClkGateEdgeSel);
  if (`TILE_A.TxClkDiv != 2 || $countones(`TILE_A.PhaseSel) != ta || `TILE_A.TxClkPhase != ca)
    $fatal(1, "the tiles do not have entry 0's phase");
""")
    else if (c.viaTable)
      sb.append("""
  // Entry 0 is the reset clocking (/1 off the bypass pin) with the pick, the
  // table in charge of the phase: applied at once, and again at each apply
  // of rate 0.
  fork
    begin
      dieA.write_reg(`CLK_PHASE_FROM_TABLE, 64'h1);
      dieA.set_rate_cfg_with_phase(64'd0, 64'd3, 64'd0, 64'd0, 64'd0, 64'(ta), 64'(ea));
      dieA.set_freq_sel_auto(64'd1);
    end
    begin
      dieB.write_reg(`CLK_PHASE_FROM_TABLE, 64'h1);
      dieB.set_rate_cfg_with_phase(64'd0, 64'd3, 64'd0, 64'd0, 64'd0, 64'(tb), 64'(eb));
      dieB.set_freq_sel_auto(64'd1);
    end
  join
  #(20000);
  $display("  tiles from entry 0: A %0d taps edge %0d, B %0d taps edge %0d",
           $countones(`TILE_A.PhaseSel), `TILE_A.ClkGateEdgeSel, $countones(`TILE_B.PhaseSel), `TILE_B.ClkGateEdgeSel);
  if ($countones(`TILE_A.PhaseSel) != ta || `TILE_A.ClkGateEdgeSel != ea ||
      $countones(`TILE_B.PhaseSel) != tb || `TILE_B.ClkGateEdgeSel != eb)
    $fatal(1, "the tiles do not have entry 0's phase");
""")
    else
      sb.append("""
  // The direct registers: what `setup_ucie_digital` leaves alone
  fork
    dieA.set_fwd_clk_phase(64'(ea), 64'd0, 64'(ta));
    dieB.set_fwd_clk_phase(64'(eb), 64'd0, 64'(tb));
  join
""")
    if (!strobe && !c.mbinitDiv4)
      sb.append(s"""
  // REPAIRCLK runs at 16 GT/s here too, on its own phase
  begin
    int ra, rb;
    ga_repair_taps(gate_A_lag, ta, ${GatedAlign.repairLagA}, ra);
    ga_repair_taps(gate_B_lag, tb, ${GatedAlign.repairLagB}, rb);
    $$display("  REPAIRCLK phases: A %0d taps, B %0d taps", ra, rb);
    dieA.set_repair_clk_phase(64'd1, 64'd0, 64'(ra), 64'(ea));
    dieB.set_repair_clk_phase(64'd1, 64'd0, 64'(rb), 64'(eb));
  end
""")
    if (!c.swTrainer) {
      // Plain at the reset clocking: the tuner capped, the controller
      // believing 4 GT/s, as `setup_ucie_digital` leaves it. With the table
      // and strobe mode: trained to 16 GT/s by the hardware tuner.
      val fullRate = if (strobe || c.mbinitDiv4) 1 else 0
      sb.append(s"""
  // The hand-over, step 12's items on both dies together
  dieA.ctrl_full_rate = $fullRate;
  dieB.ctrl_full_rate = $fullRate;
  fork
    dieA.ctrl_prepare();
    dieB.ctrl_prepare();
  join
  dieA.ctrl_handover(1'b0);
  dieB.ctrl_handover(1'b0);
  dieA.ctrl_start();
  wait_link_up(64'd1200000000, up_a, up_b);
""")
    }
    sb.append("""
  status("after training");
  ga_report_bursts();
""")
    if (c.useDefault && strobe)
      sb.append("""
  // The shipped 16 GT/s phase in entry 3 on these lines: MBINIT at 4 GT/s is
  // fine, but from MBTRAIN.VALTRAINCENTER on the clock parks at 16 GT/s and
  // the first edge after a park trails A's bursts. Training or traffic fails.
  begin
    bit ok;
    reg [63:0] rate;
    ok = 1'b0;
    dieA.read_reg(`FREQ_SEL_OBSERVED, rate);
    if (up_a && up_b)
      traffic_gapped(2, 64'ha000_0000_0000_0000, 64'hb000_0000_0000_0000, 300e3, 15e6, ok);
    ga_report_bursts();
    $display("ga_strobe_default up A %0d B %0d at rate %0d, traffic %0d", up_a, up_b, rate, ok);
    if (up_a && up_b && ok && rate == 3)
      $fatal(1, "the shipped 16 GT/s phase carried strobe-mode traffic on lines it fails on");
    if (bs_A_late == 0 && bs_B_late == 0) $fatal(1, "strobe mode failed, but every burst's first UI was sampled");
  end
""")
    else if (c.useDefault)
      sb.append("""
  // The shipped setting on these lines: the first edge after a park trails
  // each MBINIT burst, and the link must not come up.
  if (up_a || up_b) $fatal(1, "the link came up on the shipped setting");
  $display("ga_trainerrors A %0d B %0d", trainerrors_a, trainerrors_b);
  if (trainerrors_a == 0 && trainerrors_b == 0)
    $fatal(1, "neither die reached TRAINERROR");
  if (bs_A_late == 0 && bs_B_late == 0)
    $fatal(1, "the link failed, but every burst's first UI was sampled");
""")
    else {
      sb.append("""
  if (!(up_a && up_b)) $fatal(1, "link training did not bring both dies up");
""")
      if (strobe)
        sb.append(s"""
  expect_clock_mode(1);
  begin
    bit ok;
    traffic_gapped(8, 64'ha000_0000_0000_0000, 64'hb000_0000_0000_0000, 300e3, 15e6, ok);
    if (!ok) $$fatal(1, "a transfer hung in strobe mode");
  end
  check_fwd_clock(1);
  $$display("  16 GT/s phase: A %0d taps edge %0d, B %0d taps edge %0d",
            $$countones(`TILE_A.PhaseSel), `TILE_A.ClkGateEdgeSel, $$countones(`TILE_B.PhaseSel), `TILE_B.ClkGateEdgeSel);
  ga_report_bursts();
""")
      else
        sb.append("""
  traffic(8, 64'ha000_0000_0000_0000, 64'hb000_0000_0000_0000);
""")
      sb.append("""
  if (bs_A_n == 0 || bs_B_n == 0) $fatal(1, "no burst after a park was seen");
  if (bs_A_late != 0 || bs_B_late != 0 || bs_A_close != 0 || bs_B_close != 0)
    $fatal(1, "a burst's first sample missed its first UI, or came too close to its end");
""")
    }
    sb.append("end\n")
    sb.toString
  }

  setStimulus(
    desiredName,
    body,
    dieItems = ControllerTwoDieTestDriver.dieItems(numLanes) + dieItems,
    topItems = ControllerTwoDieTestDriver.topItems(numLanes) + topItems
  )
}

/** The gated-clock procedure (bring-up guide, step 11) between two dies, with
  * each die's global delay line fixed delay moved as silicon moves it. At 16
  * GT/s (/1 off the 8 GHz bypass pin) each case sweeps every other tap at both
  * edge selects with the gated check, and with the clock running, on both dies
  * at once, picks each TX's setting with the generated `gate_check_pick`,
  * checks it three times more with the gate reopened each time, programs it,
  * hands both dies to the UCIe controller and carries traffic. The bench checks
  * that the moved line took (the lag at each gate), the gate's race margin at
  * the pick, the samples' margins, and that every burst after a park has its
  * first sample inside its first UI with margin. The shipped 34 taps and edge
  * select 1 are checked at each offset too, and programmed in one case, where
  * the link must fail at REPAIRMB.
  *
  * With 89 ps from the forwarded clock's bump to the RX samplers, more than a
  * UI at 16 GT/s, only edge select 1 with a lag over half a period passes
  * (section 1.2): its run starts at that edge select's race and ends at a data
  * edge, so its middle is about 16 ps from the race.
  *
  * At 4 GT/s the sweep also covers the even coarse codes, for rate table entry
  * 0, where MBINIT runs when the table is in charge. With strobe mode in ACTIVE
  * the procedure runs again at 16 GT/s, the trained rate, for entry 3; the
  * shipped phase there loses bursts.
  */
class GatedClockAlignSpec extends AnyFunSpec {
  implicit val p: Parameters = Parameters.empty

  def simulate(c: GatedAlignCase): os.Path = {
    val workDir = Utils.buildRoot / s"GatedAlign_${c.name}"
    val probe = workDir / "probe.tcl"
    os.makeDir.all(workDir)
    os.write.over(probe, s"run ${2500000L * 2000 + 1000000}\n")
    Utils.simulate(
      new TwoDieSimTop(new GatedAlignTestDriver(c), channelDelayPs = 40.0),
      // The sweep samples on data edges on purpose: random bits there, as on
      // silicon. The pick's margins are checked, not assumed.
      Utils.writeXrunSimScriptWith(probe, Seq("RX_APERTURE_RANDOM")),
      workDir
    )
    workDir
  }

  /** The log's checks the bench cannot make: every generated verdict agrees
    * with the masks the bench swept on, and the SystemVerilog pick with the
    * reference copy.
    */
  def checkLog(dir: os.Path, c: GatedAlignCase): Unit = {
    val lines = os.read.lines(dir / "sim" / "xrun.log")
    def hex(s: String) = BigInt(s, 16)
    val verdicts = lines.flatMap { l =>
      val w = l.trim.split("\\s+")
      if (w.length == 6 && w(0) == "gate_check") Some(w(1).toInt -> w(2).toInt)
      else None
    }
    assert(verdicts.nonEmpty, "no gate_check lines in the log")
    val default = lines.find(_.startsWith("ga_default ")).get.trim.split("\\s+")
    println(s"shipped setting whole: A->B ${default(2)}, B->A ${default(4)}")
    if (c.useDefault) {
      // A's line fails the shipped setting in every such case; B's too when
      // both are moved past it
      assert(
        default(2) == "0" && (c.strobeWords.isDefined || default(4) == "0"),
        "the gated check passed the shipped setting on lines it fails on"
      )
      return
    }
    val masks = lines.find(_.startsWith("ga_masks")).get.trim.split("\\s+")
    val (runAb, g0Ab, g1Ab) = (hex(masks(2)), hex(masks(3)), hex(masks(4)))
    val (runBa, g0Ba, g1Ba) = (hex(masks(6)), hex(masks(7)), hex(masks(8)))
    // The sweep's verdicts, in order: per tap, running, edge 0, edge 1, each
    // direction. Each reporting die prints the partner's TX.
    val gating = if (c.strobeWords.isDefined) 2 else 1
    // Each point: coarse code, taps, mask bit
    val points =
      if (c.mbinitDiv4)
        for (
          (code, k) <- GatedAlign.div4Codes.zipWithIndex;
          (t, j) <- GatedAlign.div4Taps.zipWithIndex
        ) yield (code, t, k * GatedAlign.div4Taps.length + j)
      else (0 until 64 by GatedAlign.step).map(t => (0, t, t))
    for (
      (dir, run, g0, g1) <- Seq(
        (1, runAb, g0Ab, g1Ab),
        (2, runBa, g0Ba, g1Ba)
      );
      (code, t, b) <- points;
      (g, e, m) <- Seq((0, 1, run), (gating, 0, g0), (gating, 1, g1))
    ) {
      val tag = dir * 100000 + g * 10000 + e * 1000 + code * 100 + t
      val v = verdicts.filter(_._1 == tag).map(_._2)
      assert(v.nonEmpty, s"no verdict for tag $tag")
      // The model has no race, so every run of a point agrees
      assert(
        v.forall(_ == (if (m.testBit(b)) 1 else 0)),
        s"tag $tag: the generated verdicts $v disagree with the bench's mask"
      )
    }
    if (c.mbinitDiv4) {
      val d4 = lines.find(_.startsWith("ga_default4")).get.trim.split("\\s+")
      println(s"/4 shipped entry 0 whole: A->B ${d4(2)}, B->A ${d4(4)}")
      println(lines.find(_.startsWith("ga_pick4")).get)
      // The procedure moved A, whose shipped entry fails here
      assert(d4(2) == "0", "the shipped entry 0 passed on A's line")
    } else
      for (
        (d, run, g0, g1) <- Seq(
          ('A', runAb, g0Ab, g1Ab),
          ('B', runBa, g0Ba, g1Ba)
        )
      ) {
        val got = hex(
          lines
            .find(_.startsWith(s"ga_pick $d "))
            .get
            .trim
            .split("\\s+")(2)
            .init
        )
        val want = GatedAlign.pick(run, g0, g1, GatedAlign.step)
        assert(
          got == want,
          s"die $d: the generated pick $got, the reference $want"
        )
        val width = GatedAlign.field(got, Codegen.gatePickWidthLsb, 7)
        val lo = GatedAlign.field(got, Codegen.gatePickLowEndLsb, 2)
        val hi = GatedAlign.field(got, Codegen.gatePickHighEndLsb, 2)
        val cut = lo == Codegen.gatePickEndLine || hi == Codegen.gatePickEndLine
        println(
          s"die $d: pick ${GatedAlign.field(got, 0, 7)} taps, edge ${GatedAlign
              .field(got, Codegen.gatePickEdgeBit, 1)}, width $width taps, cut by the line's end: $cut"
        )
        assert(
          cut == c.expectLineEnd.contains(d),
          s"die $d: the run's ends ($lo, $hi) are not what the case expects"
        )
      }
    val race = lines.find(_.startsWith("ga_race")).get.trim.split("\\s+")
    val (raceA, raceB) = (race(2).toDouble, race(4).toDouble)
    assert(
      raceA >= c.raceFloorPs && raceB >= c.raceFloorPs,
      s"the gate's race margin at the pick: A $raceA ps, B $raceB ps, under ${c.raceFloorPs}"
    )
  }

  describe("The gated-clock procedure between two dies at 16 GT/s") {
    for (
      c <- Seq(
        // Nominal (34 taps 4 ps over edge select 1's race) and the line 6.4 ps
        // shorter, where the shipped setting trails each burst as 30 taps do
        GatedAlignCase("nominal_and_shorter_by_four_taps", 0.0, -6.4),
        // 34 taps 3 ps from edge select 0's race, and 40 ps longer, where the
        // shipped setting samples each burst's second UI first; programmed
        // through rate table entry 0. At 55 ps the line starts past edge
        // select 1's race, so A's run starts at the line's end.
        GatedAlignCase(
          "on_edge_0_race_and_40_ps_longer_through_the_table",
          55.0,
          40.0,
          viaTable = true,
          expectLineEnd = Set('A')
        ),
        // A passing run cut by the end of the line: flagged, no centre at this
        // rate (the pick still works on the model)
        GatedAlignCase(
          "a_run_cut_by_the_end_of_the_line",
          90.0,
          20.0,
          raceFloorPs = 7.0,
          expectLineEnd = Set('A')
        )
      )
    )
      it(
        s"should find a setting the controller trains through MBINIT on, ${c.name
            .replace('_', ' ')}, using Xcelium"
      ) {
        val dir = simulate(c)
        checkLog(dir, c)
      }
    it(
      "should fail REPAIRMB with the shipped 34 taps and edge select 1 on lines that need another setting using Xcelium"
    ) {
      val c = GatedAlignCase(
        "shipped_setting_fails",
        -6.4,
        55.0,
        useDefault = true
      )
      checkLog(simulate(c), c)
    }
  }

  describe("The gated-clock procedure between two dies at 4 GT/s") {
    // A's line 60 ps longer: rate table entry 0's shipped phase (coarse 0, 25
    // taps, edge select 1) then trails each MBINIT burst by more than a UI.
    // The sweep covers the even coarse codes and the pick goes in entry 0.
    it(
      "should find a coarse phase, taps and edge select for rate table entry 0 that MBINIT trains on using Xcelium"
    ) {
      val c = GatedAlignCase(
        "mbinit_at_4_GT_s_through_entry_0",
        60.0,
        0.0,
        mbinitDiv4 = true
      )
      checkLog(simulate(c), c)
    }
  }

  describe(
    "The gated-clock procedure at the trained rate with strobe mode in ACTIVE"
  ) {
    it(
      "should keep each ACTIVE burst's first edge in its first UI at 16 GT/s with the picked rate table entry using Xcelium"
    ) {
      val c = GatedAlignCase(
        "strobe_in_active_rate_table",
        -6.4,
        6.0,
        strobeWords = Some(Codegen.strobePostambleWords)
      )
      checkLog(simulate(c), c)
    }
    it(
      "should lose strobe-mode bursts at 16 GT/s with the shipped phase in the rate table on a line that needs another using Xcelium"
    ) {
      val c = GatedAlignCase(
        "strobe_in_active_shipped_phase_fails",
        -6.4,
        6.0,
        useDefault = true,
        strobeWords = Some(Codegen.strobePostambleWords)
      )
      checkLog(simulate(c), c)
    }
    // The software trainer's DATATRAINCENTER1 point tests in strobe mode. Each
    // burst there carries the long postamble ACTIVE does, so its last words
    // reach the reader before the next test starts. With the spec's 16 UI
    // they waited in the RX pipeline and reached the next test's reader
    // first, and every point failed.
    it(
      "should keep each ACTIVE burst's first edge in its first UI at 16 GT/s with the software trainer's phase using Xcelium"
    ) {
      val c = GatedAlignCase(
        "strobe_in_active_software_trainer",
        -6.4,
        6.0,
        strobeWords = Some(Codegen.strobePostambleWords),
        swTrainer = true
      )
      checkLog(simulate(c), c)
    }
  }
}

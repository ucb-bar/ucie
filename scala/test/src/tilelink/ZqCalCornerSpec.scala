package edu.berkeley.cs.uciedigital.tilelink

import org.chipsalliance.cde.config.Parameters
import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.Utils

/** The ZQ macro as the tests expect it to behave, written out here from its
  * description rather than read from its model (`ZQ_CAL.v`), so that a check
  * built on it does not follow a change to the model. The resistances are the
  * model's round numbers, not any part's.
  *
  * Every node is a fraction of VDDQ:
  *   - termination step: the external resistor (to VDDQ) against the
  *     termination replica on the pad, compared with 1/2;
  *   - pull-up step: the pull-up replica against a copy of the termination at
  *     the termination step's code, compared with 11/18;
  *   - pull-down step: the external resistor against the pull-down replica on
  *     the pad (the pad's termination off), compared with 2/5.
  *
  * A comparator with input offset `vos` reads its node above the reference when
  * `node - ref > vos` with its inputs as they are (pass A), and when `ref -
  * node <= vos` with them exchanged (pass B): pass A crosses at `ref + vos`,
  * pass B at `ref - vos`.
  */
object ZqMacroReference {

  /** Termination: ohms of one unit, and each code bit's units, bit 0 first. A
    * code's resistance is `TermUnitOhm / units`.
    */
  val TermUnitOhm = 2720.0
  val TermUnits: Seq[Int] = Seq(1, 2, 4, 8, 16, 33)

  /** Pull-up and pull-down: `a + b / segments` ohms, the pull-down at 0 V; it
    * rises by `PullDownPerVddq` of itself per VDDQ of its own voltage.
    */
  val PullUpOhm: (Double, Double) = (5.5, 150.0)
  val PullDownOhm: (Double, Double) = (0.5, 165.0)
  val PullDownPerVddq = 0.15

  val Refs: Seq[Double] = Seq(1.0 / 2, 11.0 / 18, 2.0 / 5)
  val MaxCodes: Seq[Int] = Seq(63, 9, 9)
  val StepNames: Seq[String] = Seq("termination", "pull-up", "pull-down")

  /** A decision closer than this to its threshold, in VDDQ, would make the
    * expected codes hang on the model's arithmetic: a corner must keep clear.
    */
  val MinMargin = 5e-4

  def units(code: Int): Int =
    TermUnits.zipWithIndex.map { case (u, b) =>
      if ((code >> b & 1) == 1) u else 0
    }.sum

  /** The resistances of a code, scaled; infinite with nothing on. */
  def termOhm(code: Int, scale: Double): Double =
    if (units(code) == 0) Double.PositiveInfinity
    else TermUnitOhm * scale / units(code)
  def pullUpOhm(n: Int, scale: Double): Double =
    if (n == 0) Double.PositiveInfinity
    else (PullUpOhm._1 + PullUpOhm._2 / n) * scale
  def pullDownOhm(n: Int, scale: Double): Double =
    if (n == 0) Double.PositiveInfinity
    else (PullDownOhm._1 + PullDownOhm._2 / n) * scale

  /** An operating point: the external resistor, each comparator's offset (in
    * VDDQ) and each replica's resistance scale, step order. `name` is the
    * test's, and the driver's module name.
    */
  case class Corner(
      name: String,
      what: String,
      rext: Double = 50.0,
      vos: Seq[Double] = Seq(0.0, 0.0, 0.0),
      scale: Seq[Double] = Seq(1.0, 1.0, 1.0)
  ) {

    /** The model's plusargs for this point (see the header of `ZQ_CAL.v`). */
    def plusargs: Seq[String] =
      Seq(s"+ZQ_REXT=$rext") ++
        Seq("T", "U", "D").zip(vos).map { case (s, v) => s"+ZQ_VOS_$s=$v" } ++
        Seq("T", "U", "D").zip(scale).map { case (s, v) => s"+ZQ_SCALE_$s=$v" }
  }

  /** One step's expected outcome: each pass's code and whether it stopped at a
    * code limit, the step's code (`(a + b + 1) / 2`), the code an ideal
    * comparator gives (none if the target is out of range), and how close the
    * nearest decision came to its threshold.
    */
  case class Step(
      a: Int,
      satA: Boolean,
      b: Int,
      satB: Boolean,
      offsetFree: Option[Int],
      margin: Double
  ) {
    def code: Int = (a + b + 1) / 2
    def sat: Boolean = satA || satB
  }

  /** The node of `step` at `code`, with the termination at `termCode` for the
    * pull-up's load.
    */
  def node(c: Corner, step: Int, code: Int, termCode: Int): Double =
    step match {
      case 0 =>
        val r = termOhm(code, c.scale(0))
        if (r.isInfinite) 1.0 else r / (c.rext + r)
      case 1 =>
        val load = termOhm(termCode, c.scale(0))
        val r = pullUpOhm(code, c.scale(1))
        if (load.isInfinite) 1.0
        else if (r.isInfinite) 0.0
        else load / (r + load)
      case _ =>
        if (code == 0) 1.0
        else {
          // The pull-down depends on its own voltage: bisect for the divider's
          // fixed point
          def excess(v: Double) = {
            val r = pullDownOhm(code, c.scale(2)) * (1 + PullDownPerVddq * v)
            r / (c.rext + r) - v
          }
          var (lo, hi) = (0.0, 1.0)
          for (_ <- 0 until 100) {
            val m = (lo + hi) / 2
            if (excess(m) > 0) lo = m else hi = m
          }
          (lo + hi) / 2
        }
    }

  /** Whether `code` is on the strong side of the threshold `ref + shift`: the
    * replica at or past its target, where a search stops counting toward
    * stronger codes. The pull-up's node rises as it strengthens; the pad falls.
    */
  def strong(c: Corner, step: Int, code: Int, term: Int, shift: Double) = {
    val above = node(c, step, code, term) - Refs(step) > shift
    if (step == 1) above else !above
  }

  /** What one pass ends at, from any start: the first code on the strong side
    * of `ref + shift`, as the search keeps the stronger of the two codes around
    * the crossing; with none, the top code; either limit saturates the pass.
    * Needs the node monotonic in the code, which it checks.
    */
  def pass(c: Corner, step: Int, term: Int, shift: Double): (Int, Boolean) = {
    val s = (0 to MaxCodes(step)).map(strong(c, step, _, term, shift))
    require(
      s.sliding(2).forall(p => !p(0) || p(1)),
      s"${c.name}: the ${StepNames(step)} node is not monotonic in its code"
    )
    s.indexOf(true) match {
      case -1 => (MaxCodes(step), true)
      case n  => (n, n == 0)
    }
  }

  /** Every step's expected outcome at `c`. */
  def expect(c: Corner): Seq[Step] = {
    var term = 0
    (0 until 3).map { step =>
      val v = c.vos(step)
      val (a, satA) = pass(c, step, term, v)
      // Pass B: the inputs exchanged, so "above" is `node - ref >= -vos`;
      // `>` or `>=` is the same at the margin every corner keeps
      val (b, satB) = pass(c, step, term, -v)
      val ideal = pass(c, step, term, 0.0) match {
        case (n, false) => Some(n)
        case _          => None
      }
      val margin = (0 to MaxCodes(step)).map { n =>
        val d = node(c, step, n, term) - Refs(step)
        math.min(math.abs(d - v), math.abs(d + v))
      }.min
      val r = Step(a, satA, b, satB, ideal, margin)
      if (step == 0) term = r.code
      r
    }
  }

  /** The termination step's legs, as an SV function. */
  def legsSv: String =
    s"""function automatic integer zq_legs(input [5:0] c);
  return ${TermUnits.zipWithIndex
        .map { case (u, b) => s"$u * c[$b]" }
        .mkString(" + ")};
endfunction"""

  /** The three resistances of a set of codes, in SV, with `scale` the run's
    * scales (the reference's constants, not the model's).
    */
  def ohmsSv: String =
    s"""function automatic real zq_term_ohm(input [5:0] c, input real scale);
  return zq_legs(c) == 0 ? 1.0e9 : $TermUnitOhm * scale / zq_legs(c);
endfunction
function automatic real zq_pu_ohm(input integer n, input real scale);
  return n == 0 ? 1.0e9 : (${PullUpOhm._1} + ${PullUpOhm._2} / n) * scale;
endfunction
function automatic real zq_pd_ohm(input integer n, input real scale);
  return n == 0 ? 1.0e9 : (${PullDownOhm._1} + ${PullDownOhm._2} / n) * scale;
endfunction"""

  /** The operating points the corner tests run. Offsets are 1.5 to 2 % of VDDQ,
    * on each comparator, both signs; each moves its pass's crossing by a code
    * or more, so passes A and B end apart. Each replica's resistance spreads by
    * about 20 % on its own; a termination 20 % high is past the top of its code
    * range, so it is a saturated point (`sat` 001). A 10 ohm resistor, the pad
    * nearly shorted to VDDQ, saturates the termination and the pull-down (`sat`
    * 101). The resistor is off 50 ohm by its 1 % tolerance at two points.
    */
  val corners: Seq[Corner] = Seq(
    Corner("nominal", "the nominal macro and a 50 ohm resistor"),
    Corner(
      "offsetsA",
      "comparator offsets +1.8 % (termination), -1.5 % (pull-up), +2 % (pull-down) of VDDQ",
      vos = Seq(0.018, -0.015, 0.02)
    ),
    Corner(
      "offsetsB",
      "comparator offsets -1.8 % (termination), +1.5 % (pull-up), -2 % (pull-down) of VDDQ",
      vos = Seq(-0.018, 0.015, -0.02)
    ),
    Corner(
      "spreadA",
      "termination 20 % low, pull-up 20 % high, pull-down 20 % low",
      scale = Seq(0.8, 1.2, 0.8)
    ),
    Corner(
      "spreadB",
      "termination 12 % high, pull-up 20 % low, pull-down 20 % high, a 49.5 ohm resistor",
      rext = 49.5,
      scale = Seq(1.12, 0.8, 1.2)
    ),
    Corner(
      "termSaturated",
      "termination 20 % high, past its strongest code, and a 50.5 ohm resistor",
      rext = 50.5,
      scale = Seq(1.2, 1.0, 1.0)
    ),
    Corner(
      "padNearShort",
      "a 10 ohm resistor, the pad nearly shorted to VDDQ: the termination and pull-down saturate at their strongest",
      rext = 10.0
    )
  )
}

/** A ZQ calibration at one operating point of the macro (`corner`, through the
  * model's plusargs), checked against [[ZqMacroReference]]:
  *
  *   - each step's pass A and pass B code, probed in the controller as each
  *     pass ends, and the step's code, as software reads it, are the
  *     reference's: the first code past `ref + vos` and past `ref - vos`, and
  *     their mean with a half rounded up;
  *   - the step's code is the mean of the two passes as probed, and with an
  *     offset the two passes end on different codes, so the swap is what
  *     cancels it;
  *   - the step's code is the ideal comparator's, or one stronger: the two
  *     passes' codes each round their crossing up to a whole code, so their
  *     mean can land half a code above, which rounds up;
  *   - `sat` and `zq_bad_steps` as the reference has them, and the search in
  *     software through the manual registers finds the same;
  *   - each step's strobes see the circuit the reference solves: only that
  *     step's replicas on, the pull-up loaded by the termination's code, and
  *     some with the inputs exchanged; and no decision before its node settled.
  */
class ZqCalCornerTestDriver(corner: ZqMacroReference.Corner)
    extends SVTestDriver {
  import ZqMacroReference._

  override def desiredName = s"ZqCal${corner.name.capitalize}TestDriver"
  override def timeoutCycles: Int = 150000
  override def dumpWaves: Boolean = false

  val steps: Seq[Step] = expect(corner)
  steps.zipWithIndex.foreach { case (s, i) =>
    require(
      s.margin >= MinMargin,
      f"${corner.name}: a ${StepNames(i)} decision is ${s.margin}%.5f VDDQ from its threshold"
    )
  }

  private def svInts(xs: Seq[Int]) = xs.mkString("'{", ", ", "}")
  private val sat = steps.zipWithIndex.map { case (s, i) =>
    if (s.sat) 1 << i else 0
  }.sum
  // `zq_bad_steps`: saturated, or a code below what a fitted resistor gives
  private val bad = sat |
    (if (steps(0).code < Codegen.zqMinTermCode) 1 else 0) |
    (if (steps(1).code < Codegen.zqMinSegments) 2 else 0) |
    (if (steps(2).code < Codegen.zqMinSegments) 4 else 0)

  setStimulus(
    desiredName,
    s"""
begin : zq_corner
  reg [63:0] done, sat, res_on, enp, enn, bad;
  reg [63:0] m_sat, m_res_on, m_enp, m_enn;
  integer fails, code[3];
  fails = 0;

  $$display("ZQ corner %s: %s: %s", "${corner.name}", "${corner.what}", "${corner.plusargs
        .mkString(" ")}");
  check_zq_rest("out of reset", fails);
  zq_calibrate(done, sat, res_on, enp, enn);
  bad = zq_bad_steps(sat, res_on, enp, enn);
  $$display("Controller: done %0d, sat %b, codes %0d/%h/%h, rejected steps %b", done, sat[2:0],
            res_on, enp[8:0], enn[8:0], bad[2:0]);
  if (done != 1) begin
    $$display("FAIL: the calibration never finished");
    fails = fails + 1;
  end
  if (sat != $sat || bad != $bad) begin
    $$display("FAIL: sat %b and rejected steps %b, expected %b and %b", sat[2:0], bad[2:0],
              3'd$sat, 3'd$bad);
    fails = fails + 1;
  end
  if (res_on > 63 || enp != (64'd1 << $$countones(enp)) - 1 || enn != (64'd1 << $$countones(enn)) - 1) begin
    $$display("FAIL: the codes are not a termination code and two thermometer codes");
    fails = fails + 1;
  end
  code[0] = res_on;
  code[1] = $$countones(enp);
  code[2] = $$countones(enn);
  for (int s = 0; s < 3; s++) begin
    $$display("ZQ step %0d: pass A %0d, pass B %0d, code %0d (%0d strobes, %0d swapped); expected %0d, %0d, %0d",
              s, zq_pass_a[s], zq_pass_b[s], code[s], zq_strobes[s], zq_swap_strobes[s],
              zq_exp_a[s], zq_exp_b[s], zq_exp_code[s]);
    if (zq_pass_a[s] != zq_exp_a[s] || zq_pass_b[s] != zq_exp_b[s] || code[s] != zq_exp_code[s]) begin
      $$display("FAIL: step %0d passes %0d/%0d and code %0d, the reference's %0d/%0d and %0d",
                s, zq_pass_a[s], zq_pass_b[s], code[s], zq_exp_a[s], zq_exp_b[s], zq_exp_code[s]);
      fails = fails + 1;
    end
    // The mean of the two passes, a half rounded up
    if (code[s] != (zq_pass_a[s] + zq_pass_b[s] + 1) / 2) begin
      $$display("FAIL: step %0d code %0d is not the mean of its passes %0d and %0d rounded up",
                s, code[s], zq_pass_a[s], zq_pass_b[s]);
      fails = fails + 1;
    end
    if (zq_exp_differ[s] && zq_pass_a[s] == zq_pass_b[s]) begin
      $$display("FAIL: step %0d: with an offset, passes A and B both ended at %0d", s, zq_pass_a[s]);
      fails = fails + 1;
    end
    // The offset cancelled: the ideal comparator's code, or one stronger
    if (zq_exp_ideal[s] >= 0 && (code[s] < zq_exp_ideal[s] || code[s] > zq_exp_ideal[s] + 1)) begin
      $$display("FAIL: step %0d code %0d, an ideal comparator gives %0d", s, code[s], zq_exp_ideal[s]);
      fails = fails + 1;
    end
    if (zq_strobes[s] == 0 || zq_swap_strobes[s] == 0 || zq_swap_strobes[s] == zq_strobes[s]) begin
      $$display("FAIL: step %0d strobed %0d times, %0d of them swapped", s, zq_strobes[s], zq_swap_strobes[s]);
      fails = fails + 1;
    end
  end
  if (zq_wrong_drives != 0) begin
    $$display("FAIL: %0d strobes with another step's replica on or the pull-up's load not the termination's code",
              zq_wrong_drives);
    fails = fails + 1;
  end
  $$display("ZQ ${corner.name}: termination %0.2f ohm against a %0.2f ohm resistor, pull-up %0.2f ohm, pull-down %0.2f ohm at 0 V",
            zq_term_ohm(code[0], ${corner.scale(
        0
      )}), ${corner.rext}, zq_pu_ohm(code[1], ${corner.scale(1)}),
            zq_pd_ohm(code[2], ${corner.scale(2)}));
  check_zq_rest("after done", fails);

  // The search in software finds the same
  zq_calibrate_manual(m_sat, m_res_on, m_enp, m_enn);
  $$display("Manual search: sat %b, codes %0d/%h/%h", m_sat[2:0], m_res_on, m_enp[8:0], m_enn[8:0]);
  if (m_sat != sat || m_res_on != res_on || m_enp != enp || m_enn != enn) begin
    $$display("FAIL: the manual search found %0d/%h/%h sat %b, the controller %0d/%h/%h sat %b",
              m_res_on, m_enp[8:0], m_enn[8:0], m_sat[2:0], res_on, enp[8:0], enn[8:0], sat[2:0]);
    fails = fails + 1;
  end
  check_zq_rest("after the manual search", fails);

  if (fails != 0) $$fatal(1, "%0d ZQ corner checks failed", fails);
end
          """.trim,
    moduleItems = ZqCalTestDriver.items + s"""
`define ZQC SimTop.harness.ucieTL.phy.zqCal.ctrl

// The reference's passes, codes and ideal-comparator codes (-1: out of
// range), step order, and the steps whose passes it has ending apart
int zq_exp_a[3] = ${svInts(steps.map(_.a))};
int zq_exp_b[3] = ${svInts(steps.map(_.b))};
int zq_exp_code[3] = ${svInts(steps.map(_.code))};
int zq_exp_ideal[3] = ${svInts(steps.map(_.offsetFree.getOrElse(-1)))};
int zq_exp_differ[3] = ${svInts(steps.map(s => if (s.a != s.b) 1 else 0))};

// Each pass's code as the controller ends it, probed; strobes per step, and
// those swapped; strobes that drive another circuit than the reference's
int zq_pass_a[3] = '{-1, -1, -1};
int zq_pass_b[3] = '{-1, -1, -1};
int zq_strobes[3] = '{0, 0, 0};
int zq_swap_strobes[3] = '{0, 0, 0};
int zq_wrong_drives = 0;

// In S_DECIDE (3) a pass ends at a reversal, keeping `cross_code`, or at a
// code limit, keeping `code`
always @(posedge `ZQC.clk_sys) begin
  if (`ZQC.rst_n && !`ZQC.man_en && `ZQC.state == 3'd3) begin
    if (!`ZQC.first && (`ZQC.up != `ZQC.prev_up)) begin
      if (`ZQC.cmp_swap) zq_pass_b[`ZQC.phase] = `ZQC.cross_code;
      else zq_pass_a[`ZQC.phase] = `ZQC.cross_code;
    end else if ((`ZQC.up && `ZQC.at_max) || (!`ZQC.up && `ZQC.at_min)) begin
      if (`ZQC.cmp_swap) zq_pass_b[`ZQC.phase] = `ZQC.code;
      else zq_pass_a[`ZQC.phase] = `ZQC.code;
    end
  end
end

// As pass B starts, `code_a`, which the mean takes, must hold pass A's code
always @(posedge `ZQC.cmp_swap) begin
  @(posedge `ZQC.clk_sys);
  if (!`ZQC.man_en && `ZQC.code_a != zq_pass_a[`ZQC.phase]) begin
    $$display("FAIL: step %0d's code_a holds %0d as pass B starts, pass A ended at %0d",
              `ZQC.phase, `ZQC.code_a, zq_pass_a[`ZQC.phase]);
    zq_wrong_drives = zq_wrong_drives + 1;
  end
end

// Every strobe of the controller's search at the macro: whose step, swapped
// or not, and only that step's replicas on, the pull-up loaded by the
// termination's code
always @(posedge `ZQM.CLK) begin
  if (!`ZQC.man_en) begin
    int s;
    s = `ZQC.term_cal_en ? 0 : `ZQC.pu_cal_en ? 1 : 2;
    zq_strobes[s] = zq_strobes[s] + 1;
    if (`ZQM.SWAP) zq_swap_strobes[s] = zq_swap_strobes[s] + 1;
    if ((s != 0 && `ZQM.RES_ON_PAD != 0) || (s != 1 && (`ZQM.ENP != 0 || `ZQM.RES_ON_INT != 0)) ||
        (s != 2 && `ZQM.ENN != 0) || (s == 1 && `ZQM.RES_ON_INT != ${steps(
        0
      ).code})) begin
      $$display("FAIL: step %0d strobed with RES_ON_PAD %0d RES_ON_INT %0d ENP %h ENN %h", s,
                `ZQM.RES_ON_PAD, `ZQM.RES_ON_INT, `ZQM.ENP, `ZQM.ENN);
      zq_wrong_drives = zq_wrong_drives + 1;
    end
  end
end
"""
  )
}

/** The ZQ calibration at several operating points of its macro, against a
  * reference that solves the macro's circuit on its own (`ZqMacroReference`).
  */
class ZqCalCornerSpec extends AnyFunSpec {
  describe("ZQ calibration") {
    for (c <- ZqMacroReference.corners)
      it(s"should calibrate with ${c.what} using Xcelium") {
        implicit val p = Parameters.empty
        val workDir = Utils.buildRoot / s"ZqCalCorner_${c.name}"
        // No waveforms: the checks print what they find
        val tcl = workDir / "run.tcl"
        os.makeDir.all(workDir)
        os.write.over(tcl, "run 400us\n")
        Utils.simulate(
          new SimTop(new ZqCalCornerTestDriver(c)),
          Utils.writeXrunSimScriptWith(tcl, plusargs = c.plusargs),
          workDir
        )
      }
  }
}

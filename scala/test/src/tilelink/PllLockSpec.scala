package edu.berkeley.cs.uciedigital.tilelink

import org.scalatest.funspec.AnyFunSpec
import org.chipsalliance.cde.config.Parameters
import edu.berkeley.cs.uciedigital.Utils

/** The main clock onto PLL8 /4 (`pll` 0) or PLL12 /2 (`pll` 1) through software
  * lock detection (the generated `set_main_clk_locked`), with the 100 MHz
  * reference running or missing.
  *
  * With the reference, the gate must open, and the PLL must then run at its
  * multiple of the reference (80 or 120). Without it the loop never clocks and
  * its code holds its initial value while the oscillator runs open loop near
  * the target, so a rule that only asks for a still code would open the gate:
  * the gate must stay shut, and software must say the code never moved.
  * `accessNs` adds time before each register access, as a core's slower reads
  * do (4 ns a read without it).
  */
class PllLockTestDriver(pll: Int, ref: Boolean, accessNs: Int = 0)
    extends SVTestDriver {
  override def desiredName: String =
    s"PllLock${PllLockTestDriver.name(pll)}${if (ref) "Ref" else "NoRef"}${accessNs}nsTestDriver"
  override def refClockRunning: Boolean = ref
  override def dumpWaves: Boolean = false
  override def timeoutCycles: Int = PllLockTestDriver.timeoutCycles(accessNs)

  private val pllName = PllLockTestDriver.name(pll)
  private val rate = if (pll == 0) "rate_pll8" else "rate_pll12"
  // Edges in the 2 us window at 80 or 120 times the 100 MHz reference
  private val edges = if (pll == 0) 16000 else 24000
  private val refWord = if (ref) "running" else "missing"
  private val check =
    if (ref) s"""
  if (busy != 0) $$fatal(1, "the clock never opened onto $pllName with its reference running");
  // Locked: its multiple of the reference, to within 0.1%
  if ($rate < ${edges - edges / 1000} || $rate > ${edges + edges / 1000})
    $$fatal(1, "the clock opened onto $pllName at %0d edges in 2 us, not $edges", $rate);"""
    else s"""
  if (busy == 0) $$fatal(1, "the clock opened onto $pllName with no reference clock");"""

  setStimulus(
    desiredName,
    s"""
begin : pll_lock
  reg [63:0] busy;
  regDrv.access_delay = ${accessNs}ns;
  set_main_clk_locked(64'h$pll, 64'h${if (pll == 0) 2 else 1});
  regDrv.access_delay = 0;
  `READ_UCIE(regDrv, `CLK_CFG_BUSY, busy);
  count_rates();
  $$display("$pllName %0d edges in 2 us, apply busy %0d, reference $refWord", $rate, busy);$check
end
          """.trim,
    moduleItems = TestDriverItems.pllRates
  )
}

object PllLockTestDriver {
  def name(pll: Int): String = if (pll == 0) "PLL8" else "PLL12"

  /** Lock takes about 50 to 100 windows; giving up takes every retry of 128. */
  def timeoutCycles(accessNs: Int): Int =
    if (accessNs > 0) 2000000 else 600000

  /** The run's Tcl: no waveforms, long enough for the timeout. */
  def runTcl(dir: os.Path, accessNs: Int): os.Path = {
    val tcl = dir / "run.tcl"
    os.makeDir.all(dir)
    os.write.over(
      tcl,
      s"run ${timeoutCycles(accessNs).toLong * 2000 + 1000000}\n"
    )
    tcl
  }
}

class PllLockSpec extends AnyFunSpec {
  def run(
      pll: Int,
      ref: Boolean,
      accessNs: Int,
      mustContain: Seq[String]
  ): Unit = {
    implicit val p = Parameters.empty
    val workDir = Utils.buildRoot /
      s"PllLock_${PllLockTestDriver.name(pll)}_${if (ref) "ref" else "no_ref"}_${accessNs}ns"
    Utils.simulate(
      new SimTop(new PllLockTestDriver(pll, ref, accessNs)),
      Utils.writeXrunSimScriptWith(
        PllLockTestDriver.runTcl(workDir, accessNs)
      ),
      workDir
    )
    val log = os.read(workDir / "sim" / "xrun.log")
    mustContain.foreach { line =>
      assert(log.contains(line), s"the log has no \"$line\"")
    }
  }

  describe("Software PLL lock detection") {
    for (pll <- Seq(0, 1); accessNs <- Seq(0, 76))
      it(
        s"should open the clock onto ${PllLockTestDriver.name(pll)} once it locks, with ${accessNs + 4} ns reads, using Xcelium"
      ) {
        run(pll, ref = true, accessNs, Seq("pll_lock locked"))
      }

    for (pll <- Seq(0, 1)) {
      val name = PllLockTestDriver.name(pll)
      it(
        s"should keep the clock gate shut on $name with no reference clock using Xcelium"
      ) {
        run(
          pll,
          ref = false,
          0,
          Seq(
            s"pll_lock unlocked: $name code never moved (no reference clock?), code 72",
            "set_main_clk_locked: a PLL never locked; the clock gate stays shut"
          )
        )
      }
    }
  }
}

package edu.berkeley.cs.uciedigital.tilelink

import org.scalatest.funspec.AnyFunSpec
import org.chipsalliance.cde.config.Parameters
import edu.berkeley.cs.uciedigital.Utils

/** Two-die bring-ups from a random power-up state: every register without a
  * reset value starts from a seed, and some pins start only after the chip
  * reset, so the domains they clock hold that state until then. Each scenario
  * runs under several seeds; an outcome that changes with the seed depends on
  * power-up state.
  */
object PowerUpSeeds {
  val seeds: Seq[Int] = Seq(1, 2, 3)

  // After the chip reset (10 ns) and after software's first clock writes.
  val lateUs = 20.0

  /** The run's extra arguments for `seed`: a file, compiled before the design,
    * that has every register without a reset value take the simulator's seeded
    * `$urandom` (a `-define` loses the `$`), and the seed.
    */
  def randomInit(workDir: os.Path, seed: Int): Seq[String] = {
    val f = workDir / "random_init.sv"
    os.makeDir.all(workDir)
    os.write.over(f, "`define RANDOM $urandom\n")
    Seq(f.toString, s"-svseed $seed")
  }

  /** Every REPAIRCLK switch step on either die, as it happens. */
  val repairMonitor: String = Seq("A", "B")
    .map(d =>
      s"""
always @(`CLKREGS_$d.repairApplied or `CLKREGS_$d.repairGating or `CLKREGS_$d.repairDivRst or `CLKREGS_$d.repairAck)
  $$display("  %0.3f us: die $d REPAIRCLK applied %b gating %b divRst %b ack %b, clkEn %b rxClkEn %b, sideband clock %b",
            $$realtime / 1.0e6, `CLKREGS_$d.repairApplied, `CLKREGS_$d.repairGating, `CLKREGS_$d.repairDivRst,
            `CLKREGS_$d.repairAck, `TILE_$d.ClkGateEn, TwoDieSimTop.harness.die${d}_ucieTL.phy.clkDist.verilogBlackBox.rxClkGateEn,
            TwoDieSimTop.harness.die${d}_ucieTL.phy.clkTile.SbClk);
// The generated bring-up bypasses REPAIRCLK, so its switch never runs
always @(posedge `CLKREGS_$d.repairApplied)
  if ($$realtime > 0) $$fatal(1, "die $d's REPAIRCLK switch ran with REPAIRCLK bypassed");"""
    )
    .mkString

  /** Between two runs on PLL12 alone, as a lab would: the table off, the
    * controller reset (it asks for rate 0), the entry the link ran on (2)
    * rewritten for a PLL8 run, the table back on. The apply that follows goes
    * to entry 0, which changes no PLL under the sideband and PHY test clocks
    * (both on PLL12), so it must leave their gates open. Software reads a
    * controller register while the apply waits for it (ungate source MMIO),
    * then opens the gate.
    */
  def betweenRuns: String = Seq("A", "B")
    .map(d => s"""
task automatic between_runs_$d();
  reg [63:0] v, busy, sbm, ptm;
  die$d.set_freq_sel_auto(64'd0);
  `WRITE_UCIE(die$d.regDrv, `UCIE_CONTROLLER_RST, 64'h1);
  die$d.set_rate_cfg(64'd2, 64'd0, 64'd1, 64'd2);
  die$d.set_freq_sel_auto(64'd1);
  #(400000);
  $$display("  %0.3f us: die $d table back on: applying %b, sideband gate shut %b, PHY test gate shut %b",
            $$realtime / 1.0e6, `CLKREGS_$d.applyBusy, `CLKREGS_$d.cfgGateSb, `CLKREGS_$d.cfgGatePhyTest);
  `READ_UCIE(die$d.regDrv, `UCIE_CONTROLLER_RST, v);
  $$display("  %0.3f us: die $d controller register read back %0d", $$realtime / 1.0e6, v);
  die$d.release_clk_gate();
  busy = 1;
  for (int i = 0; i < 1024 && busy != 0; i++) `READ_UCIE(die$d.regDrv, `CLK_CFG_BUSY, busy);
  if (busy != 0) $$fatal(1, "die $d's apply never finished");
  repeat (2 * `CLK_METER_WINDOW_CYCLES + 16) @(posedge digitalClock);
  `READ_UCIE(die$d.regDrv, `CLK_METER_SB, sbm);
  `READ_UCIE(die$d.regDrv, `CLK_METER_PHY_TEST, ptm);
  $$display("  die $d after the apply: sideband meter %0d, PHY test meter %0d, tile main %0d /%0d",
            sbm, ptm, `TILE_$d.MainClkSel, 1 << `TILE_$d.TxClkDiv);
  if (sbm < 1600 || ptm < 1600) $$fatal(1, "die $d's sideband or PHY test clock stopped");
endtask""")
    .mkString

  /** The width each controller came up at. */
  val widthReport: String = """
  $display("  width degraded: A %0d B %0d", `LTSM_A.io_widthDegraded, `LTSM_B.io_widthDegraded);
  if (`LTSM_A.io_widthDegraded || `LTSM_B.io_widthDegraded) $fatal(1, "the link came up below full width");
"""

  /** Scenarios by name, each run once per seed. Some pins start late, held low
    * until then, so the domains they clock keep their power-up state through
    * the chip reset.
    */
  def scenarios: Seq[TwoDieBringup] = {
    val base = ControllerTwoDieSpec.scenarios
    def find(n: String): TwoDieBringup = base.find(_.name == n).get
    val generated = find(
      "train_with_the_generated_bringup_on_both_dies_at_once"
    )
    val pll12 = find("train_on_PLL12_alone_with_PLL8_dead_and_no_bypass_clocks")
    val pll12Stale =
      find("train_on_PLL12_alone_with_the_unused_rate_entries_left_at_reset")
    val late = lateUs * 1e6
    Seq(
      generated.copy(name = "gen"),
      // Software reads the sideband meter before it hands over the table
      generated.copy(
        name = "gen_sideband_late_meter_first",
        clockStartPs = Map("sideband" -> late),
        waitSidebandMeter = true
      ),
      // The controller's sideband domain resets asynchronously, so its rate
      // request is 4 GT/s before its clock runs
      generated.copy(
        name = "gen_sideband_late",
        clockStartPs = Map("sideband" -> late)
      ),
      // The same, the pin 10 us late, with no meter check: the first apply's
      // tile check moves to the end, so the run shows what the bring-up does
      // with the controller's power-up state. `setup_ucie_digital*` must not
      // hand the lanes to the controller before its sideband clock has run,
      // or the REPAIRCLK switch acts on the controller's power-up request.
      generated.copy(
        name = "gen_sideband_10us_no_check",
        clockStartPs = Map("sideband" -> 10.0e6),
        firstApplyCheckAtEnd = true,
        extraTopItems = repairMonitor,
        atEnd = widthReport
      ),
      pll12.copy(name = "pll12"),
      pll12Stale.copy(name = "pll12_stale")
    ).map(_.copy(dumpWaves = false))
  }
}

/** Both dies' software releases the UCIe reset before the PHY test and sideband
  * pins run (they start at 60 us), as `setup_ucie` does, and reads the clock
  * register block, which always answers, meanwhile. The controller's
  * clock-detect request and the controller select's flop on the PHY test clock
  * reset only on their own clocks' edges, so until then they hold their
  * power-up values, which the REPAIRCLK switch in the clock register block acts
  * on once the UCIe reset no longer idles it (`rxClkDetectStatus`). Once the
  * pins run, the switch must be back: the RX on its forwarded clock, the gate
  * and dividers released, no acknowledge.
  */
class PowerUpRepairTestDriver(tag: String) extends TwoDieTestDriver {
  override def desiredName: String = s"PowerUpRepair_$tag"
  override def timeoutCycles: Int = 100000
  override def clockStartPs: Map[String, Double] =
    Map("digital" -> 60.0e6, "sideband" -> 60.0e6)

  setStimulus(
    desiredName,
    """
begin : power_up_repair
  reg [63:0] sa, sb, fa, fb, pa, pb, ma, mb, na, nb;
  fork
    dieA.release_and_watch(55.0e6, sa, fa);
    dieB.release_and_watch(55.0e6, sb, fb);
  join
  $display("  before the pins run: REPAIRCLK status bits seen A %h, B %h; freqSel A %0d, B %0d", sa, sb, fa, fb);
  #(20.0e6);
  fork
    begin
      `READ_UCIE(dieA.regDrv, `RX_CLK_DETECT_STATUS, pa);
      `READ_UCIE(dieA.regDrv, `CLK_METER_PHY_TEST, ma);
      `READ_UCIE(dieA.regDrv, `CLK_METER_SB, na);
    end
    begin
      `READ_UCIE(dieB.regDrv, `RX_CLK_DETECT_STATUS, pb);
      `READ_UCIE(dieB.regDrv, `CLK_METER_PHY_TEST, mb);
      `READ_UCIE(dieB.regDrv, `CLK_METER_SB, nb);
    end
  join
  $display("  pins running: REPAIRCLK status A %h, B %h; meters PHY test A %0d B %0d, sideband A %0d B %0d", pa, pb, ma, mb, na, nb);
  if (ma < 1600 || mb < 1600 || na < 1600 || nb < 1600)
    $fatal(1, "the PHY test and sideband pins are not running");
  if (pa != 0 || pb != 0)
    $fatal(1, "the REPAIRCLK switch did not return once the controller and the PHY test select reset");
  if (TwoDieSimTop.harness.dieA_ucieTL.phy.clkDist.verilogBlackBox.rxClkFromTxQ !== 1'b0 ||
      TwoDieSimTop.harness.dieB_ucieTL.phy.clkDist.verilogBlackBox.rxClkFromTxQ !== 1'b0)
    $fatal(1, "an RX clock mux was left on the TX clock");
end
""",
    dieItems = """
// The UCIe reset released with no PHY test or sideband clock, then the clock
// register block read until `until_ps`: every REPAIRCLK status bit seen, and
// the rate the controller asks for.
task automatic release_and_watch(input real until_ps, output reg [63:0] seen, output reg [63:0] freq);
  reg [63:0] st;
  seen = 0;
  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  while ($realtime < until_ps) begin
    `READ_UCIE(regDrv, `RX_CLK_DETECT_STATUS, st);
    seen = seen | st;
    #(100000);
  end
  `READ_UCIE(regDrv, `FREQ_SEL_OBSERVED, freq);
endtask
"""
  )
}

class PowerUpSeedSpec extends AnyFunSpec {
  describe("Two dies from a random power-up state") {
    for (
      cfg <- PowerUpSeeds.scenarios;
      seed <- PowerUpSeeds.seeds ++
        (if (cfg.name == "gen_sideband_10us_no_check") Seq(4, 5, 6) else Nil)
    ) {
      val c =
        cfg.copy(name = s"powerup_${cfg.name}_seed$seed", seed = Some(seed))
      val name =
        s"should run ${cfg.name} with register seed $seed using Xcelium"
      if (cfg.pendingBecause.isEmpty) it(name)(ControllerTwoDieSpec.simulate(c))
      else ignore(name)(ControllerTwoDieSpec.simulate(c))
    }
  }
  describe("The rate table rewritten between runs") {
    for (seed <- Seq(1, 2)) {
      val cfg = PowerUpSeeds.scenarios
        .find(_.name == "pll12")
        .get
        .copy(
          name = s"powerup_pll12_table_rewritten_seed$seed",
          seed = Some(seed),
          extraTopItems = PowerUpSeeds.betweenRuns,
          atEnd = """
  fork
    between_runs_A();
    between_runs_B();
  join
"""
        )
      it(
        s"should keep the clocks the table does not change, register seed $seed, using Xcelium"
      )(ControllerTwoDieSpec.simulate(cfg))
    }
  }
  describe("The REPAIRCLK switch from a random power-up state") {
    for (seed <- PowerUpSeeds.seeds ++ Seq(4, 5, 6))
      it(
        s"should come back once the clocks run with register seed $seed using Xcelium"
      ) {
        implicit val p = Parameters.empty
        val workDir = Utils.buildRoot / s"PowerUpRepair_seed$seed"
        val tcl = workDir / "run.tcl"
        os.makeDir.all(workDir)
        os.write.over(tcl, s"run ${100000L * 2000 + 1000000}\n")
        Utils.simulate(
          new TwoDieSimTop(
            new PowerUpRepairTestDriver(s"seed$seed"),
            channelDelayPs = 40.0
          ),
          Utils.writeXrunSimScriptWith(
            tcl,
            plusargs = PowerUpSeeds.randomInit(workDir, seed)
          ),
          workDir
        )
        val log = os.read(workDir / "sim" / "xrun.log")
        assert(log.contains("TEST PASSED"), "the bench did not finish")
      }
  }
  describe("One die's clock sources from a random power-up state") {
    for (seed <- PowerUpSeeds.seeds)
      it(s"should rescue each domain with register seed $seed using Xcelium") {
        implicit val p = Parameters.empty
        val workDir = Utils.buildRoot / s"ClockSourceFault_seed$seed"
        val tcl = workDir / "run.tcl"
        os.makeDir.all(workDir)
        os.write.over(tcl, s"run ${400000L * 2000 + 1000000}\n")
        Utils.simulate(
          new SimTop(new ClkSrcStopTestDriver),
          Utils.writeXrunSimScriptWith(
            tcl,
            plusargs = PowerUpSeeds.randomInit(workDir, seed)
          ),
          workDir
        )
        val log = os.read(workDir / "sim" / "xrun.log")
        assert(log.contains("TEST PASSED"), "the bench did not finish")
      }
  }
}

package edu.berkeley.cs.uciedigital.tilelink

import org.scalatest.funspec.AnyFunSpec
import org.chipsalliance.cde.config.Parameters
import edu.berkeley.cs.uciedigital.Utils
import edu.berkeley.cs.uciedigital.logphy.MainbandClockWaveform
import edu.berkeley.cs.uciedigital.phy.Phy
import edu.berkeley.cs.uciedigital.phy.macros.{TxLane, TxLaneCtlIO}
import edu.berkeley.cs.uciedigital.sideband.SidebandParams
import edu.berkeley.cs.uciedigital.common.UcieTiming

/** One two-die bring-up of the UCIe controller over the real PHY, as the lab
  * runs it: both dies prepared under PhyTest, handed to their controllers,
  * trained, then TileLink traffic both ways. Each field is a variation.
  */
case class TwoDieBringup(
    name: String,
    // Both dies write Start Link Training. Otherwise die A alone starts and
    // die B is woken by A's SBINIT pattern, as a partner with no software is.
    startBoth: Boolean = false,
    // Before the hand-over, line each die's RX words up with the partner's TX
    // by hand, one direction at a time, as software that reaches both dies
    // would (the guide's section 8.4): both dies run `align_rx_words_setup`,
    // then each in turn arms its RX while neither sends, the partner sends
    // its run, and it applies `rxUiDelay`. Off, as the generated bring-ups
    // leave it, every `rxUiDelay` stays 0 and the controller's aligner finds
    // the boundary by itself.
    alignWords: Boolean = false,
    // Run the generated `setup_ucie_digital` on both dies at once instead of
    // the explicit steps, as two chips' software would. It bypasses
    // MBINIT.REPAIRCLK, which the explicit steps run unless `repairClkBypass`.
    generated: Boolean = false,
    // Die B is handed to its controller this long after die A starts training.
    // Until then A's SBINIT pattern lands in B's PhyTest sideband tester.
    lateBUs: Double = 0.0,
    // With the link up, software on die A asks for a retrain.
    retrain: Boolean = false,
    // With `retrain`: once die A has left PHYRETRAIN, software on these dies
    // writes Runtime Link Test Control (a Lane repair id, nothing applied).
    // Each die's LINKSPEED then sees a change from the value PHYRETRAIN found
    // and asks for PHYRETRAIN again before the link comes up.
    rltChangeDies: Seq[String] = Nil,
    // With the link up and idle, die A's valid bump is inverted at die B for
    // one UI.
    validGlitch: Boolean = false,
    // With the link up, die B takes a chip reset and is brought up again.
    resetB: Boolean = false,
    // Die A's P clock lane to die B is open from the start.
    clkPBroken: Boolean = false,
    // Before the hand-over, die B's software turns its own P clock lane's TX
    // driver off by register writes (`RepairClkDriverOffTestDriver`): the
    // link must stay down with A's REPAIRCLK failing the clock lane alone.
    // Then B writes the tile word back, both controllers restart, and the
    // link must come up.
    clkPDriverOffB: Boolean = false,
    // Both dies report MBINIT.REPAIRCLK as passing without checking the clock
    // lanes, with no RX clock switch, as the generated bring-ups do.
    repairClkBypass: Boolean = false,
    // Every scenario clocks each die as its software would on silicon: the
    // 8 GHz bypass clock into the rate table, divided by 4 for 4 GT/s (where
    // MBINIT runs) and undivided for 16 GT/s (the highest rate it gives),
    // each entry with the guide's phase for its rate, and the table in
    // charge before anything else. Software then asks for 16 GT/s (DVSEC
    // Target Link Speed) and lets the hardware tuner train there
    // (`train_hw_full_rate`), so the link runs MBINIT at 4 GT/s and the rest
    // at 16 GT/s, the clocks following the controller's rate throughout.
    //
    // Off, `train_hw_full_rate` stays clear (its reset), so the hardware
    // tuner advertises 4 GT/s and the link stays on entry 0.
    hwFullRate: Boolean = true,
    // Software training to this rate code instead (3 is 16 GT/s), as a part
    // with its PLLs would run it: PLL8 at 8 GHz off the shared 100 MHz
    // reference for 4, 8 and 16 GT/s, PLL12 for 12 and 24, PLL8's X2 clock
    // for 32, every entry in the rate table. Each die's software runs the
    // generated `setup_ucie_digital_sw_trained`, whose basic trainer centres
    // its forwarded clock on its data at the trained rate. Its sweep samples
    // on the data edges on purpose, and an x from the RX model there would
    // reach the sideband in the partner's results and hang the test, so
    // these runs resolve such samples to random bits (`RX_APERTURE_RANDOM`),
    // as silicon does; the data check holds the phase the trainer settles on
    // to its margin.
    swTrainRate: Option[Int] = None,
    // The entries' phases are ones the link cannot train on, and
    // `clkPhaseFromTable` is left clear (its reset), so the table moves only
    // the rate and the phase stays with the direct registers, which hold the
    // 4 GT/s one. No one phase is clear of the data edges at both 4 GT/s
    // (in either half of its uncertainty) and 16 GT/s, so this scenario
    // keeps the hardware tuner capped at 4 GT/s.
    phaseManual: Boolean = false,
    // With the link up, die A hands Rx termination and Tx EQ to PhyTest and
    // back, and rewrites the per-rate termination table, each checked at the
    // tile pins; then traffic again.
    ownershipChecks: Boolean = false,
    // With the link up, the bench slowly makes die A's forwarded clock path
    // to die B this many ps slower than its data paths (a drift the trained
    // phase cannot ride out), while traffic runs and die B's software runs
    // the spec's runtime recalibration on Track (sec 5.5.1): it starts the
    // recalibration (Recal Track Pattern init), reads Track sampled a few RX
    // delay taps later than its data lanes, and when that probe shows the
    // edge coming asks die A to move its Transmitter earlier (Recal Track Tx
    // Adjust req), expecting "compensated".
    recalDriftPs: Option[Double] = None,
    // Why the scenario is not run, for one that shows behaviour the design
    // does not have yet: it is registered as ignored.
    pendingBecause: Option[String] = None,
    // How far die B's clocks trail die A's, in ps. Both dies share a reference
    // clock (UCIe sec 5.1.1), so the offset is fixed.
    dieBPhasePs: Double = 0.0,
    // Die A's MBINIT.REPAIRCLK phase (`set_repair_clk_phase`): coarse phase,
    // global delay taps and gate edge select, or none. In REPAIRCLK each die
    // samples its partner's clock and track patterns on its own TX
    // quadrature clock, so the two dies' clock offset and the channel place
    // those samples; only the difference between the dies' phases moves them,
    // so one die's is enough. With none, REPAIRCLK runs on the 4 GT/s
    // entry's phase. The harness checks the margin either way.
    repairClkPhaseA: Option[(Int, Int, Int)] = None,
    repairClkPhaseB: Option[(Int, Int, Int)] = None,
    // The PLL reference both dies share, in MHz.
    refMhz: Double = 100.0,
    // Software lock detection: every clock apply waits for software (ungate
    // source MMIO), and the generated bring-up's wait for link-up ends each
    // one with `pll_lock_ungate` once the PLLs' loop codes have settled off
    // their rails. The bench checks that the main clock opens onto PLL12 only
    // at PLL12's target rate.
    swPllLock: Boolean = false,
    // Die B's software starts this long after die A's (ns), as two chips'
    // own cores would: nothing keeps them in step.
    dieBStartNs: Int = 0,
    // Time added before each of die B's register accesses (ns): software
    // slower on one chip than on the other.
    dieBRegAccessNs: Int = 0,
    // With `swPllLock`: the rate software falls back to when a PLL never
    // locks, after refusing to open the clock onto it.
    fallbackRate: Option[Int] = None,
    // Both dies opt into strobe mode in ACTIVE (`set_strobe_in_active`), so
    // the forwarded clock parks between transfers, with this many words of
    // controller TX postamble (0 for the spec's 16 UI). The traffic is one
    // transfer at a time with idle gaps, each bounded, and the bench checks
    // that the clock parks in them.
    strobeWords: Option[Int] = None,
    // With `strobeWords`: both dies park their forwarded clock low in every
    // gap (`set_tx_clk_park_low`) instead of alternating, and the bench checks
    // no park is high.
    parkLowOnly: Boolean = false,
    // With `strobeWords`: the postamble is too short, so die A's first
    // request, alone on the link, must still wait for its response when the
    // bound runs out.
    expectStuck: Boolean = false,
    // With `strobeWords`: once the link is up, step both dies' postamble down
    // a word at a time, traffic at each, until a transfer hangs, and report
    // the least that carried it. It must leave `Codegen.strobePostambleWords`
    // at least `strobeMarginWords` of margin.
    sweepPostamble: Boolean = false,
    // Every RX data lane, valid and track on its backup handoff
    // (`sample_negedge`), from before the hand-over.
    rxSampleNegedge: Boolean = false,
    // With the software trainer, the global delay MBINIT runs at (4 GT/s, PLL8
    // divided by 4), in taps; the trainer moves it at the trained rate. 25
    // puts the samples about 46 ps clear of the data edges off 8 GHz.
    div4Taps: Int = 25,
    // PLL12's Dbias, written on both dies before training (default: its reset
    // value). A few steps below its knee the DCO can't reach the target and
    // the loop code rails at the top; a few above, it can't get down to it
    // and the code rails at the bottom.
    pll12Dbias: Option[Int] = None,
    // A line the log must contain, such as which rail `pll_lock_ungate` found
    // a PLL on.
    logMustContain: Option[String] = None,
    // Words of TileLink traffic each way per round, and rounds.
    trafficWords: Int = 8,
    trafficRounds: Int = 2,
    // Time allowed for link-up, in us, and the whole run, in chip clock cycles.
    linkUpUs: Double = 1200.0,
    timeoutCycles: Int = 2500000,
    // Both controllers built with every millisecond timer of their sideband
    // stack scaled so the 8 ms ones take this many us, the rest in
    // proportion (`scaledSidebandParams`): the training residency
    // (TRAIN_TIMING's reset), SBINIT's 1 ms pattern bursts, the TRAINERROR
    // handshake, the 4 ms RESET and the 16 ms LinkError holds. On silicon
    // software can shorten only the residency, so this is how a bench runs
    // two chips started milliseconds apart, retries included, in silicon's
    // proportions. A build parameter, as `UcieTLParams.sim` is.
    scaledTimeoutUs: Option[Double] = None,
    // Die B's chip clock, in MHz, when it is not die A's 500 MHz. Each chip
    // takes its chip clock from its own pin, so a board can run the two at
    // different rates.
    dieBChipMhz: Option[Double] = None,
    // With the link up and the traffic rounds done, die A streams this many
    // one-beat writes into die B's RAM, up to 128 outstanding, and reads them
    // back ([[TwoDieWriteBurst]]): a load the credits allow, as a DMA engine
    // would put on the link.
    writeBurst: Option[Int] = None,
    // With `writeBurst`: die A's frames reach die B faster than B's chip clock
    // takes them out of its RX crossing (`rxAQ`), so frames are lost. Die B
    // must report it (Uncorrectable Error Status bit 2) and leave ACTIVE, and
    // the link must come back once both controllers restart. The bench lets
    // the simulation run past that assertion, and no other, from the start
    // of the stream to the restart.
    expectRxOverflowB: Boolean = false,
    // The PLL reference held low on both dies, as on a board without one.
    // Every other field's clocking comes from the bypass pins with both PLLs
    // off, so none of it needs the reference; the bench also fails if either
    // die ever turns a PLL on.
    refClkStopped: Boolean = false,
    // No clock on any of the three bypass pins of either die (main, PHY test,
    // sideband): the PLLs are the only clocks, and until software moves the
    // PHY test and sideband clocks onto one, neither register window answers.
    noBypassClocks: Boolean = false,
    // Both dies' PLL8 gives no clock, as on a part whose oscillator never
    // starts: the model's start-up bias (`DBIAS_MIN`) is set past the top of
    // `Dbias`, so the loop never sees a feedback edge and its code climbs to
    // the top rail. PLL8's X2 clock and the PHY test and sideband dividers'
    // PLL8 inputs are dead with it.
    pll8Dead: Boolean = false,
    // PLL8's coarse band, written on both dies before the first apply that
    // turns it on. 0x3f (every bit) puts the fine range above 8 GHz, so the
    // loop code falls to its bottom rail, as on a part faster than the model.
    pll8Dcoarse: Option[Int] = None,
    // Each die's software first moves the main clock onto PLL8 / 4 with
    // software lock detection, as a bring-up program would, must see it
    // refused, and then takes the clocks elsewhere ([[ClockFallback]]).
    pll8Fallback: Option[ClockFallback] = None,
    // The main clock dividers' power-up states ([[DivPowerUp]]), on a test
    // copy of the clock generator's model that takes them.
    divPowerUp: Option[DivPowerUp] = None,
    // Rate table entry 0's coarse phase (4 GT/s, /4 off the 8 GHz bypass
    // pin), in main clock half periods. 2 starts the TX quadrature clock a
    // main clock period earlier, which undoes one step of its dividers'
    // power-up state.
    div4Coarse: Int = 0,
    // Die B's, when not die A's.
    div4CoarseB: Option[Int] = None,
    // Both dies' forwarded clocks run from before the hand-over on, through
    // MBINIT's bursts too (`txClkDirect`), instead of parking between them.
    txClkDirect: Boolean = false,
    // Die A's software gives up waiting for link-up after this many reads,
    // well before die B starts, and once B has started calls
    // `wait_link_training_sw` again. With `swTrainRate`.
    giveUpPollsA: Option[Int] = None,
    // Waveforms of every signal, into the work directory.
    dumpWaves: Boolean = true,
    // Bench code run once both dies are prepared, before the hand-over (the
    // explicit steps only), once the traffic rounds are done (with the
    // clock running in ACTIVE only), and at the end of every scenario; and
    // items for the top module.
    beforeHandover: String = "",
    afterTraffic: String = "",
    atEnd: String = "",
    extraTopItems: String = "",
    // Half the bypass clock's period, in ps, when not the 8 GHz one. A little
    // off 8 GHz, the 2 ns chip clock is not a whole number of its periods, so
    // register writes land at changing phases of the clocks it makes.
    bypassHalfPs: Option[Double] = None,
    // Power-up: every register without a reset value starts from this seed
    // (the simulator's `$urandom` stream) instead of the one fixed `$random`
    // pattern every other run shares.
    seed: Option[Int] = None,
    // When each pin starts on both dies, in ps (`TwoDieTestDriver.clockStartPs`).
    clockStartPs: Map[String, Double] = Map.empty,
    // Each die's software reads its sideband clock meter until it is nonzero
    // before it touches the clocking: the controller, whose rate request the
    // rate table follows, resets only on that clock's edges.
    waitSidebandMeter: Boolean = false,
    // The check that the rate table's first apply left entry 0 on the tiles
    // moves to the end, where the trained rate's entry is checked anyway.
    firstApplyCheckAtEnd: Boolean = false,
    // ZQ calibration codes (`res_on`, `enp`, `enn`) each die's software hands
    // the generated bring-up, as its `_zq` variant takes them, so training
    // runs at them. With `zqApplyAfter`, the plain bring-up instead, and
    // `zq_apply` with these codes once the link is up (the guide's procedure
    // before the `_zq` variants).
    zqCodes: Option[(Int, Int, Int)] = None,
    zqApplyAfter: Boolean = false
)

/** The test copy of the clock generator's model that takes its dividers'
  * power-up states ([[DivPowerUp]]), in `scala/test/resources/clk_power_up`.
  * Every other run keeps `scala/resources/vsrc/main_clk_sel_core.v`.
  */
object ClockPowerUpModel {
  val dir = Utils.root / "test" / "resources" / "clk_power_up"
  val swapModels = Map("main_clk_sel_core.v" -> dir / "main_clk_sel_core.v")
}

/** Where software takes the clocks after it refuses PLL8. */
sealed trait ClockFallback

object ClockFallback {

  /** Back to the bypass pins, as out of reset: the main clock from its 8 GHz
    * pin into the rate table every bypass scenario uses (4 GT/s for MBINIT, 16
    * GT/s trained), the PHY test and sideband clocks left on theirs.
    */
  case object BypassPins extends ClockFallback

  /** PLL12 alone, for a board with no bypass clocks: the PHY test and sideband
    * clocks onto PLL12 / 15 (800 MHz each) in the apply that moves the main
    * clock onto PLL12 / 4, and every rate table entry on PLL12 with PLL8 off.
    * Entry 0, where MBINIT runs, is PLL12 / 4: 6 GT/s under the 4 GT/s code.
    * Codes 1 and 2 are PLL12 / 2 (12 GT/s). MBINIT runs at `coarse` and `taps`
    * from the direct registers. With `fillAll` the codes above 2, which
    * training never asks for here, get code 2's entry too, so every entry keeps
    * the same PLLs on; without it they stay at reset (all zero: PLL8, no PLL
    * on). With `reapply`, one more apply once both clocks run, before the table
    * takes charge.
    */
  case class Pll12Only(
      coarse: Int,
      taps: Int,
      fillAll: Boolean = true,
      reapply: Boolean = false
  ) extends ClockFallback
}

/** The main clock dividers' power-up states. The clock generator's dividers
  * have no reset, so each powers up in any state, and the TX quadrature
  * dividers' state against the TX data dividers' sets TxClkQ's lead in whole
  * main clock periods. `q4` is how many main clock periods the quadrature /4
  * counter starts ahead (0 to 3), `q2` the /2's (0 or 1), the same on both dies
  * unless `q4B` gives die B's /4. 0 and 0 are the model's own.
  */
case class DivPowerUp(q4: Int, q2: Int, q4B: Option[Int] = None) {
  require((q4 +: q4B.toSeq).forall(q => q >= 0 && q < 4) && q2 >= 0 && q2 < 2)
  def plusargs: Seq[String] =
    for (
      (die, q) <- Seq("dieA" -> q4, "dieB" -> q4B.getOrElse(q4));
      (n, k) <- Seq("q4" -> q, "q2" -> q2)
    )
      yield s"+mcs_${n}_$die=$k"
}

/** The stimulus for one [[TwoDieBringup]]. Every step is a task on the die
  * module, so the top module runs the two dies together or apart as the
  * scenario asks.
  */
class ControllerTwoDieTestDriver(cfg: TwoDieBringup) extends TwoDieTestDriver {
  override def desiredName: String = s"ControllerTwoDie_${cfg.name}"
  override def timeoutCycles: Int = cfg.timeoutCycles
  override def dieBPhasePs: Double = cfg.dieBPhasePs
  override def bypassHalfPeriodPs: Double =
    cfg.bypassHalfPs.getOrElse(super.bypassHalfPeriodPs)
  override def refHalfPeriodPs: Double = 5.0e5 / cfg.refMhz
  override def chipBHalfPeriodPs: Option[Double] =
    cfg.dieBChipMhz.map(5.0e5 / _)
  override def writeBurstA: Option[TwoDieWriteBurst] =
    cfg.writeBurst.map(n => TwoDieWriteBurst(writes = n))
  override def refClockRunning: Boolean = !cfg.refClkStopped
  override def bypassClocksDriven: Boolean = !cfg.noBypassClocks
  override def clockStartPs: Map[String, Double] = cfg.clockStartPs

  val numLanes = UcieTLParams().numLanes
  val uiPs = bypassHalfPeriodPs

  setStimulus(
    s"ControllerTwoDie_${cfg.name}",
    ControllerTwoDieTestDriver.body(cfg, uiPs),
    dieItems = ControllerTwoDieTestDriver.dieItems(numLanes) +
      RepairClkDriverOffTestDriver.dieItems +
      ControllerTwoDieTestDriver.srcDieItems +
      cfg.giveUpPollsA
        .map(ControllerTwoDieTestDriver.givesUp(codegen, _))
        .getOrElse(""),
    topItems = ControllerTwoDieTestDriver.topItems(numLanes, cfg.refMhz) +
      ControllerTwoDieTestDriver.srcTopItems(cfg) +
      cfg.extraTopItems
  )
}

object ControllerTwoDieTestDriver {

  /** Per die: software's way off a PLL8 it refuses, and the clocking it falls
    * back to ([[ClockFallback]]).
    */
  val srcDieItems: String = """
// PLL8's coarse band for the attempt, or -1 to leave its reset.
int pll8_dcoarse = -1;
// This die's software moves the main clock onto PLL8 / 4 with software lock
// detection, as a bring-up program would first. `refused`: the apply still
// waits with its gate shut, because PLL8 never locked.
task automatic ctrl_pll8_attempt(output bit refused);
  reg [63:0] busy;
  if (pll8_dcoarse >= 0) `WRITE_UCIE(regDrv, `PLL8_DCOARSE, 64'(pll8_dcoarse));
  set_main_clk_locked(64'd0, 64'd2);
  `READ_UCIE(regDrv, `CLK_CFG_BUSY, busy);
  refused = busy != 0;
endtask

// The way back from a refused PLL8, before anything runs on it: the waiting
// apply let finish (its gate opens onto a clock nothing uses: `clkEn` keeps
// the TX gate shut, and the PHY test and sideband clocks keep their own
// sources), PLL8's enable off for the next apply, and the ungate source back
// to its reset.
task automatic ctrl_pll8_give_up();
  reg [63:0] busy;
  release_clk_gate();
  busy = 1;
  for (int i = 0; i < 1024 && busy != 0; i++) `READ_UCIE(regDrv, `CLK_CFG_BUSY, busy);
  if (busy != 0) $fatal(1, "the refused apply never finished");
  `WRITE_UCIE(regDrv, `PLL8_EN, 64'h0);
  set_ungate_src(`CLK_UNGATE_SRC_PLL_LOCK, 64'd1024);
endtask

// This die's clocking off PLL12 alone, for a board with no bypass clocks:
// MBINIT's phase into the direct registers, the PHY test and sideband clocks
// onto PLL12 / 15 (800 MHz), all in the apply that turns PLL12 on and moves
// the main clock onto PLL12 / 4, which software opens once it sees PLL12 lock;
// both clocks metered before either window is touched; then every rate
// table entry on PLL12 with PLL8 off, and the table in charge. Software
// training owns the phase at the trained rate.
task automatic ctrl_clocking_pll12(input [63:0] coarse, input [63:0] taps, input bit fill_all,
                                   input bit reapply);
  reg [63:0] busy, pt, sbm;
  `WRITE_UCIE(regDrv, `CLK_GATE_EDGE_SEL, 64'h1);
  `WRITE_UCIE(regDrv, `TX_CLK_PHASE, coarse);
  `WRITE_UCIE(regDrv, `CLK_PHASE_SEL, (64'h1 << taps) - 64'h1);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_SRC_SEL, 64'h1);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_DIV, 64'd6);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_BYPASS_EN, 64'h0);
  `WRITE_UCIE(regDrv, `SB_CLK_SRC_SEL, 64'h1);
  `WRITE_UCIE(regDrv, `SB_CLK_DIV, 64'd3);
  `WRITE_UCIE(regDrv, `SB_CLK_BYPASS_EN, 64'h0);
  set_main_clk_locked(64'd1, 64'd2);
  `READ_UCIE(regDrv, `CLK_CFG_BUSY, busy);
  if (busy != 0) $fatal(1, "software refused PLL12 too");
  // Two meter windows after the clocks opened
  repeat (2 * `CLK_METER_WINDOW_CYCLES + 16) @(posedge digitalClock);
  `READ_UCIE(regDrv, `CLK_METER_PHY_TEST, pt);
  `READ_UCIE(regDrv, `CLK_METER_SB, sbm);
  $display("  PHY test clock meter %0d, sideband %0d (800 MHz reads 1638 at a 500 MHz chip clock)", pt, sbm);
  if (pt < 1600 || pt > 1680 || sbm < 1600 || sbm > 1680)
    $fatal(1, "the PHY test or sideband clock is not at 800 MHz on PLL12");
  // The controller, now clocked and in reset, asks for rate 0; an apply now
  // takes that rate, as the next one would.
  if (reapply) apply_clk_cfg();
  set_rate_cfg(64'd0, 64'd1, 64'd2, 64'd1);
  set_rate_cfg(64'd1, 64'd1, 64'd1, 64'd1);
  set_rate_cfg(64'd2, 64'd1, 64'd1, 64'd1);
  if (fill_all)
    for (int r = 3; r < 8; r++) set_rate_cfg(64'(r), 64'd1, 64'd1, 64'd1);
  set_freq_sel_auto(64'd1);
  #10000;
  busy = 1;
  for (int i = 0; i < 1024 && busy != 0; i++) `READ_UCIE(regDrv, `CLK_CFG_BUSY, busy);
  if (busy != 0) $fatal(1, "the rate table's first apply never finished");
endtask
"""

  /** The top module's items for the clock source scenarios: PLL8 dead, no PLL
    * ever on without a reference, and the fallbacks after PLL8 is refused.
    */
  def srcTopItems(cfg: TwoDieBringup): String = {
    val sb = new StringBuilder
    if (cfg.pll8Dead)
      sb.append("""
// PLL8's oscillator never starts on either die: its start-up bias is past
// the top of `Dbias`.
defparam TwoDieSimTop.harness.dieA_ucieTL.phy.clkTile.pll8.DBIAS_MIN = 512;
defparam TwoDieSimTop.harness.dieB_ucieTL.phy.clkTile.pll8.DBIAS_MIN = 512;
""")
    if (cfg.refClkStopped)
      sb.append("""
// With no reference no PLL may ever be turned on, and the PHY test and
// sideband clocks stay on their pins.
always @(posedge `TILE_A.Pll8En or posedge `TILE_A.Pll12En or
         posedge `TILE_B.Pll8En or posedge `TILE_B.Pll12En)
  if ($realtime > 0) $fatal(1, "a PLL was turned on with no reference clock");
always @(negedge `TILE_A.PhyTestClkBypassEn or negedge `TILE_A.SbClkBypassEn or
         negedge `TILE_B.PhyTestClkBypassEn or negedge `TILE_B.SbClkBypassEn)
  if ($realtime > 0) $fatal(1, "a PHY test or sideband clock left its bypass pin");
""")
    if (cfg.div4Coarse != 0 || cfg.div4CoarseB.isDefined)
      sb.append(s"""
initial begin
  dieA.ctrl_div4_coarse = ${cfg.div4Coarse};
  dieB.ctrl_div4_coarse = ${cfg.div4CoarseB.getOrElse(cfg.div4Coarse)};
end
""")
    for (dc <- cfg.pll8Dcoarse)
      sb.append(s"""
initial begin
  dieA.pll8_dcoarse = $dc;
  dieB.pll8_dcoarse = $dc;
end
""")
    if (cfg.pll8Fallback.isDefined)
      sb.append("""
// Both dies' software tries PLL8 first, as a bring-up program would, and must
// be refused. Each then lets the refused apply finish and turns PLL8 off.
task automatic pll8_refused();
  bit ra, rb;
  fork
    dieA.ctrl_pll8_attempt(ra);
    dieB.ctrl_pll8_attempt(rb);
  join
  $display("  PLL8 refused: A %0d (code %0d), B %0d (code %0d)", ra, `TILE_A.Pll8CodeInt, rb, `TILE_B.Pll8CodeInt);
  if (!ra || !rb) $fatal(1, "software opened the main clock onto PLL8");
  fork
    dieA.ctrl_pll8_give_up();
    dieB.ctrl_pll8_give_up();
  join
endtask

// The fallback to the bypass pins: the main clock back on its pin, PLL8 off,
// then the rate table every bypass scenario uses.
task automatic set_clocking_bypass_fallback();
  pll8_refused();
  fork
    dieA.set_main_clk(64'd3, 64'd2);
    dieB.set_main_clk(64'd3, 64'd2);
  join
  if (`TILE_A.Pll8En !== 1'b0 || `TILE_B.Pll8En !== 1'b0) $fatal(1, "PLL8 stayed on after the fallback");
  set_clocking(1'b0);
endtask

// The fallback to PLL12 alone, then entry 0 (PLL12 divided by 4, PLL8 off)
// and the PHY test and sideband clocks on PLL12 checked on both tiles.
task automatic set_clocking_pll12_fallback(input [63:0] coarse, input [63:0] taps, input bit fill_all,
                                           input bit reapply);
  pll8_refused();
  fork
    dieA.ctrl_clocking_pll12(coarse, taps, fill_all, reapply);
    dieB.ctrl_clocking_pll12(coarse, taps, fill_all, reapply);
  join
  // The rate each die's last apply started on, which an apply's start reads
  // the rate table at
  $display("  last apply's rate: A %0d, B %0d", `CLKREGS_A.applyRate, `CLKREGS_B.applyRate);
  if (`TILE_A.MainClkSel != 1 || `TILE_B.MainClkSel != 1 || `TILE_A.TxClkDiv != 2 || `TILE_B.TxClkDiv != 2 ||
      `TILE_A.Pll8En !== 1'b0 || `TILE_B.Pll8En !== 1'b0)
    $fatal(1, "the rate table's entry 0 (PLL12 divided by 4, PLL8 off) is not on the tiles");
  if (`TILE_A.PhyTestClkBypassEn !== 1'b0 || `TILE_A.PhyTestClkSrcSel !== 1'b1 ||
      `TILE_B.SbClkBypassEn !== 1'b0 || `TILE_B.SbClkSrcSel !== 1'b1)
    $fatal(1, "the PHY test and sideband clocks are not on PLL12");
  $display("  both dies on PLL12 alone: entry 0 at PLL12 / 4, PHY test and sideband clocks at PLL12 / 15");
endtask
""")
    sb.toString
  }

  /** Both dies' forwarded clocks run whatever the controller sends
    * (`txClkDirect`), written with the lanes still PhyTest's.
    */
  val directClk: String = """
  fork
    begin `WRITE_UCIE(dieA.regDrv, `UCIE_RST, 64'h0); `WRITE_UCIE(dieA.regDrv, `TX_CLK_DIRECT, 64'h1); end
    begin `WRITE_UCIE(dieB.regDrv, `UCIE_RST, 64'h0); `WRITE_UCIE(dieB.regDrv, `TX_CLK_DIRECT, 64'h1); end
  join
"""

  /** `setup_gives_up(rate)`: the generated `setup_ucie_digital_sw_trained` with
    * its wait for link-up cut to `polls` reads.
    */
  def givesUp(codegen: Codegen, polls: Int): String = {
    val fn = codegen.formatSetupUcieDigitalFn(atRate = true, swTrained = true)
    val wait = "wait_link_training_sw("
    val at = fn.indexOf(wait) + wait.length
    require(at >= wait.length && fn.indexOf(wait, at) < 0, "one wait expected")
    (fn.substring(0, at) + s"64'd$polls" + fn.substring(fn.indexOf(")", at)))
      .replace("task setup_ucie_digital_sw_trained(", "task setup_gives_up(")
  }

  /** Per die: the steps of `setup_ucie_digital`, cut where two dies must act
    * together, plus register and mainband access for the top module.
    */
  def dieItems(numLanes: Int): String = s"""
// What `setup_ucie_digital` does before the hand-over: the UCIe reset
// released, the dividers restarted with both clocks gated, every TX driver on
// (its trim kept) and every RX data lane terminated. PhyTest keeps the
// mainband as it is out of reset, and every RX lane delay stays at 0.
task automatic ctrl_prepare();
  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  set_clk_en(64'h0);
  set_rx_clk_en(64'h0);
  reset_dividers();
  set_clk_en(64'h1);
  set_rx_clk_en(64'h1);
  for (int lane = 0; lane < ${Phy.numTxLanes(numLanes)}; lane++) begin
    reg [63:0] tile;
    `READ_UCIE(regDrv, `TXCTL + lane * `TXCTL_WIDTH + `TXCTL_TILE_OFS, tile);
    write_txctl(lane, `TXCTL_TILE_OFS,
                ((tile & `TX_CTL_DELAY_MASK) | (`ENABLE_TX_CTL & ~`TX_CTL_DELAY_MASK)));
  end
  for (int lane = 0; lane < ${Phy.numRxDataLanes(numLanes)}; lane++)
    write_rxctl(lane, `RXCTL_RES_ON_OFS, `RX_TERMINATION);
endtask

// This die's half of lining the RX words up by hand (`alignWords`): with the
// partner's RX armed and neither sending, send the run it measures.
task automatic align_send();
  tx_send_lfsr(64'd${Codegen.alignRxPackets});
endtask

// The receiving half: wait for the partner's run, set every `rxUiDelay` from
// it, and fail unless the whole run arrived.
task automatic align_take(input string die);
  reg [63:0] n, d;
  rx_wait_packets(64'd${Codegen.alignRxPackets});
  align_rx_words_apply();
  `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, n);
  `READ_UCIE(regDrv, `RX_UI_DELAY, d);
  $$display("  %s: aligned by hand on %0d of ${Codegen.alignRxPackets} packets, rxUiDelay %0d UI", die, n, d);
  if (n != ${Codegen.alignRxPackets}) $$fatal(1, "%s received %0d of the alignment run's packets", die, n);
endtask

// The hand-over: three packets of postamble for the controller's gated clock,
// both bands to the controller, the queues emptied, the training retries
// set, the controller released and configured. `bypass` makes its REPAIRCLK
// pass without a clock check.
task automatic ctrl_handover(input bit bypass);
  `WRITE_UCIE(regDrv, `TX_CLK_POSTAMBLE, ${Codegen.controllerClkPostambleUi / 2});
  `WRITE_UCIE(regDrv, `CONTROLLER_SEL, `CONTROLLER_SEL_UCIE);
  reset_datapath();
  `WRITE_UCIE(regDrv, `UCIE_REPAIR_CLK_BYPASS, bypass);
  `WRITE_UCIE(regDrv, `UCIE_RETRY_TRAINING_AMT, ${Codegen.trainingRetries});
  `WRITE_UCIE(regDrv, `UCIE_CONTROLLER_RST, 64'h0);
  ctrl_config();
endtask

// Software's way out of a rate change that waits on a PLL that never
// locks: the generated `abandon_rate_change` (the controller into reset, the
// stuck apply let finish onto a clock nothing uses, then the rate table's
// first entry once its PLL holds).
task automatic ctrl_pll_abandon();
  reg [63:0] busy;
  abandon_rate_change();
  `READ_UCIE(regDrv, `CLK_CFG_BUSY, busy);
  if (busy != 0) $$fatal(1, "the rate table never got back to entry 0");
  `READ_UCIE(regDrv, `FREQ_SEL_OBSERVED, busy);
  $$display("  rate change abandoned, back on rate %0d", busy);
endtask

// Every data lane's and valid's RX delay to `data` taps, track's to `track`.
task automatic ctrl_rx_delays(input [63:0] data, input [63:0] track);
  for (int l = 0; l <= `VALID_LANE; l++) set_rx_delay(l, data);
  set_rx_delay(`TRACK_LANE, track);
endtask

// RECAL_CTRL is the upper half of the pair TRAIN_MODE starts (its lower half
// kept), RECAL_STATUS the lower half of the next.
localparam [63:0] RECAL_PAIR = `TRAIN_SW_JOBS_EN;
task automatic recal_ctrl(input [31:0] ctrl);
  reg [63:0] v;
  `READ_UCIE(regDrv, RECAL_PAIR, v);
  `WRITE_UCIE(regDrv, RECAL_PAIR, (v & 64'hffff_ffff) | ({32'h0, ctrl} << 32));
endtask
task automatic recal_status(output reg [31:0] st);
  reg [63:0] v;
  `READ_UCIE(regDrv, RECAL_PAIR + 8, v);
  st = v[31:0];
endtask

// Software's runtime recalibration of this die's Receiver on Track, `rounds`
// times, as the spec has it: start (the partner sends Track), read Track
// over a while, and if the late probe (track `probe` RX delay taps behind the
// data lanes) has lost the ones' calibrated edge, ask the partner to move its
// Transmitter 2/64 UI earlier; then finish. Every adjust must come back
// compensated.
task automatic ctrl_recal_track(input int rounds, input int probe);
  reg [31:0] st;
  reg [63:0] ones, zeros, even;
  bit ref_side, have_ref;
  have_ref = 0;
  for (int k = 0; k < rounds; k++) begin
    recal_ctrl(32'h1);
    recal_ctrl(32'h3);
    st = 0;
    for (int i = 0; i < 2000 && !st[1]; i++) recal_status(st);
    if (!st[1]) $$fatal(1, "B's runtime recalibration never reached tracking (status %h)", st);
    `WRITE_UCIE(regDrv, `TRACK_CNT_RST, 64'h1);
    #(1.0e6);
    `WRITE_UCIE(regDrv, `TRACK_CNT_HOLD, 64'h1);
    `READ_UCIE(regDrv, `TRACK_ONES, ones);
    `READ_UCIE(regDrv, `TRACK_ZEROS, zeros);
    `READ_UCIE(regDrv, `TRACK_ONES_EVEN, even);
    `WRITE_UCIE(regDrv, `TRACK_CNT_HOLD, 64'h0);
    if (!have_ref) begin
      ref_side = even * 2 > ones;
      have_ref = 1;
    end
    $$display("  recal %0d: track ones %0d, on even UIs %0d", k, ones, even);
    if ((ref_side ? even : ones - even) * 4 < ones * 3) begin
      // Earlier (MsgInfo[8] set), by 2/64 UI
      recal_ctrl(32'h1 | (32'h1_02 << 16) | 32'h4);
      for (int i = 0; i < 2000; i++) begin
        recal_status(st);
        if (!st[2]) break;
      end
      $$display("  recal %0d: adjust req answered %0d (1 compensated, 2 not, 3 stall), timed out %0d", k, st[4:3], st[5]);
      if (st[4:3] != 2'd1) $$fatal(1, "die A did not compensate B's Track drift (adjust status %0d)", st[4:3]);
    end
    recal_ctrl(32'h9);
    for (int i = 0; i < 2000; i++) begin
      recal_status(st);
      if (!st[0]) break;
    end
  end
endtask

// Into reset only, held there until `ctrl_restart`: this die's side of a
// partner's chip reset, as both sides of a link are in reset together.
task automatic ctrl_hold_reset();
  `WRITE_UCIE(regDrv, `UCIE_CONTROLLER_RST, 64'h1);
endtask

// Back into reset and out again, for a controller whose partner went away.
task automatic ctrl_restart();
  `WRITE_UCIE(regDrv, `UCIE_CONTROLLER_RST, 64'h1);
  reset_datapath();
  `WRITE_UCIE(regDrv, `UCIE_CONTROLLER_RST, 64'h0);
  ctrl_config();
endtask

// This die's clocking as its software sets it, before anything else: the
// rate table filled for the rates the 8 GHz bypass clock gives and put in
// charge, so the clocks follow the rate the controller asks for. Entry 0 is
// 4 GT/s (divided by 4), where MBINIT runs, and entry 3 is 16 GT/s
// (undivided), each with the guide's phase for its rate. Edge select 1 at
// both: it starts TxClkQ a TX period earlier, which the controller's
// forwarded clock needs so its first edge samples a strobe burst's first UI.
// Divided by 4, the TX clock and its quadrature clock are related only to
// within half a UI (the main clock dividers have no reset), so the 4 GT/s
// phase puts the samples a quarter UI from the data edges, not half, where
// either half of the uncertainty leaves them clear.
//
// With `manual`, the entries carry a phase the link cannot train on (coarse
// phase 0, no taps, edge 0) and `clkPhaseFromTable` stays clear, so the table
// moves the rate alone and the tile keeps the direct registers' phase, set
// first to the 4 GT/s one.
//
// The controller is in reset, so it asks for rate 0, and the table's first
// apply puts entry 0 on the tile; this waits it out.
// Entry 0's coarse phase (`div4Coarse`).
int ctrl_div4_coarse = 0;
task automatic ctrl_clocking(input bit manual);
  reg [63:0] busy;
  if (manual) begin
    `WRITE_UCIE(regDrv, `CLK_GATE_EDGE_SEL, 64'h1);
    set_global_delay(64'd25);
    set_rate_cfg_with_phase(64'd0, 64'd3, 64'd2, 64'd0, 64'd0, 64'd0, 64'd0);
    set_rate_cfg_with_phase(64'd3, 64'd3, 64'd0, 64'd0, 64'd0, 64'd0, 64'd0);
  end else begin
    `WRITE_UCIE(regDrv, `CLK_PHASE_FROM_TABLE, 64'h1);
    set_rate_cfg_with_phase(64'd0, 64'd3, 64'd2, 64'd0, 64'(ctrl_div4_coarse), 64'd25, 64'd1);
    set_rate_cfg_with_phase(64'd3, 64'd3, 64'd0, 64'd0, 64'd0,
                            64'd${Codegen.digitalGlobalDelayTaps}, 64'd${Codegen.digitalClkGateEdgeSel});
  end
  set_freq_sel_auto(64'd1);
  #10000;
  busy = 1;
  for (int i = 0; i < 1024 && busy != 0; i++) `READ_UCIE(regDrv, `CLK_CFG_BUSY, busy);
  if (busy != 0) $$fatal(1, "the rate table's first apply never finished");
endtask

// This die's clocking off its PLLs, before anything else: every rate in the
// rate table, PLL8 (8 GHz off the 100 MHz reference) for 4, 8 and 16 GT/s,
// PLL12 for 12 and 24 GT/s (with PLL8 kept on), and PLL8's X2 clock for
// 32 GT/s, then the table in charge. Software training owns the forwarded
// clock's phase, so the entries carry none and the direct registers start at
// the 4 GT/s phase (see `ctrl_clocking`), which the trainer moves at the
// trained rate. The table's first apply turns PLL8 on; the top module waits
// for it to settle.
task automatic ctrl_clocking_pll(input [63:0] div4_taps);
  reg [63:0] busy;
  `WRITE_UCIE(regDrv, `CLK_GATE_EDGE_SEL, 64'h1);
  set_global_delay(div4_taps);
  set_rate_cfg(64'd0, 64'd0, 64'd2, 64'd2);
  set_rate_cfg(64'd1, 64'd0, 64'd1, 64'd2);
  set_rate_cfg(64'd2, 64'd1, 64'd1, 64'd3);
  set_rate_cfg(64'd3, 64'd0, 64'd0, 64'd2);
  set_rate_cfg(64'd4, 64'd1, 64'd0, 64'd3);
  set_rate_cfg(64'd5, 64'd2, 64'd0, 64'd2);
  set_freq_sel_auto(64'd1);
  #10000;
  busy = 1;
  for (int i = 0; i < 1024 && busy != 0; i++) `READ_UCIE(regDrv, `CLK_CFG_BUSY, busy);
  if (busy != 0) $$fatal(1, "the rate table's first apply never finished");
endtask

// What software asks of training, read by `ctrl_config`: the Target Link
// Speed code (3, 16 GT/s, the highest rate `ctrl_clocking` gives) and
// whether the hardware tuner may train above 4 GT/s.
reg [3:0] ctrl_target_speed = 4'd3;
bit ctrl_full_rate = 1'b1;
// Advertise and enable TARR (Tx adjust in runtime recalibration): PHY
// Capability bit 17 and PHY Control bit 21, the halves of one pair.
bit ctrl_tarr = 1'b0;
// Strobe mode in ACTIVE with this TX postamble in words (`set_strobe_in_active`).
bit ctrl_strobe = 1'b0;
reg [63:0] ctrl_strobe_words = 64'd0;
bit ctrl_park_low = 1'b0;

// The spec registers are 32 bits at 4-byte spacing and every access here is
// 64 bits wide, so each goes to an 8-byte-aligned pair: LinkControl with
// LinkStatus above it, the uncorrectable status with its mask above it, and
// the uncorrectable severity with the correctable status above it. A write
// to a pair puts zeros in a status half, which its write-1-to-clear bits
// ignore.

// What each die's software sets whether or not it starts the link: the
// rate (TRAIN_MODE's `train_hw_full_rate` and DVSEC Target Link Speed,
// first, since the LTSM reads them only in RESET and a die that trains on
// its partner's request leaves RESET when that comes), Raw Format in DVSEC
// LinkControl, errors unmasked. Each adapter advertises its own die's Raw
// Format and resolves only when both have it, so a die that trains on its
// partner's request still needs this, or both adapters reject the parameter
// exchange once the PHY reaches ACTIVE. TRAIN_MODE is the lower half of its
// pair, and RECAL_CTRL above it goes back as zeros, its reset value.
task automatic ctrl_config();
  reg [63:0] lc, mode;
  `READ_UCIE(regDrv, `TRAIN_SW_JOBS_EN, mode);
  `WRITE_UCIE(regDrv, `TRAIN_SW_JOBS_EN,
              (mode & 64'hffff_ffff & ~(64'h1 << ${Codegen.trainHwFullRateBit})) |
              (64'(ctrl_full_rate) << ${Codegen.trainHwFullRateBit}));
  `READ_UCIE(regDrv, `RAW_FORMAT_ENABLE, lc);
  `WRITE_UCIE(regDrv, `RAW_FORMAT_ENABLE,
              (lc & 64'hffff_ffff & ~(64'h${Codegen.linkControlTargetSpeedMask.toHexString} << ${Codegen.linkControlTargetSpeedLsb})) |
              (64'(ctrl_target_speed) << ${Codegen.linkControlTargetSpeedLsb}) | 64'h1);
  `WRITE_UCIE(regDrv, `UNCORR_ERR_STATUS, 64'h0);
  `WRITE_UCIE(regDrv, `CORR_ERR_MASK, 64'h0);
  if (ctrl_tarr) begin
    `READ_UCIE(regDrv, `PHY_CAP_RSVD, lc);
    `WRITE_UCIE(regDrv, `PHY_CAP_RSVD, lc | (64'h1 << 17) | (64'h1 << 53));
  end
  if (ctrl_strobe) set_strobe_in_active(ctrl_strobe_words);
  if (ctrl_park_low) set_tx_clk_park_low(64'd1);
endtask

// This die's controller TX postamble in ACTIVE, in words, with the link up:
// LINK_INTEGRATION's field, the rest of the pair kept.
task automatic ctrl_postamble(input [63:0] words);
  reg [63:0] pair, mask;
  mask = 64'h${((1L << MainbandClockWaveform.postambleWordsWidth) - 1).toHexString} << ${Codegen.remoteRxPostambleWordsLsb};
  `READ_UCIE(regDrv, `REMOTE_RX_TERMINATED, pair);
  `WRITE_UCIE(regDrv, `REMOTE_RX_TERMINATED, (pair & ~mask) | ((words << ${Codegen.remoteRxPostambleWordsLsb}) & mask));
endtask

// Every RX data lane, valid and track on the backup handoff, or back. The
// lane registers answer only once the UCIe reset is released.
task automatic ctrl_rx_negedge(input [63:0] neg);
  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  for (int lane = 0; lane < ${Phy.numRxDataLanes(numLanes)}; lane++)
    write_rxctl(lane, `RXCTL_SAMPLE_NEGEDGE_OFS, neg);
endtask

// Raw Format and Start Link Training in DVSEC LinkControl.
task automatic ctrl_start();
  reg [63:0] lc;
  `READ_UCIE(regDrv, `RAW_FORMAT_ENABLE, lc);
  `WRITE_UCIE(regDrv, `RAW_FORMAT_ENABLE, (lc & 64'hffff_ffff) | 64'h${Codegen.linkControlBringupMask
      .toString(16)});
endtask

// Retrain Link in DVSEC LinkControl, bit 11.
task automatic ctrl_retrain();
  reg [63:0] lc;
  `READ_UCIE(regDrv, `RAW_FORMAT_ENABLE, lc);
  `WRITE_UCIE(regDrv, `RAW_FORMAT_ENABLE, (lc & 64'hffff_ffff) | 64'h800);
endtask

// DVSEC LinkStatus, the upper half of the LinkControl pair.
task automatic read_link_status(output reg [31:0] s);
  reg [63:0] lc;
  `READ_UCIE(regDrv, `RAW_FORMAT_ENABLE, lc);
  s = lc[63:32];
endtask

task automatic read_reg(input [63:0] addr, output reg [63:0] v);
  `READ_UCIE(regDrv, addr, v);
endtask

// Until this die's sideband clock meter reads nonzero (two meter windows a try)
task automatic wait_sideband_meter();
  reg [63:0] m;
  m = 0;
  for (int i = 0; i < 1000 && m == 0; i++) begin
    repeat (2 * `CLK_METER_WINDOW_CYCLES) @(posedge digitalClock);
    `READ_UCIE(regDrv, `CLK_METER_SB, m);
  end
  if (m == 0) $$fatal(1, "the sideband clock never ran");
  $$display("  sideband clock meter %0d at %0t", m, $$realtime);
endtask

task automatic write_reg(input [63:0] addr, input [63:0] v);
  `WRITE_UCIE(regDrv, addr, v);
endtask

task automatic mb_write(input [63:0] addr, input [63:0] data);
  `WRITE(mbDrv, addr, data);
endtask

task automatic mb_read(input [63:0] addr, output reg [63:0] data);
  `READ(mbDrv, addr, data);
endtask
"""

  /** The top module's sequences, which run both dies together. */
  def topItems(numLanes: Int, refMhz: Double = 100.0): String = {
    val lanes = (numLanes - 1 to 0 by -1)
    def bits(d: String) =
      lanes.map(i => s"`REQ_$d.resultReg_$i").mkString("{", ", ", "}")
    topItemsText
      .replace("`REQ_A.io_txInitPtTestResults_bits_SWEEP", bits("A"))
      .replace("`REQ_B.io_txInitPtTestResults_bits_SWEEP", bits("B")) +
      pll12UngateCheck(refMhz)
  }

  /** The bench's own check of software lock detection: whenever an apply opens
    * a die's main clock gate onto PLL12 (`live_mainClkSel` 1), PLL12's edges
    * over the last two 1 us windows must agree within 4 and be 120 x the
    * reference within 0.3 %. `pll12_ungate_waived` turns it off while software
    * deliberately lets a stuck apply finish with the controller in reset.
    */
  def pll12UngateCheck(refMhz: Double): String = s"""
integer n12_a = 0, n12_b = 0, w12_a0 = 0, w12_a1 = 0, w12_b0 = 0, w12_b1 = 0;
always @(posedge `TILE_A.pll12.clk_out) n12_a = n12_a + 1;
always @(posedge `TILE_B.pll12.clk_out) n12_b = n12_b + 1;
initial forever begin
  n12_a = 0;
  n12_b = 0;
  #(1.0e6);
  w12_a1 = w12_a0;
  w12_a0 = n12_a;
  w12_b1 = w12_b0;
  w12_b0 = n12_b;
end
bit pll12_ungate_waived = 1'b0;
integer pll12_ungates = 0;
task automatic check_pll12_ungate(input string die, input integer w0, input integer w1);
  real want;
  want = 120.0 * ${refMhz};
  if (pll12_ungate_waived) begin
    $$display("  die %s: main clock opened onto PLL12 at %0d MHz with its controller in reset (check waived)", die, w0);
    return;
  end
  pll12_ungates = pll12_ungates + 1;
  $$display("  die %s: main clock opened onto PLL12 at %0d then %0d MHz over the last two 1 us windows (target %0.0f)",
            die, w1, w0, want);
  if (w0 - w1 > 4 || w1 - w0 > 4 || w0 < want * 0.997 || w0 > want * 1.003)
    $$fatal(1, "die %s: the main clock opened onto PLL12 before it locked", die);
endtask
always @(negedge `CLKREGS_A.cfgGate)
  if (`CLKREGS_A.live_mainClkSel == 2'd1) check_pll12_ungate("A", w12_a0, w12_a1);
always @(negedge `CLKREGS_B.cfgGate)
  if (`CLKREGS_B.live_mainClkSel == 2'd1) check_pll12_ungate("B", w12_b0, w12_b1);
"""

  private val topItemsText: String = """
`define LTSM_A TwoDieSimTop.harness.dieA_ucieTL.controller.ucieDigital_logicalPhy.ltsm
`define LTSM_B TwoDieSimTop.harness.dieB_ucieTL.controller.ucieDigital_logicalPhy.ltsm
`define TILE_A TwoDieSimTop.harness.dieA_ucieTL.phy.clkTile
`define TILE_B TwoDieSimTop.harness.dieB_ucieTL.phy.clkTile
`define SIG_A TwoDieSimTop.harness.dieA_ucieTL.signals

// Both dies' clocking (`ctrl_clocking`), then entry 0, 4 GT/s, checked on
// both tiles: divided by 4 at edge select 1, at 25 taps (the entry's phase,
// or with `manual` the direct registers').
bit first_apply_check_at_end = 1'b0;
task automatic set_clocking(input bit manual);
  fork
    dieA.ctrl_clocking(manual);
    dieB.ctrl_clocking(manual);
  join
  if (first_apply_check_at_end)
    $display("  the rate table's first apply: A /%0d, B /%0d (checked at the end instead)",
              1 << `TILE_A.TxClkDiv, 1 << `TILE_B.TxClkDiv);
  else expect_tiles(4'd0, manual, "the rate table's first apply");
endtask

// The tiles' division and forwarded clock phase on both dies, as the rate
// table's entry for rate `code` (0 or 3) sets them, or the direct registers
// with `manual`, which hold the 4 GT/s phase.
task automatic expect_tiles(input [3:0] code, input bit manual, input string what);
  int div, coarse, coarse_b, taps;
  div = code == 4'd3 ? 0 : 2;
  coarse = (code == 4'd0 && !manual) ? dieA.ctrl_div4_coarse : 0;
  coarse_b = (code == 4'd0 && !manual) ? dieB.ctrl_div4_coarse : 0;
  taps = (code == 4'd3 && !manual) ? 34 : 25;
  $display("  %s: A /%0d phase %0d %0d taps edge %0d, B /%0d phase %0d %0d taps edge %0d", what,
           1 << `TILE_A.TxClkDiv, `TILE_A.TxClkPhase, $countones(`TILE_A.PhaseSel), `TILE_A.ClkGateEdgeSel,
           1 << `TILE_B.TxClkDiv, `TILE_B.TxClkPhase, $countones(`TILE_B.PhaseSel), `TILE_B.ClkGateEdgeSel);
  if (`TILE_A.TxClkDiv != div || `TILE_B.TxClkDiv != div)
    $fatal(1, "%s: the tiles are not divided by %0d", what, 1 << div);
  if (`TILE_A.ClkGateEdgeSel !== 1'b1 || `TILE_B.ClkGateEdgeSel !== 1'b1)
    $fatal(1, "%s: the tiles are not at edge select 1", what);
  if (`TILE_A.TxClkPhase != coarse || $countones(`TILE_A.PhaseSel) != taps ||
      `TILE_B.TxClkPhase != coarse_b || $countones(`TILE_B.PhaseSel) != taps)
    $fatal(1, "%s: the tiles are not at coarse phase %0d (A), %0d (B) and %0d taps", what, coarse, coarse_b, taps);
endtask

// PLL8's edges on each die, for `wait_plls`.
integer n_pll8_a = 0, n_pll8_b = 0;
always @(posedge `TILE_A.pll8.clk_out) n_pll8_a = n_pll8_a + 1;
always @(posedge `TILE_B.pll8.clk_out) n_pll8_b = n_pll8_b + 1;

// The PLL models are bang-bang loops that take microseconds to settle, and
// the tile ties their lock outputs high, so this waits until both dies'
// PLL8s hold within 2 MHz over two 1 us windows, as software on silicon
// would wait for lock.
task automatic wait_plls();
  integer a, b, qa, qb;
  qa = -100;
  qb = -100;
  for (int w = 1; w <= 60; w++) begin
    n_pll8_a = 0;
    n_pll8_b = 0;
    #(1.0e6);
    a = n_pll8_a;
    b = n_pll8_b;
    if (a - qa <= 2 && qa - a <= 2 && b - qb <= 2 && qb - b <= 2) begin
      $display("  PLL8s settled within %0d us: A %0d MHz, B %0d MHz", w, a, b);
      return;
    end
    qa = a;
    qb = b;
  end
  $fatal(1, "the PLL8s were still moving after 60 us: A %0d MHz, B %0d MHz", a, b);
endtask

// PHYRETRAIN entries on each die. And the LINKSPEEDs in which a die's
// partner asked to exit to PHYRETRAIN before this die's first req (error,
// done or its own exit to PHY retrain) went out: the partner's responder
// waits for that req.
integer phyretrain_a = 0, phyretrain_b = 0, ls_late_a = 0, ls_late_b = 0;
always @(`LTSM_A.io_currentState)
  if (`LTSM_A.io_currentState == 5'h15) phyretrain_a = phyretrain_a + 1;
always @(`LTSM_B.io_currentState)
  if (`LTSM_B.io_currentState == 5'h15) phyretrain_b = phyretrain_b + 1;
`define MBT_REQ_A `LTSM_A.mbTrainSM.requester
`define MBT_REQ_B `LTSM_B.mbTrainSM.requester
bit ls_owed_a = 1'b0, ls_owed_b = 1'b0;
always @(posedge `MBT_REQ_A.clock)
  if (`MBT_REQ_A.currentState != 4'd11) ls_owed_a = 1'b0;
  else if (!ls_owed_a && (`MBT_REQ_A.io_remoteExitingToPhyretrain || `MBT_REQ_A.io_remotePhyRetrainReq) &&
           (`MBT_REQ_A.substateReg == 4'd1 ||
            (`MBT_REQ_A.substateReg == 4'd2 || `MBT_REQ_A.substateReg == 4'd5 ||
             `MBT_REQ_A.substateReg == 4'd6) && !`MBT_REQ_A.sbMsgExchanger.io_msgSent)) begin
    ls_owed_a = 1'b1;
    ls_late_a = ls_late_a + 1;
    $display("  [%0t] B asked to exit to PHYRETRAIN before A's first LINKSPEED req went out (A in s%0d)",
             $time, `MBT_REQ_A.substateReg);
  end
always @(posedge `MBT_REQ_B.clock)
  if (`MBT_REQ_B.currentState != 4'd11) ls_owed_b = 1'b0;
  else if (!ls_owed_b && (`MBT_REQ_B.io_remoteExitingToPhyretrain || `MBT_REQ_B.io_remotePhyRetrainReq) &&
           (`MBT_REQ_B.substateReg == 4'd1 ||
            (`MBT_REQ_B.substateReg == 4'd2 || `MBT_REQ_B.substateReg == 4'd5 ||
             `MBT_REQ_B.substateReg == 4'd6) && !`MBT_REQ_B.sbMsgExchanger.io_msgSent)) begin
    ls_owed_b = 1'b1;
    ls_late_b = ls_late_b + 1;
    $display("  [%0t] A asked to exit to PHYRETRAIN before B's first LINKSPEED req went out (B in s%0d)",
             $time, `MBT_REQ_B.substateReg);
  end
// With this set, when each die's LINKSPEED point test ends and when its
// responder takes the partner's exit to PHY retrain req
bit ls_trace = 1'b0;
always @(posedge `MBT_REQ_A.clock)
  if (ls_trace && `MBT_REQ_A.currentState == 4'd11 && `MBT_REQ_A.substateReg == 4'd1 &&
      `MBT_REQ_A.io_txPtTestReqIntfIo_done)
    $display("  [%0t] A's LINKSPEED point test ended", $time);
always @(posedge `MBT_REQ_B.clock)
  if (ls_trace && `MBT_REQ_B.currentState == 4'd11 && `MBT_REQ_B.substateReg == 4'd1 &&
      `MBT_REQ_B.io_txPtTestReqIntfIo_done)
    $display("  [%0t] B's LINKSPEED point test ended", $time);
always @(`LTSM_A.mbTrainSM.responder.substateReg)
  if (ls_trace && `LTSM_A.mbTrainSM.responder.currentState == 4'd11 &&
      `LTSM_A.mbTrainSM.responder.substateReg == 4'd6)
    $display("  [%0t] A took B's exit to PHY retrain req", $time);
always @(`LTSM_B.mbTrainSM.responder.substateReg)
  if (ls_trace && `LTSM_B.mbTrainSM.responder.currentState == 4'd11 &&
      `LTSM_B.mbTrainSM.responder.substateReg == 4'd6)
    $display("  [%0t] B took A's exit to PHY retrain req", $time);

// The software trainer sweeps its forwarded clock through bad phases in
// DATATRAINCENTER1 on purpose, so with this set the data check holds while
// either die is there and checks the phase the trainer settles on.
bit hold_data_check_in_sweep = 1'b0;
always @(`LTSM_A.io_currentState or `LTSM_B.io_currentState)
  if (hold_data_check_in_sweep)
    data_sampling_hold = `LTSM_A.io_currentState == 5'h0f || `LTSM_B.io_currentState == 5'h0f;

// Each software trainer sweep point: the die's delay taps and the partner's
// per-lane verdict (data lane 0 rightmost).
`define REQ_A `LTSM_A.txPtTestRequester
`define REQ_B `LTSM_B.txPtTestRequester
always @(posedge `REQ_A.resultValid) if (hold_data_check_in_sweep)
  $display("  %0.3f us: A sweep point at %0d taps: lanes %b", $realtime / 1e6,
           $countones(`TILE_A.PhaseSel), `REQ_A.io_txInitPtTestResults_bits_SWEEP);
always @(posedge `REQ_B.resultValid) if (hold_data_check_in_sweep)
  $display("  %0.3f us: B sweep point at %0d taps: lanes %b", $realtime / 1e6,
           $countones(`TILE_B.PhaseSel), `REQ_B.io_txInitPtTestResults_bits_SWEEP);

// Both dies' PLL clocking (`ctrl_clocking_pll`), the PLLs settled, and
// entry 0 (PLL8 divided by 4) checked on both tiles.
task automatic set_clocking_pll(input [63:0] div4_taps);
  fork
    dieA.ctrl_clocking_pll(div4_taps);
    dieB.ctrl_clocking_pll(div4_taps);
  join
  wait_plls();
  if (`TILE_A.MainClkSel != 0 || `TILE_B.MainClkSel != 0 || `TILE_A.TxClkDiv != 2 || `TILE_B.TxClkDiv != 2)
    $fatal(1, "the rate table's entry 0 (PLL8 divided by 4) is not on the tiles");
endtask

// The rate a software-trained link runs at: both controllers' rate code, the
// tiles on that rate's entry (5: X2 undivided; 4: PLL12 undivided; 3: PLL8
// undivided; 2: PLL12 divided by 2; 1: PLL8 divided by 2), and the phase each
// die's trainer left.
task automatic expect_rate_sw(input [3:0] code);
  reg [63:0] a, b;
  int sel, div;
  dieA.read_reg(`FREQ_SEL_OBSERVED, a);
  dieB.read_reg(`FREQ_SEL_OBSERVED, b);
  sel = code == 4'd5 ? 2 : (code == 4'd2 || code == 4'd4) ? 1 : 0;
  div = (code == 4'd1 || code == 4'd2) ? 1 : code == 4'd0 ? 2 : 0;
  $display("  negotiated rate codes: A %0d, B %0d; tiles A main %0d /%0d phase %0d %0d taps, B main %0d /%0d phase %0d %0d taps",
           a, b, `TILE_A.MainClkSel, 1 << `TILE_A.TxClkDiv, `TILE_A.TxClkPhase, $countones(`TILE_A.PhaseSel),
           `TILE_B.MainClkSel, 1 << `TILE_B.TxClkDiv, `TILE_B.TxClkPhase, $countones(`TILE_B.PhaseSel));
  if (a != code || b != code)
    $fatal(1, "the link trained at rate codes %0d and %0d, not %0d", a, b, code);
  if (`TILE_A.MainClkSel != sel || `TILE_B.MainClkSel != sel || `TILE_A.TxClkDiv != div || `TILE_B.TxClkDiv != div)
    $fatal(1, "the tiles are not on rate %0d's entry", code);
endtask

// The rate the link trained at: both controllers' rate code, and both
// tiles on that rate's entry.
task automatic expect_rate(input [3:0] code, input bit manual);
  reg [63:0] a, b;
  dieA.read_reg(`FREQ_SEL_OBSERVED, a);
  dieB.read_reg(`FREQ_SEL_OBSERVED, b);
  $display("  negotiated rate codes: A %0d, B %0d", a, b);
  if (a != code || b != code)
    $fatal(1, "the link trained at rate codes %0d and %0d, not %0d", a, b, code);
  expect_tiles(code, manual, "trained");
endtask
// link_status's bit in LinkStatus: `Codegen.linkStatusLinkUpBit`.
localparam int LINK_UP_BIT = 15;

// Set while die B's RX crossing may overflow (`expectRxOverflowB`). Such a
// scenario gates the simulation's assertion stops on it (`STOP_COND`), and
// its log may then hold that assertion and no other.
bit rx_overflow_allowed = 0;

function automatic bit link_up(input [31:0] s);
  return s[LINK_UP_BIT];
endfunction

// Every LTSM state change on either die, with the error flags at the time.
always @(`LTSM_A.io_currentState)
  $display("  %0.3f us: LTSM A -> 0x%0h (timed out %0d, fatal %0d)", $realtime / 1e6,
           `LTSM_A.io_currentState, `LTSM_A.trainingTimedout, `LTSM_A.fatalTrainingError);
always @(`LTSM_B.io_currentState)
  $display("  %0.3f us: LTSM B -> 0x%0h (timed out %0d, fatal %0d)", $realtime / 1e6,
           `LTSM_B.io_currentState, `LTSM_B.trainingTimedout, `LTSM_B.fatalTrainingError);

// Each die's exits from ACTIVE. A PHY retrain keeps LinkStatus up, so only
// the LTSM shows one.
int active_exits_a = 0, active_exits_b = 0;
bit in_active_a = 0, in_active_b = 0;
always @(`LTSM_A.io_currentState) begin
  if (in_active_a && `LTSM_A.io_currentState != 5'h17) active_exits_a++;
  in_active_a = `LTSM_A.io_currentState == 5'h17;
end
always @(`LTSM_B.io_currentState) begin
  if (in_active_b && `LTSM_B.io_currentState != 5'h17) active_exits_b++;
  in_active_b = `LTSM_B.io_currentState == 5'h17;
end

// Each die's entries into TRAINERROR. With training retries the LTSM passes
// through it on every failed attempt, so its state at the end shows little.
int trainerrors_a = 0, trainerrors_b = 0;
always @(`LTSM_A.io_currentState) if (`LTSM_A.io_currentState == 5'h18) trainerrors_a++;
always @(`LTSM_B.io_currentState) if (`LTSM_B.io_currentState == 5'h18) trainerrors_b++;

// The first sideband words each LTSM takes, and the forwarded sideband clock
// edges that reach each die's bump.
int sb_words_a = 0, sb_words_b = 0;
longint sb_clk_edges_ab = 0, sb_clk_edges_ba = 0;
always @(posedge `LTSM_A.clock)
  if (`LTSM_A.io_sbLaneIo_rx_valid && `LTSM_A.io_sbLaneIo_rx_ready) begin
    if (sb_words_a < 6)
      $display("  %0.3f us: A LTSM took sideband word %h (SBINIT pattern count %0d)", $realtime / 1e6,
               `LTSM_A.io_sbLaneIo_rx_bits_data, `LTSM_A.sbInitPatternCounter);
    sb_words_a++;
  end
always @(posedge `LTSM_B.clock)
  if (`LTSM_B.io_sbLaneIo_rx_valid && `LTSM_B.io_sbLaneIo_rx_ready) begin
    if (sb_words_b < 6)
      $display("  %0.3f us: B LTSM took sideband word %h (SBINIT pattern count %0d)", $realtime / 1e6,
               `LTSM_B.io_sbLaneIo_rx_bits_data, `LTSM_B.sbInitPatternCounter);
    sb_words_b++;
  end
always @(posedge TwoDieSimTop.harness.channelAtoB.sbRxClk) sb_clk_edges_ab++;
always @(posedge TwoDieSimTop.harness.channelBtoA.sbRxClk) sb_clk_edges_ba++;

// REPAIRCLK: the clock-detect sequencer's phases, the first words the
// pattern reader scores in each window, and the responder's verdict.
`define CLKREGS_A TwoDieSimTop.harness.dieA_ucieTL.clkRegs
`define CLKREGS_B TwoDieSimTop.harness.dieB_ucieTL.clkRegs
`define PR_A TwoDieSimTop.harness.dieA_ucieTL.controller.ucieDigital_logicalPhy.mainbandRx.patternReader
`define PR_B TwoDieSimTop.harness.dieB_ucieTL.controller.ucieDigital_logicalPhy.mainbandRx.patternReader
`define RESP_A `LTSM_A.mbInitSM.responder
`define RESP_B `LTSM_B.mbInitSM.responder
always @(`CLKREGS_A.repairState)
  $display("  %0.3f us: A clock-detect state %0d (req %0d, gating %0d, on TX clock %0d, ack %0d)", $realtime / 1e6,
           `CLKREGS_A.repairState, `CLKREGS_A.repairReqSync, `CLKREGS_A.repairGating, `CLKREGS_A.repairApplied, `CLKREGS_A.repairAck);
always @(`CLKREGS_B.repairState)
  $display("  %0.3f us: B clock-detect state %0d (req %0d, gating %0d, on TX clock %0d, ack %0d)", $realtime / 1e6,
           `CLKREGS_B.repairState, `CLKREGS_B.repairReqSync, `CLKREGS_B.repairGating, `CLKREGS_B.repairApplied, `CLKREGS_B.repairAck);
int pr_words_a = 0, pr_words_b = 0;
always @(posedge `PR_A.clock) begin
  if (`PR_A.io_interfaceIo_req_valid) pr_words_a = 0;
  if (`PR_A.state == 2'd1 && `PR_A.io_mbRxValid && pr_words_a < 10 &&
      (`PR_A.patternTypeReg != 2'd0 || `PR_A.io_mbRxLaneIo_clkP != 0 || `PR_A.io_mbRxLaneIo_trk != 0)) begin
    $display("  %0.3f us: A reader type %0d word %0d: clkP %h trk %h valid %h data0 %h lfsr0 %h (locked %0d, phase %0d, counts %0d %0d %0d)",
             $realtime / 1e6, `PR_A.patternTypeReg, pr_words_a, `PR_A.io_mbRxLaneIo_clkP, `PR_A.io_mbRxLaneIo_trk, `PR_A.io_mbRxLaneIo_valid,
             `PR_A.io_mbRxLaneIo_data_0, `PR_A.io_rxLfsrCtrl_pattern_0,
             `PR_A.clkLocked, `PR_A.clkPhaseReg, `PR_A.patternCounterReg_0, `PR_A.patternCounterReg_1, `PR_A.patternCounterReg_2);
    pr_words_a++;
  end
  if (`PR_A.io_interfaceIo_done && `PR_A.state == 2'd1)
    $display("  %0.3f us: A reader done after %0d words: counts %0d %0d %0d, saw a burst %0d, locked %0d",
             $realtime / 1e6, pr_words_a, `PR_A.patternCounterReg_0, `PR_A.patternCounterReg_1, `PR_A.patternCounterReg_2,
             `PR_A.sawBurst, `PR_A.clkLocked);
end
always @(posedge `PR_B.clock) begin
  if (`PR_B.io_interfaceIo_req_valid) pr_words_b = 0;
  if (`PR_B.state == 2'd1 && `PR_B.io_mbRxValid && pr_words_b < 10 &&
      (`PR_B.patternTypeReg != 2'd0 || `PR_B.io_mbRxLaneIo_clkP != 0 || `PR_B.io_mbRxLaneIo_trk != 0)) begin
    $display("  %0.3f us: B reader type %0d word %0d: clkP %h trk %h valid %h data0 %h lfsr0 %h (locked %0d, phase %0d, counts %0d %0d %0d)",
             $realtime / 1e6, `PR_B.patternTypeReg, pr_words_b, `PR_B.io_mbRxLaneIo_clkP, `PR_B.io_mbRxLaneIo_trk, `PR_B.io_mbRxLaneIo_valid,
             `PR_B.io_mbRxLaneIo_data_0, `PR_B.io_rxLfsrCtrl_pattern_0,
             `PR_B.clkLocked, `PR_B.clkPhaseReg, `PR_B.patternCounterReg_0, `PR_B.patternCounterReg_1, `PR_B.patternCounterReg_2);
    pr_words_b++;
  end
  if (`PR_B.io_interfaceIo_done && `PR_B.state == 2'd1)
    $display("  %0.3f us: B reader done after %0d words: counts %0d %0d %0d, saw a burst %0d, locked %0d",
             $realtime / 1e6, pr_words_b, `PR_B.patternCounterReg_0, `PR_B.patternCounterReg_1, `PR_B.patternCounterReg_2,
             `PR_B.sawBurst, `PR_B.clkLocked);
end
// The RX aligner through MBINIT's pattern states on each die: every word the
// reader takes from REPAIRVAL to REPAIRMB, with the aligner's input, output,
// shift and lock.
`define ALN_A TwoDieSimTop.harness.dieA_ucieTL.controller.ucieDigital_logicalPhy.mainbandRx.aligner
`define ALN_B TwoDieSimTop.harness.dieB_ucieTL.controller.ucieDigital_logicalPhy.mainbandRx.aligner
int aln_words_a = 0, aln_words_b = 0;
// A fresh budget of words in each LTSM state
always @(`LTSM_A.io_currentState) aln_words_a = 0;
always @(`LTSM_B.io_currentState) aln_words_b = 0;
always @(posedge `PR_A.clock)
  if (`LTSM_A.io_currentState >= 5'h5 && `LTSM_A.io_currentState <= 5'h7 && `PR_A.io_mbRxValid && aln_words_a < 40 &&
      (`ALN_A.io_in_valid != 0 || `ALN_A.io_out_valid != 0)) begin
    $display("  %0.3f us: A aligner word %0d in state 0x%0h: in valid %h data0 %h -> out valid %h data0 %h; shift %0d locked %0d burst %0d offset %0d idle %0d; reader state %0d type %0d count0 %0d",
             $realtime / 1e6, aln_words_a, `LTSM_A.io_currentState, `ALN_A.io_in_valid, `ALN_A.io_in_data_0, `ALN_A.io_out_valid, `ALN_A.io_out_data_0,
             `ALN_A.shiftReg, `ALN_A.locked, `ALN_A.io_burstStart, `ALN_A.io_offset, `ALN_A.idleRun,
             `PR_A.state, `PR_A.patternTypeReg, `PR_A.patternCounterReg_0);
    aln_words_a++;
  end
always @(posedge `PR_B.clock)
  if (`LTSM_B.io_currentState >= 5'h5 && `LTSM_B.io_currentState <= 5'h7 && `PR_B.io_mbRxValid && aln_words_b < 40 &&
      (`ALN_B.io_in_valid != 0 || `ALN_B.io_out_valid != 0)) begin
    $display("  %0.3f us: B aligner word %0d in state 0x%0h: in valid %h data0 %h -> out valid %h data0 %h; shift %0d locked %0d burst %0d offset %0d idle %0d; reader state %0d type %0d count0 %0d",
             $realtime / 1e6, aln_words_b, `LTSM_B.io_currentState, `ALN_B.io_in_valid, `ALN_B.io_in_data_0, `ALN_B.io_out_valid, `ALN_B.io_out_data_0,
             `ALN_B.shiftReg, `ALN_B.locked, `ALN_B.io_burstStart, `ALN_B.io_offset, `ALN_B.idleRun,
             `PR_B.state, `PR_B.patternTypeReg, `PR_B.patternCounterReg_0);
    aln_words_b++;
  end

// Where die A's RX valid lane comparator decides x: the data moved inside
// the comparator's aperture, so the sampling edge sat on a data transition.
`define RXV_A TwoDieSimTop.harness.dieA_ucieTL.phy.rxvalid.verilogBlackBox
int rxv_x_a = 0;
always @(`RXV_A.odd)
  if (`RXV_A.odd === 1'bx && rxv_x_a < 20) begin
    $display("  %0.4f us: A valid lane rising-edge sample x: data changed %0.1f ps before the edge (LTSM 0x%0h)",
             $realtime / 1e6, `RXV_A.t_o - `RXV_A.t_chg, `LTSM_A.io_currentState);
    rxv_x_a++;
  end
always @(`RXV_A.even)
  if (`RXV_A.even === 1'bx && rxv_x_a < 20) begin
    $display("  %0.4f us: A valid lane falling-edge sample x: data changed %0.1f ps before the edge (LTSM 0x%0h)",
             $realtime / 1e6, `RXV_A.t_e - `RXV_A.t_chg, `LTSM_A.io_currentState);
    rxv_x_a++;
  end

// Die A's bump around the REVERSALMB burst: when valid changes, when the
// forwarded clock rises, and when the valid lane's tile samples (the tile's
// full-rate clock after its delay line), to 0.1 ps.
int ba_ev = 0;
always @(TwoDieSimTop.harness.channelBtoA.rxValid)
  if (`LTSM_A.io_currentState == 5'h6 && ba_ev < 40) begin
    $display("  %0.4f us: A bump valid -> %b", $realtime / 1e6, TwoDieSimTop.harness.channelBtoA.rxValid);
    ba_ev++;
  end
always @(posedge TwoDieSimTop.harness.channelBtoA.rxClkP)
  if (`LTSM_A.io_currentState == 5'h6 && ba_ev < 40) begin
    $display("  %0.4f us: A bump forwarded clock rises", $realtime / 1e6);
    ba_ev++;
  end
always @(posedge `RXV_A.clk)
  if (`LTSM_A.io_currentState == 5'h6 && ba_ev < 40) begin
    $display("  %0.4f us: A valid tile samples (rising), din %b", $realtime / 1e6, `RXV_A.din);
    ba_ev++;
  end

// The TX-initiated point test's per-lane results, as each requester gets them
always @(posedge `LTSM_A.clock)
  if (`LTSM_A.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_valid)
    $display("  %0.3f us: A point test results: lanes 0..3 %0d%0d%0d%0d, 12..15 %0d%0d%0d%0d", $realtime / 1e6,
             `LTSM_A.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_bits_0, `LTSM_A.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_bits_1,
             `LTSM_A.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_bits_2, `LTSM_A.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_bits_3,
             `LTSM_A.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_bits_12, `LTSM_A.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_bits_13,
             `LTSM_A.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_bits_14, `LTSM_A.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_bits_15);
always @(posedge `LTSM_B.clock)
  if (`LTSM_B.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_valid)
    $display("  %0.3f us: B point test results: lanes 0..3 %0d%0d%0d%0d, 12..15 %0d%0d%0d%0d", $realtime / 1e6,
             `LTSM_B.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_bits_0, `LTSM_B.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_bits_1,
             `LTSM_B.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_bits_2, `LTSM_B.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_bits_3,
             `LTSM_B.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_bits_12, `LTSM_B.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_bits_13,
             `LTSM_B.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_bits_14, `LTSM_B.mbInitSM.requester.io_txPtTestReqInterfaceIo_ptTestResults_bits_15);
always @(posedge `RESP_A.clock)
  if (`RESP_A.io_patternReaderIo_resp_valid && `RESP_A.io_patternReaderIo_verdictFinal && `RESP_A.io_patternReaderIo_resp_ready)
    $display("  %0.3f us: A responder takes verdict RCKP %0d RCKN %0d RTRK %0d (settled %0d)", $realtime / 1e6,
             `RESP_A.io_patternReaderIo_resp_bits_perLaneStatusBits_0, `RESP_A.io_patternReaderIo_resp_bits_perLaneStatusBits_1,
             `RESP_A.io_patternReaderIo_resp_bits_perLaneStatusBits_2, `RESP_A.io_rxClkSrcSettled);
// A's last responder verdict, 1 passing. REPAIRCLK is MBINIT's first, and
// there bits 2:0 are RTRK, RCKN and RCKP.
logic [2:0] repair_verdict_a = 'x;
always @(posedge `RESP_A.clock)
  if (`RESP_A.io_patternReaderIo_resp_valid && `RESP_A.io_patternReaderIo_verdictFinal && `RESP_A.io_patternReaderIo_resp_ready)
    repair_verdict_a = {`RESP_A.io_patternReaderIo_resp_bits_perLaneStatusBits_2, `RESP_A.io_patternReaderIo_resp_bits_perLaneStatusBits_1,
                        `RESP_A.io_patternReaderIo_resp_bits_perLaneStatusBits_0};
always @(posedge `RESP_B.clock)
  if (`RESP_B.io_patternReaderIo_resp_valid && `RESP_B.io_patternReaderIo_verdictFinal && `RESP_B.io_patternReaderIo_resp_ready)
    $display("  %0.3f us: B responder takes verdict RCKP %0d RCKN %0d RTRK %0d (settled %0d)", $realtime / 1e6,
             `RESP_B.io_patternReaderIo_resp_bits_perLaneStatusBits_0, `RESP_B.io_patternReaderIo_resp_bits_perLaneStatusBits_1,
             `RESP_B.io_patternReaderIo_resp_bits_perLaneStatusBits_2, `RESP_B.io_rxClkSrcSettled);

// Polls both dies' DVSEC LinkStatus until both report link-up, or `limit_ps`
// passes, reporting the LTSM states along the way.
task automatic wait_link_up(input longint limit_ps, output bit up_a, output bit up_b);
  reg [31:0] sa, sb;
  realtime t0, t_err;
  int polls;
  bit err_seen;
  t0 = $realtime;
  polls = 0;
  err_seen = 0;
  up_a = 0;
  up_b = 0;
  while (!(up_a && up_b) && $realtime - t0 < limit_ps) begin
    dieA.read_link_status(sa);
    dieB.read_link_status(sb);
    up_a = link_up(sa);
    up_b = link_up(sb);
    polls++;
    // A die in TRAINERROR is not coming up by itself: give its partner a
    // little while to follow, then stop waiting at the next one. A die with
    // retries passes through it on every failed attempt.
    if (`LTSM_A.io_currentState == 5'h18 || `LTSM_B.io_currentState == 5'h18) begin
      if (!err_seen) begin
        err_seen = 1;
        t_err = $realtime;
      end else if ($realtime - t_err > 30e6) break;
    end
    if (polls % 200 == 0)
      $display("  %0.1f us: LTSM A 0x%0h B 0x%0h, LinkStatus A %h B %h", $realtime / 1e6,
               `LTSM_A.io_currentState, `LTSM_B.io_currentState, sa, sb);
  end
  $display("  link up A %0d B %0d after %0.1f us (%0d polls)", up_a, up_b,
           ($realtime - t0) / 1e6, polls);
endtask

// Waits for die A's LTSM to leave ACTIVE and come back with LinkStatus up and
// Link Training/Retraining clear. A retrain keeps the link up throughout, so
// LinkStatus alone does not show it.
task automatic wait_retrain(input longint limit_ps, output bit retrained);
  reg [31:0] s;
  realtime t0;
  bit left, stayed_up, saw_training;
  t0 = $realtime;
  left = 0;
  stayed_up = 1;
  saw_training = 0;
  retrained = 0;
  while (!retrained && $realtime - t0 < limit_ps) begin
    if (`LTSM_A.io_currentState != 'h17) left = 1;
    dieA.read_link_status(s);
    if (!link_up(s)) stayed_up = 0;
    if (s[16]) saw_training = 1;
    if (left && `LTSM_A.io_currentState == 'h17 && link_up(s) && !s[16]) retrained = 1;
  end
  $display("  retrain %0s after %0.1f us (LinkStatus up throughout %0d, Training/Retraining seen %0d)",
           retrained ? "done" : (left ? "left ACTIVE, not back" : "never left ACTIVE"),
           ($realtime - t0) / 1e6, stayed_up, saw_training);
endtask

// Waits for both dies to leave ACTIVE after the exit counts given and come
// back, LinkStatus up and Link Training/Retraining clear on both.
task automatic wait_both_retrained(input longint limit_ps, input int exits_a0, input int exits_b0,
                                   output bit retrained);
  reg [31:0] sa, sb;
  realtime t0;
  t0 = $realtime;
  retrained = 0;
  while (!retrained && $realtime - t0 < limit_ps) begin
    dieA.read_link_status(sa);
    dieB.read_link_status(sb);
    retrained = active_exits_a > exits_a0 && active_exits_b > exits_b0 &&
                `LTSM_A.io_currentState == 5'h17 && `LTSM_B.io_currentState == 5'h17 &&
                link_up(sa) && link_up(sb) && !sa[16] && !sb[16];
  end
  $display("  left ACTIVE A %0d B %0d times, %0s after %0.1f us", active_exits_a - exits_a0,
           active_exits_b - exits_b0, retrained ? "both back" : "not both back", ($realtime - t0) / 1e6);
endtask

task automatic status(input string tag);
  reg [63:0] v;
  reg [31:0] s;
  $display("== %s at %0.1f us: LTSM A 0x%0h B 0x%0h", tag, $realtime / 1e6,
           `LTSM_A.io_currentState, `LTSM_B.io_currentState);
  dieA.read_link_status(s); $display("  A LinkStatus %h", s);
  dieB.read_link_status(s); $display("  B LinkStatus %h", s);
  dieA.read_reg(`UNCORR_ERR_STATUS, v); $display("  A uncorrectable errors %h", v[31:0]);
  dieB.read_reg(`UNCORR_ERR_STATUS, v); $display("  B uncorrectable errors %h", v[31:0]);
  dieA.read_reg(`UNCORR_ERR_SEVERITY, v); $display("  A correctable errors %h", v[63:32]);
  dieB.read_reg(`UNCORR_ERR_SEVERITY, v); $display("  B correctable errors %h", v[63:32]);
  dieA.read_reg(`SB_RX_OVERFLOW, v); $display("  A PhyTest sideband overflow %0d", v);
  dieB.read_reg(`SB_RX_OVERFLOW, v); $display("  B PhyTest sideband overflow %0d", v);
  dieA.read_reg(`CLK_METER_RX_DIV, v); $display("  A RX divided clock meter %0d", v);
  dieB.read_reg(`CLK_METER_RX_DIV, v); $display("  B RX divided clock meter %0d", v);
  dieA.read_reg(`RX_UI_DELAY, v); $display("  A rxUiDelay %0d UI", v);
  dieB.read_reg(`RX_UI_DELAY, v); $display("  B rxUiDelay %0d UI", v);
  dieA.read_reg(`ERR_LOG0_STATE_NM0, v); $display("  A PHY error log 0/1 %h", v);
  dieB.read_reg(`ERR_LOG0_STATE_NM0, v); $display("  B PHY error log 0/1 %h", v);
  dieA.read_reg(`ERR_LOG1_STATE_NM3_M0, v); $display("  A PHY error log 2/3 %h", v);
  dieB.read_reg(`ERR_LOG1_STATE_NM3_M0, v); $display("  B PHY error log 2/3 %h", v);
  $display("  sideband clock edges at the bumps: A->B %0d, B->A %0d; LTSM sideband words A %0d B %0d",
           sb_clk_edges_ab, sb_clk_edges_ba, sb_words_a, sb_words_b);
endtask

// Every edge of each die's forwarded clock at its partner's P clock bump,
// and each gap of over 4 ns between edges in ACTIVE: a park. 4 ns is 64 UI at
// 16 GT/s and 16 UI at 4 GT/s, longer than any gap of a running clock.
// A park ended by a falling edge was high.
longint fwd_edges_ab = 0, fwd_edges_ba = 0;
int fwd_parks_ab = 0, fwd_parks_ba = 0;
int fwd_high_parks_ab = 0, fwd_high_parks_ba = 0;
realtime fwd_last_ab = 0, fwd_last_ba = 0;
always @(TwoDieSimTop.harness.channelAtoB.rxClkP) begin
  if (`LTSM_B.io_currentState == 5'h17 && $realtime - fwd_last_ab > 4000.0) begin
    fwd_parks_ab++;
    if (TwoDieSimTop.harness.channelAtoB.rxClkP === 1'b0) fwd_high_parks_ab++;
  end
  fwd_last_ab = $realtime;
  fwd_edges_ab++;
end
always @(TwoDieSimTop.harness.channelBtoA.rxClkP) begin
  if (`LTSM_A.io_currentState == 5'h17 && $realtime - fwd_last_ba > 4000.0) begin
    fwd_parks_ba++;
    if (TwoDieSimTop.harness.channelBtoA.rxClkP === 1'b0) fwd_high_parks_ba++;
  end
  fwd_last_ba = $realtime;
  fwd_edges_ba++;
end
// Set when both dies park low only: then no park may be high. Otherwise the
// parks alternate, so each direction must have had a high one.
bit expect_park_low_only = 1'b0;

// Both dies' clock mode: Rx Clock Mode Support and Select (PHY Capability
// [12:11] and PHY Control bit 5, one pair) and Clock Mode Status (PHY Status
// bit 5), each 0 for strobe and continuous otherwise (Support 10b).
task automatic expect_clock_mode(input bit strobe);
  reg [63:0] a, b, sa, sb;
  dieA.read_reg(`PHY_CAP_RSVD, a);
  dieB.read_reg(`PHY_CAP_RSVD, b);
  dieA.read_reg(`PHY_STATUS_RSVD, sa);
  dieB.read_reg(`PHY_STATUS_RSVD, sb);
  $display("  Rx Clock Mode Support A %0d B %0d, Select A %0d B %0d, Clock Mode Status A %0d B %0d",
           a[12:11], b[12:11], a[37], b[37], sa[5], sb[5]);
  if (strobe ? (a[12:11] != 0 || b[12:11] != 0 || a[37] || b[37] || sa[5] || sb[5])
             : (a[12:11] != 2 || b[12:11] != 2 || !a[37] || !b[37] || !sa[5] || !sb[5]))
    $fatal(1, "the dies are not in %s mode", strobe ? "strobe" : "continuous");
endtask

// The forwarded clocks over 2 us of an idle link, from 2 us after the last
// transfer: stopped in strobe mode, running otherwise. In strobe mode with
// `both_sent`, each must also have parked between the transfers before.
task automatic check_fwd_clock(input bit strobe, input bit both_sent = 1'b1);
  longint ab, ba;
  #(2.0e6);
  ab = fwd_edges_ab;
  ba = fwd_edges_ba;
  #(2.0e6);
  ab = fwd_edges_ab - ab;
  ba = fwd_edges_ba - ba;
  $display("  forwarded clock edges over 2 us idle: A->B %0d, B->A %0d; parks in ACTIVE so far: A->B %0d (%0d high), B->A %0d (%0d high)",
           ab, ba, fwd_parks_ab, fwd_high_parks_ab, fwd_parks_ba, fwd_high_parks_ba);
  if (strobe && (ab != 0 || ba != 0)) $fatal(1, "a forwarded clock runs on an idle link in strobe mode");
  if (strobe && both_sent && (fwd_parks_ab == 0 || fwd_parks_ba == 0))
    $fatal(1, "a forwarded clock never parked between transfers");
  if (strobe && both_sent && expect_park_low_only && (fwd_high_parks_ab != 0 || fwd_high_parks_ba != 0))
    $fatal(1, "a forwarded clock parked high with tx_clk_park_low set");
  if (strobe && both_sent && !expect_park_low_only && (fwd_high_parks_ab == 0 || fwd_high_parks_ba == 0))
    $fatal(1, "a forwarded clock never parked high: the parks don't alternate");
  // A's P clock trace to B, when the bench opens it, carries nothing
  if (!strobe && ((ab == 0 && !clkPBrokenAtoB) || ba == 0)) $fatal(1, "a forwarded clock stopped in continuous mode");
endtask

// One TileLink access from die `b` (0 A, 1 B) to the partner's RAM, given
// `limit_ps` to complete, under the register driver's own 20 us. `ok` is 0
// if it is still waiting then, and the access is dropped from the driver, so
// the link is not used again after that.
task automatic bounded_access(input bit b, input bit wr, input [63:0] addr, input [63:0] wdata,
                              input realtime limit_ps, output bit ok, output reg [63:0] rdata);
  bit done;
  reg [63:0] r;
  realtime t0;
  done = 0;
  fork
    begin
      if (wr && !b) dieA.mb_write(addr, wdata);
      else if (wr) dieB.mb_write(addr, wdata);
      else if (!b) dieA.mb_read(addr, r);
      else dieB.mb_read(addr, r);
      done = 1;
    end
  join_none
  t0 = $realtime;
  while (!done && $realtime - t0 < limit_ps) #(10000);
  ok = done;
  rdata = r;
  if (!done) disable fork;
endtask

// TileLink traffic one transfer at a time, with `gap_ps` of idle after each:
// die A writes `n` words into B's RAM and reads them back, then B the same
// into A's. Each access gets `limit_ps`. `ok` is 0 at the first that does not
// complete, which is left pending.
task automatic traffic_gapped(input int n, input [63:0] tag_a, input [63:0] tag_b,
                              input realtime gap_ps, input realtime limit_ps, output bit ok);
  reg [63:0] r;
  ok = 1;
  for (int d = 0; d < 2 && ok; d++)
    for (int i = 0; i < 2 * n && ok; i++) begin
      bounded_access(d, i < n, 64'h8 * (i % n), (d ? tag_b : tag_a) + (i % n), limit_ps, ok, r);
      if (!ok)
        $display("  %0.3f us: die %s's %s of word %0d got no response in %0.1f us", $realtime / 1e6,
                 d ? "B" : "A", i < n ? "write" : "read", i % n, limit_ps / 1e6);
      else if (i >= n && r !== (d ? tag_b : tag_a) + (i % n))
        $fatal(1, "die %s read back %h from word %0d, wanted %h", d ? "B" : "A", r, i % n, (d ? tag_b : tag_a) + (i % n));
      #(gap_ps);
    end
  if (ok) $display("  gapped traffic clean: %0d words each way, one at a time", n);
endtask

// Each die's controller RX aligner: the shift it locked in ACTIVE.
task automatic report_aligners();
  $display("  RX aligners: A offset %0d (shift %0d), B offset %0d (shift %0d)",
           `ALN_A.io_offset, `ALN_A.shiftReg, `ALN_B.io_offset, `ALN_B.shiftReg);
endtask

// TileLink traffic both ways at once: each die writes `n` words into the
// partner's RAM, then reads them back.
task automatic traffic(input int n, input [63:0] tag_a, input [63:0] tag_b);
  fork
    begin
      reg [63:0] r;
      realtime t0;
      for (int i = 0; i < n; i++) dieA.mb_write(64'h8 * i, tag_a + i);
      for (int i = 0; i < n; i++) begin
        t0 = $realtime;
        dieA.mb_read(64'h8 * i, r);
        if (i == 0) $display("  A->B->A read round trip %0.1f ns", ($realtime - t0) / 1000.0);
        if (r !== tag_a + i) $fatal(1, "die A read back %h from word %0d, wanted %h", r, i, tag_a + i);
      end
    end
    begin
      reg [63:0] r;
      realtime t0;
      for (int i = 0; i < n; i++) dieB.mb_write(64'h8 * i, tag_b + i);
      for (int i = 0; i < n; i++) begin
        t0 = $realtime;
        dieB.mb_read(64'h8 * i, r);
        if (i == 0) $display("  B->A->B read round trip %0.1f ns", ($realtime - t0) / 1000.0);
        if (r !== tag_b + i) $fatal(1, "die B read back %h from word %0d, wanted %h", r, i, tag_b + i);
      end
    end
  join
  $display("  traffic clean: %0d words each way", n);
endtask
"""

  /** Die A's write stream into die B ([[TwoDieBringup.writeBurst]]), then the
    * checks on die B: clean, or with `expectRxOverflowB` the loss reported and
    * the link back after both controllers restart.
    */
  def writeBurstBody(cfg: TwoDieBringup, n: Int, linkUpPs: Long): String = {
    val sb = new StringBuilder
    sb.append(s"""
  // Die A streams $n writes into die B's RAM, up to 128 outstanding, then
  // reads them back; the stream's own scoreboard checks every response.
  begin
    realtime t0;
    reg [63:0] u;
    reg [31:0] s;
    rx_overflow_allowed = ${if (cfg.expectRxOverflowB) 1 else 0};
    t0 = $$realtime;
    burstStartA = 1'b1;
    while (!burstDoneA && !burstErrorA && $$realtime - t0 < 20e6) #(10000);
    $$display("  %0.3f us: die A's stream: %0d of ${2 * n} responses after %0.1f us%s", $$realtime / 1e6,
              burstResponsesA, ($$realtime - t0) / 1e6, burstDoneA ? "" : ", stopped waiting");
    if (burstErrorA)
      $$display("  die A's stream got a wrong response, first to request %0d of ${2 * n}",
                burstErrorReqA);
    dieB.read_reg(`UNCORR_ERR_STATUS, u);
    dieB.read_link_status(s);
    $$display("  B uncorrectable errors %h, LinkStatus %h, LTSM B 0x%0h", u[31:0], s, `LTSM_B.io_currentState);
""")
    if (!cfg.expectRxOverflowB)
      sb.append(s"""
    if (burstErrorA) $$fatal(1, "die A's stream got a wrong response");
    if (!burstDoneA) $$fatal(1, "die A's stream stalled at %0d of ${2 * n} responses", burstResponsesA);
    if (u[2]) $$fatal(1, "die B reports an uncorrectable error after a clean stream");
    if (!link_up(s)) $$fatal(1, "die B left ACTIVE during a clean stream");
  end
""")
    else
      sb.append(s"""
    // Frames were lost, so some requests never reached B or their responses
    // never came back, and a read may find a write that was lost.
    if (burstDoneA) $$fatal(1, "die A's stream completed: die B's RX crossing did not overflow");
    if (!u[2]) $$fatal(1, "die B lost frames and reports nothing (Uncorrectable Error Status %h)", u[31:0]);
    if (link_up(s)) $$fatal(1, "die B stayed up after losing frames");
    // Die A's software stops its stream. Both controllers restart, which
    // clears the flag. The frames lost took credits with them, so both dies
    // restart their credits too (`creditFlowEnable` off and on), as after any
    // loss. Then they train again. Requests whose frames were lost stay
    // pending.
    burstStartA = 1'b0;
    rx_overflow_allowed = 0;
    fork
      begin
        dieA.ctrl_restart();
        dieA.write_reg(`CREDIT_FLOW_ENABLE, 64'h0);
        dieA.write_reg(`CREDIT_FLOW_ENABLE, 64'h1);
      end
      begin
        dieB.ctrl_restart();
        dieB.write_reg(`CREDIT_FLOW_ENABLE, 64'h0);
        dieB.write_reg(`CREDIT_FLOW_ENABLE, 64'h1);
      end
    join
    dieA.ctrl_start();
    wait_link_up(64'd$linkUpPs, up_a, up_b);
    if (!(up_a && up_b)) $$fatal(1, "the link did not come back after both controllers restarted");
    dieB.write_reg(`UNCORR_ERR_STATUS, 64'h3f);
    dieB.read_reg(`UNCORR_ERR_STATUS, u);
    $$display("  %0.3f us: link back; B uncorrectable errors %h after a clear", $$realtime / 1e6, u[31:0]);
    if (u[2]) $$fatal(1, "die B's overflow flag outlived its controller's reset");
    traffic(${cfg.trafficWords}, 64'hc000_0000_0000_0000, 64'hd000_0000_0000_0000);
  end
""")
    sb.toString
  }

  /** The scenario. */
  def body(cfg: TwoDieBringup, uiPs: Double): String = {
    val bypass = if (cfg.repairClkBypass) 1 else 0
    val manual = if (cfg.phaseManual) 1 else 0
    val numLanes = UcieTLParams().numLanes
    val lanes = Seq(
      "data 0" -> 0,
      "valid" -> Phy.validLane(numLanes),
      "track" -> Phy.trackLane(numLanes),
      "clock P" -> Phy.clkPLane(numLanes),
      "clock N" -> Phy.clkNLane(numLanes)
    )
    // PhyTest's EQ for the check: every driver segment, two of each EQ stack
    val eqTile = TxLaneCtlIO
      .codes(driver = TxLane.DriverSegments, eq = 2, delay = 0)
      .litValue
    val linkUpPs = (cfg.linkUpUs * 1e6).toLong
    val sb = new StringBuilder
    sb.append(s"""
begin : controller_two_die
  bit up_a, up_b, cycled;
  reg [63:0] v;
""")
    if (cfg.recalDriftPs.isDefined)
      sb.append("""
  // Both dies advertise and enable TARR, so the Tx adjust request is sent.
  dieA.ctrl_tarr = 1'b1;
  dieB.ctrl_tarr = 1'b1;
""")
    val fullRate = if (cfg.hwFullRate) 1 else 0
    val trainedCode = if (cfg.hwFullRate) 3 else 0
    // PLL settings software writes before the table's first apply carries
    // them to the PLLs.
    for ((reg, value) <- cfg.pll12Dbias.map("PLL12_DBIAS" -> _).toSeq)
      sb.append(s"""
  fork
    dieA.write_reg(`$reg, 64'd$value);
    dieB.write_reg(`$reg, 64'd$value);
  join
""")
    if (cfg.firstApplyCheckAtEnd)
      sb.append("""
  first_apply_check_at_end = 1'b1;
""")
    if (cfg.waitSidebandMeter)
      sb.append("""
  // The sideband clock has run, so the controller asks for rate 0
  fork
    dieA.wait_sideband_meter();
    dieB.wait_sideband_meter();
  join
""")
    cfg.pll8Fallback match {
      case Some(ClockFallback.BypassPins) =>
        sb.append(s"""
  // PLL8 refused, and the clocks back on the bypass pins: the rate table
  // carries the rate and the phase, as in every bypass scenario.
  set_clocking_bypass_fallback();
  dieA.ctrl_full_rate = $fullRate;
  dieB.ctrl_full_rate = $fullRate;
""")
      case Some(ClockFallback.Pll12Only(coarse, taps, fillAll, reapply)) =>
        sb.append(s"""
  // PLL8 refused, and every clock onto PLL12; the software trainer owns the
  // phase at the trained rate.
  set_clocking_pll12_fallback(64'd$coarse, 64'd$taps, ${
            if (fillAll) 1 else 0
          }, ${if (reapply) 1 else 0});
  hold_data_check_in_sweep = 1'b1;
""")
      case None =>
    }
    if (cfg.pll8Fallback.isDefined) ()
    else if (cfg.swTrainRate.isDefined)
      sb.append(s"""
  // The clocking as each die's software sets it off the PLLs: the rate table
  // carries every rate, and the software trainer owns the phase.
  set_clocking_pll(64'd${cfg.div4Taps});
  hold_data_check_in_sweep = 1'b1;
""")
    else
      sb.append(s"""
  // The clocking as each die's software sets it: the rate table carries the
  // rate, and the phase unless the direct registers keep it, so nothing is
  // centred by hand after this.
  set_clocking($manual);
  dieA.ctrl_full_rate = $fullRate;
  dieB.ctrl_full_rate = $fullRate;
""")
    for (
      (die, phase) <- Seq(
        "A" -> cfg.repairClkPhaseA,
        "B" -> cfg.repairClkPhaseB
      );
      (coarse, taps, edge) <- phase
    )
      sb.append(s"""
  // Die $die's own phase for REPAIRCLK's clock check, set with its controller
  // still in reset.
  die$die.set_repair_clk_phase(64'd1, 64'd$coarse, 64'd$taps, 64'd$edge);
""")
    sb.append(s"""
  clkPBrokenAtoB = ${if (cfg.clkPBroken) 1 else 0};
""")
    if (cfg.rxSampleNegedge)
      sb.append(s"""
  // Every RX lane on its backup handoff, for PhyTest's alignment run and the
  // controller alike.
  fork
    dieA.ctrl_rx_negedge(64'h1);
    dieB.ctrl_rx_negedge(64'h1);
  join
""")
    for (words <- cfg.strobeWords)
      sb.append(s"""
  // Both dies' software opts into strobe mode in ACTIVE, $words words of TX
  // postamble.
  dieA.ctrl_strobe = 1'b1;
  dieB.ctrl_strobe = 1'b1;
  dieA.ctrl_strobe_words = 64'd$words;
  dieB.ctrl_strobe_words = 64'd$words;
""")
    if (cfg.parkLowOnly)
      sb.append("""
  // Both dies park low only.
  dieA.ctrl_park_low = 1'b1;
  dieB.ctrl_park_low = 1'b1;
  expect_park_low_only = 1'b1;
""")
    if (cfg.generated || cfg.swTrainRate.isDefined) {
      val zqArgs = cfg.zqCodes.filterNot(_ => cfg.zqApplyAfter).map {
        case (r, p, n) => s"64'd$r, 64'd$p, 64'd$n"
      }
      val setup = (cfg.swTrainRate, zqArgs) match {
        case (Some(code), None) => s"setup_ucie_digital_sw_trained(64'd$code)"
        case (Some(code), Some(z)) =>
          s"setup_ucie_digital_sw_trained_zq(64'd$code, $z)"
        case (None, None) =>
          if (cfg.hwFullRate) "setup_ucie_digital_at_rate(64'd3)"
          else "setup_ucie_digital()"
        case (None, Some(z)) =>
          if (cfg.hwFullRate) s"setup_ucie_digital_at_rate_zq(64'd3, $z)"
          else s"setup_ucie_digital_zq($z)"
      }
      if (cfg.swPllLock)
        sb.append(s"""
  // Software lock detection from here on: every clock apply waits until
  // software opens the gate, which the bring-up's wait for link-up does once
  // `pll_lock_ungate` finds the PLLs locked.
  fork
    dieA.set_ungate_src(`CLK_UNGATE_SRC_MMIO, 64'd0);
    dieB.set_ungate_src(`CLK_UNGATE_SRC_MMIO, 64'd0);
  join
""")
      if (cfg.txClkDirect) sb.append(ControllerTwoDieTestDriver.directClk)
      if (cfg.dieBRegAccessNs > 0)
        sb.append(s"""
  dieB.regDrv.access_delay = ${cfg.dieBRegAccessNs}ns;
""")
      // With strobe, each die's software opts in first
      def run(die: String): String =
        cfg.strobeWords
          .map(w => s"die$die.set_strobe_in_active(64'd$w); ")
          .getOrElse("") +
          (if (cfg.parkLowOnly) s"die$die.set_tx_clk_park_low(64'd1); "
           else "") + s"die$die.$setup;"
      // Die A's software gives up before die B starts, and waits again after
      val aRun = cfg.giveUpPollsA match {
        case Some(_) =>
          s"""dieA.setup_gives_up(64'd${cfg.swTrainRate.get});
      dieA.read_link_status(v[31:0]);
      if (link_up(v[31:0])) $$fatal(1, "the link came up before die B started");
      $$display("  %0.3f us: die A's software gave up, LTSM 0x%0h", $$realtime / 1e6, `LTSM_A.io_currentState);
      #${cfg.dieBStartNs}ns;
      $$display("  %0.3f us: die A's software waits again", $$realtime / 1e6);
      dieA.wait_link_training_sw(`LINK_UP_POLL_TRIES);"""
        case None => run("A")
      }
      sb.append(s"""
  // Both chips' software at once, each polling its own link-up.
  fork
    begin
      $aRun
    end
    begin ${if (cfg.dieBStartNs > 0) s"#${cfg.dieBStartNs}ns; " else ""}${run(
          "B"
        )} end
  join
""")
      cfg.fallbackRate match {
        case Some(fallback) =>
          sb.append(s"""
  // The rate change waited on a PLL that never locked: `pll_lock_ungate`
  // refused it, and the bring-up gave up with the link down and the gate
  // shut. Each die's software abandons the change with its controller in
  // reset (the stuck apply then finishes onto a clock nothing uses), and
  // trains again with Target Link Speed $fallback.
  dieA.read_link_status(v[31:0]);
  if (link_up(v[31:0])) $$fatal(1, "the link came up on a PLL that never locked");
  $$display("  rate change refused: LTSM A 0x%0h B 0x%0h, both dies falling back to rate $fallback",
            `LTSM_A.io_currentState, `LTSM_B.io_currentState);
  pll12_ungate_waived = 1'b1;
  fork
    dieA.ctrl_pll_abandon();
    dieB.ctrl_pll_abandon();
  join
  pll12_ungate_waived = 1'b0;
  fork
    dieA.setup_ucie_digital_sw_trained(64'd$fallback);
    dieB.setup_ucie_digital_sw_trained(64'd$fallback);
  join
""")
        case None =>
      }
      sb.append(s"""
  wait_link_up(64'd${linkUpPs}, up_a, up_b);
""")
      for ((r, p, n) <- cfg.zqCodes if cfg.zqApplyAfter)
        sb.append(s"""
  // The ZQ codes, applied once the link is up
  fork
    dieA.zq_apply(64'd$r, 64'd$p, 64'd$n);
    dieB.zq_apply(64'd$r, 64'd$p, 64'd$n);
  join
""")
    } else {
      sb.append(s"""
  fork
    dieA.ctrl_prepare();
    dieB.ctrl_prepare();
  join
  status("prepared");
""")
      if (cfg.txClkDirect) sb.append(ControllerTwoDieTestDriver.directClk)
      sb.append(cfg.beforeHandover)
      if (cfg.alignWords)
        sb.append(s"""
  // The RX words lined up by hand, one direction at a time: each RX armed
  // while neither die sends, then the partner's run alone.
  dieA.align_rx_words_setup();
  dieB.align_rx_words_setup();
  dieB.rx_arm_lfsr(64'd${Codegen.alignRxPackets});
  dieA.align_send();
  dieB.align_take("B");
  dieA.rx_arm_lfsr(64'd${Codegen.alignRxPackets});
  dieB.align_send();
  dieA.align_take("A");
""")
      if (cfg.clkPDriverOffB)
        sb.append(s"""
  // A's P clock receiver terminated, as `setup_ucie_digital` leaves it, so
  // the undriven bump reads low (`ctrl_prepare` terminates only the lanes
  // that carry words). A's RX runs on B's forwarded clock under PhyTest, so
  // it is gated across the change.
  dieA.write_rxctl(${Phy.clkPLane(numLanes)}, `RXCTL_RES_ON_OFS, `RX_TERMINATION);
  dieA.set_rx_clk_en(64'h0);
  dieB.clk_p_driver_off();
  dieA.set_rx_clk_en(64'h1);
  repeat (8) @(posedge digitalClock);
  if (TwoDieSimTop.harness.channelBtoA.rxClkP !== 1'bz ||
      TwoDieSimTop.harness.dieA_ucieTL.phy.rxClkP.verilogBlackBox.CLK_OUT !== 1'b0)
    $$fatal(1, "B's undriven P clock bump does not read low at A");
""")
      sb.append(s"  dieA.ctrl_handover($bypass);\n")
      if (cfg.lateBUs == 0.0) {
        sb.append(s"  dieB.ctrl_handover($bypass);\n")
        sb.append("  dieA.ctrl_start();\n")
        if (cfg.startBoth) sb.append("  dieB.ctrl_start();\n")
      } else {
        sb.append(s"""
  dieA.ctrl_start();
  #(${(cfg.lateBUs * 1e6).toLong});
  status("die A training alone");
  dieB.ctrl_handover($bypass);
""")
        if (cfg.startBoth) sb.append("  dieB.ctrl_start();\n")
      }
      sb.append(s"  wait_link_up(64'd${linkUpPs}, up_a, up_b);\n")
    }
    sb.append(s"""
  status("trained");
""")
    cfg.swTrainRate match {
      case Some(asked) =>
        val code = cfg.fallbackRate.getOrElse(asked)
        sb.append(s"""
  // The link trained at the rate software asked for, on that rate's entry.
  expect_rate_sw($code);
""")
        if (cfg.swPllLock)
          sb.append(s"""
  // Software opened the main clock onto PLL12 only once it had locked (each
  // opening checked as it happened: the rate change on each die, then every
  // phase move of the trainer's), or never, after a refusal.
  $$display("  main clock opened onto PLL12 %0d times", pll12_ungates);
  if (${
              if (cfg.fallbackRate.isDefined) "pll12_ungates != 0"
              else "pll12_ungates < 2"
            })
    $$fatal(1, "the main clock opened onto PLL12 %0d times", pll12_ungates);
""")
      case None =>
        if (!cfg.clkPBroken && !cfg.clkPDriverOffB)
          sb.append(s"""
  // The link trained at the rate software allowed, 16 GT/s, or 4 GT/s with
  // the hardware tuner capped, and the tiles run that rate's entry.
  expect_rate($trainedCode, $manual);
""")
    }
    if (cfg.clkPBroken) {
      sb.append(s"""
  // With no forwarded clock from A, B cannot train. The controller must
  // report that, not come up.
  if (up_a || up_b) $$fatal(1, "the link came up with die A's P clock lane open");
  $$display("  the link stayed down with the P clock lane open: LTSM A 0x%0h B 0x%0h",
            `LTSM_A.io_currentState, `LTSM_B.io_currentState);
""")
    } else {
      if (cfg.clkPDriverOffB)
        sb.append(s"""
  // B's P clock bump is undriven, so A's REPAIRCLK fails the clock lane
  // (RCKN is received on P, so it reports what RCKP does) and passes track.
  if (up_a || up_b) $$fatal(1, "the link came up with die B's P clock driver off");
  $$display("  the link stayed down with B's P clock driver off: LTSM A 0x%0h B 0x%0h; A's REPAIRCLK verdict RTRK RCKN RCKP %b",
            `LTSM_A.io_currentState, `LTSM_B.io_currentState, repair_verdict_a);
  if (repair_verdict_a !== 3'b100) $$fatal(1, "A's REPAIRCLK verdict is not the clock lane alone");
  $$display("== die B's P clock driver restored, both controllers restarted");
  dieB.clk_p_driver_restore();
  fork
    dieA.ctrl_restart();
    dieB.ctrl_restart();
  join
  dieA.ctrl_start();
  wait_link_up(64'd${linkUpPs}, up_a, up_b);
  status("restored");
  expect_rate($trainedCode, $manual);
""")
      sb.append(s"""
  if (!(up_a && up_b)) $$fatal(1, "link training did not bring both dies up");
  expect_clock_mode(${if (cfg.strobeWords.isDefined) 1 else 0});
""")
      // A transfer's bound: many round trips at 4 GT/s, and under the
      // register driver's own 20 us
      val limitPs = 15e6
      // Idle after each transfer: past the longest postamble at 4 GT/s
      val gapPs = 300e3
      if (cfg.strobeWords.isEmpty)
        sb.append(s"""
  for (int round = 0; round < ${cfg.trafficRounds}; round++)
    traffic(${cfg.trafficWords}, 64'ha000_0000_0000_0000 + (round << 32), 64'hb000_0000_0000_0000 + (round << 32));
  check_fwd_clock(0);
""" + cfg.afterTraffic)
      else if (cfg.expectStuck)
        sb.append(s"""
  // Die A's write, alone on the link: its burst's tail waits in B's receive
  // pipeline for the next burst from A, which never comes, so B never sees
  // the request and A never gets the response.
  #($gapPs);
  report_aligners();
  begin
    bit ok;
    longint ab;
    ab = fwd_edges_ab;
    bounded_access(1'b0, 1'b1, 64'h0, 64'h5555_0000_0000_0000, $limitPs, ok, v);
    if (ok) $$fatal(1, "die A's write completed with ${cfg.strobeWords.get} words of postamble");
    $$display("  die A's write still waits after %0.1f us, as expected; A's forwarded clock gave B %0d edges meanwhile",
              $limitPs / 1e6, fwd_edges_ab - ab);
    // One word of data and the spec's 16 UI of postamble, less the fall the
    // first park in ACTIVE (a high one) holds back for its pre-drive
    if (fwd_edges_ab - ab != 47)
      $$fatal(1, "A's forwarded clock gave B %0d edges, not 32 + 16 - 1", fwd_edges_ab - ab);
  end
  // Only A sent, and both clocks stay parked
  check_fwd_clock(1, 0);
""")
      else if (cfg.sweepPostamble)
        sb.append(s"""
  // Both dies' postamble a word less each step, with the link idle, until a
  // transfer hangs.
  begin
    bit ok;
    int words, least;
    least = -1;
    report_aligners();
    for (words = ${cfg.strobeWords.get}; words >= 0; words--) begin
      dieA.ctrl_postamble(words);
      dieB.ctrl_postamble(words);
      #(1.0e6);
      $$display("== postamble %0d words (%0d UI)", words, words == 0 ? 16 : words * 32);
      traffic_gapped(2, 64'h6000_0000_0000_0000 + (words << 32), 64'h7000_0000_0000_0000 + (words << 32),
                     $gapPs, $limitPs, ok);
      if (!ok) break;
      least = words;
    end
    report_aligners();
    $$display("== least postamble that carried gapped traffic both ways: %0d words; %0d words hung",
              least, words);
    if (least < 0) $$fatal(1, "the first postamble tried already hung");
    if (words < 0) $$fatal(1, "even the spec's postamble carried the traffic");
    if (least + ${Codegen.strobeMarginWords} > ${Codegen.strobePostambleWords})
      $$fatal(1, "the default postamble (%0d words) leaves under ${Codegen.strobeMarginWords} words of margin",
              ${Codegen.strobePostambleWords});
  end
""")
      else
        sb.append(s"""
  // One transfer at a time, each bounded, with the clock parked between.
  begin
    bit ok;
    report_aligners();
    for (int round = 0; round < ${cfg.trafficRounds}; round++) begin
      traffic_gapped(${cfg.trafficWords}, 64'ha000_0000_0000_0000 + (round << 32),
                     64'hb000_0000_0000_0000 + (round << 32), $gapPs, $limitPs, ok);
      if (!ok) $$fatal(1, "a transfer hung in strobe mode with ${cfg.strobeWords.get} words of postamble");
    end
    check_fwd_clock(1);
    // Both ways at once, then idle again
    traffic(${cfg.trafficWords}, 64'h8000_0000_0000_0000, 64'h9000_0000_0000_0000);
    check_fwd_clock(1);
  end
""")
      for (n <- cfg.writeBurst) sb.append(writeBurstBody(cfg, n, linkUpPs))
    }
    for (drift <- cfg.recalDriftPs) {
      val probe = 8
      sb.append(s"""
  // The drift, with traffic, and die B's runtime recalibration on Track.
  // B's data lanes and valid sit at RX delay 0, track $probe taps later, so
  // Track's probe samples ${probe * 0.6} ps late.
  dieB.ctrl_rx_delays(0, $probe);
  fork
    begin
      for (int k = 1; k <= 40; k++) begin
        TwoDieSimTop.harness.channelAtoB.clk_extra_ps = $drift * k / 40.0;
        #(2.0e6);
      end
    end
    for (int round = 0; round < 8; round++)
      traffic(8, 64'hd000_0000_0000_0000 + (round << 32), 64'he000_0000_0000_0000 + (round << 32));
    dieB.ctrl_recal_track(41, $probe);
  join
  $$display("  traffic clean through a $drift ps drift of A's clock path");
""")
    }
    if (cfg.ownershipChecks) {
      def termCheck(what: String, expect: Seq[String]): String = {
        val shown = lanes
          .map { case (n, i) => s"$n %h" }
          .mkString(", ")
        val args = lanes
          .map { case (_, i) => s"`SIG_A.io_rxctlOut_${i}_tile_RES_ON" }
          .mkString(", ")
        val bad = lanes
          .zip(expect)
          .map { case ((_, i), e) =>
            s"`SIG_A.io_rxctlOut_${i}_tile_RES_ON !== $e"
          }
          .mkString(" || ")
        s"""
  #20000;
  $$display("  A Rx termination, $what: $shown", $args);
  if ($bad) $$fatal(1, "A's Rx termination is wrong with $what");
"""
      }
      val legs = "6'h3f"
      val none = "6'h00"
      // PhyTest terminated the RX data lanes (ctrl_prepare); its clock lanes
      // are set unterminated below, which tells the two owners apart.
      val phyTest = lanes.map { case (_, i) =>
        if (i < Phy.numRxDataLanes(numLanes)) legs else none
      }
      sb.append(s"""
  $$display("== Rx termination and Tx EQ owners on die A, link up");
  begin
    reg [63:0] pair, tile;
""")
      sb.append(
        termCheck("the controller's, 16 GT/s terminated", lanes.map(_ => legs))
      )
      // PhyTest's clock lanes unterminated, whatever ran before, so the two
      // owners differ there
      sb.append(s"""
  dieA.write_rxctl(${Phy.clkPLane(numLanes)}, `RXCTL_RES_ON_OFS, 64'h0);
  dieA.write_rxctl(${Phy.clkNLane(numLanes)}, `RXCTL_RES_ON_OFS, 64'h0);
  `WRITE_UCIE(dieA.regDrv, `UCIE_RX_TERM_FROM_PHY_TEST, 64'h1);
""")
      sb.append(termCheck("PhyTest's", phyTest))
      sb.append("""
  `WRITE_UCIE(dieA.regDrv, `UCIE_RX_TERM_FROM_PHY_TEST, 64'h0);
  // The per-rate table is the upper half of the vendor block's 8-byte pair
  // with LINK_INTEGRATION: 16 GT/s (bit 3), the operating rate, unterminated
  `READ_UCIE(dieA.regDrv, `REMOTE_RX_TERMINATED, pair);
  `WRITE_UCIE(dieA.regDrv, `REMOTE_RX_TERMINATED, (pair & 64'hffff_ffff) | (64'hf7 << 32));
""")
      sb.append(
        termCheck("16 GT/s unterminated in the table", lanes.map(_ => none))
      )
      sb.append("""
  `WRITE_UCIE(dieA.regDrv, `REMOTE_RX_TERMINATED, pair);
""")
      sb.append(termCheck("the table back", lanes.map(_ => legs)))
      sb.append(s"""
  // Tx EQ: PhyTest sets two segments of each EQ stack on data lane 0, which
  // the controller holds off while PHY Control's Tx Eq Enable is 0
  `READ_UCIE(dieA.regDrv, `TXCTL + `TXCTL_TILE_OFS, tile);
  dieA.write_txctl(0, `TXCTL_TILE_OFS, (tile & `TX_CTL_DELAY_MASK) |
                   (64'h${eqTile.toString(16)} & ~`TX_CTL_DELAY_MASK));
  #20000;
  $$display("  A Tx EQ lane 0, the controller's: PhyTest ENP_EQ %h ENN_EQ %h, pins ENP_EQ %h ENN_EQ %h",
            `SIG_A.io_txctlIn_0_tile_ENP_EQ, `SIG_A.io_txctlIn_0_tile_ENN_EQ,
            `SIG_A.io_txctlOut_0_tile_ENP_EQ, `SIG_A.io_txctlOut_0_tile_ENN_EQ);
  if (`SIG_A.io_txctlIn_0_tile_ENN_EQ == 0 ||
      `SIG_A.io_txctlOut_0_tile_ENP_EQ !== 4'hf || `SIG_A.io_txctlOut_0_tile_ENN_EQ !== 4'h0)
    $$fatal(1, "the controller let PhyTest's Tx EQ through with Tx Eq Enable clear");
  `WRITE_UCIE(dieA.regDrv, `UCIE_TX_EQ_FROM_PHY_TEST, 64'h1);
  #20000;
  $$display("  A Tx EQ lane 0, PhyTest's: pins ENP_EQ %h ENN_EQ %h",
            `SIG_A.io_txctlOut_0_tile_ENP_EQ, `SIG_A.io_txctlOut_0_tile_ENN_EQ);
  if (`SIG_A.io_txctlOut_0_tile_ENP_EQ !== `SIG_A.io_txctlIn_0_tile_ENP_EQ ||
      `SIG_A.io_txctlOut_0_tile_ENN_EQ !== `SIG_A.io_txctlIn_0_tile_ENN_EQ)
    $$fatal(1, "PhyTest's Tx EQ did not reach the pins with ucieTxEqFromPhyTest set");
  `WRITE_UCIE(dieA.regDrv, `UCIE_TX_EQ_FROM_PHY_TEST, 64'h0);
  dieA.write_txctl(0, `TXCTL_TILE_OFS, tile);
  end
  status("owners back to the controller");
  traffic(${cfg.trafficWords}, 64'h3000_0000_0000_0000, 64'h4000_0000_0000_0000);
""")
    }
    if (cfg.retrain) {
      sb.append(s"""
  $$display("== retrain requested from die A");
  phyretrain_a = 0;
  phyretrain_b = 0;
  ls_trace = ${if (cfg.rltChangeDies.nonEmpty) 1 else 0};
  dieA.ctrl_retrain();
""")
      if (cfg.rltChangeDies.nonEmpty) {
        val writes = cfg.rltChangeDies
          .map(d => s"    die$d.write_reg(`RLT_CTRL, 64'h100);\n")
          .mkString
        val who = cfg.rltChangeDies.mkString(" and ")
        sb.append(s"""
  // PHYRETRAIN keeps Runtime Link Test Control as it found it. Module 0's
  // Lane repair id goes to 1 once die A has left it, with no repair or
  // stuck-at applied.
  wait (`LTSM_A.io_currentState == 5'h15);
  wait (`LTSM_A.io_currentState != 5'h15);
  fork
$writes  join
  $$display("  Runtime Link Test Control written on $who: LTSM A 0x%0h B 0x%0h",
            `LTSM_A.io_currentState, `LTSM_B.io_currentState);
""")
      }
      sb.append(s"""
  wait_retrain(${linkUpPs}, cycled);
  if (!cycled) $$fatal(1, "the link did not retrain");
  wait_link_up(64'd${linkUpPs}, up_a, up_b);
  status("retrained");
  if (!(up_a && up_b)) $$fatal(1, "the link did not come back from the retrain");
  traffic(${cfg.trafficWords}, 64'hc000_0000_0000_0000, 64'hd000_0000_0000_0000);
  $$display("  PHYRETRAIN entries A %0d B %0d; LINKSPEEDs whose first req the partner's exit to PHY retrain req overtook: A %0d B %0d",
            phyretrain_a, phyretrain_b, ls_late_a, ls_late_b);
""")
      if (cfg.rltChangeDies.nonEmpty)
        sb.append(s"""
  // The change sends each die that saw it back to PHYRETRAIN from LINKSPEED
  if (phyretrain_a < 2 || phyretrain_b < 2)
    $$fatal(1, "LINKSPEED did not go back to PHYRETRAIN for the Runtime Link Test Control change");
""")
    }
    if (cfg.validGlitch) {
      sb.append(s"""
  $$display("== die A's valid bump inverted at die B for one UI, link idle, at %0.3f us", $$realtime / 1e6);
  begin
    int exits_a0, exits_b0;
    reg [63:0] ca, cb;
    reg [31:0] sa, sb;
    // Correctable Error Status is the upper half, bit 1 the Adapter's move
    // to Retrain
    dieA.read_reg(`UNCORR_ERR_SEVERITY, ca);
    dieB.read_reg(`UNCORR_ERR_SEVERITY, cb);
    if (ca[33] || cb[33]) $$fatal(1, "a retrain was logged before the glitch");
    exits_a0 = active_exits_a;
    exits_b0 = active_exits_b;
    // The fault's edges are off die A's UI grid, so the margin checks look
    // away from them
    data_sampling_hold = 1'b1;
    repair_sampling_hold = 1'b1;
    #(${uiPs});
    faultValidAtoB = 1'b1;
    #(${uiPs});
    faultValidAtoB = 1'b0;
    #(${2 * uiPs});
    data_sampling_hold = 1'b0;
    repair_sampling_hold = 1'b0;
    // Die B must take it as a valid framing error and retrain the PHY, and
    // die A with it. LinkStatus stays up through a retrain, so the LTSMs and
    // the error registers show it.
    wait_both_retrained(${linkUpPs}, exits_a0, exits_b0, cycled);
    status("after the glitch");
    if (!cycled) $$fatal(1, "the glitch did not take both dies through a retrain and back");
    dieA.read_reg(`UNCORR_ERR_SEVERITY, ca);
    dieB.read_reg(`UNCORR_ERR_SEVERITY, cb);
    dieA.read_link_status(sa);
    dieB.read_link_status(sb);
    if (!ca[33] || !cb[33] || !sa[19] || !sb[19])
      $$fatal(1, "the retrain after the glitch was not logged as a correctable error on both dies");
  end
  traffic(${cfg.trafficWords}, 64'he000_0000_0000_0000, 64'hf000_0000_0000_0000);
""")
    }
    if (cfg.resetB) {
      sb.append(s"""
  $$display("== die B chip reset while the link is up");
  begin
    int exits_a0;
    reg [31:0] s;
    exits_a0 = active_exits_a;
    // UCIe has both sides of a link in reset at once, and die A has no way to
    // see die B's reset: it stays in ACTIVE with the link up. So whatever
    // resets die B's chip also puts die A's controller in reset first, and
    // brings both up again (the guide's limitation 21).
    dieA.ctrl_hold_reset();
    resetB = 1'b1;
    #2000000;
    resetB = 1'b0;
    #2000000;
    // Die B's controller and PhyTest registers are held in reset by ucieRst
    // until its software releases it, and a TileLink access to them waits
    // until then, so die B is read only after ctrl_prepare.
    dieA.read_link_status(s);
    $$display("== die B reset at %0.1f us: LTSM A 0x%0h B 0x%0h, A LinkStatus %h",
              $$realtime / 1e6, `LTSM_A.io_currentState, `LTSM_B.io_currentState, s);
    // Die B comes up from nothing, its clock registers at their reset values,
    // so its software sets its clocking again first. Its partner is under the
    // controller, so no PhyTest run is there to align against.
    dieB.ctrl_clocking($manual);
    dieB.ctrl_prepare();
    status("die B prepared");
    dieB.ctrl_handover($bypass);
    if (active_exits_a == exits_a0)
      $$fatal(1, "die A's controller reset did not take it out of ACTIVE");
    if (link_up(s))
      $$fatal(1, "die A reports the link up with its controller in reset");
    dieB.ctrl_start();
    dieA.ctrl_restart();
    dieA.ctrl_start();
  end
  wait_link_up(64'd${linkUpPs}, up_a, up_b);
  status("die B back");
  if (!(up_a && up_b)) $$fatal(1, "the link did not come back after die B's reset");
  traffic(${cfg.trafficWords}, 64'h1000_0000_0000_0000, 64'h2000_0000_0000_0000);
""")
    }
    sb.append(cfg.atEnd)
    sb.append("end\n")
    sb.toString.trim
  }
}

/** The UCIe controller between two dies over the real PHY: the generated
  * bring-up, link training over the sideband and mainband bumps, and TileLink
  * traffic both ways. One scenario per case; see [[TwoDieBringup]].
  */
class ControllerTwoDieSpec extends AnyFunSpec {
  import ControllerTwoDieSpec._

  describe("Two dies under the UCIe controller") {
    for (cfg <- scenarios) {
      val name = s"should ${cfg.name.replace('_', ' ')} using Xcelium"
      cfg.pendingBecause match {
        case None    => it(name)(simulate(cfg))
        case Some(_) => ignore(name)(simulate(cfg))
      }
    }
  }
}

object ControllerTwoDieSpec {

  /** `rxAQ`'s overflow assertion in `UcieTL`. */
  val rxAqOverflowMessage = "chipFacing RX queue overflowed"

  val scenarios: Seq[TwoDieBringup] = Seq(
    TwoDieBringup("train_from_die_A_and_carry_traffic_both_ways"),
    TwoDieBringup(
      "train_with_REPAIRCLK_bypassed_on_both_dies",
      repairClkBypass = true
    ),
    TwoDieBringup("train_with_both_dies_starting", startBoth = true),
    TwoDieBringup("train_with_the_RX_words_aligned_by_hand", alignWords = true),
    TwoDieBringup(
      "train_with_the_generated_bringup_on_both_dies_at_once",
      generated = true
    ),
    // Two chips' software is never in step. The generated bring-up runs no
    // PhyTest exchange with the partner, so die B can start it at any time,
    // here while die A is still preparing its lanes.
    TwoDieBringup(
      "train_with_the_generated_bringup_die_B_starting_300_ns_later",
      generated = true,
      dieBStartNs = 300
    ),
    TwoDieBringup("train_with_die_B_handed_over_20_us_late", lateBUs = 20.0),
    // Two chips' software started further apart than the training timeout:
    // die A's SBINIT has timed out three times when die B's software starts.
    // With the timers scaled to 20 us, 100 us is a skew of some 40 ms. Die A
    // retries (`Codegen.trainingRetries`), RESET then SBINIT again, until its
    // SBINIT meets B's. With no retries, as the register resets, A would end
    // its first attempt in a fatal TRAINERROR, ignore B's SBINIT pattern
    // there, and B would time out the same way.
    TwoDieBringup(
      "train_with_die_B_started_after_die_A_s_SBINIT_timed_out",
      generated = true,
      dieBStartNs = 100000,
      scaledTimeoutUs = Some(20.0),
      timeoutCycles = 500000
    ),
    // Software training with die A's software done waiting before die B
    // starts: nothing then answers A's trainer, so training stops in
    // MBINIT.CAL until A's software calls the wait again.
    TwoDieBringup(
      "train_in_software_once_die_A_waits_again_for_a_late_die_B",
      swTrainRate = Some(3),
      dieBStartNs = 70000,
      giveUpPollsA = Some(64),
      dumpWaves = false
    ),
    TwoDieBringup("retrain_from_LinkControl_while_up", retrain = true),
    // Software changes Runtime Link Test Control during the retrain, so
    // LINKSPEED asks for PHYRETRAIN again before the link comes up. The bench
    // reports any LINKSPEED in which the partner's exit to PHY retrain req
    // came in before a die's own first req went out. Here the two dies' point
    // tests end too close together for that; the mbtrain formal target
    // checks that case.
    TwoDieBringup(
      "retrain_with_Runtime_Link_Test_Control_changed_on_die_A",
      retrain = true,
      rltChangeDies = Seq("A")
    ),
    TwoDieBringup(
      "retrain_with_Runtime_Link_Test_Control_changed_on_die_B",
      retrain = true,
      rltChangeDies = Seq("B")
    ),
    TwoDieBringup(
      "retrain_with_Runtime_Link_Test_Control_changed_on_both_dies",
      retrain = true,
      rltChangeDies = Seq("A", "B")
    ),
    TwoDieBringup("recover_from_a_valid_lane_glitch", validGlitch = true),
    // UCIe resets both sides of a link together, so die A's controller goes
    // into reset with die B's chip, and both come up again.
    TwoDieBringup("come_back_after_die_B_chip_reset", resetB = true),
    // A stream of writes from die A into die B at 16 GT/s, both chip clocks
    // at 500 MHz: frames reach B no faster than its chip clock takes them out
    // of its RX crossing, so none is lost however long the stream.
    TwoDieBringup(
      "carry_a_write_stream_with_both_chip_clocks_at_500_MHz",
      writeBurst = Some(512)
    ),
    // The same stream with die B's chip clock at 400 MHz. Frames reach B at
    // up to 500 MHz (die A's chip clock, and 16 GT/s over 32), and the
    // credits let 63 be outstanding, more than B's RX crossing holds, so it
    // overflows. B must report it and leave ACTIVE.
    TwoDieBringup(
      "report_frames_lost_with_die_B_s_chip_clock_slower_than_die_A_s",
      dieBChipMhz = Some(400.0),
      writeBurst = Some(512),
      expectRxOverflowB = true
    ),
    TwoDieBringup(
      "stay_down_with_die_A_P_clock_lane_open",
      clkPBroken = true,
      linkUpUs = 200.0
    ),
    TwoDieBringup(
      "stay_down_with_die_B_P_clock_driver_off_by_its_registers_then_train_once_restored",
      clkPDriverOffB = true
    ),
    // REPAIRCLK runs at 4 GT/s (250 ps UI). At no offset the 4 GT/s entry's
    // phase puts every sample at least 45 ps clear in either half of the
    // divide-by-4 uncertainty. 50 ps puts die A's P clock and track samples
    // about 5 ps from die B's edges, and A's own REPAIRCLK phase, 55 ps
    // later (34 taps more), puts them back, which moves B's samples of A's P
    // clock 55 ps earlier.
    TwoDieBringup(
      "train_with_die_B_clocks_on_die_A_s_REPAIRCLK_sampling_edges",
      dieBPhasePs = 50.0,
      repairClkPhaseA = Some((0, 59, 1))
    ),
    // The phases `RepairClkSpec`'s host sweep chose for die B 50 ps behind
    // (A coarse 1, 15 taps; B coarse 0, 18 taps), programmed for the
    // controller's own check.
    TwoDieBringup(
      "train_with_die_B_50_ps_behind_on_the_REPAIRCLK_phases_the_host_sweep_chose",
      dieBPhasePs = 50.0,
      repairClkPhaseA = Some((1, 15, 1)),
      repairClkPhaseB = Some((0, 18, 1))
    ),
    // A quarter UI puts both dies' P clock samples 7.5 ps from an edge and
    // their track samples 17.5 ps from one. A's track samples move with A's
    // phase alone and B's with B's, while the P clock samples move with the
    // difference: A 50 ps later (31 taps) and B 12.5 ps earlier (8 taps
    // fewer) clears all four.
    TwoDieBringup(
      "train_with_die_B_clocks_a_quarter_UI_behind",
      dieBPhasePs = 62.5,
      repairClkPhaseA = Some((0, 56, 1)),
      repairClkPhaseB = Some((0, 17, 1))
    ),
    TwoDieBringup(
      "train_at_4_GT_s_with_the_hardware_tuner_capped",
      hwFullRate = false
    ),
    // Strobe mode in ACTIVE between two dies of this design: each die's
    // software opts in (`set_strobe_in_active`) with the generated postamble,
    // so the forwarded clock parks between transfers and still delivers each
    // one whole.
    TwoDieBringup(
      "carry_traffic_both_ways_with_the_forwarded_clock_parked_between_transfers",
      strobeWords = Some(Codegen.strobePostambleWords)
    ),
    // The same in the documented order: each die's software opts in, then
    // runs the generated bring-up.
    TwoDieBringup(
      "carry_traffic_with_the_forwarded_clock_parked_after_the_generated_bringup",
      strobeWords = Some(Codegen.strobePostambleWords),
      generated = true
    ),
    // The same with both dies parking low in every gap, the fallback for a
    // high park that misbehaves.
    TwoDieBringup(
      "carry_traffic_with_the_forwarded_clock_parked_low_only_after_the_generated_bringup",
      strobeWords = Some(Codegen.strobePostambleWords),
      generated = true,
      parkLowOnly = true
    ),
    // The spec's 16 UI postamble is too short for this RX: a request alone on
    // the link never reaches the partner.
    TwoDieBringup(
      "hang_a_lone_request_in_strobe_mode_with_the_spec_postamble",
      strobeWords = Some(0),
      expectStuck = true
    ),
    // The least postamble that carries traffic, found by stepping it down a
    // word at a time, at 16 GT/s on the default RX handoff, with the RX words
    // aligned by hand (the `rxUiDelay` that holds each lane back needs the
    // most). The same sweep at 4 GT/s (`hwFullRate` = false), on the backup
    // handoff (`rxSampleNegedge`) and without aligning the RX words, as the
    // generated bring-ups leave them, needed the same or less (the guide's
    // table), so only this one runs in the suite.
    TwoDieBringup(
      "find_the_least_strobe_postamble_at_16_GT_s",
      strobeWords = Some(16),
      sweepPostamble = true,
      alignWords = true
    ),
    TwoDieBringup(
      "train_with_the_phase_left_to_the_direct_registers",
      phaseManual = true,
      hwFullRate = false
    ),
    TwoDieBringup(
      "hand_termination_and_EQ_to_PhyTest_and_back_while_up",
      ownershipChecks = true
    ),
    // Software training at 16, 8 and 32 GT/s (PLL8 undivided, PLL8 divided
    // by 2, and its X2 clock undivided). 24 GT/s is the PLL12 scenarios
    // below.
    TwoDieBringup(
      "train_at_16_GT_s_with_the_software_trainer",
      swTrainRate = Some(3)
    ),
    // Two chips' cores are never in step: die B's software starts 50 us
    // late, or runs slower throughout (300 ns more per register access), so
    // the two dies' point tests interleave differently.
    TwoDieBringup(
      "train_at_16_GT_s_with_the_software_trainer_die_B_starting_50_us_later",
      swTrainRate = Some(3),
      dieBStartNs = 50000
    ),
    TwoDieBringup(
      "train_at_16_GT_s_with_the_software_trainer_die_B_software_slower",
      swTrainRate = Some(3),
      dieBRegAccessNs = 300
    ),
    TwoDieBringup(
      "train_at_8_GT_s_with_the_software_trainer",
      swTrainRate = Some(1)
    ),
    TwoDieBringup(
      "train_at_32_GT_s_with_the_software_trainer",
      swTrainRate = Some(5)
    ),
    // The Track lane's purpose (UCIe sec 5.5.1): a drift of the clock path
    // past the trained phase's margin, recalibrated at runtime while traffic
    // runs. Not there yet. Run with the ignore lifted, it reaches the Tx
    // Adjust req (TARR negotiated) and stops on its answer, "not
    // compensated": the runtime recalibration responder cannot move a
    // Transmitter. Before that, B's Track counters read no ones for the
    // first rounds of tracking, while traffic ran, and ones only once it
    // had stopped. Track is also launched like data rather than with the
    // forwarded clock's phase. Kept as the behaviour to reach.
    TwoDieBringup(
      "keep_traffic_clean_through_a_clock_path_drift_with_runtime_recalibration_on_Track",
      recalDriftPs = Some(40.0),
      pendingBecause = Some(
        "the runtime recalibration responder cannot adjust its Transmitter"
      )
    ),
    // The full bring-up: MBINIT at 4 GT/s off PLL8, a rate change to 24 GT/s
    // in SPEEDIDLE that turns PLL12 on and moves the main clock onto it, held
    // until software's lock detection opens the gate, then training and
    // traffic at 24 GT/s.
    TwoDieBringup(
      "train_at_24_GT_s_switching_to_PLL12_once_software_sees_it_lock",
      swTrainRate = Some(4),
      swPllLock = true
    ),
    // A PLL12 whose fine range misses 12 GHz, as on a part whose bias knee
    // sits a step or two off the reset Dbias (142): software must refuse to
    // open the clock onto it, say which rail its code sits on, and bring the
    // link up at 16 GT/s instead. Dbias 150 puts the fine range above 12 GHz
    // (from about 12.2 GHz), so the code falls to the bottom rail.
    TwoDieBringup(
      "refuse_a_PLL12_stuck_on_its_bottom_rail_and_fall_back_to_16_GT_s",
      swTrainRate = Some(4),
      swPllLock = true,
      pll12Dbias = Some(150),
      fallbackRate = Some(3),
      logMustContain = Some("pll_lock unlocked: PLL12 on its bottom rail"),
      linkUpUs = 2400.0,
      timeoutCycles = 5000000
    ),
    // The other rail: Dbias 136 tops the fine range out at about 11.8 GHz, so
    // the code climbs to the top and stays there, still.
    TwoDieBringup(
      "refuse_a_PLL12_stuck_on_its_top_rail_and_fall_back_to_16_GT_s",
      swTrainRate = Some(4),
      swPllLock = true,
      pll12Dbias = Some(136),
      fallbackRate = Some(3),
      logMustContain = Some("pll_lock unlocked: PLL12 on its top rail"),
      linkUpUs = 2400.0,
      timeoutCycles = 5000000
    ),
    // A board with no PLL reference: the bypass pins alone (main 8 GHz, PHY
    // test and sideband 800 MHz) train both dies to 16 GT/s and carry
    // traffic, with no PLL ever on.
    TwoDieBringup(
      "train_on_the_bypass_pins_with_no_reference_clock",
      refClkStopped = true,
      dumpWaves = false
    ),
    // A PLL8 whose loop rails (its coarse band above 8 GHz): software refuses
    // it, lets the waiting apply finish, turns it off, and puts the main clock
    // back on its bypass pin, then trains as every bypass scenario does.
    TwoDieBringup(
      "fall_back_to_the_bypass_pins_when_PLL8_rails",
      pll8Dcoarse = Some(0x3f),
      pll8Fallback = Some(ClockFallback.BypassPins),
      logMustContain = Some("pll_lock unlocked: PLL8 on its bottom rail"),
      timeoutCycles = 5000000,
      dumpWaves = false
    ),
    // A PLL8 that gives no clock at all, on a board with no bypass clocks:
    // after the refusal everything moves onto PLL12. MBINIT then runs on
    // PLL12 / 4 (6 GT/s, which both controllers take for 4 GT/s), at a phase
    // a quarter UI from the data edges in either half of the /4 uncertainty
    // there (lag 80.7 ps + 1.6 ps a tap, modulo the 166.7 ps UI, as the
    // guide's step 5 adds it up), and the software trainer trains to code 2
    // on PLL12 / 2 (12 GT/s).
    TwoDieBringup(
      "train_on_PLL12_alone_with_PLL8_dead_and_no_bypass_clocks",
      pll8Dead = true,
      noBypassClocks = true,
      pll8Fallback = Some(ClockFallback.Pll12Only(coarse = 0, taps = 28)),
      swTrainRate = Some(2),
      swPllLock = true,
      logMustContain = Some("pll_lock unlocked: PLL8 on its top rail"),
      linkUpUs = 2400.0,
      timeoutCycles = 5000000,
      dumpWaves = false
    ),
    // The same with the rate table's unused codes (3 to 7) left at reset.
    // Before the PHY test and sideband clocks run, each die's controller is
    // unclocked. Its sideband domain resets asynchronously, so its rate
    // request is 4 GT/s anyway, and the apply that starts the clocks latches
    // that (the bench prints it). Applies also choose their gates from the
    // entry for the rate they move to, so an empty entry for a rate training
    // never asks for can't shut the PHY test and sideband gates while software,
    // waiting for link-up, reads the controller on the sideband clock.
    TwoDieBringup(
      "train_on_PLL12_alone_with_the_unused_rate_entries_left_at_reset",
      pll8Dead = true,
      noBypassClocks = true,
      pll8Fallback = Some(
        ClockFallback.Pll12Only(coarse = 0, taps = 28, fillAll = false)
      ),
      swTrainRate = Some(2),
      swPllLock = true,
      logMustContain = Some("pll_lock unlocked: PLL8 on its top rail"),
      linkUpUs = 2400.0,
      timeoutCycles = 5000000,
      dumpWaves = false
    ),
    // The same, with one more apply once the PHY test and sideband clocks
    // run, before the table takes charge: the controller asks for rate 0 by
    // then, so the apply leaves entry 0, which software then fills, as the
    // one the next apply starts from.
    TwoDieBringup(
      "train_on_PLL12_alone_with_the_unused_rate_entries_left_at_reset_after_one_more_apply",
      pll8Dead = true,
      noBypassClocks = true,
      pll8Fallback = Some(
        ClockFallback.Pll12Only(
          coarse = 0,
          taps = 28,
          fillAll = false,
          reapply = true
        )
      ),
      swTrainRate = Some(2),
      swPllLock = true,
      logMustContain = Some("pll_lock unlocked: PLL8 on its top rail"),
      linkUpUs = 2400.0,
      timeoutCycles = 5000000,
      dumpWaves = false
    ),
    // The main clock dividers powered up out of the model's step: the TX
    // quadrature /4 1, 2 and 3 main clock periods ahead of the TX data /4 on
    // both dies (0 is every other scenario). MBINIT runs at /4 off the 8 GHz
    // bypass pin at the rate table's fixed phase, as every bypass scenario.
    TwoDieBringup(
      "train_with_the_TX_quadrature_div_4_powered_up_1_period_ahead",
      divPowerUp = Some(DivPowerUp(q4 = 1, q2 = 0)),
      dumpWaves = false
    ),
    TwoDieBringup(
      "train_with_the_TX_quadrature_div_4_powered_up_2_periods_ahead",
      divPowerUp = Some(DivPowerUp(q4 = 2, q2 = 0)),
      dumpWaves = false
    ),
    // This state fails MBINIT at the fixed phase: every REPAIRMB point test
    // fails on every lane, though every sample sits 46 ps from its data
    // edges. It and the 1 period state sample at the same point and differ
    // by a whole UI, which moves where each gated burst's first clock edge
    // falls. The guide's gated-clock alignment, rerun after each power-up,
    // finds a phase that works.
    TwoDieBringup(
      "train_with_the_TX_quadrature_div_4_powered_up_3_periods_ahead",
      divPowerUp = Some(DivPowerUp(q4 = 3, q2 = 0)),
      dumpWaves = false,
      pendingBecause = Some(
        "MBINIT's fixed /4 phase fails in this power-up state; the phase is found per power-up"
      )
    ),
    // Software's way round a power-up state that MBINIT fails on: entry 0's
    // coarse phase a main clock period earlier (2).
    TwoDieBringup(
      "train_with_the_TX_quadrature_div_4_powered_up_3_periods_ahead_at_coarse_phase_2",
      divPowerUp = Some(DivPowerUp(q4 = 3, q2 = 0)),
      div4Coarse = 2,
      dumpWaves = false
    ),
    // And the coarse phase that rescues one state fails another.
    TwoDieBringup(
      "train_with_the_TX_quadrature_div_4_powered_up_2_periods_ahead_at_coarse_phase_2",
      divPowerUp = Some(DivPowerUp(q4 = 2, q2 = 0)),
      div4Coarse = 2,
      dumpWaves = false,
      pendingBecause = Some(
        "MBINIT's fixed /4 phase fails in this power-up state; the phase is found per power-up"
      )
    ),
    // The dies' states need not match, and each die's coarse phase answers
    // only for its own: a state each phase fails on, each on the other phase.
    TwoDieBringup(
      "train_with_die_A_3_periods_ahead_at_coarse_phase_2_and_die_B_2_ahead_at_0",
      divPowerUp = Some(DivPowerUp(q4 = 3, q2 = 0, q4B = Some(2))),
      div4Coarse = 2,
      div4CoarseB = Some(0),
      dumpWaves = false
    ),
    // With the forwarded clock running between MBINIT's bursts there is no
    // first edge to misplace, so the state that fails above trains at the
    // fixed phase, under the hardware tuner and the software trainer.
    TwoDieBringup(
      "train_with_the_forwarded_clock_running_and_the_div_4_powered_up_3_periods_ahead",
      divPowerUp = Some(DivPowerUp(q4 = 3, q2 = 0)),
      txClkDirect = true,
      repairClkBypass = true,
      dumpWaves = false
    ),
    TwoDieBringup(
      "train_in_software_with_the_forwarded_clock_running_and_the_div_4_powered_up_3_periods_ahead",
      swTrainRate = Some(3),
      divPowerUp = Some(DivPowerUp(q4 = 3, q2 = 0)),
      txClkDirect = true,
      dumpWaves = false
    ),
    // The same for the /2, at the one rate that divides by 2: the software
    // trainer to 8 GT/s off PLL8.
    TwoDieBringup(
      "train_at_8_GT_s_with_the_TX_quadrature_div_2_powered_up_a_period_ahead",
      swTrainRate = Some(1),
      divPowerUp = Some(DivPowerUp(q4 = 0, q2 = 1)),
      dumpWaves = false
    )
  )

  /** The sideband stack's timing with every millisecond timer scaled by one
    * factor, so that 8 ms becomes `us`. The PM timers, a few us, stay.
    */
  def scaledSidebandParams(us: Double): SidebandParams = {
    val d = SidebandParams()
    val scale = us * 1e-6 * UcieTiming.sidebandFreqHz / d.trainingTimeoutCycles
    def s(cycles: Int): Int = math.round(cycles * scale).toInt
    d.copy(
      remoteRegAccessTimeoutCycles = s(d.remoteRegAccessTimeoutCycles),
      paramExchTimeoutCycles = s(d.paramExchTimeoutCycles),
      lsmRequestTimeoutCycles = s(d.lsmRequestTimeoutCycles),
      linkErrorMinResidencyCycles = s(d.linkErrorMinResidencyCycles),
      stallTimeoutCycles = s(d.stallTimeoutCycles),
      rdiHandshakeTimeoutCycles = s(d.rdiHandshakeTimeoutCycles),
      clockHandshakeTimeoutCycles = s(d.clockHandshakeTimeoutCycles),
      trainingTimeoutCycles = s(d.trainingTimeoutCycles),
      resetMinResidencyCycles = s(d.resetMinResidencyCycles)
    )
  }

  def simulate(cfg: TwoDieBringup): Unit = {
    implicit val p = Parameters.empty
    val workDir = Utils.buildRoot / s"ControllerTwoDie_${cfg.name}"
    // The default probe script stops at 200 us; training two dies can take
    // longer, and the chip reset case longer still.
    val probe = workDir / "probe.tcl"
    os.makeDir.all(workDir)
    os.write.over(
      probe,
      (if (cfg.dumpWaves)
         """database -open waves -into waves.shm -default
           |probe -create -database waves -all -depth all
           |""".stripMargin
       else "") +
        s"run ${cfg.timeoutCycles.toLong * 2000 + 1000000}\n"
    )
    def run(): Unit = Utils.simulate(
      new TwoDieSimTop(
        new ControllerTwoDieTestDriver(cfg),
        channelDelayPs = 40.0,
        sidebandParams = cfg.scaledTimeoutUs.map(scaledSidebandParams)
      ),
      // The software trainer's sweep samples on edges on purpose; see
      // `swTrainRate`
      Utils.writeXrunSimScriptWith(
        probe,
        (if (cfg.swTrainRate.isDefined) Seq("RX_APERTURE_RANDOM")
         else Seq.empty) ++
          (if (cfg.expectRxOverflowB)
             Seq("STOP_COND=!TwoDieSimTop.drv.rx_overflow_allowed")
           else Seq.empty),
        cfg.divPowerUp.toSeq.flatMap(_.plusargs) ++
          cfg.seed.toSeq.flatMap(PowerUpSeeds.randomInit(workDir, _))
      ),
      workDir,
      swapModels =
        if (cfg.divPowerUp.isDefined) ClockPowerUpModel.swapModels
        else Map.empty
    )
    // The expected assertion is an error to the simulator, which then exits
    // 1, so this run's log decides.
    if (!cfg.expectRxOverflowB) run()
    else {
      os.remove(workDir / "sim" / "xrun.log")
      try run()
      catch { case _: os.SubprocessException => () }
    }
    val log = os.read(workDir / "sim" / "xrun.log")
    cfg.logMustContain.foreach { line =>
      assert(log.contains(line), s"the log has no \"$line\"")
    }
    if (cfg.expectRxOverflowB) {
      val lines = log.linesIterator.toSeq
      // A `$fatal`'s message is two lines after the simulator's, below the
      // scope.
      val fatal = lines.indexWhere(_.contains("*F,"))
      assert(
        log.contains("TEST PASSED"),
        "the bench did not finish" +
          (if (fatal >= 0) s": ${lines.lift(fatal + 2).getOrElse("")}"
           else "")
      )
      // Every simulator error is die B's RX crossing assertion, which must
      // have fired.
      val failed = lines.filter(_.contains("Assertion failed"))
      val others = failed.filterNot(_.contains(rxAqOverflowMessage))
      assert(
        others.isEmpty,
        s"other assertions failed: ${others.take(5).mkString("; ")}"
      )
      assert(failed.nonEmpty, "die B's RX crossing never overflowed")
      val errors = lines.filter(_.contains("*E,"))
      assert(
        errors.size == failed.size &&
          lines.count(_.contains("dieB_ucieTL.verification_assert")) ==
          failed.size,
        s"${errors.size} simulator errors for ${failed.size} assertions on die B"
      )
      println(s"die B's RX crossing overflowed on ${failed.size} cycles")
    }
  }
}

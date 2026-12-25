package edu.berkeley.cs.uciedigital.tilelink

import chisel3.RawModule
import org.chipsalliance.cde.config.Parameters
import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.Utils

/** The opt-in timed models for PSIJ tracking, in
  * `scala/test/resources/psij_supply`. A test that passes these to
  * `Utils.simulate` gets them; every other run keeps the functional models.
  *
  *   - `psij_tracker_top_split_timed.sv` replaces the tracker's model: the same
  *     digital, plus delays on its replica line, replica divider and reference
  *     line.
  *   - `clocking_distribution_model.sv` is the clock tree the network builds
  *     under `UCIE_CLK_SKEW`: every arm [[treeDelayPs]] long, and on an RX tree
  *     slower as the bench's supply droops (`psij_supply_pkg.sv`).
  *
  * Every number is an assumption, round and generic, not from silicon. See the
  * files' headers and the bring-up guide's PSIJ tracking section.
  */
object PsijSupplyModel {
  val dir = Utils.root / "test" / "resources" / "psij_supply"

  val swapModels =
    Map("psij_tracker_top_split.v" -> dir / "psij_tracker_top_split_timed.sv")

  val extraModels =
    Seq(dir / "psij_supply_pkg.sv", dir / "clocking_distribution_model.sv")

  /** Each arm of the clock tree: two UI at 16 GT/s, so the sampling point stays
    * where it would be without the tree.
    */
  val treeDelayPs = 125

  /** The tracker's reference line per tap: the bench's 2 ps, or the 1.6 ps of
    * the line's own model, which leaves part of a 16 GT/s period out of reach.
    */
  val refTapPs = 2.0
  val lineModelRefTapPs = 1.6

  /** `replicaDivInit` is the replica divider's state at power-up. */
  def defines(replicaDivInit: Int, refTap: Double): Seq[String] = Seq(
    "UCIE_CLK_SKEW",
    s"CLK_DIST_DELAY_MU=${treeDelayPs}e-12",
    "CLK_DIST_DELAY_SIGMA=0.0",
    s"PSIJ_REPLICA_DIV_INIT=$replicaDivInit",
    s"PSIJ_REF_TAP_PS=$refTap"
  )

  /** Simulates `dut` under Xcelium on these models, for `runPs`, with no
    * waveforms.
    */
  def simulate[T <: RawModule](
      dut: => T,
      workDir: os.Path,
      runPs: Long,
      replicaDivInit: Int,
      refTap: Double = refTapPs
  )(implicit p: Parameters) = {
    extraModels.foreach(m => require(os.exists(m), s"$m is missing"))
    os.makeDir.all(workDir)
    val probe = workDir / "probe.tcl"
    os.write.over(probe, s"run $runPs\n")
    Utils.simulate(
      dut,
      Utils.writeXrunSimScriptWith(probe, defines(replicaDivInit, refTap)),
      workDir,
      swapModels = swapModels,
      extraModels = extraModels
    )
  }
}

/** PSIJ tracking on a self-looped link with the tracker on RX data lane 4
  * (`SimTop` with `psij`), on [[PsijSupplyModel]].
  *
  * The loop: the tracker's replica of lane 4's delay line runs on the lane's
  * clock after the RX tree's repeaters; its output divided by 16 is compared
  * with the RX clock from the tree's root, divided by 16 and delayed by the
  * tracker's own line (`psijTrackerDelay`). Early moves the code up (more
  * delay) by `psijTrackerGain`/16 at each update, on the RX clock divided by
  * 16; `psijTrackerEarlyInvert` flips that. The code drives the replica and
  * lane 4's line together, so the loop holds lane 4's clock still against the
  * root while the tree's delay moves with its supply. Data has no tree, so
  * every other lane's sampling point moves with the supply.
  *
  * The bench's bypass clock is a little off 8 GHz, so the 2 ns chip clock is
  * not a whole number of RX clock periods, as on silicon: otherwise every
  * register-timed reset would land on the same RX clock phase.
  */
abstract class PsijTrackingTestDriverBase extends SVTestDriver {
  override def dumpWaves: Boolean = false
  override def bypassHalfPeriodPs: Double = 62.6
}

/** The tracker's bring-up through the registers, then a droop, a slow sine and
  * low-frequency noise on the RX tree's supply, each with the tracker on
  * (closed loop) and off (manual code held).
  */
class PsijTrackingTestDriver extends PsijTrackingTestDriverBase {
  override def timeoutCycles: Int = PsijTrackingTestDriver.timeoutCycles
  setStimulus(
    "PsijTrackingTestDriver",
    """
begin : psij_tracking
  int lo, hi, lock;
  // Each lane's worst sampling margin, tracker off [0] and on [1]
  real margin[2][3];
  psij_link_setup();
  psij_lock(16, lo, hi);
  lock = (lo + hi) / 2;
  if (lo < 12 || hi > 20 || hi - lo > 2)
    $fatal(1, "psij: closed loop reads %0d..%0d, want within 16 +- 4 and 2 codes", lo, hi);

  psij_window("quiet, tracker on", 1000);
  psij_expect_still("quiet, tracker on", 2.0);
  if (psij_code_hi - psij_code_lo > 1)
    $fatal(1, "psij: quiet supply, the code dithers over %0d..%0d", psij_code_lo, psij_code_hi);

  for (int on = 1; on >= 0; on--) begin
    string tag;
    tag = on ? "tracker on" : "tracker off";
    psij_tracker_on(on);

    // A 3% droop, ramped over 50 ns, held, and released over 50 ns
    psij_scenario_start();
    psij_supply_ramp(-0.03, 50);
    psij_window({"droop, ", tag}, 250);
    psij_window({"droop held, ", tag}, 300);
    if (on) begin
      // Down by 3% x 2 x 125 ps / 0.6 ps, 12.5 codes, and settled
      if (psij_code_hi - psij_code_lo > 1 || psij_code_hi > lock - 10 || psij_code_lo < lock - 15)
        $fatal(1, "psij: droop held: code %0d..%0d, want one code near %0d - 12.5",
               psij_code_lo, psij_code_hi, lock);
    end
    psij_supply_ramp(0.0, 50);
    psij_window({"droop released, ", tag}, 300);
    psij_scenario_check({"droop, ", tag}, on, 6.0);

    // +-3% at 2 MHz, two periods
    psij_scenario_start();
    psij_supply_sine(0.03, 2.0);
    psij_window({"sine, ", tag}, 1000);
    psij_supply_ramp(0.0, 1);
    psij_scenario_check({"sine, ", tag}, on, 12.0);

    // Up to +-3%, a new level every 100 ns through a 100 ns low pass
    psij_scenario_start();
    psij_supply_noise(0.03, 11);
    psij_window({"noise, ", tag}, 1000);
    psij_supply_ramp(0.0, 50);
    psij_window({"noise released, ", tag}, 150);
    psij_scenario_check({"noise, ", tag}, on, 4.0);

    // The sampling check over this pass, then a fresh start for the next
    check_psij_sampling();
    margin[on] = psij_sampling_margin_ps;
    psij_sampling_margin_ps = '{default: 1.0e9};
    psij_sampling_fails = '{default: 0};
  end
  psij_tracker_on(1);

  $display("psij: worst margin to a pad edge, tracker on: lane 3 %0.1f, lane 4 %0.1f, lane 5 %0.1f ps; off: %0.1f, %0.1f, %0.1f ps",
           margin[1][0], margin[1][1], margin[1][2], margin[0][0], margin[0][1], margin[0][2]);
  if (margin[1][1] < margin[1][0] + 3.0 || margin[1][1] < margin[1][2] + 3.0)
    $fatal(1, "psij: with the tracker on, lane 4's margin is not clear of lanes 3 and 5's");
  if (margin[0][1] > margin[0][0] + 1.0 || margin[0][1] < margin[0][0] - 1.0)
    $fatal(1, "psij: with the tracker off, lane 4's margin differs from lane 3's");
  psij_traffic_check();
end
    """.trim,
    moduleItems = PsijTrackingTestDriver.items
  )
}

/** The tracker's step response and dither at each gain: from 1/16 code per
  * update to the largest, 63/16.
  */
class PsijTrackerGainTestDriver extends PsijTrackingTestDriverBase {
  override def timeoutCycles: Int = PsijTrackingTestDriver.timeoutCycles
  setStimulus(
    "PsijTrackerGainTestDriver",
    """
begin : psij_gain
  int lo, hi;
  int gains[4] = '{1, 4, 16, 63};
  int dither[4], held[4];
  real still[4], settle[4], worst[4];
  psij_link_setup();
  psij_lock(16, lo, hi);
  foreach (gains[g]) begin
    string tag;
    tag = $sformatf("gain %0d", gains[g]);
    psij_set_gain(gains[g]);
    #300000;
    psij_scenario_start();
    psij_window({"quiet, ", tag}, 600);
    dither[g] = psij_code_hi - psij_code_lo;
    still[g] = psij_hi[1] - psij_lo[1];
    // A 3% droop in 10 ns, then released in 10 ns
    psij_scenario_start();
    psij_supply_ramp(-0.03, 10);
    psij_window({"step, ", tag}, 500);
    psij_window({"step held, ", tag}, 300);
    held[g] = psij_code_hi - psij_code_lo;
    settle[g] = psij_settled(psij_code_lo, psij_code_hi);
    worst[g] = psij_scen_hi[1] - psij_scen_lo[1];
    psij_supply_ramp(0.0, 10);
    psij_window({"step released, ", tag}, 600);
  end
  $display("psij gain sweep: gain, dither quiet and in the droop (codes), lane 4 quiet spread (ps), code settled after the step (ns), lane 4 spread through the step (ps)");
  foreach (gains[g])
    $display("psij gain sweep: %0d/16, %0d, %0d, %0.2f, %0.0f, %0.2f",
             gains[g], dither[g], held[g], still[g], settle[g], worst[g]);
  // A bang-bang loop with one update of latency dithers by about a step
  // each way: no limit cycle beyond that at any gain
  foreach (gains[g])
    if (dither[g] > (gains[g] + 15) / 16 + 1 || held[g] > (gains[g] + 15) / 16 + 1)
      $fatal(1, "psij: gain %0d dithers over %0d codes quiet, %0d in the droop",
             gains[g], dither[g], held[g]);
  if (dither[3] <= dither[2]) $fatal(1, "psij: gain 63 dithers no more than gain 16");
  if (settle[2] < 0 || settle[2] > 100.0)
    $fatal(1, "psij: gain 16 took %0.0f ns to follow a 3%% step", settle[2]);
  // 12.5 codes at 1/16 code per 2 ns update
  if (settle[0] >= 0 && settle[0] < 300.0)
    $fatal(1, "psij: gain 1 followed a 3%% step in %0.0f ns, faster than it slews", settle[0]);
  psij_traffic_check();
end
    """.trim,
    moduleItems = PsijTrackingTestDriver.items
  )
}

/** `psij_bring_up` from every replica-to-reference offset, at the bench's
  * reference tap (`PsijTrackingSpec` runs it at 1.6 ps, where whole RX clock
  * periods leave part of a 16 GT/s period out of reach).
  *
  * The replica's divider has no reset, so on silicon it meets the reference
  * divider at any of 16 RX clock periods, plus a fixed part under a period that
  * the two paths' delays set. The bench sets both: before each bring-up the
  * reference line's fixed delay, and, on the RX clock edge on which the
  * reference divider starts after `psij_bring_up` resets it, the replica's
  * divider's state `k`, as it could have come up. It measures `x`, how far past
  * the reference at the detector (no taps) the replica's next divided edge
  * comes at phase 0, and from it the phase the search must stop at: the first
  * whose `x`, less the phase's delay, falls inside the line. The passes put `x`
  * 1 ps into an RX clock period, within a tap of the line's start, then at its
  * odd sixteenths: 13/16 (102 ps at 16 GT/s) sits within a picosecond of a 1.6
  * ps line's end, and 15/16 past it, where whole periods alone never reach.
  * Each pass runs `k` from 0 to 15, every divide-by-16 offset. Every bring-up
  * must:
  *
  *   - close the loop, on the predicted phase, within 15 steps;
  *   - hold the code within 16 +- 4 and 2 codes, and the replica's edges within
  *     3 ps of the reference's at the detector.
  *
  * Then an RX divider reset (`reset_dividers`) from the last lock: the
  * reference divider is not on that reset, so the lock must hold with no new
  * search.
  */
class PsijLockSweepTestDriver extends PsijTrackingTestDriverBase {
  override def timeoutCycles: Int = PsijLockSweepTestDriver.timeoutCycles
  setStimulus(
    "PsijLockSweepTestDriver",
    """
begin : psij_lock_sweep
  // An edge 1 ps past the reference at no taps, then the odd sixteenths of a
  // period
  real fracs[9] = '{1.0 / 125.2, 0.0625, 0.1875, 0.3125, 0.4375, 0.5625, 0.6875, 0.8125, 0.9375};
  real x0, x, t0, xm;
  int n, taps, sign, points = 0, worst = 0;
  int hist[32] = '{default: 0};
  psij_sweep_setup();
  // The fixed part of the offset at the bench's own delays
  psij_sweep_one(-1, 0, `PSIJ_TRK.REF_T0, n, x0, taps, sign);
  foreach (fracs[f]) begin
    // The line's fixed delay that puts x at fracs[f] of a period
    xm = x0 - fracs[f] * psij_period;
    while (xm < 0) xm += psij_period;
    while (xm >= psij_period) xm -= psij_period;
    t0 = `PSIJ_TRK.REF_T0 + xm;
    for (int k = 0; k < 16; k++) begin
      psij_sweep_one(f, k, t0, n, x, taps, sign);
      hist[n]++;
      if (n > worst) worst = n;
      points++;
    end
  end
  $display("psij sweep: %0d bring-ups, all locked; steps to lock at most %0d", points, worst);
  for (int i = 0; i < 32; i++)
    if (hist[i] != 0) $display("psij sweep: %0d steps: %0d bring-ups", i, hist[i]);
  psij_sweep_div_reset();
end
    """.trim,
    moduleItems =
      PsijTrackingTestDriver.items + "\n" + PsijLockSweepTestDriver.items
  )
}

object PsijLockSweepTestDriver {
  val timeoutCycles = 800000

  private val phy = "SimTop.harness.ucieTL.phy"
  private val tile4 = s"$phy.rxdata4.verilogBlackBox"

  def items: String =
    """
// LOCK SWEEP. The tracker's timed model and the reference divider.
`define PSIJ_TRK @TILE4@.tracker
`define PSIJ_REFDIV @PHY@.psijTrackerRefDiv

// The replica's divider's state to start at the next reset of the reference
// divider (-1: none), and x, measured three reference periods after it.
int psij_sw_k = -1;
real psij_sw_x = -1.0;
bit psij_sw_meas = 1'b0;
realtime psij_sw_ref0 = -1.0;
int psij_sw_refdiv_resets = 0;
always @(negedge `PSIJ_REFDIV.rst) begin
  psij_sw_refdiv_resets++;
  if (psij_sw_k >= 0) begin
    @(posedge `PSIJ_ROOT);
    `PSIJ_TRK.replica_div = 4'(psij_sw_k);
    psij_sw_k = -1;
    repeat (3) @(posedge `PSIJ_TRK.clk_clean_divided);
    psij_sw_ref0 = $realtime + `PSIJ_TRK.ref_t0;
    psij_sw_x = -1.0;
    psij_sw_meas = 1'b1;
  end
end
always @(`PSIJ_TRK.replica_div16)
  if (psij_sw_meas && $realtime >= psij_sw_ref0) begin
    psij_sw_x = $realtime - psij_sw_ref0;
    psij_sw_meas = 1'b0;
  end

// The root's low time: what an odd phase adds to the even one below it.
realtime psij_sw_rise = -1.0, psij_sw_fall = -1.0;
real psij_sw_low = 0.0;
always @(posedge `PSIJ_ROOT) begin
  if (psij_sw_fall >= 0) psij_sw_low = $realtime - psij_sw_fall;
  psij_sw_rise = $realtime;
end
always @(negedge `PSIJ_ROOT) psij_sw_fall = $realtime;

// The lock: each replica divided edge against the reference's rising edge at
// the detector, when within 50 ps of each other; positive is the replica late.
realtime psij_sw_last_r = -1.0, psij_sw_last_e = -1.0;
real psij_sw_skew_lo, psij_sw_skew_hi;
int psij_sw_pairs;
bit psij_sw_lockwin = 1'b0;
task automatic psij_sw_skew(input real d);
  if (d < psij_sw_skew_lo) psij_sw_skew_lo = d;
  if (d > psij_sw_skew_hi) psij_sw_skew_hi = d;
  psij_sw_pairs++;
endtask
always @(posedge `PSIJ_TRK.ref_clk) begin
  psij_sw_last_r = $realtime;
  if (psij_sw_lockwin && psij_sw_last_e >= 0 && $realtime - psij_sw_last_e < 50.0)
    psij_sw_skew(-($realtime - psij_sw_last_e));
end
always @(`PSIJ_TRK.replica_div16) begin
  psij_sw_last_e = $realtime;
  if (psij_sw_lockwin && psij_sw_last_r >= 0 && $realtime - psij_sw_last_r < 50.0)
    psij_sw_skew($realtime - psij_sw_last_r);
end

// The first phase whose x, less its delay, falls inside a line of `w` ps:
// phase n is n / 2 periods plus, when odd, the root's low time. `near` is 1 if
// a phase up to it sits within 2 ps of either end, where a step either way is
// right.
function automatic int psij_sw_predict(input real x, input real w, output bit near);
  near = 1'b0;
  for (int n = 0; n < 32; n++) begin
    real xn;
    xn = x - (n / 2) * psij_period - (n % 2) * psij_sw_low;
    while (xn < 0) xn += 8 * psij_period;
    while (xn >= 8 * psij_period) xn -= 8 * psij_period;
    if (xn < 2.0 || (xn > w - 2.0 && xn < w + 2.0) || xn > 8 * psij_period - 2.0) near = 1'b1;
    if (xn > 0 && xn <= w) return n;
  end
  return -1;
endfunction

// Every RX lane's line on 16 taps, as the tracker's lane is at mid-range, and
// the global line on 28, as `psij_link_setup`, with no traffic.
task automatic psij_sweep_setup();
  setup_ucie();
  for (int lane = 0; lane < `TRAIN_DATA_LANES + 2; lane++) set_rx_delay(lane, 16);
  set_global_delay(28);
  #200000;
endtask

// The loop's code over eight reads and the lock at the detector over 200 ns,
// after 500 ns; fails unless both hold.
task automatic psij_sweep_check_lock(input string what, output int lo, output int hi);
  reg [63:0] v;
  #500000;
  lo = 31;
  hi = 0;
  for (int i = 0; i < 8; i++) begin
    `READ_UCIE(regDrv, `PSIJ_TRACKER_CODE, v);
    if (v < lo) lo = v;
    if (v > hi) hi = v;
  end
  psij_sw_skew_lo = 1.0e9;
  psij_sw_skew_hi = -1.0e9;
  psij_sw_pairs = 0;
  psij_sw_lockwin = 1'b1;
  #200000;
  psij_sw_lockwin = 1'b0;
  if (lo < 12 || hi > 20 || hi - lo > 2)
    $fatal(1, "psij sweep: %s: the code reads %0d..%0d, want within 16 +- 4 and 2 codes", what, lo, hi);
  if (psij_sw_pairs < 50 || psij_sw_skew_lo < -3.0 || psij_sw_skew_hi > 3.0)
    $fatal(1, "psij sweep: %s: %0d edge pairs at the detector, replica %+0.2f..%+0.2f ps off the reference",
           what, psij_sw_pairs, psij_sw_skew_lo, psij_sw_skew_hi);
endtask

// One bring-up with the replica's divider started in state `k` and the
// reference line's fixed delay at `t0` ps; `n` is the phase it stopped at.
task automatic psij_sweep_one(input int pass, input int k, input real t0, output int n,
                              output real x, output int taps, output int sign);
  reg [63:0] v, sel;
  int lo, hi, want;
  real w, xm;
  bit near;
  string what;
  `PSIJ_TRK.ref_t0 = t0;
  if (k >= 0) psij_sw_k = k;
  psij_sw_x = -1.0;
  psij_bring_up(4, 16);
  `READ_UCIE(regDrv, `PSIJ_TRACKER_AUTO_EN, v);
  what = $sformatf("pass %0d, k %0d", pass, k);
  if (v != 1) $fatal(1, "psij sweep: %s: psij_bring_up left the loop open", what);
  `READ_UCIE(regDrv, `PSIJ_TRACKER_REF_DIV_SEL, sel);
  n = 0;
  for (int i = 4; i >= 0; i--) n = (n << 1) | ((n & 1) ^ sel[i]);
  `READ_UCIE(regDrv, `PSIJ_TRACKER_DELAY, v);
  taps = $countones(v);
  `READ_UCIE(regDrv, `PSIJ_TRACKER_EARLY_INVERT, v);
  sign = v;
  x = psij_sw_x;
  if (x < 0) $fatal(1, "psij sweep: %s: no offset measured", what);
  w = 64 * `PSIJ_TRK.REF_TAP;
  want = psij_sw_predict(x, w, near);
  xm = x;
  while (xm >= psij_period) xm -= psij_period;
  psij_sweep_check_lock(what, lo, hi);
  $display("psij sweep: pass %0d k %2d: line %5.1f ps, x %6.1f ps (%5.1f into a %5.1f ps period, %s on whole periods), phase %2d (predicted %2d%s), tap %2d, sign %0d, code %0d..%0d, replica %+0.2f..%+0.2f ps off",
           pass, k, t0, x, xm, psij_period, (xm > 0 && xm <= w) ? "in reach" : "out of reach",
           n, want, near ? ", near an end" : "", taps, sign, lo, hi, psij_sw_skew_lo,
           psij_sw_skew_hi);
  if (n > 15) $fatal(1, "psij sweep: %s: %0d steps, more than 15", what, n);
  if (n != want && !(near && (n == want + 1 || n == want - 1)))
    $fatal(1, "psij sweep: %s: stopped at phase %0d, the edge comes in reach at %0d", what, n, want);
endtask

// From the last lock, an RX divider reset with the clocks stopped, as
// `reset_dividers` does it: the reference divider must not restart, and the
// lock must hold.
task automatic psij_sweep_div_reset();
  int resets, lo, hi;
  reg [63:0] code0, v;
  `READ_UCIE(regDrv, `PSIJ_TRACKER_CODE, code0);
  resets = psij_sw_refdiv_resets;
  reset_dividers();
  if (psij_sw_refdiv_resets != resets)
    $fatal(1, "psij sweep: reset_dividers reset the reference divider");
  psij_sweep_check_lock("after reset_dividers", lo, hi);
  $display("psij sweep: after reset_dividers: code %0d before, %0d..%0d after, replica %+0.2f..%+0.2f ps off, no new search",
           code0, lo, hi, psij_sw_skew_lo, psij_sw_skew_hi);
endtask
""".replace("@PHY@", phy).replace("@TILE4@", tile4)
}

object PsijTrackingTestDriver {
  val timeoutCycles = 60000

  private val phy = "SimTop.harness.ucieTL.phy"
  private val tile4 = s"$phy.rxdata4.verilogBlackBox"

  def items: String =
    """
// The RX clock tree's root, after the RX clock gate.
`define PSIJ_ROOT @PHY@.clkDist.verilogBlackBox.rxClkSel
`define PSIJ_CODE @TILE4@.psij_digital_code_monitor
localparam real PSIJ_PI = 3.14159265358979;

// SUPPLY: the bench's stimulus, the RX tree's supply as a fraction off
// nominal (psij_supply_pkg), stepped every 1 ns.
int psij_supply_mode = 0;  // 0 hold, 1 ramp, 2 sine, 3 noise
real psij_supply = 0.0, psij_supply_from = 0.0, psij_supply_to = 0.0;
real psij_supply_ns = 1.0, psij_supply_mhz = 2.0;
realtime psij_supply_t0 = 0.0;
int psij_noise_seed = 1, psij_noise_n = 0;
real psij_noise_target = 0.0;
always #1000 begin
  real t;
  t = ($realtime - psij_supply_t0) / 1000.0;
  case (psij_supply_mode)
    1: psij_supply = psij_supply_from + (psij_supply_to - psij_supply_from) *
                     (t < psij_supply_ns ? t / psij_supply_ns : 1.0);
    2: psij_supply = psij_supply_to * $sin(2.0 * PSIJ_PI * psij_supply_mhz * t / 1000.0);
    3: begin
      if (psij_noise_n % 100 == 0)
        psij_noise_target = psij_supply_to * $dist_uniform(psij_noise_seed, -1000, 1000) / 1000.0;
      psij_noise_n++;
      psij_supply += (psij_noise_target - psij_supply) / 100.0;
    end
    default: ;
  endcase
  psij_supply_pkg::rx_dev[0] = psij_supply;
end
task automatic psij_supply_ramp(input real to, input real ns);
  psij_supply_from = psij_supply;
  psij_supply_to = to;
  psij_supply_ns = ns;
  psij_supply_t0 = $realtime;
  psij_supply_mode = 1;
endtask
task automatic psij_supply_sine(input real amp, input real mhz);
  psij_supply_to = amp;
  psij_supply_mhz = mhz;
  psij_supply_t0 = $realtime;
  psij_supply_mode = 2;
endtask
task automatic psij_supply_noise(input real amp, input int seed);
  psij_supply_to = amp;
  psij_noise_seed = seed;
  psij_noise_n = 0;
  psij_supply_mode = 3;
endtask

// MONITORS (observation only). Each lane's sampling clock against the root:
// the rising edge's distance after the last root edge, folded to within half
// a period of the lane's first sample, less that first sample. Lanes 3, 4
// (the tracker's) and 5.
realtime psij_root_t = -1.0, psij_period = 0.0;
always @(posedge `PSIJ_ROOT) begin
  if (psij_root_t >= 0) psij_period = $realtime - psij_root_t;
  psij_root_t = $realtime;
end
real psij_ref[3] = '{-1.0, -1.0, -1.0};
real psij_now[3] = '{0.0, 0.0, 0.0};
// Over the window, the scenario and since the last print
real psij_lo[3], psij_hi[3], psij_scen_lo[3], psij_scen_hi[3], psij_p_lo[3], psij_p_hi[3];
bit psij_win = 1'b0;
task automatic psij_sample(input int i);
  real d;
  if (psij_period <= 0) return;
  d = $realtime - psij_root_t;
  if (psij_ref[i] < 0) psij_ref[i] = d;
  while (d - psij_ref[i] > psij_period / 2) d -= psij_period;
  while (d - psij_ref[i] < -psij_period / 2) d += psij_period;
  d -= psij_ref[i];
  psij_now[i] = d;
  if (!psij_win) return;
  if (d < psij_lo[i]) psij_lo[i] = d;
  if (d > psij_hi[i]) psij_hi[i] = d;
  if (d < psij_scen_lo[i]) psij_scen_lo[i] = d;
  if (d > psij_scen_hi[i]) psij_scen_hi[i] = d;
  if (d < psij_p_lo[i]) psij_p_lo[i] = d;
  if (d > psij_p_hi[i]) psij_p_hi[i] = d;
endtask
always @(posedge @PHY@.rxdata3.verilogBlackBox.clk) psij_sample(0);
always @(posedge @TILE4@.lane.clk) psij_sample(1);
always @(posedge @PHY@.rxdata5.verilogBlackBox.clk) psij_sample(2);

// The code on lane 4's line, as the cell drives it.
int psij_code_lo, psij_code_hi, psij_p_code_lo, psij_p_code_hi;
always @(`PSIJ_CODE) if (psij_win) begin
  if (int'(`PSIJ_CODE) < psij_code_lo) psij_code_lo = `PSIJ_CODE;
  if (int'(`PSIJ_CODE) > psij_code_hi) psij_code_hi = `PSIJ_CODE;
  if (int'(`PSIJ_CODE) < psij_p_code_lo) psij_p_code_lo = `PSIJ_CODE;
  if (int'(`PSIJ_CODE) > psij_p_code_hi) psij_p_code_hi = `PSIJ_CODE;
end
// Every code change in the scenario, and when it came (ns from its start).
realtime psij_scen_t0 = 0.0;
real psij_ev_t[$];
int psij_ev_c[$];
always @(`PSIJ_CODE) if (psij_win) begin
  psij_ev_t.push_back(($realtime - psij_scen_t0) / 1000.0);
  psij_ev_c.push_back(`PSIJ_CODE);
end
// When the code came within `lo` - 1 to `hi` + 1 to stay, in ns from the
// scenario's start: 0 if it never left, -1 if it is still outside.
function automatic real psij_settled(input int lo, input int hi);
  real t = 0.0;
  for (int k = 0; k < psij_ev_c.size(); k++)
    if (psij_ev_c[k] < lo - 1 || psij_ev_c[k] > hi + 1)
      t = (k + 1 < psij_ev_c.size()) ? psij_ev_t[k + 1] : -1.0;
  return t;
endfunction

task automatic psij_print_reset();
  for (int i = 0; i < 3; i++) begin
    psij_p_lo[i] = 1.0e9;
    psij_p_hi[i] = -1.0e9;
  end
  psij_p_code_lo = `PSIJ_CODE;
  psij_p_code_hi = `PSIJ_CODE;
endtask
task automatic psij_scenario_start();
  for (int i = 0; i < 3; i++) begin
    psij_scen_lo[i] = 1.0e9;
    psij_scen_hi[i] = -1.0e9;
  end
  psij_scen_t0 = $realtime;
  psij_ev_t.delete();
  psij_ev_c.delete();
endtask

// One measurement window of `ns`: the sampling check's window, each lane's
// drift and the code, printed every 50 ns and summed up at the end.
task automatic psij_window(input string label, input int ns);
  for (int i = 0; i < 3; i++) begin
    psij_lo[i] = 1.0e9;
    psij_hi[i] = -1.0e9;
  end
  psij_code_lo = `PSIJ_CODE;
  psij_code_hi = `PSIJ_CODE;
  psij_print_reset();
  psij_win = 1'b1;
  for (int k = 0; k < ns / 50; k++) begin
    #50000;
    $display("psij trace: %0.3f us %s: supply %+0.2f%%, code %0d..%0d, drift lane 3 %+0.1f..%+0.1f, lane 4 %+0.1f..%+0.1f, lane 5 %+0.1f..%+0.1f ps",
             $realtime / 1.0e6, label, psij_supply * 100.0, psij_p_code_lo, psij_p_code_hi,
             psij_p_lo[0], psij_p_hi[0], psij_p_lo[1], psij_p_hi[1], psij_p_lo[2], psij_p_hi[2]);
    psij_print_reset();
  end
  psij_win = 1'b0;
  $display("psij window: %s: code %0d..%0d; drift lane 3 %+0.1f..%+0.1f, lane 4 %+0.1f..%+0.1f, lane 5 %+0.1f..%+0.1f ps",
           label, psij_code_lo, psij_code_hi, psij_lo[0], psij_hi[0], psij_lo[1], psij_hi[1],
           psij_lo[2], psij_hi[2]);
endtask

// Fails unless lane 4's drift spans at most `still` ps over the window.
task automatic psij_expect_still(input string label, input real still);
  if (psij_hi[1] - psij_lo[1] > still)
    $fatal(1, "psij: %s: lane 4 moved %0.1f ps", label, psij_hi[1] - psij_lo[1]);
endtask

// Over a scenario, the tracker on: lane 4 within 3 ps while lanes 3 and 5
// move by `moved` or more. Off: lane 4 moves as they do.
task automatic psij_scenario_check(input string label, input bit on, input real moved);
  real s3, s4, s5;
  s3 = psij_scen_hi[0] - psij_scen_lo[0];
  s4 = psij_scen_hi[1] - psij_scen_lo[1];
  s5 = psij_scen_hi[2] - psij_scen_lo[2];
  $display("psij scenario: %s: sampling point spread lane 3 %0.1f, lane 4 %0.1f, lane 5 %0.1f ps",
           label, s3, s4, s5);
  if (s3 < moved || s5 < moved)
    $fatal(1, "psij: %s: the untracked lanes moved only %0.1f and %0.1f ps", label, s3, s5);
  if (on && s4 > 3.0)
    $fatal(1, "psij: %s: lane 4 moved %0.1f ps with the tracker on", label, s4);
  if (!on && (s4 < 0.8 * s3 || s4 > 1.2 * s3 + 1.0))
    $fatal(1, "psij: %s: lane 4 moved %0.1f ps with the tracker off, lane 3 %0.1f", label, s4, s3);
endtask

// SETUP. Every RX lane's line on 16 taps, as the tracker's lane is at
// mid-range, then the forwarded clock moved 16 x 0.6 ps earlier to centre
// them: six taps of the global line under its centred 34. Then LFSR traffic
// that runs to the end, for the sampling check's pad edges.
task automatic psij_link_setup();
  setup_ucie();
  for (int lane = 0; lane < `TRAIN_DATA_LANES + 2; lane++) set_rx_delay(lane, 16);
  set_global_delay(28);
  seed_lfsrs();
  rx_arm_lfsr(0);
  tx_send_lfsr(0);
  #200000;
  // Drift from here on
  psij_ref = '{-1.0, -1.0, -1.0};
endtask

// Stops the traffic and fails unless every scored lane read clean.
task automatic psij_traffic_check();
  reg [63:0] packets, e;
  int bad = 0;
  `WRITE_UCIE(regDrv, `RX_PAUSE_COUNTERS, 64'h1);
  `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, packets);
  for (int l = 0; l < `TRAIN_SCORE_LANES; l++) begin
    `READ_UCIE(regDrv, `RX_BIT_ERRORS + l * `RX_BIT_ERRORS_WIDTH, e);
    if (e != 0) begin
      $display("psij: lane %0d: %0d bit errors", l, e);
      bad++;
    end
  end
  $display("psij: LFSR traffic: %0d packets, %0d lanes with errors", packets, bad);
  if (packets == 0 || bad != 0) $fatal(1, "psij: the LFSR traffic was not clean");
  `WRITE_UCIE(regDrv, `RX_PAUSE_COUNTERS, 64'h0);
endtask

// TRACKER. Its bring-up is the generated `psij_bring_up`, as software runs
// it (bring-up guide, section 9, PSIJ tracking).

// Gain, sign and delay change only with the loop open.
task automatic psij_set_gain(input int gain);
  `WRITE_UCIE(regDrv, `PSIJ_TRACKER_AUTO_EN, 64'h0);
  `WRITE_UCIE(regDrv, `PSIJ_TRACKER_GAIN, gain);
  `WRITE_UCIE(regDrv, `PSIJ_TRACKER_AUTO_EN, 64'h1);
endtask

task automatic psij_tracker_on(input bit on);
  `WRITE_UCIE(regDrv, `PSIJ_TRACKER_AUTO_EN, on);
  #200000;
endtask

// `psij_bring_up` on lane 4 at `gain`, then fails unless it closed the loop;
// `lo` and `hi` are the code's range over eight reads.
task automatic psij_lock(input int gain, output int lo, output int hi);
  reg [63:0] v;
  psij_bring_up(4, gain);
  `READ_UCIE(regDrv, `PSIJ_TRACKER_AUTO_EN, v);
  if (v != 1) $fatal(1, "psij: psij_bring_up left the loop open");
  lo = 31;
  hi = 0;
  for (int i = 0; i < 8; i++) begin
    `READ_UCIE(regDrv, `PSIJ_TRACKER_CODE, v);
    if (v < lo) lo = v;
    if (v > hi) hi = v;
  end
  $display("psij: loop closed at gain %0d: the code reads %0d..%0d", gain, lo, hi);
  psij_read_code(0);
endtask
""".replace("@PHY@", phy).replace("@TILE4@", tile4) + "\n" +
      SampleCheck.items(
        "psij_sampling",
        "PSIJ",
        Seq(
          ("data 3", phy, "rxdata3.verilogBlackBox"),
          ("data 4 (tracked)", phy, "rxdata4.verilogBlackBox.lane"),
          ("data 5", phy, "rxdata5.verilogBlackBox")
        ),
        15.0,
        _ => "psij_win"
      )
}

class PsijTrackingSpec extends AnyFunSpec {
  // Past each driver's own timeout.
  private val runPs =
    PsijTrackingTestDriver.timeoutCycles.toLong * 2000 + 1000000

  describe("The PSIJ tracker on the timed supply model") {
    it(
      "should lock mid-range from the registers and hold lane 4 still through a droop, a sine and noise, where the untracked lanes drift, using Xcelium"
    ) {
      implicit val p = Parameters.empty
      // The replica's divider powers up in state 4. Whatever it is, the
      // bring-up resets the reference divider and steps its phase until a
      // replica edge comes in reach (the lock sweep below runs every state).
      PsijSupplyModel.simulate(
        new SimTop(new PsijTrackingTestDriver, psij = true),
        Utils.buildRoot / "PsijTracking_should_hold_lane_4_still_using_Xcelium",
        runPs,
        replicaDivInit = 4
      )
    }

    it(
      "should follow a supply step faster and dither more as its gain rises, with no limit cycle beyond a step, using Xcelium"
    ) {
      implicit val p = Parameters.empty
      // A power-up state of the replica's divider other than the first
      // test's, so the bring-up stops on another phase.
      PsijSupplyModel.simulate(
        new SimTop(new PsijTrackerGainTestDriver, psij = true),
        Utils.buildRoot / "PsijTracking_gain_sweep_using_Xcelium",
        runPs,
        replicaDivInit = 0
      )
    }

    it(
      "should lock on the predicted reference phase from every replica-to-reference offset at 1.6 ps a reference tap, in at most 15 steps, and hold the lock through an RX divider reset, using Xcelium"
    ) {
      implicit val p = Parameters.empty
      PsijSupplyModel.simulate(
        new SimTop(new PsijLockSweepTestDriver, psij = true),
        Utils.buildRoot / "PsijTracking_lock_sweep_using_Xcelium",
        PsijLockSweepTestDriver.timeoutCycles.toLong * 2000 + 1000000,
        replicaDivInit = 0,
        refTap = PsijSupplyModel.lineModelRefTapPs
      )
    }
  }
}

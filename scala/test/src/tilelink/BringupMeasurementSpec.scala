package edu.berkeley.cs.uciedigital.tilelink

import org.scalatest.funspec.AnyFunSpec
import org.chipsalliance.cde.config.Parameters
import edu.berkeley.cs.uciedigital.{AmsLevel, Utils}
import edu.berkeley.cs.uciedigital.phy.Phy

/** One line rate as bring-up software sets it with the direct registers:
  * `mainClkSel` `src` (0 PLL8, 1 PLL12, 2 PLL8's X2 clock, 3 the analog bypass
  * pin at the two-die bench's 8 GHz) divided by `div` (`txClkDiv`: 0 for /1, 1
  * for /2, 2 for /4), off a shared `refMhz` reference.
  */
case class BringupRate(src: Int, div: Int, refMhz: Double = 100.0) {
  require(src >= 0 && src <= 3 && div >= 0 && div <= 2)
  def mainGhz: Double = src match {
    case 0 => 0.08 * refMhz
    case 1 => 0.12 * refMhz
    case 2 => 0.16 * refMhz
    case _ => 1000.0 / (2 * 62.5)
  }
  def gtps: Double = 2.0 * mainGhz / (1 << div)
  def uiPs: Double = 1000.0 / gtps
  def source: String = Seq("PLL8", "PLL12", "PLL8_X2", "bypass")(src)
  def name: String = f"${gtps}%.2f_GT_s_off_${source}_div_${1 << div}"
    .replace('.', 'p')

  /** The coarse phase step: half a main clock period. */
  def coarseStepPs: Double = 500.0 / mainGhz

  /** The packet clock, `txDivClk`, in MHz: the lane rate over 32. */
  def packetMhz: Double = gtps * 1000.0 / 32.0

  /** The sweep a bring-up uses to find the eye: (coarse phase, global delay
    * taps) points in order of the delay they give, `BringupRate.tapPs` a tap.
    * Undivided, the global delay line alone spans more than a UI at every rate,
    * so the sweep is the line at coarse phase 0. Divided, the coarse phase
    * steps half a main clock period, which spans the divided clock's period
    * (two UI) in `2 << div` steps, and the line fills each step with evenly
    * spaced points.
    */
  def sweep: Seq[(Int, Int)] =
    if (div == 0) (0 until 64 by 2).map(t => (0, t))
    else {
      // Finer than an edge is wide, or a sweep can step over both edges and
      // read every point clean. Without jitter a divided rate's edge fails
      // under 2 ps of delay, so the sweep runs with `sweepJitterPs`, which
      // spreads it over about +/-7 ps at a sweep point's packets.
      val perCoarse =
        math.ceil(coarseStepPs / (fineStepTaps * BringupRate.tapPs)).toInt
      for (c <- 0 until (2 << div); i <- 0 until perCoarse)
        yield (c, i * fineStepTaps)
    }

  /** The global delay taps between a divided sweep's points. */
  def fineStepTaps: Int = 4

  /** Random jitter on each channel's data and forwarded clock during the sweep,
    * in ps rms: the bathtubs' (1.4 at 24 and 32 GT/s, 1.8 below), as silicon
    * always has some.
    */
  def sweepJitterPs: Double =
    if (div == 0 && (src == 1 || src == 2)) 1.4 else 1.8

  /** The nominal delay of a sweep point, in ps. */
  def delayPs(c: Int, t: Int): Double =
    c * coarseStepPs + t * BringupRate.tapPs

  /** Divided, the coarse phase's span is two UI and wraps; undivided the sweep
    * is a line segment and does not.
    */
  def wraps: Boolean = div != 0

  /** The best worst-case margin a sample can have: half a UI, or divided by 4,
    * where the TX clock and its quadrature clock are related only to within
    * half a UI (`SampleCheck`), a quarter of one.
    */
  def bestMarginPs: Double = if (div == 2) uiPs / 4.0 else uiPs / 2.0
}

object BringupRate {

  /** The global delay line's tap in the behavioral model. */
  val tapPs = 1.6

  /** Every rate the clocking gives, once each: 4, 8, 16 GT/s off PLL8, 6, 12,
    * 24 GT/s off PLL12, and 32 GT/s off PLL8's X2 clock.
    */
  val all: Seq[BringupRate] = Seq(
    BringupRate(0, 2),
    BringupRate(0, 1),
    BringupRate(0, 0),
    BringupRate(1, 2),
    BringupRate(1, 1),
    BringupRate(1, 0),
    BringupRate(2, 0)
  )
}

/** Per-die steps the bring-up measurements share. */
object BringupMeasurementDriver {

  /** The channel's transport delay on every bump, in ps. */
  val channelDelayPs: Double = 40.0

  def dieItems: String = """
// PhyTest's lanes the measurements score: the data lanes, valid and track.
localparam int SCORED_LANES = `TRACK_LANE + 1;

// The rate, as software moves it onto a PLL with its own lock detection
// (the generated `set_main_clk_locked`), or onto the analog bypass pin (3),
// which needs no PLL, with the plain apply (bring-up guide step 5).
task automatic bm_set_rate(input [63:0] src, input [63:0] div);
  reg [63:0] busy;
  if (src == 3) set_main_clk(src, div);
  else set_main_clk_locked(src, div);
  `READ_UCIE(regDrv, `CLK_CFG_BUSY, busy);
  if (busy != 0) $fatal(1, "the rate apply never finished: a PLL never locked");
endtask

// The forwarded clock's phase on this die's TX: coarse phase and global delay
// taps, each applied.
task automatic bm_set_phase(input [63:0] coarse, input [63:0] taps);
  set_tx_phase(coarse);
  set_global_delay(taps);
endtask

// A clock meter in MHz against the 500 MHz chip clock, after two windows.
task automatic bm_meter(input [63:0] reg_addr, output real mhz);
  reg [63:0] v;
  repeat (4 * `CLK_METER_WINDOW_CYCLES) @(posedge digitalClock);
  `READ_UCIE(regDrv, reg_addr, v);
  mhz = v * 500.0 / `CLK_METER_WINDOW_CYCLES;
endtask

// Whether the last run scored `n` packets with no nominal error on any
// scored lane, read under `rxPauseCounters`.
task automatic bm_clean(input [63:0] n, output bit clean);
  reg [63:0] pk, e;
  `WRITE_UCIE(regDrv, `RX_PAUSE_COUNTERS, 64'h1);
  `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, pk);
  clean = pk >= n;
  for (int l = 0; l < SCORED_LANES && clean; l++) begin
    `READ_UCIE(regDrv, `RX_BIT_ERRORS + l * `RX_BIT_ERRORS_WIDTH, e);
    if (e != 0) clean = 0;
  end
  `WRITE_UCIE(regDrv, `RX_PAUSE_COUNTERS, 64'h0);
endtask

// Whether the last run scored `n` packets with every data lane clean in at
// least one of its three framings: a run framed a UI off on a marginal valid
// still measures the data lanes.
task automatic bm_min_clean(input [63:0] n, output bit clean);
  reg [63:0] pk, e0, e1, e2;
  `WRITE_UCIE(regDrv, `RX_PAUSE_COUNTERS, 64'h1);
  `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, pk);
  clean = pk >= n;
  for (int l = 0; l < `VALID_LANE && clean; l++) begin
    `READ_UCIE(regDrv, `RX_BIT_ERRORS + l * `RX_BIT_ERRORS_WIDTH, e0);
    `READ_UCIE(regDrv, `RX_BIT_ERRORS_EARLY + l * `RX_BIT_ERRORS_EARLY_WIDTH, e1);
    `READ_UCIE(regDrv, `RX_BIT_ERRORS_LATE + l * `RX_BIT_ERRORS_LATE_WIDTH, e2);
    if (e0 != 0 && e1 != 0 && e2 != 0) clean = 0;
  end
  `WRITE_UCIE(regDrv, `RX_PAUSE_COUNTERS, 64'h0);
endtask

// The track counters, read under `trackCntHold`.
task automatic bm_track(output longint ones, output longint zeros, output longint even);
  reg [63:0] v;
  `WRITE_UCIE(regDrv, `TRACK_CNT_HOLD, 64'h1);
  `READ_UCIE(regDrv, `TRACK_ONES, v);
  ones = v;
  `READ_UCIE(regDrv, `TRACK_ZEROS, v);
  zeros = v;
  `READ_UCIE(regDrv, `TRACK_ONES_EVEN, v);
  even = v;
  `WRITE_UCIE(regDrv, `TRACK_CNT_HOLD, 64'h0);
endtask

// Every data lane's and valid's RX delay to `data` taps, track's to `track`.
task automatic bm_set_rx_lanes(input [63:0] data, input [63:0] track);
  for (int l = 0; l <= `VALID_LANE; l++) set_rx_delay(l, data);
  set_rx_delay(`TRACK_LANE, track);
endtask

// The last run's bit errors over the data lanes and valid, each lane the
// least of its three framings; all of a lane's bits if it got short.
task automatic bm_min_errors(input [63:0] n, output longint total);
  reg [63:0] pk, e0, e1, e2;
  total = 0;
  `WRITE_UCIE(regDrv, `RX_PAUSE_COUNTERS, 64'h1);
  `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, pk);
  for (int l = 0; l <= `VALID_LANE; l++) begin
    `READ_UCIE(regDrv, `RX_BIT_ERRORS + l * `RX_BIT_ERRORS_WIDTH, e0);
    `READ_UCIE(regDrv, `RX_BIT_ERRORS_EARLY + l * `RX_BIT_ERRORS_EARLY_WIDTH, e1);
    `READ_UCIE(regDrv, `RX_BIT_ERRORS_LATE + l * `RX_BIT_ERRORS_LATE_WIDTH, e2);
    if (e1 < e0) e0 = e1;
    if (e2 < e0) e0 = e2;
    total += e0;
  end
  if (pk < n) total += (n - pk) * 32 * (`VALID_LANE + 1);
  `WRITE_UCIE(regDrv, `RX_PAUSE_COUNTERS, 64'h0);
endtask

// The bring-up guide's manual pattern word for a row and lane (valid carries
// its framing waveform, the loopback lane's slot is zero).
function automatic [31:0] bm_pattern(input int row, input int lane);
  if (lane == `VALID_LANE) return `DEFAULT_VALID;
  if (lane == `LOOPBACK_LANE) return 32'h0;
  return (row + 1) * 32'h9e3779b9 + 7 * lane;
endfunction

// `rows` rows of the pattern into the TX pattern SRAM, which this die's RX
// also scores the partner's copy against under `rxManualCheck`. The SRAM
// takes writes only with the TX FSM idle, so the FSMs reset first (after a
// run it sits in done).
task automatic bm_load_pattern(input int rows);
  reg [31:0] d[4];
  reset_fsms();
  for (int r = 0; r < rows; r++)
    for (int g = 0; g <= `LOOPBACK_LANE / 4; g++) begin
      for (int k = 0; k < 4; k++)
        d[k] = 4 * g + k < `NUM_TEST_LANES ? bm_pattern(r, 4 * g + k) : 32'h0;
      write_tx_data_chunk(g, r, d[0], d[1], d[2], d[3]);
    end
  `WRITE_UCIE(regDrv, `TX_MANUAL_REPEAT_PERIOD, rows);
endtask

// Both halves of a finite run of `n` packets in `mode`, to start with
// `bm_tx_go`.
task automatic bm_arm(input [63:0] mode, input [63:0] n);
  `WRITE_UCIE(regDrv, `TEST_TARGET, `TEST_TARGET_MAINBAND);
  `WRITE_UCIE(regDrv, `TX_TEST_MODE, mode);
  `WRITE_UCIE(regDrv, `TX_DATA_MODE, `DATA_MODE_FINITE);
  `WRITE_UCIE(regDrv, `RX_DATA_MODE, `DATA_MODE_FINITE);
  `WRITE_UCIE(regDrv, `TX_PACKETS_TO_SEND, n);
  `WRITE_UCIE(regDrv, `RX_PACKETS_TO_RECEIVE, n);
  reset_fsms();
endtask

task automatic bm_tx_go();
  `WRITE_UCIE(regDrv, `TX_EXECUTE, 64'h1);
endtask

// Every scored lane's nominal count and the FIFO flags after a run that
// should be clean; fails on any error.
task automatic bm_expect_clean(input string what, input [63:0] n);
  reg [63:0] pk, e, ovf;
  int bad;
  bad = 0;
  rx_wait_packets(n);
  `WRITE_UCIE(regDrv, `RX_PAUSE_COUNTERS, 64'h1);
  `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, pk);
  for (int l = 0; l < SCORED_LANES; l++) begin
    `READ_UCIE(regDrv, `RX_BIT_ERRORS + l * `RX_BIT_ERRORS_WIDTH, e);
    if (e != 0) begin
      $display("    %s: lane %0d, %0d bit errors", what, l, e);
      bad++;
    end
  end
  `WRITE_UCIE(regDrv, `RX_PAUSE_COUNTERS, 64'h0);
  `READ_UCIE(regDrv, `RX_TEST_FIFO_OVERFLOW, ovf);
  $display("    %s: %0d of %0d packets, %0d lanes with errors, RX FIFO overflow %0d", what, pk, n, bad, ovf);
  if (pk < n || bad != 0 || ovf != 0) $fatal(1, "%s is not clean", what);
endtask
"""

  /** The widest run of clean sweep points, as SystemVerilog: in `clean`, over
    * `np` points in delay order, circular when `wraps`. Sets `run_start` and
    * `run_len`.
    */
  def widestRun: String = """
task automatic bm_widest_run(input bit clean[], input int np, input bit wraps,
                             output int run_start, output int run_len);
  int len, start;
  run_start = 0;
  run_len = 0;
  // Every point clean: one run of all of them
  len = 0;
  for (int s = 0; s < np; s++) if (clean[s]) len++;
  if (len == np) begin
    run_len = np;
    return;
  end
  for (int s = 0; s < np; s++) begin
    // A run starts at a clean point whose predecessor is not clean (or the
    // first point, when the sweep does not wrap).
    if (!clean[s]) continue;
    if (wraps ? clean[(s + np - 1) % np] && run_len < np : s > 0 && clean[s - 1]) continue;
    len = 0;
    while (len < np && clean[(s + len) % np] && (wraps || s + len < np)) len++;
    if (len > run_len) begin
      run_len = len;
      run_start = s;
    end
  end
endtask
"""
}

/** What the lab board gives the two dies, for [[BringupRateTestDriver]]. The
  * default is the bring-up benches' own: a 1.25 GHz PHY test clock on its
  * bypass pin, the PLL reference and the sideband bypass running, and
  * `UcieTLParams`' queue depth.
  *
  *   - `phyTestMhz`: both dies' PHY test clock bypass pin.
  *   - `deadPlls`: no PLL reference, so only the bypass pins clock the dies.
  *   - `deadSideband`: no sideband bypass clock, so the UCIe controller and its
  *     window stay dead and only PhyTest runs.
  *   - `queueDepth`: every mainband queue's depth (a chip may build fewer
  *     entries than the default).
  *   - `tlAfter`: once the run is done, TileLink both ways over PhyTest's own
  *     mainband path (`mainbandMode` = tl), with no UCIe controller.
  */
case class BringupBoard(
    phyTestMhz: Double = 1250.0,
    deadPlls: Boolean = false,
    deadSideband: Boolean = false,
    queueDepth: Option[Int] = None,
    tlAfter: Boolean = false,
    tag: String = ""
) {

  /** With a board of its own, each die's PHY test clock against the pin. */
  def meterChecks: String =
    if (this == BringupBoard()) ""
    else
      s"""  dieA.bm_meter(`CLK_METER_PHY_TEST, meter);
  $$display("  A PHY test meter: %0.1f MHz (pin ${phyTestMhz} MHz)", meter);
  if (meter < ${phyTestMhz} * 0.98 || meter > ${phyTestMhz} * 1.02) $$fatal(1, "A's PHY test clock is not its bypass pin's");
  dieB.bm_meter(`CLK_METER_PHY_TEST, meter);
  $$display("  B PHY test meter: %0.1f MHz (pin ${phyTestMhz} MHz)", meter);
  if (meter < ${phyTestMhz} * 0.98 || meter > ${phyTestMhz} * 1.02) $$fatal(1, "B's PHY test clock is not its bypass pin's");""" +
        (if (deadSideband) s"""
  dieA.bm_meter(`CLK_METER_SB, meter);
  $$display("  A sideband meter: %0.1f MHz (no sideband clock)", meter);
  if (meter != 0.0) $$fatal(1, "A's sideband clock runs");
  dieB.bm_meter(`CLK_METER_SB, meter);
  $$display("  B sideband meter: %0.1f MHz (no sideband clock)", meter);
  if (meter != 0.0) $$fatal(1, "B's sideband clock runs");"""
         else "")
}

object BringupBoard {

  /** Each die's half of the switch to TileLink over PhyTest's mainband path. */
  val tlDieItems: String = """
// TileLink over PhyTest's own mainband path, with TileLink idle on both dies:
// the select, then the datapath reset (bring-up guide 2.4).
task automatic bm_tl_select();
  `WRITE_UCIE(regDrv, `MAINBAND_MODE, `BAND_MODE_TL);
  reset_datapath();
endtask

// The credit restart that follows a select change, on both dies.
task automatic bm_tl_credits();
  `WRITE_UCIE(regDrv, `CREDIT_FLOW_ENABLE, 64'h0);
  `WRITE_UCIE(regDrv, `CREDIT_FLOW_ENABLE, 64'h1);
endtask

task automatic bm_mb_write(input [63:0] addr, input [63:0] data);
  `WRITE(mbDrv, addr, data);
endtask

task automatic bm_mb_read(input [63:0] addr, output reg [63:0] data);
  `READ(mbDrv, addr, data);
endtask

task automatic bm_tl_overflow(output reg [63:0] v);
  `READ_UCIE(regDrv, `TL_RX_FIFO_OVERFLOW, v);
endtask
"""

  /** TileLink both ways at the centred phase: each die writes 32 words into the
    * partner's RAM and reads them back. No frame check covers this path, so the
    * bench's own sampling check runs through it.
    */
  val tlTraffic: String = """
  // No controller: TileLink over PhyTest's mainband path, at the centred
  // phase, with no jitter.
  TwoDieSimTop.harness.channelAtoB.data_rj_ps = 0.0;
  TwoDieSimTop.harness.channelAtoB.clk_rj_ps = 0.0;
  TwoDieSimTop.harness.channelBtoA.data_rj_ps = 0.0;
  TwoDieSimTop.harness.channelBtoA.clk_rj_ps = 0.0;
  data_sampling_hold = 1'b0;
  fork
    dieA.bm_tl_select();
    dieB.bm_tl_select();
  join
  fork
    dieA.bm_tl_credits();
    dieB.bm_tl_credits();
  join
  fork
    begin
      reg [63:0] rd;
      for (int i = 0; i < 32; i++) dieA.bm_mb_write(64'h8 * i, 64'ha5a5000000000000 + i);
      for (int i = 0; i < 32; i++) begin
        dieA.bm_mb_read(64'h8 * i, rd);
        if (rd !== 64'ha5a5000000000000 + i) $fatal(1, "A read back %h from B's word %0d", rd, i);
      end
    end
    begin
      reg [63:0] rd;
      for (int i = 0; i < 32; i++) dieB.bm_mb_write(64'h8 * i, 64'h5a5a000000000000 + i);
      for (int i = 0; i < 32; i++) begin
        dieB.bm_mb_read(64'h8 * i, rd);
        if (rd !== 64'h5a5a000000000000 + i) $fatal(1, "B read back %h from A's word %0d", rd, i);
      end
    end
  join
  begin
    reg [63:0] oa, ob;
    dieA.bm_tl_overflow(oa);
    dieB.bm_tl_overflow(ob);
    $display("  TileLink over PhyTest's mainband, no controller: 32 words each way written and read back, TL RX overflow A %0d B %0d", oa, ob);
    if (oa != 0 || ob != 0) $fatal(1, "a TileLink RX queue overflowed");
  end
"""
}

/** Each rate the clocking gives, brought up between two dies under PhyTest as
  * bring-up software would: clocks moved onto the PLL with software lock
  * detection and metered, the forwarded clock phase swept both ways at once
  * with short LFSR runs under random jitter (`BringupRate.sweepJitterPs`), each
  * direction's widest clean window found and its TX phase centred in it
  * (divided by 4, a quarter of a UI in from the window's start, clear in either
  * half of the divide-by-4 uncertainty), then a manual pattern and an LFSR run
  * checked clean on every data lane, valid and track both ways, with the data
  * samples' margin to the pad edges checked by the bench.
  */
class BringupRateTestDriver(
    r: BringupRate,
    val packets: Int = 16,
    board: BringupBoard = BringupBoard()
) extends TwoDieTestDriver {
  override def desiredName: String = s"BringupRate_${r.name}${board.tag}"
  override def refHalfPeriodPs: Double = 5.0e5 / r.refMhz
  override def digitalBypassHalfPeriodPs: Double = 5.0e5 / board.phyTestMhz
  override def refClockRunning: Boolean = !board.deadPlls
  override def sidebandBypassRunning: Boolean = !board.deadSideband
  override def queueDepth: Option[Int] = board.queueDepth
  override def timeoutCycles: Int = BringupRateTestDriver.timeoutCycles

  private val points = r.sweep
  private val np = points.length
  private def arr(xs: Seq[String]): String = xs.mkString("'{", ", ", "}")

  // The fraction of the best margin the centred phase must leave on every
  // monitored lane: the sweep's resolution and the sampler's aperture cost
  // the rest.
  private val minFrac = 0.6

  // The BER run's packets: about 10 us of line time, at most 4096.
  private val berPackets: Int =
    math.min(4096, math.round(1.0e7 / (32 * r.uiPs)).toInt)

  setStimulus(
    desiredName,
    s"""
begin : bringup_rate
  localparam int NP = $np;
  int pc[NP] = ${arr(points.map(_._1.toString))};
  int pt[NP] = ${arr(points.map(_._2.toString))};
  real pd[NP] = ${arr(points.map { case (c, t) => f"${r.delayPs(c, t)}%.2f" })};
  bit clean_a[NP], clean_b[NP];
  int start_a, len_a, start_b, len_b, ca, ta, cb, tb;
  real meter, want, target;
  string row_a, row_b;

  $$display("== ${r.name}: %0.2f GT/s, UI %0.1f ps, main clock %0.2f GHz off ${r.source} (reference ${r.refMhz} MHz)",
            ${r.gtps}, ${r.uiPs}, ${r.mainGhz});
  // The sweep crosses the data edges on purpose; the bench judges only the
  // centred phase.
  data_sampling_hold = 1'b1;
  fork
    begin dieA.setup_ucie(); dieA.seed_lfsrs(); end
    begin dieB.setup_ucie(); dieB.seed_lfsrs(); end
  join
  fork
    dieA.bm_set_rate(${r.src}, ${r.div});
    dieB.bm_set_rate(${r.src}, ${r.div});
  join

  // Clocks first: this die's packet clock and the partner's, which arrives
  // as this die's RX divided clock.
  want = ${r.packetMhz};
  foreach (meter_regs[i]) begin
    dieA.bm_meter(meter_regs[i], meter);
    $$display("  A %s meter: %0.1f MHz (want %0.1f)", meter_names[i], meter, want);
    if (meter < want * 0.98 || meter > want * 1.02) $$fatal(1, "A's %s clock is not at the packet rate", meter_names[i]);
    dieB.bm_meter(meter_regs[i], meter);
    $$display("  B %s meter: %0.1f MHz (want %0.1f)", meter_names[i], meter, want);
    if (meter < want * 0.98 || meter > want * 1.02) $$fatal(1, "B's %s clock is not at the packet rate", meter_names[i]);
  end
${board.meterChecks}

  // The sweep, both directions at once: each die's TX phase moves its
  // forwarded clock, scored at the partner. Under random jitter, as on
  // silicon, so each data edge fails over a few points rather than one.
  TwoDieSimTop.harness.channelAtoB.data_rj_ps = ${r.sweepJitterPs};
  TwoDieSimTop.harness.channelAtoB.clk_rj_ps = ${r.sweepJitterPs};
  TwoDieSimTop.harness.channelBtoA.data_rj_ps = ${r.sweepJitterPs};
  TwoDieSimTop.harness.channelBtoA.clk_rj_ps = ${r.sweepJitterPs};
  for (int p = 0; p < NP; p++) begin
    fork
      dieA.bm_set_phase(pc[p], pt[p]);
      dieB.bm_set_phase(pc[p], pt[p]);
    join
    fork
      dieA.rx_arm_lfsr($packets);
      dieB.rx_arm_lfsr($packets);
    join
    fork
      dieA.tx_send_lfsr($packets);
      dieB.tx_send_lfsr($packets);
    join
    fork
      dieA.rx_wait_packets($packets);
      dieB.rx_wait_packets($packets);
    join
    fork
      dieA.bm_clean($packets, clean_a[p]);
      dieB.bm_clean($packets, clean_b[p]);
    join
  end
  row_a = "";
  row_b = "";
  for (int p = 0; p < NP; p++) begin
    row_b = {row_b, clean_b[p] ? "#" : "."};
    row_a = {row_a, clean_a[p] ? "#" : "."};
  end
  $$display("  A->B (A's phase, scored at B): %s", row_b);
  $$display("  B->A (B's phase, scored at A): %s", row_a);
  bm_widest_run(clean_b, NP, ${if (r.wraps) "1" else "0"}, start_b, len_b);
  bm_widest_run(clean_a, NP, ${if (r.wraps) "1" else "0"}, start_a, len_a);
  if (len_b == 0 || len_a == 0) $$fatal(1, "a direction has no clean phase");
  if (len_b == NP || len_a == NP) $$fatal(1, "every phase is clean: the sweep is not resolving the eye");
  pick(start_b, len_b, ca, ta);
  pick(start_a, len_a, cb, tb);
  $$display("  centred: A coarse %0d taps %0d, B coarse %0d taps %0d", ca, ta, cb, tb);
  TwoDieSimTop.harness.channelAtoB.data_rj_ps = 0.0;
  TwoDieSimTop.harness.channelAtoB.clk_rj_ps = 0.0;
  TwoDieSimTop.harness.channelBtoA.data_rj_ps = 0.0;
  TwoDieSimTop.harness.channelBtoA.clk_rj_ps = 0.0;
  fork
    dieA.bm_set_phase(ca, ta);
    dieB.bm_set_phase(cb, tb);
  join

  // From here the bench judges the samples. A manual pattern one way at a
  // time: the checking RX reads its own TX pattern SRAM, through the port
  // its TX sends from, so that die's TX must not be sending one too. Its TX
  // test mode is manual all the same (armed, not started): the RX scores
  // against the pattern SRAM only then.
  data_sampling_hold = 1'b0;
  fork
    dieA.bm_load_pattern(4);
    dieB.bm_load_pattern(4);
  join
  `WRITE_UCIE(dieB.regDrv, `RX_MANUAL_CHECK, 64'h1);
  fork
    dieB.bm_arm(`TX_TEST_MODE_MANUAL, 64);
    dieA.bm_arm(`TX_TEST_MODE_MANUAL, 64);
  join
  dieA.bm_tx_go();
  dieB.bm_expect_clean("A->B manual pattern", 64);
  `WRITE_UCIE(dieB.regDrv, `RX_MANUAL_CHECK, 64'h0);
  `WRITE_UCIE(dieA.regDrv, `RX_MANUAL_CHECK, 64'h1);
  fork
    dieA.bm_arm(`TX_TEST_MODE_MANUAL, 64);
    dieB.bm_arm(`TX_TEST_MODE_MANUAL, 64);
  join
  dieB.bm_tx_go();
  dieA.bm_expect_clean("B->A manual pattern", 64);
  `WRITE_UCIE(dieA.regDrv, `RX_MANUAL_CHECK, 64'h0);
  fork
    begin
      `WRITE_UCIE(dieA.regDrv, `TX_MANUAL_REPEAT_PERIOD, 64'h0);
      dieA.bm_arm(`TX_TEST_MODE_LFSR, 256);
    end
    begin
      `WRITE_UCIE(dieB.regDrv, `TX_MANUAL_REPEAT_PERIOD, 64'h0);
      dieB.bm_arm(`TX_TEST_MODE_LFSR, 256);
    end
  join
  fork
    dieA.bm_tx_go();
    dieB.bm_tx_go();
  join
  fork
    dieA.bm_expect_clean("B->A LFSR", 256);
    dieB.bm_expect_clean("A->B LFSR", 256);
  join
  data_sampling_hold = 1'b1;

  // BER at the centred phase: light random jitter on both channels and a
  // long run each way, through the generated helpers (whose printed counts
  // are what a lab script reads), with no error allowed. Zero errors in N
  // bits bounds a lane's BER below 3 / N at 95 % confidence.
  TwoDieSimTop.harness.channelAtoB.data_rj_ps = 0.5;
  TwoDieSimTop.harness.channelAtoB.clk_rj_ps = 0.5;
  TwoDieSimTop.harness.channelBtoA.data_rj_ps = 0.5;
  TwoDieSimTop.harness.channelBtoA.clk_rj_ps = 0.5;
  fork
    dieA.rx_arm_lfsr($berPackets);
    dieB.rx_arm_lfsr($berPackets);
  join
  fork
    dieA.tx_send_lfsr($berPackets);
    dieB.tx_send_lfsr($berPackets);
  join
  fork
    dieA.bm_expect_clean("B->A BER run", $berPackets);
    dieB.bm_expect_clean("A->B BER run", $berPackets);
  join
  fork
    dieB.rx_report_errors(1);
    dieA.rx_report_errors(2);
  join
  $$display("  BER run: no errors in ${berPackets.toLong * 32} bits a lane each way: BER below %0.1e a lane (95 %%)",
            3.0 / ${berPackets.toLong * 32});
  check_centred(${r.bestMarginPs * minFrac}, ${r.bestMarginPs});
${if (board.tlAfter) BringupBoard.tlTraffic else ""}
end
""",
    dieItems = BringupMeasurementDriver.dieItems +
      (if (board.tlAfter) BringupBoard.tlDieItems else ""),
    topItems = BringupMeasurementDriver.widestRun + s"""
reg [63:0] meter_regs[2] = '{`CLK_METER_TX_DIV, `CLK_METER_RX_DIV};
string meter_names[2] = '{"TX divided", "RX divided"};

// The phase for a clean run of sweep points: its middle, or divided by 4 a
// quarter of a UI from its start, which stays clear of the edges in either
// half of the divide-by-4 uncertainty (`SampleCheck`).
int pc_all[$np] = ${arr(points.map(_._1.toString))};
int pt_all[$np] = ${arr(points.map(_._2.toString))};
task automatic pick(input int start, input int len, output int c, output int t);
  real pdl[$np] = ${arr(points.map { case (cc, tt) =>
        f"${r.delayPs(cc, tt)}%.2f"
      })};
  real period, d0, d1, d;
  period = ${if (r.wraps) f"${(2 << r.div) * r.coarseStepPs}%.4f" else "1.0e9"};
  d0 = pdl[start];
  d1 = pdl[(start + len - 1) % $np];
  if (d1 < d0) d1 = d1 + period;
  d = ${
        if (r.div == 2)
          f"d0 + ${r.uiPs / 4.0}%.4f - ${r.fineStepTaps * BringupRate.tapPs / 2.0}%.4f"
        else "(d0 + d1) / 2.0"
      };
  if (d >= period) d = d - period;
  // The swept point nearest that phase: software applies only codes it has
  // tried, never a coarse and fine pair worked out from the nominal tap.
  begin
    int best;
    real bd, dd;
    best = 0;
    bd = 1.0e9;
    for (int i = 0; i < $np; i++) begin
      dd = pdl[i] - d;
      if (dd < 0) dd = -dd;
      if (${if (r.wraps) "period - dd < dd" else "0"}) dd = period - dd;
      if (dd < bd) begin
        bd = dd;
        best = i;
      end
    end
    c = pc_all[best];
    t = pt_all[best];
  end
  $$display("  window %0.1f to %0.1f ps (%0d points), phase at %0.1f ps", d0, d1, len, d);
endtask

// Every monitored lane's worst margin over the centred runs, against `need`.
task automatic check_centred(input real need, input real best);
  int bad;
  bad = 0;
  ${(0 until 4).map(i => s"data_sampling_fold_$i();").mkString("\n  ")}
  for (int i = 0; i < 4; i++) begin
    $$display("  centred margin, monitored lane %0d: %0.1f ps of a best %0.1f (need %0.1f)",
              i, data_sampling_margin_ps[i], best, need);
    if (data_sampling_margin_ps[i] < need) bad++;
  end
  if (bad != 0) $$fatal(1, "the centred phase leaves %0d lanes short of margin", bad);
endtask
"""
  )
}

/** The jitter a bathtub run injects in both channels, rms per edge, in ps:
  * `dataPs` on every data, valid and track bump, independently per lane, and
  * `clkPs` on the forwarded clock. Samples see the two together: `relPs` =
  * sqrt(dataPs^2 + clkPs^2). Sized for the measurement, a few global delay taps
  * across each wall, not for silicon.
  */
case class BathtubJitter(dataPs: Double, clkPs: Double) {
  def relPs: Double = math.sqrt(dataPs * dataPs + clkPs * clkPs)
}

/** A divided rate's stitched phase axis. The global delay line spans less than
  * a UI, so the sweep steps the coarse phase as well. Segment s is coarse code
  * `code(s)`, which puts the forwarded clock s half main clock periods
  * (`stepPs`) later than code 0, swept over every global delay tap: its points
  * sit at s * stepPs + taps * tapPs. The segments cover a UI, each overlapping
  * the next and the last overlapping the first a UI on. The eye repeats every
  * UI, so positions are taken modulo the UI.
  *
  * Changing the code's low bit can slip the quadrature clock a main clock
  * period: whole UI at /2, which moves nothing, but half a UI at /4. The sweep
  * visits the even codes, then the odd (`phase_sweep_code`), so the odd
  * segments move together, by none or half a UI (`slip` 0 or 1 main clock
  * period), and their overlaps with the even ones say which.
  */
case class StitchedSweep(r: BringupRate) {
  require(r.div != 0, "undivided, the global delay line alone spans a UI")
  val codes: Int = 2 << r.div
  val stepPs: Double = r.coarseStepPs
  val mainPs: Double = 2 * stepPs
  val linePs: Double = 63 * BringupRate.tapPs

  /** The fewest segments that cover a UI with at least 16 ps (10 taps) to spare
    * where the last meets the first.
    */
  val segments: Int =
    Iterator.from(2).find(m => (m - 1) * stepPs + linePs >= r.uiPs + 16.0).get
  def code(s: Int): Int = (codes - s) % codes
  def segment(c: Int): Int = (codes - c) % codes

  /** The odd segments' placements the overlaps can tell apart: as computed and
    * a main clock period on at /4; at /2 the two are the same.
    */
  val slips: Int = if (r.div == 2) 2 else 1
  def fold(x: Double): Double = x - math.floor(x / r.uiPs) * r.uiPs
  def dist(a: Double, b: Double): Double = {
    val d = fold(a - b)
    math.min(d, r.uiPs - d)
  }
  def posPs(s: Int, t: Int, slip: Int): Double =
    fold(
      s * stepPs + t * BringupRate.tapPs + (if (s % 2 == 1) slip * mainPs
                                            else 0.0)
    )
}

/** The double-sided timing bathtub, per lane and per direction, as bring-up
  * software measures it with PhyTest: random jitter on both channels; pass 1
  * runs `pass1Packets` packets at every global delay tap (undivided rates,
  * where the line spans more than a UI) and finds each direction's widest clean
  * window; pass 2 runs `pass2Packets` more at the taps around each of its
  * walls; pass 3 runs `centrePackets` at the window's middle, for the
  * zero-error bound. Every run prints its counts (`rx_report_errors`), which
  * [[Bathtub]] reads back from the log: the off-chip half of the measurement.
  *
  * A wall's attribution: each lane's errors are the least of its three framings
  * (nominal, a UI early, a UI late), since the RX frames each run once on
  * valid, which the sweep moves with the data, and near a wall valid can frame
  * a run a UI off. A run that never starts (valid unseen) scores no packets and
  * is left out.
  */
class BathtubTestDriver(
    r: BringupRate,
    j: BathtubJitter,
    pass1Packets: Int = 64,
    pass2Packets: Int = 1024,
    centrePackets: Int = 4096
) extends TwoDieTestDriver {
  require(r.div == 0, "the bathtub sweeps the global delay line alone")
  override def desiredName: String = s"Bathtub_${r.name}"
  override def refHalfPeriodPs: Double = 5.0e5 / r.refMhz
  override def digitalBypassHalfPeriodPs: Double = 400.0
  override def timeoutCycles: Int = BathtubTestDriver.timeoutCycles

  setStimulus(
    desiredName,
    s"""
begin : bathtub
  localparam int NT = 64;
  // Wall points per side in pass 2: from 4 taps outside the window's edge to
  // 3 inside it.
  localparam int NW = 8;
  bit clean_a[NT], clean_b[NT];
  int start_a, len_a, start_b, len_b;
  int wa[2 * NW], wb[2 * NW];

  $$display("== bathtub at ${r.name}: UI %0.2f ps, jitter %0.2f ps rms on the data lanes, %0.2f on the forwarded clock (%0.2f relative)",
            ${r.uiPs}, ${j.dataPs}, ${j.clkPs}, ${j.relPs});
  data_sampling_hold = 1'b1;
  fork
    begin dieA.setup_ucie(); dieA.seed_lfsrs(); end
    begin dieB.setup_ucie(); dieB.seed_lfsrs(); end
  join
  fork
    dieA.bm_set_rate(${r.src}, ${r.div});
    dieB.bm_set_rate(${r.src}, ${r.div});
  join
  fork
    dieA.set_tx_phase(0);
    dieB.set_tx_phase(0);
  join
  TwoDieSimTop.harness.channelAtoB.data_rj_ps = ${j.dataPs};
  TwoDieSimTop.harness.channelAtoB.clk_rj_ps = ${j.clkPs};
  TwoDieSimTop.harness.channelBtoA.data_rj_ps = ${j.dataPs};
  TwoDieSimTop.harness.channelBtoA.clk_rj_ps = ${j.clkPs};

  // Pass 1: every tap. Tags: 100000 + tap for runs scored at B (A's phase),
  // 200000 + tap at A (B's phase); pass 2 adds 10000, pass 3 20000.
  for (int t = 0; t < NT; t++) begin
    point(t, t, ${pass1Packets}, 0);
    fork
      dieB.bm_min_clean(${pass1Packets}, clean_b[t]);
      dieA.bm_min_clean(${pass1Packets}, clean_a[t]);
    join
  end
  // The widest eye with both its walls inside the line: at least NW taps
  // between each end of the window and the end of the line.
  interior_run(clean_b, start_b, len_b);
  interior_run(clean_a, start_a, len_a);
  $$display("  clean windows: A->B taps %0d..%0d, B->A taps %0d..%0d", start_b, start_b + len_b - 1, start_a, start_a + len_a - 1);
  if (len_b == 0 || len_a == 0)
    $$fatal(1, "a direction has no clean window with both walls inside the global delay line's range");

  // Pass 2: the walls.
  for (int k = 0; k < NW; k++) begin
    wb[k] = start_b - 4 + k;
    wb[NW + k] = start_b + len_b - 4 + k;
    wa[k] = start_a - 4 + k;
    wa[NW + k] = start_a + len_a - 4 + k;
  end
  for (int k = 0; k < 2 * NW; k++)
    if (wa[k] >= 0 && wa[k] < NT && wb[k] >= 0 && wb[k] < NT)
      point(wb[k], wa[k], ${pass2Packets}, 10000);

  // Pass 3: the middle of each window, long.
  point(start_b + len_b / 2, start_a + len_a / 2, ${centrePackets}, 20000);
end
""",
    dieItems = BringupMeasurementDriver.dieItems,
    topItems = BringupMeasurementDriver.widestRun + s"""
// The widest run of clean taps that starts and ends at least 8 taps inside
// the 64-tap line, so both of its walls can be swept.
task automatic interior_run(input bit clean[64], output int start, output int len);
  start = 0;
  len = 0;
  for (int s = 8; s < 56; s++) begin
    int k;
    if (!clean[s] || clean[s - 1]) continue;
    k = s;
    while (k < 64 && clean[k]) k++;
    if (k <= 56 && k - s > len) begin
      start = s;
      len = k - s;
    end
  end
endtask

// One point: A's TX at global delay `ta` (scored at B), B's at `tb` (scored
// at A), `n` packets each way, the counts printed.
task automatic point(input int ta, input int tb, input int n, input int pass);
  fork
    dieA.set_global_delay(ta);
    dieB.set_global_delay(tb);
  join
  fork
    dieA.rx_arm_lfsr(n);
    dieB.rx_arm_lfsr(n);
  join
  fork
    dieA.tx_send_lfsr(n);
    dieB.tx_send_lfsr(n);
  join
  fork
    dieA.rx_wait_packets(n);
    dieB.rx_wait_packets(n);
  join
  fork
    dieB.rx_report_errors(100000 + pass + ta);
    dieA.rx_report_errors(200000 + pass + tb);
  join
endtask
"""
  )
}

/** The bathtub at a divided rate, where the global delay line spans less than a
  * UI, so the axis is stitched from coarse phase segments ([[StitchedSweep]])
  * with the channel's jitter on, as bring-up software measures it. Each
  * segment, in `phase_sweep_code` order (even codes, then odd), gets pass 1,
  * `pass1Packets` at every tap, then pass 2 in the same visit, `pass2Packets`
  * more at every tap within 4 of an error, so the code's low bit changes once
  * in the whole sweep. The odd segments' placement comes next, from the
  * overlaps, then the centre: among the odd codes (the codes set last, so no
  * further slip), the point farthest from every error, where pass 3 runs
  * `centrePackets`. Tags: 100000 (scored at B, A's phase) or 200000 (at A),
  * plus 10000 per pass, 100 x code, and taps. [[Bathtub]] reads the counts.
  */
class StitchedBathtubTestDriver(
    r: BringupRate,
    j: BathtubJitter,
    pass1Packets: Int = 64,
    pass2Packets: Int = 1024,
    centrePackets: Int = StitchedBathtubTestDriver.centrePackets
) extends TwoDieTestDriver {
  private val g = StitchedSweep(r)
  override def desiredName: String = s"Bathtub_${r.name}"
  override def refHalfPeriodPs: Double = 5.0e5 / r.refMhz
  override def digitalBypassHalfPeriodPs: Double = 400.0
  override def timeoutCycles: Int = StitchedBathtubTestDriver.timeoutCycles

  setStimulus(
    desiredName,
    s"""
begin : bathtub
  int c, s, na, nb, ca, ta, cb, tb;
  int la[64], lb[64];
  longint eab, eba;
  real ya, yb, da, db;

  $$display("== stitched bathtub at ${r.name}: UI %0.2f ps, coarse step %0.2f ps, global delay line %0.1f ps; %0d segments; jitter %0.2f ps rms on the data lanes, %0.2f on the forwarded clock (%0.2f relative)",
            ${r.uiPs}, ${g.stepPs}, ${g.linePs}, ST_NS, ${j.dataPs}, ${j.clkPs}, ${j.relPs});
  data_sampling_hold = 1'b1;
  fork
    begin dieA.setup_ucie(); dieA.seed_lfsrs(); end
    begin dieB.setup_ucie(); dieB.seed_lfsrs(); end
  join
  fork
    dieA.bm_set_rate(${r.src}, ${r.div});
    dieB.bm_set_rate(${r.src}, ${r.div});
  join
  TwoDieSimTop.harness.channelAtoB.data_rj_ps = ${j.dataPs};
  TwoDieSimTop.harness.channelAtoB.clk_rj_ps = ${j.clkPs};
  TwoDieSimTop.harness.channelBtoA.data_rj_ps = ${j.dataPs};
  TwoDieSimTop.harness.channelBtoA.clk_rj_ps = ${j.clkPs};

  for (int v = 0; v < ST_NS; v++) begin
    c = dieA.phase_sweep_code(v, ST_NS, ${r.div});
    s = (ST_NC - c) % ST_NC;
    // Pass 1: every tap
    for (int t = 0; t < 64; t++) begin
      st_point(c, t, c, t, ${pass1Packets}, 0, 1'b1, 1'b1, eab, eba);
      st_e1[0][s][t] = eab;
      st_e1[1][s][t] = eba;
    end
    // Pass 2, before the code changes: the taps near an error, each way
    st_near(0, s, la, na);
    st_near(1, s, lb, nb);
    $$display("  code %0d (segment %0d, %0.1f ps on): %0d taps near errors A->B, %0d B->A",
              c, s, s * ST_STEP, na, nb);
    for (int k = 0; k < na || k < nb; k++) begin
      st_point(c, k < na ? la[k] : 0, c, k < nb ? lb[k] : 0, ${pass2Packets}, 10000,
               k < na, k < nb, eab, eba);
      if (k < na) st_e2[0][s][la[k]] += eab;
      if (k < nb) st_e2[1][s][lb[k]] += eba;
    end
  end

  st_stitch(0, "A->B", "AtoB");
  st_stitch(1, "B->A", "BtoA");
  st_centre(0, ca, ta, ya, da);
  st_centre(1, cb, tb, yb, db);
  $$display("  centre: A->B code %0d taps %0d at %0.1f ps, %0.1f ps from the nearest error; B->A code %0d taps %0d at %0.1f ps, %0.1f ps",
            ca, ta, ya, da, cb, tb, yb, db);
  $$display("centre_decision AtoB %0d %0d", ca, ta);
  $$display("centre_decision BtoA %0d %0d", cb, tb);

  // Pass 3: the centre, long
  st_point(ca, ta, cb, tb, ${centrePackets}, 20000, 1'b1, 1'b1, eab, eba);
end
""",
    dieItems = BringupMeasurementDriver.dieItems,
    topItems = s"""
// The stitched axis (StitchedSweep): segment s is coarse code
// (ST_NC - s) mod ST_NC, s coarse steps of lag on from code 0.
localparam int ST_NS = ${g.segments};
localparam int ST_NC = ${g.codes};
localparam real ST_STEP = ${g.stepPs};
localparam real ST_TAP = ${BringupRate.tapPs};
localparam real ST_UI = ${r.uiPs};
// The odd segments' placements the overlaps tell apart: 2 at /4, 1 at /2.
localparam int ST_SLIPS = ${g.slips};

// Per direction (0 A->B, scored at B; 1 B->A, at A), segment and tap: the
// errors over the data lanes and valid, each lane the least of its framings,
// in pass 1 and in pass 2.
int st_e1[2][ST_NS][64];
int st_e2[2][ST_NS][64] = '{default: 0};
// The odd segments' offset found, in main clock periods, and whether the
// overlaps told it.
int st_slip[2];
bit st_known[2];

function automatic real st_fold(input real x);
  return x - $$floor(x / ST_UI) * ST_UI;
endfunction

function automatic real st_dist(input real a, input real b);
  real d;
  d = st_fold(a - b);
  return d > ST_UI / 2.0 ? ST_UI - d : d;
endfunction

// A point's position modulo the UI, the odd segments moved `slip` main clock
// periods.
function automatic real st_pos(input int s, input int t, input int slip);
  return st_fold(s * ST_STEP + t * ST_TAP + (s % 2) * slip * 2.0 * ST_STEP);
endfunction

// One point: A's forwarded clock at (ca, ta), scored at B, and B's at (cb,
// tb), scored at A, `n` packets each way; each scoring die that `rep` says
// prints its counts and returns its error total.
task automatic st_point(input int ca, input int ta, input int cb, input int tb,
                        input int n, input int pass, input bit rep_ab, input bit rep_ba,
                        output longint eab, output longint eba);
  eab = 0;
  eba = 0;
  fork
    dieA.set_tx_phase_and_delay(ca, ta);
    dieB.set_tx_phase_and_delay(cb, tb);
  join
  fork
    dieA.rx_arm_lfsr(n);
    dieB.rx_arm_lfsr(n);
  join
  fork
    dieA.tx_send_lfsr(n);
    dieB.tx_send_lfsr(n);
  join
  fork
    dieA.rx_wait_run(n);
    dieB.rx_wait_run(n);
  join
  fork
    if (rep_ab) begin
      dieB.rx_report_errors(100000 + pass + 100 * ca + ta);
      dieB.bm_min_errors(n, eab);
    end
    if (rep_ba) begin
      dieA.rx_report_errors(200000 + pass + 100 * cb + tb);
      dieA.bm_min_errors(n, eba);
    end
  join
endtask

// The taps of segment `s` within 4 of an error in pass 1, direction `d`.
task automatic st_near(input int d, input int s, output int list[64], output int n);
  n = 0;
  for (int t = 0; t < 64; t++) begin
    bit near;
    near = 0;
    for (int u = t - 4; u <= t + 4; u++)
      if (u >= 0 && u < 64 && st_e1[d][s][u] > 0) near = 1;
    if (near) begin
      list[n] = t;
      n++;
    end
  end
endtask

// The odd segments' placement, direction `d`: every even point paired with
// the odd point within half a tap of it, the odd segments as computed and a
// main clock period on (half a UI at /4). Placed right, a pair reads alike;
// placed wrong, a transition one sees falls where the other reads clean.
// `apart` is the pairs' count differences over their sum.
task automatic st_stitch(input int d, input string dir, input string key);
  longint dif[2], sum[2];
  real apart[2];
  int best;
  string verdict;
  for (int k = 0; k < ST_SLIPS; k++) begin
    dif[k] = 0;
    sum[k] = 0;
    for (int a = 0; a < ST_NS; a += 2)
      for (int b = 1; b < ST_NS; b += 2)
        for (int ta = 0; ta < 64; ta++)
          for (int tb = 0; tb < 64; tb++)
            if (st_dist(st_pos(a, ta, k), st_pos(b, tb, k)) < ST_TAP / 2.0) begin
              dif[k] += st_e1[d][a][ta] > st_e1[d][b][tb] ? st_e1[d][a][ta] - st_e1[d][b][tb]
                                                          : st_e1[d][b][tb] - st_e1[d][a][ta];
              sum[k] += st_e1[d][a][ta] + st_e1[d][b][tb];
            end
    apart[k] = sum[k] > 0 ? real'(dif[k]) / sum[k] : 1.0;
  end
  best = ST_SLIPS > 1 && apart[1] < apart[0] ? 1 : 0;
  st_slip[d] = best;
  // Told: errors in the overlaps, the pairs alike placed this way, and
  // (at /4) apart placed the other.
  st_known[d] = sum[best] >= 32 && apart[best] < 0.5 &&
                (ST_SLIPS == 1 || apart[1 - best] > 0.5);
  if (!st_known[d]) verdict = "no transition in an overlap: both placements kept";
  else if (ST_SLIPS == 1) verdict = "a main clock period is whole UI here";
  else if (best == 1) verdict = "the odd codes slipped half a UI: placed a main clock period on";
  else verdict = "placed as computed";
  if (ST_SLIPS == 1)
    $$display("  stitch %s: overlaps of even and odd codes as computed: %0d errors, %0.0f %% apart: %s",
              dir, sum[0], 100.0 * apart[0], verdict);
  else
    $$display("  stitch %s: overlaps of even and odd codes as computed: %0d errors, %0.0f %% apart; odd codes a main clock period on: %0d, %0.0f %% apart: %s",
              dir, sum[0], 100.0 * apart[0], sum[1], 100.0 * apart[1], verdict);
  $$display("stitch_decision %s %0d %0d", key, best, st_known[d]);
endtask

// The centre, direction `d`: among the odd segments' points, the one farthest
// from every point with an error, under the placement found (under both, if
// the overlaps did not tell).
task automatic st_centre(input int d, output int c, output int t, output real y,
                         output real best);
  real dmin, dd;
  best = -1.0;
  for (int b = 1; b < ST_NS; b += 2)
    for (int tb = 0; tb < 64; tb++) begin
      dmin = ST_UI;
      for (int k = 0; k < ST_SLIPS; k++) begin
        if (st_known[d] && k != st_slip[d]) continue;
        for (int s = 0; s < ST_NS; s++)
          for (int u = 0; u < 64; u++)
            if (st_e1[d][s][u] > 0 || st_e2[d][s][u] > 0) begin
              dd = st_dist(st_pos(b, tb, k), st_pos(s, u, k));
              if (dd < dmin) dmin = dd;
            end
      end
      if (dmin > best) begin
        best = dmin;
        c = (ST_NC - b) % ST_NC;
        t = tb;
        y = st_pos(b, tb, st_slip[d]);
      end
    end
  if (best >= ST_UI / 2.0) $$fatal(1, "no transition found: every point is clean");
endtask
"""
  )
}

object StitchedBathtubTestDriver {
  val timeoutCycles: Int = 8000000
  val centrePackets: Int = 4096
}

/** The track lane with today's hardware: the partner sends a clock on track
  * (`txTrackClk`), which it launches like a data lane, and this die counts its
  * ones and the ones on even UIs. Sweeping the partner's forwarded clock phase,
  * the counts alone (no framing, no pattern) must find the same eye the data
  * lanes do: where both sampling edges sit inside track's UIs the ones fall on
  * one edge, and where an edge crosses a transition they split or move to the
  * other edge. 16 GT/s, A to B, every global delay tap.
  */
class TrackEdgeTestDriver(r: BringupRate, packets: Int = 32)
    extends TwoDieTestDriver {
  require(r.div == 0)
  override def desiredName: String = s"TrackEdge_${r.name}"
  override def refHalfPeriodPs: Double = 5.0e5 / r.refMhz
  override def digitalBypassHalfPeriodPs: Double = 400.0
  override def timeoutCycles: Int = BathtubTestDriver.timeoutCycles

  setStimulus(
    desiredName,
    s"""
begin : track_edge
  localparam int NT = 64;
  bit clean[NT], split[NT], even_side[NT];
  longint ones, zeros, even;
  int ds, dl, ts, tl, flips;
  real dc, tc;
  string row_d, row_t;

  data_sampling_hold = 1'b1;
  fork
    begin dieA.setup_ucie(); dieA.seed_lfsrs(); end
    begin dieB.setup_ucie(); dieB.seed_lfsrs(); end
  join
  fork
    dieA.bm_set_rate(${r.src}, ${r.div});
    dieB.bm_set_rate(${r.src}, ${r.div});
  join
  dieA.set_tx_phase(0);
  `WRITE_UCIE(dieA.regDrv, `TX_TRACK_WORD, `DEFAULT_TRACK);
  `WRITE_UCIE(dieA.regDrv, `TX_TRACK_CLK, 64'h1);
  for (int t = 0; t < NT; t++) begin
    dieA.set_global_delay(t);
    dieB.rx_arm_lfsr($packets);
    `WRITE_UCIE(dieB.regDrv, `TRACK_CNT_RST, 64'h1);
    dieA.tx_send_lfsr($packets);
    dieB.rx_wait_packets($packets);
    dieB.bm_min_clean($packets, clean[t]);
    dieB.bm_track(ones, zeros, even);
    dieB.report_track(t);
    // Split: a sixteenth or more of the ones on the minority edge
    split[t] = ones == 0 || (even < ones - even ? even : ones - even) * 16 > ones;
    even_side[t] = even * 2 > ones;
  end
  row_d = "";
  row_t = "";
  for (int t = 0; t < NT; t++) begin
    row_d = {row_d, clean[t] ? "#" : "."};
    row_t = {row_t, split[t] ? "x" : (even_side[t] ? "e" : "o")};
  end
  $$display("  data lanes clean (#):          %s", row_d);
  $$display("  track: ones on even/odd, split: %s", row_t);
  bm_widest_run(clean, NT, 0, ds, dl);
  // Track's window: the widest run of unsplit taps with the ones on one edge
  ts = 0;
  tl = 0;
  for (int s = 0; s < NT; s++) begin
    int len;
    len = 0;
    while (s + len < NT && !split[s + len] && even_side[s + len] == even_side[s]) len++;
    if (len > tl) begin
      tl = len;
      ts = s;
    end
  end
  dc = ds + (dl - 1) / 2.0;
  tc = ts + (tl - 1) / 2.0;
  $$display("  data window taps %0d..%0d (centre %0.1f), track window taps %0d..%0d (centre %0.1f)",
            ds, ds + dl - 1, dc, ts, ts + tl - 1, tc);
  if (dl == 0 || tl == 0) $$fatal(1, "no window");
  if (tc - dc > 2.0 || dc - tc > 2.0) $$fatal(1, "track's window is not centred on the data lanes'");
  if (tl - dl > 3 || dl - tl > 3) $$fatal(1, "track's window is not as wide as the data lanes'");
end
""",
    dieItems = BringupMeasurementDriver.dieItems,
    topItems = BringupMeasurementDriver.widestRun
  )
}

/** Duty cycle and its split between the two dies, as bring-up software can
  * measure it with today's hardware: the partner sends a clock on track
  * (`txTrackClk`, one UI high, one low), and this die counts its ones and the
  * ones its rising-edge sampler takes. Sweeping the partner's forwarded clock
  * (every global delay tap; at 16 GT/s the line spans 0.8 of the clock's
  * period, and undivided the coarse phase doesn't move it), each sampler reads
  * ones in a window as wide as track's high UI, so:
  *
  *   - with `g1` the gap from the rising-edge sampler's window to the
  *     falling-edge one's and `g2` the gap back, in increasing delay and
  *     negative where they overlap, track's high UI takes 1/2 - (g1 + g2) / 2T
  *     of the clock period T (the TX's duty cycle), and the receiver samples on
  *     its falling edge 1/2 + (g2 - g1) / 2T of a period after its rising one
  *     (its duty cycle);
  *   - inverting the forwarded clock flips the part of the receiver's error the
  *     forwarded clock brings and keeps the part the RX tiles add.
  *
  * No framing and no pattern check is involved, so the method holds near the
  * eye's edges, where valid misframes a run.
  *
  * The bench injects `txErrPct` into die A's data, valid and track TX tiles'
  * correctors, `clkErrPct` into its forwarded clock lanes', and `rxErrPct` into
  * die B's data, valid and track RX tiles' (`dcc.v` with `DCC_SHAPE`, where the
  * corrector's output takes its duty cycle): three different errors, so the
  * check tells them apart, each by sign as well as size. It sweeps with the
  * errors in, again with the forwarded clock inverted, and again after
  * calibrating die A's TX correctors, then die B's RX ones. In that order: an
  * RX corrector takes the forwarded clock as it arrives, so calibrated first it
  * locks in the clock lanes' error and over-corrects once die A fixes them.
  * Every point prints `duty <tag> <coarse> <tap> <ones> <zeros> <even> <data
  * clean>`; [[DutyCycle]] reads them back.
  */
class DutyCycleTestDriver(
    r: BringupRate,
    txErrPct: Double,
    clkErrPct: Double,
    rxErrPct: Double,
    packets: Int = 16
) extends TwoDieTestDriver {
  require(r.div == 0)
  override def desiredName: String = s"DutyCycle_${r.name}"
  override def refHalfPeriodPs: Double = 5.0e5 / r.refMhz
  override def digitalBypassHalfPeriodPs: Double = 400.0
  override def timeoutCycles: Int = BathtubTestDriver.timeoutCycles

  private val numLanes = UcieTLParams().numLanes
  private def dcc(die: String, tile: String) =
    s"TwoDieSimTop.harness.die${die}_ucieTL.phy.$tile.verilogBlackBox.u_dcc"
  // The TX tiles: data, valid and track; then both forwarded clock lanes
  private val txTiles =
    (0 until numLanes + 2).map(l => dcc("A", Phy.laneName("tx", l, numLanes)))
  private val clkTiles =
    (numLanes + 2 until numLanes + 4).map(l =>
      dcc("A", Phy.laneName("tx", l, numLanes))
    )
  // The RX tiles that sample: data, valid and track (the P clock lane's
  // corrector is on its own deserializer, not on the clock it taps)
  private val rxTiles =
    (0 until Phy.numRxDataLanes(numLanes)).map(l =>
      dcc("B", Phy.laneName("rx", l, numLanes))
    )

  setStimulus(
    desiredName,
    s"""
begin : duty
  data_sampling_hold = 1'b1;
  fork
    begin dieA.setup_ucie(); dieA.seed_lfsrs(); end
    begin dieB.setup_ucie(); dieB.seed_lfsrs(); end
  join
  fork
    dieA.bm_set_rate(${r.src}, ${r.div});
    dieB.bm_set_rate(${r.src}, ${r.div});
  join
  `WRITE_UCIE(dieA.regDrv, `TX_TRACK_WORD, `DEFAULT_TRACK);
  `WRITE_UCIE(dieA.regDrv, `TX_TRACK_CLK, 64'h1);
${txTiles.map(t => s"  $t.duty_err = $txErrPct;").mkString("\n")}
${clkTiles.map(t => s"  $t.duty_err = $clkErrPct;").mkString("\n")}
${rxTiles.map(t => s"  $t.duty_err = $rxErrPct;").mkString("\n")}
  $$display("== duty at ${r.name}: %0.2f%% injected into die A's data TX tiles, %0.2f%% into its clock lanes, %0.2f%% into die B's RX tiles", $txErrPct, $clkErrPct, $rxErrPct);
  sweep("injected");
  invert_fwd_clk(1);
  sweep("inverted");
  invert_fwd_clk(0);
  calibrate();
  sweep("calibrated");
end
""",
    dieItems = BringupMeasurementDriver.dieItems,
    topItems = s"""
// Die A's forwarded clock over every global delay tap, a short LFSR run A to
// B at each, with die B's track counts.
task automatic sweep(input string tag);
  longint ones, zeros, even;
  bit clean;
  dieA.set_tx_phase(0);
  for (int t = 0; t < 64; t++) begin
    dieA.set_global_delay(t);
    dieB.rx_arm_lfsr($packets);
    `WRITE_UCIE(dieB.regDrv, `TRACK_CNT_RST, 64'h1);
    dieA.tx_send_lfsr($packets);
    dieB.rx_wait_packets($packets);
    dieB.bm_min_clean($packets, clean);
    dieB.bm_track(ones, zeros, even);
    $$display("duty %s 0 %0d %0d %0d %0d %0d", tag, t, ones, zeros, even, clean);
  end
endtask

// Die A's forwarded clock inverted (or back), with die B's RX clock gated
// while it changes (bring-up guide 1.5).
task automatic invert_fwd_clk(input bit on);
  dieB.set_rx_clk_en(0);
  `WRITE_UCIE(dieA.regDrv, `TX_CLK_P, on ? `DEFAULT_CLK_N : `DEFAULT_CLK_P);
  `WRITE_UCIE(dieA.regDrv, `TX_CLK_N, on ? `DEFAULT_CLK_P : `DEFAULT_CLK_N);
  dieB.set_rx_clk_en(1);
endtask

// Calibrates die A's TX correctors (every PHY TX lane, the forwarded clock
// lanes' included), then die B's RX ones (data, valid, track and the P clock
// lane): each lane's controller from mode 0 to mode 1 (calibrate, then hold),
// waiting until none is calibrating. The band and target written are their
// reset values, 2 (the 8 GHz band, this test's) and mid-scale, so only the
// mode changes with the clocks running. Prints the codes the track lanes hold.
task automatic calibrate();
  reg [63:0] v;
  bit busy;
  for (int l = 0; l < ${numLanes + 4}; l++)
    `WRITE_UCIE(dieA.regDrv, `TX_DCC + l * `TX_DCC_WIDTH,
                (`DCC_MODE_HOLD << `DCC_CTL_MODE_LSB) | (64'd2 << `DCC_CTL_BAND_LSB) |
                (`DCC_RDAC_MID << `DCC_CTL_RDAC_CODE_IN_LSB));
  do begin
    #1000000;
    busy = 0;
    for (int l = 0; l < ${numLanes + 4}; l++) begin
      `READ_UCIE(dieA.regDrv, `TX_DCC_STATUS + l * `TX_DCC_STATUS_WIDTH, v);
      if (v[`DCC_STATUS_CALIBRATING_LSB]) busy = 1;
    end
  end while (busy);
  for (int l = 0; l < ${numLanes + 3}; l++)
    `WRITE_UCIE(dieB.regDrv, `RX_DCC + l * `RX_DCC_WIDTH,
                (`DCC_MODE_HOLD << `DCC_CTL_MODE_LSB) | (64'd2 << `DCC_CTL_BAND_LSB) |
                (`DCC_RDAC_MID << `DCC_CTL_RDAC_CODE_IN_LSB));
  do begin
    #1000000;
    busy = 0;
    for (int l = 0; l < ${numLanes + 3}; l++) begin
      `READ_UCIE(dieB.regDrv, `RX_DCC_STATUS + l * `RX_DCC_STATUS_WIDTH, v);
      if (v[`DCC_STATUS_CALIBRATING_LSB]) busy = 1;
    end
  end while (busy);
  `READ_UCIE(dieA.regDrv, `TX_DCC_STATUS + ${numLanes + 1} * `TX_DCC_STATUS_WIDTH, v);
  $$display("  calibrated: die A TX track status %h", v);
  `READ_UCIE(dieB.regDrv, `RX_DCC_STATUS + ${numLanes + 1} * `RX_DCC_STATUS_WIDTH, v);
  $$display("  calibrated: die B RX track status %h", v);
endtask
"""
  )
}

/** The off-chip half of the duty measurement: reads `DutyCycleTestDriver`'s
  * sweep lines and finds the two gaps between the samplers' windows.
  */
object DutyCycle {
  case class Point(
      tag: String,
      coarse: Int,
      tap: Int,
      ones: Long,
      zeros: Long,
      even: Long,
      clean: Boolean
  ) {
    def half: Double = (ones + zeros) / 2.0
    // Fraction of each sampler's samples that read one
    def rise: Double = even / half
    def fall: Double = (ones - even) / half
  }

  def parse(log: os.Path): Seq[Point] = {
    val re = """duty (\S+) (\d+) (\d+) (\d+) (\d+) (\d+) ([01])""".r.unanchored
    os.read.lines(log).collect { case re(tag, c, t, o, z, e, k) =>
      Point(tag, c.toInt, t.toInt, o.toLong, z.toLong, e.toLong, k == "1")
    }
  }

  /** One sampler's edges in one coarse sweep, in ps of forwarded clock delay,
    * rising (true) or falling: with hysteresis, from the last point under 0.1
    * to the first over 0.9 (or back), placed where the area under `f` puts its
    * half-way point. The sampler's aperture makes `f` wobble about one half at
    * a transition, so plain crossings would find several.
    */
  def crossings(
      pts: Seq[Point],
      f: Point => Double,
      r: BringupRate
  ): Seq[(Double, Boolean)] =
    pts.groupBy(_.coarse).toSeq.flatMap { case (c, ps) =>
      val s = ps.sortBy(_.tap).toIndexedSeq
      var state: Option[Boolean] = None
      var last = 0
      val out = Seq.newBuilder[(Double, Boolean)]
      for (i <- s.indices) {
        val v = f(s(i))
        val now =
          if (v > 0.9) Some(true) else if (v < 0.1) Some(false) else None
        now.foreach { high =>
          if (state.exists(_ != high)) {
            val pos = s(last).tap + (last + 1 to i).map { k =>
              val m = (f(s(k - 1)) + f(s(k))) / 2
              (if (high) 1 - m else m) * (s(k).tap - s(k - 1).tap)
            }.sum
            out += ((r.delayPs(c, 0) + pos * BringupRate.tapPs, high))
          }
          state = now
          last = i
        }
      }
      out.result()
    }

  /** The signed gaps, ps: g1 from the rising-edge sampler's window ending to
    * the falling-edge one's starting, g2 the other way round; each averaged
    * over every place a sweep sees it.
    */
  def gaps(pts: Seq[Point], r: BringupRate): (Double, Double) = {
    val rise = crossings(pts, _.rise, r)
    val fall = crossings(pts, _.fall, r)
    val period = 2 * r.uiPs
    def near(x: Double, ys: Seq[Double]): Option[Double] =
      ys.map(_ - x)
        .filter(d => math.abs(d) < period / 4)
        .sortBy(math.abs)
        .headOption
    val g1 =
      rise.filter(!_._2).flatMap(x => near(x._1, fall.filter(_._2).map(_._1)))
    val g2 =
      fall.filter(!_._2).flatMap(x => near(x._1, rise.filter(_._2).map(_._1)))
    require(g1.nonEmpty && g2.nonEmpty, "a sweep did not see both gaps")
    (g1.sum / g1.length, g2.sum / g2.length)
  }

  /** The widest run of taps where every data lane read clean, coarse phase 0.
    */
  def dataWindow(pts: Seq[Point]): Int = {
    val c = pts.filter(_.coarse == 0).sortBy(_.tap).map(_.clean)
    c.foldLeft((0, 0)) { case ((best, run), k) =>
      val n = if (k) run + 1 else 0
      (math.max(best, n), n)
    }._1
  }
}

/** The misstart and slip screen (bring-up guide, step 8) between two dies, A to
  * B at 16 GT/s, against the faults it is for. Each screen runs an LFSR
  * normally and once auto-seeded, and sorts every data lane with the generated
  * `screen_class`; the testbench stands in for the lab host that sequences the
  * two dies.
  *
  *   - After bring-up every lane screens clean.
  *   - A misstart: one of die A's TX tiles has its `RESET` pulsed through the
  *     raw override while the clock runs, so its divider restarts out of step
  *     with the rest. The fault must show (that lane half wrong) before
  *     anything else is checked. The screen must flag that lane alone, as
  *     slipped or misstarted, clean auto-seeded; `reset_dividers` on both dies,
  *     with the link's clocks stopped, must clear it.
  *   - A flaky valid lane: glitches shorter than a UI on die B's valid while it
  *     is idle and the RX waits for a run. Each covers one of the valid
  *     sampler's samples with margin, so it reads as one set UI. (One nearer a
  *     sample resolves either way on silicon and is x in the model, and an x
  *     start bit stops the RX here: no packets.) At the reset
  *     `rxValidStartThreshold` (1, the first set bit) the RX starts on a
  *     glitch, before die A sends, so both runs score idle words and every lane
  *     must screen broken. At 4, the valid waveform's first run, every lane
  *     must screen clean. The glitches stop while A sends: one on that first
  *     run, or on the UI before it, would still frame the run wrong.
  *   - A dead valid lane: die B's received valid held low. No run frames (no
  *     packet arrives); software moves the framing waveform onto a data lane
  *     (`txValidLaneSel`, `rxValidLaneSel`), and every other data lane screens
  *     clean.
  */
class MisstartTestDriver(
    r: BringupRate,
    faultLane: Int = 5,
    validOnLane: Int = 15,
    packets: Int = 64,
    // The misstart on die B's RX tile for the lane instead of die A's TX tile:
    // its divider restarted out of step with the RX divided clock that takes
    // its words.
    rxTile: Boolean = false
) extends TwoDieTestDriver {
  require(r.div == 0)
  override def desiredName: String =
    s"Misstart_${r.name}${if (rxTile) "_rx_tile" else ""}"
  private val faultDie = if (rxTile) "dieB" else "dieA"
  private val faultSide = if (rxTile) "B's RX" else "A's TX"
  private val faultReg =
    if (rxTile) "PHY_RST_RAW_RX_TILE" else "PHY_RST_RAW_TX_TILE"
  override def refHalfPeriodPs: Double = 5.0e5 / r.refMhz
  override def digitalBypassHalfPeriodPs: Double = 400.0
  override def timeoutCycles: Int = BathtubTestDriver.timeoutCycles
  private val numLanes = UcieTLParams().numLanes
  private val rxValid = "TwoDieSimTop.harness.channelAtoB.rxValid"
  private val faultValid = "TwoDieSimTop.harness.channelAtoB.faultValid"
  // Die B's valid sampler clock: each edge takes one UI.
  private val validClk =
    s"TwoDieSimTop.harness.dieB_ucieTL.phy.${DataSampleCheck.validTile}.clk"
  // A glitch: shorter than a UI, and on the pad from `sampleFloorPs` and a
  // picosecond before a sample to as long after it. It is forced at the
  // channel's input `glitchLeadPs` after a sampler clock edge, so it reaches
  // the pad centred on the sample a clock period later.
  private val glitchPs = 2 * (sampleFloorPs + 1.0)
  private val glitchLeadPs =
    2 * r.uiPs - BringupMeasurementDriver.channelDelayPs - glitchPs / 2
  require(glitchPs < r.uiPs && r.uiPs - glitchPs / 2 >= sampleFloorPs)
  require(glitchLeadPs >= 0.0)

  setStimulus(
    desiredName,
    s"""
begin : misstart
  localparam int NT = 16;
  bit clean[NT];
  int start, len, bad, lane, cls, tries;
  bit present;

  data_sampling_hold = 1'b1;
  fork
    begin dieA.setup_ucie(); dieA.seed_lfsrs(); end
    begin dieB.setup_ucie(); dieB.seed_lfsrs(); end
  join
  fork
    dieA.bm_set_rate(${r.src}, ${r.div});
    dieB.bm_set_rate(${r.src}, ${r.div});
  join
  // A's forwarded clock centred in the A to B eye: every 4th tap
  dieA.set_tx_phase(0);
  for (int k = 0; k < NT; k++) begin
    dieA.set_global_delay(4 * k);
    dieB.rx_arm_lfsr($packets);
    dieA.tx_send_lfsr($packets);
    dieB.rx_wait_packets($packets);
    dieB.bm_min_clean($packets, clean[k]);
  end
  bm_widest_run(clean, NT, 0, start, len);
  if (len < 3) $$fatal(1, "no clean window to centre in");
  dieA.set_global_delay(4 * (start + len / 2));
  $$display("  centred at tap %0d (clean taps %0d..%0d)", 4 * (start + len / 2), 4 * start, 4 * (start + len - 1));

  // 1. Baseline
  screen("baseline", -1, bad, lane, cls);
  if (bad != 0) $$fatal(1, "%0d lanes fail the screen after bring-up", bad);

  // 2. A misstart on die $faultSide lane $faultLane
  present = 0;
  for (tries = 0; tries < 4 && !present; tries++) pulse_tile_reset($faultLane, present);
  if (!present) $$fatal(1, "pulsing $faultSide lane $faultLane's tile reset never put it out of step: no fault to screen for");
  $$display("  misstart present after %0d pulses", tries);
  screen("misstart", -1, bad, lane, cls);
  if (bad != 1 || lane != $faultLane || (cls != `SCREEN_SLIPPED && cls != `SCREEN_MISSTART))
    $$fatal(1, "the screen flagged %0d lanes (last lane %0d, class %0d), not lane $faultLane alone as slipped or misstarted", bad, lane, cls);
  realign();
  screen("after reset_dividers", -1, bad, lane, cls);
  if (bad != 0) $$fatal(1, "%0d lanes still fail the screen after reset_dividers", bad);

  // 3. A flaky valid lane: sub-UI glitches on idle valid while B waits for a
  // run (`glitch_idle`, set in `run`). Through the channel's valid fault, so
  // each glitch ends with valid as sent. 25 UI apart (a glitch spans the edge
  // after the one that times it), so they visit every UI of a word on both
  // samplers. The sampling check, on again, holds them clear of every sample
  // but the one each covers.
  data_sampling_hold = 1'b0;
  glitching = 1;
  fork : glitches
    forever begin
      repeat (24) @($validClk);
      if (glitch_idle) begin
        #($glitchLeadPs);
        force $faultValid = 1'b1;
        #($glitchPs);
        release $faultValid;
      end
    end
  join_none
  screen("glitching valid, threshold 1", -1, bad, lane, cls);
  if (bad != $numLanes || cls != `SCREEN_BROKEN)
    $$fatal(1, "with glitches on idle valid at a start threshold of 1, %0d lanes (last class %0d) fail the screen, not every lane as broken", bad, cls);
  `WRITE_UCIE(dieB.regDrv, `RX_VALID_START_THRESHOLD, 64'd4);
  screen("glitching valid, threshold 4", -1, bad, lane, cls);
  glitching = 0;
  disable glitches;
  release $faultValid;
  data_sampling_hold = 1'b1;
  if (bad != 0) $$fatal(1, "%0d lanes fail the screen with sub-UI glitches on idle valid at a start threshold of 4", bad);

  // 4. A dead valid lane, then the framing waveform moved onto data lane $validOnLane
  force $rxValid = 1'b0;
  screen("dead valid", -1, bad, lane, cls);
  if (bad != -1) $$fatal(1, "runs framed with valid held low");
  `WRITE_UCIE(dieA.regDrv, `TX_VALID_LANE_SEL, $validOnLane);
  `WRITE_UCIE(dieB.regDrv, `RX_VALID_LANE_SEL, $validOnLane);
  screen("valid on lane $validOnLane", $validOnLane, bad, lane, cls);
  if (bad != 0) $$fatal(1, "%0d lanes fail the screen with valid moved onto lane $validOnLane", bad);
  release $rxValid;
  `WRITE_UCIE(dieA.regDrv, `TX_VALID_LANE_SEL, `DEFAULT_VALID_LANE_SEL);
  `WRITE_UCIE(dieB.regDrv, `RX_VALID_LANE_SEL, `DEFAULT_VALID_LANE_SEL);
  $$display("TEST PASSED");
end
""",
    dieItems = BringupMeasurementDriver.dieItems,
    topItems = BringupMeasurementDriver.widestRun + s"""
// Whether valid glitches (step 3), and whether now, while B waits for a run.
bit glitching = 0, glitch_idle = 0;

// One LFSR run A to B, auto-seeded at B or not; returns B's packet count with
// its counters paused (`unpause` after reading them).
task automatic run(input bit auto, output [63:0] pk);
  `WRITE_UCIE(dieB.regDrv, `RX_AUTO_SEED, auto);
  glitch_idle = glitching;
  dieB.rx_arm_lfsr($packets);
  // Idle valid glitches for a while longer before A sends.
  if (glitching) repeat (1024) @(posedge digitalClock);
  glitch_idle = 0;
  dieA.tx_send_lfsr($packets);
  dieB.rx_wait_packets($packets);
  `WRITE_UCIE(dieB.regDrv, `RX_PAUSE_COUNTERS, 64'h1);
  `READ_UCIE(dieB.regDrv, `RX_PACKETS_RECEIVED, pk);
endtask

// `reset_dividers` on both dies, with A's TX clock and B's RX clock stopped
// (bring-up guide 2.5): every divider on the link restarts in step.
task automatic realign();
  dieA.set_clk_en(0);
  dieB.set_rx_clk_en(0);
  dieA.reset_dividers();
  dieB.reset_dividers();
  dieB.set_rx_clk_en(1);
  dieA.set_clk_en(1);
endtask

task automatic unpause();
  `WRITE_UCIE(dieB.regDrv, `RX_PAUSE_COUNTERS, 64'h0);
  `WRITE_UCIE(dieB.regDrv, `RX_AUTO_SEED, 64'h0);
endtask

// The screen at B: a normal run, then an auto-seeded one, each data lane but
// `skip` sorted by `screen_class`. `bad` counts the lanes not clean (the last
// in `lane`, `cls`), or is -1 if a run scored fewer than its packets.
task automatic screen(input string tag, input int skip, output int bad, output int lane, output int cls);
  reg [63:0] pk, nom[$numLanes], ear[$numLanes], lat[$numLanes], au[$numLanes];
  bad = 0;
  lane = -1;
  cls = -1;
  run(0, pk);
  for (int l = 0; l < $numLanes; l++) begin
    `READ_UCIE(dieB.regDrv, `RX_BIT_ERRORS + l * `RX_BIT_ERRORS_WIDTH, nom[l]);
    `READ_UCIE(dieB.regDrv, `RX_BIT_ERRORS_EARLY + l * `RX_BIT_ERRORS_EARLY_WIDTH, ear[l]);
    `READ_UCIE(dieB.regDrv, `RX_BIT_ERRORS_LATE + l * `RX_BIT_ERRORS_LATE_WIDTH, lat[l]);
  end
  unpause();
  if (pk < $packets) begin
    $$display("  screen %s: %0d of $packets packets, no framing", tag, pk);
    bad = -1;
    return;
  end
  run(1, pk);
  for (int l = 0; l < $numLanes; l++)
    `READ_UCIE(dieB.regDrv, `RX_BIT_ERRORS + l * `RX_BIT_ERRORS_WIDTH, au[l]);
  unpause();
  if (pk < $packets) begin
    $$display("  screen %s: auto-seeded, %0d of $packets packets, no framing", tag, pk);
    bad = -1;
    return;
  end
  for (int l = 0; l < $numLanes; l++) begin
    int c;
    if (l == skip) continue;
    c = dieB.screen_class($packets, nom[l], ear[l], lat[l], au[l]);
    $$display("  screen %s: lane %0d nominal %0d early %0d late %0d auto-seeded %0d: class %0d", tag, l, nom[l], ear[l], lat[l], au[l], c);
    if (c != `SCREEN_CLEAN) begin
      bad++;
      lane = l;
      cls = c;
    end
  end
endtask

// Pulses die A's TX lane `l` tile reset through the raw override with the
// clock running, then checks the lane: present if a normal run reads it a
// quarter or more wrong.
task automatic pulse_tile_reset(input int l, output bit present);
  reg [63:0] pk, e;
  // The raw resets released, as the decoded ones are after bring-up
  `WRITE_UCIE($faultDie.regDrv, `PHY_RST_RAW_TX_TILE, 64'h0);
  `WRITE_UCIE($faultDie.regDrv, `PHY_RST_RAW_RX_TILE, 64'h0);
  `WRITE_UCIE($faultDie.regDrv, `PHY_RST_RAW_DIVIDER, 64'h0);
  `WRITE_UCIE($faultDie.regDrv, `PHY_RST_RAW_RX_CLK_GATE, 64'h0);
  `WRITE_UCIE($faultDie.regDrv, `RST_RAW_SEL, 64'h1);
  `WRITE_UCIE($faultDie.regDrv, `$faultReg, 64'h1 << l);
  `WRITE_UCIE($faultDie.regDrv, `$faultReg, 64'h0);
  `WRITE_UCIE($faultDie.regDrv, `RST_RAW_SEL, 64'h0);
  run(0, pk);
  `READ_UCIE(dieB.regDrv, `RX_BIT_ERRORS + l * `RX_BIT_ERRORS_WIDTH, e);
  unpause();
  present = pk >= $packets && e * 4 >= $packets * 32;
  $$display("  pulsed $faultSide lane %0d's tile reset: %0d packets, %0d nominal errors on it", l, pk, e);
endtask
"""
  )
}

/** Valid skewed against the data lanes, A to B at 16 GT/s: what the RX's three
  * framing counters do when valid is late (a slow valid path, or valid sampled
  * in the wrong UI) or early. The RX starts recording on valid, so a valid a UI
  * late frames the run a UI late: the nominal count reads about half the bits
  * wrong, and the early count (each lane scored a UI earlier) reads the data
  * clean but for at most one error at the run's edge, where the shifted window
  * reaches a bit the TX never sent as part of the run (the end for early, the
  * start for late; about half the lanes each run). A valid a UI early leaves
  * the late count clean likewise. Measurements score each lane on the least of
  * the three, so they survive valid a UI off either way; two UI off, nothing
  * does.
  *
  * The bench delays the data bumps by two UI and the valid bump by two UI plus
  * a skew, swept from -2 to +2 UI in eighths, with the forwarded clock centred
  * on the data first. Every point prints `vskew` with how many data lanes read
  * clean in each framing. Then the same with software's whole-UI delays, which
  * work on silicon: die A's `txUiDelay` on valid (valid a UI late), then on
  * every data lane (valid a UI early).
  */
class ValidSkewTestDriver(r: BringupRate, packets: Int = 32)
    extends TwoDieTestDriver {
  require(r.div == 0)
  override def desiredName: String = s"ValidSkew_${r.name}"
  override def refHalfPeriodPs: Double = 5.0e5 / r.refMhz
  override def digitalBypassHalfPeriodPs: Double = 400.0
  override def timeoutCycles: Int = BathtubTestDriver.timeoutCycles
  private val numLanes = UcieTLParams().numLanes
  private val ch = "TwoDieSimTop.harness.channelAtoB"
  private val base = 2 * r.uiPs
  private val eighth = r.uiPs / 8

  setStimulus(
    desiredName,
    s"""
begin : vskew
  localparam int NT = 16;
  localparam int NK = 33;
  bit clean[NT];
  int start, len;
  int cn[NK], ce[NK], cl[NK], ca[NK];
  int n, e, l, a;
  reg [63:0] pk;

  data_sampling_hold = 1'b1;
  fork
    begin dieA.setup_ucie(); dieA.seed_lfsrs(); end
    begin dieB.setup_ucie(); dieB.seed_lfsrs(); end
  join
  fork
    dieA.bm_set_rate(${r.src}, ${r.div});
    dieB.bm_set_rate(${r.src}, ${r.div});
  join
  $ch.data_extra_ps = $base;
  $ch.valid_extra_ps = $base;
  // A's forwarded clock centred in the A to B eye: every 4th tap
  dieA.set_tx_phase(0);
  for (int k = 0; k < NT; k++) begin
    dieA.set_global_delay(4 * k);
    dieB.rx_arm_lfsr($packets);
    dieA.tx_send_lfsr($packets);
    dieB.rx_wait_packets($packets);
    dieB.bm_min_clean($packets, clean[k]);
  end
  bm_widest_run(clean, NT, 0, start, len);
  if (len < 3) $$fatal(1, "no clean window to centre in");
  dieA.set_global_delay(4 * (start + len / 2));
  $$display("  centred at tap %0d (clean taps %0d..%0d)", 4 * (start + len / 2), 4 * start, 4 * (start + len - 1));

  // Valid from 2 UI early to 2 UI late, in eighths
  for (int k = 0; k < NK; k++) begin
    $ch.valid_extra_ps = $base + (k - 16) * $eighth;
    score(cn[k], ce[k], cl[k], ca[k], pk);
    $$display("vskew %0d/8 UI: %0d packets; data lanes clean nominal %0d, early %0d, late %0d, in some framing %0d of $numLanes",
              k - 16, pk, cn[k], ce[k], cl[k], ca[k]);
  end
  $ch.valid_extra_ps = $base;
  if (cn[16] != $numLanes) $$fatal(1, "with valid on time only %0d lanes read clean nominally", cn[16]);
  if (ce[24] != $numLanes || cn[24] != 0)
    $$fatal(1, "valid a UI late: %0d lanes clean early, %0d nominally; want all early, none nominally", ce[24], cn[24]);
  if (cl[8] != $numLanes || cn[8] != 0)
    $$fatal(1, "valid a UI early: %0d lanes clean late, %0d nominally; want all late, none nominally", cl[8], cn[8]);
  for (int k = 8; k <= 24; k++)
    if (ca[k] != $numLanes)
      $$fatal(1, "valid %0d/8 UI off: only %0d lanes clean in some framing", k - 16, ca[k]);
  if (ca[0] != 0 || ca[32] != 0)
    $$fatal(1, "valid two UI off: %0d / %0d lanes still clean in some framing", ca[0], ca[32]);

  // The same with software's whole-UI delays
  `WRITE_UCIE(dieA.regDrv, `TX_UI_DELAY + `VALID_LANE * `TX_UI_DELAY_WIDTH, 64'd1);
  score(n, e, l, a, pk);
  $$display("  txUiDelay 1 on valid: data lanes clean nominal %0d, early %0d, late %0d", n, e, l);
  if (e != $numLanes || n != 0) $$fatal(1, "txUiDelay on valid: want every lane clean early and none nominally");
  `WRITE_UCIE(dieA.regDrv, `TX_UI_DELAY + `VALID_LANE * `TX_UI_DELAY_WIDTH, 64'd0);
  for (int i = 0; i < $numLanes; i++)
    `WRITE_UCIE(dieA.regDrv, `TX_UI_DELAY + i * `TX_UI_DELAY_WIDTH, 64'd1);
  score(n, e, l, a, pk);
  $$display("  txUiDelay 1 on every data lane: data lanes clean nominal %0d, early %0d, late %0d", n, e, l);
  if (l != $numLanes || n != 0) $$fatal(1, "txUiDelay on the data lanes: want every lane clean late and none nominally");
  for (int i = 0; i < $numLanes; i++)
    `WRITE_UCIE(dieA.regDrv, `TX_UI_DELAY + i * `TX_UI_DELAY_WIDTH, 64'd0);
  $$display("TEST PASSED");
end
""",
    dieItems = BringupMeasurementDriver.dieItems,
    topItems = BringupMeasurementDriver.widestRun + s"""
// One LFSR run A to B; how many data lanes read clean nominally, early (at
// most one error), late (likewise), and in at least one of the three (none
// if the run fell short).
task automatic score(output int nn, output int ne, output int nl, output int na, output [63:0] pk);
  reg [63:0] e0, e1, e2;
  nn = 0;
  ne = 0;
  nl = 0;
  na = 0;
  dieB.rx_arm_lfsr($packets);
  dieA.tx_send_lfsr($packets);
  dieB.rx_wait_packets($packets);
  `WRITE_UCIE(dieB.regDrv, `RX_PAUSE_COUNTERS, 64'h1);
  `READ_UCIE(dieB.regDrv, `RX_PACKETS_RECEIVED, pk);
  for (int i = 0; i < $numLanes; i++) begin
    `READ_UCIE(dieB.regDrv, `RX_BIT_ERRORS + i * `RX_BIT_ERRORS_WIDTH, e0);
    `READ_UCIE(dieB.regDrv, `RX_BIT_ERRORS_EARLY + i * `RX_BIT_ERRORS_EARLY_WIDTH, e1);
    `READ_UCIE(dieB.regDrv, `RX_BIT_ERRORS_LATE + i * `RX_BIT_ERRORS_LATE_WIDTH, e2);
    // A shifted framing compares one bit a UI past the run, which the TX
    // didn't send as part of it: at most one error there
    if (e0 == 0) nn++;
    if (e1 <= 1) ne++;
    if (e2 <= 1) nl++;
    if (e0 == 0 || e1 <= 1 || e2 <= 1) na++;
  end
  `WRITE_UCIE(dieB.regDrv, `RX_PAUSE_COUNTERS, 64'h0);
  if (pk < $packets) begin
    nn = 0;
    ne = 0;
    nl = 0;
    na = 0;
  end
endtask
"""
  )
}

/** Track keeping the data lanes centred through a slow drift of the forwarded
  * clock's path against the data's (the clock arriving earlier, as a clock tree
  * speeding up would make it), with today's hardware: software on the receiving
  * die compares the track lane, sampled a few RX delay taps earlier than the
  * data lanes, with how it read at calibration, and when the probe shows the
  * edge coming moves every lane's RX `Dctrl` later. The RX delay lines change
  * live, without stopping a clock.
  *
  * A to B at `r`, centred first; the bench then moves the P clock bump's delay
  * from `driftPs` down to 0 in `steps` steps, with a burst of LFSR at each.
  * Without tracking the bursts must see errors (the drift outruns the margin),
  * with it none.
  */
class TrackDriftTestDriver(
    r: BringupRate,
    driftPs: Double = 16.0,
    steps: Int = 32,
    burst: Int = 128,
    probeTaps: Int = 10,
    jitterPs: Double = 0.5
) extends TwoDieTestDriver {
  require(r.div == 0)
  override def desiredName: String = s"TrackDrift_${r.name}"
  override def refHalfPeriodPs: Double = 5.0e5 / r.refMhz
  override def digitalBypassHalfPeriodPs: Double = 400.0
  override def timeoutCycles: Int = BathtubTestDriver.timeoutCycles

  setStimulus(
    desiredName,
    s"""
begin : track_drift
  localparam int NT = 64;
  bit clean[NT];
  int ds, dl, centre;
  longint errs_off, errs_on, e;

  data_sampling_hold = 1'b1;
  fork
    begin dieA.setup_ucie(); dieA.seed_lfsrs(); end
    begin dieB.setup_ucie(); dieB.seed_lfsrs(); end
  join
  fork
    dieA.bm_set_rate(${r.src}, ${r.div});
    dieB.bm_set_rate(${r.src}, ${r.div});
  join
  dieA.set_tx_phase(0);
  TwoDieSimTop.harness.channelAtoB.data_rj_ps = $jitterPs;
  TwoDieSimTop.harness.channelAtoB.clk_rj_ps = $jitterPs;
  // The drift's start: the clock path ${driftPs} ps slower than it ends.
  TwoDieSimTop.harness.channelAtoB.clk_extra_ps = $driftPs;
  // B's data lanes at the probe's offset, track at 0, so the probe samples
  // ${probeTaps} taps earlier and every lane can move later.
  dieB.bm_set_rx_lanes($probeTaps, 0);

  // Centre A's phase on the data lanes, as bring-up does.
  for (int t = 0; t < NT; t += 2) begin
    dieA.set_global_delay(t);
    dieB.rx_arm_lfsr(16);
    dieA.tx_send_lfsr(16);
    dieB.rx_wait_packets(16);
    dieB.bm_min_clean(16, clean[t]);
    clean[t + 1] = clean[t];
  end
  bm_widest_run(clean, NT, 0, ds, dl);
  if (dl == 0) $$fatal(1, "no clean window");
  centre = ds + dl / 2;
  $$display("  A->B clean window taps %0d..%0d; centred at %0d", ds, ds + dl - 1, centre);
  dieA.set_global_delay(centre);
  `WRITE_UCIE(dieA.regDrv, `TX_TRACK_WORD, `DEFAULT_TRACK);
  `WRITE_UCIE(dieA.regDrv, `TX_TRACK_CLK, 64'h1);

  drift(0, errs_off);
  $$display("  without tracking: %0d bit errors over the drift", errs_off);
  if (errs_off == 0) $$fatal(1, "the drift never reached an edge: it shows nothing");

  TwoDieSimTop.harness.channelAtoB.clk_extra_ps = $driftPs;
  dieB.bm_set_rx_lanes($probeTaps, 0);
  drift(1, errs_on);
  $$display("  with tracking: %0d bit errors over the drift", errs_on);
  if (errs_on != 0) $$fatal(1, "tracking did not keep the lanes clean");
end
""",
    dieItems = BringupMeasurementDriver.dieItems,
    topItems = BringupMeasurementDriver.widestRun + s"""
// The drift, a burst per step, scored at B (data lanes and valid, least of the
// framings). With `track`, B's software checks the probe after each burst:
// with the ones on track's calibration edge reduced by an eighth or more, the
// probe's samples are reaching a transition, so the data lanes' are within
// the probe's offset of it, and every lane moves 2 taps later.
task automatic drift(input bit track, output longint total);
  longint ones, zeros, even, ref_even, ref_ones, e;
  int dctrl;
  bit ref_side;
  total = 0;
  dctrl = $probeTaps;
  // Calibration: the probe's reading at the centred phase
  burst_once(e);
  dieB.bm_track(ref_ones, zeros, ref_even);
  ref_side = ref_even * 2 > ref_ones;
  $$display("  drift %s tracking: calibration ones %0d, on even UIs %0d", track ? "with" : "without", ref_ones, ref_even);
  for (int k = 1; k <= $steps; k++) begin
    TwoDieSimTop.harness.channelAtoB.clk_extra_ps = $driftPs * ($steps - k) / $steps;
    burst_once(e);
    total += e;
    dieB.bm_track(ones, zeros, even);
    if (track && ((ref_side ? even : ones - even) * 8 < ones * 7) && dctrl + 2 <= 31) begin
      dctrl += 2;
      dieB.bm_set_rx_lanes(dctrl, dctrl - $probeTaps);
    end
    $$display("  step %0d: clock path +%0.2f ps, %0d errors, track ones %0d (even %0d), data Dctrl %0d",
              k, TwoDieSimTop.harness.channelAtoB.clk_extra_ps, e, ones, even, dctrl);
  end
endtask

// One burst A to B; its bit errors over the data lanes and valid, each the
// least of its three framings.
task automatic burst_once(output longint e);
  dieB.rx_arm_lfsr($burst);
  `WRITE_UCIE(dieB.regDrv, `TRACK_CNT_RST, 64'h1);
  dieA.tx_send_lfsr($burst);
  dieB.rx_wait_packets($burst);
  dieB.bm_min_errors($burst, e);
endtask
"""
  )
}

/** The two-dimensional eye, phase by receiver threshold, as bring-up software
  * measures it: the global delay line across the UI (16 GT/s off the bypass
  * pin, the line spanning 1.6 UI) against every lane's `VREF` across its code
  * range, a short LFSR run at each point, scored per lane on the least of its
  * three framings. Needs the analog models: the behavioral RX tile ignores
  * `VREF`; `models/eye` slices against it, behind a driver with finite slew, so
  * the eye has a height as well as a width. One die, looped back.
  *
  * Prints one `eye2d <tap> <code> <errors> <packets>` line per point (the
  * figure's data) and the map, and checks that the eye is bounded on all four
  * sides within the knobs' ranges: no clean point at the lowest or highest
  * code, and a closed column on each side of the eye, the widest run of columns
  * with a clean point (the line spans more than a UI, so the edges of the
  * neighbouring eyes can show at its ends). It also checks the `VREF` software
  * leaves: `setup_ucie` terminates every lane, so it must leave
  * `rxVrefTerminated`, and in the tallest column that code must read clean,
  * inside the clean codes, within a grid step of their middle.
  *
  * A higher code is a lower threshold. The codes step down the ladder from its
  * top code, which slices just under VSS, and skip the one at the default,
  * which is the middle of the terminated swing: the models' driver runs from
  * its own lower supply, as the tile's does, with the tile's drive. The models
  * have no noise, so with the threshold at the swing's middle rising and
  * falling edges cross it together: a sample on an edge reads the neighbouring
  * bit every time, which the framing check accepts, and that row never closes.
  * Rows a few codes off it close only within a tap or two of the edge. On the
  * bench, noise closes them; sweep through the middle there. The default `VREF`
  * is measured by a run of its own. The eye is about 100 codes tall, so the
  * grid steps 32 codes, which leaves a clean row a step either side of the
  * middle.
  *
  * Every lane the grid does not sweep keeps what `setup_ucie` left, the P clock
  * lane included. Its `VREF` shapes the received clock: off the middle of the
  * clock's swing its duty cycle skews, the two samplers in each lane sample
  * unevenly spaced, and the eye narrows. A grid every 12 taps missed the closed
  * columns on the early side, so the taps are every 4.
  *
  * The forwarded clock runs only while a point's run does: gated while the
  * `VREF` codes go in and the counters come out. On the bench it can stay on;
  * here it saves most of the time, because the clock toggling through the
  * analog models is most of the simulator's work. Gating once a column instead
  * gives the same grid, point for point.
  */
class Eye2DTestDriver(
    tapStep: Int = 4,
    codeStep: Int = 32,
    packets: Int = 8
) extends SVTestDriver {
  override def timeoutCycles: Int = Eye2DTestDriver.timeoutCycles
  private val taps = (0 until 64 by tapStep)
  private val mid = Codegen.rxVrefTerminated.toInt
  private val codes = (Codegen.trainVrefTop to 0 by -codeStep)
    .filter(c => (c - mid).abs > codeStep / 2)
    .sorted
  setStimulus(
    "Eye2DTestDriver",
    s"""
begin : eye2d
  localparam int NT = ${taps.length};
  localparam int NC = ${codes.length};
  int taps[NT] = ${taps.mkString("'{", ", ", "}")};
  int codes[NC] = ${codes.mkString("'{", ", ", "}")};
  bit open_pt[NC][NT];
  int height[NT];
  int best_t, best_h, lo, hi, c_lo, c_hi;
  int run_s, run_l, s, d, db;
  longint e, pk;
  reg [63:0] v;
  string row;

  setup_ucie();
  seed_lfsrs();
  // Terminated by setup_ucie, so VREF moved with it
  for (int l = 0; l < `TRAIN_DATA_LANES; l++) begin
    `READ_UCIE(regDrv, `RXCTL + l * `RXCTL_WIDTH + `RXCTL_VREF_OFS, v);
    if (v != `RX_VREF_TERMINATED)
      $$fatal(1, "lane %0d: VREF %0d after setup_ucie, not %0d", l, v, `RX_VREF_TERMINATED);
  end
  set_main_clk(3, 0);
  set_tx_phase(0);
  set_clk_en(0);
  for (int ti = 0; ti < NT; ti++) begin
    set_global_delay(taps[ti]);
    for (int ci = 0; ci < NC; ci++) begin
      for (int l = 0; l < `TRAIN_DATA_LANES; l++) set_rx_vref(l, codes[ci]);
      set_clk_en(1);
      run_lfsr($packets);
      set_clk_en(0);
      min_errors(e, pk);
      open_pt[ci][ti] = e == 0 && pk >= $packets;
      $$display("eye2d %0d %0d %0d %0d", taps[ti], codes[ci], e, pk);
    end
  end
  for (int ci = NC - 1; ci >= 0; ci--) begin
    row = "";
    for (int ti = 0; ti < NT; ti++) row = {row, open_pt[ci][ti] ? "#" : "."};
    $$display("  VREF %3d: %s", codes[ci], row);
  end
  for (int ti = 0; ti < NT; ti++) begin
    height[ti] = 0;
    for (int ci = 0; ci < NC; ci++) if (open_pt[ci][ti]) height[ti]++;
  end
  for (int ti = 0; ti < NT; ti++)
    if (open_pt[0][ti] || open_pt[NC - 1][ti])
      $$fatal(1, "the eye is open at an extreme VREF code: the code range does not reach above and below it");
  // The eye: the widest run of columns with a clean point. The line spans more
  // than a UI, so the edges of the neighbouring eyes can show at its ends.
  run_s = 0;
  run_l = 0;
  s = 0;
  for (int ti = 0; ti <= NT; ti++) begin
    if (ti < NT && height[ti] > 0) begin
      if (ti == 0 || height[ti - 1] == 0) s = ti;
    end else if (ti > 0 && height[ti - 1] > 0 && ti - s > run_l) begin
      run_s = s;
      run_l = ti - s;
    end
  end
  if (run_l == 0) $$fatal(1, "no point of the sweep is open");
  // Closed columns either side of it, inside the sweep
  lo = run_s - 1;
  hi = run_s + run_l;
  if (lo < 0 || hi >= NT)
    $$fatal(1, "the eye, taps %0d to %0d, stays open to an end of the phase sweep",
            taps[run_s], taps[run_s + run_l - 1]);
  // Its tallest column, the one nearest its middle if several tie
  best_t = run_s;
  best_h = 0;
  for (int ti = run_s; ti < run_s + run_l; ti++) begin
    d = 2 * ti - (2 * run_s + run_l - 1);
    if (d < 0) d = -d;
    db = 2 * best_t - (2 * run_s + run_l - 1);
    if (db < 0) db = -db;
    if (height[ti] > best_h || (height[ti] == best_h && d < db)) begin
      best_h = height[ti];
      best_t = ti;
    end
  end
  if (best_h == NC) $$fatal(1, "the eye is open at every VREF code at tap %0d", taps[best_t]);
  $$display("  the eye: taps %0d to %0d, closed at taps %0d and %0d; tallest column at tap %0d, %0d of %0d codes open",
            taps[run_s], taps[run_s + run_l - 1], taps[lo], taps[hi], taps[best_t], best_h, NC);
  // The default VREF in that column: the clean grid codes around it, and a
  // run at the default itself
  c_lo = -1;
  for (int ci = 0; ci < NC; ci++) if (codes[ci] <= `RX_VREF_TERMINATED) c_lo = ci;
  c_hi = c_lo;
  if (c_lo < 0 || !open_pt[c_lo][best_t])
    $$fatal(1, "no clean code at or below the default VREF %0d at tap %0d", `RX_VREF_TERMINATED, taps[best_t]);
  while (c_lo > 0 && open_pt[c_lo - 1][best_t]) c_lo--;
  while (c_hi < NC - 1 && open_pt[c_hi + 1][best_t]) c_hi++;
  if (codes[c_hi] <= `RX_VREF_TERMINATED)
    $$fatal(1, "no clean code above the default VREF %0d at tap %0d", `RX_VREF_TERMINATED, taps[best_t]);
  set_global_delay(taps[best_t]);
  for (int l = 0; l < `TRAIN_DATA_LANES; l++) set_rx_vref(l, `RX_VREF_TERMINATED);
  set_clk_en(1);
  run_lfsr($packets);
  set_clk_en(0);
  min_errors(e, pk);
  $$display("eye2d %0d %0d %0d %0d", taps[best_t], `RX_VREF_TERMINATED, e, pk);
  $$display("  default VREF %0d at tap %0d: %0d errors; clean from code %0d to %0d there, middle %0d",
            `RX_VREF_TERMINATED, taps[best_t], e, codes[c_lo], codes[c_hi], (codes[c_lo] + codes[c_hi]) / 2);
  if (e != 0 || pk < $packets)
    $$fatal(1, "the default VREF reads %0d errors in %0d packets at the eye's tallest column", e, pk);
  if (2 * `RX_VREF_TERMINATED > codes[c_lo] + codes[c_hi] + 2 * $codeStep ||
      2 * `RX_VREF_TERMINATED + 2 * $codeStep < codes[c_lo] + codes[c_hi])
    $$fatal(1, "the default VREF is more than a grid step from the clean codes' middle");
  $$display("TEST PASSED");
end
""".trim,
    moduleItems = """
// The last run's errors over the data lanes, each the least of its three
// framings, and the packets received.
task automatic min_errors(output longint total, output longint pk);
  reg [63:0] p, e0, e1, e2;
  total = 0;
  `WRITE_UCIE(regDrv, `RX_PAUSE_COUNTERS, 64'h1);
  `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, p);
  pk = p;
  for (int l = 0; l < `TRAIN_DATA_LANES; l++) begin
    `READ_UCIE(regDrv, `RX_BIT_ERRORS + l * `RX_BIT_ERRORS_WIDTH, e0);
    `READ_UCIE(regDrv, `RX_BIT_ERRORS_EARLY + l * `RX_BIT_ERRORS_EARLY_WIDTH, e1);
    `READ_UCIE(regDrv, `RX_BIT_ERRORS_LATE + l * `RX_BIT_ERRORS_LATE_WIDTH, e2);
    if (e1 < e0) e0 = e1;
    if (e2 < e0) e0 = e2;
    total += e0;
  end
  `WRITE_UCIE(regDrv, `RX_PAUSE_COUNTERS, 64'h0);
endtask
"""
  )
}

object Eye2DTestDriver {
  // A point takes about 1.7 us, so the default 200 us runs out on the last one.
  val timeoutCycles: Int = 150000
}

object BathtubTestDriver {
  val timeoutCycles: Int = 4000000
}

/** The off-chip half of the bathtub: reads the counts `rx_report_errors`
  * printed, and fits each wall with the dual-Dirac model.
  *
  * A lane's error ratio at sampling position x near a wall is rho Q(d / sigma),
  * where d is the distance from the wall's mean position, sigma the random
  * jitter seen by the samples, and rho the data's transition density (1/2 for
  * the LFSR: only a transition can be sampled wrong). So q = Qinv(BER / rho) is
  * linear in x, with slope 1 / sigma, and the eye at a target error ratio is
  * the distance between the walls' means less (sigma_left + sigma_right)
  * Qinv(target / rho).
  */
object Bathtub {
  val rho = 0.5
  val serdesRatio = 32

  /** One run's counts on one lane. */
  case class Count(tag: Int, lane: Int, bits: Long, errors: Long)

  /** Every count in the last run's log, from `rx_report` / `rx_lane` lines. */
  def parse(log: os.Path): Seq[Count] = {
    val lines = os.read.lines(log)
    val last =
      lines.lastIndexWhere(_.contains("Elaborating the design hierarchy"))
    val packets = scala.collection.mutable.Map[Int, Long]()
    val out = Seq.newBuilder[Count]
    for (l <- lines.drop(math.max(last, 0))) {
      val w = l.trim.split("\\s+")
      val i = w.indexOf("rx_report")
      if (i >= 0 && w.length >= i + 4) packets(w(i + 1).toInt) = w(i + 2).toLong
      val k = w.indexOf("rx_lane")
      if (k >= 0 && w.length >= k + 6) {
        val tag = w(k + 1).toInt
        val errs = Seq(w(k + 3), w(k + 4), w(k + 5)).map(_.toLong).min
        out += Count(
          tag,
          w(k + 2).toInt,
          packets.getOrElse(tag, 0L) * serdesRatio,
          errs
        )
      }
    }
    out.result()
  }

  /** The standard normal's inverse upper tail: Qinv(p) for 0 < p < 1. */
  def qinv(p: Double): Double = {
    // Acklam's rational approximation of the normal quantile, at 1 - p
    val a =
      Seq(-3.969683028665376e+01, 2.209460984245205e+02, -2.759285104469687e+02,
        1.383577518672690e+02, -3.066479806614716e+01, 2.506628277459239e+00)
    val b = Seq(-5.447609879822406e+01, 1.615858368580409e+02,
      -1.556989798598866e+02, 6.680131188771972e+01, -1.328068155288572e+01)
    val c = Seq(-7.784894002430293e-03, -3.223964580411365e-01,
      -2.400758277161838e+00, -2.549732539343734e+00, 4.374664141464968e+00,
      2.938163982698783e+00)
    val d = Seq(
      7.784695709041462e-03,
      3.224671290700398e-01,
      2.445134137142996e+00,
      3.754408661907416e+00
    )
    def quantile(u: Double): Double =
      if (u < 0.02425) {
        val q = math.sqrt(-2 * math.log(u))
        (((((c(0) * q + c(1)) * q + c(2)) * q + c(3)) * q + c(4)) * q + c(5)) /
          ((((d(0) * q + d(1)) * q + d(2)) * q + d(3)) * q + 1)
      } else if (u > 1 - 0.02425) -quantile(1 - u)
      else {
        val q = u - 0.5
        val r = q * q
        (((((a(0) * r + a(1)) * r + a(2)) * r + a(3)) * r + a(4)) * r + a(
          5
        )) * q /
          (((((b(0) * r + b(1)) * r + b(2)) * r + b(3)) * r + b(4)) * r + 1)
      }
    -quantile(p)
  }

  /** A wall's fit: mean position and sigma, in ps, and the points used. */
  case class Wall(muPs: Double, sigmaPs: Double, points: Int)

  /** Least squares of x on q over the wall's tail (0 < BER, and BER / rho at
    * most `tailMax`, away from the aperture that shapes the wall's middle).
    * `left`: errors fall as x grows.
    */
  def fitWall(
      pts: Seq[(Double, Long, Long)],
      left: Boolean,
      tailMax: Double = 0.25
  ): Option[Wall] = {
    val use = pts
      .filter { case (_, bits, errs) =>
        errs > 0 && bits > 0 && errs.toDouble / bits / rho <= tailMax
      }
      .map { case (x, bits, errs) => (x, qinv(errs.toDouble / bits / rho)) }
    if (use.length < 3) None
    else {
      // x = mu + sign * sigma * q
      val n = use.length.toDouble
      val mq = use.map(_._2).sum / n
      val mx = use.map(_._1).sum / n
      val sqq = use.map { case (_, q) => (q - mq) * (q - mq) }.sum
      val sxq = use.map { case (x, q) => (x - mx) * (q - mq) }.sum
      val slope = sxq / sqq
      Some(Wall(mx - slope * mq, math.abs(slope), use.length))
    }
  }
}

/** The PHY test clock against the packet clock (bring-up guide 1.3), between
  * two dies clocked from the bypass pins alone (no PLL reference, no sideband
  * clock, queues `queueDepth` deep), at 16 GT/s: a 500 MHz packet clock.
  *
  * Both dies' PHY test clocks start at `fastMhz`, a short sweep centres each
  * direction's forwarded clock, and a run each way is clean. Then die A's PHY
  * test generator is turned down to `slowMhz`, under the packet clock, as a lab
  * generator set wrong would leave it, and the same runs go through the
  * generated helpers a lab script uses (`rx_arm_lfsr`, `tx_send_lfsr`,
  * `rx_wait_packets`, `rx_report_errors`):
  *
  *   - A to B: A's TX queue runs dry mid-run, `TxClkGater` sends idle words in
  *     the run, and B scores wrong packets with its own queue fine. Only A's
  *     flags hold the cause: its `txTestFifoUnderflow`, and its
  *     `rxTestFifoOverflow`, since its RX queue takes B's running clock's words
  *     all the same.
  *   - B to A: A's RX queue overflows, which A's `rx_report` line shows.
  *
  * Then A's generator goes back up and a run each way is clean again. The bench
  * checks the faults are there and the flags say so; the Scala side checks what
  * the generated helpers printed on die A.
  */
class SlowPhyTestClockTestDriver(
    val slowMhz: Double = 450.0,
    val fastMhz: Double = 800.0,
    packets: Int = 256
) extends TwoDieTestDriver {
  private val r = BringupRate(3, 0)
  override def desiredName: String = "SlowPhyTestClock"
  override def digitalBypassHalfPeriodPs: Double = 5.0e5 / fastMhz
  override def refClockRunning: Boolean = false
  override def sidebandBypassRunning: Boolean = false
  override def queueDepth: Option[Int] = Some(16)
  override def timeoutCycles: Int = BringupRateTestDriver.timeoutCycles
  require(slowMhz < r.packetMhz && fastMhz > r.packetMhz)

  private val points = r.sweep
  private val np = points.length
  private def arr(xs: Seq[String]): String = xs.mkString("'{", ", ", "}")
  // The sending die's own report, where the generated helpers have one. A
  // tree without it prints no line, which the Scala side catches.
  private val txReport =
    if (codegen.formatFns().contains("task tx_report(")) "dieA.tx_report(31);"
    else ""

  setStimulus(
    desiredName,
    s"""
begin : slow_phy_test_clock
  localparam int NP = $np;
  int pt[NP] = ${arr(points.map(_._2.toString))};
  bit clean_a[NP], clean_b[NP];
  int start_a, len_a, start_b, len_b;
  real meter;
  reg [63:0] ovf_a, ovf_b, unf_a, unf_b;
  longint errs;

  $$display("== PHY test clock against the packet clock: 16 GT/s off the bypass pin (500 MHz packet clock), PHY test clocks ${fastMhz} MHz, then die A's at ${slowMhz} MHz");
  data_sampling_hold = 1'b1;
  fork
    begin dieA.setup_ucie(); dieA.seed_lfsrs(); end
    begin dieB.setup_ucie(); dieB.seed_lfsrs(); end
  join
  fork
    dieA.bm_set_rate(3, 0);
    dieB.bm_set_rate(3, 0);
  join
  for (int p = 0; p < NP; p++) begin
    fork
      dieA.bm_set_phase(0, pt[p]);
      dieB.bm_set_phase(0, pt[p]);
    join
    fork
      dieA.rx_arm_lfsr(16);
      dieB.rx_arm_lfsr(16);
    join
    fork
      dieA.tx_send_lfsr(16);
      dieB.tx_send_lfsr(16);
    join
    fork
      dieA.rx_wait_packets(16);
      dieB.rx_wait_packets(16);
    join
    fork
      dieA.bm_clean(16, clean_a[p]);
      dieB.bm_clean(16, clean_b[p]);
    join
  end
  bm_widest_run(clean_b, NP, 0, start_b, len_b);
  bm_widest_run(clean_a, NP, 0, start_a, len_a);
  if (len_b < 3 || len_a < 3) $$fatal(1, "no clean window to centre in");
  $$display("  centred: A taps %0d, B taps %0d", pt[start_b + len_b / 2], pt[start_a + len_a / 2]);
  fork
    dieA.bm_set_phase(0, pt[start_b + len_b / 2]);
    dieB.bm_set_phase(0, pt[start_a + len_a / 2]);
  join
  data_sampling_hold = 1'b0;

  // Both PHY test clocks above the packet clock: clean both ways.
  both_ways("both PHY test clocks at ${fastMhz} MHz");

  // Die A's generator turned down under the packet clock.
  dig_half_ps_a = ${5.0e5 / slowMhz};
  dieA.bm_meter(`CLK_METER_PHY_TEST, meter);
  $$display("  A PHY test meter: %0.1f MHz, under the 500 MHz packet clock", meter);
  if (meter > 0.99 * ${r.packetMhz}) $$fatal(1, "A's PHY test clock did not slow down");

  // A to B, through the helpers a lab script calls.
  $$display("  slow sender, A to B:");
  dieB.rx_arm_lfsr($packets);
  dieA.tx_send_lfsr($packets);
  dieB.rx_wait_packets($packets);
  dieB.rx_report_errors(31);
  $txReport
  dieB.bm_min_errors($packets, errs);
  `READ_UCIE(dieB.regDrv, `RX_TEST_FIFO_OVERFLOW, ovf_b);
  `READ_UCIE(dieA.regDrv, `TX_TEST_FIFO_UNDERFLOW, unf_a);
  // A's RX queue takes B's running forwarded clock's words too.
  `READ_UCIE(dieA.regDrv, `RX_TEST_FIFO_OVERFLOW, ovf_a);
  $$display("  slow sender: B's run has %0d bit errors on the data lanes and valid, B RX overflow %0d; A TX underflow %0d, A RX overflow %0d", errs, ovf_b, unf_a, ovf_a);
  if (errs == 0) $$fatal(1, "a slow sender's run came out clean: no fault to look for");
  if (unf_a != 1) $$fatal(1, "A's TX underflow flag missed its starved run");
  if (ovf_a != 1) $$fatal(1, "A's RX overflow flag missed the words B's running clock brought");
  if (ovf_b != 0) $$fatal(1, "B's RX overflowed with its own PHY test clock fast");

  // B to A.
  $$display("  slow receiver, B to A:");
  dieA.rx_arm_lfsr($packets);
  dieB.tx_send_lfsr($packets);
  dieA.rx_wait_packets($packets);
  dieA.rx_report_errors(32);
  `READ_UCIE(dieA.regDrv, `RX_TEST_FIFO_OVERFLOW, ovf_a);
  `READ_UCIE(dieB.regDrv, `TX_TEST_FIFO_UNDERFLOW, unf_b);
  $$display("  slow receiver: A RX overflow %0d; B TX underflow %0d", ovf_a, unf_b);
  if (ovf_a != 1) $$fatal(1, "A's RX overflow flag missed its overrun");

  // A's generator back up: clean both ways again.
  dig_half_ps_a = ${5.0e5 / fastMhz};
  dieA.bm_meter(`CLK_METER_PHY_TEST, meter);
  $$display("  A PHY test meter: %0.1f MHz again", meter);
  both_ways("A's PHY test clock back at ${fastMhz} MHz");
end
""",
    dieItems = BringupMeasurementDriver.dieItems,
    topItems = BringupMeasurementDriver.widestRun + s"""
// A finite LFSR run each way at once, both armed first, then each checked
// clean with both FIFO flags clear.
task automatic both_ways(input string what);
  reg [63:0] unf;
  $$display("  %s:", what);
  fork
    begin dieA.reset_fsms(); dieA.rx_arm_lfsr($packets); end
    begin dieB.reset_fsms(); dieB.rx_arm_lfsr($packets); end
  join
  fork
    dieA.tx_send_lfsr($packets);
    dieB.tx_send_lfsr($packets);
  join
  fork
    dieA.bm_expect_clean("B->A", $packets);
    dieB.bm_expect_clean("A->B", $packets);
  join
  `READ_UCIE(dieA.regDrv, `TX_TEST_FIFO_UNDERFLOW, unf);
  if (unf != 0) $$fatal(1, "A's TX ran dry");
  `READ_UCIE(dieB.regDrv, `TX_TEST_FIFO_UNDERFLOW, unf);
  if (unf != 0) $$fatal(1, "B's TX ran dry");
endtask
"""
  )
}

/** Equal nominal rates from two sources (bring-up guide 1.3): die A's PHY test
  * clock at the 16 GT/s packet clock less `ppm`, as two lab generators set to
  * one frequency leave it (a bench that runs both from one timebase never sees
  * this). The two dies otherwise as [[SlowPhyTestClockTestDriver]] has them.
  * After centring with both PHY test clocks at `fastMhz`, die A's goes to the
  * packet rate less `ppm`, and two runs that never stop show how soon each of
  * A's queues goes wrong: A sending, its TX underflow flag (polled every
  * microsecond); A receiving, its RX overflow flag. Each must set within
  * `limitUs`, and its run must then show bit errors. The time is printed: the
  * guide's "under a millisecond at 100 ppm" was an inference.
  */
class NearEqualPhyTestClockTestDriver(
    val ppm: Double = 1000.0,
    val fastMhz: Double = 800.0,
    limitUs: Int = 100
) extends TwoDieTestDriver {
  private val r = BringupRate(3, 0)
  override def desiredName: String = "NearEqualPhyTestClock"
  override def digitalBypassHalfPeriodPs: Double = 5.0e5 / fastMhz
  override def refClockRunning: Boolean = false
  override def sidebandBypassRunning: Boolean = false
  override def queueDepth: Option[Int] = Some(16)
  override def timeoutCycles: Int = BringupRateTestDriver.timeoutCycles

  private val points = r.sweep
  private val np = points.length
  private def arr(xs: Seq[String]): String = xs.mkString("'{", ", ", "}")
  private val nearHalfPs = 5.0e5 / r.packetMhz * (1.0 + ppm * 1.0e-6)

  setStimulus(
    desiredName,
    s"""
begin : near_equal_phy_test_clock
  localparam int NP = $np;
  int pt[NP] = ${arr(points.map(_._2.toString))};
  bit clean_a[NP], clean_b[NP];
  int start_a, len_a, start_b, len_b;
  real meter, t0;
  reg [63:0] flag;
  longint errs;
  int us;

  $$display("== equal nominal rates: 16 GT/s off the bypass pin (500 MHz packet clock), die A's PHY test clock ${ppm} ppm under it");
  data_sampling_hold = 1'b1;
  fork
    begin dieA.setup_ucie(); dieA.seed_lfsrs(); end
    begin dieB.setup_ucie(); dieB.seed_lfsrs(); end
  join
  fork
    dieA.bm_set_rate(3, 0);
    dieB.bm_set_rate(3, 0);
  join
  for (int p = 0; p < NP; p++) begin
    fork
      dieA.bm_set_phase(0, pt[p]);
      dieB.bm_set_phase(0, pt[p]);
    join
    fork
      dieA.rx_arm_lfsr(16);
      dieB.rx_arm_lfsr(16);
    join
    fork
      dieA.tx_send_lfsr(16);
      dieB.tx_send_lfsr(16);
    join
    fork
      dieA.rx_wait_packets(16);
      dieB.rx_wait_packets(16);
    join
    fork
      dieA.bm_clean(16, clean_a[p]);
      dieB.bm_clean(16, clean_b[p]);
    join
  end
  bm_widest_run(clean_b, NP, 0, start_b, len_b);
  bm_widest_run(clean_a, NP, 0, start_a, len_a);
  if (len_b < 3 || len_a < 3) $$fatal(1, "no clean window to centre in");
  fork
    dieA.bm_set_phase(0, pt[start_b + len_b / 2]);
    dieB.bm_set_phase(0, pt[start_a + len_a / 2]);
  join
  data_sampling_hold = 1'b0;

  dig_half_ps_a = $nearHalfPs;
  dieA.bm_meter(`CLK_METER_PHY_TEST, meter);
  $$display("  A PHY test meter: %0.2f MHz; TX and RX divided clocks 500 MHz", meter);

  // A sends without end; B scores.
  // Read while both still run: an infinite RX scores the idle words after a
  // stopped TX as errors.
  dieB.rx_arm_lfsr(0);
  dieA.tx_send_lfsr(0);
  t0 = $$realtime;
  flag = 0;
  #1us;
  dieB.bm_min_errors(0, errs);
  $$display("  A sending: B's run after 1 us, %0d bit errors on the data lanes and valid", errs);
  if (errs != 0) $$fatal(1, "B's run had errors before any queue could drift");
  for (us = 1; us < $limitUs && flag == 0; us++) begin
    #1us;
    `READ_UCIE(dieA.regDrv, `TX_TEST_FIFO_UNDERFLOW, flag);
  end
  $$display("  A sending: A's TX underflow %0d after %0.1f us", flag, ($$realtime - t0) / 1e6);
  #2us;
  dieB.rx_report_errors(51);
  dieB.bm_min_errors(0, errs);
  $$display("  A sending: B's run, %0d bit errors on the data lanes and valid", errs);
  `WRITE_UCIE(dieA.regDrv, `TX_FSM_RST, 64'h1);
  if (flag == 0) $$fatal(1, "A's TX never ran dry at equal nominal rates within $limitUs us");
  if (errs == 0) $$fatal(1, "A's TX ran dry and B scored no error");

  // B sends without end; A scores.
  fork
    dieA.reset_fsms();
    dieB.reset_fsms();
  join
  dieA.rx_arm_lfsr(0);
  dieB.tx_send_lfsr(0);
  t0 = $$realtime;
  flag = 0;
  #1us;
  dieA.bm_min_errors(0, errs);
  $$display("  A receiving: A's run after 1 us, %0d bit errors on the data lanes and valid", errs);
  if (errs != 0) $$fatal(1, "A's run had errors before any queue could drift");
  for (us = 1; us < $limitUs && flag == 0; us++) begin
    #1us;
    `READ_UCIE(dieA.regDrv, `RX_TEST_FIFO_OVERFLOW, flag);
  end
  $$display("  A receiving: A's RX overflow %0d after %0.1f us", flag, ($$realtime - t0) / 1e6);
  #2us;
  dieA.rx_report_errors(52);
  dieA.bm_min_errors(0, errs);
  $$display("  A receiving: A's run, %0d bit errors on the data lanes and valid", errs);
  `WRITE_UCIE(dieB.regDrv, `TX_FSM_RST, 64'h1);
  if (flag == 0) $$fatal(1, "A's RX never overflowed at equal nominal rates within $limitUs us");
  if (errs == 0) $$fatal(1, "A's RX overflowed and scored no error");
end
""",
    dieItems = BringupMeasurementDriver.dieItems,
    topItems = BringupMeasurementDriver.widestRun
  )
}

/** Die B dead: held in chip reset for the whole run, so its TX drivers stay off
  * and every bump it drives is undriven, as an unpowered or broken partner
  * leaves them (a bench cannot leave a die unpowered). Die A alone, clocked
  * from its bypass pins with no PLL reference and no sideband clock, at 4 and
  * 16 GT/s:
  *
  *   - the clock meters: the TX divided clock at the packet rate, the RX one at
  *     0, since no forwarded clock arrives;
  *   - `rx_arm_lfsr` returns and says no words arrive (checked on the Scala
  *     side), rather than hanging, and `rx_report_errors` reads no packets;
  *   - the on-chip loopback lane (bring-up guide step 6): a clean LFSR run;
  *   - the RX moved onto this die's own TX clock (`rxClkFromTxQ`, both clocks
  *     gated across the change): the RX divided clock runs at the packet rate,
  *     so the RX tiles and their clock tree run for single-die work (their
  *     correctors, the PSIJ tracker), and the P clock lane's words read the
  *     dead partner's undriven bump as its termination says: all zeros.
  */
class PartnerDeadTestDriver(packets: Int = 256) extends TwoDieTestDriver {
  override def desiredName: String = "PartnerDead"
  override def digitalBypassHalfPeriodPs: Double = 625.0
  override def refClockRunning: Boolean = false
  override def sidebandBypassRunning: Boolean = false
  override def queueDepth: Option[Int] = Some(16)
  override def timeoutCycles: Int = BringupRateTestDriver.timeoutCycles

  setStimulus(
    desiredName,
    s"""
begin : partner_dead
  real meter;
  reg [63:0] v, pk, e, unf, ovf;

  $$display("== die B dead (held in chip reset), die A alone on its bypass pins");
  resetB = 1'b1;
  // No partner data reaches A's data lanes to sample.
  data_sampling_hold = 1'b1;
  dieA.setup_ucie();
  dieA.seed_lfsrs();
  for (int k = 0; k < 2; k++) begin
    int div;
    real want;
    div = k == 0 ? 2 : 0;
    want = div == 2 ? 125.0 : 500.0;
    dieA.bm_set_rate(3, div);
    dieA.bm_meter(`CLK_METER_TX_DIV, meter);
    $$display("  /%0d: A TX divided meter %0.1f MHz (want %0.1f)", 1 << div, meter, want);
    if (meter < want * 0.98 || meter > want * 1.02) $$fatal(1, "A's TX divided clock is not at the packet rate");
    dieA.bm_meter(`CLK_METER_RX_DIV, meter);
    $$display("  /%0d: A RX divided meter %0.1f MHz (no forwarded clock)", 1 << div, meter);
    if (meter != 0.0) $$fatal(1, "A's RX divided clock runs with its partner dead");

    // The receiving half alone: bounded, and says why.
    dieA.rx_arm_lfsr(16);
    dieA.rx_report_errors(60 + div);

    // The on-chip loopback lane (guide step 6).
    `WRITE_UCIE(dieA.regDrv, `TEST_TARGET, `TEST_TARGET_LOOPBACK);
    dieA.reset_datapath();
    `WRITE_UCIE(dieA.regDrv, `TX_TEST_MODE, `TX_TEST_MODE_LFSR);
    `WRITE_UCIE(dieA.regDrv, `TX_DATA_MODE, `DATA_MODE_FINITE);
    `WRITE_UCIE(dieA.regDrv, `TX_PACKETS_TO_SEND, $packets);
    dieA.seed_lfsrs();
    `WRITE_UCIE(dieA.regDrv, `RX_DATA_MODE, `DATA_MODE_FINITE);
    `WRITE_UCIE(dieA.regDrv, `RX_PACKETS_TO_RECEIVE, $packets);
    `WRITE_UCIE(dieA.regDrv, `TX_FSM_RST, 64'h1);
    `WRITE_UCIE(dieA.regDrv, `RX_FSM_RST, 64'h1);
    `WRITE_UCIE(dieA.regDrv, `TX_EXECUTE, 64'h1);
    dieA.rx_wait_packets($packets);
    `WRITE_UCIE(dieA.regDrv, `RX_PAUSE_COUNTERS, 64'h1);
    `READ_UCIE(dieA.regDrv, `RX_PACKETS_RECEIVED, pk);
    `READ_UCIE(dieA.regDrv, `RX_BIT_ERRORS + `LOOPBACK_LANE * `RX_BIT_ERRORS_WIDTH, e);
    `WRITE_UCIE(dieA.regDrv, `RX_PAUSE_COUNTERS, 64'h0);
    `READ_UCIE(dieA.regDrv, `LOOPBACK_TX_FIFO_UNDERFLOW, unf);
    `READ_UCIE(dieA.regDrv, `LOOPBACK_RX_FIFO_OVERFLOW, ovf);
    $$display("  /%0d: loopback lane, %0d of $packets packets, %0d bit errors, TX underflow %0d, RX overflow %0d", 1 << div, pk, e, unf, ovf);
    if (pk != $packets || e != 0 || unf != 0 || ovf != 0) $$fatal(1, "the loopback lane run is not clean");
    `WRITE_UCIE(dieA.regDrv, `TEST_TARGET, `TEST_TARGET_MAINBAND);
    dieA.reset_datapath();
  end

  // The RX onto this die's own TX clock, both clocks gated across the change.
  dieA.set_rx_clk_en(0);
  dieA.set_clk_en(0);
  `WRITE_UCIE(dieA.regDrv, `RX_CLK_FROM_TX_Q, 64'h1);
  dieA.reset_dividers();
  dieA.set_clk_en(1);
  dieA.set_rx_clk_en(1);
  dieA.bm_meter(`CLK_METER_RX_DIV, meter);
  $$display("  RX on A's own TX clock: RX divided meter %0.1f MHz", meter);
  if (meter < 490.0 || meter > 510.0) $$fatal(1, "A's RX divided clock does not run on its own TX clock");
  dieA.reset_datapath();
  repeat (64) @(posedge digitalClock);
  `READ_UCIE(dieA.regDrv, `RX_CLK_P_WORDS, v);
  $$display("  P clock lane words from the dead partner's bump: %h", v);
  if (v != 0) $$fatal(1, "the dead partner's undriven P clock bump does not read as its termination");
  dieA.set_rx_clk_en(0);
  dieA.set_clk_en(0);
  `WRITE_UCIE(dieA.regDrv, `RX_CLK_FROM_TX_Q, 64'h0);
  dieA.reset_dividers();
  dieA.set_clk_en(1);
  dieA.set_rx_clk_en(1);
end
""",
    dieItems = BringupMeasurementDriver.dieItems
  )
}

/** TileLink over PhyTest's own mainband path at 16 GT/s, with die B's chip
  * clock `slowPct` % under the 500 MHz packet clock, as two chips on clock pins
  * of their own can be. In `tl` mode each die's TileLink RX queue takes every
  * word the RX hands over, idle ones included, and drains on the chip clock, so
  * on die B it overflows with no traffic at all, and `tlRxFifoOverflow` says
  * so. Die A's chip clock equals the packet clock here, from one timebase, and
  * its queue holds. Both dies otherwise on their bypass pins alone, with no PLL
  * reference and no sideband clock.
  */
class TlChipClockTestDriver(slowPct: Double = 0.5, waitUs: Int = 20)
    extends TwoDieTestDriver {
  override def desiredName: String = "TlChipClock"
  override def chipBHalfPeriodPs: Option[Double] =
    Some(1000.0 * (1.0 + slowPct / 100.0))
  override def digitalBypassHalfPeriodPs: Double = 625.0
  override def refClockRunning: Boolean = false
  override def sidebandBypassRunning: Boolean = false
  override def queueDepth: Option[Int] = Some(16)
  override def timeoutCycles: Int = BringupRateTestDriver.timeoutCycles

  setStimulus(
    desiredName,
    s"""
begin : tl_chip_clock
  reg [63:0] oa, ob;
  $$display("== TileLink over PhyTest's mainband at 16 GT/s, die B's chip clock ${slowPct} %% under the 500 MHz packet clock");
  fork
    dieA.setup_ucie();
    dieB.setup_ucie();
  join
  fork
    dieA.bm_set_rate(3, 0);
    dieB.bm_set_rate(3, 0);
  join
  fork
    dieA.bm_tl_select();
    dieB.bm_tl_select();
  join
  fork
    dieA.bm_tl_credits();
    dieB.bm_tl_credits();
  join
  #${waitUs}us;
  dieA.bm_tl_overflow(oa);
  dieB.bm_tl_overflow(ob);
  $$display("  after $waitUs us idle in tl mode: TL RX overflow A %0d (chip clock = packet clock), B %0d (chip clock ${slowPct} %% slow)", oa, ob);
  if (ob != 1) $$fatal(1, "B's TileLink RX queue did not overflow on a chip clock slower than its RX divided clock");
  if (oa != 0) $$fatal(1, "A's TileLink RX queue overflowed on a chip clock equal to its RX divided clock");
end
""",
    dieItems = BringupMeasurementDriver.dieItems + BringupBoard.tlDieItems
  )
}

object BringupRateTestDriver {
  val timeoutCycles: Int = 2000000
}

class BringupMeasurementSpec extends AnyFunSpec {
  implicit val p: Parameters = Parameters.empty

  /** Writes the Tcl that runs a simulation in `workDir` for `timeoutCycles`
    * chip clock cycles and a little more, so that the driver's own limit ends a
    * run that hangs. No waveforms: the runs are long, and a failure is rerun
    * with them.
    */
  def writeProbe(workDir: os.Path, timeoutCycles: Long): os.Path = {
    val probe = workDir / "probe.tcl"
    os.makeDir.all(workDir)
    os.write.over(
      probe,
      s"""run ${timeoutCycles * 2000 + 1000000}
         |""".stripMargin
    )
    probe
  }

  /** Runs `driver` for at most `timeoutCycles` chip clock cycles (its own
    * `timeoutCycles`, which a driver can be read for only while it is built).
    */
  def simulate(
      name: String,
      driver: => TwoDieTestDriver,
      defines: Seq[String],
      timeoutCycles: Long,
      psij: Boolean = false
  ): os.Path = {
    val workDir = Utils.buildRoot / name
    val probe = writeProbe(workDir, timeoutCycles)
    Utils.simulate(
      new TwoDieSimTop(
        driver,
        channelDelayPs = BringupMeasurementDriver.channelDelayPs,
        psij = psij
      ),
      Utils.writeXrunSimScriptWith(probe, defines),
      workDir
    )
    workDir
  }

  /** The duty measurement's checks, each a duty cycle less a half, in % of the
    * clock period, signed: the TX's (track's high UI) from the gaps between
    * track's two samplers' windows, normal and with the forwarded clock
    * inverted; the receiver's (the spacing of its two samplers), normal and
    * inverted, split into the part that flips with the inversion (the forwarded
    * clock, from die A's clock lanes) and the part that doesn't (die B's RX
    * tiles). Each must match what the bench injected to within 1.5 % of the
    * period (a tap is 1.3 %), and after calibration each must be within that of
    * 0, with the data lanes' clean window wider than before.
    */
  def checkDuty(
      dir: os.Path,
      r: BringupRate,
      txErr: Double,
      clkErr: Double,
      rxErr: Double
  ): Unit = {
    import DutyCycle._
    // This run's log: `xrun.out` keeps every run's output
    val pts = parse(dir / "sim" / "xrun.log")
    val period = 2 * r.uiPs
    def errs(tag: String): (Double, Double) = {
      val (g1, g2) = gaps(pts.filter(_.tag == tag), r)
      (-(g1 + g2) / 2 / period * 100, (g2 - g1) / 2 / period * 100)
    }
    val (txN, rxN) = errs("injected")
    val (txI, rxI) = errs("inverted")
    val (txC, rxC) = errs("calibrated")
    val fwd = (rxN - rxI) / 2
    val rxTile = (rxN + rxI) / 2
    val wN = dataWindow(pts.filter(_.tag == "injected"))
    val wC = dataWindow(pts.filter(_.tag == "calibrated"))
    println(
      f"duty: TX $txN%+.2f%% (inverted $txI%+.2f%%), receiver $rxN%+.2f%% (inverted $rxI%+.2f%%): forwarded clock $fwd%+.2f%%, RX tiles $rxTile%+.2f%%"
    )
    println(
      f"duty: after calibration TX $txC%+.2f%%, receiver $rxC%+.2f%%; data window $wN taps before, $wC after"
    )
    val tol = 1.5
    def near(m: Double, want: Double) = math.abs(m - want) <= tol
    assert(
      near(txN, txErr) && near(txI, txErr),
      f"TX $txN%+.2f%% / $txI%+.2f%%, injected $txErr%+.2f%%"
    )
    assert(
      near(fwd, clkErr),
      f"forwarded clock $fwd%+.2f%%, injected $clkErr%+.2f%% on its lanes"
    )
    assert(
      near(rxTile, rxErr),
      f"RX tiles $rxTile%+.2f%%, injected $rxErr%+.2f%%"
    )
    assert(
      math.abs(txC) <= tol && math.abs(rxC) <= tol,
      f"after calibration TX $txC%+.2f%%, receiver $rxC%+.2f%%"
    )
    assert(
      wC > wN,
      s"the data window did not widen with calibration: $wN taps, then $wC"
    )
  }

  /** The bathtub's checks, per direction: both walls fitted on every data lane
    * (each the flank of a transition's bump of errors that faces the window the
    * measurement chose), the fitted sigma within 0.75 to 1.5 times the injected
    * relative jitter (the sampler's aperture widens the tails), the walls'
    * means a UI apart less the sampler's aperture (give or take 3 ps), and no
    * error in the long run at the window's middle. Writes `bathtub_<dir>.csv`
    * (tap, ps, lane, bits, errors) and `fit_<dir>.csv` next to the log, the
    * data for the bathtub figure.
    */
  def checkBathtub(dir: os.Path, r: BringupRate, j: BathtubJitter): Unit = {
    import Bathtub._
    // This run's log: `xrun.out` keeps every run's output
    val log = dir / "sim" / "xrun.log"
    val counts = parse(log)
    assert(counts.nonEmpty, "no rx_lane lines in the log")
    // The windows the measurement software chose: the eye each lane's walls
    // are fitted around (the line spans more than a UI, so a lane can have
    // clean runs in more than one).
    val chosen = {
      val lines = os.read.lines(log)
      val l = lines(lines.lastIndexWhere(_.contains("clean windows:")))
      val t = "taps (\\d+)\\.\\.(\\d+)".r
        .findAllMatchIn(l)
        .map(m => (m.group(1).toInt + m.group(2).toInt) / 2)
        .toSeq
      Map("AtoB" -> t(0), "BtoA" -> t(1))
    }
    val tapPs = BringupRate.tapPs
    val report = new StringBuilder
    for ((name, base) <- Seq("AtoB" -> 100000, "BtoA" -> 200000)) {
      val mine = counts.filter(c => c.tag >= base && c.tag < base + 100000)
      // Per (tap, lane), passes 1 and 2 pooled
      val sweep = mine
        .filter(c => (c.tag - base) < 20000)
        .groupBy(c => ((c.tag - base) % 10000, c.lane))
        .map { case ((t, l), cs) =>
          (t, l, cs.map(_.bits).sum, cs.map(_.errors).sum)
        }
        .toSeq
        .sortBy(x => (x._2, x._1))
      os.write.over(
        dir / s"bathtub_$name.csv",
        "tap,ps,lane,bits,errors\n" + sweep
          .map { case (t, l, b, e) => f"$t,${t * tapPs}%.2f,$l,$b,$e" }
          .mkString("\n") + "\n"
      )
      val centre = mine.filter(c => (c.tag - base) >= 20000)
      val centreBits = centre.map(_.bits).sum
      val centreErrs = centre.map(_.errors).sum
      val fits = for (lane <- 0 until 16) yield {
        val pts = sweep
          .filter(_._2 == lane)
          .map { case (t, _, b, e) => (t * tapPs, b, e) }
          .sortBy(_._1)
        // The clean window: the run of error-free taps around the chosen
        // window's middle
        val clean = pts.map(_._3 == 0)
        val mid = pts.indexWhere(_._1 >= chosen(name) * tapPs - 1e-6)
        assert(
          mid >= 0 && clean(mid),
          s"$name lane $lane: errors at the chosen window's middle"
        )
        var a = mid; while (a > 0 && clean(a - 1)) a -= 1
        var b = mid; while (b < clean.length && clean(b)) b += 1
        val best = (a, b)
        val (lo, hi) = (pts(best._1)._1, pts(best._2 - 1)._1)
        // Valid is sampled on the swept clock too, so the framing follows
        // the samples into the next UI and each transition shows as a bump
        // of errors, not a cliff. A wall is the flank of the nearest bump
        // facing the window: from the bump's peak in.
        def ber(p: (Double, Long, Long)) = p._3.toDouble / math.max(p._2, 1L)
        val l = pts.filter(p => p._1 < lo && p._1 > lo - r.uiPs)
        val rr = pts.filter(p => p._1 > hi && p._1 < hi + r.uiPs)
        val left =
          if (l.isEmpty) None
          else {
            val peak = l.maxBy(ber)._1
            fitWall(l.filter(_._1 > peak), left = true)
          }
        val right =
          if (rr.isEmpty) None
          else {
            val peak = rr.maxBy(ber)._1
            fitWall(rr.filter(_._1 < peak), left = false)
          }
        (lane, left, right)
      }
      report.append(
        s"$name: ${centreErrs} errors in ${centreBits} bits at the window's middle\n"
      )
      val rows = fits.map { case (lane, l, rr) =>
        val sep = for (a <- l; b <- rr) yield b.muPs - a.muPs
        val ew12 =
          for (a <- l; b <- rr; s <- sep)
            yield s - (a.sigmaPs + b.sigmaPs) * qinv(1e-12 / rho)
        report.append(
          f"  lane $lane%2d: left ${l
              .map(w => f"mu ${w.muPs}%.1f sigma ${w.sigmaPs}%.2f (${w.points})")
              .getOrElse("none")}, " +
            f"right ${rr.map(w => f"mu ${w.muPs}%.1f sigma ${w.sigmaPs}%.2f (${w.points})").getOrElse("none")}, " +
            f"walls ${sep.map(x => f"$x%.1f").getOrElse("-")} ps apart, eye at 1e-12 ${ew12
                .map(x => f"$x%.1f")
                .getOrElse("-")} ps\n"
        )
        f"$lane,${l.map(_.muPs).getOrElse(Double.NaN)}%.3f,${l.map(_.sigmaPs).getOrElse(Double.NaN)}%.3f," +
          f"${rr.map(_.muPs).getOrElse(Double.NaN)}%.3f,${rr
              .map(_.sigmaPs)
              .getOrElse(Double.NaN)}%.3f,${ew12.getOrElse(Double.NaN)}%.3f"
      }
      os.write.over(
        dir / s"fit_$name.csv",
        "lane,mu_left,sigma_left,mu_right,sigma_right,eye_1e12\n" + rows
          .mkString("\n") + "\n"
      )
      val sigmas =
        fits.flatMap { case (_, l, rr) => l.toSeq ++ rr.toSeq }.map(_.sigmaPs)
      val seps = fits.flatMap { case (_, l, rr) =>
        for (a <- l; b <- rr) yield b.muPs - a.muPs
      }
      def range(xs: Seq[Double], fmt: String) =
        if (xs.isEmpty) "none"
        else s"${fmt.format(xs.min)}..${fmt.format(xs.max)}"
      report.append(
        f"  $name: ${sigmas.length} walls fitted, sigma ${range(sigmas, "%.2f")} ps (injected ${j.relPs}%.2f), walls ${range(seps, "%.1f")} ps apart (UI ${r.uiPs}%.2f)\n"
      )
      println(report.toString)
      report.clear()
      assert(
        sigmas.length == 32,
        s"$name: only ${sigmas.length} of 32 walls had enough tail points to fit"
      )
      // The sampler's aperture (a random decision within a few ps of a
      // transition) widens the walls' tails beyond the jitter alone, the
      // more so the smaller the jitter: up to about 45 % at 1.6 ps.
      assert(
        sigmas.forall(s => s > 0.75 * j.relPs && s < 1.5 * j.relPs),
        s"$name: a fitted sigma is outside 0.75..1.5 x the injected ${j.relPs} ps"
      )
      assert(
        seps.forall(x => x > r.uiPs - 9.0 && x < r.uiPs + 3.0),
        s"$name: the walls' means are not a UI apart, less the aperture"
      )
      assert(
        centreErrs == 0 && centreBits > 0,
        s"$name: errors at the window's middle"
      )
    }
  }

  /** The stitched bathtub's checks, per direction
    * ([[StitchedBathtubTestDriver]]). The stitch first, redone from the counts:
    * the odd segments placed as the overlaps say (it must agree with the bench,
    * and the overlaps must tell), the even and odd counts alike where they
    * overlap once placed, and the axis continuous (each segment overlapping the
    * next by 8 ps or more, no gap over a tap). Then [[checkBathtub]]'s wall
    * checks on the axis folded on the UI, the eye's middle at the centre the
    * bench chose, so each wall is the flank facing the eye of the one
    * transition per UI. Writes `bathtub_<dir>.csv` (code, tap, position as
    * computed and as placed, lane, bits, errors) and `fit_<dir>.csv`.
    */
  def checkStitchedBathtub(
      dir: os.Path,
      r: BringupRate,
      j: BathtubJitter,
      centrePackets: Int = StitchedBathtubTestDriver.centrePackets
  ): Unit = {
    import Bathtub._
    val g = StitchedSweep(r)
    val log = dir / "sim" / "xrun.log"
    val counts = parse(log)
    assert(counts.nonEmpty, "no rx_lane lines in the log")
    val lines = {
      val ls = os.read.lines(log)
      ls.drop(
        math.max(ls.lastIndexWhere(_.contains("Elaborating the design")), 0)
      )
    }
    def decision(key: String, name: String): Seq[Int] = {
      val l = lines.findLast(_.trim.startsWith(s"$key $name "))
      assert(l.nonEmpty, s"no $key line for $name in the log")
      l.get.trim.split("\\s+").drop(2).map(_.toInt).toSeq
    }
    type Pt = (Int, Int)
    val tapPs = BringupRate.tapPs
    val ui = r.uiPs
    val report = new StringBuilder
    report.append(
      f"${r.name}: UI $ui%.2f ps, coarse step ${g.stepPs}%.2f ps, main clock period ${g.mainPs}%.2f ps, line ${g.linePs}%.1f ps, ${g.segments} segments\n"
    )
    for ((name, base) <- Seq("AtoB" -> 100000, "BtoA" -> 200000)) {
      val mine = counts.filter(c => c.tag >= base && c.tag < base + 100000)
      def pass(c: Count) = (c.tag - base) / 10000
      def code(c: Count) = (c.tag - base) % 10000 / 100
      def tap(c: Count) = (c.tag - base) % 100
      // Per (code, tap, lane), passes 1 and 2 pooled
      val sweep = mine
        .filter(pass(_) < 2)
        .groupBy(c => (code(c), tap(c), c.lane))
        .map { case ((cc, t, l), cs) =>
          (cc, t, l, cs.map(_.bits).sum, cs.map(_.errors).sum)
        }
        .toSeq
      val pts: Seq[Pt] = sweep
        .map(x => (x._1, x._2))
        .distinct
        .sortBy(p => (g.segment(p._1), p._2))
      assert(
        pts.forall(p => g.segment(p._1) < g.segments),
        s"$name: a code outside the sweep"
      )
      // Each point's error ratio over the data lanes and valid, summed; a
      // run that never started counts as half wrong
      val ratio: Map[Pt, Double] = sweep
        .filter(_._3 <= 16)
        .groupBy(x => (x._1, x._2))
        .map { case (k, xs) =>
          k -> xs.map(x => if (x._4 > 0) x._5.toDouble / x._4 else rho).sum
        }
      def pos(p: Pt, slip: Int) = g.posPs(g.segment(p._1), p._2, slip)
      // Every pair of points of two segments within half a tap of each other
      def pairs(slip: Int): Seq[(Pt, Pt)] =
        for {
          a <- pts; b <- pts
          if g.segment(a._1) < g.segment(b._1)
          if g.dist(pos(a, slip), pos(b, slip)) < tapPs / 2
        } yield (a, b)
      // A set of pairs' total error ratio, and how far apart the two sides
      // read: their differences over their sum
      def apart(ps: Seq[(Pt, Pt)]): (Double, Double) = {
        val dif = ps.map { case (a, b) => math.abs(ratio(a) - ratio(b)) }.sum
        val sum = ps.map { case (a, b) => ratio(a) + ratio(b) }.sum
        (sum, if (sum > 0) dif / sum else 1.0)
      }
      // Positions modulo the UI as the runs they form, a run that crosses
      // the fold joined up
      def arcs(xs: Seq[Double]): String = {
        val v = xs.sorted
        val cuts = v.indices.filter(i => i == 0 || v(i) - v(i - 1) > 2 * tapPs)
        val runs = cuts.zip(cuts.tail :+ v.length).map { case (a, b) =>
          (v(a), v(b - 1))
        }
        val joined =
          if (runs.length > 1 && runs.head._1 + ui - runs.last._2 <= 2 * tapPs)
            runs.tail.init :+ (runs.last._1, runs.head._2 + ui)
          else runs
        joined.map { case (a, b) => f"$a%.1f..$b%.1f" }.mkString(" and ")
      }
      def mixed(ps: Seq[(Pt, Pt)]) =
        ps.filter { case (a, b) =>
          (g.segment(a._1) + g.segment(b._1)) % 2 == 1
        }
      val tried = (0 until g.slips).map(k => k -> apart(mixed(pairs(k))))
      val slip = tried.minBy(_._2._2)._1
      val told = tried.forall { case (k, (sum, a)) =>
        if (k == slip) sum > 0 && a < 0.5 else a > 0.5
      }
      val Seq(svSlip, svKnown) = decision("stitch_decision", name)
      def placement(k: Int) =
        if (k == 0) "as computed" else "a main clock period on"
      report.append(
        s"$name: even against odd codes: ${tried
            .map { case (k, (_, a)) =>
              f"${placement(k)} ${100 * a}%.0f %% apart"
            }
            .mkString(", ")}; placed ${
            if (slip == 1) "a main clock period (half a UI) on: the odd codes slipped"
            else "as computed"
          }${if (told) "" else " (not told)"}\n"
      )
      assert(
        svKnown == (if (told) 1 else 0),
        s"$name: the bench ${
            if (svKnown == 1) "placed the odd codes" else "kept both placements"
          }, but the overlaps ${if (told) "tell" else "do not tell"} where they sit"
      )
      if (told)
        assert(
          svSlip == slip,
          s"$name: the bench placed the odd codes $svSlip main clock periods on, the counts say $slip"
        )
      // Not told, the transition falls in no overlap of even and odd codes, so
      // only the codes of one parity see it. Placing the other parity either
      // way gives the same eye: fit the walls from the codes that see it,
      // under both placements, and the bench's centre (taken clear of every
      // error under both) must be clean under both.
      val sees = (0 to 1).map(par =>
        pts.exists(p => g.segment(p._1) % 2 == par && ratio(p) > 0)
      )
      if (!told)
        assert(
          sees.count(identity) == 1,
          s"$name: no overlap tells where the odd codes sit, yet ${
              if (sees.forall(identity)) "both even and odd codes see"
              else "no code sees"
            } a transition"
        )
      def use(p: Pt): Boolean = told || sees(g.segment(p._1) % 2)
      // The overlaps, as computed and as placed, segment pair by pair
      for (
        (label, k) <-
          if (slip == 0) Seq("placed as computed" -> 0)
          else Seq("as computed" -> 0, "placed" -> slip)
      ) {
        val rows = pairs(k)
          .groupBy { case (a, b) => (a._1, b._1) }
          .toSeq
          .sortBy(x => (g.segment(x._1._1), g.segment(x._1._2)))
          .map { case ((ca, cb), ps) =>
            val (sum, a) = apart(ps)
            f"codes $ca/$cb ${arcs(ps.map(p => pos(p._1, k)))} ps, ${ps.length} pairs, " +
              (if (sum > 0) f"${100 * a}%.0f %% apart" else "clean")
          }
        report.append(s"  overlaps $label: ${rows.mkString("; ")}\n")
      }
      if (told) {
        val (_, placedApart) = apart(pairs(slip))
        assert(
          placedApart < 0.3,
          f"$name: placed, the overlaps still read ${100 * placedApart}%.0f %% apart"
        )
      }
      val centre = mine.filter(pass(_) == 2)
      val centreBits = centre.map(_.bits).sum
      val centreErrs = centre.map(_.errors).sum
      for (k <- if (told) Seq(slip) else (0 until g.slips)) {
        val tag = if (told) "" else s" (odd codes ${placement(k)})"
        val suffix = if (told) "" else s"_placed$k"
        // The axis: the segments in placed order, each overlapping the next
        val starts = (0 until g.segments)
          .map(s => (g.code(s), g.posPs(s, 0, k)))
          .sortBy(_._2)
        val overlaps = starts.indices.map { i =>
          val a = starts(i)._2
          val b = starts((i + 1) % starts.length)._2
          a + g.linePs - (if (i + 1 < starts.length) b else b + ui)
        }
        val all = pts.map(pos(_, k)).sorted
        val gaps =
          all.zip(all.tail :+ (all.head + ui)).map { case (a, b) => b - a }
        report.append(
          s"  axis$tag: ${starts
              .map { case (c, x) => f"code $c at $x%.1f..${x + g.linePs}%.1f" }
              .mkString(", ")} ps; " +
            f"overlaps ${overlaps.min}%.1f..${overlaps.max}%.1f ps, largest gap ${gaps.max}%.2f ps\n"
        )
        assert(
          overlaps.forall(_ >= 8.0) && gaps.max <= tapPs + 0.2,
          s"$name$tag: the stitched axis is not continuous"
        )

        // Folded on the UI, with the bench's centre at UI/2
        val Seq(cc, ct) = decision("centre_decision", name)
        val yc = pos((cc, ct), k)
        def x(p: Pt) = g.fold(pos(p, k) - yc + ui / 2)
        def xc(p: Pt) = g.fold(pos(p, 0) - yc + ui / 2)
        os.write.over(
          dir / s"bathtub_$name$suffix.csv",
          "code,tap,ps_computed,ps,lane,bits,errors\n" + sweep
            .sortBy(s => (s._3, x((s._1, s._2))))
            .map { case (c, t, l, b, e) =>
              f"$c,$t,${xc((c, t))}%.2f,${x((c, t))}%.2f,$l,$b,$e"
            }
            .mkString("\n") + "\n"
        )
        // Each lane's points, those near the folds also a UI on or back, so
        // both of a transition's flanks are whole at either end
        val margin = math.min(40.0, ui / 2)
        val fits = for (lane <- 0 until 16) yield {
          val pl = sweep
            .filter(s => s._3 == lane && use((s._1, s._2)))
            .flatMap { case (c, t, _, b, e) =>
              val xx = x((c, t))
              (Seq(xx) ++ (if (xx < margin) Seq(xx + ui) else Nil) ++
                (if (xx > ui - margin) Seq(xx - ui) else Nil)).map((_, b, e))
            }
            .sortBy(_._1)
          val clean = pl.map(_._3 == 0)
          val mid = pl.indices.minBy(i => math.abs(pl(i)._1 - ui / 2))
          assert(clean(mid), s"$name$tag lane $lane: errors at the centre")
          var a = mid; while (a > 0 && clean(a - 1)) a -= 1
          var b = mid; while (b < clean.length && clean(b)) b += 1
          val (lo, hi) = (pl(a)._1, pl(b - 1)._1)
          def ber(p: (Double, Long, Long)) = p._3.toDouble / math.max(p._2, 1L)
          val l = pl.filter(p => p._1 < lo && p._1 > lo - ui)
          val rr = pl.filter(p => p._1 > hi && p._1 < hi + ui)
          val left =
            if (l.isEmpty) None
            else fitWall(l.filter(_._1 > l.maxBy(ber)._1), left = true)
          val right =
            if (rr.isEmpty) None
            else fitWall(rr.filter(_._1 < rr.maxBy(ber)._1), left = false)
          (lane, left, right)
        }
        report.append(
          s"$name$tag: $centreErrs errors in $centreBits bits at the centre (code $cc taps $ct)\n"
        )
        val rows = fits.map { case (lane, l, rr) =>
          val sep = for (a <- l; b <- rr) yield b.muPs - a.muPs
          val ew12 =
            for (a <- l; b <- rr; s <- sep)
              yield s - (a.sigmaPs + b.sigmaPs) * qinv(1e-12 / rho)
          report.append(
            f"  lane $lane%2d: left ${l
                .map(w => f"mu ${w.muPs}%.1f sigma ${w.sigmaPs}%.2f (${w.points})")
                .getOrElse("none")}, " +
              f"right ${rr.map(w => f"mu ${w.muPs}%.1f sigma ${w.sigmaPs}%.2f (${w.points})").getOrElse("none")}, " +
              f"walls ${sep.map(x => f"$x%.1f").getOrElse("-")} ps apart, eye at 1e-12 ${ew12
                  .map(x => f"$x%.1f")
                  .getOrElse("-")} ps\n"
          )
          f"$lane,${l.map(_.muPs).getOrElse(Double.NaN)}%.3f,${l.map(_.sigmaPs).getOrElse(Double.NaN)}%.3f," +
            f"${rr.map(_.muPs).getOrElse(Double.NaN)}%.3f,${rr
                .map(_.sigmaPs)
                .getOrElse(Double.NaN)}%.3f,${ew12.getOrElse(Double.NaN)}%.3f"
        }
        os.write.over(
          dir / s"fit_$name$suffix.csv",
          "lane,mu_left,sigma_left,mu_right,sigma_right,eye_1e12\n" + rows
            .mkString("\n") + "\n"
        )
        val sigmas =
          fits.flatMap { case (_, l, rr) => l.toSeq ++ rr.toSeq }.map(_.sigmaPs)
        val seps = fits.flatMap { case (_, l, rr) =>
          for (a <- l; b <- rr) yield b.muPs - a.muPs
        }
        val eyes = fits.flatMap { case (_, l, rr) =>
          for (a <- l; b <- rr)
            yield b.muPs - a.muPs - (a.sigmaPs + b.sigmaPs) * qinv(1e-12 / rho)
        }
        def range(xs: Seq[Double], fmt: String) =
          if (xs.isEmpty) "none"
          else s"${fmt.format(xs.min)}..${fmt.format(xs.max)}"
        report.append(
          f"  $name$tag: ${sigmas.length} walls fitted, sigma ${range(sigmas, "%.2f")} ps (injected ${j.relPs}%.2f), walls ${range(seps, "%.1f")} ps apart (UI $ui%.2f), eye at 1e-12 ${range(eyes, "%.1f")} ps\n"
        )
        println(report.toString)
        report.clear()
        assert(
          sigmas.length == 32,
          s"$name$tag: only ${sigmas.length} of 32 walls had enough tail points to fit"
        )
        assert(
          sigmas.forall(s => s > 0.75 * j.relPs && s < 1.5 * j.relPs),
          s"$name$tag: a fitted sigma is outside 0.75..1.5 x the injected ${j.relPs} ps"
        )
        assert(
          seps.forall(s => s > ui - 9.0 && s < ui + 3.0),
          s"$name$tag: the walls' means are not a UI apart, less the aperture"
        )
        assert(
          centre.nonEmpty && centre.forall(
            _.bits == centrePackets.toLong * serdesRatio
          ),
          s"$name: the centre run was short of its $centrePackets packets"
        )
        assert(centreErrs == 0, s"$name: errors at the centre")
      }
    }
  }

  describe("Bathtub between two dies under PhyTest") {
    for (
      (r, j) <- Seq(
        BringupRate(0, 0) -> BathtubJitter(1.8, 1.8),
        BringupRate(2, 0) -> BathtubJitter(1.4, 1.4),
        BringupRate(1, 0) -> BathtubJitter(1.4, 1.4)
      )
    )
      it(
        s"should measure each lane's BER and double-sided bathtub, and fit its walls, at ${r.name
            .replace('_', ' ')} using Xcelium"
      ) {
        val dir = simulate(
          s"Bathtub_${r.name}",
          new BathtubTestDriver(r, j),
          Seq("RX_APERTURE_RANDOM"),
          BathtubTestDriver.timeoutCycles
        )
        checkBathtub(dir, r, j)
      }
    // Divided, the coarse phase stitched to the global delay line
    for (
      r <- Seq(
        BringupRate(0, 1),
        BringupRate(0, 2),
        BringupRate(1, 1),
        BringupRate(1, 2)
      )
    ) {
      val j = BathtubJitter(1.8, 1.8)
      it(
        s"should measure each lane's BER and double-sided bathtub, stitching the coarse phase to the global delay, and fit its walls, at ${r.name
            .replace('_', ' ')} using Xcelium"
      ) {
        val dir = simulate(
          s"Bathtub_${r.name}",
          new StitchedBathtubTestDriver(r, j),
          Seq("RX_APERTURE_RANDOM"),
          StitchedBathtubTestDriver.timeoutCycles
        )
        checkStitchedBathtub(dir, r, j)
      }
    }
  }

  describe("Two-dimensional eye") {
    it(
      "should measure the eye in phase and VREF, bounded on every side, using Xcelium with PHY analog models"
    ) {
      implicit val includeDefaultModels: Boolean = false
      val workDir = Utils.buildRoot / "Eye2D_16"
      val probe = writeProbe(workDir, Eye2DTestDriver.timeoutCycles)
      Utils.simulate(
        new SimTop(new Eye2DTestDriver),
        Utils.writeXrunSimScriptWith(probe),
        workDir,
        amsLevel = Some(AmsLevel.Eye)
      )
    }
  }

  describe("The track lane between two dies under PhyTest") {
    it(
      "should find the data lanes' eye from the track lane's counts alone at 16 GT s using Xcelium"
    ) {
      simulate(
        "TrackEdge_16",
        new TrackEdgeTestDriver(BringupRate(0, 0)),
        Seq("RX_APERTURE_RANDOM"),
        BathtubTestDriver.timeoutCycles
      )
    }
    it(
      "should keep the lanes clean through a clock path drift by re-centring from the track lane at 32 GT s using Xcelium"
    ) {
      simulate(
        "TrackDrift_32",
        new TrackDriftTestDriver(BringupRate(2, 0)),
        Seq("RX_APERTURE_RANDOM"),
        BathtubTestDriver.timeoutCycles
      )
    }
  }

  describe("Misstart and slip screen between two dies under PhyTest") {
    it(
      "should flag a misstarted lane, clear it with reset_dividers, ride out a flaky valid lane and recover from a dead one, at 16 GT s using Xcelium"
    ) {
      simulate(
        "Misstart_16",
        new MisstartTestDriver(BringupRate(0, 0)),
        Seq(),
        BathtubTestDriver.timeoutCycles
      )
    }
    it(
      "should flag a misstarted RX tile, clear it with reset_dividers, ride out a flaky valid lane and recover from a dead one, at 16 GT s using Xcelium"
    ) {
      simulate(
        "Misstart_16_rx_tile",
        new MisstartTestDriver(BringupRate(0, 0), rxTile = true),
        Seq(),
        BathtubTestDriver.timeoutCycles
      )
    }
  }

  describe("Valid skewed against the data between two dies under PhyTest") {
    it(
      "should frame a UI early or late with valid a UI off, the early or late counters reading the data clean, and lose it at two UI, at 16 GT s using Xcelium"
    ) {
      simulate(
        "ValidSkew_16",
        new ValidSkewTestDriver(BringupRate(0, 0)),
        Seq("RX_APERTURE_RANDOM"),
        BathtubTestDriver.timeoutCycles
      )
    }
  }

  describe("Duty cycle between two dies under PhyTest") {
    it(
      "should measure the TX, forwarded clock and RX duty errors from the track lane, and see calibration remove them, at 16 GT s using Xcelium"
    ) {
      val r = BringupRate(0, 0)
      val (txErr, clkErr, rxErr) = (-6.0, 3.0, -4.0)
      val dir = simulate(
        "DutyCycle_16",
        new DutyCycleTestDriver(r, txErr, clkErr, rxErr),
        Seq("DCC_SHAPE", "RX_APERTURE_RANDOM"),
        BathtubTestDriver.timeoutCycles
      )
      checkDuty(dir, r, txErr, clkErr, rxErr)
    }
  }

  describe("Bring-up between two dies under PhyTest") {
    for (r <- BringupRate.all)
      it(
        s"should centre the forwarded clock, then carry a manual pattern and a clean BER run on every lane at ${r.name
            .replace('_', ' ')} using Xcelium"
      ) {
        // The sweep samples on the data edges on purpose: random bits there,
        // as on silicon. The centred runs' margin is checked, not assumed.
        simulate(
          s"BringupRate_${r.name}",
          new BringupRateTestDriver(r),
          Seq("RX_APERTURE_RANDOM"),
          BringupRateTestDriver.timeoutCycles
        )
      }
  }

  describe(
    "PhyTest-only bring-up between two dies on the bypass pins alone: no PLL reference, no sideband clock, 16-entry queues, an 800 MHz PHY test clock"
  ) {
    val board = BringupBoard(
      phyTestMhz = 800.0,
      deadPlls = true,
      deadSideband = true,
      queueDepth = Some(16),
      tag = "_bypass_only"
    )
    for (r <- Seq(BringupRate(3, 2), BringupRate(3, 0)))
      it(
        s"should centre the forwarded clock, then carry a manual pattern, a clean BER run${
            if (r.div == 2) " and TileLink with no controller" else ""
          } at ${r.name.replace('_', ' ')} using Xcelium"
      ) {
        simulate(
          s"BringupRate_${r.name}_bypass_only",
          new BringupRateTestDriver(
            r,
            board = board.copy(tlAfter = r.div == 2)
          ),
          Seq("RX_APERTURE_RANDOM"),
          BringupRateTestDriver.timeoutCycles
        )
      }
    it(
      "should measure each lane's BER and double-sided bathtub, and fit its walls, at 16p00 GT s off bypass div 1 using Xcelium"
    ) {
      val r = BringupRate(3, 0)
      val j = BathtubJitter(1.8, 1.8)
      val dir = simulate(
        s"Bathtub_${r.name}_bypass_only",
        new BathtubTestDriver(r, j) {
          override def desiredName: String =
            "Bathtub_16p00_GT_s_off_bypass_div_1_bypass_only"
          override def digitalBypassHalfPeriodPs: Double = 625.0
          override def refClockRunning: Boolean = false
          override def sidebandBypassRunning: Boolean = false
          override def queueDepth: Option[Int] = Some(16)
        },
        Seq("RX_APERTURE_RANDOM"),
        BathtubTestDriver.timeoutCycles
      )
      checkBathtub(dir, r, j)
    }
  }

  describe("TileLink over PhyTest's mainband with no controller") {
    it(
      "should flag the TileLink RX queue overflowing on a die whose chip clock is under the 16 GT s packet clock, using Xcelium"
    ) {
      simulate(
        "TlChipClock",
        new TlChipClockTestDriver,
        Seq(),
        BringupRateTestDriver.timeoutCycles
      )
    }
  }

  describe("One die measured alone with its partner dead") {
    it(
      "should meter the clocks, report no forwarded clock, run the loopback lane clean and clock its RX from its own TX clock, using Xcelium"
    ) {
      val dir = simulate(
        "PartnerDead",
        new PartnerDeadTestDriver,
        Seq("RX_APERTURE_RANDOM"),
        BringupRateTestDriver.timeoutCycles
      )
      val lines = os.read.lines(dir / "sim" / "xrun.log")
      assert(
        lines.exists(l =>
          l.contains("rx_arm_lfsr: the RX is handing over no words")
        ),
        "rx_arm_lfsr did not say that no words arrive with the partner dead"
      )
    }
  }

  describe("The PHY test clock against the packet clock between two dies") {
    it(
      "should run each of a die's PhyTest queues wrong, and flag it, with its PHY test clock 1000 ppm under the packet clock, using Xcelium"
    ) {
      simulate(
        "NearEqualPhyTestClock",
        new NearEqualPhyTestClockTestDriver,
        Seq("RX_APERTURE_RANDOM"),
        BringupRateTestDriver.timeoutCycles
      )
    }
    it(
      "should catch a PHY test clock under the packet clock on the die that has it, sending or receiving, using Xcelium"
    ) {
      val dir = simulate(
        "SlowPhyTestClock",
        new SlowPhyTestClockTestDriver,
        Seq("RX_APERTURE_RANDOM"),
        BringupRateTestDriver.timeoutCycles
      )
      // What a lab script reading the generated helpers' lines sees on die A,
      // the die with the slow clock. Its RX overflow shows in `rx_report`;
      // its TX starving must be reported by a helper too, before the run.
      val lines = os.read.lines(dir / "sim" / "xrun.log")
      val slow = lines.filter(_.contains("phy_test_clock_slow"))
      assert(
        slow.exists(_.contains("tx_send_lfsr")),
        "no generated helper on die A reported its PHY test clock under the TX packet clock"
      )
      assert(
        slow.exists(_.contains("rx_arm_lfsr")),
        "no generated helper on die A reported its PHY test clock under the RX packet clock"
      )
      // After the run, die A's own report shows its queue ran dry.
      assert(
        lines.exists(_.trim.endsWith("tx_report 31 256 1")),
        "no generated report on die A showed its TX queue running dry"
      )
    }
  }

  describe(
    "Bring-up between two dies with the PSIJ tracker on RX data lane 4 under PhyTest"
  ) {
    // As a link with the tracker ships: the tracker's tile in place of lane
    // 4's, its code following the lane's `Dctrl` count (0) once the RX clock
    // runs. The same run as above, so lane 4 must come out like the rest.
    for (r <- Seq(BringupRate(0, 0), BringupRate(2, 0)))
      it(
        s"should centre the forwarded clock, then carry a manual pattern and a clean BER run on every lane, the tracker's included, at ${r.name
            .replace('_', ' ')} using Xcelium"
      ) {
        simulate(
          s"BringupRate_psij_${r.name}",
          new BringupRateTestDriver(r),
          Seq("RX_APERTURE_RANDOM"),
          BringupRateTestDriver.timeoutCycles,
          psij = true
        )
      }
  }
}

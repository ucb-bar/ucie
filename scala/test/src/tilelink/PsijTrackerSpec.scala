package edu.berkeley.cs.uciedigital.tilelink

import org.chipsalliance.cde.config.Parameters
import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.Utils

/** The PSIJ tracker through the registers, on a link with it on RX data lane 4
  * (`SimTop` with `psij`), its TX looped back onto its RX.
  *
  * The tracker's model has no delays, so its closed loop does not track: it
  * only runs the code to a rail. So this checks that each control reaches the
  * tracker and each status comes back, and that the lane's delay line takes the
  * code, not how well the loop tracks (`PsijTrackingSpec` does that, on timed
  * models):
  *
  *   - After the UCIe reset, with no RX clock yet, the code holds at 16: the
  *     lane's delay line is on 16 taps while every other lane's is on 0.
  *   - With the RX clock running and the loop open, the code is the number of
  *     ones in the lane's `Dctrl`, up to 31, and the delay line takes as many
  *     taps. Its neighbours' lines don't move.
  *   - The raw override's code (`psijCodeRaw`) replaces the count.
  *   - `psijTrackerRst` holds the code at 16, and releases it with the RX clock
  *     stopped, as the register's notes say.
  *   - With the loop closed, the code moves the way `psijTrackerEarly` and
  *     `psijTrackerEarlyInvert` say (up when they differ), and gain 0 holds it.
  *     The gain and sign change with the loop open.
  */
class PsijTrackerTestDriver extends SVTestDriver {
  override def dumpWaves: Boolean = false
  setStimulus(
    "PsijTrackerTestDriver",
    """
begin : psij_tracker
  reg [63:0] v;
  reg [63:0] early;

  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  #20000;
  expect_code("after the UCIe reset, no RX clock", 16);

  setup_ucie();
  settle();
  expect_code("loop open, Dctrl 0", 0);
  foreach (taps_list[i]) begin
    set_rx_delay(4, taps_list[i]);
    settle();
    expect_code($sformatf("Dctrl %0d taps", taps_list[i]),
                taps_list[i] > 31 ? 31 : taps_list[i]);
  end
  // Any ones count, not only a thermometer
  write_rxctl(4, `RXCTL_DCTRL_OFS, 64'h80000101);
  settle();
  expect_code("Dctrl 80000101", 3);

  // The raw override's code in place of the count
  `WRITE_UCIE(regDrv, `PSIJ_CODE_RAW, 64'd21);
  `WRITE_UCIE(regDrv, `PSIJ_RAW_SEL, 64'h2);
  settle();
  expect_code("raw code 21", 21);
  `WRITE_UCIE(regDrv, `PSIJ_RAW_SEL, 64'h0);
  settle();
  expect_code("raw override off", 3);

  // Held at 16 in reset, released with the RX clock stopped
  `WRITE_UCIE(regDrv, `PSIJ_TRACKER_RST, 64'h1);
  settle();
  expect_code("psijTrackerRst", 16);
  set_rx_clk_en(0);
  `WRITE_UCIE(regDrv, `PSIJ_TRACKER_RST, 64'h0);
  set_rx_clk_en(1);
  settle();
  expect_code("psijTrackerRst released", 3);

  // Closed loop from 16: up when early and the sign differ, by the gain
  set_rx_delay(4, 16);
  settle();
  expect_code("loop open at 16", 16);
  `READ_UCIE(regDrv, `PSIJ_TRACKER_EARLY, early);
  $display("psij: early %0d", early[0]);
  for (int inv = 0; inv < 2; inv++) begin
    `WRITE_UCIE(regDrv, `PSIJ_TRACKER_EARLY_INVERT, inv);
    `WRITE_UCIE(regDrv, `PSIJ_TRACKER_AUTO_EN, 64'h1);
    settle();
    expect_code($sformatf("loop closed, sign %0d", inv), (early[0] ^ inv) ? 31 : 0);
    `WRITE_UCIE(regDrv, `PSIJ_TRACKER_AUTO_EN, 64'h0);
    settle();
    expect_code("loop opened", 16);
  end
  `WRITE_UCIE(regDrv, `PSIJ_TRACKER_EARLY_INVERT, 64'h0);
  `WRITE_UCIE(regDrv, `PSIJ_TRACKER_GAIN, 64'h0);
  `WRITE_UCIE(regDrv, `PSIJ_TRACKER_AUTO_EN, 64'h1);
  settle();
  expect_code("loop closed, gain 0", 16);
  `WRITE_UCIE(regDrv, `PSIJ_TRACKER_AUTO_EN, 64'h0);

  $display("TEST PASSED");
end
    """.trim,
    moduleItems = PsijTrackerTestDriver.items
  )
}

object PsijTrackerTestDriver {
  private val phy = "SimTop.harness.ucieTL.phy"

  def items: String =
    s"""
// Tap counts written to lane 4's `Dctrl`; 32 is past the tracker's top code.
int taps_list[] = '{1, 7, 16, 31, 32};

// Every update the tracker makes for several register reads: its reference is
// the RX clock divided by 16.
task automatic settle();
  #2000000;
endtask

// The tracker's code as read, the code it puts on the lane's delay line, and
// both neighbours' lines (0 taps), against `want`.
task automatic expect_code(input string what, input int want);
  reg [63:0] v;
  int line, n3, n5;
  `READ_UCIE(regDrv, `PSIJ_TRACKER_CODE, v);
  line = $$countones($phy.rxdata4.verilogBlackBox.lane.Dctrl);
  n3 = $$countones($phy.rxdata3.verilogBlackBox.Dctrl);
  n5 = $$countones($phy.rxdata5.verilogBlackBox.Dctrl);
  $$display("psij: %s: code %0d, delay line %0d taps", what, v, line);
  if (v != want || line != want || n3 != 0 || n5 != 0)
    $$fatal(1, "psij: %s: code %0d, delay line %0d taps, lanes 3 and 5 on %0d and %0d, want %0d and 0",
            what, v, line, n3, n5, want);
endtask
"""
}

/** The PSIJ trainer PLL through the registers (`SimTop` with `psij`): off, on
  * from its reset settings until `pll_lock_ungate`'s rule passes on its loop
  * code, then off again. No clock meter counts it, so the bench counts edges on
  * the `mux0` (PLL / 16) and `txData` (TX data debug lane) bumps against the
  * 100 MHz reference. The main clock is 4 GHz, so TxClk and the PLL differ. The
  * model has no canceller, so its status is only printed.
  */
class PsijPllTestDriver extends SVTestDriver {
  override def dumpWaves: Boolean = false
  override def timeoutCycles: Int = PsijPllTestDriver.timeoutCycles
  override def bypassHalfPeriodPs: Double = 125.0
  setStimulus(
    "PsijPllTestDriver",
    """
begin : psij_pll
  reg [63:0] v;
  reg [63:0] code_init;
  real t_en;
  int lo, hi;
  int n[3];
  real p[3];

  setup_ucie();
  `READ_UCIE(regDrv, `PSIJ_PLL_CODE_INIT, code_init);
  `WRITE_UCIE(regDrv, `DEBUG_MUX_SEL, `DEBUG_MUX_PSIJ_PLL_DIV16);
  `WRITE_UCIE(regDrv, `DEBUG_MUX_SEL + `DEBUG_MUX_SEL_WIDTH, `DEBUG_MUX_REF_CLK);
  expect_off("out of reset", code_init);

  // The TX data debug lane on TxClk, sending one word over and over
  `WRITE_UCIE(regDrv, `DEBUG_TXCTL_TILE, `ENABLE_TX_CTL);
  for (int i = 0; i < 16; i++)
    `WRITE_UCIE(regDrv, `DEBUG_DATA + i * `DEBUG_DATA_WIDTH, 64'h0000ffff0000ffff);
  `WRITE_UCIE(regDrv, `DEBUG_TX_MANUAL_REPEAT_PERIOD, 64'h1);
  `WRITE_UCIE(regDrv, `DEBUG_TX_DATA_MODE, `DATA_MODE_INFINITE);
  start_lane();
  count_edges(200, n, p);
  expect_rate("txData on TxClk", n[2], p[2], 200, TX_CLK_X_REF, 16);

  // Onto the PLL with the lane idle and the PLL off, then the TX dividers
  // reset, as the register's notes say
  `WRITE_UCIE(regDrv, `DEBUG_TX_FSM_RST, 64'h1);
  `WRITE_UCIE(regDrv, `TX_DEBUG_CLK_FROM_PSIJ_PLL, 64'h1);
  reset_dividers();

  // On from its reset settings, until the loop code passes the lock rule
  t_en = $realtime;
  `WRITE_UCIE(regDrv, `PSIJ_PLL_EN, 64'h1);
  psij_pll_lock(t_en, lo, hi);
  // A locked loop moves between two codes about 2 Kp apart, so a code that
  // reads the same throughout is not a lock
  if (hi <= lo) $fatal(1, "psij pll: the code read %0d throughout", lo);
  print_status();

  start_lane();
  count_edges(400, n, p);
  expect_rate("mux0, the PLL / 16", n[0], p[0], 400, 80, 16);
  expect_rate("mux1, refClk", n[1], p[1], 400, 1, 1);
  expect_rate("txData on the PLL", n[2], p[2], 400, 80, 16);
  $display("psij pll: the PLL at %0.2f MHz from mux0's mean period", 16.0e6 / p[0]);
  expect_held(lo, hi);
  `READ_UCIE(regDrv, `TX_DEBUG_FIFO_UNDERFLOW, v);
  if (v != 0) $fatal(1, "psij pll: the TX debug lane's queue ran dry");

  `WRITE_UCIE(regDrv, `PSIJ_PLL_EN, 64'h0);
  expect_off("disabled", code_init);
end
    """.trim,
    moduleItems = PsijPllTestDriver.items(bypassHalfPeriodPs)
  )
}

object PsijPllTestDriver {
  val timeoutCycles = 100000

  def items(bypassHalfPeriodPs: Double): String =
    s"""
// TxClk, the bypass pin undivided, in multiples of the 100 MHz reference.
localparam int TX_CLK_X_REF = ${math.round(5000.0 / bypassHalfPeriodPs)};

// The loop code's top: the loop clamps it to 0..143. `pll_lock_ungate` takes
// 255, which a loop railed at the top never reaches.
localparam int PSIJ_PLL_CODE_TOP = 143;

// Rising edges on mux0, mux1 and txData, and when each last rose. Each bump is
// its driver's output: nothing reads the harness's debug ports, so they are
// optimized away.
int bump_n[3] = '{0, 0, 0};
real bump_t[3] = '{0.0, 0.0, 0.0};
always @(posedge SimTop.harness.ucieTL.test.mux0_driver.verilogBlackBox.IO_signal) begin
  bump_n[0]++;
  bump_t[0] = $$realtime;
end
always @(posedge SimTop.harness.ucieTL.test.mux1_driver.verilogBlackBox.IO_signal) begin
  bump_n[1]++;
  bump_t[1] = $$realtime;
end
always @(posedge SimTop.harness.ucieTL.test.txdebug.verilogBlackBox.D2D_TX) begin
  bump_n[2]++;
  bump_t[2] = $$realtime;
end

// Each bump's rising edges over `refs` reference cycles, and its mean period
// over them.
task automatic count_edges(input int refs, output int n[3], output real p[3]);
  int n0[3];
  real t0[3];
  @(posedge ucieRefClock);
  n0 = bump_n;
  t0 = bump_t;
  repeat (refs) @(posedge ucieRefClock);
  for (int i = 0; i < 3; i++) begin
    n[i] = bump_n[i] - n0[i];
    p[i] = (n[i] > 0) ? (bump_t[i] - t0[i]) / n[i] : 0.0;
  end
endtask

// Fails unless `n` edges in `refs` reference cycles are the reference times
// `mult` / `div`, within one edge.
task automatic expect_rate(input string what, input int n, input real p,
                           input int refs, input int mult, input int div);
  $$display("psij pll: %s: %0d edges in %0d reference cycles, want %0d, mean period %0.3f ps",
           what, n, refs, refs * mult / div, p);
  if (n * div - refs * mult > div || refs * mult - n * div > div)
    $$fatal(1, "psij pll: %s: %0d edges in %0d reference cycles, want the reference x%0d/%0d",
            what, n, refs, mult, div);
endtask

// The loop code's range over one window of `PLL_LOCK_SAMPLES` reads.
task automatic code_window(output int lo, output int hi);
  reg [63:0] c;
  lo = 255;
  hi = 0;
  for (int s = 0; s < `PLL_LOCK_SAMPLES; s++) begin
    `READ_UCIE(regDrv, `PSIJ_PLL_CODE_INT, c);
    if (c < lo) lo = c;
    if (c > hi) hi = c;
  end
endtask

// `pll_lock_ungate`'s rule, which reads only PLL8's and PLL12's codes: the code
// holds within `PLL_LOCK_DITHER_CODES`, off both rails, for
// `PLL_LOCK_STABLE_WINDOWS` windows in a row. Retried as its callers do, since
// a call counts reads, not time. `lo` and `hi` are the code's range over the
// windows that passed.
task automatic psij_pll_lock(input real t_en, output int lo, output int hi);
  int wlo, whi, run;
  real tw, ts;
  for (int k = 0; k < `PLL_LOCK_RETRIES; k++) begin
    run = 0;
    for (int w = 0; w < `PLL_LOCK_WINDOWS; w++) begin
      tw = $$realtime;
      code_window(wlo, whi);
      if (run == 0) begin
        lo = wlo;
        hi = whi;
        ts = tw;
      end else begin
        if (wlo < lo) lo = wlo;
        if (whi > hi) hi = whi;
      end
      if (lo > 0 && hi < PSIJ_PLL_CODE_TOP && hi - lo <= `PLL_LOCK_DITHER_CODES)
        run++;
      else
        run = 0;
      if (run >= `PLL_LOCK_STABLE_WINDOWS) begin
        $$display("psij pll: locked, code %0d to %0d from %0.2f us after the enable, rule met at %0.2f us",
                 lo, hi, (ts - t_en) / 1.0e6, ($$realtime - t_en) / 1.0e6);
        return;
      end
    end
    $$display("psij pll: not locked %0.2f us after the enable, last window's code %0d to %0d",
             ($$realtime - t_en) / 1.0e6, wlo, whi);
  end
  $$fatal(1, "psij pll: no lock in %0d calls", `PLL_LOCK_RETRIES);
endtask

// Fails unless one more window keeps the code within the lock rule's band.
task automatic expect_held(input int lo, input int hi);
  int wlo, whi;
  code_window(wlo, whi);
  if (wlo < lo) lo = wlo;
  if (whi > hi) hi = whi;
  $$display("psij pll: still locked, code %0d to %0d", wlo, whi);
  if (lo <= 0 || hi >= PSIJ_PLL_CODE_TOP || hi - lo > `PLL_LOCK_DITHER_CODES)
    $$fatal(1, "psij pll: the code left the lock band: %0d to %0d", lo, hi);
endtask

task automatic print_status();
  reg [63:0] c, f, st, u, w0, a, b, mon;
  `READ_UCIE(regDrv, `PSIJ_PLL_CODE_INT, c);
  `READ_UCIE(regDrv, `PSIJ_PLL_CODE_FRAC, f);
  `READ_UCIE(regDrv, `PSIJ_PLL_STAGE, st);
  `READ_UCIE(regDrv, `PSIJ_PLL_U, u);
  `READ_UCIE(regDrv, `PSIJ_PLL_W0, w0);
  `READ_UCIE(regDrv, `PSIJ_PLL_A, a);
  `READ_UCIE(regDrv, `PSIJ_PLL_B, b);
  `READ_UCIE(regDrv, `PSIJ_PLL_MON, mon);
  $$display("psij pll: code %0d frac 0x%03x, stage %0d, u 0x%0x, w0 0x%0x, a 0x%0x, b 0x%0x, mon 0x%0x",
           c, f, st, u, w0, a, b, mon);
endtask

// Restarts the TX data debug lane's pattern and waits past its queue.
task automatic start_lane();
  reg [63:0] st;
  `WRITE_UCIE(regDrv, `DEBUG_TX_FSM_RST, 64'h1);
  `WRITE_UCIE(regDrv, `DEBUG_TX_EXECUTE, 64'h1);
  `READ_UCIE(regDrv, `DEBUG_TX_TEST_STATE, st);
  if (st != `TX_TEST_STATE_RUN)
    $$fatal(1, "psij pll: the TX debug lane is in state %0d, not running", st);
  #500000;
endtask

// Fails unless the code reads `code_init` and mux0 and txData are still.
task automatic expect_off(input string what, input [63:0] code_init);
  reg [63:0] c;
  int n[3];
  real p[3];
  #100000;
  `READ_UCIE(regDrv, `PSIJ_PLL_CODE_INT, c);
  count_edges(100, n, p);
  $$display("psij pll: %s: code %0d, %0d edges on mux0 and %0d on txData in 100 reference cycles",
           what, c, n[0], n[2]);
  if (c != code_init || n[0] != 0 || n[2] != 0)
    $$fatal(1, "psij pll: %s: code %0d, want %0d, and mux0 and txData still",
            what, c, code_init);
endtask
"""
}

class PsijTrackerSpec extends AnyFunSpec {
  describe("The PSIJ tracker under the registers") {
    it(
      "should take its lane's Dctrl count or the raw code, hold 16 in reset, and follow its sign and gain closed loop, using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new PsijTrackerTestDriver, psij = true),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "PsijTracker_should_take_its_lanes_Dctrl_count_using_Xcelium"
      )
    }
  }

  describe("The PSIJ trainer PLL under the registers") {
    it(
      "should lock from its reset settings, run at the reference x80 on the debug mux and the TX debug lane, and stop when disabled, using Xcelium"
    ) {
      implicit val p = Parameters.empty
      val workDir = Utils.buildRoot / "PsijPll_should_lock_using_Xcelium"
      val probe = workDir / "probe.tcl"
      os.makeDir.all(workDir)
      // No waveforms, and past the driver's own timeout.
      os.write.over(
        probe,
        s"run ${PsijPllTestDriver.timeoutCycles.toLong * 2000 + 1000000}\n"
      )
      Utils.simulate(
        new SimTop(new PsijPllTestDriver, psij = true),
        Utils.writeXrunSimScriptWith(probe),
        workDir
      )
    }
  }
}

package edu.berkeley.cs.uciedigital.tilelink

import org.scalatest.funspec.AnyFunSpec
import org.chipsalliance.cde.config.Parameters
import edu.berkeley.cs.uciedigital.Utils

/** Software and procedure ways around clocking faults: software's own RX clock
  * switch through the RX gate, strobe mode with the generated bring-up, and the
  * clock meter checks before the controller's RX crossing and PhyTest's
  * TileLink path. Each case says what it shows; the checks print their
  * evidence.
  */
object SoftwareWay {
  private def phy(d: String) = s"TwoDieSimTop.harness.die${d}_ucieTL.phy"

  /** Each die's runts into its RX dividers (after its RX clock gate) and at its
    * RX clock mux (before the gate), counted from the last release of its RX
    * dividers.
    */
  val runtCounters: String = Seq("A", "B")
    .map { d =>
      val net = s"${phy(d)}.clkDist.verilogBlackBox"
      s"""
int gate_at_release_$d = 0, mux_at_release_$d = 0;
always @(negedge ${phy(d)}.rxvalid.verilogBlackBox.RESET) begin
  gate_at_release_$d = $net.mon_gate.runts;
  mux_at_release_$d = $net.mon_mux.runts;
end
function automatic int gate_runts_$d();
  return $net.mon_gate.runts - gate_at_release_$d;
endfunction
function automatic int mux_runts_$d();
  return $net.mon_mux.runts - mux_at_release_$d;
endfunction"""
    }
    .mkString("\n")
}

/** Software's own RX clock switch, through the RX gate after the mux, as the
  * generated `repairclk_setup` and `repairclk_restore` make it (gate shut on
  * the old clock, the TX gate shut, the mux switched, both reopened), with the
  * partner's forwarded clock running at the switch back. 4 GT/s a little off 8
  * GHz, so register writes land at changing phases of the clocks.
  */
class RepairClkSwSwitchTestDriver extends TwoDieTestDriver {
  override def desiredName: String = "RepairClkSwSwitch"
  override def bypassHalfPeriodPs: Double = 62.6
  override def timeoutCycles: Int = 600000

  setStimulus(
    desiredName,
    """
begin : sw_switch
  int g0, m0;
  realtime t0;
  fork
    dieA.setup_mbinit_rate();
    dieB.setup_mbinit_rate();
  join
  fork
    dieA.seed_lfsrs();
    dieB.seed_lfsrs();
  join
  for (int round = 0; round < 6; round++) begin
    $display("== round %0d: both RX onto their own TX clocks, one capture each way", round);
    fork
      dieA.repairclk_setup();
      dieB.repairclk_setup();
    join
    fork
      dieA.repairclk_arm();
      dieB.repairclk_arm();
    join
    fork
      dieA.repairclk_send();
      dieB.repairclk_send();
    join
    fork
      dieA.repairclk_report(100 + round);
      dieB.repairclk_report(200 + round);
    join
    // A little later each round, so the switch lands at another phase
    repeat (round) #7300ps;
    if (round % 2 == 0) begin
      // A back first: its forwarded clock runs while B switches back
      dieA.repairclk_restore(0, 25, 1);
      @(posedge fwdClkAtoB) t0 = $realtime;
      repeat (8) @(posedge fwdClkAtoB);
      $display("  A's forwarded clock at B: %0.1f ps period, running as B switches back", ($realtime - t0) / 8);
      g0 = gate_runts_B();
      m0 = mux_runts_B();
      dieB.repairclk_restore(0, 25, 1);
      $display("  sw switch back on B with A's clock running: runts at B's RX mux %0d, into B's RX dividers %0d",
               mux_runts_B() - m0, gate_runts_B() - g0);
      if (gate_runts_B() - g0 != 0) $fatal(1, "a runt reached B's RX dividers across software's switch back");
    end else begin
      dieB.repairclk_restore(0, 25, 1);
      @(posedge fwdClkBtoA) t0 = $realtime;
      repeat (8) @(posedge fwdClkBtoA);
      $display("  B's forwarded clock at A: %0.1f ps period, running as A switches back", ($realtime - t0) / 8);
      g0 = gate_runts_A();
      m0 = mux_runts_A();
      dieA.repairclk_restore(0, 25, 1);
      $display("  sw switch back on A with B's clock running: runts at A's RX mux %0d, into A's RX dividers %0d",
               mux_runts_A() - m0, gate_runts_A() - g0);
      if (gate_runts_A() - g0 != 0) $fatal(1, "a runt reached A's RX dividers across software's switch back");
    end
    traffic();
  end
  $display("  runts into the RX dividers since they last left reset: A %0d, B %0d (at the muxes A %0d, B %0d)",
           gate_runts_A(), gate_runts_B(), mux_runts_A(), mux_runts_B());
  if (gate_runts_A() != 0 || gate_runts_B() != 0) $fatal(1, "a runt reached the RX dividers");
end
""".trim,
    dieItems = RepairClkTestDriver.dieItems,
    topItems = RepairClkTestDriver.topItems + SoftwareWay.runtCounters
  )
}

/** TileLink over PhyTest's mainband, with no controller, at 16 GT/s (bypass /
  * 1) or 4 GT/s (/ 4), die B's chip clock `slowPct` % under 500 MHz. Software's
  * check before `tl` mode: each die's RX divided clock meter against the meter
  * window (the chip clock), which must read below the window by a margin. The
  * bench counts the words the TL RX queue refuses (observed, not forced) next
  * to `UCIE_TL_RX_FIFO_OVERFLOW`, then runs TileLink both ways and reports what
  * software sees: clean, a wrong read, or a hang.
  */
class TlMeterCheckTestDriver(
    slowPct: Double,
    div: Int,
    coarse: Int,
    taps: Int,
    idleUs: Int,
    traffic: Boolean,
    tag: String
) extends TwoDieTestDriver {
  override def desiredName: String = s"TlMeterCheck_$tag"
  override def chipBHalfPeriodPs: Option[Double] =
    Some(1000.0 * (1.0 + slowPct / 100.0))
  override def digitalBypassHalfPeriodPs: Double = 625.0
  override def refClockRunning: Boolean = false
  override def sidebandBypassRunning: Boolean = false
  override def queueDepth: Option[Int] = Some(16)
  override def timeoutCycles: Int = BringupRateTestDriver.timeoutCycles

  private def q(d: String) =
    s"TwoDieSimTop.harness.die${d}_ucieTL.${TlMeterCheck.rxTlFifoPath}"

  setStimulus(
    desiredName,
    s"""
begin : tl_meter_check
  reg [63:0] ma, mb, oa, ob;
  int bad;
  bit hung, done_a, done_b;
  realtime t0;
  $$display("== TileLink over PhyTest's mainband, bypass / ${1 << div}, die B's chip clock $slowPct %% slow");
  fork
    dieA.setup_ucie();
    dieB.setup_ucie();
  join
  fork
    dieA.bm_set_rate(3, $div);
    dieB.bm_set_rate(3, $div);
  join
  fork
    dieA.bm_set_phase($coarse, $taps);
    dieB.bm_set_phase($coarse, $taps);
  join
  // Software's check before tl mode
  fork
    dieA.f_meter(`CLK_METER_RX_DIV, ma);
    dieB.f_meter(`CLK_METER_RX_DIV, mb);
  join
  $$display("  tl rule: RX_DIV meter A %0d, B %0d against the window %0d: A %s, B %s",
            ma, mb, `CLK_METER_WINDOW_CYCLES,
            (ma * 1000 <= `CLK_METER_WINDOW_CYCLES * 996) ? "allowed" : "refused",
            (mb * 1000 <= `CLK_METER_WINDOW_CYCLES * 996) ? "allowed" : "refused");
  fork
    dieA.bm_tl_select();
    dieB.bm_tl_select();
  join
  fork
    dieA.bm_tl_credits();
    dieB.bm_tl_credits();
  join
  tl_lost_a = 0;
  tl_lost_b = 0;
  #${idleUs}us;
  $$display("  after $idleUs us in tl mode: TL RX words refused A %0d, B %0d", tl_lost_a, tl_lost_b);
""" + (if (traffic) s"""
  bad = 0;
  done_a = 0;
  done_b = 0;
  fork
    begin
      reg [63:0] rd;
      for (int i = 0; i < 32; i++) dieA.bm_mb_write(64'h8 * i, 64'ha5a5000000000000 + i);
      for (int i = 0; i < 32; i++) begin
        dieA.bm_mb_read(64'h8 * i, rd);
        if (rd !== 64'ha5a5000000000000 + i) begin
          bad++;
          $$display("  A read back %h from B's word %0d", rd, i);
        end
      end
      $$display("  %0.3f us: A's 32 writes and reads done", $$realtime / 1e6);
      done_a = 1;
    end
    begin
      reg [63:0] rd;
      for (int i = 0; i < 32; i++) dieB.bm_mb_write(64'h8 * i, 64'h5a5a000000000000 + i);
      for (int i = 0; i < 32; i++) begin
        dieB.bm_mb_read(64'h8 * i, rd);
        if (rd !== 64'h5a5a000000000000 + i) begin
          bad++;
          $$display("  B read back %h from A's word %0d", rd, i);
        end
      end
      $$display("  %0.3f us: B's 32 writes and reads done", $$realtime / 1e6);
      done_b = 1;
    end
  join_none
  t0 = $$realtime;
  while (!(done_a && done_b) && $$realtime - t0 < 200e6) #1000;
  hung = !(done_a && done_b);
  $$display("  TileLink traffic: %0d wrong reads, %s; TL RX words refused A %0d, B %0d",
            bad, hung ? "HUNG (some access never completed)" : "every access completed", tl_lost_a, tl_lost_b);
"""
       else "") + s"""
  dieA.bm_tl_overflow(oa);
  dieB.bm_tl_overflow(ob);
  $$display("  UCIE_TL_RX_FIFO_OVERFLOW A %0d, B %0d", oa, ob);
end
""",
    dieItems = BringupMeasurementDriver.dieItems + BringupBoard.tlDieItems +
      TlMeterCheck.dieItems,
    topItems = s"""
// Words refused once the queue has been ready since its last reset (the
// reset handshake's own refusals are the datapath reset's expected loss)
int tl_lost_a = 0, tl_lost_b = 0;
bit tl_primed_a = 0, tl_primed_b = 0;
always @(posedge ${q("A")}.io_enq_clock)
  if (${q("A")}.io_enq_reset) tl_primed_a = 0;
  else begin
    if (tl_primed_a && ${q("A")}.io_enq_valid && !${q("A")}.io_enq_ready) begin
      if (tl_lost_a == 0) $$display("  %0.3f us: A's TL RX queue refuses its first word", $$realtime / 1e6);
      tl_lost_a++;
    end
    if (${q("A")}.io_enq_ready) tl_primed_a = 1;
  end
always @(posedge ${q("B")}.io_enq_clock)
  if (${q("B")}.io_enq_reset) tl_primed_b = 0;
  else begin
    if (tl_primed_b && ${q("B")}.io_enq_valid && !${q("B")}.io_enq_ready) begin
      if (tl_lost_b == 0) $$display("  %0.3f us: B's TL RX queue refuses its first word", $$realtime / 1e6);
      tl_lost_b++;
    end
    if (${q("B")}.io_enq_ready) tl_primed_b = 1;
  end
"""
  )
}

object TlMeterCheck {

  /** The TL RX queue's instance under `UcieTL`, in the elaborated design. */
  val rxTlFifoPath: String = "rxTlFifo"

  val dieItems: String = """
// A clock meter's raw count, after four windows.
task automatic f_meter(input [63:0] reg_addr, output reg [63:0] v);
  repeat (4 * `CLK_METER_WINDOW_CYCLES) @(posedge digitalClock);
  `READ_UCIE(regDrv, reg_addr, v);
endtask
"""
}

/** Each die's RX divided clock meter in ACTIVE, against the window: software's
  * clock check for the controller's RX crossing.
  */
object RxCrossingMeter {
  val afterTraffic: String = """
  begin
    reg [63:0] ma, mb, wa;
    #10us;
    dieA.read_reg(`CLK_METER_RX_DIV, ma);
    dieB.read_reg(`CLK_METER_RX_DIV, mb);
    $display("  rx crossing rule: RX_DIV meter in ACTIVE A %0d, B %0d against the window %0d (each die's chip clock): A %s, B %s",
             ma, mb, `CLK_METER_WINDOW_CYCLES,
             (ma <= `CLK_METER_WINDOW_CYCLES + 1) ? "allowed" : "refused",
             (mb <= `CLK_METER_WINDOW_CYCLES + 1) ? "allowed" : "refused");
  end
"""
}

class SoftwareWaySpec extends AnyFunSpec {
  implicit val p: Parameters = Parameters.empty
  def logOf(dir: os.Path) = os.read.lines(dir / "sim" / "xrun.log")
  // A control shows the failure a software way avoids, on this RTL, so it is
  // registered as ignored; run it by hand to see the failure.
  def register(control: Boolean, title: String)(body: => Unit): Unit =
    if (control) ignore(title)(body) else it(title)(body)
  def show(lines: Seq[String], keys: String*) =
    lines.filter(l => keys.exists(l.contains)).foreach(println)

  describe("Software's own RX clock switch through the gate after the mux") {
    it(
      "should let no runt into a running RX divider across repairclk_restore with the partner's clock running, using Xcelium"
    ) {
      val dir = ClkTreeFaults.simulate(
        new TwoDieSimTop(
          new RepairClkSwSwitchTestDriver,
          channelDelayPs = 40.0
        ),
        Utils.buildRoot / "SwWay_RepairClkSwSwitch",
        600000L * 2000 + 1000000
      )
      val lines = logOf(dir)
      show(
        lines,
        "sw switch",
        "runts",
        "clktree:",
        "forwarded clock at",
        "repairclk_lane"
      )
      assert(lines.exists(_.contains("TEST PASSED")))
    }
  }

  describe("The controller on the clock tree fault model, software ways") {
    val words = Codegen.strobePostambleWords
    val late = "  check_no_late_runts();\n"
    for (
      (name, cfg) <- Seq(
        // The generated bring-up with strobe mode at exactly 8 GHz: the clocks
        // stay gated until the controller has the lanes, so the hand-over
        // cuts no pulse, and the clock is parked as the controller leaves
        // LINKSPEED
        "strobe, generated, 8 GHz" ->
          TwoDieBringup(
            "sw_strobe_generated_8",
            generated = true,
            strobeWords = Some(words),
            atEnd = late
          )
      )
    ) {
      val title =
        s"should report the runts into running RX dividers, $name, using Xcelium"
      def body(): Unit = {
        val lines = logOf(ClkTreeController.simulate(cfg))
        show(lines, "clktree:", "PHYRETRAIN entries", "Runtime Link Test")
        assert(lines.exists(_.contains("TEST PASSED")))
      }
      it(title)(body())
    }
  }

  describe("The controller's RX crossing with the clock meter check") {
    for (
      (name, cfg) <- Seq(
        // Die B's chip clock 20 % slow: the meter rule refuses it
        "die B at 400 MHz" -> TwoDieBringup(
          "sw_rx_crossing_meter_400",
          dieBChipMhz = Some(400.0),
          writeBurst = Some(512),
          expectRxOverflowB = true,
          afterTraffic = RxCrossingMeter.afterTraffic
        ),
        // A stream long enough that die B 1 % slow overflows the crossing:
        // frames arrive at die A's chip clock until the credits run out, so the
        // queue grows at the offset. This RTL reports it (Uncorrectable Error
        // Status bit 2) and the link comes back after both controllers restart
        "4000 writes, die B at 495 MHz, loss expected" -> TwoDieBringup(
          "sw_rx_crossing_stream4000_495_expected",
          dieBChipMhz = Some(495.0),
          writeBurst = Some(4000),
          expectRxOverflowB = true,
          afterTraffic = RxCrossingMeter.afterTraffic
        ),
        // Its control at equal chip clocks
        "4000 writes, equal chip clocks" -> TwoDieBringup(
          "sw_rx_crossing_stream4000_equal",
          writeBurst = Some(4000),
          afterTraffic = RxCrossingMeter.afterTraffic
        )
      )
    )
      it(s"should show the meter rule and the stream, $name, using Xcelium") {
        ControllerTwoDieSpec.simulate(cfg)
        val lines =
          logOf(Utils.buildRoot / s"ControllerTwoDie_${cfg.name}")
        show(
          lines,
          "rx crossing rule",
          "stream",
          "uncorrectable",
          "chipFacing RX queue"
        )
        assert(lines.exists(_.contains("rx crossing rule")))
      }
  }

  describe("TileLink over PhyTest with the clock meter check") {
    for (
      (slow, div, c, t, idle, trf, tag) <- Seq(
        (0.5, 0, 0, 34, 10, true, "16G_0p5"),
        (0.05, 0, 0, 34, 90, false, "16G_0p05"),
        (0.5, 2, 4, 20, 10, true, "4G_0p5")
      )
    )
      // At 16 GT/s and 0.5 % the meter rule (bring-up guide limitation 14)
      // refuses `tl`; the case goes on without it to show what software sees,
      // a TileLink access that never completes, which ends the run.
      register(
        tag == "16G_0p5",
        s"should show the meter rule and what software sees, $tag, using Xcelium"
      ) {
        val workDir = Utils.buildRoot / s"SwWay_TlMeterCheck_$tag"
        val probe = workDir / "probe.tcl"
        os.makeDir.all(workDir)
        os.write.over(
          probe,
          s"run ${BringupRateTestDriver.timeoutCycles.toLong * 2000 + 1000000}\n"
        )
        Utils.simulate(
          new TwoDieSimTop(
            new TlMeterCheckTestDriver(slow, div, c, t, idle, trf, tag),
            channelDelayPs = BringupMeasurementDriver.channelDelayPs
          ),
          Utils.writeXrunSimScriptWith(probe),
          workDir
        )
        val lines = logOf(workDir)
        show(
          lines,
          "tl rule",
          "TL RX",
          "TileLink traffic",
          "read back",
          "done",
          "OVERFLOW"
        )
        assert(lines.exists(_.contains("TEST PASSED")))
        // Die B's flag reports the words its queue refused; die A's, on its
        // own timebase, stays clear
        val flags =
          if (tag == "16G_0p05") "UCIE_TL_RX_FIFO_OVERFLOW A 0, B 1"
          else "UCIE_TL_RX_FIFO_OVERFLOW A 0, B 0"
        assert(lines.exists(_.contains(flags)), s"expected $flags")
      }
  }
}

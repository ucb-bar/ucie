package edu.berkeley.cs.uciedigital.phy.macros

import chisel3._
import chisel3.experimental.{DoubleParam, ExtModule}
import chisel3.util.HasBlackBoxResource
import org.chipsalliance.cde.config.Parameters
import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.Utils

// The delivered `dcc.v`, with one lane's input duty cycle,
// actuator step and comparator offset.
class DccModel(dutyIn: Double, step: Double, offset: Double)
    extends BlackBox(
      Map(
        "DUTY_IN" -> DoubleParam(dutyIn),
        "STEP" -> DoubleParam(step),
        "OFFSET" -> DoubleParam(offset)
      )
    )
    with HasBlackBoxResource {
  val io = IO(new Bundle {
    val vin = Input(Bool())
    val vout = Output(Bool())
    val en_n = Input(UInt(Dcc.PullDownSwitches.W))
    val en_p_b = Input(UInt(Dcc.PullUpSwitches.W))
    val cap_sel = Input(UInt(2.W))
    val cap_sel_b = Input(UInt(2.W))
    val sense_en = Input(Bool())
    val sense_en_b = Input(Bool())
    val rdac_code = Input(UInt(Dcc.RdacWidth.W))
    val cmp_swap = Input(Bool())
    val cmp_swap_b = Input(Bool())
    val cmp_clk = Input(Bool())
    val cmp_q = Output(Bool())
  })
  override val desiredName = "dcc"
  addResource("/vsrc/dcc.v")
}

object DccBench {
  // Per lane: input duty cycle (%), actuator step (% per switch), comparator
  // offset (% of the supply), and clock group.
  val lanes = Seq(
    (50.0, 0.15, 0.0, 0),
    (46.2, 0.15, 2.5, 0),
    (54.7, 0.30, -3.1, 0),
    (43.0, 0.12, 0.8, 1),
    (57.5, 0.15, -1.4, 1),
    (49.4, 0.25, 4.0, 1)
  )
  val n = lanes.length
}

// Clock, reset, register settings and the checks. The PHY test clock is 1 GHz;
// each clock group's divided clock toggles a flop every 2 ns while it runs.
class DccBench extends ExtModule {
  import DccBench._
  val clock = IO(Output(Clock()))
  val reset = IO(Output(Bool()))
  val mode = IO(Output(UInt(DccMode.Width.W)))
  val start = IO(Output(Bool()))
  val laneMask = IO(Output(UInt(n.W)))
  val toggle = IO(Output(UInt(2.W)))
  val olCode = IO(Output(UInt(Dcc.CodeWidth.W)))
  val olRdac = IO(Output(UInt(Dcc.RdacWidth.W)))
  val olSwap = IO(Output(Bool()))
  val olSense = IO(Output(Bool()))
  val olCmpClk = IO(Output(Bool()))
  val busy = IO(Input(Bool()))
  val calibrated = IO(Input(UInt(n.W)))
  val code = IO(Input(Vec(n, UInt(Dcc.CodeWidth.W))))
  val rdac = IO(Input(Vec(n, UInt(Dcc.RdacWidth.W))))

  private def arr(xs: Seq[Double]) = xs.map(x => f"$x%.4f").mkString(", ")
  private val ports =
    (0 until n)
      .map(i => s"input [7:0] code_$i, input [6:0] rdac_$i")
      .mkString(",\n")
  val drift = IO(Output(Vec(n, UInt(8.W))))
  private val driftPorts =
    (0 until n).map(i => s"output [7:0] drift_$i").mkString(",\n")
  private val driftAssigns =
    (0 until n).map(i => s"assign drift_$i = drift[$i];").mkString("\n")
  // SystemVerilog can't index instances with a variable: one case per lane.
  private def caseFn(ret: String, name: String, body: Int => String) =
    s"function automatic $ret $name(int i);\n  case (i)\n" +
      (0 until n).map(i => s"    $i: return ${body(i)};").mkString("\n") +
      "\n  endcase\nendfunction"
  private def lane(i: Int) = s"DccBenchHarness.lane_$i"
  private val laneRefs = Seq(
    caseFn("real", "lane_duty", i => s"${lane(i)}.duty"),
    caseFn("bit", "lane_sense", i => s"${lane(i)}.sense_en"),
    caseFn("bit", "lane_cmp_clk", i => s"${lane(i)}.cmp_clk"),
    caseFn("bit", "lane_swap", i => s"${lane(i)}.cmp_swap"),
    caseFn("int", "lane_rdac", i => s"${lane(i)}.rdac_code"),
    caseFn("int", "res_code", i => s"$$signed(code_$i)"),
    caseFn("int", "res_rdac", i => s"rdac_$i"),
    "task automatic force_filter(int i, bit on);\n  case (i)\n" +
      (0 until n)
        .map(i =>
          s"    $i: if (on) force ${lane(i)}.filter = 0.0; else release ${lane(i)}.filter;"
        )
        .mkString("\n") + "\n  endcase\nendtask"
  ).mkString("\n\n")

  setInline(
    "DccBench.sv",
    s"""
module DccBench(
  output reg clock,
  output reg reset,
  output reg [1:0] mode,
  output reg start,
  output reg [${n - 1}:0] laneMask,
  output reg [1:0] toggle,
  output reg [7:0] olCode,
  output reg [6:0] olRdac,
  output reg olSwap,
  output reg olSense,
  output reg olCmpClk,
  input busy,
  input [${n - 1}:0] calibrated,
$ports,
$driftPorts
);
  timeunit 1ps;
  timeprecision 1fs;

  localparam integer N = $n;
  localparam real DUTY [N] = '{${arr(lanes.map(_._1))}};
  localparam real STEP [N] = '{${arr(lanes.map(_._2))}};
  localparam real OFS [N] = '{${arr(lanes.map(_._3))}};
  localparam int GROUP [N] = '{${lanes.map(_._4).mkString(", ")}};
  // Switches forced off on top of the controller's code, per lane: + pull-down
  // (raises the duty cycle), - pull-up. Stands in for drift.
  int drift [N];
  bit running [2];
$driftAssigns


  initial begin clock = 0; forever #500 clock = ~clock; end
  initial begin
    toggle = 0;
    running[0] = 1; running[1] = 1;
    forever begin
      #2000;
      if (running[0]) toggle[0] = ~toggle[0];
      if (running[1]) toggle[1] = ~toggle[1];
    end
  end

  // The lane's held duty cycle: its result code plus any drift.
  function automatic real heldDuty(int i);
    return DUTY[i] + STEP[i] * (res_code(i) + drift[i]);
  endfunction

  task automatic checkLocked(string what);
    for (int i = 0; i < N; i++) begin
      real d = heldDuty(i);
      // Code nearest 50%, and the RDAC the offset searches should settle on.
      real ideal = (50.0 - DUTY[i]) / STEP[i] - drift[i];
      real rIdeal = 63.0 - OFS[i] / (100.0 / 128.0);
      $$display("%s lane %0d: code %0d (ideal %.2f), held duty %.3f%%, RDAC %0d (ideal %.2f)",
                what, i, res_code(i), ideal, d, res_rdac(i), rIdeal);
      if (d > 50.0 + 1.5 * STEP[i] || d < 50.0 - 1.5 * STEP[i])
        $$fatal(1, "%s: lane %0d held at %.3f%%, more than 1.5 steps from 50%%", what, i, d);
      if ($$itor(res_rdac(i)) > rIdeal + 1.5 || $$itor(res_rdac(i)) < rIdeal - 1.5)
        $$fatal(1, "%s: lane %0d RDAC %0d, expected %.2f", what, i, res_rdac(i), rIdeal);
    end
  endtask

  task automatic waitIdle(string what, longint limit);
    longint t0 = $$time;
    @(posedge clock);
    while (busy) begin
      @(posedge clock);
      if ($$time - t0 > limit) $$fatal(1, "%s: still busy after %0d ps", what, limit);
    end
  endtask

  task automatic waitAllCalibrated(string what, longint limit);
    longint t0 = $$time;
    while (calibrated != {N{1'b1}}) begin
      @(posedge clock);
      if ($$time - t0 > limit) $$fatal(1, "%s: lanes %b calibrated after %0d ps", what, calibrated, limit);
    end
  endtask

  task automatic pulseStart();
    @(negedge clock) start = 1;
    @(negedge clock) start = 0;
  endtask

  // Stops a group's clock: its divided clock stops toggling, and its lanes'
  // filters, still connected until the controller notices, see a dead clock.
  task automatic gate(int g, longint length);
    running[g] = 0;
    for (int i = 0; i < N; i++) if (GROUP[i] == g) force_filter(i, 1);
    #(length);
    for (int i = 0; i < N; i++) if (GROUP[i] == g) force_filter(i, 0);
    running[g] = 1;
  endtask

$laneRefs

  // The harness turns lane i's top `d` switches off on top of the
  // controller's code.
  task automatic setDrift(int i, int d);
    drift[i] = d;
  endtask

  // Checked continuously: a lane whose group's clock has been stopped for
  // more than the detection time must not be sensing or clocking its
  // comparator.
  longint stoppedAt [2];
  always @(running[0] or running[1]) for (int g = 0; g < 2; g++) if (!running[g]) stoppedAt[g] = $$time;
  always @(posedge clock)
    for (int i = 0; i < N; i++)
      if (!running[GROUP[i]] && $$time - stoppedAt[GROUP[i]] > 100000 && (lane_sense(i) || lane_cmp_clk(i)))
        $$fatal(1, "lane %0d still sensing %0d ps after its clock stopped", i, $$time - stoppedAt[GROUP[i]]);

  initial begin
    reset = 1; mode = 0; start = 0; laneMask = {N{1'b1}};
    olCode = 0; olRdac = 63; olSwap = 0; olSense = 0; olCmpClk = 0;
    for (int i = 0; i < N; i++) drift[i] = 0;
    #20000 reset = 0;
    #10000;

    // 1. Open loop: the registers reach the pins.
    olCode = 8'sd5; olRdac = 40; olSwap = 1; olSense = 1; olCmpClk = 1;
    #10000;
    for (int i = 0; i < N; i++) begin
      automatic real want = DUTY[i] + 5 * STEP[i];
      if (lane_duty(i) > want + 1e-6 || lane_duty(i) < want - 1e-6)
        $$fatal(1, "open loop: lane %0d duty %.3f, expected %.3f", i, lane_duty(i), want);
      if (lane_rdac(i) != 40 || !lane_swap(i) || !lane_sense(i) || !lane_cmp_clk(i))
        $$fatal(1, "open loop: lane %0d pins don't follow the registers", i);
    end
    olCode = -8'sd7; olCmpClk = 0;
    #10000;
    for (int i = 0; i < N; i++) begin
      automatic real want = DUTY[i] - 7 * STEP[i];
      if (lane_duty(i) > want + 1e-6 || lane_duty(i) < want - 1e-6 || lane_cmp_clk(i))
        $$fatal(1, "open loop: lane %0d duty %.3f, expected %.3f", i, lane_duty(i), want);
    end
    $$display("open loop: pins follow the registers");

    // 2. Calibrate once.
    mode = 1;
    pulseStart();
    waitIdle("once", 400_000_000);
    checkLocked("once");

    // 3. Once more, with each group's clock stopped partway through.
    for (int i = 0; i < N; i++) setDrift(i, (i % 2) ? 5 : -4);
    pulseStart();
    fork
      waitIdle("once, gated", 800_000_000);
      begin
        #30_000_000 gate(0, 3_000_000);
        #90_000_000 gate(1, 7_000_000);
        #20_000_000 gate(0, 500_000);
      end
    join_any
    waitIdle("once, gated", 800_000_000);
    checkLocked("once, gated");

    // 4. Continuous: lock, then track drift.
    mode = 2;
    pulseStart();
    waitAllCalibrated("continuous", 800_000_000);
    checkLocked("continuous");
    setDrift(1, 11);
    setDrift(4, -9);
    // Two rounds of re-calibration.
    #400_000_000;
    checkLocked("continuous, drift");

    // 5. Continuous, through random clock stops, with fresh drift to track.
    setDrift(0, 7);
    setDrift(5, -6);
    for (int k = 0; k < 40; k++) begin
      #($$urandom_range(20_000_000, 2_000_000));
      gate($$urandom_range(1, 0), $$urandom_range(6_000_000, 200_000));
    end
    #400_000_000;
    checkLocked("continuous, gated");

    $$display("TEST PASSED");
    $$finish;
  end
endmodule
"""
  )
}

class DccBenchHarness extends RawModule {
  import DccBench._
  val bench = Module(new DccBench)
  val ctl = withClockAndReset(bench.clock, bench.reset) {
    Module(new DccController(lanes.map(_._4)))
  }
  ctl.suggestName("ctl")
  ctl.io.mode := bench.mode
  ctl.io.start := bench.start
  ctl.io.laneMask := bench.laneMask
  val params = Wire(new DccCalParams)
  params := DccCalParams.default
  params.timing.trackInterval := 256.U
  ctl.io.params := params
  ctl.io.band := 0.U
  ctl.io.groupToggle := bench.toggle.asBools
  for (i <- 0 until n) {
    val ol = ctl.io.openLoop(i)
    ol.code := bench.olCode.asSInt
    ol.band := 0.U
    ol.rdac := bench.olRdac
    ol.swap := bench.olSwap
    ol.senseEn := bench.olSense
    ol.cmpClk := bench.olCmpClk
    val (duty, step, offset, _) = lanes(i)
    val m = Module(new DccModel(duty, step, offset))
    m.suggestName(s"lane_$i")
    val pins = ctl.io.pins(i)
    val (enN, enPB, capSel) = Dcc.decode(pins.code, pins.band)
    m.io.vin := false.B
    // Drift: the top `d` pull-down switches (d > 0) or pull-up switches
    // (d < 0) forced off.
    val d = bench.drift(i).asSInt
    val down = Mux(d > 0.S, d.asUInt, 0.U)
    val up = Mux(d < 0.S, (-d).asUInt, 0.U)
    m.io.en_n := enN & ~VecInit(
      (0 until Dcc.PullDownSwitches).map(k =>
        (Dcc.PullDownSwitches - 1 - k).U < down
      )
    ).asUInt
    m.io.en_p_b := enPB | VecInit(
      (0 until Dcc.PullUpSwitches).map(k => (Dcc.PullUpSwitches - 1 - k).U < up)
    ).asUInt
    m.io.cap_sel := capSel
    m.io.cap_sel_b := ~capSel
    m.io.sense_en := pins.senseEn
    m.io.sense_en_b := !pins.senseEn
    m.io.rdac_code := pins.rdac
    m.io.cmp_swap := pins.swap
    m.io.cmp_swap_b := !pins.swap
    m.io.cmp_clk := pins.cmpClk
    ctl.io.cmpQ(i) := m.io.cmp_q
    bench.code(i) := ctl.io.resultCode(i).asUInt
    bench.rdac(i) := ctl.io.resultRdac(i)
  }
  bench.busy := ctl.io.busy
  bench.calibrated := ctl.io.calibrated
}

class DccSpec extends AnyFunSpec {
  describe("DccController") {
    it(
      "should lock every lane to 50%, track drift, and ride through clock stops against the delivered dcc model using Xcelium"
    ) {
      implicit val p = Parameters.empty
      val workDir =
        Utils.buildRoot / "DccController_should_lock_track_and_ride_through_clock_stops"
      // About 1.6 ms of simulated time, past `probe.tcl`'s 200 us, and with
      // no waveform dump: run to the bench's `$finish`.
      val run = workDir / "run.tcl"
      os.makeDir.all(workDir)
      os.write.over(run, "run\nexit\n")
      Utils.simulate(
        new DccBenchHarness,
        Utils.writeXrunSimScriptWith(run),
        workDir
      )
    }
  }
}

package edu.berkeley.cs.uciedigital.phy.macros

import chisel3._
import chisel3.experimental.{DoubleParam, ExtModule}
import chisel3.util.HasBlackBoxResource
import org.chipsalliance.cde.config.Parameters
import org.scalatest.funspec.AnyFunSpec
import _root_.circt.stage.ChiselStage

import edu.berkeley.cs.uciedigital.Utils
import edu.berkeley.cs.uciedigital.phy.Phy

// The corrector's model, `dcc.v`, with one lane's input duty cycle,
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

object DccLoopBench {
  // Per lane: input duty cycle (%), actuator step (% per switch) and
  // comparator offset (% of the supply). The first calibrates up, the second
  // down, and the third tracks drift.
  val lanes = Seq(
    (46.2, 0.15, 2.5),
    (54.7, 0.30, -3.1),
    (48.5, 0.15, 0.0)
  )
  val n = lanes.length
  // `dcc_cal`'s TRACK_EVERY: cycles of `clk` from a tracking round to the next.
  val trackEvery = 8192
}

// Clock, reset, the controllers' inputs, drift, and the checks. The PHY test
// clock is 1 GHz.
//
//   1. In reset: code 0, every switch on, nothing running.
//   2. Mode 0: `code` takes `code_in`, clamped, one cycle later, and the
//      enables take `code` one cycle after that. `cap_sel` takes `band` one
//      cycle after it.
//   3. Mode 1: `calibrating` rises two cycles after `mode`, and falls with
//      each lane within one and a half steps of 50%. The code then holds with
//      the comparator stopped.
//   4. Mode 2: a lane tracks drift back to near 50%, a code at a time.
//   5. Mode 3: with `vin_gated` high nothing runs and the code holds, drift or
//      not; once it falls, tracking resumes.
//   6. Mode 0 again: the code is `code_in` at once.
//   7. Modes 5 to 7 act as 0.
//   8. Mode 4: the sensing path follows the inputs, and a sweep of the RDAC
//      with one-cycle `ovr_cmp_clk` pulses, straight and swapped, reads each
//      lane's duty cycle and comparator offset from `cmp_dec` to within an
//      RDAC step. Mode 0 then holds the RDAC, and a move from mode 4 with
//      `cmp_clk` left high calibrates to `rdac_code_in`.
class DccLoopStimulus extends ExtModule {
  import DccLoopBench._
  val clk = IO(Output(Clock()))
  val rst_n = IO(Output(Bool()))
  val mode = IO(Output(UInt(DccMode.Width.W)))
  val code_in = IO(Output(UInt(Dcc.CodeWidth.W)))
  val band = IO(Output(UInt(Dcc.BandWidth.W)))
  val rdac_code_in = IO(Output(UInt(Dcc.RdacWidth.W)))
  val vin_gated = IO(Output(Bool()))
  val ovr_sense_en = IO(Output(Bool()))
  val ovr_cmp_swap = IO(Output(Bool()))
  val ovr_cmp_clk = IO(Output(Bool()))
  val drift = IO(Output(Vec(n, UInt(8.W))))
  val en_n = IO(Input(Vec(n, UInt(Dcc.PullDownSwitches.W))))
  val en_p_b = IO(Input(Vec(n, UInt(Dcc.PullUpSwitches.W))))
  val cap_sel = IO(Input(Vec(n, UInt(2.W))))
  val code = IO(Input(Vec(n, UInt(Dcc.CodeWidth.W))))
  val calibrating = IO(Input(Vec(n, Bool())))
  val tracking = IO(Input(Vec(n, Bool())))
  val cmp_clk = IO(Input(Vec(n, Bool())))
  val sense_en = IO(Input(Vec(n, Bool())))
  val rdac_code = IO(Input(Vec(n, UInt(Dcc.RdacWidth.W))))
  val cmp_swap = IO(Input(Vec(n, Bool())))
  val cmp_dec = IO(Input(Vec(n, Bool())))

  private def arr(xs: Seq[Double]) = xs.map(x => f"$x%.4f").mkString(", ")
  private def ports(dir: String, width: Int, name: String) =
    (0 until n)
      .map(i => s"  $dir [${width - 1}:0] ${name}_$i")
      .mkString(",\n")
  // SystemVerilog can't index ports by a variable: one case per lane.
  private def caseFn(ret: String, name: String, port: String) =
    s"function automatic $ret $name(int i);\n  case (i)\n" +
      (0 until n).map(i => s"    $i: return ${port}_$i;").mkString("\n") +
      "\n  endcase\nendfunction"

  setInline(
    "DccLoopStimulus.sv",
    s"""
module DccLoopStimulus(
  output reg clk,
  output reg rst_n,
  output reg [${DccMode.Width - 1}:0] mode,
  output reg [7:0] code_in,
  output reg [1:0] band,
  output reg [6:0] rdac_code_in,
  output reg vin_gated,
  output reg ovr_sense_en,
  output reg ovr_cmp_swap,
  output reg ovr_cmp_clk,
${ports("output", 8, "drift")},
${ports("input", 83, "en_n")},
${ports("input", 79, "en_p_b")},
${ports("input", 2, "cap_sel")},
${ports("input", 8, "code")},
${ports("input", 1, "calibrating")},
${ports("input", 1, "tracking")},
${ports("input", 1, "cmp_clk")},
${ports("input", 1, "sense_en")},
${ports("input", 7, "rdac_code")},
${ports("input", 1, "cmp_swap")},
${ports("input", 1, "cmp_dec")}
);
  timeunit 1ps;
  timeprecision 1fs;

  localparam integer N = $n;
  localparam real DUTY [N] = '{${arr(lanes.map(_._1))}};
  localparam real STEP [N] = '{${arr(lanes.map(_._2))}};
  localparam real OFFSET [N] = '{${arr(lanes.map(_._3))}};
  // Pull-down switches forced off (+) or pull-up switches (-), on top of the
  // controller's code.
  integer drift [N];
${(0 until n).map(i => s"  assign drift_$i = drift[$i];").mkString("\n")}

${caseFn("logic [82:0]", "lane_en_n", "en_n")}
${caseFn("logic [78:0]", "lane_en_p_b", "en_p_b")}
${caseFn("logic [1:0]", "lane_cap_sel", "cap_sel")}
${caseFn("int", "lane_code_u", "code")}
${caseFn("bit", "lane_calibrating", "calibrating")}
${caseFn("bit", "lane_tracking", "tracking")}
${caseFn("bit", "lane_cmp_clk", "cmp_clk")}
${caseFn("bit", "lane_sense", "sense_en")}
${caseFn("int", "lane_rdac", "rdac_code")}
${caseFn("bit", "lane_swap", "cmp_swap")}
${caseFn("bit", "lane_dec", "cmp_dec")}

  function automatic int lane_code(int i);
    return $$signed(8'(lane_code_u(i)));
  endfunction
  function automatic int clamp(int c);
    return c > ${Dcc.CodeMax} ? ${Dcc.CodeMax} : c < ${Dcc.CodeMin} ? ${Dcc.CodeMin} : c;
  endfunction
  // A lane's duty cycle, from its code and drift.
  function automatic real duty(int i);
    return DUTY[i] + STEP[i] * (lane_code(i) + drift[i]);
  endfunction

  integer errors = 0;
  task automatic fail(input string msg);
    $$display("ERROR at %0t: %s", $$time, msg);
    errors++;
  endtask

  // Every lane's enables spell code `c`, and `cap_sel` band `b`.
  task automatic expect_enables(input int c, input int b, input string what);
    logic [82:0] want_n;
    logic [78:0] want_p;
    for (int k = 0; k < 83; k++) want_n[k] = !(c > k);
    for (int k = 0; k < 79; k++) want_p[k] = -c > k;
    for (int i = 0; i < N; i++) begin
      if (lane_en_n(i) !== want_n || lane_en_p_b(i) !== want_p)
        fail($$sformatf("%s: lane %0d enables don't spell code %0d", what, i, c));
      if (lane_cap_sel(i) !== {b[1], |b[1:0]})
        fail($$sformatf("%s: lane %0d cap_sel %b for band %0d", what, i, lane_cap_sel(i), b));
    end
  endtask

  task automatic expect_codes(input int c, input string what);
    for (int i = 0; i < N; i++)
      if (lane_code(i) != c) fail($$sformatf("%s: lane %0d code %0d, expected %0d", what, i, lane_code(i), c));
  endtask

  task automatic expect_idle(input string what);
    for (int i = 0; i < N; i++)
      if (lane_calibrating(i) || lane_tracking(i) || lane_cmp_clk(i) || lane_sense(i))
        fail($$sformatf("%s: lane %0d not idle", what, i));
  endtask

  // Each lane within `tol` % of 50%.
  task automatic expect_locked(input real extra, input string what);
    for (int i = 0; i < N; i++) begin
      real tol = 1.5 * STEP[i] + extra;
      $$display("%s: lane %0d code %0d, duty %.3f%%", what, i, lane_code(i), duty(i));
      if (duty(i) > 50.0 + tol || duty(i) < 50.0 - tol)
        fail($$sformatf("%s: lane %0d at %.3f%%, more than %.3f%% from 50%%", what, i, duty(i), tol));
    end
  endtask

  // While a lane tracks, its code moves by one at most at a time.
  int last_code [N];
  bit was_tracking [N];
  always @(posedge clk) begin
    for (int i = 0; i < N; i++) begin
      if (was_tracking[i] && lane_tracking(i) &&
          (lane_code(i) > last_code[i] + 1 || lane_code(i) < last_code[i] - 1))
        fail($$sformatf("lane %0d jumped from %0d to %0d while tracking", i, last_code[i], lane_code(i)));
      last_code[i] = lane_code(i);
      was_tracking[i] = lane_tracking(i);
    end
  end

  initial begin
    clk = 0;
    forever #500 clk = ~clk;
  end

  localparam int CODES [14] = '{-128, -80, -79, -78, -1, 0, 1, 2, 40, 82, 83, 84, 127, -50};
  int prev;
  int held [N];
  longint t0;
  // Tracking leaves the filter up to its deadband plus half an RDAC step, one
  // step in all, from the target, so a lane can end further from 50% than a
  // calibration.
  localparam real TRACK_TOL = 100.0 / 128.0;
  // More cycles than a round's wait and its searches. A round moves the code
  // by one at most.
  localparam int ROUND = $trackEvery + 1000;
  // One RDAC step, % of the supply.
  localparam real RDAC_STEP = 100.0 / 128.0;

  // Mode 4: every lane's sensing path, as its outputs show it. A negative
  // `rdac` leaves the RDAC unchecked.
  task automatic expect_sensing(input bit sense, input int rdac, input bit swap, input bit cmp,
                                input string what);
    for (int i = 0; i < N; i++)
      if (lane_sense(i) !== sense || (rdac >= 0 && lane_rdac(i) != rdac) || lane_swap(i) !== swap ||
          lane_cmp_clk(i) !== cmp || lane_calibrating(i) || lane_tracking(i))
        fail($$sformatf("%s: lane %0d sense_en %b rdac_code %0d cmp_swap %b cmp_clk %b", what, i,
                        lane_sense(i), lane_rdac(i), lane_swap(i), lane_cmp_clk(i)));
  endtask

  // Mode 4: one decision at RDAC code `r` with the inputs straight or swapped,
  // from a one-cycle pulse of `ovr_cmp_clk`, into `dec`.
  task automatic decide(input int r, input bit swap, output bit dec [N]);
    @(negedge clk) rdac_code_in = 7'(r); ovr_cmp_swap = swap;
    @(negedge clk) ovr_cmp_clk = 1;
    @(negedge clk) ovr_cmp_clk = 0;
    // `cmp_clk` rose at the edge between, and falls at the next.
    for (int i = 0; i < N; i++)
      if (!lane_cmp_clk(i) || lane_rdac(i) != r || lane_swap(i) != swap)
        fail($$sformatf("lane %0d: no comparator pulse at RDAC code %0d", i, r));
    @(posedge clk) #1;
    for (int i = 0; i < N; i++) begin
      if (lane_cmp_clk(i)) fail($$sformatf("lane %0d: cmp_clk high two cycles", i));
      dec[i] = lane_dec(i);
    end
  endtask

  // Mode 4: where each lane's decision flips over a sweep of the RDAC,
  // straight (high from there up) and swapped (low from there up), then the
  // duty cycle and offset that gives, midway between the codes either side.
  task automatic sweep_override();
    bit dec [N];
    int flip [2][N];
    for (int s = 0; s < 2; s++) begin
      for (int i = 0; i < N; i++) flip[s][i] = -1;
      for (int r = 0; r < 128; r++) begin
        decide(r, s[0], dec);
        for (int i = 0; i < N; i++) begin
          bit after;
          after = s == 0 ? dec[i] : !dec[i];
          if (flip[s][i] < 0 && after) flip[s][i] = r;
          else if (flip[s][i] >= 0 && !after)
            fail($$sformatf("lane %0d: %s decision flips back at RDAC code %0d",
                            i, s == 0 ? "straight" : "swapped", r));
        end
      end
    end
    for (int i = 0; i < N; i++) begin
      real r0, r1, level, offset;
      r0 = flip[0][i] - 0.5;
      r1 = flip[1][i] - 0.5;
      level = 100.0 * (127.0 - (r0 + r1) / 2.0) / 128.0;
      offset = (r1 - r0) / 2.0 * RDAC_STEP;
      $$display("override: lane %0d flips at %0d and %0d: duty %.3f%% (%.3f%%), offset %.3f%% (%.3f%%)",
                i, flip[0][i], flip[1][i], level, duty(i), offset, OFFSET[i]);
      if (flip[0][i] < 0 || flip[1][i] < 0)
        fail($$sformatf("lane %0d: no flip", i));
      else if (level > duty(i) + RDAC_STEP || level < duty(i) - RDAC_STEP ||
               offset > OFFSET[i] + RDAC_STEP || offset < OFFSET[i] - RDAC_STEP)
        fail($$sformatf("lane %0d: override measures duty %.3f%% and offset %.3f%%", i, level, offset));
    end
  endtask

  initial begin
    rst_n = 0; mode = 0; code_in = 0; band = 0; rdac_code_in = ${Dcc.RdacMid}; vin_gated = 0;
    ovr_sense_en = 0; ovr_cmp_swap = 0; ovr_cmp_clk = 0;
    for (int i = 0; i < N; i++) drift[i] = 0;
    #3000;
    expect_codes(0, "in reset");
    expect_enables(0, 0, "in reset");
    expect_idle("in reset");

    // 2. Bypass.
    @(negedge clk) rst_n = 1;
    prev = 0;
    for (int k = 0; k < 14; k++) begin
      @(negedge clk) code_in = 8'(CODES[k]); band = 2'(k);
      @(posedge clk) #1;
      expect_codes(clamp(CODES[k]), "bypass, a cycle on");
      expect_enables(prev, k % 4, "bypass, a cycle on");
      @(posedge clk) #1;
      expect_enables(clamp(CODES[k]), k % 4, "bypass, two cycles on");
      expect_idle("bypass");
      prev = clamp(CODES[k]);
    end

    // 3. Calibrate and hold, from code 0 in the 16 GHz band.
    @(negedge clk) code_in = 0; band = 0;
    repeat (4) @(negedge clk);
    mode = 1;
    @(posedge clk) #1;
    for (int i = 0; i < N; i++) if (lane_calibrating(i)) fail("calibrating a cycle after mode 1");
    @(posedge clk) #1;
    for (int i = 0; i < N; i++) if (!lane_calibrating(i)) fail("not calibrating two cycles after mode 1");
    t0 = $$time;
    for (int i = 0; i < N; i++)
      while (lane_calibrating(i)) begin
        @(posedge clk) #1;
        if ($$time - t0 > 100_000_000) begin
          fail("still calibrating after 100 us");
          break;
        end
      end
    $$display("calibration took %0d ns", ($$time - t0) / 1000);
    @(posedge clk) #1;
    expect_locked(0.0, "held");
    expect_idle("held");
    for (int i = 0; i < N; i++) held[i] = lane_code(i);
    repeat (2000) @(posedge clk);
    #1;
    expect_idle("held 2000 cycles on");
    for (int i = 0; i < N; i++)
      if (lane_code(i) != held[i]) fail($$sformatf("lane %0d moved while held", i));

    // 4. Track drift on the last lane.
    @(negedge clk) mode = 2;
    repeat (4) @(posedge clk);
    #1;
    for (int i = 0; i < N; i++) if (!lane_tracking(i)) fail($$sformatf("lane %0d not tracking in mode 2", i));
    drift[N - 1] = 10;
    repeat (12 * ROUND) @(posedge clk);
    #1;
    expect_locked(TRACK_TOL, "tracked");
    if (lane_code(N - 1) >= held[N - 1]) fail("the drifted lane did not track down");

    // 5. Gated: nothing runs and the code holds, drift or not.
    @(negedge clk) mode = 3; vin_gated = 1;
    repeat (8) @(posedge clk);
    for (int i = 0; i < N; i++) held[i] = lane_code(i);
    drift[N - 1] = -10;
    repeat (2 * ROUND) begin
      @(posedge clk) #1;
      for (int i = 0; i < N; i++)
        if (lane_cmp_clk(i)) fail($$sformatf("lane %0d comparator runs while gated", i));
    end
    for (int i = 0; i < N; i++)
      if (lane_code(i) != held[i]) fail($$sformatf("lane %0d moved while gated", i));
    @(negedge clk) vin_gated = 0;
    repeat (24 * ROUND) @(posedge clk);
    #1;
    expect_locked(TRACK_TOL, "tracked after the gap");
    if (lane_code(N - 1) <= held[N - 1]) fail("the drifted lane did not track up after the gap");

    // 6. Bypass again.
    @(negedge clk) mode = 0; code_in = 8'(-3);
    repeat (2) @(posedge clk);
    #1;
    expect_codes(-3, "bypass again");
    expect_idle("bypass again");

    // 7. Modes 5 to 7 act as 0.
    @(negedge clk) mode = 7; code_in = 8'(5);
    repeat (2) @(posedge clk);
    #1;
    expect_codes(5, "mode 7");
    expect_idle("mode 7");

    // 8. Override, at code 0 with no drift: each lane's duty cycle is its
    // input's.
    @(negedge clk) mode = 0; code_in = 0;
    for (int i = 0; i < N; i++) drift[i] = 0;
    @(negedge clk) mode = 4; rdac_code_in = 7'd90; ovr_sense_en = 1; ovr_cmp_swap = 1;
    @(posedge clk) #1;
    expect_sensing(0, -1, 0, 0, "a cycle into mode 4");
    @(posedge clk) #1;
    expect_sensing(1, 90, 1, 0, "two cycles into mode 4");
    expect_codes(0, "mode 4");
    sweep_override();
    // Mode 0 holds the RDAC, whatever `rdac_code_in` does.
    @(negedge clk) rdac_code_in = 7'd100; ovr_cmp_swap = 1;
    @(negedge clk) mode = 0;
    repeat (2) @(posedge clk);
    #1;
    expect_idle("mode 0 from 4");
    expect_sensing(0, 100, 0, 0, "mode 0 from 4");
    @(negedge clk) rdac_code_in = ${Dcc.RdacMid};
    repeat (2) @(posedge clk);
    #1;
    expect_sensing(0, 100, 0, 0, "mode 0, rdac_code_in moved");
    // From mode 4 with `cmp_clk` high, a calibration to `rdac_code_in`.
    @(negedge clk) mode = 4; ovr_cmp_swap = 0; ovr_cmp_clk = 1;
    repeat (2) @(posedge clk);
    #1;
    expect_sensing(1, ${Dcc.RdacMid}, 0, 1, "mode 4, cmp_clk high");
    @(negedge clk) mode = 1; ovr_sense_en = 0; ovr_cmp_clk = 0;
    repeat (2) @(posedge clk);
    #1;
    for (int i = 0; i < N; i++)
      if (!lane_calibrating(i) || !lane_cmp_clk(i))
        fail($$sformatf("lane %0d: no calibration with cmp_clk high from mode 4", i));
    t0 = $$time;
    for (int i = 0; i < N; i++)
      while (lane_calibrating(i)) begin
        @(posedge clk) #1;
        if ($$time - t0 > 100_000_000) begin
          fail("still calibrating from mode 4 after 100 us");
          break;
        end
      end
    @(posedge clk) #1;
    expect_locked(0.0, "held from mode 4");
    expect_idle("held from mode 4");

    if (errors != 0) $$fatal(1, "%0d errors", errors);
    $$display("TEST PASSED");
    $$finish;
  end
endmodule
""".trim
  )
}

// Each lane: a controller, its drift, and the `dcc` model.
class DccLoopHarness extends RawModule {
  import DccLoopBench._
  val stim = Module(new DccLoopStimulus)
  for (i <- 0 until n) {
    val cal = Module(new DccCal(DccCalImpl.Model)(includeDefaultModels = true))
    cal.suggestName(s"cal_$i")
    cal.io.clk := stim.clk
    cal.io.rst_n := stim.rst_n
    cal.io.mode := stim.mode
    cal.io.code_in := stim.code_in
    cal.io.band := stim.band
    cal.io.rdac_code_in := stim.rdac_code_in
    cal.io.vin_gated := stim.vin_gated
    cal.io.ovr_sense_en := stim.ovr_sense_en
    cal.io.ovr_cmp_swap := stim.ovr_cmp_swap
    cal.io.ovr_cmp_clk := stim.ovr_cmp_clk
    val (duty, step, offset) = lanes(i)
    val m = Module(new DccModel(duty, step, offset))
    m.suggestName(s"dcc_$i")
    m.io.vin := false.B
    // Drift: the top `d` pull-down switches (d > 0) or pull-up switches
    // (d < 0) forced off.
    val d = stim.drift(i).asSInt
    val down = Mux(d > 0.S, d.asUInt, 0.U)
    val up = Mux(d < 0.S, (-d).asUInt, 0.U)
    m.io.en_n := cal.io.en_n & ~VecInit(
      (0 until Dcc.PullDownSwitches).map(k =>
        (Dcc.PullDownSwitches - 1 - k).U < down
      )
    ).asUInt
    m.io.en_p_b := cal.io.en_p_b | VecInit(
      (0 until Dcc.PullUpSwitches).map(k => (Dcc.PullUpSwitches - 1 - k).U < up)
    ).asUInt
    m.io.cap_sel := cal.io.cap_sel
    m.io.cap_sel_b := cal.io.cap_sel_b
    m.io.sense_en := cal.io.sense_en
    m.io.sense_en_b := cal.io.sense_en_b
    m.io.rdac_code := cal.io.rdac_code
    m.io.cmp_swap := cal.io.cmp_swap
    m.io.cmp_swap_b := cal.io.cmp_swap_b
    m.io.cmp_clk := cal.io.cmp_clk
    cal.io.cmp_q := m.io.cmp_q
    stim.en_n(i) := cal.io.en_n
    stim.en_p_b(i) := cal.io.en_p_b
    stim.cap_sel(i) := cal.io.cap_sel
    stim.code(i) := cal.io.code
    stim.calibrating(i) := cal.io.calibrating
    stim.tracking(i) := cal.io.tracking
    stim.cmp_clk(i) := cal.io.cmp_clk
    stim.sense_en(i) := cal.io.sense_en
    stim.rdac_code(i) := cal.io.rdac_code
    stim.cmp_swap(i) := cal.io.cmp_swap
    stim.cmp_dec(i) := cal.io.cmp_dec
  }
}

class DccSpec extends AnyFunSpec {
  describe("dcc_cal model") {
    it(
      "should bypass exactly, calibrate, hold, track, pause for vin_gated and take decisions in override against the dcc model, using Verilator"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new DccLoopHarness,
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "DccCal_should_bypass_calibrate_and_track"
      )
    }
  }

  describe("Phy") {
    // With the PSIJ tracker, so its lane's wrapper is checked too.
    lazy val sv =
      ChiselStage.emitSystemVerilog(new Phy(psijTrackerLane = Some(4)))

    // A module's text, and the port connections of one instance in it.
    def module(name: String): String = {
      val start = sv.indexOf(s"module $name(")
      assert(start >= 0, s"no module $name")
      sv.substring(start, sv.indexOf("endmodule", start))
    }
    def connections(body: String, inst: String): Map[String, String] = {
      val start = body.indexOf(s" $inst (")
      assert(start >= 0, s"no instance $inst")
      val text = body.substring(start, body.indexOf(");", start))
      """\.(\w+)\s*\(([^()]*)\)""".r
        .findAllMatchIn(text)
        .map(m => m.group(1) -> m.group(2).trim)
        .toMap
    }

    it(
      "should put a dcc_cal beside each lane tile, its outputs on the tile's pins through the raw override's mux alone"
    ) {
      for (
        (wrapper, tile) <- Seq(
          "TxLane" -> "verilogBlackBox",
          "RxDataLane" -> "verilogBlackBox",
          "RxClkLane" -> "verilogBlackBox",
          "RxPsijLane" -> "verilogBlackBox"
        )
      ) {
        val body = module(wrapper)
        assert(body.contains("dcc_cal dccCal ("), wrapper)
        assert(body.contains("ucie_rst_sync dccRstSync ("), wrapper)
        val cal = connections(body, "dccCal")
        val pins = connections(body, tile)
        for (pin <- DccCal.tilePins) {
          val net = cal(pin)
          // `dcc_cal`'s flop, or the raw override's pin while it is selected
          assert(
            net.nonEmpty && pins(pin).startsWith("io_dccRaw_sel ? ") &&
              pins(pin).endsWith(s" : $net"),
            s"$wrapper.$pin: ${pins(pin)}"
          )
          // Only the controller's port and the mux use the net
          assert(
            body
              .split("\n")
              .filterNot(_.trim.startsWith("wire "))
              .mkString("\n")
              .split(java.util.regex.Pattern.quote(net) + "(?!\\w)", -1)
              .length == 3,
            s"$wrapper.$pin: $net goes elsewhere too"
          )
        }
        // The comparator's output straight back
        val q = cal("cmp_q")
        assert(q.nonEmpty && pins("cmp_q") == q, s"$wrapper.cmp_q")
        assert(
          body
            .split(java.util.regex.Pattern.quote(s"($q)"), -1)
            .length == 3,
          s"$wrapper.cmp_q: $q goes elsewhere too"
        )
        assert(
          cal("rst_n") == connections(body, "dccRstSync")("rstbSync"),
          wrapper
        )
      }
      assert(sv.contains("DccVinGated txDccVinGated ("))
      assert(sv.contains("DccVinGated rxDccVinGated ("))
    }
  }
}

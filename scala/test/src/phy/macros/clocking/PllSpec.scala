package edu.berkeley.cs.uciedigital.phy.macros.clocking

import chisel3._
import chisel3.experimental.ExtModule
import org.chipsalliance.cde.config.Parameters
import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.Utils

/** One PLL under test: its name, divide ratio, reference, fine step and whether
  * it has the coarse band (`Dcoarse`, `Dcoarseb`).
  */
case class PllUnderTest(
    name: String,
    settings: ClockingTile.PllSettings,
    n: Int,
    fRefMhz: Double,
    kdcoMhz: Double,
    hasCoarse: Boolean
)

// Runs a PLL from the tile's reset settings (Iris doc, Table 6):
//   - Dbias 0: no output clock.
//   - reset with Dbias on: the DCO runs, at code_init.
//   - auto_en 0: open loop at code_byp. Codes 0 and 143 set the fine step.
//   - auto_en 1, starting from the bypass code: locks to n x f_ref and
//     dithers around the lock code by about +/-Kp codes.
class PllLockBench(t: PllUnderTest) extends ExtModule {
  override val desiredName = s"${t.name}LockBench"
  val s = t.settings
  val clk_ref = IO(Output(Clock()))
  val reset = IO(Output(Bool()))
  val auto_en = IO(Output(Bool()))
  val kp = IO(Output(UInt(16.W)))
  val ki = IO(Output(UInt(16.W)))
  val code_init = IO(Output(UInt(8.W)))
  val code_byp = IO(Output(UInt(20.W)))
  val Dbias = IO(Output(UInt(9.W)))
  val Dcoarse = Option.when(t.hasCoarse)(IO(Output(UInt(6.W))))
  val Dcoarseb = Option.when(t.hasCoarse)(IO(Output(UInt(6.W))))
  val code_full = IO(Input(UInt(20.W)))
  val code_int = IO(Input(UInt(8.W)))
  val clk_out = IO(Input(Clock()))

  private val coarsePorts =
    if (t.hasCoarse) "output [5:0] Dcoarse,\n        output [5:0] Dcoarseb,"
    else ""
  private val coarseAssigns =
    if (t.hasCoarse)
      s"assign Dcoarse = 6'd${s.dcoarse};\n        assign Dcoarseb = ~Dcoarse;"
    else ""

  setInline(
    s"$desiredName.sv",
    s"""
      module $desiredName(
        output reg clk_ref,
        output reg reset,
        output reg auto_en,
        output [15:0] kp,
        output [15:0] ki,
        output [7:0] code_init,
        output reg [19:0] code_byp,
        output reg [8:0] Dbias,
        $coarsePorts
        input [19:0] code_full,
        input [7:0] code_int,
        input clk_out
      );
        timeunit 1ps;
        timeprecision 1fs;

        localparam real F_REF_MHZ = ${t.fRefMhz};
        localparam real F_LOCK_MHZ = ${t.n} * F_REF_MHZ;
        localparam real KDCO_MHZ = ${t.kdcoMhz};
        localparam real KP = ${s.kp} / 4096.0;
        localparam real WINDOW_US = 2.0;      // frequency resolution 0.5 MHz
        localparam real LOCK_TOL_MHZ = 1.0;
        localparam integer LOCK_WINDOWS = 3;  // in a row, to call it locked
        localparam real LOCK_TIMEOUT_US = 60.0;

        assign kp = 16'd${s.kp};
        assign ki = 16'd${s.ki};
        assign code_init = 8'd${s.codeInit};
        $coarseAssigns

        // Waveforms: sim/waveform.vcd in the test's build directory.
        initial begin
          $$dumpfile("waveform.vcd");
          $$dumpvars;
        end

        initial clk_ref = 1'b0;
        always #(5.0e5 / F_REF_MHZ) clk_ref = ~clk_ref;

        // Output edges, and the range code_int covers, in each window.
        integer edges = 0;
        integer cmin = 255, cmax = 0;
        always @(posedge clk_out) edges++;
        always @(code_int) begin
          if (code_int < cmin) cmin = code_int;
          if (code_int > cmax) cmax = code_int;
        end

        real f_mhz;
        task automatic measure(input real us);
          edges = 0;
          cmin = 255;
          cmax = 0;
          #(us * 1.0e6);
          f_mhz = edges / us;
        endtask

        real f0, f143, step, t_lock;
        integer in_tol, w;
        initial begin
          reset = 1'b1;
          auto_en = 1'b0;
          code_byp = 20'd${s.codeByp};
          Dbias = 9'd0;

          // Off.
          measure(1.0);
          $$display("Dbias 0: %0d output edges", edges);
          if (edges != 0) $$fatal(1, "the PLL runs with Dbias 0");

          // Still in reset: reset only holds the controller at code_init, so
          // the DCO runs.
          Dbias = 9'd${s.dbias};
          #(1.0e5) measure(1.0);
          $$display("in reset: %.1f MHz, code_full %.3f", f_mhz, code_full / 4096.0);
          if (code_full != {code_init, 12'b0})
            $$fatal(1, "code_full is not code_init during reset");
          if (f_mhz < 0.96 * F_LOCK_MHZ || f_mhz > 1.04 * F_LOCK_MHZ)
            $$fatal(1, "the DCO does not run at code_init during reset");
          reset = 1'b0;

          // Open loop.
          code_byp = 20'd0 << 12;
          #(1.0e5) measure(WINDOW_US);
          f0 = f_mhz;
          code_byp = 20'd143 << 12;
          #(1.0e5) measure(WINDOW_US);
          f143 = f_mhz;
          step = (f143 - f0) / 143.0;
          $$display("open loop: code 0 %.1f MHz, code 143 %.1f MHz, %.3f MHz per code", f0, f143, step);
          if (step < 0.9 * KDCO_MHZ || step > 1.1 * KDCO_MHZ)
            $$fatal(1, "fine step %.3f MHz per code, expected about %.3f", step, KDCO_MHZ);
          if (F_LOCK_MHZ < f0 || F_LOCK_MHZ > f143)
            $$fatal(1, "%.0f MHz is outside the fine range", F_LOCK_MHZ);

          // Closed loop, from the bypass code (bumpless).
          code_byp = 20'd${s.codeByp};
          #(1.0e5);
          auto_en = 1'b1;
          t_lock = $$realtime;
          in_tol = 0;
          w = 0;
          while (in_tol < LOCK_WINDOWS) begin
            measure(WINDOW_US);
            w++;
            in_tol = (f_mhz > F_LOCK_MHZ - LOCK_TOL_MHZ && f_mhz < F_LOCK_MHZ + LOCK_TOL_MHZ) ? in_tol + 1 : 0;
            $$display("closed loop %4.0f us: %.1f MHz, code_int %0d..%0d", w * WINDOW_US, f_mhz, cmin, cmax);
            if (w * WINDOW_US >= LOCK_TIMEOUT_US)
              $$fatal(1, "not locked to %.0f MHz after %.0f us", F_LOCK_MHZ, LOCK_TIMEOUT_US);
          end
          t_lock = ($$realtime - t_lock) * 1.0e-6 - LOCK_WINDOWS * WINDOW_US;
          $$display("locked to %.1f MHz within %.0f us", f_mhz, t_lock);

          // Bang-bang dither: about +/-Kp around the lock code.
          if (cmax - cmin > 2 * KP + 2)
            $$fatal(1, "code_int dithers over %0d..%0d, more than +/-Kp", cmin, cmax);
          $$display("TEST PASSED");
          $$finish;
        end
      endmodule
    """.trim
  )
}

class Pll8gLockHarness extends RawModule {
  val pll = Module(new Pll8g()(includeDefaultModels = true))
  val bench = Module(new PllLockBench(PllSpec.pll8))
  pll.io.clk_ref := bench.clk_ref
  pll.io.reset := bench.reset
  pll.io.auto_en := bench.auto_en
  pll.io.kp := bench.kp
  pll.io.ki := bench.ki
  pll.io.code_init := bench.code_init
  pll.io.code_byp := bench.code_byp
  pll.io.Dbias := bench.Dbias
  pll.io.Dcoarse := bench.Dcoarse.get
  pll.io.Dcoarseb := bench.Dcoarseb.get
  bench.code_full := pll.io.code_full
  bench.code_int := pll.io.code_int
  bench.clk_out := pll.io.clk_out
}

class Pll12gLockHarness extends RawModule {
  val pll = Module(new Pll12g()(includeDefaultModels = true))
  val bench = Module(new PllLockBench(PllSpec.pll12))
  pll.io.clk_ref := bench.clk_ref
  pll.io.reset := bench.reset
  pll.io.auto_en := bench.auto_en
  pll.io.kp := bench.kp
  pll.io.ki := bench.ki
  pll.io.code_init := bench.code_init
  pll.io.code_byp := bench.code_byp
  pll.io.Dbias := bench.Dbias
  bench.code_full := pll.io.code_full
  bench.code_int := pll.io.code_int
  bench.clk_out := pll.io.clk_out
}

object PllSpec {
  val pll8 =
    PllUnderTest("Pll8g", ClockingTile.pll8Settings, 80, 100.0, 0.835, true)

  // The TT fine range, 12.34-12.62 GHz (Iris doc), misses 120 x 100 MHz, so the
  // loop is checked at 104 MHz (12.48 GHz, mid range) until the 12 GHz PLL's
  // range or reference is settled.
  val pll12 =
    PllUnderTest("Pll12g", ClockingTile.pll12Settings, 120, 104.0, 1.95, false)
}

class PllSpec extends AnyFunSpec {
  implicit val p: Parameters = Parameters.empty

  describe("pll8g_top") {
    it("should lock to 8 GHz from its reset settings using Verilator") {
      Utils.simulate(
        new Pll8gLockHarness,
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "Pll8g_should_lock_to_8GHz"
      )
    }
  }

  describe("pll12g_top") {
    it(
      "should lock to 120 x the reference from its reset settings using Verilator"
    ) {
      Utils.simulate(
        new Pll12gLockHarness,
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "Pll12g_should_lock"
      )
    }
  }
}

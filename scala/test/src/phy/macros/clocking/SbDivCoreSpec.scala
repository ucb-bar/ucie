package edu.berkeley.cs.uciedigital.phy.macros.clocking

import chisel3._
import chisel3.experimental.ExtModule
import org.chipsalliance.cde.config.Parameters
import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.Utils

// Drives `sb_div_core` and checks, against the delivered cell (Iris doc),
// the three settings that give the 800 MHz sideband clock:
//   - 8 GHz / 10 (PLL_sel 1, sb_sel 01) and 12 GHz / 15 (PLL_sel 0,
//     sb_sel 11), with their duty cycles at `SbClk` (inverted: 50 % and
//     67 %), and an 800 MHz `clk_bypass` (sb_sel 10);
//   - `sbClkEn` low: `SbClk` held high; the latency from `sbClkEn` rising to
//     the first pulse, and from falling to the last;
//   - gating: `sbClkEn` toggled at many phases never makes a runt;
//   - `rst` stops `SbClk` within two cycles of the selected clock, without a
//     runt, and the output follows `sbClkEn` again after it falls.
class SbDivCoreBench extends ExtModule {
  val PLLclk_8G = IO(Output(Clock()))
  val PLLclk_12G = IO(Output(Clock()))
  val PLL_sel = IO(Output(Bool()))
  val clk_bypass = IO(Output(Clock()))
  val sb_sel = IO(Output(UInt(2.W)))
  val sbClkEn = IO(Output(Bool()))
  val rst = IO(Output(Bool()))
  val SbClk = IO(Input(Clock()))

  setInline(
    "SbDivCoreBench.sv",
    """
      module SbDivCoreBench(
        output reg PLLclk_8G,
        output reg PLLclk_12G,
        output reg PLL_sel,
        output reg clk_bypass,
        output reg [1:0] sb_sel,
        output reg sbClkEn,
        output reg rst,
        input SbClk
      );
        timeunit 1ps;
        timeprecision 1fs;

        localparam real T8 = 125.0;
        localparam real T12 = 1000.0 / 12.0;
        localparam real TBYP = 1250.0;  // 800 MHz bypass clock

        initial begin
          $dumpfile("waveform.vcd");
          $dumpvars;
        end

        initial PLLclk_8G = 1'b0;
        always #(T8 / 2) PLLclk_8G = ~PLLclk_8G;
        initial PLLclk_12G = 1'b0;
        always #(T12 / 2) PLLclk_12G = ~PLLclk_12G;
        initial clk_bypass = 1'b0;
        always #(TBYP / 2) clk_bypass = ~clk_bypass;

        // SbClk edges and high time.
        integer rises = 0, falls = 0;
        real t_rise = 0.0, t_fall = 0.0, t_high = 0.0;
        real min_low = 1.0e9, min_high = 1.0e9;
        always @(posedge SbClk) begin
          rises++;
          if (falls > 0 && $realtime - t_fall < min_low) min_low = $realtime - t_fall;
          t_rise = $realtime;
        end
        always @(negedge SbClk) begin
          falls++;
          if (rises > 0) begin
            t_high += $realtime - t_rise;
            if ($realtime - t_rise < min_high) min_high = $realtime - t_rise;
          end
          t_fall = $realtime;
        end

        task automatic clear;
          rises = 0;
          falls = 0;
          t_high = 0.0;
          min_low = 1.0e9;
          min_high = 1.0e9;
        endtask

        // Frequency and duty over a window of whole output periods, starting
        // on a rising edge.
        real f_mhz, duty, t_sel;
        task automatic measure(input real t_out, input integer periods);
          @(posedge SbClk);
          clear;
          t_rise = $realtime;
          #(periods * t_out - 1.0);
          @(posedge SbClk);
          f_mhz = 1.0e6 * rises / (periods * t_out);
          duty = t_high / (periods * t_out);
        endtask

        task automatic check_ratio(input bit pll8, input [1:0] sel, input real t_out, input real duty_exp);
          PLL_sel = pll8;
          sb_sel = sel;
          t_sel = $realtime;
          #(10 * t_out);
          measure(t_out, 40);
          $display("from %.1f ns, PLL_sel %0d sb_sel %0d: %.1f MHz (expected %.1f), duty %.3f (expected %.3f)",
                   t_sel / 1000.0, pll8, sel, f_mhz, 1.0e6 / t_out, duty, duty_exp);
          if (f_mhz < 0.99e6 / t_out || f_mhz > 1.01e6 / t_out)
            $fatal(1, "wrong frequency");
          if (duty < duty_exp - 0.01 || duty > duty_exp + 0.01)
            $fatal(1, "wrong duty cycle");
        endtask

        // Gating sweep: toggle sbClkEn at 23 phases of the output period, on
        // and off, and check that every SbClk pulse is whole (at least
        // t_whole: SbClk low on /15, either half on /10 and the bypass).
        integer k;
        task automatic gate_sweep(input bit pll8, input [1:0] sel, input real t_out, input real t_whole);
          PLL_sel = pll8;
          sb_sel = sel;
          sbClkEn = 1'b0;
          #(8 * t_out);
          clear;
          for (k = 0; k < 23; k++) begin
            @(posedge PLLclk_8G);
            #((k * 0.37 + 0.11) * t_out);
            sbClkEn = ~sbClkEn;
            #((5 + k % 3) * t_out);
          end
          sbClkEn = 1'b0;
          #(6 * t_out);
          $display("gating PLL_sel %0d sb_sel %0d: %0d pulses over 23 toggles, min high %.1f ps, min low %.1f ps (whole: >= %.1f ps)",
                   pll8, sel, falls, min_high, min_low, t_whole);
          if (falls == 0) $fatal(1, "no pulses in the gating sweep");
          if (min_high < t_whole - 1.0 || min_low < t_whole - 1.0) $fatal(1, "runt while gating");
          if (SbClk !== 1'b1) $fatal(1, "SbClk not high after the gating sweep");
        endtask

        real t_src, t_en, lat;
        initial begin
          PLL_sel = 1'b1;
          sb_sel = 2'd1;
          sbClkEn = 1'b0;
          rst = 1'b1;

          // Held in reset at power-up, and then disabled: SbClk stays high.
          #(2000.0);
          rst = 1'b0;
          clear;
          #(5000.0);
          $display("disabled: %0d edges, SbClk %b", rises + falls, SbClk);
          if (rises + falls != 0 || SbClk !== 1'b1)
            $fatal(1, "SbClk is not held high while disabled");

          // Enable latency, 8G /10: first SbClk fall after sbClkEn rises.
          t_src = 10 * T8;
          @(negedge PLLclk_8G);
          #(T8 / 4);
          sbClkEn = 1'b1;
          t_en = $realtime;
          @(negedge SbClk);
          lat = ($realtime - t_en) / t_src;
          $display("enable: first pulse after %.2f output cycles", lat);
          if (lat < 2.5 || lat > 4.5) $fatal(1, "enable latency %.2f cycles", lat);

          check_ratio(1, 2'd1, 10 * T8, 0.5);
          check_ratio(0, 2'd3, 15 * T12, 2.0 / 3.0);
          check_ratio(0, 2'd2, TBYP, 0.5);

          gate_sweep(1, 2'd1, 10 * T8, 5 * T8);
          gate_sweep(0, 2'd3, 15 * T12, 5 * T12);
          gate_sweep(0, 2'd2, TBYP, TBYP / 2);
          sbClkEn = 1'b1;

          // Disable latency, 12G /15: SbClk stays high after the last pulse.
          PLL_sel = 1'b0;
          sb_sel = 2'd3;
          t_src = 15 * T12;
          #(10 * t_src);
          sbClkEn = 1'b0;
          t_en = $realtime;
          clear;
          #(6 * t_src);
          lat = (t_rise - t_en) / t_src;
          $display("disable: last pulse ends %.2f output cycles after sbClkEn falls, min high %.1f ps", lat, min_high);
          if (lat < 1.5 || lat > 4.0) $fatal(1, "disable latency %.2f cycles", lat);
          if (min_high < 0.6 * t_src) $fatal(1, "runt on disable");
          clear;
          #(6 * t_src);
          if (rises + falls != 0 || SbClk !== 1'b1) $fatal(1, "SbClk not held high after disable");

          // rst while running, 8G /10: stops within two output cycles, no runt.
          PLL_sel = 1'b1;
          sb_sel = 2'd1;
          sbClkEn = 1'b1;
          t_src = 10 * T8;
          #(10 * t_src);
          @(posedge SbClk);
          #(0.3 * t_src);
          rst = 1'b1;
          t_en = $realtime;
          clear;
          #(6 * t_src);
          lat = (t_rise - t_en) / t_src;
          $display("rst: SbClk high for good %.2f output cycles after rst, %0d pulses, min low %.1f ps min high %.1f ps",
                   lat, falls, min_low, min_high);
          if (lat > 2.0) $fatal(1, "rst took %.2f cycles to stop SbClk", lat);
          if (min_high < 0.35 * t_src || min_low < 0.35 * t_src) $fatal(1, "runt on rst");
          clear;
          #(4 * t_src);
          if (rises + falls != 0 || SbClk !== 1'b1) $fatal(1, "SbClk not held high in rst");

          // Released: back to 800 MHz.
          rst = 1'b0;
          #(10 * t_src);
          check_ratio(1, 2'd1, 10 * T8, 0.5);

          $display("TEST PASSED");
          $finish;
        end
      endmodule
    """.trim
  )
}

class SbDivCoreHarness extends RawModule {
  val dut = Module(new SbDivCore()(includeDefaultModels = true))
  val bench = Module(new SbDivCoreBench)
  dut.io.PLLclk_8G := bench.PLLclk_8G
  dut.io.PLLclk_12G := bench.PLLclk_12G
  dut.io.PLL_sel := bench.PLL_sel
  dut.io.clk_bypass := bench.clk_bypass
  dut.io.sb_sel := bench.sb_sel
  dut.io.sbClkEn := bench.sbClkEn
  dut.io.rst := bench.rst
  bench.SbClk := dut.io.SbClk
}

// An invalid setting, held first with `sbClkEn` low (allowed), then enabled:
// the model must stop the simulation with its 800 MHz error.
class SbDivCoreInvalidBench(pllSel: Int, sbSel: Int, tBypassPs: Double)
    extends ExtModule {
  override val desiredName = "SbDivCoreInvalidBench"
  val PLLclk_8G = IO(Output(Clock()))
  val PLLclk_12G = IO(Output(Clock()))
  val PLL_sel = IO(Output(Bool()))
  val clk_bypass = IO(Output(Clock()))
  val sb_sel = IO(Output(UInt(2.W)))
  val sbClkEn = IO(Output(Bool()))
  val rst = IO(Output(Bool()))
  val SbClk = IO(Input(Clock()))

  setInline(
    s"$desiredName.sv",
    s"""
      module $desiredName(
        output reg PLLclk_8G,
        output reg PLLclk_12G,
        output PLL_sel,
        output reg clk_bypass,
        output [1:0] sb_sel,
        output reg sbClkEn,
        output rst,
        input SbClk
      );
        timeunit 1ps;
        timeprecision 1fs;

        assign PLL_sel = 1'b$pllSel;
        assign sb_sel = 2'd$sbSel;
        assign rst = 1'b0;

        initial PLLclk_8G = 1'b0;
        always #62.5 PLLclk_8G = ~PLLclk_8G;
        initial PLLclk_12G = 1'b0;
        always #(1000.0 / 24.0) PLLclk_12G = ~PLLclk_12G;
        initial clk_bypass = 1'b0;
        always #(${tBypassPs / 2}) clk_bypass = ~clk_bypass;

        initial begin
          sbClkEn = 1'b0;
          #(20000.0);
          $$display("held disabled for 20 ns: no error, as expected");
          sbClkEn = 1'b1;
          #(20000.0);
          $$display("NO ERROR: the invalid setting was not caught");
          $$finish;
        end
      endmodule
    """.trim
  )
}

class SbDivCoreInvalidHarness(pllSel: Int, sbSel: Int, tBypassPs: Double)
    extends RawModule {
  override def desiredName = "SbDivCoreInvalidHarness"
  val dut = Module(new SbDivCore()(includeDefaultModels = true))
  val bench = Module(new SbDivCoreInvalidBench(pllSel, sbSel, tBypassPs))
  dut.io.PLLclk_8G := bench.PLLclk_8G
  dut.io.PLLclk_12G := bench.PLLclk_12G
  dut.io.PLL_sel := bench.PLL_sel
  dut.io.clk_bypass := bench.clk_bypass
  dut.io.sb_sel := bench.sb_sel
  dut.io.sbClkEn := bench.sbClkEn
  dut.io.rst := bench.rst
  bench.SbClk := dut.io.SbClk
}

class SbDivCoreSpec extends AnyFunSpec {
  implicit val p: Parameters = Parameters.empty

  describe("sb_div_core") {
    it(
      "should give 800 MHz, gate and reset as the delivered cell using Verilator"
    ) {
      Utils.simulate(
        new SbDivCoreHarness,
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "SbDivCore_should_divide_gate_reset"
      )
    }

    // (PLL_sel, sb_sel, clk_bypass period in ps, test name)
    Seq(
      (1, 0, 1250.0, "8 GHz / 5"),
      (1, 3, 1250.0, "8 GHz / 15"),
      (0, 1, 1250.0, "12 GHz / 10"),
      (0, 2, 62.5, "a 16 GHz bypass")
    ).foreach { case (pllSel, sbSel, tByp, name) =>
      it(s"should stop the simulation on $name, invalid for 800 MHz") {
        intercept[os.SubprocessException] {
          Utils.simulate(
            new SbDivCoreInvalidHarness(pllSel, sbSel, tByp),
            Utils.writeVerilatorSimScript,
            Utils.buildRoot / s"SbDivCore_invalid_${pllSel}_$sbSel"
          )
        }
      }
    }
  }
}

package edu.berkeley.cs.uciedigital.phy.macros.clocking

import chisel3._
import chisel3.experimental.ExtModule
import org.chipsalliance.cde.config.Parameters
import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.Utils

// Drives `phytest_div_core` and checks, against the delivered cell (Iris doc):
//   - every ratio from both PLLs (`sel[2]` 1, `sel[1:0]` 0 /6, 1 /8, 2 /15,
//     3 /12), with its frequency and duty cycle at `PhyTestClk` (inverted:
//     /15 60 %, the others 50 %), and an 800 MHz `clk_bypass` (`sel[2]` 0);
//   - `phyTestClkEn` low: `PhyTestClk` held high; the latency from
//     `phyTestClkEn` rising to the first pulse, and from falling to the last;
//   - gating: `phyTestClkEn` toggled at many phases never makes a runt;
//   - `rst` stops `PhyTestClk` within two output cycles, without a runt, and
//     the output follows `phyTestClkEn` again after it falls.
class PhyTestDivCoreBench extends ExtModule {
  val PLLclk_8G = IO(Output(Clock()))
  val PLLclk_12G = IO(Output(Clock()))
  val PLL_sel = IO(Output(Bool()))
  val clk_bypass = IO(Output(Clock()))
  val sel = IO(Output(UInt(3.W)))
  val phyTestClkEn = IO(Output(Bool()))
  val rst = IO(Output(Bool()))
  val PhyTestClk = IO(Input(Clock()))

  setInline(
    "PhyTestDivCoreBench.sv",
    """
      module PhyTestDivCoreBench(
        output reg PLLclk_8G,
        output reg PLLclk_12G,
        output reg PLL_sel,
        output reg clk_bypass,
        output reg [2:0] sel,
        output reg phyTestClkEn,
        output reg rst,
        input PhyTestClk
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

        // PhyTestClk edges and high time.
        integer rises = 0, falls = 0;
        real t_rise = 0.0, t_fall = 0.0, t_high = 0.0;
        real min_low = 1.0e9, min_high = 1.0e9;
        always @(posedge PhyTestClk) begin
          rises++;
          if (falls > 0 && $realtime - t_fall < min_low) min_low = $realtime - t_fall;
          t_rise = $realtime;
        end
        always @(negedge PhyTestClk) begin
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
          @(posedge PhyTestClk);
          clear;
          t_rise = $realtime;
          #(periods * t_out - 1.0);
          @(posedge PhyTestClk);
          f_mhz = 1.0e6 * rises / (periods * t_out);
          duty = t_high / (periods * t_out);
        endtask

        task automatic check_ratio(input bit pll8, input [2:0] s, input real t_out, input real duty_exp);
          PLL_sel = pll8;
          sel = s;
          t_sel = $realtime;
          #(10 * t_out);
          measure(t_out, 40);
          $display("from %.1f ns, PLL_sel %0d sel %b: %.1f MHz (expected %.1f), duty %.3f (expected %.3f)",
                   t_sel / 1000.0, pll8, s, f_mhz, 1.0e6 / t_out, duty, duty_exp);
          if (f_mhz < 0.99e6 / t_out || f_mhz > 1.01e6 / t_out)
            $fatal(1, "wrong frequency");
          if (duty < duty_exp - 0.01 || duty > duty_exp + 0.01)
            $fatal(1, "wrong duty cycle");
        endtask

        // Gating sweep: toggle phyTestClkEn at 23 phases of the output period,
        // on and off, and check that every PhyTestClk pulse is whole (at
        // least t_whole: the shorter half of the output period).
        integer k;
        task automatic gate_sweep(input bit pll8, input [2:0] s, input real t_out, input real t_whole);
          PLL_sel = pll8;
          sel = s;
          phyTestClkEn = 1'b0;
          #(8 * t_out);
          clear;
          for (k = 0; k < 23; k++) begin
            @(posedge PLLclk_8G);
            #((k * 0.37 + 0.11) * t_out);
            phyTestClkEn = ~phyTestClkEn;
            #((5 + k % 3) * t_out);
          end
          phyTestClkEn = 1'b0;
          #(6 * t_out);
          $display("gating PLL_sel %0d sel %b: %0d pulses over 23 toggles, min high %.1f ps, min low %.1f ps (whole: >= %.1f ps)",
                   pll8, s, falls, min_high, min_low, t_whole);
          if (falls == 0) $fatal(1, "no pulses in the gating sweep");
          if (min_high < t_whole - 1.0 || min_low < t_whole - 1.0) $fatal(1, "runt while gating");
          if (PhyTestClk !== 1'b1) $fatal(1, "PhyTestClk not high after the gating sweep");
        endtask

        real t_src, t_en, lat;
        initial begin
          PLL_sel = 1'b1;
          sel = 3'b101;  // /8
          phyTestClkEn = 1'b0;
          rst = 1'b1;

          // Held in reset at power-up, and then disabled: PhyTestClk stays high.
          #(2000.0);
          rst = 1'b0;
          clear;
          #(5000.0);
          $display("disabled: %0d edges, PhyTestClk %b", rises + falls, PhyTestClk);
          if (rises + falls != 0 || PhyTestClk !== 1'b1)
            $fatal(1, "PhyTestClk is not held high while disabled");

          // Enable latency, 8G /8: first PhyTestClk fall after the enable rises.
          t_src = 8 * T8;
          @(negedge PLLclk_8G);
          #(T8 / 4);
          phyTestClkEn = 1'b1;
          t_en = $realtime;
          @(negedge PhyTestClk);
          lat = ($realtime - t_en) / t_src;
          $display("enable: first pulse after %.2f output cycles", lat);
          if (lat < 2.5 || lat > 4.5) $fatal(1, "enable latency %.2f cycles", lat);

          check_ratio(1, 3'b100, 6 * T8, 0.5);
          check_ratio(1, 3'b101, 8 * T8, 0.5);
          check_ratio(1, 3'b110, 15 * T8, 0.6);
          check_ratio(1, 3'b111, 12 * T8, 0.5);
          check_ratio(0, 3'b100, 6 * T12, 0.5);
          check_ratio(0, 3'b101, 8 * T12, 0.5);
          check_ratio(0, 3'b110, 15 * T12, 0.6);
          check_ratio(0, 3'b111, 12 * T12, 0.5);
          check_ratio(0, 3'b000, TBYP, 0.5);
          check_ratio(1, 3'b011, TBYP, 0.5);  // sel[1:0] ignored in bypass

          gate_sweep(1, 3'b100, 6 * T8, 3 * T8);
          gate_sweep(1, 3'b101, 8 * T8, 4 * T8);
          gate_sweep(1, 3'b110, 15 * T8, 6 * T8);
          gate_sweep(1, 3'b111, 12 * T8, 6 * T8);
          gate_sweep(0, 3'b100, 6 * T12, 3 * T12);
          gate_sweep(0, 3'b101, 8 * T12, 4 * T12);
          gate_sweep(0, 3'b110, 15 * T12, 6 * T12);
          gate_sweep(0, 3'b111, 12 * T12, 6 * T12);
          gate_sweep(0, 3'b000, TBYP, TBYP / 2);
          phyTestClkEn = 1'b1;

          // Disable latency, 12G /15: PhyTestClk stays high after the last pulse.
          PLL_sel = 1'b0;
          sel = 3'b110;
          t_src = 15 * T12;
          #(10 * t_src);
          phyTestClkEn = 1'b0;
          t_en = $realtime;
          clear;
          #(6 * t_src);
          lat = (t_rise - t_en) / t_src;
          $display("disable: last pulse ends %.2f output cycles after phyTestClkEn falls, min high %.1f ps", lat, min_high);
          if (lat < 1.5 || lat > 4.0) $fatal(1, "disable latency %.2f cycles", lat);
          if (min_high < 0.6 * t_src - 1.0) $fatal(1, "runt on disable");
          clear;
          #(6 * t_src);
          if (rises + falls != 0 || PhyTestClk !== 1'b1) $fatal(1, "PhyTestClk not held high after disable");

          // rst while running, 8G /6: stops within two output cycles, no runt.
          PLL_sel = 1'b1;
          sel = 3'b100;
          phyTestClkEn = 1'b1;
          t_src = 6 * T8;
          #(10 * t_src);
          @(posedge PhyTestClk);
          #(0.3 * t_src);
          rst = 1'b1;
          t_en = $realtime;
          clear;
          #(6 * t_src);
          lat = (t_rise - t_en) / t_src;
          $display("rst: PhyTestClk high for good %.2f output cycles after rst, %0d pulses, min low %.1f ps",
                   lat, falls, min_low);
          if (lat > 2.0) $fatal(1, "rst took %.2f cycles to stop PhyTestClk", lat);
          if (min_low < 0.45 * t_src) $fatal(1, "runt on rst");
          clear;
          #(4 * t_src);
          if (rises + falls != 0 || PhyTestClk !== 1'b1) $fatal(1, "PhyTestClk not held high in rst");

          // Released: back to /6.
          rst = 1'b0;
          #(10 * t_src);
          check_ratio(1, 3'b100, 6 * T8, 0.5);

          $display("TEST PASSED");
          $finish;
        end
      endmodule
    """.trim
  )
}

class PhyTestDivCoreHarness extends RawModule {
  val dut = Module(new PhyTestDivCore()(includeDefaultModels = true))
  val bench = Module(new PhyTestDivCoreBench)
  dut.io.PLLclk_8G := bench.PLLclk_8G
  dut.io.PLLclk_12G := bench.PLLclk_12G
  dut.io.PLL_sel := bench.PLL_sel
  dut.io.clk_bypass := bench.clk_bypass
  dut.io.sel := bench.sel
  dut.io.phyTestClkEn := bench.phyTestClkEn
  dut.io.rst := bench.rst
  bench.PhyTestClk := dut.io.PhyTestClk
}

class PhyTestDivCoreSpec extends AnyFunSpec {
  implicit val p: Parameters = Parameters.empty

  describe("phytest_div_core") {
    it("should divide, gate and reset as the delivered cell using Verilator") {
      Utils.simulate(
        new PhyTestDivCoreHarness,
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "PhyTestDivCore_should_divide_gate_reset"
      )
    }
  }
}

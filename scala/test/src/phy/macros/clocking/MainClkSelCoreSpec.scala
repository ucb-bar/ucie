package edu.berkeley.cs.uciedigital.phy.macros.clocking

import chisel3._
import chisel3.experimental.ExtModule
import org.chipsalliance.cde.config.Parameters
import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.Utils

// Drives `main_clk_sel_core` and checks, against the cell's behaviour:
//   - every source (`mainClkSel` 0 12 GHz, 1 8 GHz, 2 X2 of 8 GHz, 3 a 16 GHz
//     bypass) at every ratio of both outputs: /2, /1, static 0, /4;
//   - the X2 clock's residual distortion: periods alternating about 63.2 /
//     61.8 ps with 31 ps high pulses at /1, which the /2 carries as a
//     duty cycle within 2 % of 50, while /4 stays at 50 %;
//   - the TxClkQ phase steps at 12 GHz: one main clock period per rotate code,
//     and half a period from `S2DSel`.
// No gate: both outputs run whenever their source does.
class MainClkSelCoreBench(s2dBOk: Boolean) extends ExtModule {
  override val desiredName =
    if (s2dBOk) "MainClkSelCoreBench" else "MainClkSelCoreBadS2DBench"
  val PLLclk_8G = IO(Output(Clock()))
  val PLLclk_12G = IO(Output(Clock()))
  val clk_bypass = IO(Output(Clock()))
  val mainClkSel = IO(Output(UInt(2.W)))
  val TxClkSel = IO(Output(UInt(2.W)))
  val TxClkQSel = IO(Output(UInt(2.W)))
  val TxClkQDiv2PhaseSel = IO(Output(Bool()))
  val TxClkQDiv2PhaseS2DSel = IO(Output(Bool()))
  val TxClkQDiv2PhaseS2DSel_B = IO(Output(Bool()))
  val TxClkQDiv4PhaseSel = IO(Output(UInt(2.W)))
  val TxClkQDiv4PhaseS2DSel = IO(Output(Bool()))
  val TxClkQDiv4PhaseS2DSel_B = IO(Output(Bool()))
  val TxClk = IO(Input(Clock()))
  val TxClkQ = IO(Input(Clock()))

  // The bad bench ties S2DSel_B to S2DSel instead of its complement, and
  // must be stopped by the model's check.
  private val s2dB = if (s2dBOk) "~" else ""
  private val body =
    if (s2dBOk) "run_all;"
    else """#(1000.0);
          $display("NO ERROR: S2DSel_B equal to S2DSel was not caught");"""

  setInline(
    s"$desiredName.sv",
    s"""
      module $desiredName(
        output reg PLLclk_8G,
        output reg PLLclk_12G,
        output reg clk_bypass,
        output reg [1:0] mainClkSel,
        output reg [1:0] TxClkSel,
        output reg [1:0] TxClkQSel,
        output reg TxClkQDiv2PhaseSel,
        output reg TxClkQDiv2PhaseS2DSel,
        output TxClkQDiv2PhaseS2DSel_B,
        output reg [1:0] TxClkQDiv4PhaseSel,
        output reg TxClkQDiv4PhaseS2DSel,
        output TxClkQDiv4PhaseS2DSel_B,
        input TxClk,
        input TxClkQ
      );
        timeunit 1ps;
        timeprecision 1fs;

        localparam real T8 = 125.0;
        localparam real T12 = 1000.0 / 12.0;
        localparam real TBYP = 62.5;  // 16 GHz bypass clock

        assign TxClkQDiv2PhaseS2DSel_B = ${s2dB}TxClkQDiv2PhaseS2DSel;
        assign TxClkQDiv4PhaseS2DSel_B = ${s2dB}TxClkQDiv4PhaseS2DSel;

        initial begin
          $$dumpfile("waveform.vcd");
          $$dumpvars;
        end

        initial PLLclk_8G = 1'b0;
        always #(T8 / 2) PLLclk_8G = ~PLLclk_8G;
        initial PLLclk_12G = 1'b0;
        always #(T12 / 2) PLLclk_12G = ~PLLclk_12G;
        initial clk_bypass = 1'b0;
        always #(TBYP / 2) clk_bypass = ~clk_bypass;

        // Edges, high time, shortest and longest period and shortest high
        // pulse of each output, and the last TxClk rise (for the phase).
        integer d_rises = 0, q_rises = 0;
        real d_rise = -1.0, q_rise = -1.0, d_high = 0.0, q_high = 0.0;
        real d_pmin = 1.0e9, d_pmax = 0.0, d_hmin = 1.0e9;
        real q_pmin = 1.0e9, q_pmax = 0.0;
        always @(posedge TxClk) begin
          if (d_rise >= 0.0) begin
            if ($$realtime - d_rise < d_pmin) d_pmin = $$realtime - d_rise;
            if ($$realtime - d_rise > d_pmax) d_pmax = $$realtime - d_rise;
          end
          d_rises++;
          d_rise = $$realtime;
        end
        always @(negedge TxClk) if (d_rise >= 0.0) begin
          d_high += $$realtime - d_rise;
          if ($$realtime - d_rise < d_hmin) d_hmin = $$realtime - d_rise;
        end
        always @(posedge TxClkQ) begin
          if (q_rise >= 0.0) begin
            if ($$realtime - q_rise < q_pmin) q_pmin = $$realtime - q_rise;
            if ($$realtime - q_rise > q_pmax) q_pmax = $$realtime - q_rise;
          end
          q_rises++;
          q_rise = $$realtime;
        end
        always @(negedge TxClkQ) if (q_rise >= 0.0) q_high += $$realtime - q_rise;

        task automatic clear;
          d_rises = 0;
          q_rises = 0;
          d_rise = -1.0;
          q_rise = -1.0;
          d_high = 0.0;
          q_high = 0.0;
          d_pmin = 1.0e9;
          d_pmax = 0.0;
          d_hmin = 1.0e9;
          q_pmin = 1.0e9;
          q_pmax = 0.0;
        endtask

        // Both outputs at one setting, over 64 periods of the slower one.
        // t_out = 0: static 0 expected.
        real f_d, f_q, duty_d, duty_q, win;
        task automatic check(input [1:0] src, input [1:0] dsel, input [1:0] qsel,
                             input real t_d, input real t_q, input real duty_exp);
          mainClkSel = src;
          TxClkSel = dsel;
          TxClkQSel = qsel;
          #(500.0);
          win = 64.0 * ((t_d > t_q) ? t_d : t_q);
          if (win == 0.0) win = 2000.0;
          @(posedge PLLclk_8G);
          clear;
          #(win);
          f_d = d_rises * 1.0e6 / win;
          f_q = q_rises * 1.0e6 / win;
          duty_d = d_high / win;
          duty_q = q_high / win;
          $$display("t %.1f ns, mainClkSel %0d TxClkSel %0d TxClkQSel %0d: TxClk %.1f MHz duty %.3f, TxClkQ %.1f MHz duty %.3f",
                    $$realtime / 1000.0, src, dsel, qsel, f_d, duty_d, f_q, duty_q);
          if (t_d == 0.0) begin
            if (d_rises != 0 || TxClk !== 1'b0) $$fatal(1, "TxClk not static 0");
          end else begin
            if (f_d < 0.98e6 / t_d || f_d > 1.02e6 / t_d) $$fatal(1, "wrong TxClk frequency");
            if (duty_exp > 0.0 && (duty_d < duty_exp - 0.02 || duty_d > duty_exp + 0.02))
              $$fatal(1, "wrong TxClk duty cycle");
          end
          if (t_q == 0.0) begin
            if (q_rises != 0 || TxClkQ !== 1'b0) $$fatal(1, "TxClkQ not static 0");
          end else begin
            if (f_q < 0.98e6 / t_q || f_q > 1.02e6 / t_q) $$fatal(1, "wrong TxClkQ frequency");
            if (duty_exp > 0.0 && (duty_q < duty_exp - 0.02 || duty_q > duty_exp + 0.02))
              $$fatal(1, "wrong TxClkQ duty cycle");
          end
        endtask

        // The four ratios of one source: TxClkSel and TxClkQSel stepped
        // together, then crossed once (TxClk /4, TxClkQ /2).
        task automatic check_source(input [1:0] src, input real ui);
          check(src, 2'd0, 2'd0, 2 * ui, 2 * ui, 0.5);
          check(src, 2'd1, 2'd1, ui, ui, -1.0);
          check(src, 2'd2, 2'd2, 0.0, 0.0, -1.0);
          check(src, 2'd3, 2'd3, 4 * ui, 4 * ui, 0.5);
          check(src, 2'd3, 2'd0, 4 * ui, 2 * ui, 0.5);
        endtask

        // TxClkQ rise after TxClk rise, in main clock periods, modulo n.
        real lag;
        task automatic phase(input integer n, output real lag_ui);
          #(8 * n * T12);
          @(posedge TxClkQ);
          lag_ui = ($$realtime - d_rise) / T12;
          while (lag_ui >= n - 0.25) lag_ui -= n;
          while (lag_ui < -0.25) lag_ui += n;
        endtask

        integer c, s;
        real lag0, want;
        task automatic run_all;
          TxClkQDiv2PhaseSel = 1'b0;
          TxClkQDiv2PhaseS2DSel = 1'b1;
          TxClkQDiv4PhaseSel = 2'd0;
          TxClkQDiv4PhaseS2DSel = 1'b1;

          check_source(2'd0, T12);
          check_source(2'd1, T8);
          check_source(2'd3, TBYP);

          // X2: all ratios, ideal frequencies, near-50 % duty.
          check(2'd2, 2'd1, 2'd1, TBYP, TBYP, -1.0);
          $$display("X2 /1: periods %.2f .. %.2f ps, shortest high %.2f ps", d_pmin, d_pmax, d_hmin);
          if (d_pmin < 61.3 || d_pmin > 62.3 || d_pmax < 62.7 || d_pmax > 63.7)
            $$fatal(1, "X2 periods do not alternate 61.8 / 63.2 ps");
          if (d_hmin < 30.5 || d_hmin > 31.5) $$fatal(1, "X2 high pulse is not 31 ps");
          check(2'd2, 2'd0, 2'd0, 2 * TBYP, 2 * TBYP, -1.0);
          $$display("X2 /2: duty %.3f (TxClk), %.3f (TxClkQ)", duty_d, duty_q);
          if (duty_d < 0.48 || duty_d > 0.52 || duty_q < 0.48 || duty_q > 0.52)
            $$fatal(1, "X2 /2 duty is not within 2 percent of 50");
          check(2'd2, 2'd3, 2'd3, 4 * TBYP, 4 * TBYP, 0.5);
          check(2'd2, 2'd2, 2'd2, 0.0, 0.0, -1.0);

          // TxClkQ phase at 12 GHz.
          mainClkSel = 2'd0;
          TxClkSel = 2'd3;
          TxClkQSel = 2'd3;
          for (s = 1; s >= 0; s--) begin
            TxClkQDiv4PhaseS2DSel = s;
            for (c = 0; c < 4; c++) begin
              TxClkQDiv4PhaseSel = c;
              phase(4, lag);
              if (c == 0) lag0 = lag;
              want = lag0 + c;
              while (want >= 3.75) want -= 4;
              $$display("/4 S2DSel %0d Div4PhaseSel %0d: TxClkQ lags TxClk by %.2f UI", s, c, lag);
              if (lag < want - 0.01 || lag > want + 0.01) $$fatal(1, "/4 rotate step is not 1 UI");
              if (s == 1 && lag - $$floor(lag + 0.01) > 0.02) $$fatal(1, "S2DSel 1 is not on TxClk's edges");
              if (s == 0 && (lag - $$floor(lag) < 0.49 || lag - $$floor(lag) > 0.51))
                $$fatal(1, "S2DSel 0 is not half a UI off TxClk's edges");
            end
          end
          TxClkSel = 2'd0;
          TxClkQSel = 2'd0;
          for (s = 1; s >= 0; s--) begin
            TxClkQDiv2PhaseS2DSel = s;
            for (c = 0; c < 2; c++) begin
              TxClkQDiv2PhaseSel = c;
              phase(2, lag);
              if (c == 0) lag0 = lag;
              want = lag0 + c;
              while (want >= 1.75) want -= 2;
              $$display("/2 S2DSel %0d Div2PhaseSel %0d: TxClkQ lags TxClk by %.2f UI", s, c, lag);
              if (lag < want - 0.01 || lag > want + 0.01) $$fatal(1, "/2 rotate step is not 1 UI");
              if (s == 0 && (lag - $$floor(lag) < 0.49 || lag - $$floor(lag) > 0.51))
                $$fatal(1, "S2DSel 0 is not half a UI off TxClk's edges");
            end
          end
          $$display("TEST PASSED");
        endtask

        initial begin
          mainClkSel = 2'd0;
          TxClkSel = 2'd1;
          TxClkQSel = 2'd1;
          TxClkQDiv2PhaseSel = 1'b0;
          TxClkQDiv2PhaseS2DSel = 1'b1;
          TxClkQDiv4PhaseSel = 2'd0;
          TxClkQDiv4PhaseS2DSel = 1'b1;
          $body
          $$finish;
        end
      endmodule
    """.trim
  )
}

// `Utils.simulate` takes the top module's name from the class's, so each
// bench gets its own harness class.
abstract class MainClkSelCoreHarnessBase(s2dBOk: Boolean) extends RawModule {
  val dut = Module(new MainClkSelCore()(includeDefaultModels = true))
  val bench = Module(new MainClkSelCoreBench(s2dBOk))
  dut.io.PLLclk_8G := bench.PLLclk_8G
  dut.io.PLLclk_12G := bench.PLLclk_12G
  dut.io.clk_bypass := bench.clk_bypass
  dut.io.mainClkSel := bench.mainClkSel
  dut.io.TxClkSel := bench.TxClkSel
  dut.io.TxClkQSel := bench.TxClkQSel
  dut.io.TxClkQDiv2PhaseSel := bench.TxClkQDiv2PhaseSel
  dut.io.TxClkQDiv2PhaseS2DSel := bench.TxClkQDiv2PhaseS2DSel
  dut.io.TxClkQDiv2PhaseS2DSel_B := bench.TxClkQDiv2PhaseS2DSel_B
  dut.io.TxClkQDiv4PhaseSel := bench.TxClkQDiv4PhaseSel
  dut.io.TxClkQDiv4PhaseS2DSel := bench.TxClkQDiv4PhaseS2DSel
  dut.io.TxClkQDiv4PhaseS2DSel_B := bench.TxClkQDiv4PhaseS2DSel_B
  bench.TxClk := dut.io.TxClk
  bench.TxClkQ := dut.io.TxClkQ
}

class MainClkSelCoreHarness extends MainClkSelCoreHarnessBase(true)
class MainClkSelCoreBadS2DHarness extends MainClkSelCoreHarnessBase(false)

// `main_clk_sel_core` on the 12 GHz PLL model, as in `ClockingTile`: the PLL
// locks from its reset settings, then the main clock (`mainClkSel` 0) is
// divided /1, /2 and /4 on both outputs. Each must run at 12, 6 and 3 GHz,
// 0.1 % (the PLL's bang-bang dither averaged over 1 us), with 50 +/- `dutyTol`
// duty, whatever the PLL's own duty (`pllDuty`): the duty-cycle corrector
// restores it at /1, the dividers at /2 and /4.
class MainClkSelCorePll12Bench(pllDuty: Double, dutyTol: Double)
    extends ExtModule {
  override val desiredName =
    s"MainClkSelCorePll12Bench_d${(pllDuty * 1000).round}"
  val s = ClockingTile.pll12Settings
  val clk_ref = IO(Output(Clock()))
  val pll_reset = IO(Output(Bool()))
  val Dbias = IO(Output(UInt(9.W)))
  val mainClkSel = IO(Output(UInt(2.W)))
  val TxClkSel = IO(Output(UInt(2.W)))
  val TxClk = IO(Input(Clock()))
  val TxClkQ = IO(Input(Clock()))

  setInline(
    s"$desiredName.sv",
    s"""
      module $desiredName(
        output reg clk_ref,
        output reg pll_reset,
        output reg [8:0] Dbias,
        output [1:0] mainClkSel,
        output reg [1:0] TxClkSel,
        input TxClk,
        input TxClkQ
      );
        timeunit 1ps;
        timeprecision 1fs;
        localparam real F_MAIN_MHZ = 12000.0;
        localparam real DUTY_TOL = ${dutyTol};
        assign mainClkSel = 2'd0;

        initial clk_ref = 1'b0;
        always #(5.0e3) clk_ref = ~clk_ref;  // 100 MHz

        integer d_rises = 0, q_rises = 0;
        real d_rise = -1.0, q_rise = -1.0, d_high = 0.0, q_high = 0.0;
        always @(posedge TxClk) begin d_rises++; d_rise = $$realtime; end
        always @(negedge TxClk) if (d_rise >= 0.0) d_high += $$realtime - d_rise;
        always @(posedge TxClkQ) begin q_rises++; q_rise = $$realtime; end
        always @(negedge TxClkQ) if (q_rise >= 0.0) q_high += $$realtime - q_rise;

        task automatic check(input [1:0] sel, input integer div);
          real f_d, f_q, f_exp, duty_d, duty_q;
          TxClkSel = sel;
          #(10000.0);
          @(posedge TxClk);
          d_rises = 0; q_rises = 0; d_high = 0.0; q_high = 0.0;
          d_rise = -1.0; q_rise = -1.0;
          #(1.0e6);
          f_d = d_rises / 1.0;
          f_q = q_rises / 1.0;
          f_exp = F_MAIN_MHZ / div;
          duty_d = d_high / (d_rises * 1.0e6 / f_d);
          duty_q = q_high / (q_rises * 1.0e6 / f_q);
          $$display("/%0d: TxClk %.1f MHz, %.1f %% high; TxClkQ %.1f MHz, %.1f %% high",
                    div, f_d, 100.0 * duty_d, f_q, 100.0 * duty_q);
          if (f_d < 0.999 * f_exp || f_d > 1.001 * f_exp || f_q < 0.999 * f_exp || f_q > 1.001 * f_exp)
            $$fatal(1, "/%0d: expected %.1f MHz", div, f_exp);
          if (duty_d < 0.5 - DUTY_TOL || duty_d > 0.5 + DUTY_TOL ||
              duty_q < 0.5 - DUTY_TOL || duty_q > 0.5 + DUTY_TOL)
            $$fatal(1, "/%0d: duty cycle off 50 %%", div);
        endtask

        initial begin
          pll_reset = 1'b1;
          Dbias = 9'd0;
          TxClkSel = 2'd2;
          #(1.0e5);
          Dbias = 9'd${s.dbias};
          #(1.0e5);
          pll_reset = 1'b0;
          #(60.0e6);  // locks in 25-45 us
          check(2'd1, 1);
          check(2'd0, 2);
          check(2'd3, 4);
          $$display("TEST PASSED");
          $$finish;
        end
      endmodule
    """.trim
  )
}

abstract class MainClkSelCorePll12HarnessBase(pllDuty: Double, dutyTol: Double)
    extends RawModule {
  implicit val includeDefaultModels: Boolean = true
  val s = ClockingTile.pll12Settings
  val pll = Module(
    new Pll12g(Map("DUTY" -> chisel3.experimental.DoubleParam(pllDuty)))
  )
  val dut = Module(new MainClkSelCore)
  val bench = Module(new MainClkSelCorePll12Bench(pllDuty, dutyTol))
  pll.io.clk_ref := bench.clk_ref
  pll.io.reset := bench.pll_reset
  pll.io.auto_en := s.autoEn.B
  pll.io.kp := s.kp.U
  pll.io.ki := s.ki.U
  pll.io.code_init := s.codeInit.U
  pll.io.code_byp := s.codeByp.U
  pll.io.Dbias := bench.Dbias
  dut.io.PLLclk_8G := false.B.asClock
  dut.io.PLLclk_12G := pll.io.clk_out
  dut.io.clk_bypass := false.B.asClock
  dut.io.mainClkSel := bench.mainClkSel
  dut.io.TxClkSel := bench.TxClkSel
  dut.io.TxClkQSel := bench.TxClkSel
  dut.io.TxClkQDiv2PhaseSel := false.B
  dut.io.TxClkQDiv2PhaseS2DSel := true.B
  dut.io.TxClkQDiv2PhaseS2DSel_B := false.B
  dut.io.TxClkQDiv4PhaseSel := 0.U
  dut.io.TxClkQDiv4PhaseS2DSel := true.B
  dut.io.TxClkQDiv4PhaseS2DSel_B := false.B
  bench.TxClk := dut.io.TxClk
  bench.TxClkQ := dut.io.TxClkQ
}

// A 50 % PLL, and one at 42 %, whose /1 output the corrector must bring back
// to within 1.5 % of 50.
class MainClkSelCorePll12Harness
    extends MainClkSelCorePll12HarnessBase(0.5, 0.05)
class MainClkSelCorePll12SkewedHarness
    extends MainClkSelCorePll12HarnessBase(0.42, 0.015)

class MainClkSelCoreSpec extends AnyFunSpec {
  implicit val p: Parameters = Parameters.empty

  describe("main_clk_sel_core") {
    it(
      "should select, divide and rotate as the cell does using Verilator"
    ) {
      Utils.simulate(
        new MainClkSelCoreHarness,
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "MainClkSelCore_should_select_divide_rotate"
      )
    }

    it(
      "should divide the locked 12 GHz PLL by 1, 2 and 4 using Verilator"
    ) {
      Utils.simulate(
        new MainClkSelCorePll12Harness,
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "MainClkSelCore_pll12_divide"
      )
    }

    it(
      "should restore a 42 % duty 12 GHz PLL clock to 50 % at /1 using Verilator"
    ) {
      Utils.simulate(
        new MainClkSelCorePll12SkewedHarness,
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "MainClkSelCore_pll12_duty42"
      )
    }

    it("should stop the simulation when S2DSel_B is not ~S2DSel") {
      intercept[os.SubprocessException] {
        Utils.simulate(
          new MainClkSelCoreBadS2DHarness,
          Utils.writeVerilatorSimScript,
          Utils.buildRoot / "MainClkSelCore_bad_s2d_b"
        )
      }
    }
  }
}

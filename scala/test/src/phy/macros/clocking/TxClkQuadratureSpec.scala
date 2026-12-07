package edu.berkeley.cs.uciedigital.phy.macros.clocking

import chisel3._
import chisel3.experimental.ExtModule
import org.chipsalliance.cde.config.Parameters
import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.Utils

// The TX clock path as `ClockingTile` wires it: `main_clk_sel_core` makes
// TxClk and TxClkQ, TxClkQ goes through `global_delayline_v6`, and
// `global_delayline_gate` gates both. The goal: every TxClkQ_out pulse comes
// after its TxClk_out pulse, within one TxClk period, so the gate opens and
// shuts on the same pair of pulses.
//
// The phase is how far each delayed TxClkQ rise comes after the last TxClk
// rise at the gate. Tap 0 (`clkGateEdgeSel` 0) pairs each TxClkQ pulse with
// the TxClk pulse before it at any phase; its race is at the TxClk rises.
// Tap 1 pairs with the TxClk pulse before only while TxClkQ rises before
// TxClk falls (after, with the one after, so TxClkQ would lead); its race is
// at the TxClk fall. The rule: the tap with the larger margin to its race,
// tap 1 only where it is valid. At 50 % duty and even periods that is
// `clkGateEdgeSel` = 1 below T/4, 0 from T/4 on, with at least T/4 of margin
// up to 0.75 T. As the phase nears T the margin goes to 0 whatever the
// setting: TxClkQ there is either just under a period after TxClk or just
// before the next one. The X2 source at /1 has a 32 % TxClk and periods
// alternating by 8.5 ps, so its tap-1 race moves to 0.32 T and its TxClkQ
// rises can straddle a TxClk rise, every other one on each side. Settings
// with less than `MIN_MARGIN` to the race whichever tap is chosen are
// reported as race-limited and not held to the check.
//
// For every source (`mainClkSel`: 8 GHz, 12 GHz, a 16 GHz bypass clock and
// the 16 GHz X2 of 8 GHz, with its duty-cycle distortion), every ratio (/1,
// /2, /4), every TxClkQ phase code (rotate and S2D) and a sweep of `Dctrl`:
// measure the phase, toggle `clkEn` with the rule's setting and with the
// other, and check the pairing. The rule must always pass; the other setting
// must fail somewhere, or the check is not working. The source, ratio, phase
// code and `Dctrl` change only while the gate is shut, and no pulse may leak
// out then; no output pulse may be shorter than the shortest at the gate's
// input. Each setting goes to `pairing.csv` in the sim directory. (The model
// is ideal at 16 GHz; the post-layout cell drops X2 pulses and its /2 and /4
// fail above about 13 GHz.)
class TxClkQuadratureBench extends ExtModule {
  val PLLclk_8G = IO(Output(Clock()))
  val PLLclk_12G = IO(Output(Clock()))
  val clk_bypass = IO(Output(Clock()))
  val mainClkSel = IO(Output(UInt(2.W)))
  val TxClkSel = IO(Output(UInt(2.W)))
  val TxClkQDiv2PhaseSel = IO(Output(Bool()))
  val TxClkQDiv2PhaseS2DSel = IO(Output(Bool()))
  val TxClkQDiv4PhaseSel = IO(Output(UInt(2.W)))
  val TxClkQDiv4PhaseS2DSel = IO(Output(Bool()))
  val Dctrl = IO(Output(UInt(ClockingTile.phaseSelWidth.W)))
  val clkEn = IO(Output(Bool()))
  val clkGateEdgeSel = IO(Output(Bool()))
  val rst = IO(Output(Bool()))
  // The gate's inputs, for the phase, and its outputs.
  val gateTxClk = IO(Input(Clock()))
  val gateTxClkQ = IO(Input(Clock()))
  val TxClk_out = IO(Input(Clock()))
  val TxClkQ_out = IO(Input(Clock()))

  setInline(
    "TxClkQuadratureBench.sv",
    """
      module TxClkQuadratureBench(
        output reg PLLclk_8G,
        output reg PLLclk_12G,
        output reg clk_bypass,
        output reg [1:0] mainClkSel,
        output reg [1:0] TxClkSel,
        output reg TxClkQDiv2PhaseSel,
        output reg TxClkQDiv2PhaseS2DSel,
        output reg [1:0] TxClkQDiv4PhaseSel,
        output reg TxClkQDiv4PhaseS2DSel,
        output reg [63:0] Dctrl,
        output reg clkEn,
        output reg clkGateEdgeSel,
        output reg rst,
        input gateTxClk,
        input gateTxClkQ,
        input TxClk_out,
        input TxClkQ_out
      );
        timeunit 1ps;
        timeprecision 1fs;

        localparam real T8 = 125.0;
        localparam real T12 = 1000.0 / 12.0;
        localparam real T16 = 62.5;
        localparam real LINE_MAX = 1050.0 + 110.0;  // slow corner, code 64, with margin

        initial clk_bypass = 1'b0;
        always #(T16 / 2) clk_bypass = ~clk_bypass;

        initial begin
          $dumpfile("waveform.vcd");
          $dumpvars;
        end

        initial PLLclk_8G = 1'b0;
        always #(T8 / 2) PLLclk_8G = ~PLLclk_8G;
        initial PLLclk_12G = 1'b0;
        always #(T12 / 2) PLLclk_12G = ~PLLclk_12G;

        // The gate's input edges, for the phase.
        realtime gd_rise = -1;
        always @(posedge gateTxClk) gd_rise = $realtime;

        // Output rises, in order; runts: an output high pulse shorter than
        // the shortest high pulse at the gate's input (the X2 source's are
        // short by design); leaks: any output edge while the gate is shut.
        real d_t [$];
        real q_t [$];
        realtime d_r = -1, q_r = -1, gd_r = -1, gq_r = -1;
        real t_out, in_min_d = 1.0e9, in_min_q = 1.0e9;
        integer runts = 0, leaks = 0;
        bit quiet = 1'b0;
        always @(posedge gateTxClkQ) gq_r = $realtime;
        always @(negedge gateTxClk) if (gd_rise >= 0 && $realtime - gd_rise < in_min_d) in_min_d = $realtime - gd_rise;
        always @(negedge gateTxClkQ) if (gq_r >= 0 && $realtime - gq_r < in_min_q) in_min_q = $realtime - gq_r;
        always @(posedge TxClk_out) begin
          d_t.push_back($realtime);
          d_r = $realtime;
          if (quiet) leaks++;
        end
        always @(posedge TxClkQ_out) begin
          q_t.push_back($realtime);
          q_r = $realtime;
          if (quiet) leaks++;
        end
        always @(negedge TxClk_out) if (d_r >= 0 && $realtime - d_r < in_min_d - 0.5) runts++;
        always @(negedge TxClkQ_out) if (q_r >= 0 && $realtime - q_r < in_min_q - 0.5) runts++;

        // The phase of each delayed TxClkQ rise at the gate: how far after the
        // last TxClk rise, against that TxClk period and high time (the X2
        // source's periods alternate and its /1 high time is short, so neither
        // is t_out or t_out / 2 there). From 12 TxClkQ rises:
        //   m0: tap 0's margin, to the nearer TxClk rise (its race);
        //   m1: tap 1's margin, to the TxClk fall (its race), or -1 if some
        //       TxClkQ rise is after the fall (tap 1 would pair it with the
        //       TxClk pulse after, so TxClkQ would lead);
        //   ph_min, ph_max: the phase range, in TxClk periods.
        real gdq [$];   // gate TxClk rises
        real gfq [$];   // gate TxClk falls
        real gqq [$];   // gate TxClkQ rises
        bit collecting = 1'b0;
        always @(posedge gateTxClk) if (collecting) gdq.push_back($realtime);
        always @(negedge gateTxClk) if (collecting) gfq.push_back($realtime);
        always @(posedge gateTxClkQ) if (collecting) gqq.push_back($realtime);
        real m0, m1, ph_min, ph_max, phase;
        integer i, j, jf;
        real ph, per, h;
        task automatic measure_phase;
          #(LINE_MAX + 10 * t_out);
          gdq.delete();
          gfq.delete();
          gqq.delete();
          collecting = 1'b1;
          #(14 * t_out);
          collecting = 1'b0;
          m0 = 1.0e9;
          m1 = 1.0e9;
          ph_min = 1.0e9;
          ph_max = -1.0e9;
          for (i = 0; i < gqq.size(); i++) begin
            j = -1;
            for (int k2 = 0; k2 + 1 < gdq.size(); k2++)
              if (gdq[k2] <= gqq[i] && gqq[i] < gdq[k2 + 1]) j = k2;
            if (j >= 0) begin
              ph = gqq[i] - gdq[j];
              per = gdq[j + 1] - gdq[j];
              jf = -1;
              for (int k2 = 0; k2 < gfq.size(); k2++)
                if (jf < 0 && gfq[k2] > gdq[j]) jf = k2;
              h = (jf >= 0) ? gfq[jf] - gdq[j] : per / 2;
              if (ph < m0) m0 = ph;
              if (per - ph < m0) m0 = per - ph;
              if (m1 >= 0.0) m1 = (ph >= h) ? -1.0 : ((h - ph < m1) ? h - ph : m1);
              if (ph / per < ph_min) ph_min = ph / per;
              if (ph / per > ph_max) ph_max = ph / per;
            end
          end
          phase = ph_min;
        endtask

        // One burst with the given setting: 1 if every TxClkQ_out pulse is
        // after its TxClk_out pulse, within a period; lag_min/max in periods.
        real lag, lag_min, lag_max;
        integer n_d, n_q, k;
        task automatic burst(input bit sel, output bit ok);
          clkGateEdgeSel = sel;
          #(3 * t_out);
          d_t.delete();
          q_t.delete();
          #(0.37 * t_out);
          quiet = 1'b0;
          clkEn = 1'b1;
          #(16 * t_out);
          #(0.41 * t_out);
          clkEn = 1'b0;
          #(LINE_MAX + 14 * t_out);
          quiet = 1'b1;
          n_d = d_t.size();
          n_q = q_t.size();
          ok = (n_d == n_q) && n_d > 0;
          lag_min = 1.0e9;
          lag_max = -1.0e9;
          for (k = 0; k < n_d && k < n_q; k++) begin
            lag = (q_t[k] - d_t[k]) / t_out;
            if (lag < lag_min) lag_min = lag;
            if (lag > lag_max) lag_max = lag;
            // After its TxClk_out pulse, and before the next TxClk rise.
            if (q_t[k] <= d_t[k] || q_t[k] >= d_t[k] + ((k + 1 < n_d) ? d_t[k + 1] - d_t[k] : t_out)) ok = 0;
          end
        endtask

        function automatic string src_name(input integer s);
          src_name = (s == 0) ? "8G" : (s == 1) ? "12G" : (s == 2) ? "byp16G" : "x2_16G";
        endfunction

        integer fd, src, div, code, ncodes, n, n_step, configs = 0;
        integer rule_fail = 0, other_fail = 0, race_limited = 0, race_limited_fail = 0;
        real margin, min_margin = 1.0e9, min_margin_phase;
        // Below this margin no setting is safe: the race, not the rule.
        localparam real MIN_MARGIN = 2.0;
        bit rule_sel, ok_rule, ok_other;
        real rl_min, rl_max, ot_min, ot_max;
        integer rn_d, rn_q, on_d, on_q;
        initial begin
          fd = $fopen("pairing.csv", "w");
          $fwrite(fd, "src,div,code,taps,period_ps,phase,phase_max,margin_ps,rule_sel,rule_ok,rule_lag_min,rule_lag_max,other_ok,other_lag_min,other_lag_max\n");
          rst = 1'b1;
          clkEn = 1'b0;
          clkGateEdgeSel = 1'b0;
          mainClkSel = 2'd1;
          TxClkSel = 2'd1;
          TxClkQDiv2PhaseSel = 1'b0;
          TxClkQDiv2PhaseS2DSel = 1'b1;
          TxClkQDiv4PhaseSel = 2'd0;
          TxClkQDiv4PhaseS2DSel = 1'b1;
          Dctrl = '0;
          t_out = T8;
          #(10 * T8);
          rst = 1'b0;
          #(10 * T8);
          quiet = 1'b1;

          // 0: 8 GHz, 1: 12 GHz, 2: 16 GHz bypass, 3: X2 of 8 GHz.
          for (src = 0; src < 4; src++) begin
            for (div = 0; div < 3; div++) begin        // /1, /2, /4
              mainClkSel = (src == 0) ? 2'd1 : (src == 1) ? 2'd0 : (src == 2) ? 2'd3 : 2'd2;
              TxClkSel = (div == 0) ? 2'd1 : (div == 1) ? 2'd0 : 2'd3;
              t_out = ((src == 0) ? T8 : (src == 1) ? T12 : T16) * ((div == 0) ? 1 : (div == 1) ? 2 : 4);
              ncodes = (div == 0) ? 1 : (div == 1) ? 4 : 8;
              n_step = (div == 0) ? 4 : 8;
              for (code = 0; code < ncodes; code++) begin
                // code[0]: S2D (1 = the other main clock edge, S2DSel low);
                // the rest: rotate.
                TxClkQDiv2PhaseS2DSel = !code[0];
                TxClkQDiv4PhaseS2DSel = !code[0];
                TxClkQDiv2PhaseSel = code[1];
                TxClkQDiv4PhaseSel = code[2:1];
                for (n = 0; n <= 64; n += n_step) begin
                  Dctrl = (n == 64) ? '1 : ((64'b1 << n) - 1);
                  in_min_d = 1.0e9;
                  in_min_q = 1.0e9;
                  measure_phase;
                  rule_sel = m1 > m0;
                  burst(rule_sel, ok_rule);
                  rl_min = lag_min; rl_max = lag_max; rn_d = n_d; rn_q = n_q;
                  burst(!rule_sel, ok_other);
                  ot_min = lag_min; ot_max = lag_max; on_d = n_d; on_q = n_q;
                  configs++;
                  if (!ok_other) other_fail++;
                  margin = rule_sel ? m1 : m0;
                  if (margin < MIN_MARGIN) begin
                    race_limited++;
                    if (!ok_rule) race_limited_fail++;
                  end else begin
                    if (!ok_rule) rule_fail++;
                    if (margin < min_margin) begin
                      min_margin = margin;
                      min_margin_phase = phase;
                    end
                  end
                  $fwrite(fd, "%0s,%0d,%0d,%0d,%.3f,%.4f,%.4f,%.2f,%0d,%0d,%.4f,%.4f,%0d,%.4f,%.4f\n",
                          src_name(src), (div == 0) ? 1 : (div == 1) ? 2 : 4, code, n, t_out, ph_min, ph_max, margin,
                          rule_sel, ok_rule, rl_min, rl_max, ok_other, ot_min, ot_max);
                  $display("%-6s /%0d code %0d taps %2d: phase %.3f..%.3f T, margin %5.1f ps%s -> edgeSel %0d: %s (lag %.3f..%.3f T, %0d/%0d); other: %s (lag %.3f..%.3f T, %0d/%0d)",
                           src_name(src), (div == 0) ? 1 : (div == 1) ? 2 : 4, code, n, ph_min, ph_max, margin,
                           (margin < MIN_MARGIN) ? " (race-limited)" : "", rule_sel,
                           ok_rule ? "ok" : "FAIL", rl_min, rl_max, rn_d, rn_q,
                           ok_other ? "ok" : "fails", ot_min, ot_max, on_d, on_q);
                  if (!ok_rule && margin >= MIN_MARGIN)
                    $fatal(1, "the rule's edgeSel does not keep TxClkQ within a period after TxClk");
                end
              end
            end
          end
          $fclose(fd);
          $display("%0d settings: %0d race-limited (margin < %.0f ps; %0d of them fail with the rule too); the rule passes all %0d others, smallest margin %.1f ps (phase %.3f T); the other setting fails %0d; %0d runts; %0d leaks",
                   configs, race_limited, MIN_MARGIN, race_limited_fail, configs - race_limited, min_margin, min_margin_phase,
                   other_fail, runts, leaks);
          if (runts != 0) $fatal(1, "runts");
          if (leaks != 0) $fatal(1, "pulses leaked out while the gate was shut");
          if (other_fail == 0) $fatal(1, "the other setting never failed: the check is not working");
          $display("TEST PASSED");
          $finish;
        end
      endmodule
    """.trim
  )
}

// Wired as `ClockingTile` wires them, with the cell's codes driven directly.
class TxClkQuadratureHarness extends RawModule {
  val gen = Module(new MainClkSelCore()(includeDefaultModels = true))
  val line = Module(new GlobalDelayline()(includeDefaultModels = true))
  val gate = Module(new GlobalDelaylineGate()(includeDefaultModels = true))
  val bench = Module(new TxClkQuadratureBench)
  gen.io.PLLclk_8G := bench.PLLclk_8G
  gen.io.PLLclk_12G := bench.PLLclk_12G
  gen.io.clk_bypass := bench.clk_bypass
  gen.io.mainClkSel := bench.mainClkSel
  gen.io.TxClkSel := bench.TxClkSel
  gen.io.TxClkQSel := bench.TxClkSel
  gen.io.TxClkQDiv2PhaseSel := bench.TxClkQDiv2PhaseSel
  gen.io.TxClkQDiv2PhaseS2DSel := bench.TxClkQDiv2PhaseS2DSel
  gen.io.TxClkQDiv2PhaseS2DSel_B := !bench.TxClkQDiv2PhaseS2DSel
  gen.io.TxClkQDiv4PhaseSel := bench.TxClkQDiv4PhaseSel
  gen.io.TxClkQDiv4PhaseS2DSel := bench.TxClkQDiv4PhaseS2DSel
  gen.io.TxClkQDiv4PhaseS2DSel_B := !bench.TxClkQDiv4PhaseS2DSel
  line.io.Dctrl := bench.Dctrl
  line.io.Vin := gen.io.TxClkQ
  gate.io.TxClk := gen.io.TxClk
  gate.io.TxClkQ := line.io.Vout
  gate.io.clkEn := bench.clkEn
  gate.io.clkGateEdgeSel := bench.clkGateEdgeSel
  gate.io.rst := bench.rst
  bench.gateTxClk := gen.io.TxClk
  bench.gateTxClkQ := line.io.Vout
  bench.TxClk_out := gate.io.TxClk_out
  bench.TxClkQ_out := gate.io.TxClkQ_out
}

class TxClkQuadratureSpec extends AnyFunSpec {
  implicit val p: Parameters = Parameters.empty

  describe("main_clk_sel_core + global_delayline_v6 + global_delayline_gate") {
    it(
      "should keep TxClkQ within a period after TxClk with the rule's clkGateEdgeSel using Verilator"
    ) {
      Utils.simulate(
        new TxClkQuadratureHarness,
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "TxClkQuadrature_clkq_after_clk"
      )
    }
  }
}

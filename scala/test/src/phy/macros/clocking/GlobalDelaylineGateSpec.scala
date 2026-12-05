package edu.berkeley.cs.uciedigital.phy.macros.clocking

import chisel3._
import chisel3.experimental.ExtModule
import org.chipsalliance.cde.config.Parameters
import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.Utils

// Sweeps `global_delayline_gate` behind `global_delayline_v6` across a period
// of lag between TxClk and TxClkQ, with and without the delay line, and
// toggles `enable` at random times. With either `edgeSel`, no pulse may be cut short. Each TxClkQ pulse
// must pass or block with the TxClk pulse before it, or with the one after it
// when `edgeSel` is 1 and the lag is over half a period.
//
// The model has no delays, so the race is checked directly. With `edgeSel` set
// as software sets it (1 within a quarter period of a lag of 0), the tap must
// not change within `WINDOW` of a TxClkQ rise. The other setting must,
// somewhere in the sweep, or the check is not working.
class GlobalDelaylineGateLagSweep extends ExtModule {
  val Dctrl = IO(Output(UInt(ClockingTile.phaseSelWidth.W)))
  val Vin = IO(Output(Clock()))
  val VinData = IO(Output(Clock()))
  val enable = IO(Output(Bool()))
  val edgeSel = IO(Output(Bool()))
  val rst = IO(Output(Bool()))
  val Vout = IO(Input(Clock()))
  val VoutData = IO(Input(Clock()))

  setInline(
    "GlobalDelaylineGateLagSweep.sv",
    """
      module GlobalDelaylineGateLagSweep(
        output reg [63:0] Dctrl,
        output reg Vin,
        output reg VinData,
        output reg enable,
        output reg edgeSel,
        output reg rst,
        input Vout,
        input VoutData
      );
        timeunit 1ps;
        timeprecision 1fs;

        // 8 GHz. With no delays, only the lag as a fraction of the period
        // matters.
        localparam real T = 125.0;
        localparam integer LAGS = 40;
        localparam integer TOGGLES = 40;
        // The model's tap, and its delay with every tap off. The line also
        // inverts, which adds half a period.
        localparam real TAP_PS = 1.62;
        localparam real OFS_PS = 823.0;

        // Line settings: none, and enough taps to move the lag a third of a period.
        localparam int SWEEP_TAPS[2] = '{0, 27};
        // Stands in for the TxClkQ flops' setup plus hold. Anything under a
        // quarter period passes with software's tap.
        localparam real WINDOW = 10.0;
        real line_delay = 0.0;
        bit running = 0;
        integer wrong, runts, passed, blocked, near;
        integer total_wrong = 0, total_runts = 0, total_near = 0, other_near = 0;

        // Each TxClk pulse, by index, and whether it got through.
        int dn = 0;
        bit dpass [int];
        always @(posedge VinData) if (running) begin
          automatic int n = dn;
          dn++;
          #(T / 4) dpass[n] = VoutData;
        end

        // Each TxClkQ pulse at the gate: the TxClk pulse before it, and whether
        // it got through.
        int qn = 0;
        bit qpass [int];
        int qafter [int];
        always @(posedge GlobalDelaylineGateHarness.gate.TxClkQ) if (running) begin
          automatic int n = qn;
          qn++;
          qafter[n] = dn - 1;
          #(T / 4) qpass[n] = Vout;
        end

        // No pulse may be cut short. Only falls after a rise count, so the
        // edge from X at time zero is ignored.
        realtime data_rise = -1, q_rise = -1;
        always @(posedge VoutData) data_rise = $realtime;
        always @(negedge VoutData)
          if (data_rise >= 0 && $realtime - data_rise < T / 2 - 0.01) runts++;
        always @(posedge Vout) q_rise = $realtime;
        always @(negedge Vout)
          if (q_rise >= 0 && $realtime - q_rise < T / 2 - 0.01) runts++;

        // The race: the tap changing within `WINDOW` of a TxClkQ rise, on
        // either side.
        realtime tap_change = -1, q_sample = -1;
        always @(GlobalDelaylineGateHarness.gate.en_tap) begin
          tap_change = $realtime;
          if (running && q_sample >= 0 && tap_change - q_sample < WINDOW) near++;
        end
        always @(posedge GlobalDelaylineGateHarness.gate.TxClkQ) begin
          q_sample = $realtime;
          if (running && tap_change >= 0 && q_sample - tap_change < WINDOW) near++;
        end

        real lag, phase;
        bit rule_sel;
        integer t, k, s, j, shift;
        initial begin
          Dctrl = '0; Vin = 0; VinData = 0; enable = 0; edgeSel = 0;
          // Resets the gate before the sweep.
          rst = 1;
          #(T) rst = 0;
          for (t = 0; t < 2; t = t + 1) begin
            Dctrl = (64'b1 << SWEEP_TAPS[t]) - 1;
            line_delay = OFS_PS + SWEEP_TAPS[t] * TAP_PS;
            for (k = 0; k < LAGS; k = k + 1) begin
              lag = (k + 0.5) * T / LAGS;
              // Total lag of the delayed TxClkQ, within a period.
              phase = lag + line_delay + T / 2;
              while (phase >= T) phase = phase - T;
              rule_sel = phase < T / 4 || phase >= 3 * T / 4;
              for (s = 0; s < 2; s = s + 1) begin
                // Changed with the gate shut and settled, so it has no effect.
                edgeSel = (s == 0) ? rule_sel : !rule_sel;
                wrong = 0; runts = 0; passed = 0; blocked = 0; near = 0;
                dn = 0; qn = 0; dpass.delete(); qpass.delete(); qafter.delete();
                running = 1;
                fork
                  while (running) begin #(T / 2) VinData = 1; #(T / 2) VinData = 0; end
                  begin
                    #(lag);
                    while (running) begin #(T / 2) Vin = 1; #(T / 2) Vin = 0; end
                  end
                  begin
                    // Both clocks run all the time on silicon. Here they start
                    // with each run, and TxClkQ reaches the gate only after the
                    // line's delay: no toggle until its flops have clocked.
                    #(lag + line_delay + 4 * T);
                    repeat (TOGGLES) begin
                      #($urandom_range(40 * 125000, 4 * 125000) / 1000.0);
                      enable = ~enable;
                    end
                    #(8 * T);
                    running = 0;
                  end
                join
                #(2 * T + line_delay);
                // Above half a period, the latch's tap follows the TxClk pulse
                // after.
                shift = (edgeSel && phase > T / 2) ? 1 : 0;
                for (j = 0; j < qn; j = j + 1)
                  if (qafter[j] + shift >= 1 && qafter[j] + shift < dn - 1) begin
                    if (qpass[j]) passed++; else blocked++;
                    if (qpass[j] !== dpass[qafter[j] + shift]) wrong++;
                  end
                $display("%2d taps, lag %6.2f ps, edgeSel %0d (%s): %0d of %0d quadrature pulses wrong, %0d runts, %0d close calls",
                         SWEEP_TAPS[t], lag, edgeSel, (s == 0) ? "software's" : "the other",
                         wrong, passed + blocked, runts, near);
                if (passed == 0 || blocked == 0)
                  $fatal(1, "the enable never both opened and shut the gate");
                total_wrong += wrong;
                total_runts += runts;
                if (s == 0) total_near += near;
                else other_near += near;
              end
            end
          end
          if (total_wrong != 0 || total_runts != 0)
            $fatal(1, "%0d quadrature pulses out of step with the data clock, %0d runts",
                   total_wrong, total_runts);
          if (total_near != 0)
            $fatal(1, "%0d samples of the tap within %0.1f ps of it changing",
                   total_near, WINDOW);
          if (other_near == 0)
            $fatal(1, "the other tap never came near the quadrature flops' sampling");
          $display("TEST PASSED");
          $finish;
        end

      endmodule
    """.trim
  )
}

// Wired as `ClockingTile` wires them.
class GlobalDelaylineGateHarness extends RawModule {
  val line = Module(new GlobalDelayline()(includeDefaultModels = true))
  val gate = Module(new GlobalDelaylineGate()(includeDefaultModels = true))
  val sweep = Module(new GlobalDelaylineGateLagSweep)
  line.io.Dctrl := sweep.Dctrl
  line.io.Vin := sweep.Vin
  gate.io.TxClk := sweep.VinData
  gate.io.TxClkQ := line.io.Vout
  gate.io.clkEn := sweep.enable
  gate.io.clkGateEdgeSel := sweep.edgeSel
  gate.io.rst := sweep.rst
  sweep.Vout := gate.io.TxClkQ_out
  sweep.VoutData := gate.io.TxClk_out
}

// `rst` on the gate alone, TxClkQ driven directly at a lag behind TxClk, for
// both `clkGateEdgeSel` settings and two lags:
//   - held in reset at power-up with the clocks running and `clkEn` high,
//     and with `clkEn` toggled during reset: both outputs stay low;
//   - released with `clkEn` low: still low; then a `clkEn` burst: both
//     outputs start and stop with the synchronizer's latency, and pass the
//     same number of pulses;
//   - the intended order, `clkEn` low, outputs shut, then `rst`: no pulses;
//   - asserted while both run (not intended; the model warns): each output's
//     last pulse is whole and starts within a period of `rst` (the last flop
//     on each side and the clock gate cells are not reset, so they follow on
//     the next edge);
//   - no runts anywhere.
class GlobalDelaylineGateResetBench extends ExtModule {
  val TxClk = IO(Output(Clock()))
  val TxClkQ = IO(Output(Clock()))
  val clkEn = IO(Output(Bool()))
  val clkGateEdgeSel = IO(Output(Bool()))
  val rst = IO(Output(Bool()))
  val TxClk_out = IO(Input(Clock()))
  val TxClkQ_out = IO(Input(Clock()))

  setInline(
    "GlobalDelaylineGateResetBench.sv",
    """
      module GlobalDelaylineGateResetBench(
        output reg TxClk,
        output reg TxClkQ,
        output reg clkEn,
        output reg clkGateEdgeSel,
        output reg rst,
        input TxClk_out,
        input TxClkQ_out
      );
        timeunit 1ps;
        timeprecision 1fs;

        localparam real T = 125.0;  // 8 GHz
        real lag = 40.0;

        initial begin
          $dumpfile("waveform.vcd");
          $dumpvars;
        end

        initial TxClk = 1'b0;
        always #(T / 2) TxClk = ~TxClk;
        // TxClk delayed by `lag`, each edge in its own process so a lag over
        // half a period loses none.
        initial TxClkQ = 1'b0;
        always @(posedge TxClk) #(lag) TxClkQ = 1'b1;
        always @(negedge TxClk) #(lag) TxClkQ = 1'b0;

        // Pulses, runts and the last rise of each output.
        integer d_n = 0, q_n = 0, runts = 0;
        realtime d_rise = -1, q_rise = -1;
        realtime d_first = -1, q_first = -1;
        always @(posedge TxClk_out) begin
          d_n++;
          d_rise = $realtime;
          if (d_n == 1) d_first = $realtime;
        end
        always @(negedge TxClk_out)
          if (d_rise >= 0 && $realtime - d_rise < T / 2 - 0.01) runts++;
        always @(posedge TxClkQ_out) begin
          q_n++;
          q_rise = $realtime;
          if (q_n == 1) q_first = $realtime;
        end
        always @(negedge TxClkQ_out)
          if (q_rise >= 0 && $realtime - q_rise < T / 2 - 0.01) runts++;

        task automatic clear;
          d_n = 0;
          q_n = 0;
        endtask

        real t_rst, t_en, t_dis;
        integer i;
        initial begin
          rst = 1'b1;
          clkEn = 1'b1;
          clkGateEdgeSel = 1'b0;
          #(20 * T);
          $display("power-up in reset, clkEn high: %0d TxClk_out, %0d TxClkQ_out pulses", d_n, q_n);
          if (d_n != 0 || q_n != 0) $fatal(1, "outputs run during reset at power-up");

          for (i = 0; i < 4; i++) begin
            clkGateEdgeSel = i[0];
            lag = i[1] ? 100.0 : 40.0;
            $display("lag %.0f ps, edgeSel %0d:", lag, clkGateEdgeSel);

            // clkEn toggled during rst: nothing gets through.
            clear;
            clkEn = 1'b0;
            #(2.4 * T) clkEn = 1'b1;
            #(7.1 * T) clkEn = 1'b0;
            #(3.3 * T);
            $display("  clkEn toggled in rst: %0d TxClk_out, %0d TxClkQ_out pulses", d_n, q_n);
            if (d_n != 0 || q_n != 0) $fatal(1, "outputs run during reset");

            // Released with clkEn low: still shut.
            rst = 1'b0;
            #(20 * T);
            $display("  released, clkEn low: %0d TxClk_out, %0d TxClkQ_out pulses", d_n, q_n);
            if (d_n != 0 || q_n != 0) $fatal(1, "outputs run with clkEn low");

            // A burst: clkEn up, then down. Both outputs start and stop with
            // the synchronizer's latency and pass the same number of pulses.
            #((0.23 + 0.21 * i) * T);
            clkEn = 1'b1;
            t_en = $realtime;
            #(20 * T);
            #((0.61 - 0.13 * i) * T);
            clkEn = 1'b0;
            t_dis = $realtime;
            #(12 * T);
            $display("  burst: first TxClk_out %.2f, TxClkQ_out %.2f periods after clkEn rose; last %.2f, %.2f periods after it fell; %0d / %0d pulses",
                     (d_first - t_en) / T, (q_first - t_en) / T, (d_rise - t_dis) / T, (q_rise - t_dis) / T, d_n, q_n);
            if (d_n != q_n) $fatal(1, "TxClk_out and TxClkQ_out passed different numbers of pulses");
            if ((d_first - t_en) / T < 4.0 || (d_first - t_en) / T > 8.0 ||
                (d_rise - t_dis) / T < 4.0 || (d_rise - t_dis) / T > 8.0)
              $fatal(1, "clkEn latency out of range");

            // The intended order: clkEn low, both outputs shut, then rst.
            // Nothing changes at the outputs.
            clkEn = 1'b1;
            #(20 * T);
            clkEn = 1'b0;
            #(10 * T);
            clear;
            #((0.37 + 0.19 * i) * T);
            rst = 1'b1;
            #(6 * T);
            rst = 1'b0;
            #(6 * T);
            $display("  rst after clkEn fell and the gate shut: %0d TxClk_out, %0d TxClkQ_out pulses", d_n, q_n);
            if (d_n != 0 || q_n != 0) $fatal(1, "pulses around a rst with the gate shut");

            // Not the intended order: rst while running, at a few phases of
            // the period (the model warns).
            clkEn = 1'b1;
            #(20 * T);
            clear;
            #(10 * T);
            if (d_n < 9 || q_n < 9) $fatal(1, "outputs do not run with clkEn high");
            #((0.17 + 0.29 * i) * T);
            rst = 1'b1;
            t_rst = $realtime;
            #(6 * T);
            $display("  rst at %.1f ns: last TxClk_out rise %.1f ps after, last TxClkQ_out rise %.1f ps after",
                     t_rst / 1000.0, d_rise - t_rst, q_rise - t_rst);
            if (d_rise - t_rst > T || q_rise - t_rst > T + lag)
              $fatal(1, "an output ran on for more than a period after rst");
            clear;
            #(6 * T);
            if (d_n != 0 || q_n != 0) $fatal(1, "outputs run during reset");
          end
          rst = 1'b0;
          #(20 * T);
          $display("%0d runts", runts);
          if (runts != 0) $fatal(1, "runts");
          $display("TEST PASSED");
          $finish;
        end
      endmodule
    """.trim
  )
}

class GlobalDelaylineGateResetHarness extends RawModule {
  val gate = Module(new GlobalDelaylineGate()(includeDefaultModels = true))
  val bench = Module(new GlobalDelaylineGateResetBench)
  gate.io.TxClk := bench.TxClk
  gate.io.TxClkQ := bench.TxClkQ
  gate.io.clkEn := bench.clkEn
  gate.io.clkGateEdgeSel := bench.clkGateEdgeSel
  gate.io.rst := bench.rst
  bench.TxClk_out := gate.io.TxClk_out
  bench.TxClkQ_out := gate.io.TxClkQ_out
}

class GlobalDelaylineGateSpec extends AnyFunSpec {
  describe("global_delayline_gate") {
    it(
      "should gate the quadrature clock right after the data clock at every lag using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new GlobalDelaylineGateHarness,
        Utils.writeXrunSimScript,
        Utils.buildRoot / "GlobalDelaylineGate_should_gate_the_quadrature_clock_after_the_data_clock"
      )
    }

    it(
      "should stop both clocks on rst within a period, without runts, using Verilator"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new GlobalDelaylineGateResetHarness,
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "GlobalDelaylineGate_rst"
      )
    }
  }
}

package edu.berkeley.cs.uciedigital.phy.macros.clocking

import chisel3._
import chisel3.experimental.ExtModule
import org.chipsalliance.cde.config.Parameters
import org.scalatest.funspec.AnyFunSpec
import _root_.circt.stage.ChiselStage

import edu.berkeley.cs.uciedigital.Utils
import edu.berkeley.cs.uciedigital.phy.Phy

// Drives the tracker model's pins and checks its delay line code:
//   - in reset the code is 16, with no clock;
//   - with the reference stopped, nothing moves;
//   - with auto_enable low, the code is code_manual one update later, for
//     every code;
//   - closed loop, the code runs to a rail, and early_invert picks which one
//     (the model has no delays, so the detector always says the same);
//   - setting auto_enable low again returns to code_manual.
// Code k must set the bits of ranks 0 to k-1, from the cell's rank list.
class PsijTrackerStimulus extends ExtModule {
  val clk_dirty = IO(Output(Clock()))
  val clk_clean_divided = IO(Output(Clock()))
  val arst = IO(Output(Bool()))
  val auto_enable = IO(Output(Bool()))
  val code_manual = IO(Output(UInt(5.W)))
  val gain = IO(Output(UInt(6.W)))
  val early_invert = IO(Output(Bool()))
  val dctrl = IO(Input(UInt(32.W)))
  val code = IO(Input(UInt(5.W)))

  setInline(
    "PsijTrackerStimulus.sv",
    """
      module PsijTrackerStimulus(
        output reg clk_dirty,
        output reg clk_clean_divided,
        output reg arst,
        output reg auto_enable,
        output reg [4:0] code_manual,
        output reg [5:0] gain,
        output reg early_invert,
        input [31:0] dctrl,
        input [4:0] code
      );
        timeunit 1ps;
        timeprecision 1fs;

        // The bit each rank sets, rank 0 first.
        localparam int BIT_OF_RANK [32] = '{
          26, 5, 10, 15, 25, 11, 22, 6, 19, 12, 16, 9, 28, 14, 24, 20,
          30, 1, 13, 18, 2, 17, 21, 3, 29, 4, 27, 31, 8, 23, 0, 7
        };
        function automatic [31:0] pattern(input int k);
          pattern = 0;
          for (int r = 0; r < k; r++) pattern[BIT_OF_RANK[r]] = 1'b1;
        endfunction

        localparam real T_DIRTY = 125.0;
        localparam real T_REF = 16 * T_DIRTY;
        bit running = 0;
        initial begin
          clk_dirty = 0;
          forever begin
            #(T_DIRTY / 2) if (running) clk_dirty = ~clk_dirty;
          end
        end
        initial begin
          clk_clean_divided = 0;
          #(T_DIRTY / 4);
          forever begin
            #(T_REF / 2) if (running) clk_clean_divided = ~clk_clean_divided;
          end
        end

        integer errors = 0;
        task automatic expect_code(input int k, input string what);
          if (code !== k[4:0] || dctrl !== pattern(k)) begin
            $display("ERROR: %s: code %0d, Dctrl %h; want %0d, %h",
                     what, code, dctrl, k, pattern(k));
            errors++;
          end
        endtask

        int rail;
        initial begin
          arst = 1; auto_enable = 0; code_manual = 0; gain = 16;
          early_invert = 0;
          #1000 expect_code(16, "in reset");
          arst = 0;
          #1000 expect_code(16, "after reset, reference stopped");
          code_manual = 5;
          #(4 * T_REF) expect_code(16, "new manual code, reference stopped");
          running = 1;
          #(2 * T_REF) expect_code(5, "manual code once the reference runs");
          for (int k = 0; k < 32; k++) begin
            code_manual = k[4:0];
            #(2 * T_REF) expect_code(k, "manual code");
          end
          // Park the reference low, after its falling edge, then move the
          // manual code: nothing changes until it runs again.
          @(negedge clk_clean_divided) running = 0;
          #10 code_manual = 9;
          #(4 * T_REF) expect_code(31, "manual code moved, reference parked");
          running = 1;
          #(2 * T_REF) expect_code(9, "manual code, reference back");

          // Closed loop from code 9: 32 updates reach either rail.
          auto_enable = 1;
          #(40 * T_REF);
          if (code != 0 && code != 31) begin
            $display("ERROR: closed loop stopped at code %0d, not a rail", code);
            errors++;
          end
          rail = code;
          expect_code(rail, "closed loop");
          auto_enable = 0;
          #(2 * T_REF) expect_code(9, "back to manual");
          early_invert = 1;
          auto_enable = 1;
          #(40 * T_REF) expect_code(31 - rail, "closed loop, sign flipped");
          arst = 1;
          #100 expect_code(16, "reset while running");
          $display("closed loop ran to code %0d, %0d with the sign flipped",
                   rail, 31 - rail);
          if (errors != 0) $fatal(1, "%0d errors", errors);
          $display("TEST PASSED");
          $finish;
        end
      endmodule
    """.trim
  )
}

class PsijTrackerHarness extends RawModule {
  val tracker = Module(new PsijTracker()(includeDefaultModels = true))
  val stim = Module(new PsijTrackerStimulus)
  tracker.io.clk_dirty := stim.clk_dirty
  tracker.io.clk_clean_divided := stim.clk_clean_divided
  tracker.io.global_delayline_Dctrl := 0.U
  tracker.io.psij_digital_arst := stim.arst
  tracker.io.psij_digital_auto_enable := stim.auto_enable
  tracker.io.psij_digital_code_manual := stim.code_manual
  tracker.io.psij_digital_gain := stim.gain
  tracker.io.psij_digital_early_invert := stim.early_invert
  stim.dctrl := tracker.io.local_delayline_Dctrl
  stim.code := tracker.io.psij_digital_code_monitor
}

class PsijSpec extends AnyFunSpec {
  describe("psij_tracker_top_split") {
    it(
      "should hold 16 in reset, follow the manual code on its reference, and saturate closed loop, using Verilator"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new PsijTrackerHarness,
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "PsijTracker_should_follow_the_manual_code"
      )
    }
  }

  describe("Phy with the PSIJ tracker and trainer PLL") {
    lazy val sv = ChiselStage.emitSystemVerilog(
      new Phy(psijTrackerLane = Some(4), hasPsijPll = true)
    )
    // The ports each RX lane wrapper gets in `Phy`, by instance name.
    def rxLaneConnections(lane: String): String = {
      val start = sv.indexOf(s" $lane (")
      assert(start >= 0, s"no instance $lane")
      sv.substring(start, sv.indexOf(");", start))
    }

    it("should drive the tracker's lane's delay line from the tracker only") {
      assert(sv.contains("psij_tracker_top_split psijTracker ("))
      val dctrl = "_psijTracker_local_delayline_Dctrl"
      assert(rxLaneConnections("rxdata4").contains(s"(${dctrl})"))
      for (lane <- (0 until 16).filter(_ != 4))
        assert(!rxLaneConnections(s"rxdata$lane").contains(dctrl), lane)
      // Two port connections: the tracker's output and the lane's input.
      assert(
        sv.split(java.util.regex.Pattern.quote(s"($dctrl)"), -1).length == 3,
        "the tracker's code goes to one place, the tracker's lane"
      )
    }

    it("should have the tracker's reference divider and the PLL's") {
      assert(sv.contains("Divider16_RX psijTrackerRefDiv ("))
      assert(sv.contains("psij_pll_top psijPll ("))
      assert(sv.contains("Divider16_TX psijPllDebugDiv ("))
    }

    it("should build without either") {
      val plain = ChiselStage.emitSystemVerilog(new Phy)
      assert(!plain.contains("psij_tracker_top_split"))
      assert(!plain.contains("psij_pll_top"))
    }
  }
}

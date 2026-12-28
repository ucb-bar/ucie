package edu.berkeley.cs.uciedigital.phy.macros.clocking

import chisel3._
import chisel3.experimental.ExtModule
import org.chipsalliance.cde.config.Parameters
import org.scalatest.funspec.AnyFunSpec
import _root_.circt.stage.ChiselStage

import edu.berkeley.cs.uciedigital.Utils
import edu.berkeley.cs.uciedigital.phy.Phy
import edu.berkeley.cs.uciedigital.phy.macros.{
  VerilogRxDataLane,
  VerilogRxPsijLane
}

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

// Drives the model of the RX tile with the tracker built in and checks that
// the tracker reaches the tile's delay line: in reset the line has 16 taps,
// and with auto_enable low it has code_manual taps one update later, for every
// code. The tile's Dctrl is internal, so it is read through the hierarchy.
// The tile runs on the clock the tracker's replica takes: CLK16 toggles once
// RESET falls.
class RxPsijTileStimulus extends ExtModule {
  val clk = IO(Output(Clock()))
  val clk_clean_divided = IO(Output(Clock()))
  val reset = IO(Output(Bool()))
  val arst = IO(Output(Bool()))
  val auto_enable = IO(Output(Bool()))
  val code_manual = IO(Output(UInt(5.W)))
  val clk16 = IO(Input(Bool()))
  val code = IO(Input(UInt(5.W)))

  setInline(
    "RxPsijTileStimulus.sv",
    """
      module RxPsijTileStimulus(
        output reg clk,
        output reg clk_clean_divided,
        output reg reset,
        output reg arst,
        output reg auto_enable,
        output reg [4:0] code_manual,
        input clk16,
        input [4:0] code
      );
        timeunit 1ps;
        timeprecision 1fs;

        wire [31:0] dctrl = RxPsijTileHarness.psijTile.lane.Dctrl;

        localparam real T_CLK = 125.0;
        localparam real T_REF = 16 * T_CLK;
        initial begin
          clk = 0;
          forever #(T_CLK / 2) clk = ~clk;
        end
        initial begin
          clk_clean_divided = 0;
          #(T_CLK / 4);
          forever #(T_REF / 2) clk_clean_divided = ~clk_clean_divided;
        end

        int clk16_edges = 0;
        always @(posedge clk16) clk16_edges++;

        integer errors = 0;
        task automatic expect_taps(input int k, input string what);
          if (code !== k[4:0] || $countones(dctrl) != k) begin
            $display("ERROR: %s: code %0d, tile Dctrl %h; want %0d taps",
                     what, code, dctrl, k);
            errors++;
          end
        endtask

        initial begin
          reset = 1; arst = 1; auto_enable = 0; code_manual = 0;
          #1000 expect_taps(16, "in reset");
          arst = 0;
          for (int k = 0; k < 32; k++) begin
            code_manual = k[4:0];
            #(2 * T_REF) expect_taps(k, "manual code");
          end
          if (clk16_edges != 0) begin
            $display("ERROR: CLK16 ran in RESET");
            errors++;
          end
          reset = 0;
          #(8 * T_REF);
          if (clk16_edges < 7 || clk16_edges > 9) begin
            $display("ERROR: %0d CLK16 edges in 8 periods", clk16_edges);
            errors++;
          end
          if (errors != 0) $fatal(1, "%0d errors", errors);
          $display("TEST PASSED");
          $finish;
        end
      endmodule
    """.trim
  )
}

class RxPsijTileHarness extends RawModule {
  val psijTile = Module(new VerilogRxPsijLane()(includeDefaultModels = true))
  // Only the data tile adds its model, which the tile's model instantiates.
  val dataTile = Module(new VerilogRxDataLane()(includeDefaultModels = true))
  dataTile.io := DontCare
  val stim = Module(new RxPsijTileStimulus)
  psijTile.io := DontCare
  psijTile.io.D2D_RX := false.B
  psijTile.io.CLK_IN_RX := stim.clk
  psijTile.io.RESET := stim.reset.asAsyncReset
  psijTile.io.clk_clean_divided := stim.clk_clean_divided
  psijTile.io.global_delayline_Dctrl := 0.U
  psijTile.io.psij_digital_arst := stim.arst
  psijTile.io.psij_digital_auto_enable := stim.auto_enable
  psijTile.io.psij_digital_code_manual := stim.code_manual
  psijTile.io.psij_digital_gain := 16.U
  psijTile.io.psij_digital_early_invert := false.B
  stim.clk16 := psijTile.io.CLK16
  stim.code := psijTile.io.psij_digital_code_monitor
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

  describe("RX_with_psij_tracker_top") {
    it(
      "should put the tracker's code on the tile's delay line, using Verilator"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new RxPsijTileHarness,
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "RxPsijTile_should_put_the_code_on_the_delay_line"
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

    it("should have the tracker in the tracker's lane's tile only") {
      assert(sv.contains("RxPsijLane rxdata4 ("))
      for (lane <- (0 until 16).filter(_ != 4))
        assert(sv.contains(s"RxDataLane rxdata$lane ("), lane)
      assert(
        sv.split("RX_with_psij_tracker_top verilogBlackBox \\(", -1)
          .length == 2,
        "one tile with the tracker"
      )
      // No separate tracker, and no tracker clock out of the network.
      assert(!sv.contains("psij_tracker_top_split"))
      assert(!sv.contains("psijTrackerClk"))
    }

    it("should wire the tracker's pins and no Dctrl on its tile") {
      val start = sv.indexOf("module RxPsijLane(")
      assert(start >= 0, "no module RxPsijLane")
      val body = sv.substring(start, sv.indexOf("endmodule", start))
      val tileStart = body.indexOf(" verilogBlackBox (")
      val tile = body.substring(tileStart, body.indexOf(");", tileStart))
      assert(!tile.contains(".Dctrl"))
      for (
        pin <- Seq(
          "clk_clean_divided",
          "global_delayline_Dctrl",
          "psij_digital_arst",
          "psij_digital_auto_enable",
          "psij_digital_code_manual",
          "psij_digital_gain",
          "psij_digital_early_invert",
          "psij_digital_code_monitor",
          "bbpd_early_out"
        )
      )
        assert(tile.contains(s".$pin"), pin)
      assert(
        rxLaneConnections("rxdata4").contains("_clkDist_io_psijTrackerRefClk"),
        "the reference comes from the clock network"
      )
    }

    it("should have the tracker's reference divider and the PLL's") {
      assert(sv.contains("hexadecture_gen_rst psijTrackerRefDiv ("))
      // On the network's reference clock, its own reset (the raw override's
      // bit 5 in its place) and select, not the RX dividers' reset
      val start = sv.indexOf("hexadecture_gen_rst psijTrackerRefDiv (")
      val refDiv = sv.substring(start, sv.indexOf(");", start))
      for (
        s <- Seq(
          "_clkDist_io_psijTrackerRefDivClk",
          "io_clkRst_psij_trackerRefDiv_rst",
          "io_raw_rst_pins_divider[5]",
          "io_clkRst_psij_trackerRefDiv_sel",
          ".clk_divided"
        )
      ) assert(refDiv.contains(s), s)
      assert(!refDiv.contains("DividerRst"))
      assert(sv.contains("psij_pll_top psijPll ("))
      assert(sv.contains("Divider16_TX psijPllDebugDiv ("))
    }

    it("should elaborate with the cells' models") {
      // firtool rejects a model file that two blackboxes add.
      ChiselStage.emitSystemVerilogFile(
        new Phy(psijTrackerLane = Some(4), hasPsijPll = true)(
          includeDefaultModels = true
        ),
        args = Array(
          "--target-dir",
          (Utils.buildRoot / "Phy_with_PSIJ_should_elaborate_with_models").toString
        )
      )
    }

    it("should build without either") {
      val plain = ChiselStage.emitSystemVerilog(new Phy)
      assert(!plain.contains("RX_with_psij_tracker_top"))
      assert(!plain.contains("psij_tracker_top_split"))
      assert(!plain.contains("psij_pll_top"))
    }
  }
}

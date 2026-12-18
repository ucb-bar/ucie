package edu.berkeley.cs.uciedigital.phy

import chisel3._
import chisel3.util._
import chisel3.experimental.BundleLiterals._

import org.scalatest.funspec.AnyFunSpec
import _root_.circt.stage.ChiselStage
import edu.berkeley.cs.uciedigital.Utils

class PhySpec extends AnyFunSpec {
  describe("Phy") {
    it("should generate valid SystemVerilog") {
      ChiselStage.emitSystemVerilogFile(
        new Phy,
        args = Array(
          "--target-dir",
          (Utils.buildRoot / "Phy_should_generate_valid_SystemVerilog").toString
        )
      )
    }

    // The physical flow finds the macro and its controller by these names:
    // `zqCal/verilogBlackBox` and `zqCal/ctrl` under the PHY.
    it(
      "should put the ZQ calibration macro and controller where the flow finds them"
    ) {
      val sv = ChiselStage.emitSystemVerilog(new Phy(hasZqCal = true))
      for (
        inst <- Seq(
          "ZqCal zqCal (",
          "ZQ_CAL verilogBlackBox (",
          "zq_cal_ctrl ctrl ("
        )
      )
        assert(sv.contains(inst), s"no `$inst` in the PHY")
      // The bump reaches the macro.
      assert("""\.io_zq\s+\(io_zqCal50ohm\)""".r.findFirstIn(sv).nonEmpty)
      val without = ChiselStage.emitSystemVerilog(new Phy)
      assert(!without.contains("ZQ_CAL") && !without.contains("zq_cal_ctrl"))
    }
  }
}

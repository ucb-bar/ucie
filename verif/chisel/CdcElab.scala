package edu.berkeley.cs.uciedigital.verif

import circt.stage.ChiselStage
import edu.berkeley.cs.uciedigital.tilelink._
import freechips.rocketchip.diplomacy.AddressSet
import org.chipsalliance.cde.config.Parameters
import org.chipsalliance.diplomacy.lazymodule.LazyModule

/** Builds the controller as on the chip, with the PHY's divided clocks, for the
  * clock crossing check. Names are kept, as the constraints refer to them.
  */
object CdcElab {
  def main(args: Array[String]): Unit = {
    val rtl = os.Path(args(0))
    os.remove.all(rtl)
    implicit val p: Parameters = Parameters.empty
    val beatBytes = 8
    val die = LazyModule(
      new RTLHarness(
        new UcieTL(
          UcieTLParams(includeDefaultModels = false),
          Seq(AddressSet(0x0, 0xffffL)),
          beatBytes,
          beatBytes
        )
      )
    )
    ChiselStage.emitSystemVerilogFile(
      die.module,
      args = Array("--target-dir", rtl.toString),
      firtoolOpts = VerifElab.firtoolOpts ++
        Array("--split-verilog", "-o", rtl.toString)
    )
  }
}

package edu.berkeley.cs.uciedigital.verif

import circt.stage.ChiselStage
import edu.berkeley.cs.uciedigital.config.SettingsText
import edu.berkeley.cs.uciedigital.top.UcieDigitalTop
import org.chipsalliance.cde.config.Parameters
import org.chipsalliance.diplomacy.lazymodule.LazyModule

/** Builds the whole controller with any settings, without TileLink around it.
  */
object ControllerElab {
  def main(args: Array[String]): Unit = {
    val Array(rtl, clocks, text) = args
    val settings = SettingsText.parse(text)
    val afe = settings.afe.copy(separateDivClocks = clocks == "separate")
    val base = settings.copy(afe = afe).topParams
    implicit val p: Parameters = Parameters.empty
    val params = base.copy(regs =
      base.regs.copy(includeRegNode = false, includeInterruptNode = false)
    )
    val top = LazyModule(new UcieDigitalTop(params))
    ChiselStage.emitSystemVerilogFile(
      top.module,
      args = Array("--target-dir", rtl),
      firtoolOpts = VerifElab.firtoolOpts ++
        Array("--split-verilog", "-o", rtl)
    )
  }
}

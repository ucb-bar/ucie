package edu.berkeley.cs.uciedigital.elaboration

import circt.stage.ChiselStage
import edu.berkeley.cs.uciedigital.config.UcieSettings
import edu.berkeley.cs.uciedigital.d2dadapter._
import edu.berkeley.cs.uciedigital.regs.UcieRegMap

/** Emits the Verilog of the D2D Adapter. */
object MainD2DAdapter extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new D2DAdapter(
      s.fdiParams,
      s.rdiParams,
      s.sidebandParams,
      s.queueDepths,

      // PHY register block alone
      Seq(UcieRegMap.DvsecPageSize -> UcieRegMap.D2dPhySize),
      s.afe.separateDivClocks,
      s.afe.serRatio,
      s.flits,
      s.regParams.packageType
    ),
    args = Array("-td", "./generatedVerilog/d2dadapter"),
    firtoolOpts = Settings.production
  )
}

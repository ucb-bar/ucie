package edu.berkeley.cs.uciedigital.elaboration

import circt.stage.ChiselStage
import edu.berkeley.cs.uciedigital.config.UcieSettings
import edu.berkeley.cs.uciedigital.protocollayer.ProtocolLayer

/** Emits the Verilog of the Protocol Layer. */
object MainProtocolLayer extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new ProtocolLayer(
      s.fdiParams,
      s.sidebandParams,
      s.queueDepths,
      s.afe.separateDivClocks
    ),
    args = Array("-td", "./generatedVerilog/protocol"),
    firtoolOpts = Settings.production
  )
}

package edu.berkeley.cs.uciedigital.elaboration

import circt.stage.ChiselStage
import edu.berkeley.cs.uciedigital.config.UcieSettings
import edu.berkeley.cs.uciedigital.utils._

object MainSkidBuffer extends App {
  ChiselStage.emitSystemVerilogFile(
    new SkidBuffer(UcieSettings().sidebandParams.sbNodeMsgWidth),
    args = Array("-td", "./generatedVerilog/utils/"),
    firtoolOpts = Settings.stripped
  )
}

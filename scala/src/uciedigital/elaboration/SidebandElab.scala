package edu.berkeley.cs.uciedigital.elaboration

import circt.stage.ChiselStage
import edu.berkeley.cs.uciedigital.config.UcieSettings
import edu.berkeley.cs.uciedigital.sideband._

object MainD2DSidebandChannel extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new D2DSidebandChannel(
      sbMsgWidth = s.sidebandParams.sbNodeMsgWidth,
      rdiNcWidth = s.interfaces.ncWidth,
      fdiNcWidth = s.interfaces.ncWidth,
      numCredits = s.sideband.sbCredits,
      queueDepths = s.queueDepths
    ),
    args = Array("-td", "./generatedVerilog/sideband"),
    firtoolOpts = Settings.stripped
  )
}

object MainLogPhySidebandChannel extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new LogPhySidebandChannel(
      sbMsgWidth = s.sidebandParams.sbNodeMsgWidth,
      sbLinkWidth = s.sidebandParams.sbLinkWidth,
      rdiNcWidth = s.interfaces.ncWidth,
      numCredits = s.sideband.sbCredits,
      remoteResetCycles = s.sidebandParams.remoteResetCycles,
      queueDepths = s.queueDepths
    ),
    args = Array("-td", "./generatedVerilog/sideband"),
    firtoolOpts = Settings.stripped
  )
}

object MainProtocolSidebandChannel extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new ProtocolSidebandChannel(
      sbMsgWidth = s.sidebandParams.sbNodeMsgWidth,
      fdiNcWidth = s.interfaces.ncWidth,
      numCredits = s.sideband.sbCredits,
      queueDepths = s.queueDepths
    ),
    args = Array("-td", "./generatedVerilog/sideband"),
    firtoolOpts = Settings.stripped
  )
}

object MainSBInterfaceNode extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new SidebandInterfaceNode(
      s.sidebandParams.sbNodeMsgWidth,
      s.interfaces.ncWidth,
      s.sideband.sbCredits,
      s.queueDepths
    ),
    args = Array("-td", "./generatedVerilog/sideband"),
    firtoolOpts = Settings.stripped
  )
}

object MainSBIntfSer extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new SidebandInterfaceSerializer(
      s.sidebandParams.sbNodeMsgWidth,
      s.interfaces.ncWidth
    ),
    args = Array("-td", "./generatedVerilog/sideband"),
    firtoolOpts = Settings.withSourceLocations
  )
}

object MainSBIntfDes extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new SidebandInterfaceDeserializer(
      s.sidebandParams.sbNodeMsgWidth,
      s.interfaces.ncWidth
    ),
    args = Array("-td", "./generatedVerilog/sideband"),
    firtoolOpts = Settings.withSourceLocations
  )
}

object MainSBLinkNode extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new SidebandLinkNode(
      s.sidebandParams.sbNodeMsgWidth,
      s.sidebandParams.sbLinkWidth,
      s.sidebandParams.remoteResetCycles,
      s.queueDepths
    ),
    args = Array("-td", "./generatedVerilog/sideband"),
    firtoolOpts = Settings.stripped
  )
}

object MainSBSerdes extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new SidebandLinkSerializer(
      s.sidebandParams.sbLinkWidth,
      s.sidebandParams.sbNodeMsgWidth
    ),
    args = Array("-td", "./generatedVerilog/sideband"),
    firtoolOpts = Settings.withSourceLocations
  )

  ChiselStage.emitSystemVerilogFile(
    new SidebandLinkDeserializer(
      s.sidebandParams.sbLinkWidth,
      s.sidebandParams.sbNodeMsgWidth,
      512
    ),
    args = Array("-td", "./generatedVerilog/sideband"),
    firtoolOpts = Settings.withSourceLocations
  )
}

object MainSBPriorityQueue extends App {
  ChiselStage.emitSystemVerilogFile(
    new SidebandPriorityQueue(
      UcieSettings().sidebandParams.sbNodeMsgWidth,
      UcieSettings().queueDepths
    ),
    args = Array("-td", "./generatedVerilog/sideband"),
    firtoolOpts = Settings.withSourceLocations
  )
}

object MainSBSwitch extends App {
  ChiselStage.emitSystemVerilogFile(
    new SidebandSwitch(
      layerId = 2,
      upperIds = Seq(0, 1),
      lowerIds = Seq(),
      sbMsgWidth = UcieSettings().sidebandParams.sbNodeMsgWidth
    ),
    args = Array("-td", "./generatedVerilog/sideband"),
    firtoolOpts = Settings.withSourceLocations
  )
}

object MainSidebandMessageExchanger extends App {
  ChiselStage.emitSystemVerilogFile(
    new SidebandMessageExchanger(UcieSettings().sidebandParams),
    args = Array("-td", "./generatedVerilog/sideband"),
    firtoolOpts = Settings.withSourceLocations
  )
}

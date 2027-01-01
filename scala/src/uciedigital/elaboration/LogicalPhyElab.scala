package edu.berkeley.cs.uciedigital.elaboration

import circt.stage.ChiselStage
import edu.berkeley.cs.uciedigital.config.{LogicalPhyTopParams, UcieSettings}
import edu.berkeley.cs.uciedigital.logphy._

object MainLogicalPhy extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new LogicalPhy(
      s.afeParams,
      s.sidebandParams,
      s.rdiParams,
      LogicalPhyTopParams.retryW,
      s.queueDepths,
      s.afe.separateDivClocks
    ),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

/** With separate clocks and so with the synchronizers, which are wires by
  * default.
  */
object MainLogicalPhySeparateDivClocks extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new LogicalPhy(
      s.afeParams,
      s.sidebandParams,
      s.rdiParams,
      LogicalPhyTopParams.retryW,
      s.queueDepths,
      separateDivClocks = true
    ),
    args = Array("-td", "./generatedVerilog/logphy/separateDivClocks"),
    firtoolOpts = Settings.stripped
  )
}

object MainUCIeLFSR extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new UcieLFSR(s.afeParams),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.withSourceLocations
  )
}

/** Each half of the mainband has its own clock, so its timing is checked alone.
  */
object MainMainbandTxDomain extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new MainbandTxDomain(s.afeParams, s.rdiParams, s.afe.separateDivClocks),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.withSourceLocations
  )
}

object MainMainbandRxDomain extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new MainbandRxDomain(s.afeParams, s.rdiParams, s.afe.separateDivClocks),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.withSourceLocations
  )
}

object MainPatternWriter extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new PatternWriter(s.afeParams),
    args = Array("-td", "./generatedVerilog/logphy/"),
    firtoolOpts = Settings.withSourceLocations
  )
}

object MainPatternReader extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new PatternReader(s.afeParams),
    args = Array("-td", "./generatedVerilog/logphy/"),
    firtoolOpts = Settings.withSourceLocations
  )
}

object MainTrainErrorRequester extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new TrainErrorRequester(s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

object MainTrainErrorResponder extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new TrainErrorResponder(s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

object MainPhyRetrainSidebandHandshake extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new PhyRetrainSidebandHandshake(s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

object MainPhyRetrainRequester extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new PhyRetrainRequester(s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

object MainPhyRetrainResponder extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new PhyRetrainResponder(s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

object MainTxD2CPointTestRequester extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new TxD2CPointTestRequester(s.afeParams, s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy/"),
    firtoolOpts = Settings.stripped
  )
}

object MainTxD2CPointTestResponder extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new TxD2CPointTestResponder(s.afeParams, s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy/"),
    firtoolOpts = Settings.stripped
  )
}

object MainRxD2CPointTestRequester extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new RxD2CPointTestRequester(s.afeParams, s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy/"),
    firtoolOpts = Settings.stripped
  )
}

object MainRxD2CPointTestResponder extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new RxD2CPointTestResponder(s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy/"),
    firtoolOpts = Settings.stripped
  )
}

object MainTxD2CEyeWidthSweepRequester extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new TxD2CEyeWidthSweepRequester(s.afeParams, s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy/"),
    firtoolOpts = Settings.stripped
  )
}

object MainTxD2CEyeWidthSweepResponder extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new TxD2CEyeWidthSweepResponder(s.afeParams, s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy/"),
    firtoolOpts = Settings.stripped
  )
}

object MainRxD2CEyeWidthSweepRequester extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new RxD2CEyeWidthSweepRequester(s.afeParams, s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy/"),
    firtoolOpts = Settings.stripped
  )
}

object MainRxD2CEyeWidthSweepResponder extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new RxD2CEyeWidthSweepResponder(s.afeParams, s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy/"),
    firtoolOpts = Settings.stripped
  )
}

object MainMBInitSM extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new MBInitSM(s.afeParams, s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

object MainMBInitRequester extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new MBInitRequester(s.afeParams, s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

object MainMBInitResponder extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new MBInitResponder(s.afeParams, s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

object MainLinkTrainingSM extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new LinkTrainingSM(
      s.sidebandParams,
      s.afeParams,
      retryW = LogicalPhyTopParams.retryW
    ),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

object MainSBInit extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new SBInitSM(s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy/"),
    firtoolOpts = Settings.stripped
  )
}

object MainSBInitRequester extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new SBInitRequester(s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy/"),
    firtoolOpts = Settings.stripped
  )
}

object MainSBInitResponder extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new SBInitResponder(s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy/"),
    firtoolOpts = Settings.stripped
  )
}

object MainMBTrainSM extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new MBTrainSM(s.afeParams, s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

object MainMBTrainRequester extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new MBTrainRequester(s.afeParams, s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

object MainMBTrainResponder extends App {
  val s = UcieSettings()
  ChiselStage.emitSystemVerilogFile(
    new MBTrainResponder(s.afeParams, s.sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

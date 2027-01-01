package edu.berkeley.cs.uciedigital.elaboration

import circt.stage.ChiselStage
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.UcieSettings
import edu.berkeley.cs.uciedigital.rdi._

/** Handshake modules, one file for each role. */
object MainReqAckResponder extends App {
  ChiselStage.emitSystemVerilogFile(
    new ReqAckResponder(),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

object MainReqAckRequester extends App {
  ChiselStage.emitSystemVerilogFile(
    new ReqAckRequester(hasTimeout = true),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

object MainRDIController extends App {
  ChiselStage.emitSystemVerilogFile(
    new RDIController(UcieSettings().sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

object MainStallRequester extends App {
  ChiselStage.emitSystemVerilogFile(
    new StallRequester,
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

object MainRDIStateMachine extends App {
  ChiselStage.emitSystemVerilogFile(
    new RDIStateMachine(UcieSettings().sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

object MainRDIStateMachineRequester extends App {
  ChiselStage.emitSystemVerilogFile(
    new RDIStateMachineRequester(UcieSettings().sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

object MainRDIStateMachineResponder extends App {
  ChiselStage.emitSystemVerilogFile(
    new RDIStateMachineResponder(UcieSettings().sidebandParams),
    args = Array("-td", "./generatedVerilog/logphy"),
    firtoolOpts = Settings.stripped
  )
}

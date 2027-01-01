package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import edu.berkeley.cs.uciedigital.config.SidebandParams
import edu.berkeley.cs.uciedigital.sideband._

/** Sends our request to enter TRAINERROR while `sendReq` is high, at most once
  * until RESET. `done` is high once the answer has arrived. The LTSM has the
  * timeout for a remote that never answers.
  */
class TrainErrorRequester(sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val sendReq = Input(Bool())
    val sent = Output(Bool())
    val done = Output(Bool())
    val sbLaneIo = new SidebandLaneIO(sbParams)
  })

  val sbMsgExchanger = Module(
    new SidebandMessageExchanger(
      sbParams,
      readsReply = false,
      readsReceived = false
    )
  )

  SidebandMessageExchanger.tieOff(sbMsgExchanger)
  sbMsgExchanger.io.clear := reset.asBool
  sbMsgExchanger.io.sbLaneIo <> io.sbLaneIo

  sbMsgExchanger.io.req.valid := io.sendReq
  sbMsgExchanger.io.req.bits := PhyLinkMsg.create(SBM.TRAINERROR_ENTRY_REQ)
  sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
  sbMsgExchanger.io.rxRefBitPattern.bits := SBM.TRAINERROR_ENTRY_RESP

  io.sent := sbMsgExchanger.sent
  io.done := sbMsgExchanger.io.exchDone
}

/** Stores the remote's request to enter TRAINERROR until the LTSM allows the
  * answer, which is sent at most once until RESET.
  */
class TrainErrorResponder(sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val wakeUp = Input(Bool())
    val sendResp = Input(Bool())
    val remoteRequestingTrainError =
      Output(Bool())
    val done = Output(Bool())
    val sbLaneIo = new SidebandLaneIO(sbParams)
  })

  val sbMsgExchanger = Module(
    new SidebandMessageExchanger(
      sbParams,
      readsReply = false,
      readsSent = false
    )
  )

  SidebandMessageExchanger.tieOff(sbMsgExchanger)
  sbMsgExchanger.io.clear := reset.asBool
  sbMsgExchanger.io.sbLaneIo <> io.sbLaneIo

  io.remoteRequestingTrainError := sbMsgExchanger.received

  sbMsgExchanger.io.rxRefBitPattern.valid := io.wakeUp
  sbMsgExchanger.io.rxRefBitPattern.bits := SBM.TRAINERROR_ENTRY_REQ

  sbMsgExchanger.io.req.valid := io.sendResp && sbMsgExchanger.received
  sbMsgExchanger.io.req.bits := PhyLinkMsg.create(SBM.TRAINERROR_ENTRY_RESP)
  io.done := sbMsgExchanger.io.exchDone
}

package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.SidebandParams
import edu.berkeley.cs.uciedigital.sideband._

/** Exchanges what each side requires from a Retrain, once in each direction for
  * each PHYRETRAIN. The remote's request is already accepted in ACTIVE, as its
  * RDI can be in Retrain first. The result in the remote's answer isn't used,
  * as both sides resolve with the same table.
  */
class PhyRetrainSidebandHandshake(sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val startPhyRetrainMsgExch = Input(Bool())
    val requesterLocalRetrainEncoding = Flipped(Valid(UInt(3.W)))
    val waitForRemoteRequest = Input(Bool())
    val responderLocalRetrainEncoding = Flipped(Valid(UInt(3.W)))

    val responderRemoteRetrainEncoding = Valid(UInt(3.W))

    val done = Output(Bool())

    val requesterSbLaneIo = new SidebandLaneIO(sbParams)
    val responderSbLaneIo = new SidebandLaneIO(sbParams)
  })

  val requester = Module(new PhyRetrainRequester(sbParams))
  val responder = Module(new PhyRetrainResponder(sbParams))

  requester.io.startPhyRetrainMsgExch := io.startPhyRetrainMsgExch
  requester.io.localRetrainEncoding := io.requesterLocalRetrainEncoding
  requester.io.sbLaneIo <> io.requesterSbLaneIo

  responder.io.waitForRemoteRequest := io.waitForRemoteRequest
  responder.io.localRetrainEncoding := io.responderLocalRetrainEncoding
  responder.io.sbLaneIo <> io.responderSbLaneIo

  io.responderRemoteRetrainEncoding := responder.io.remoteRetrainEncoding
  io.done := requester.io.requesterRdy && responder.io.responderRdy
}

/** Sends our request, once for each PHYRETRAIN. The exchange then shows as done
  * until the LTSM leaves, which can take longer if the LTSM waits for the
  * remote's answer to a request to end the training.
  */
class PhyRetrainRequester(sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val startPhyRetrainMsgExch = Input(Bool())
    val localRetrainEncoding =
      Flipped(Valid(UInt(3.W)))

    val requesterRdy = Output(Bool())

    val sbLaneIo = new SidebandLaneIO(sbParams)
  })

  val sbMsgExchanger = Module(
    new SidebandMessageExchanger(
      sbParams,
      readsReply = false,
      readsReceived = false
    )
  )
  sbMsgExchanger.io.sbLaneIo <> io.sbLaneIo
  sbMsgExchanger.io.clear := !io.startPhyRetrainMsgExch

  sbMsgExchanger.io.req.valid :=
    io.localRetrainEncoding.valid && io.startPhyRetrainMsgExch
  sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
    SBM.PHYRETRAIN_RETRAIN_START_REQ,
    msgInfo = Cat(0.U(13.W), io.localRetrainEncoding.bits)
  )

  sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
  sbMsgExchanger.io.rxRefBitPattern.bits := SBM.PHYRETRAIN_RETRAIN_START_RESP

  io.requesterRdy := sbMsgExchanger.io.exchDone
}

/** Answers the remote's request once for each PHYRETRAIN. One that arrives in
  * ACTIVE is stored.
  */
class PhyRetrainResponder(sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val waitForRemoteRequest = Input(Bool())
    val localRetrainEncoding =
      Flipped(Valid(UInt(3.W)))

    val remoteRetrainEncoding = Valid(UInt(3.W))
    val responderRdy = Output(Bool())

    val sbLaneIo = new SidebandLaneIO(sbParams)
  })

  val sbMsgExchanger = Module(
    new SidebandMessageExchanger(
      sbParams,
      readsSent = false,
      readsReceived = false
    )
  )
  sbMsgExchanger.io.sbLaneIo <> io.sbLaneIo
  sbMsgExchanger.io.clear := !io.waitForRemoteRequest

  sbMsgExchanger.io.rxRefBitPattern.valid := io.waitForRemoteRequest
  sbMsgExchanger.io.rxRefBitPattern.bits := SBM.PHYRETRAIN_RETRAIN_START_REQ

  val remoteEncodingValid = RegInit(false.B)
  val remoteEncoding = RegInit(0.U(3.W))
  when(!io.waitForRemoteRequest) {
    remoteEncodingValid := false.B
  }.elsewhen(sbMsgExchanger.reply.valid) {
    remoteEncodingValid := true.B
    remoteEncoding := SBMsgField.msgInfo(sbMsgExchanger.reply.bits)(2, 0)
  }
  io.remoteRetrainEncoding.valid := remoteEncodingValid
  io.remoteRetrainEncoding.bits := remoteEncoding

  sbMsgExchanger.io.req.valid := io.localRetrainEncoding.valid
  sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
    SBM.PHYRETRAIN_RETRAIN_START_RESP,
    msgInfo = Cat(0.U(13.W), io.localRetrainEncoding.bits)
  )

  io.responderRdy := sbMsgExchanger.io.exchDone
}

package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.SidebandParams
import edu.berkeley.cs.uciedigital.fdi._
import edu.berkeley.cs.uciedigital.sideband._

/** Answers the state requests of the remote's Adapter.
  *
  *   - Active is answered once the Protocol Layer's receiver is open and RDI is
  *     Active. A Retrain before the answer leaves repeats it.
  *   - LinkReset and Disabled are answered once the Protocol Layer has stopped.
  *     If the Link ends first, FDI enters the state without an answer.
  *   - Power management always gets PMNAK.
  *
  * Request is kept in any state, as the two sides may ask up to 8 ms apart.
  * `linkDown` and `noLink` need the same delay as the messages, or a request
  * counts for the wrong Link.
  */
class AdapterLSMResponder(
    val sbParams: SidebandParams,
    hasParity: Boolean = false
) extends Module {
  val io = IO(new Bundle {
    val rx = new AdapterSbRxIO(sbParams)
    val tx = new AdapterSbTxIO(sbParams)

    // Active needs RDI in Active, the others only a Link
    val activeAllowed = Input(Bool())
    val downAllowed = Input(Bool())
    val clearActive = Input(Bool())

    // Answer that has left doesn't count for the next entry
    val activeAnswerOver = Input(Bool())

    // RDI is down or there is no Link, with the delay of the messages
    val linkDown = Input(Bool())
    val noLink = Input(Bool())

    val clearPending = Input(Bool())
    val retrainStarts = Input(Bool())
    val rxActiveReady = Input(Bool())
    val fdiStallDone = Input(Bool())
    val lsmState = Input(FDIState())

    val peerReqActive = Output(Bool())
    val peerReqLinkReset = Output(Bool())
    val peerReqDisable = Output(Bool())

    // Link ended before our answer left, and the LSM still has to follow
    val linkResetLeftOpen = Output(Bool())
    val disableLeftOpen = Output(Bool())

    // Answer has left. For LinkReset and Disabled the LSM still has to
    // follow.
    val sentRspActive = Output(Bool())
    val sentRspLinkReset = Output(Bool())
    val sentRspDisable = Output(Bool())

    // Answer to LinkReset or Disabled is queued
    val answersDown = Output(Bool())

    val peerReqL1 = Output(Bool())
    val peerReqL2 = Output(Bool())
    val answeredPm = Output(Bool())

    // Without it, parity is always refused
    val parity = Option.when(hasParity)(Flipped(new ParityAnswerIO))
  })

  val reqActiveRcvd = RegInit(false.B)
  val reqLinkResetRcvd = RegInit(false.B)
  val reqDisableRcvd = RegInit(false.B)
  val rspActiveSent = RegInit(false.B)
  val rspLinkResetSent = RegInit(false.B)
  val rspDisableSent = RegInit(false.B)

  val rx = io.rx.bits

  // Only Active has a Stall form. MsgInfo of the others is reserved.
  val rxReqActive = io.rx.valid &&
    AdapterLinkMsg.isRegular(rx, SBM.LINKMGMT_ADAPTER0_REQ_ACTIVE)
  val rxReqLinkReset =
    io.rx.valid && SBMsgCompare(rx, SBM.LINKMGMT_ADAPTER0_REQ_LINKRESET)
  val rxReqDisable =
    io.rx.valid && SBMsgCompare(rx, SBM.LINKMGMT_ADAPTER0_REQ_DISABLE)

  // LSM moves once the answer has left on RDI, not when it is queued
  val rspActiveLeft = RegInit(false.B)
  val rspLinkResetLeft = RegInit(false.B)
  val rspDisableLeft = RegInit(false.B)

  // Dropped at a Retrain, as it would tell the remote that our receiver is
  // ready for the next Active. The request gets its answer after the Retrain.
  val queuedActive = new QueuedLinkMessage(
    io.tx,
    SBM.LINKMGMT_ADAPTER0_RSP_ACTIVE,
    io.retrainStarts
  )

  // The same for an Ack, as each Retrain negotiates parity again
  val queuedParityAck = Option.when(hasParity)(
    new QueuedLinkMessage(io.tx, SBM.PARITY_FEATURE_ACK, io.retrainStarts)
  )
  val parityAckDropped = queuedParityAck.map(_.drop).getOrElse(false.B)

  // This Ack answers a request of the last Link
  val parityAckIsOld = queuedParityAck
    .map { queued =>
      val isOld = RegInit(false.B)
      isOld := io.clearPending || (queued.waiting && isOld)
      isOld
    }
    .getOrElse(false.B)
  io.tx.drop := queuedActive.drop || parityAckDropped
  val queuedLinkReset =
    new QueuedLinkMessage(io.tx, SBM.LINKMGMT_ADAPTER0_RSP_LINKRESET)
  val queuedDisable =
    new QueuedLinkMessage(io.tx, SBM.LINKMGMT_ADAPTER0_RSP_DISABLE)
  val queuedL1 = new QueuedLinkMessage(io.tx, SBM.LINKMGMT_ADAPTER0_RSP_L1)
  val queuedL2 = new QueuedLinkMessage(io.tx, SBM.LINKMGMT_ADAPTER0_RSP_L2)
  val queuedPmNak =
    new QueuedLinkMessage(io.tx, SBM.LINKMGMT_ADAPTER0_RSP_PMNAK)
  val queuedParityNak = new QueuedLinkMessage(io.tx, SBM.PARITY_FEATURE_NAK)

  when(rspActiveSent && queuedActive.left) {
    rspActiveLeft := true.B
  }
  when(queuedActive.drop) {
    rspActiveSent := false.B
  }
  val rspLinkResetLeaves = rspLinkResetSent && queuedLinkReset.left
  val rspDisableLeaves = rspDisableSent && queuedDisable.left
  when(rspLinkResetLeaves) {
    rspLinkResetLeft := true.B
  }
  when(rspDisableLeaves) {
    rspDisableLeft := true.B
  }

  // Request takes the LSM down once. If it is already there, only the answer
  // is left. If it leaves before the answer, it has to enter the state again,
  // as a state of the last Link doesn't count.
  def lsmIn(states: FDIState.Type*): Bool =
    states.map(io.lsmState === _).reduce(_ || _)
  val servesLinkReset =
    lsmIn(FDIState.linkReset, FDIState.disabled, FDIState.linkError)
  val servesDisable = lsmIn(FDIState.disabled, FDIState.linkError)

  // `left` rises some clocks after the pins
  def atPins(there: Bool): Bool =
    (1 to D2DSidebandModuleIO.pinDelay)
      .map(ShiftRegister(there, _, false.B, true.B))
      .foldLeft(there)(_ || _)
  val linkResetDone = servesLinkReset && rspLinkResetLeft ||
    atPins(servesLinkReset) && rspLinkResetLeaves
  val disableDone = servesDisable && rspDisableLeft ||
    atPins(servesDisable) && rspDisableLeaves

  // Request ends with its Link. Without an answer, the LSM still follows it
  // once, unless it already followed RDI.
  val noLinkPrev = RegNext(io.noLink, true.B)
  val linkDownPrev = RegNext(io.linkDown, false.B)
  val linkEnds = !linkDownPrev && (io.linkDown || io.noLink && !noLinkPrev)
  class Ending(comes: Bool, received: Bool, serves: Bool) {
    // LSM has been in the state since the Link ended
    val been = RegInit(false.B)
    been := been && !linkEnds ||
      ShiftRegister(serves, D2DSidebandModuleIO.pinDelay, false.B, true.B)
    val followed = been && !linkEnds || atPins(serves)

    // Request that arrives now has no effect
    val tooLate = Mux(io.linkDown, followed, io.noLink)

    val linkOver = RegInit(false.B)
    val ended = linkOver || io.linkDown || io.noLink
    val leftOpen = received && ended && !followed
    val over = ended && followed
    linkOver := Mux(comes && !tooLate, io.linkDown, received && ended && !over)
  }
  val linkResetEnding =
    new Ending(rxReqLinkReset, reqLinkResetRcvd, servesLinkReset)
  val disableEnding = new Ending(rxReqDisable, reqDisableRcvd, servesDisable)

  // Only one request per MsgCode may be open, so one flag is enough
  val pmReqPending = RegInit(false.B)
  val pmReqL2 = RegInit(false.B)

  // Spec leaves parity in Raw Format to the implementation, and this design
  // refuses it
  val parityReqPending = RegInit(false.B)
  io.parity.foreach(_.pending := parityReqPending)

  // Before the receive block, so that a request in the same cycle is kept
  when(linkResetEnding.over || linkResetDone) {
    reqLinkResetRcvd := false.B
    rspLinkResetSent := false.B
    rspLinkResetLeft := false.B
  }
  when(disableEnding.over || disableDone) {
    reqDisableRcvd := false.B
    rspDisableSent := false.B
    rspDisableLeft := false.B
  }

  // Each entry to Active needs a new request. One without an answer still
  // counts, as the remote may not repeat it.
  when(io.activeAnswerOver && rspActiveLeft) {
    reqActiveRcvd := false.B
    rspActiveSent := false.B
    rspActiveLeft := false.B
  }

  when(io.rx.valid) {
    // Repeated requests are answered too, as a Retrain can make the remote
    // start again
    when(rxReqActive) {
      reqActiveRcvd := true.B
      rspActiveSent := false.B
      rspActiveLeft := false.B
    }
    when(rxReqLinkReset && !linkResetEnding.tooLate) {
      reqLinkResetRcvd := true.B
      rspLinkResetSent := false.B
      rspLinkResetLeft := false.B
    }
    when(rxReqDisable && !disableEnding.tooLate) {
      reqDisableRcvd := true.B
      rspDisableSent := false.B
      rspDisableLeft := false.B
    }
    when(SBMsgCompare(rx, SBM.LINKMGMT_ADAPTER0_REQ_L1)) {
      pmReqPending := true.B
      pmReqL2 := false.B
    }
    when(SBMsgCompare(rx, SBM.LINKMGMT_ADAPTER0_REQ_L2)) {
      pmReqPending := true.B
      pmReqL2 := true.B
    }
    when(SBMsgCompare(rx, SBM.PARITY_FEATURE_REQ)) {
      parityReqPending := true.B
    }
  }

  // ===========================================================================
  // PM response decision
  // ===========================================================================
  // PMNAK needs 1 us in Active first. The register breaks a long path.
  val pmReqArrived = io.rx.valid && (
    SBMsgCompare(rx, SBM.LINKMGMT_ADAPTER0_REQ_L1) ||
      SBMsgCompare(rx, SBM.LINKMGMT_ADAPTER0_REQ_L2)
  )
  val inActiveColumn = io.lsmState === FDIState.active ||
    io.lsmState === FDIState.activePmNak
  val floorWidth = math.max(1, log2Ceil(sbParams.pmNakFloorCycles))
  val pmFloorLeft = RegInit(0.U(floorWidth.W))
  val pmNakDue = RegInit(false.B)
  when(pmReqArrived) {
    pmFloorLeft := (sbParams.pmNakFloorCycles - 1).U
    pmNakDue := false.B
  }.elsewhen(pmReqPending && inActiveColumn) {
    when(pmFloorLeft === 0.U) {
      pmNakDue := true.B
    }.otherwise {
      pmFloorLeft := pmFloorLeft - 1.U
    }
  }

  // Only in L1 or L2, which this design never enters
  val inPm = io.lsmState === FDIState.l1 || io.lsmState === FDIState.l2
  val owePmRsp = pmReqPending && io.downAllowed && inPm &&
    !Mux(pmReqL2, queuedL2.waiting, queuedL1.waiting)

  // PMNAK can leave at once here, as only the remote's 8 ms apply
  val owePmNak = pmReqPending && io.downAllowed && !inPm && (
    io.lsmState === FDIState.retrain || io.lsmState === FDIState.linkReset ||
      io.lsmState === FDIState.disabled || (inActiveColumn && pmNakDue)
  ) && !queuedPmNak.waiting

  // ===========================================================================
  // Response priority and transmit
  // ===========================================================================
  // Power management goes first because of its 2 us limit, then parity, as the
  // remote waits for it in Retrain
  val oweParityNak =
    parityReqPending && io.downAllowed && !queuedParityNak.waiting &&
      io.parity.map(_.nak).getOrElse(true.B)
  val oweParityAck = io.parity.zip(queuedParityAck).map { case (parity, ack) =>
    parityReqPending && io.downAllowed && !ack.waiting && parity.ack
  }

  // After this answer our side sends no more words, so it waits for the stall
  val oweRspDisable = reqDisableRcvd && !disableEnding.ended &&
    !rspDisableSent && io.fdiStallDone && io.downAllowed &&
    !queuedDisable.waiting
  val oweRspLinkReset = reqLinkResetRcvd && !linkResetEnding.ended &&
    !rspLinkResetSent && io.fdiStallDone && io.downAllowed &&
    !queuedLinkReset.waiting

  val oweRspActive = reqActiveRcvd && !rspActiveSent && io.rxActiveReady &&
    io.activeAllowed && !queuedActive.waiting

  val message = WireDefault(0.U(sbParams.sbNodeMsgWidth.W))
  val send = WireDefault(false.B)
  when(owePmRsp) {
    message := Mux(
      pmReqL2,
      AdapterLinkMsg.create(SBM.LINKMGMT_ADAPTER0_RSP_L2),
      AdapterLinkMsg.create(SBM.LINKMGMT_ADAPTER0_RSP_L1)
    )
    send := true.B
  }.elsewhen(owePmNak) {
    message := AdapterLinkMsg.create(SBM.LINKMGMT_ADAPTER0_RSP_PMNAK)
    send := true.B
  }.elsewhen(oweParityNak) {
    message := AdapterLinkMsg.create(SBM.PARITY_FEATURE_NAK)
    send := true.B
  }.elsewhen(oweRspDisable) {
    message := AdapterLinkMsg.create(SBM.LINKMGMT_ADAPTER0_RSP_DISABLE)
    send := true.B
  }.elsewhen(oweRspLinkReset) {
    message := AdapterLinkMsg.create(SBM.LINKMGMT_ADAPTER0_RSP_LINKRESET)
    send := true.B
  }.elsewhen(oweRspActive) {
    message := AdapterLinkMsg.create(SBM.LINKMGMT_ADAPTER0_RSP_ACTIVE)
    send := true.B
  }

  // Last, as the Active answer can't leave before the Retrain ends
  val sendsParityAck = oweParityAck.map(_ && !send).getOrElse(false.B)
  oweParityAck.foreach { owed =>
    when(owed && !send) {
      message := AdapterLinkMsg.create(SBM.PARITY_FEATURE_ACK)
    }
  }

  io.tx.valid := send || sendsParityAck
  io.tx.bits := message
  val accepted = io.tx.valid && io.tx.rdy

  when(accepted) {
    when(owePmRsp || owePmNak) {
      pmReqPending := false.B
    }.elsewhen(oweParityNak) {
      parityReqPending := false.B
    }.elsewhen(oweRspDisable) {
      rspDisableSent := !disableEnding.over
    }.elsewhen(oweRspLinkReset) {
      rspLinkResetSent := !linkResetEnding.over
    }.elsewhen(oweRspActive) {
      rspActiveSent := true.B
    }
  }

  // Nothing of the old handshake counts for the next Link
  when(io.clearActive) {
    reqActiveRcvd := false.B
    rspActiveSent := false.B
    rspActiveLeft := false.B
  }

  oweParityAck.foreach { _ =>
    when(accepted && sendsParityAck) { parityReqPending := false.B }
    when(parityAckDropped && !parityAckIsOld) { parityReqPending := true.B }
  }

  // Request during Retrain still needs an answer, so only the end of the Link
  // clears it
  when(io.clearPending) {
    pmReqPending := false.B
    parityReqPending := false.B
  }

  io.peerReqActive := reqActiveRcvd
  io.peerReqLinkReset := reqLinkResetRcvd
  io.peerReqDisable := reqDisableRcvd
  io.linkResetLeftOpen := linkResetEnding.leftOpen
  io.disableLeftOpen := disableEnding.leftOpen
  io.sentRspActive := rspActiveLeft
  io.sentRspLinkReset := rspLinkResetLeft && !servesLinkReset
  io.sentRspDisable := rspDisableLeft && !servesDisable
  io.answersDown := rspLinkResetSent || rspDisableSent
  io.peerReqL1 := pmReqPending && !pmReqL2
  io.peerReqL2 := pmReqPending && pmReqL2
  io.answeredPm := accepted && owePmRsp
}

package edu.berkeley.cs.uciedigital.rdi

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.{SidebandParams, UcieTiming}
import edu.berkeley.cs.uciedigital.sideband._

/** State changes that the two sides agree on. */
object RDIStateMachineKind extends ChiselEnum {
  val none, active, pmL1, pmL2, linkReset, linkError, retrain, disabled = Value
}

/** Lists the allowed state changes. */
object RDIStateMachineHelpers {
  def isPmKind(kind: RDIStateMachineKind.Type): Bool = {
    (kind === RDIStateMachineKind.pmL1) || (kind === RDIStateMachineKind.pmL2)
  }

  // Changes that a completed exchange may cause
  def arcOk(from: RDIState.Type, to: RDIState.Type): Bool = {
    val up = from === RDIState.active || from === RDIState.activePmNak
    (from === to) || MuxLookup(to.asUInt, false.B)(
      Seq(
        RDIState.linkError.asUInt -> true.B,
        RDIState.disabled.asUInt -> (from =/= RDIState.linkError),
        RDIState.linkReset.asUInt ->
          (from =/= RDIState.disabled && from =/= RDIState.linkError),
        RDIState.active.asUInt ->
          (up || from === RDIState.reset || from === RDIState.retrain),
        RDIState.activePmNak.asUInt -> (from === RDIState.active),
        RDIState.retrain.asUInt -> up
      )
    )
  }
}

/** Physical Layer's RDI state, which agrees on each change with the remote.
  *
  *   - LinkError has priority. It waits until both data gates are shut.
  *   - Active is entered from Reset or Retrain once both sides have answered,
  *     and left only while the Adapter is stalled and the receive side is shut.
  *   - Requests of the remote are answered, unless LinkError or the end of the
  *     Link comes first. L1 and L2 always get PMNAK.
  *   - Missing answer leads to LinkError. The timeout starts once our request
  *     has left the die, so `sbTxCount` has to count every word that the
  *     sideband takes.
  */
class RDIStateMachine(sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val rdi = new Bundle {
      val lpStateReq = Input(RDIStateReq())
      val plWakeAck = Input(Bool())
      val plStateSts = Output(RDIState())
    }

    val internalLinkError = Input(Bool())
    val internalRetrainRequest = Input(Bool())
    val mayExitActive = Input(Bool())
    val mayLeaveReset = Input(Bool())
    val mayLeaveLinkError = Input(Bool())

    // Stall of the last exit from Active is over
    val stallOver = Input(Bool())
    val trdyShut = Input(Bool())
    val rxShut = Input(Bool())

    val exitReady = Output(Bool())
    val linkErrorDue = Output(Bool())
    val activeEntryReady = Input(Bool())
    val exitPending = Output(Bool())
    val exitLands = Output(Bool())

    val linkErrorHold = Input(Bool())
    val internalReset = Input(Bool())
    val linkDownLocal = Input(Bool())
    val sidebandDown = Input(Bool())
    val sbTxCount = Input(new SidebandTxCount)
    val linkTraining = Input(Bool())
    val sidebandTraining = Input(Bool())
    val sidebandBusy = Output(Bool())

    // RDI still has to follow a request from the last Link
    val downMovePending = Output(Bool())

    // Remote waits for our PMNAK
    val pmAnswerOpen = Output(Bool())

    val handshakeTimedOut = Output(Bool())
    val stallRspReceived = Output(Bool())
    val remoteLinkErrorRequest = Output(Bool())
    val remoteOnlyLinkError = Output(Bool())

    val handshakeTimeout = Input(UInt(UcieTiming.timerWidth.W))
    val linkErrorMin = Input(UInt(UcieTiming.timerWidth.W))

    val requesterSbLaneIo = new SidebandLaneIO(sbParams)
    val responderSbLaneIo = new SidebandLaneIO(sbParams)
  })

  import RDIStateMachineHelpers._

  val currentState = RegInit(RDIState.reset)

  val requester = Module(new RDIStateMachineRequester(sbParams))
  val responder = Module(new RDIStateMachineResponder(sbParams))

  val internalLinkErrorPrev = RegNext(io.internalLinkError, false.B)
  val linkErrorHoldPrev = RegNext(io.linkErrorHold, false.B)

  val handshakeTimedOut = Wire(Bool())
  val handshakeTimedOutPrev = RegNext(handshakeTimedOut, false.B)
  val localLinkErrorEvent =
    (io.internalLinkError && !internalLinkErrorPrev) ||
      (io.linkErrorHold && !linkErrorHoldPrev) ||
      (handshakeTimedOut && !handshakeTimedOutPrev)
  val localLinkErrorCondition =
    io.internalLinkError || io.linkErrorHold || handshakeTimedOut

  val linkErrorResidencyDone =
    PhyTimers.cyclesWaited(currentState === RDIState.linkError) >=
      io.linkErrorMin

  requester.io.currentState := currentState
  requester.io.rdi.lpStateReq := io.rdi.lpStateReq
  requester.io.rdi.plWakeAck := io.rdi.plWakeAck

  // Only a remote that is still up is told about LinkError
  val rdiUp = (currentState === RDIState.active) ||
    (currentState === RDIState.activePmNak) ||
    (currentState === RDIState.retrain)
  val localOnlyLinkError = localLinkErrorEvent && !rdiUp &&
    (currentState =/= RDIState.linkError)
  requester.io.linkErrorRequest := localLinkErrorEvent && rdiUp

  requester.io.internalRetrainRequest := io.internalRetrainRequest

  requester.io.mayExitActive := io.mayExitActive
  requester.io.stallOver := io.stallOver
  requester.io.handshakeTimeout := io.handshakeTimeout
  requester.io.mayLeaveReset := io.mayLeaveReset
  requester.io.activeEntryReady := io.activeEntryReady
  requester.io.linkDownLocal := io.linkDownLocal
  requester.io.linkTraining := io.linkTraining
  requester.io.sidebandTraining := io.sidebandTraining
  requester.io.sbLaneIo <> io.requesterSbLaneIo
  handshakeTimedOut := requester.io.handshakeTimedOut

  // For the error log, without training timeouts
  io.handshakeTimedOut := handshakeTimedOut
  io.stallRspReceived := requester.io.stallRspReceived

  responder.io.currentState := currentState
  responder.io.rdi.lpStateReq := io.rdi.lpStateReq
  responder.io.rdi.plWakeAck := io.rdi.plWakeAck
  responder.io.mayExitActive := io.mayExitActive
  responder.io.stallOver := io.stallOver
  requester.io.rxShut := io.rxShut
  responder.io.rxShut := io.rxShut
  responder.io.mayLeaveReset := io.mayLeaveReset
  responder.io.activeEntryReady := io.activeEntryReady
  responder.io.sbLaneIo <> io.responderSbLaneIo

  // RDI is about to leave Active, so the stall has to last until then
  io.exitPending := responder.io.exitFromActivePending ||
    (currentState === RDIState.active ||
      currentState === RDIState.activePmNak) && requester.io.exitPending

  // Only the receive side still has to shut
  io.exitReady := requester.io.exitReady || responder.io.exitReady

  // While our request for Disabled is open, the remote's LinkReset is answered
  // but changes nothing. A Retrain doesn't cancel a request that has left.
  val responderToLinkReset = responder.io.targetState === RDIState.linkReset
  val requesterOutranks = Mux(
    responderToLinkReset,
    requester.io.disabledPending,
    responder.io.targetState === RDIState.retrain &&
      requester.io.downRequestOut
  )
  val responderOutranked = requesterOutranks &&
    (responderToLinkReset || requester.io.completing)

  // Only if the response was sent for an exit from the current state
  val responderMoves = responder.io.transitionDone &&
    RegNext(responder.io.moveCommit, false.B) && !responderOutranked

  // Active needs Rsp.Active in both directions, so a sent one is kept until our
  // request completes. Only one sent in this Reset or Retrain counts.
  val rspActiveQueued = RegInit(false.B)
  when(
    (currentState =/= RDIState.reset) &&
      (currentState =/= RDIState.retrain) || io.sidebandDown
  ) {
    rspActiveQueued := false.B
  }.elsewhen(responder.io.activeRspSent) {
    rspActiveQueued := true.B
  }

  // Counts once it has left the die, as packets of the Adapter may be ahead of
  // it and the remote can't enter Active earlier. A repeated request gets
  // another response, but only the first one matters.
  val firstRspActive = responder.io.activeRspSent && !rspActiveQueued
  requester.io.rspActiveSent := rspActiveQueued &&
    !io.sbTxCount.onTheWay(firstRspActive)
  requester.io.sbTxCount := io.sbTxCount

  // Sideband has no message for this. The LTSM has to have been down.
  val inLinkDown = (currentState === RDIState.linkReset) ||
    (currentState === RDIState.disabled)

  requester.io.goingDown := inLinkDown || responder.io.downRequestOpen

  // Stored, as the remote's SBINIT pattern can take the LTSM out of RESET first
  val linkDownDone = RegInit(false.B)
  when(!inLinkDown) {
    linkDownDone := false.B
  }.elsewhen(io.internalReset) {
    linkDownDone := true.B
  }

  // RDI still has to follow the remote's request for Disabled
  val linkDownExit = inLinkDown &&
    (io.rdi.lpStateReq === RDIStateReq.active) && io.stallOver &&
    !requester.io.busy && !responder.io.disableDue &&
    (io.internalReset || linkDownDone)

  // ===========================================================================
  // LinkError entry and exit
  // ===========================================================================
  // Waits until pl_trdy is low and the receive side is shut. The cause may end
  // earlier, so it is stored with its source.
  val linkErrorWanted = currentState =/= RDIState.linkError &&
    (localLinkErrorCondition || responder.io.linkErrorRequestSeen)
  val linkErrorHeld = RegInit(false.B)
  val localLinkErrorHeld = RegInit(false.B)
  val remoteLinkErrorHeld = RegInit(false.B)
  val linkErrorDue = linkErrorWanted || linkErrorHeld
  val inActiveOrPmNak = (currentState === RDIState.active) ||
    (currentState === RDIState.activePmNak)
  val linkErrorEntry = linkErrorDue &&
    (!inActiveOrPmNak || io.trdyShut && io.rxShut)
  io.linkErrorDue := linkErrorDue
  when(linkErrorEntry || currentState === RDIState.linkError) {
    linkErrorHeld := false.B
    localLinkErrorHeld := false.B
    remoteLinkErrorHeld := false.B
  }.elsewhen(linkErrorWanted) {
    linkErrorHeld := true.B
    localLinkErrorHeld := localLinkErrorHeld || localLinkErrorCondition
    remoteLinkErrorHeld :=
      remoteLinkErrorHeld || responder.io.linkErrorRequestSeen
  }
  val localLinkErrorCause = localLinkErrorCondition || localLinkErrorHeld
  val remoteLinkErrorCause =
    responder.io.linkErrorRequestSeen || remoteLinkErrorHeld

  // Pulse for each Req.LinkError of the remote
  io.remoteLinkErrorRequest := responder.io.linkErrorRequestSeen

  // Only the remote's request caused the LinkError, so software can end it by
  // clearing the error log bit
  val remoteOnlyLinkError = RegInit(false.B)
  when(linkErrorEntry) {
    remoteOnlyLinkError := remoteLinkErrorCause && !localLinkErrorCause
  }.elsewhen(
    (currentState =/= RDIState.linkError) || localLinkErrorCondition
  ) {
    remoteOnlyLinkError := false.B
  }
  io.remoteOnlyLinkError := remoteOnlyLinkError

  val activeExitRequested = io.rdi.lpStateReq === RDIStateReq.active &&
    !io.linkErrorHold && !io.internalLinkError

  // LinkError lasts while lp_linkerror is high, and until the remote has been
  // told. If the sideband is down, the remote uses its own timeouts.
  val linkErrorExit = currentState === RDIState.linkError &&
    linkErrorResidencyDone && io.mayLeaveLinkError &&
    !localLinkErrorCondition && !responder.io.linkErrorRequestSeen &&
    (io.internalReset ||
      (activeExitRequested && (io.sidebandDown ||
        (!responder.io.linkErrorResponsePending &&
          !requester.io.linkErrorRequestUnsent))))

  // Change by the remote's request or LinkError ends our exchanges, or one
  // could complete in the wrong state or wait for an answer that never comes
  requester.io.abort := localOnlyLinkError ||
    (responderMoves && !requesterOutranks) ||
    ((responder.io.linkErrorRequestSeen || linkErrorHeld) &&
      !localLinkErrorEvent && !requester.io.linkErrorExchangePending)

  // Sideband is reset when the Link goes down, so no answer is due
  requester.io.clear := linkErrorExit
  requester.io.forget := io.sidebandDown
  responder.io.forget := io.sidebandDown
  io.downMovePending := responder.io.downMovePending
  io.pmAnswerOpen := responder.io.pmAnswerOpen
  responder.io.abort := linkErrorExit ||
    (localLinkErrorEvent && !responder.io.linkErrorRequestSeen &&
      !responder.io.linkErrorResponsePending)

  // ===========================================================================
  // State update
  // ===========================================================================
  when(linkErrorEntry) {
    currentState := RDIState.linkError
  }.elsewhen(linkErrorExit) {
    currentState := RDIState.reset
  }.elsewhen(currentState =/= RDIState.linkError) {
    // Remote changes its state once it has our response, so no other change
    // may come first
    val responderCommits = responder.io.moveCommit && !responderOutranked

    when(
      currentState === RDIState.activePmNak &&
        io.rdi.lpStateReq === RDIStateReq.active && !responderCommits
    ) {
      currentState := RDIState.active
    }
    when(linkDownExit && !responderCommits) {
      currentState := RDIState.reset
    }

    // Dropped if the state has changed meanwhile and the arc isn't allowed.
    // LinkError only goes through the entry above, which waits for the gates.
    val responderMoveOk = arcOk(currentState, responder.io.targetState) &&
      responder.io.targetState =/= RDIState.linkError

    // Training failed just as Active completes, and from Reset no LinkError
    // would follow
    val activeOnDownLink =
      requester.io.targetState === RDIState.active && io.linkDownLocal
    val requesterMoveOk = arcOk(currentState, requester.io.targetState) &&
      requester.io.targetState =/= RDIState.linkError && !activeOnDownLink
    when(responderMoves && responderMoveOk) {
      currentState := responder.io.targetState
    }.elsewhen(
      requester.io.transitionDone && !responderCommits && requesterMoveOk
    ) {
      currentState := requester.io.targetState
    }

    when(
      responder.io.follows && !(requester.io.disabledPending &&
        responder.io.followState === RDIState.linkReset)
    ) {
      currentState := responder.io.followState
    }
  }

  // Change comes with this edge, or for LinkError once the gates are shut
  io.exitLands := responderMoves || requester.io.transitionDone || linkErrorDue

  io.rdi.plStateSts := currentState
  io.sidebandBusy := requester.io.busy || responder.io.busy
}

/** Sends our requests for the state changes that the Adapter or the Physical
  * Layer wants, and reports when a change is allowed.
  */
class RDIStateMachineRequester(sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val currentState = Input(RDIState())
    val rdi = new Bundle {
      val lpStateReq = Input(RDIStateReq())
      val plWakeAck = Input(Bool())
    }

    val activeEntryReady = Input(Bool())
    val linkDownLocal = Input(Bool())
    val linkTraining = Input(Bool())
    val sidebandTraining = Input(Bool())
    val linkErrorRequest = Input(Bool())
    val internalRetrainRequest = Input(Bool())
    val mayExitActive = Input(Bool())
    val stallOver = Input(Bool())
    val mayLeaveReset = Input(Bool())
    val rxShut = Input(Bool())

    val rspActiveSent = Input(Bool())
    val goingDown = Input(Bool())
    val sbTxCount = Input(new SidebandTxCount)
    val abort = Input(Bool())
    val clear = Input(Bool())
    val forget = Input(Bool())

    val sbLaneIo = new SidebandLaneIO(sbParams)

    val busy = Output(Bool())
    val exitPending = Output(Bool())
    val exitReady = Output(Bool())
    val disabledPending = Output(Bool())
    val downRequestOut = Output(Bool())
    val completing = Output(Bool())
    val linkErrorExchangePending = Output(Bool())
    val linkErrorRequestUnsent = Output(Bool())
    val transitionDone = Output(Bool())
    val targetState = Output(RDIState())

    val handshakeTimeout = Input(UInt(UcieTiming.timerWidth.W))
    val handshakeTimedOut = Output(Bool())
    val stallRspReceived = Output(Bool())
  })

  // sAnswer waits for an answer that RDI no longer needs, as only one request
  // may be open
  object Substate extends ChiselEnum {
    val sIdle, sExchange, sAnswer = Value
  }

  import RDIStateMachineHelpers._

  val substateReg = RegInit(Substate.sIdle)
  val pendingKindReg = RegInit(RDIStateMachineKind.none)
  val pendingTargetReg = RegInit(RDIState.reset)

  val sbMsgExchanger = Module(
    new SidebandMessageExchanger(
      sbParams,
      readsReply = false,
      readsReceived = false
    )
  )
  SidebandMessageExchanger.tieOff(sbMsgExchanger)

  val requestSent = sbMsgExchanger.sent
  val answered = sbMsgExchanger.io.exchDone
  val linkErrorNext = RegInit(false.B)
  val replaceExchange = WireDefault(false.B)

  sbMsgExchanger.io.clear := substateReg === Substate.sIdle || replaceExchange
  sbMsgExchanger.io.sbLaneIo <> io.sbLaneIo

  // FFFFh is a Stall, which restarts the timeout, and 0000h the answer.
  // SBMsgCompare ignores MsgInfo, so it is decoded here.
  val rxPattern = WireDefault(
    0.U.asTypeOf(chiselTypeOf(sbMsgExchanger.io.rxRefBitPattern.bits))
  )
  val rxData = io.sbLaneIo.rx.bits.data
  val rxIsStall = SBMsgField.msgInfo(rxData) === "hFFFF".U
  val rxIsRegular = SBMsgField.msgInfo(rxData) === 0.U
  val awaiting = substateReg =/= Substate.sIdle && requestSent && !answered

  // In Active only PMNAK ends the request, as L1 and L2 aren't built. Elsewhere
  // either answer does.
  val rxIsPmAccept =
    pendingKindReg === RDIStateMachineKind.pmL1 &&
      SBMsgCompare(rxData, SBM.LINKMGMT_RDI_RSP_L1) ||
      pendingKindReg === RDIStateMachineKind.pmL2 &&
      SBMsgCompare(rxData, SBM.LINKMGMT_RDI_RSP_L2)
  val stallTaken = awaiting && rxIsStall && io.sbLaneIo.rx.valid &&
    (SBMsgCompare(rxData, rxPattern) || rxIsPmAccept)
  sbMsgExchanger.io.rxRefBitPattern.valid := awaiting && rxIsRegular
  sbMsgExchanger.io.rxRefBitPattern.bits := rxPattern
  io.sbLaneIo.rx.ready := sbMsgExchanger.io.sbLaneIo.rx.ready || stallTaken
  io.stallRspReceived := stallTaken

  io.transitionDone := false.B
  io.targetState := pendingTargetReg
  io.busy := substateReg =/= Substate.sIdle
  io.exitPending := substateReg === Substate.sExchange &&
    (pendingKindReg === RDIStateMachineKind.retrain ||
      pendingKindReg === RDIStateMachineKind.linkReset ||
      pendingKindReg === RDIStateMachineKind.disabled)
  io.disabledPending := substateReg === Substate.sExchange &&
    pendingKindReg === RDIStateMachineKind.disabled
  io.downRequestOut := substateReg === Substate.sExchange && requestSent &&
    (pendingKindReg === RDIStateMachineKind.linkReset ||
      pendingKindReg === RDIStateMachineKind.disabled)
  val linkErrorExchange = substateReg === Substate.sExchange &&
    pendingKindReg === RDIStateMachineKind.linkError
  io.linkErrorExchangePending := linkErrorNext || linkErrorExchange
  io.linkErrorRequestUnsent := linkErrorNext ||
    linkErrorExchange && !requestSent

  // Next request may leave 2 us after a PMNAK. The spec's shorter wait,
  // once the remote asks too, isn't used.
  val pmNakReceived = substateReg =/= Substate.sIdle &&
    isPmKind(pendingKindReg) && answered
  val pmRetryCountWidth = log2Ceil(sbParams.pmRetryFloorCycles)

  // Expired after reset, so the first request isn't delayed
  val pmRetryCount = RegInit(
    (sbParams.pmRetryFloorCycles - 1).U(pmRetryCountWidth.W)
  )
  val pmRetryBlocked = pmRetryCount =/= (sbParams.pmRetryFloorCycles - 1).U
  when(pmNakReceived) {
    pmRetryCount := 0.U
  }.elsewhen(pmRetryBlocked) {
    pmRetryCount := pmRetryCount + 1.U
  }

  // ===========================================================================
  // Transition start
  // ===========================================================================
  val startKind = WireDefault(RDIStateMachineKind.none)
  val startTarget = WireDefault(io.currentState)
  val startTransition = WireDefault(false.B)

  switch(io.currentState) {
    is(RDIState.reset) {
      // Every exit from Reset except LinkError needs the clock request first
      when(io.mayLeaveReset) {
        when(
          io.rdi.lpStateReq === RDIStateReq.active && io.rdi.plWakeAck &&
            io.activeEntryReady
        ) {
          startTransition := true.B
          startKind := RDIStateMachineKind.active
          startTarget := RDIState.active
        }.elsewhen(io.rdi.lpStateReq === RDIStateReq.linkReset) {
          startTransition := true.B
          startKind := RDIStateMachineKind.linkReset
          startTarget := RDIState.linkReset
        }.elsewhen(io.rdi.lpStateReq === RDIStateReq.disabled) {
          startTransition := true.B
          startKind := RDIStateMachineKind.disabled
          startTarget := RDIState.disabled
        }
      }
    }

    is(RDIState.active, RDIState.activePmNak) {
      // Framing error causes a Retrain without the Adapter
      when(
        io.mayExitActive &&
          (io.internalRetrainRequest ||
            io.rdi.lpStateReq === RDIStateReq.retrain)
      ) {
        startTransition := true.B
        startKind := RDIStateMachineKind.retrain
        startTarget := RDIState.retrain
      }.elsewhen(
        io.mayExitActive && io.rdi.lpStateReq === RDIStateReq.linkReset
      ) {
        startTransition := true.B
        startKind := RDIStateMachineKind.linkReset
        startTarget := RDIState.linkReset
      }.elsewhen(
        io.mayExitActive && io.rdi.lpStateReq === RDIStateReq.disabled
      ) {
        startTransition := true.B
        startKind := RDIStateMachineKind.disabled
        startTarget := RDIState.disabled
      }.elsewhen(
        io.mayExitActive && !pmRetryBlocked &&
          io.rdi.lpStateReq === RDIStateReq.l1
      ) {
        startTransition := true.B
        startKind := RDIStateMachineKind.pmL1
        startTarget := RDIState.activePmNak
      }.elsewhen(
        io.mayExitActive && !pmRetryBlocked &&
          io.rdi.lpStateReq === RDIStateReq.l2
      ) {
        startTransition := true.B
        startKind := RDIStateMachineKind.pmL2
        startTarget := RDIState.activePmNak
      }
    }
    is(RDIState.retrain) {
      when(io.rdi.lpStateReq === RDIStateReq.active && io.activeEntryReady) {
        startTransition := true.B
        startKind := RDIStateMachineKind.active
        startTarget := RDIState.active
      }.elsewhen(io.rdi.lpStateReq === RDIStateReq.linkReset) {
        startTransition := true.B
        startKind := RDIStateMachineKind.linkReset
        startTarget := RDIState.linkReset
      }.elsewhen(io.rdi.lpStateReq === RDIStateReq.disabled) {
        startTransition := true.B
        startKind := RDIStateMachineKind.disabled
        startTarget := RDIState.disabled
      }
    }
    is(RDIState.linkReset) {
      // RDIStateMachine itself handles the change to Reset
      when(io.rdi.lpStateReq === RDIStateReq.disabled) {
        startTransition := true.B
        startKind := RDIStateMachineKind.disabled
        startTarget := RDIState.disabled
      }
    }
    is(RDIState.linkError) {}
  }

  val txPattern = WireDefault(0.U(sbParams.sbNodeMsgWidth.W))

  switch(pendingKindReg) {
    is(RDIStateMachineKind.active) {
      txPattern := PhyLinkMsg.create(SBM.LINKMGMT_RDI_REQ_ACTIVE)
      rxPattern := SBM.LINKMGMT_RDI_RSP_ACTIVE
    }
    is(RDIStateMachineKind.pmL1) {
      txPattern := PhyLinkMsg.create(SBM.LINKMGMT_RDI_REQ_L1)
      rxPattern := SBM.LINKMGMT_RDI_RSP_PMNAK
    }
    is(RDIStateMachineKind.pmL2) {
      txPattern := PhyLinkMsg.create(SBM.LINKMGMT_RDI_REQ_L2)
      rxPattern := SBM.LINKMGMT_RDI_RSP_PMNAK
    }
    is(RDIStateMachineKind.linkReset) {
      txPattern := PhyLinkMsg.create(SBM.LINKMGMT_RDI_REQ_LINKRESET)
      rxPattern := SBM.LINKMGMT_RDI_RSP_LINKRESET
    }
    is(RDIStateMachineKind.linkError) {
      txPattern := PhyLinkMsg.create(SBM.LINKMGMT_RDI_REQ_LINKERROR)
      rxPattern := SBM.LINKMGMT_RDI_RSP_LINKERROR
    }
    is(RDIStateMachineKind.retrain) {
      txPattern := PhyLinkMsg.create(SBM.LINKMGMT_RDI_REQ_RETRAIN)
      rxPattern := SBM.LINKMGMT_RDI_RSP_RETRAIN
    }
    is(RDIStateMachineKind.disabled) {
      txPattern := PhyLinkMsg.create(SBM.LINKMGMT_RDI_REQ_DISABLE)
      rxPattern := SBM.LINKMGMT_RDI_RSP_DISABLE
    }
  }

  when(substateReg === Substate.sAnswer && rxIsPmAccept) {
    when(pendingKindReg === RDIStateMachineKind.pmL1) {
      rxPattern := SBM.LINKMGMT_RDI_RSP_L1
    }.otherwise {
      rxPattern := SBM.LINKMGMT_RDI_RSP_L2
    }
  }

  // ===========================================================================
  // Handshake timeout
  // ===========================================================================
  val inDown = (io.currentState === RDIState.reset) ||
    (io.currentState === RDIState.linkReset)
  val isDownKind = (pendingKindReg === RDIStateMachineKind.linkReset) ||
    (pendingKindReg === RDIStateMachineKind.disabled)

  // No answer is needed on a Link that is down. From Reset only once the LTSM
  // is down, as the remote may already be up.
  val linkQuiet = inDown && io.linkDownLocal ||
    io.currentState === RDIState.linkReset && !io.linkTraining
  val completeLocally = isDownKind && linkQuiet

  // Active also waits for our own Rsp.Active
  val exchangeAnswered = answered &&
    ((pendingKindReg =/= RDIStateMachineKind.active) || io.rspActiveSent)

  // Without the remote, a change waits for the end of the stall. The Link may
  // be up again by then, so the request is made again.
  val exchangeComplete = completeLocally && io.stallOver || exchangeAnswered
  io.completing := substateReg === Substate.sExchange && exchangeComplete

  // Exit from Active waits for the receive side, any other change for the
  // end of the last stall
  val inActiveOrPmNak = (io.currentState === RDIState.active) ||
    (io.currentState === RDIState.activePmNak)
  io.exitReady := io.exitPending && inActiveOrPmNak && answered
  val exchangeOver = exchangeComplete &&
    Mux(inActiveOrPmNak, !io.exitReady || io.rxShut, io.stallOver)

  // State change without the answer doesn't end the wait for it
  val waitOver =
    Mux(substateReg === Substate.sExchange, exchangeAnswered, answered)

  // Every request except LinkError has a timeout, from when its last bit has
  // left
  val requestOnTheWay = io.sbTxCount.onTheWay(io.sbLaneIo.tx.fire)
  val requestExpired = PhyTimers.expired(
    PhyTimers.cyclesWaited(
      substateReg =/= Substate.sIdle && requestSent && !requestOnTheWay &&
        !stallTaken &&
        !waitOver && !replaceExchange &&
        pendingKindReg =/= RDIStateMachineKind.linkError
    ),
    io.handshakeTimeout
  )

  // Remote that goes down may leave a request for Active unanswered
  val activeOver =
    io.goingDown && pendingKindReg === RDIStateMachineKind.active

  // Answer in time, or one that isn't needed any more, isn't a timeout. Only
  // registers, as `abort` depends on this.
  val answerMoot = Mux(
    substateReg === Substate.sExchange,
    completeLocally && io.linkDownLocal,
    io.linkDownLocal || io.currentState === RDIState.linkError
  ) || activeOver
  io.handshakeTimedOut := substateReg =/= Substate.sIdle && requestExpired &&
    !waitOver && !answerMoot

  // ===========================================================================
  // State update
  // ===========================================================================
  // A request that has left waits for its answer, whatever happens next, unless
  // RESET resets the sideband
  val answerDue = awaiting && !requestExpired && !io.forget

  val isDownStart = (startKind === RDIStateMachineKind.linkReset) ||
    (startKind === RDIStateMachineKind.disabled)

  // Waits while the sideband is in RAW mode, or while the remote takes the Link
  // down
  val holdStart = inDown && io.sidebandTraining && isDownStart ||
    io.goingDown && startKind === RDIStateMachineKind.active

  // Answered request for Active must not delay LinkReset or Disabled. Once
  // started, that request isn't withdrawn, as the remote may already be Active.
  val activeReplaced = pendingKindReg === RDIStateMachineKind.active &&
    answered && startTransition && isDownStart && !holdStart

  val moveLocally = substateReg =/= Substate.sExchange && startTransition &&
    isDownStart && linkQuiet
  when(moveLocally && io.stallOver) {
    io.transitionDone := true.B
    io.targetState := startTarget
  }

  def startLinkError(): Unit = {
    replaceExchange := true.B
    pendingKindReg := RDIStateMachineKind.linkError
    pendingTargetReg := RDIState.linkError
    substateReg := Substate.sExchange
    linkErrorNext := false.B
  }

  // Survives the end of the Link if it tells the remote about LinkError, or if
  // its answer has arrived
  val forgotten = io.forget && !io.completing && !io.linkErrorExchangePending

  when(io.clear) {
    substateReg := Substate.sIdle
    pendingKindReg := RDIStateMachineKind.none
    linkErrorNext := false.B
  }.elsewhen(io.linkErrorRequest && !io.linkErrorExchangePending) {
    when(answerDue) {
      substateReg := Substate.sAnswer
      linkErrorNext := true.B
    }.otherwise {
      startLinkError()
    }
  }.elsewhen((io.abort || forgotten) && !io.linkErrorExchangePending) {
    when(answerDue) {
      substateReg := Substate.sAnswer
    }.otherwise {
      substateReg := Substate.sIdle
      pendingKindReg := RDIStateMachineKind.none
    }
  }.otherwise {
    switch(substateReg) {
      is(Substate.sIdle) {
        when(startTransition && !holdStart && !moveLocally) {
          pendingKindReg := startKind
          pendingTargetReg := startTarget
          substateReg := Substate.sExchange
        }
      }
      is(Substate.sExchange) {
        sbMsgExchanger.io.req.valid := !completeLocally
        sbMsgExchanger.io.req.bits := txPattern

        when(exchangeOver) {
          io.transitionDone := true.B
          when(answerDue) {
            substateReg := Substate.sAnswer
          }.otherwise {
            substateReg := Substate.sIdle
            pendingKindReg := RDIStateMachineKind.none
          }
        }.elsewhen(activeOver && requestSent) {
          // Only the answer is still due
          when(answerDue) {
            substateReg := Substate.sAnswer
          }.otherwise {
            substateReg := Substate.sIdle
            pendingKindReg := RDIStateMachineKind.none
          }
        }.elsewhen(activeReplaced) {
          replaceExchange := true.B
          pendingKindReg := startKind
          pendingTargetReg := startTarget
        }
      }
      is(Substate.sAnswer) {
        when(!answerDue) {
          when(linkErrorNext) {
            startLinkError()
          }.otherwise {
            substateReg := Substate.sIdle
            pendingKindReg := RDIStateMachineKind.none
          }
        }
      }
    }
  }
}

/** Answers the remote's requests once RDI is ready for the change, and then
  * makes it.
  */
class RDIStateMachineResponder(sbParams: SidebandParams) extends Module {
  import RDIStateMachineHelpers._

  val io = IO(new Bundle {
    val currentState = Input(RDIState())
    val rdi = new Bundle {
      val lpStateReq = Input(RDIStateReq())
      val plWakeAck = Input(Bool())
    }

    val abort = Input(Bool())
    val forget = Input(Bool())
    val activeEntryReady = Input(Bool())
    val mayExitActive = Input(Bool())
    val stallOver = Input(Bool())
    val mayLeaveReset = Input(Bool())
    val rxShut = Input(Bool())

    val exitFromActivePending = Output(Bool())
    val exitReady = Output(Bool())

    val sbLaneIo = new SidebandLaneIO(sbParams)

    val busy = Output(Bool())
    val moveCommit = Output(Bool())
    val activeRspSent = Output(Bool())
    val linkErrorResponsePending = Output(Bool())
    val transitionDone = Output(Bool())
    val targetState = Output(RDIState())
    val linkErrorRequestSeen = Output(Bool())

    // In LinkReset, RDI still has to follow a request for Disabled
    val disableDue = Output(Bool())

    // For a request that can't be answered any more
    val follows = Output(Bool())
    val followState = Output(RDIState())
    val downRequestOpen = Output(Bool())
    val downMovePending = Output(Bool())
    val pmAnswerOpen = Output(Bool())
  })

  object Substate extends ChiselEnum {
    val sIdle, sRespond = Value
  }

  val substateReg = RegInit(Substate.sIdle)
  val pendingKindReg = RegInit(RDIStateMachineKind.none)
  val pendingTargetReg = RegInit(RDIState.reset)

  val inActiveOrPmNak = io.currentState === RDIState.active ||
    io.currentState === RDIState.activePmNak
  val exitKind = pendingKindReg === RDIStateMachineKind.retrain ||
    pendingKindReg === RDIStateMachineKind.linkReset ||
    pendingKindReg === RDIStateMachineKind.disabled

  io.exitFromActivePending :=
    substateReg === Substate.sRespond && exitKind && inActiveOrPmNak

  // From Active, the receive side shuts after the stall, as the remote sent its
  // data before it asked. Otherwise the last stall has to be over, and Reset
  // needs the clock request.
  val exitGranted =
    Mux(inActiveOrPmNak, io.mayExitActive && io.rxShut, io.stallOver) &&
      (io.currentState =/= RDIState.reset || io.mayLeaveReset)

  val sbMsgExchanger = Module(
    new SidebandMessageExchanger(
      sbParams,
      readsReply = false,
      readsReceived = false
    )
  )
  SidebandMessageExchanger.tieOff(sbMsgExchanger)
  val preemptForLinkError = WireDefault(false.B)
  sbMsgExchanger.io.clear := substateReg === Substate.sIdle || io.abort ||
    preemptForLinkError
  sbMsgExchanger.io.sbLaneIo.tx <> io.sbLaneIo.tx
  sbMsgExchanger.io.sbLaneIo.rx.valid := io.sbLaneIo.rx.valid
  sbMsgExchanger.io.sbLaneIo.rx.bits.data := io.sbLaneIo.rx.bits.data

  // Response from before Active causes no change, so the receive side stays
  // open
  io.exitReady := io.exitFromActivePending && io.mayExitActive &&
    !sbMsgExchanger.sent

  io.transitionDone := false.B
  io.targetState := pendingTargetReg
  io.linkErrorResponsePending := substateReg === Substate.sRespond &&
    pendingKindReg === RDIStateMachineKind.linkError
  io.sbLaneIo.rx.ready := sbMsgExchanger.io.sbLaneIo.rx.ready

  // Change follows one cycle after the response
  val rspFire = substateReg === Substate.sRespond &&
    io.sbLaneIo.tx.valid && io.sbLaneIo.tx.ready
  io.moveCommit := rspFire && exitKind &&
    pendingTargetReg =/= io.currentState &&
    arcOk(io.currentState, pendingTargetReg)
  io.activeRspSent := rspFire &&
    pendingKindReg === RDIStateMachineKind.active

  // ===========================================================================
  // Request decode
  // ===========================================================================
  val rxIsReqActive =
    SBMsgCompare(io.sbLaneIo.rx.bits.data, SBM.LINKMGMT_RDI_REQ_ACTIVE)
  val rxIsReqL1 =
    SBMsgCompare(io.sbLaneIo.rx.bits.data, SBM.LINKMGMT_RDI_REQ_L1)
  val rxIsReqL2 =
    SBMsgCompare(io.sbLaneIo.rx.bits.data, SBM.LINKMGMT_RDI_REQ_L2)
  val rxIsReqLinkReset =
    SBMsgCompare(io.sbLaneIo.rx.bits.data, SBM.LINKMGMT_RDI_REQ_LINKRESET)
  val rxIsReqLinkError =
    SBMsgCompare(io.sbLaneIo.rx.bits.data, SBM.LINKMGMT_RDI_REQ_LINKERROR)
  val rxIsReqRetrain =
    SBMsgCompare(io.sbLaneIo.rx.bits.data, SBM.LINKMGMT_RDI_REQ_RETRAIN)
  val rxIsReqDisabled =
    SBMsgCompare(io.sbLaneIo.rx.bits.data, SBM.LINKMGMT_RDI_REQ_DISABLE)
  io.linkErrorRequestSeen := io.sbLaneIo.rx.valid && rxIsReqLinkError
  preemptForLinkError := io.linkErrorRequestSeen &&
    !io.linkErrorResponsePending

  // RDI follows LinkReset and Disabled even if the sideband goes down before
  // our answer. Reset means no request.
  def isOpen(kind: RDIStateMachineKind.Type): Bool =
    substateReg === Substate.sRespond && pendingKindReg === kind
  val disabledOpen = isOpen(RDIStateMachineKind.disabled)
  val linkResetOpen = isOpen(RDIStateMachineKind.linkReset)
  io.downRequestOpen := disabledOpen || linkResetOpen
  val unansweredReg = RegInit(RDIState.reset)
  val unanswered = WireDefault(unansweredReg)
  when(io.forget && disabledOpen) {
    unanswered := RDIState.disabled
  }.elsewhen(
    io.forget && linkResetOpen && unansweredReg === RDIState.reset
  ) {
    unanswered := RDIState.linkReset
  }
  val followDue = !io.abort && unanswered =/= RDIState.reset &&
    (io.currentState === RDIState.reset ||
      io.currentState === RDIState.linkReset &&
      unanswered === RDIState.disabled)
  unansweredReg := Mux(followDue, unanswered, RDIState.reset)
  io.follows := followDue && exitGranted
  io.followState := unanswered
  io.busy := substateReg =/= Substate.sIdle || followDue
  io.disableDue := io.currentState === RDIState.linkReset &&
    (io.sbLaneIo.rx.valid && rxIsReqDisabled || disabledOpen ||
      unanswered === RDIState.disabled)

  // Training waits, or this request would take the next Link down
  io.downMovePending := unanswered =/= RDIState.reset

  // Requires lp_state_req Active on this RDI first
  val canAcceptActiveFromReset =
    (io.currentState === RDIState.reset) &&
      io.rdi.plWakeAck && io.activeEntryReady &&
      (io.rdi.lpStateReq === RDIStateReq.active)

  // Always PMNAK, sent after 1 us in any state. The rest of the 2 us is for the
  // Adapter's packets ahead of it, so no other word of ours starts meanwhile.
  val pmResponsePending = substateReg === Substate.sRespond &&
    isPmKind(pendingKindReg)
  io.pmAnswerOpen := pmResponsePending && !sbMsgExchanger.sent
  val pmResponseCount = RegInit(0.U(log2Ceil(sbParams.pmNakFloorCycles).W))
  val pmFloorMet = pmResponseCount === (sbParams.pmNakFloorCycles - 1).U
  when(!pmResponsePending) {
    pmResponseCount := 0.U
  }.elsewhen(!pmFloorMet) {
    pmResponseCount := pmResponseCount + 1.U
  }

  val rspPattern = WireDefault(0.U(sbParams.sbNodeMsgWidth.W))
  val canSendResponse = WireDefault(true.B)

  switch(pendingKindReg) {
    is(RDIStateMachineKind.active) {
      rspPattern := PhyLinkMsg.create(SBM.LINKMGMT_RDI_RSP_ACTIVE)
      when(io.currentState === RDIState.reset) {
        canSendResponse := canAcceptActiveFromReset
      }.elsewhen(io.currentState === RDIState.retrain) {
        // The same in Retrain, after the training
        canSendResponse := io.activeEntryReady &&
          (io.rdi.lpStateReq === RDIStateReq.active)
      }.elsewhen(
        (io.currentState === RDIState.linkReset) ||
          (io.currentState === RDIState.disabled)
      ) {
        // Active can't be entered from here
        canSendResponse := false.B
      }
    }
    is(RDIStateMachineKind.pmL1, RDIStateMachineKind.pmL2) {
      rspPattern := PhyLinkMsg.create(SBM.LINKMGMT_RDI_RSP_PMNAK)
      canSendResponse := pmFloorMet
    }
    is(RDIStateMachineKind.linkReset) {
      rspPattern := PhyLinkMsg.create(SBM.LINKMGMT_RDI_RSP_LINKRESET)
      canSendResponse := exitGranted
    }
    is(RDIStateMachineKind.linkError) {
      rspPattern := PhyLinkMsg.create(SBM.LINKMGMT_RDI_RSP_LINKERROR)
    }
    is(RDIStateMachineKind.retrain) {
      rspPattern := PhyLinkMsg.create(SBM.LINKMGMT_RDI_RSP_RETRAIN)

      // Stalls on both sides ensure that no word is left in the data path
      canSendResponse := exitGranted
    }
    is(RDIStateMachineKind.disabled) {
      rspPattern := PhyLinkMsg.create(SBM.LINKMGMT_RDI_RSP_DISABLE)
      canSendResponse := exitGranted
    }
  }

  // ===========================================================================
  // State update
  // ===========================================================================
  // Requests without an answer still have to be taken from the sideband
  val sinkRequest = io.sbLaneIo.rx.valid &&
    (rxIsReqActive || rxIsReqL1 || rxIsReqL2 || rxIsReqLinkReset ||
      rxIsReqRetrain || rxIsReqDisabled)

  when(io.abort) {
    io.sbLaneIo.rx.ready := substateReg === Substate.sIdle && sinkRequest
    substateReg := Substate.sIdle
    pendingKindReg := RDIStateMachineKind.none
  }.elsewhen(preemptForLinkError) {
    io.sbLaneIo.rx.ready := true.B
    pendingKindReg := RDIStateMachineKind.linkError
    pendingTargetReg := RDIState.linkError
    substateReg := Substate.sRespond
  }.elsewhen(
    (io.forget || io.currentState === RDIState.linkError) &&
      !sbMsgExchanger.sent && !io.linkErrorResponsePending
  ) {
    // In LinkError a new request gets no answer and is no error. A response
    // that was already sent still causes its change.
    io.sbLaneIo.rx.ready := io.currentState === RDIState.linkError &&
      sinkRequest
    substateReg := Substate.sIdle
    pendingKindReg := RDIStateMachineKind.none
  }.otherwise {
    switch(substateReg) {
      is(Substate.sIdle) {
        io.sbLaneIo.rx.ready := io.currentState === RDIState.linkError &&
          sinkRequest

        // Answered even if the change isn't allowed from here
        when(
          io.sbLaneIo.rx.valid &&
            io.currentState =/= RDIState.linkError
        ) {
          when(rxIsReqActive) {
            io.sbLaneIo.rx.ready := true.B
            pendingKindReg := RDIStateMachineKind.active
            pendingTargetReg := RDIState.active
            substateReg := Substate.sRespond
          }.elsewhen(rxIsReqL1) {
            io.sbLaneIo.rx.ready := true.B
            pendingKindReg := RDIStateMachineKind.pmL1
            substateReg := Substate.sRespond
          }.elsewhen(rxIsReqL2) {
            io.sbLaneIo.rx.ready := true.B
            pendingKindReg := RDIStateMachineKind.pmL2
            substateReg := Substate.sRespond
          }.elsewhen(rxIsReqLinkReset) {
            io.sbLaneIo.rx.ready := true.B
            pendingKindReg := RDIStateMachineKind.linkReset
            pendingTargetReg := RDIState.linkReset
            substateReg := Substate.sRespond
          }.elsewhen(rxIsReqRetrain) {
            io.sbLaneIo.rx.ready := true.B
            pendingKindReg := RDIStateMachineKind.retrain
            pendingTargetReg := RDIState.retrain
            substateReg := Substate.sRespond
          }.elsewhen(rxIsReqDisabled) {
            io.sbLaneIo.rx.ready := true.B
            pendingKindReg := RDIStateMachineKind.disabled
            pendingTargetReg := RDIState.disabled
            substateReg := Substate.sRespond
          }
        }
      }
      is(Substate.sRespond) {
        sbMsgExchanger.io.req.valid := canSendResponse
        sbMsgExchanger.io.req.bits := rspPattern

        when(sbMsgExchanger.sent) {
          // PMNAK doesn't change the state
          io.transitionDone := !isPmKind(pendingKindReg)
          io.targetState := pendingTargetReg
          substateReg := Substate.sIdle
          pendingKindReg := RDIStateMachineKind.none
        }
      }
    }
  }
}

package edu.berkeley.cs.uciedigital.rdi

import chisel3._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.{SidebandParams, UcieTiming}
import edu.berkeley.cs.uciedigital.sideband._
import edu.berkeley.cs.uciedigital.utils.ResetRRArbiter

/** Physical Layer's side of RDI, driven by the state of link training. All of
  * it runs on the control clock.
  *
  *   - Active ends only once pl_trdy is low and the receive side is shut, so no
  *     word is cut and none arrives after the change. `trdyOpen` and `rxShut`
  *     have to follow, or RDI stays in Active.
  *   - pl_inband_pres is high from LINKINIT until the Link goes down. Each
  *     change comes with a clock request, as the Adapter's clock may be off.
  *   - Adapter that doesn't complete a handshake takes RDI to LinkError.
  */
class RDIController(sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val rdi = new Bundle {
      val lpStateReq = Input(RDIStateReq())
      val lpWakeReq = Input(Bool())
      val lpClkAck = Input(Bool())
      val lpStallAck = Input(Bool())
      val plWakeAck = Output(Bool())
      val plClkReq = Output(Bool())
      val plStallReq = Output(Bool())
      val plStateSts = Output(RDIState())
      val plInbandPres = Output(Bool())
    }

    val sbLaneIo = new SidebandLaneIO(sbParams)
    val ltsmState = Input(LTState())

    // In RESET, or in TRAINERROR entered from RESET
    val sidebandDown = Input(Bool())

    // RDI still has to follow a request from the last Link, and training waits
    // for it
    val downMovePending = Output(Bool())

    // Sideband takes no new word of the PHY until PMNAK has left
    val pmAnswerOpen = Output(Bool())

    val doRdiBringup = Input(Bool())
    val trainingTimeout = Input(Bool())
    val internalLinkError = Input(Bool())

    val internalRetrainRequest = Input(Bool())
    val linkErrorHold = Input(Bool())
    val internalReset = Input(Bool())

    val cfgSidebandActive = Input(Bool())
    val sbTxCount = Input(new SidebandTxCount)
    val plPhyInRecenter = Input(Bool())

    val ungateClocks = Output(Bool())
    val handshakeTimedOut = Output(Bool())

    // Also restarts the timer of the training state that waits for the answer
    val stallRspReceived = Output(Bool())
    val cfgClockReady = Output(Bool())
    val remoteLinkErrorRequest = Output(Bool())
    val remoteOnlyLinkError = Output(Bool())
    val liveLinkTimeout = Output(Bool())

    // Pulse for each handshake that the Adapter didn't complete
    val adapterTimeout = Output(Bool())

    val stallDrain = Output(Bool())
    val trdyEnable = Output(Bool())
    val trdyOpen = Input(Bool())

    // Shuts the receive side for an exit from Active, answered by `rxShut`
    val rxHold = Output(Bool())

    // LinkError comes next, so no more words may leave
    val txHold = Output(Bool())
    val rxShut = Input(Bool())

    // Tells the chip to take no more words. It rises on the edge that can cut
    // one and falls in the next Active. A reset sets it too, so a training
    // always lies between its rise and its fall.
    val rxDrop = Output(Bool())

    val handshakeTimeout = Input(UInt(UcieTiming.timerWidth.W))
    val linkErrorMin = Input(UInt(UcieTiming.timerWidth.W))
  })

  val wakeResponder = Module(new ReqAckResponder())
  val rdiStateMachine = Module(new RDIStateMachine(sbParams))
  val requestFilter = Module(new RDIRequestFilter())
  val stallRequester = Module(new StallRequester)
  val clockRequester = Module(new ReqAckRequester(hasTimeout = true))
  val txArbiter =
    Module(new ResetRRArbiter(chiselTypeOf(io.sbLaneIo.tx.bits), 2))

  // lclk is never gated, so the ack only follows the request
  wakeResponder.io.req := io.rdi.lpWakeReq
  wakeResponder.io.ctrl.clocksUngatedAndStable := true.B
  io.rdi.plWakeAck := wakeResponder.io.ack
  io.ungateClocks := wakeResponder.io.ctrl.ungateClocks

  val currentState = rdiStateMachine.io.rdi.plStateSts

  requestFilter.io.plStateSts := currentState
  requestFilter.io.lpStateReq := io.rdi.lpStateReq
  val effectiveLpStateReq = requestFilter.io.effectiveStateReq

  // ===========================================================================
  // Clock request
  // ===========================================================================
  val currentStateIsResetOrPm =
    (currentState === RDIState.reset) || (currentState === RDIState.activePmNak)
  val localStateTransitionRequested = effectiveLpStateReq =/= RDIStateReq.nop
  val mustHoldClocksUntilStateChanges =
    currentStateIsResetOrPm && localStateTransitionRequested

  val gatingForbiddenState =
    (currentState === RDIState.active) ||
      (currentState === RDIState.activePmNak) ||
      (currentState === RDIState.retrain) ||
      (currentState === RDIState.linkError)

  val inbandPresent = RegInit(false.B)
  when(
    (io.ltsmState === LTState.sRESET) || (io.ltsmState === LTState.sTRAINERROR)
  ) {
    inbandPresent := false.B
  }.elsewhen(
    (io.ltsmState === LTState.sLINKINIT) || (io.ltsmState === LTState.sACTIVE)
  ) {
    inbandPresent := true.B
  }

  // Adapter sees a change only through a clock handshake, so each needs
  // one, even if it was reversed meanwhile
  val presPrev = RegNext(inbandPresent, false.B)
  val presUnseen = RegInit(false.B)
  presUnseen := (presUnseen || (inbandPresent =/= presPrev)) &&
    !(clockRequester.io.req && io.rdi.lpClkAck)

  // The same for the start of a training, which can end before the handshake
  val recenterPrev = RegNext(io.plPhyInRecenter, false.B)
  val recenterUnseen = RegInit(false.B)
  recenterUnseen := (recenterUnseen ||
    (io.plPhyInRecenter && !recenterPrev)) &&
    !(clockRequester.io.req && io.rdi.lpClkAck)

  // Clock request comes before a LinkError that this side causes
  val linkErrorClockNeed = io.trainingTimeout || io.internalLinkError ||
    io.linkErrorHold || stallRequester.io.ctrl.timedOut
  val keepClockRequested =
    io.doRdiBringup ||
      (io.ltsmState === LTState.sLINKINIT) ||
      io.plPhyInRecenter ||
      gatingForbiddenState ||
      mustHoldClocksUntilStateChanges ||
      io.cfgSidebandActive ||
      linkErrorClockNeed ||
      presUnseen ||
      recenterUnseen ||
      rdiStateMachine.io.sidebandBusy

  clockRequester.io.ctrl.startHandshake := keepClockRequested
  clockRequester.io.ctrl.releaseReq := !keepClockRequested
  clockRequester.io.ack := io.rdi.lpClkAck
  clockRequester.io.timeout.foreach(_ := io.handshakeTimeout)
  io.rdi.plClkReq := clockRequester.io.req

  val inActiveOrPmNak = (currentState === RDIState.active) ||
    (currentState === RDIState.activePmNak)

  // Until lp_stallack is low again, only LinkError may start another change
  val stallOver = !stallRequester.io.req && !io.rdi.lpStallAck

  val activeBringupReady =
    (wakeResponder.io.ack || !io.rdi.lpWakeReq) &&
      (clockRequester.io.ctrl.doneHandshake || io.rdi.lpClkAck || !keepClockRequested)

  // In Reset, Active only starts the training. In Retrain it waits for
  // LINKINIT.
  rdiStateMachine.io.activeEntryReady := stallOver && Mux(
    currentState === RDIState.retrain,
    io.ltsmState === LTState.sLINKINIT,
    currentState =/= RDIState.reset || inbandPresent
  )
  rdiStateMachine.io.rdi.plWakeAck := activeBringupReady

  // ===========================================================================
  // Stall and data gates
  // ===========================================================================
  // The drain has its own timeout from the entry to LinkError, as the stall's
  // may have expired in Active
  val draining = (currentState === RDIState.linkError) &&
    stallRequester.io.ctrl.awaitingAck
  val drainExpired =
    PhyTimers.expired(PhyTimers.cyclesWaited(draining), io.handshakeTimeout)
  val drainWanted = draining && !drainExpired

  // Changes only once the transmit side has followed the last change. In
  // LinkError it drains the Adapter.
  val trdyWanted = inActiveOrPmNak && !stallRequester.io.ctrl.isStalled &&
    !rdiStateMachine.io.linkErrorDue || drainWanted
  val trdyEnable = RegInit(false.B)
  when(trdyEnable =/= trdyWanted && trdyEnable === io.trdyOpen) {
    trdyEnable := trdyWanted
  }
  io.trdyEnable := trdyEnable
  val trdyShut = !trdyEnable && !io.trdyOpen

  // Shuts last before RDI leaves Active. The remote's data has arrived by then,
  // as its request or response follows it.
  val rxHold = RegInit(false.B)
  when(!inActiveOrPmNak) {
    rxHold := false.B
  }.elsewhen(
    rdiStateMachine.io.exitReady || rdiStateMachine.io.linkErrorDue
  ) {
    rxHold := true.B
  }
  io.rxHold := rxHold

  // Timeout shuts the mainband one clock before the LTSM requests LinkError
  val rxDrop = RegInit(true.B)
  when(
    rdiStateMachine.io.linkErrorDue || currentState === RDIState.linkError ||
      inActiveOrPmNak && io.trainingTimeout
  ) {
    rxDrop := true.B
  }.elsewhen(currentState === RDIState.active) {
    rxDrop := false.B
  }
  io.rxDrop := rxDrop

  // Holds until both gates are shut, as a cause that is a pulse would otherwise
  // let the mainband start again with a word missing
  val txHold = RegInit(false.B)
  when(!inActiveOrPmNak) {
    txHold := false.B
  }.elsewhen(rdiStateMachine.io.linkErrorDue) {
    txHold := true.B
  }
  io.txHold := txHold
  rdiStateMachine.io.rxShut := rxHold && io.rxShut

  // Framing error is a pulse, so it is held while the stall comes first
  val internalRetrainPending = RegInit(false.B)
  when(!inActiveOrPmNak) {
    internalRetrainPending := false.B
  }.elsewhen(io.internalRetrainRequest) {
    internalRetrainPending := true.B
  }

  // Every exit from Active needs a stall, also one that the remote requests. It
  // then stays, even if the Adapter requests Active again.
  val holdUpperLayerStall =
    internalRetrainPending || rdiStateMachine.io.exitPending ||
      (inActiveOrPmNak &&
        ((effectiveLpStateReq === RDIStateReq.retrain) ||
          (effectiveLpStateReq === RDIStateReq.linkReset) ||
          (effectiveLpStateReq === RDIStateReq.disabled) ||
          (effectiveLpStateReq === RDIStateReq.l1) ||
          (effectiveLpStateReq === RDIStateReq.l2)))

  // Retrain request that LinkError replaced can still be pending for a clock
  stallRequester.io.ctrl.startStall := holdUpperLayerStall && inActiveOrPmNak &&
    !stallRequester.io.ctrl.isStalled

  // Physical Layer can always take data
  stallRequester.io.ctrl.downstreamStopped := false.B

  // Also ends in Active if no exit follows, after a PMNAK or a withdrawn
  // request
  stallRequester.io.ctrl.releaseStall := !holdUpperLayerStall && trdyShut &&
    !(inActiveOrPmNak && rdiStateMachine.io.exitLands)
  stallRequester.io.ack := io.rdi.lpStallAck
  stallRequester.io.timeout := io.handshakeTimeout
  io.rdi.plStallReq := stallRequester.io.req

  // pl_trdy drains the Adapter if a stall ends in LinkError
  io.stallDrain := (currentState === RDIState.linkError) &&
    stallRequester.io.ctrl.awaitingAck

  rdiStateMachine.io.rdi.lpStateReq := effectiveLpStateReq

  // pl_stallreq can't be withdrawn, so a missing ack leads to LinkError
  rdiStateMachine.io.internalLinkError :=
    io.internalLinkError || stallRequester.io.ctrl.timedOut ||
      clockRequester.io.ctrl.timedOut

  rdiStateMachine.io.internalRetrainRequest := internalRetrainPending

  val linkIsDown =
    (io.ltsmState === LTState.sRESET) || (io.ltsmState === LTState.sTRAINERROR)
  rdiStateMachine.io.mayExitActive :=
    stallRequester.io.ctrl.isStalled && trdyShut
  rdiStateMachine.io.trdyShut := trdyShut
  rdiStateMachine.io.mayLeaveReset := clockRequester.io.req

  // Waits until the old Link is down, or RDI could become Active on it. This
  // can take until the timeout of {TRAINERROR Entry req}.
  rdiStateMachine.io.mayLeaveLinkError :=
    clockRequester.io.ctrl.doneHandshake && trdyShut && stallOver &&
      linkIsDown && !inbandPresent

  rdiStateMachine.io.stallOver := stallOver
  rdiStateMachine.io.linkErrorHold := io.linkErrorHold
  rdiStateMachine.io.handshakeTimeout := io.handshakeTimeout
  rdiStateMachine.io.linkErrorMin := io.linkErrorMin
  rdiStateMachine.io.internalReset := io.internalReset

  // No handshake is needed
  rdiStateMachine.io.linkDownLocal := linkIsDown
  rdiStateMachine.io.sbTxCount := io.sbTxCount
  rdiStateMachine.io.sidebandDown := io.sidebandDown
  io.downMovePending := rdiStateMachine.io.downMovePending
  io.pmAnswerOpen := rdiStateMachine.io.pmAnswerOpen
  rdiStateMachine.io.linkTraining := io.plPhyInRecenter
  rdiStateMachine.io.sidebandTraining := io.ltsmState === LTState.sSBINIT

  val requesterSbLane = Wire(new SidebandLaneIO(sbParams))
  val responderSbLane = Wire(new SidebandLaneIO(sbParams))

  requesterSbLane.rx.valid := io.sbLaneIo.rx.valid
  requesterSbLane.rx.bits := io.sbLaneIo.rx.bits

  responderSbLane.rx.valid := io.sbLaneIo.rx.valid
  responderSbLane.rx.bits := io.sbLaneIo.rx.bits

  rdiStateMachine.io.requesterSbLaneIo <> requesterSbLane
  rdiStateMachine.io.responderSbLaneIo <> responderSbLane

  io.sbLaneIo.rx.ready := requesterSbLane.rx.ready || responderSbLane.rx.ready

  // Word that is already offered stays when PMNAK is due, or repeated
  // requests could block it forever. Others wait.
  val requesterTx = txArbiter.io.in(0)
  requesterTx <> requesterSbLane.tx
  val isOnOffer = RegNext(requesterTx.valid && !requesterTx.ready, false.B)
  when(rdiStateMachine.io.pmAnswerOpen && !isOnOffer) {
    requesterTx.valid := false.B
    requesterSbLane.tx.ready := false.B
  }
  txArbiter.io.in(1) <> responderSbLane.tx
  io.sbLaneIo.tx <> txArbiter.io.out

  io.handshakeTimedOut := rdiStateMachine.io.handshakeTimedOut
  io.stallRspReceived := rdiStateMachine.io.stallRspReceived
  io.remoteLinkErrorRequest := rdiStateMachine.io.remoteLinkErrorRequest
  io.remoteOnlyLinkError := rdiStateMachine.io.remoteOnlyLinkError

  // Remote can't see this error, so the log has its own event
  val adapterTimeouts =
    Seq(stallRequester.io.ctrl.timedOut, clockRequester.io.ctrl.timedOut)
  io.adapterTimeout :=
    adapterTimeouts.map(t => t && !RegNext(t, false.B)).reduce(_ || _)

  // Timeout that takes a working Link down is fatal. The clock request can't
  // cause one, as RDI leaves Reset only after its ack.
  io.liveLinkTimeout :=
    (inActiveOrPmNak || (currentState === RDIState.retrain)) &&
      (rdiStateMachine.io.handshakeTimedOut ||
        stallRequester.io.ctrl.timedOut)

  // pl_cfg may change only while both are high, as the Adapter may gate its
  // clock once pl_clk_req falls
  io.cfgClockReady := clockRequester.io.req && io.rdi.lpClkAck
  io.rdi.plStateSts := currentState
  io.rdi.plInbandPres := inbandPresent
}

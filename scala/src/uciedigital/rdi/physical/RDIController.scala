/*
  The RDI controller of the Logical PHY. It drives RDI from the link training
  state.
 */

package edu.berkeley.cs.uciedigital.rdi

import edu.berkeley.cs.uciedigital.sideband._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.utils.ResetRRArbiter
import chisel3._
import chisel3.util._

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
    val doRdiBringup = Input(Bool())
    val trainingTimeout = Input(Bool())
    val internalLinkError = Input(Bool())
    val internalRetrainRequest = Input(Bool())
    val linkErrorHold = Input(Bool())
    val internalReset = Input(Bool())
    val cfgSidebandActive = Input(Bool())
    val plPhyInRecenter = Input(Bool())
    val ungateClocks = Output(Bool())
    val handshakeTimedOut = Output(Bool())
    val cfgClockReady = Output(Bool())
    val remoteLinkErrorRequest = Output(Bool())
    val remoteOnlyLinkError = Output(Bool())
    val liveLinkTimeout = Output(Bool())
    val stallDrain = Output(Bool())
  })

  // ===========================================================================
  // Modules
  // ===========================================================================
  val wakeResponder = Module(new ReqAckResponder())
  val rdiStateMachine = Module(new RDIStateMachine(sbParams))
  val requestFilter = Module(new RDIRequestFilter())
  val stallRequester = Module(
    new StallRequester(sbParams.stallTimeoutCycles)
  )
  val clockRequester = Module(
    new ReqAckRequester(Some(sbParams.clockHandshakeTimeoutCycles))
  )
  val txArbiter =
    Module(new ResetRRArbiter(chiselTypeOf(io.sbLaneIo.tx.bits), 2))

  // ===========================================================================
  // Wake handshake and request filter
  // ===========================================================================
  // lclk is never gated here, so the ack only stages the request and turns
  // it around. The mainband clocks have nothing to do with it.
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

  // Clock gating is allowed only in Reset, LinkReset, Disabled and PM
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

  // The Adapter must see each pl_inband_pres change, which it does once a clock
  // handshake completes after it. A change and its undo are both owed, as a
  // Link that went down must be seen to.
  val presPrev = RegNext(inbandPresent, false.B)
  val presUnseen = RegInit(false.B)
  presUnseen := (presUnseen || (inbandPresent =/= presPrev)) &&
    !(clockRequester.io.req && io.rdi.lpClkAck)

  // The request must be up before an undirected LinkError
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
      rdiStateMachine.io.sidebandBusy

  clockRequester.io.ctrl.startHandshake := keepClockRequested
  clockRequester.io.ctrl.releaseReq := !keepClockRequested
  clockRequester.io.ack := io.rdi.lpClkAck
  io.rdi.plClkReq := clockRequester.io.req

  // ===========================================================================
  // Active bring up
  // ===========================================================================
  // Every rule of Active applies to Active.PMNAK. Our Adapter never requests
  // PM, but another Adapter may.
  val inActiveOrPmNak = (currentState === RDIState.active) ||
    (currentState === RDIState.activePmNak)

  val activeBringupReady =
    (wakeResponder.io.ack || !io.rdi.lpWakeReq) &&
      (clockRequester.io.ctrl.doneHandshake || io.rdi.lpClkAck || !keepClockRequested)

  // Before presence in Reset, an Active request only triggers training. Out of
  // Retrain, it waits for LINKINIT.
  rdiStateMachine.io.activeEntryReady := Mux(
    currentState === RDIState.retrain,
    io.ltsmState === LTState.sLINKINIT,
    currentState =/= RDIState.reset || inbandPresent
  )
  rdiStateMachine.io.rdi.plWakeAck := activeBringupReady

  // ===========================================================================
  // Stall request
  // ===========================================================================
  // The framing error trigger lasts one cycle and the stall comes first, so
  // hold it until RDI leaves Active
  val internalRetrainPending = RegInit(false.B)
  when(!inActiveOrPmNak) {
    internalRetrainPending := false.B
  }.elsewhen(io.internalRetrainRequest) {
    internalRetrainPending := true.B
  }

  // A remote Retrain, LinkReset or Disable needs the same stall. So does an
  // exit of ours already under way, even if the Adapter has since asked for
  // Active out of Active.PMNAK.
  val holdUpperLayerStall =
    internalRetrainPending || rdiStateMachine.io.exitPending ||
      (inActiveOrPmNak &&
        ((effectiveLpStateReq === RDIStateReq.retrain) ||
          (effectiveLpStateReq === RDIStateReq.linkReset) ||
          (effectiveLpStateReq === RDIStateReq.disabled) ||
          (effectiveLpStateReq === RDIStateReq.l1) ||
          (effectiveLpStateReq === RDIStateReq.l2)))

  stallRequester.io.ctrl.startStall := holdUpperLayerStall && !stallRequester.io.ctrl.isStalled

  // The Physical Layer has no layer below it to quiesce
  stallRequester.io.ctrl.downstreamQuiesced := false.B

  // Test Active only here. Entering Active.PMNAK ends a PM entry, and the stall
  // must end with it.
  stallRequester.io.ctrl.releaseStall :=
    !holdUpperLayerStall && (currentState =/= RDIState.active)
  stallRequester.io.ack := io.rdi.lpStallAck
  io.rdi.plStallReq := stallRequester.io.req

  // pl_trdy drains the Adapter while a stall finishes in LinkError
  io.stallDrain := (currentState === RDIState.linkError) &&
    stallRequester.io.ctrl.awaitingAck

  // ===========================================================================
  // State machine inputs
  // ===========================================================================
  rdiStateMachine.io.rdi.lpStateReq := effectiveLpStateReq

  // pl_stallreq can't be withdrawn on a timer, so a timeout takes a stalled
  // Active exit to LinkError
  rdiStateMachine.io.internalLinkError :=
    io.internalLinkError || stallRequester.io.ctrl.timedOut ||
      clockRequester.io.ctrl.timedOut

  rdiStateMachine.io.internalRetrainRequest := internalRetrainPending

  // The stall is mandatory on every Active exit but LinkError
  rdiStateMachine.io.mayExitActive := stallRequester.io.ctrl.isStalled
  // Once up, the request stays up while the state machine is busy, so through
  // the move out of Reset
  rdiStateMachine.io.mayLeaveReset := clockRequester.io.req
  // A LinkError entered as the request rose waits for lp_clk_ack before it
  // ends. LinkError never gates, so always waiting costs nothing.
  rdiStateMachine.io.mayLeaveLinkError := clockRequester.io.ctrl.doneHandshake
  rdiStateMachine.io.linkErrorHold := io.linkErrorHold
  rdiStateMachine.io.internalReset := io.internalReset

  // A Link that is down and not training skips the handshake
  rdiStateMachine.io.linkDownLocal :=
    (io.ltsmState === LTState.sRESET) || (io.ltsmState === LTState.sTRAINERROR)
  rdiStateMachine.io.sidebandTraining := io.ltsmState === LTState.sSBINIT

  // ===========================================================================
  // Sideband
  // ===========================================================================
  val requesterSbLane = Wire(new SidebandLaneIO(sbParams))
  val responderSbLane = Wire(new SidebandLaneIO(sbParams))

  requesterSbLane.rx.valid := io.sbLaneIo.rx.valid
  requesterSbLane.rx.bits := io.sbLaneIo.rx.bits

  responderSbLane.rx.valid := io.sbLaneIo.rx.valid
  responderSbLane.rx.bits := io.sbLaneIo.rx.bits

  rdiStateMachine.io.requesterSbLaneIo <> requesterSbLane
  rdiStateMachine.io.responderSbLaneIo <> responderSbLane

  io.sbLaneIo.rx.ready := requesterSbLane.rx.ready || responderSbLane.rx.ready

  txArbiter.io.in(0) <> requesterSbLane.tx
  txArbiter.io.in(1) <> responderSbLane.tx
  io.sbLaneIo.tx <> txArbiter.io.out

  // ===========================================================================
  // Outputs
  // ===========================================================================
  io.handshakeTimedOut := rdiStateMachine.io.handshakeTimedOut
  io.remoteLinkErrorRequest := rdiStateMachine.io.remoteLinkErrorRequest
  io.remoteOnlyLinkError := rdiStateMachine.io.remoteOnlyLinkError

  // A Physical Layer timeout that takes an up Link down escalates
  io.liveLinkTimeout :=
    (inActiveOrPmNak || (currentState === RDIState.retrain)) &&
      (rdiStateMachine.io.handshakeTimedOut ||
        stallRequester.io.ctrl.timedOut)

  // pl_cfg may move only after lp_clk_ack
  io.cfgClockReady := clockRequester.io.ctrl.doneHandshake || io.rdi.lpClkAck
  io.rdi.plStateSts := currentState
  io.rdi.plInbandPres := inbandPresent
}

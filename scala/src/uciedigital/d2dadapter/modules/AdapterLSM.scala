package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.{FdiParams, RdiParams, SidebandParams}
import edu.berkeley.cs.uciedigital.fdi._
import edu.berkeley.cs.uciedigital.rdi._
import edu.berkeley.cs.uciedigital.sideband._

/** Adapter's link state machine. It moves FDI, asks RDI to follow and agrees on
  * each move with the remote's Adapter.
  *
  *   - If RDI goes down, FDI follows without a handshake.
  *   - Request for LinkReset or Disabled waits while the Link trains, as the
  *     remote has to be told.
  *   - L1 and L2 are answered with Active.PMNAK, and RDI is never asked for
  *     them.
  *
  * Remote's messages and RDI's state have to arrive with the same delay, or a
  * message of the last Link counts for the next. `rx_path_shut` has to follow
  * `rx_path_wanted`, or FDI can leave Active only for LinkError.
  */
class AdapterLSM(
    val fdiParams: FdiParams,
    val rdiParams: RdiParams,
    val sbParams: SidebandParams,
    val flits: FlitParams = FlitParams()
) extends Module {
  val io = IO(new AdapterLSMIO(fdiParams, rdiParams, sbParams, flits))

  val fsm = Module(new FdiStateMachine(sbParams))
  val initSM = Module(new AdapterInitSM(sbParams, flits))
  val requester = Module(new AdapterLSMRequester(sbParams))
  val responder = Module(new AdapterLSMResponder(sbParams, flits.built))
  val parity = Option.when(flits.built)(
    Module(new ParityNegotiation(sbParams, rdiParams.nBytes))
  )
  val rdiRequest = Module(new RdiStateRequestSM())
  val rxActive = Module(new FdiRxActiveRequester())

  val state = fsm.io.plStateSts
  val statePrev = RegNext(state, FDIState.reset)
  val rdiActive = io.rdi_pl_state_sts === RDIState.active
  val lsmDown = state === FDIState.linkReset ||
    state === FDIState.disabled || state === FDIState.linkError

  // With RDI down the remote can't be reached, so no message leaves, and RDI's
  // state alone moves the LSM
  val rdiPrev = RegNext(io.rdi_pl_state_sts, RDIState.reset)
  val rdiDown = io.rdi_pl_state_sts === RDIState.linkReset ||
    io.rdi_pl_state_sts === RDIState.disabled ||
    io.rdi_pl_state_sts === RDIState.linkError
  val rdiUp = !rdiDown && io.rdi_pl_state_sts =/= RDIState.reset

  // First cycle after a down state. From LinkReset to Disabled the LSM
  // stays down, and our request stays open.
  val leftDownState = !lsmDown && RegNext(lsmDown, false.B)

  // RDI went down and the LSM still has to follow, even if RDI is back in Reset
  val linkEnding = RegInit(false.B)
  when(lsmDown) {
    linkEnding := false.B
  }.elsewhen(rdiDown && io.rdi_pl_state_sts =/= rdiPrev) {
    linkEnding := true.B
  }

  // Messages arrive here later than RDI's state, so an event on RDI that voids
  // earlier messages is delayed by the same time
  def heldForRx(event: Bool): Bool =
    (1 to D2DSidebandModuleIO.pinDelay)
      .map(ShiftRegister(event, _, false.B, true.B))
      .foldLeft(event)(_ || _)
  val remoteDown = heldForRx(rdiDown)
  val linkUntrained = heldForRx(!io.rdi_pl_inband_pres)

  // Judged by RDI's state when the request was on the pins, as without a Link
  // it is from an old one. Before pl_inband_pres only LinkReset and Disabled
  // can be new, as the remote's RDI isn't Active yet. In a down state the pin
  // has already fallen while earlier messages still arrive.
  def asOnPins(there: Bool, atReset: Bool): Bool =
    ShiftRegister(there, D2DSidebandModuleIO.pinDelay, atReset, true.B)
  responder.io.linkDown := asOnPins(rdiDown, false.B)
  responder.io.noLink := asOnPins(
    rdiIs(RDIState.reset) && !io.rdi_pl_inband_pres &&
      !io.rdi_pl_phyinrecenter,
    true.B
  )
  val linkResetLeftOpen = responder.io.linkResetLeftOpen
  val disableLeftOpen = responder.io.disableLeftOpen

  // Active.PMNAK follows the rules of Active
  val inActiveColumn =
    state === FDIState.active || state === FDIState.activePmNak

  // Only asks for a Retrain. The LSM moves with RDI's.
  val retrainRequest =
    io.fdi_lp_state_req === FDIStateReq.retrain || io.sw_retrain
  val retrainStatus = io.rdi_pl_state_sts === RDIState.retrain
  val plAsksL1 = io.fdi_lp_state_req === FDIStateReq.l1
  val plAsksL2 = io.fdi_lp_state_req === FDIStateReq.l2

  // ===========================================================================
  // Protocol Layer requests
  // ===========================================================================
  // Active needs a NOP before it, which can come before pl_inband_pres
  val fdiNopSeen = RegInit(false.B)
  val nopNow = io.fdi_lp_state_req === FDIStateReq.nop &&
    (state === FDIState.reset || state === FDIState.retrain)
  when(state =/= statePrev) {
    fdiNopSeen := nopNow
  }.elsewhen(nopNow) {
    fdiNopSeen := true.B
  }

  // In the first cycle of a state the flag still shows the NOP of the last one
  val nopFirst = fdiNopSeen && state === statePrev
  val nopToActive = nopFirst && io.fdi_lp_state_req === FDIStateReq.active
  val activeReqEdgeReg = RegInit(false.B)
  when(nopToActive) {
    activeReqEdgeReg := true.B
  }.elsewhen(state === FDIState.active || lsmDown) {
    activeReqEdgeReg := false.B
  }

  // In Reset, LinkReset and Disabled need a NOP before them. From Active the
  // level is enough.
  val linkResetTrackable = state === FDIState.reset || inActiveColumn ||
    state === FDIState.retrain || state === FDIState.l1 ||
    state === FDIState.l2
  val disableTrackable = linkResetTrackable || state === FDIState.linkReset
  val fdiReqLinkReset = RegInit(false.B)
  val fdiReqDisable = RegInit(false.B)

  val linkResetAsked = Mux(
    state === FDIState.reset,
    io.fdi_lp_state_req === FDIStateReq.linkReset && nopFirst,
    io.fdi_lp_state_req === FDIStateReq.linkReset
  )
  val disableAsked = Mux(
    state === FDIState.reset,
    io.fdi_lp_state_req === FDIStateReq.disabled && nopFirst,
    io.fdi_lp_state_req === FDIStateReq.disabled
  )
  when(!linkResetTrackable || leftDownState) {
    fdiReqLinkReset := false.B
  }.elsewhen(linkResetAsked) {
    fdiReqLinkReset := true.B
  }
  when(!disableTrackable || leftDownState) {
    fdiReqDisable := false.B
  }.elsewhen(disableAsked) {
    fdiReqDisable := true.B
  }

  // ===========================================================================
  // Down state agreement
  // ===========================================================================
  // RDI's LinkReset and Disabled also take the LSM there. By the edge, as RDI's
  // level can still hold when the LSM is back in Reset.
  def rdiIs(s: RDIState.Type): Bool = io.rdi_pl_state_sts === s
  val takeLinkReset = rdiIs(RDIState.linkReset) &&
    rdiPrev =/= RDIState.linkReset && !fsm.io.linkResetAgreed &&
    !fsm.io.disabledAgreed
  val takeDisable = rdiIs(RDIState.disabled) &&
    rdiPrev =/= RDIState.disabled && !fsm.io.disabledAgreed

  // RDI's LinkError ends both. If the remote then takes RDI down again, the LSM
  // still has to enter that state by way of Reset.
  val rdiInLinkError = rdiIs(RDIState.linkError)
  val rdiLinkResetPending = RegInit(false.B)
  val rdiDisablePending = RegInit(false.B)
  when(
    state === FDIState.linkReset || state === FDIState.disabled ||
      rdiInLinkError
  ) {
    rdiLinkResetPending := false.B
  }.elsewhen(takeLinkReset) {
    rdiLinkResetPending := true.B
  }
  when(state === FDIState.disabled || rdiInLinkError) {
    rdiDisablePending := false.B
  }.elsewhen(takeDisable) {
    rdiDisablePending := true.B
  }
  val askLinkReset = fdiReqLinkReset || rdiLinkResetPending
  val askDisable = fdiReqDisable || rdiDisablePending

  // Request during training waits, as the remote has to be told, or this side
  // would go down alone. A down state still due from the last Link doesn't
  // wait. A failed training ends in LinkError.
  val linkComing = state === FDIState.reset && !linkEnding &&
    rdiIs(RDIState.reset) &&
    (io.rdi_pl_phyinrecenter || io.rdi_pl_inband_pres)
  val linkResetAlone = !rdiUp &&
    (rdiLinkResetPending || (fdiReqLinkReset && !linkComing))
  val disableAlone = !rdiUp &&
    (rdiDisablePending || (fdiReqDisable && !linkComing))

  // With RDI up, both sides agree through a handshake. Without a Link, any open
  // request counts as agreed. Disabled goes before LinkReset.
  def rose(x: Bool): Bool = x && !RegNext(x, false.B)
  val disableDue = takeDisable || askDisable || fsm.io.disabledAgreed
  val answeredLinkReset = rose(responder.io.sentRspLinkReset)
  val answeredDisable = rose(responder.io.sentRspDisable)
  val agreeLinkReset = !lsmDown && !leftDownState && (
    answeredLinkReset || rose(requester.io.rcvdRspLinkReset) ||
      (!disableDue && (linkResetAlone ||
        linkResetLeftOpen))
  )

  // No answer can leave while RDI is in Reset, so the LSM enters Disabled
  // without it
  val disableUnanswered = state === FDIState.linkReset && !rdiUp &&
    responder.io.peerReqDisable
  val agreeDisabled = (!lsmDown || state === FDIState.linkReset) && (
    disableLeftOpen || disableUnanswered || !leftDownState && (
      answeredDisable || rose(requester.io.rcvdRspDisable) || disableAlone
    )
  )

  // After its stall, a PHY may leave Active or stay in it. FDI stays stalled
  // until that is clear, as it can't start a stall once RDI is in Retrain. A
  // PHY that stays in Active raises pl_trdy.
  val rdiLeaving = RegInit(false.B)
  io.rdi_tx_ask := rdiLeaving && rdiActive &&
    !io.rdi_pl_stallreq && !io.rdi_lp_stallack
  when(!rdiActive) {
    rdiLeaving := false.B
  }.elsewhen(rose(io.rdi_pl_stallreq)) {
    rdiLeaving := true.B
  }.elsewhen(io.rdi_tx_ask && io.rdi_tx_answered) {
    rdiLeaving := false.B
  }

  // No word may leave under lp_stallack, so FDI waits for the end of RDI's
  // stall
  val rdiStalling =
    io.rdi_pl_stallreq || io.rdi_lp_stallack || rdiLeaving
  val activeEntryDone = responder.io.sentRspActive &&
    requester.io.rcvdRspActive && !rdiStalling

  fsm.io.lpStateReq := io.fdi_lp_state_req
  fsm.io.lpLinkError := io.fdi_lp_linkerror
  fsm.io.internalLinkError := io.internal_linkerror
  fsm.io.rdiPlStateSts := io.rdi_pl_state_sts
  fsm.io.rxDeactive := rxActive.io.rxDeactive
  val stallDone = fsm.io.stallReq && io.linkmgmt_stalldone
  fsm.io.stallDone := stallDone
  fsm.io.stallBegun := io.linkmgmt_stallbegun
  fsm.io.txShut := io.tx_path_shut
  fsm.io.stallOver := io.linkmgmt_stallover
  fsm.io.exchangeDone := initSM.io.fdiPlInbandPres
  fsm.io.activeEntryDone := activeEntryDone
  fsm.io.agreeLinkReset := agreeLinkReset
  fsm.io.agreeDisabled := agreeDisabled
  fsm.io.disableDue := disableDue
  fsm.io.downRequestOut := requester.io.downRequestOut
  fsm.io.activeReqEdge := activeReqEdgeReg
  fsm.io.stallTrigger := io.rdi_pl_stallreq || rdiLeaving || io.sw_retrain ||
    askLinkReset || askDisable ||
    responder.io.peerReqLinkReset || responder.io.peerReqDisable

  // L1 and L2 aren't built, so a request gets Active.PMNAK. The remote isn't
  // asked, as it could agree. Its own requests get PMNAK from the responder.
  fsm.io.pmNak := state === FDIState.active && (plAsksL1 || plAsksL2)
  fsm.io.pmAgree := false.B
  fsm.io.pmAgreeL2 := false.B
  requester.io.reqL1 := false.B
  requester.io.reqL2 := false.B
  requester.io.peerAskedPm := false.B
  fsm.io.peerReqActive := responder.io.peerReqActive

  // pl_inband_pres may still belong to the Link that just went down
  initSM.io.rdiPlInbandPres := io.rdi_pl_inband_pres &&
    (rdiUp || rdiIs(RDIState.reset))
  initSM.io.rdiActive := rdiActive
  initSM.io.fdiClocksOn := io.fdi_clocks_on
  initSM.io.transitionToActive := activeReqEdgeReg
  initSM.io.peerReqActive := responder.io.peerReqActive
  initSM.io.fdiActive := state === FDIState.active
  initSM.io.advCapPayload := io.adv_cap_payload
  initSM.io.flit.zip(io.flit).foreach { case (sm, lsm) => sm <> lsm }

  // Every new Link comes after a down state and needs a new exchange. A Retrain
  // keeps the old one.
  initSM.io.restart := lsmDown && state =/= statePrev
  initSM.io.hold := lsmDown
  initSM.io.remoteDown := remoteDown || linkUntrained
  initSM.io.rdiUp := rdiUp

  // Exit from L2 needs no new exchange
  initSM.io.resumeFdiBringup :=
    state === FDIState.reset && statePrev === FDIState.l2

  // ===========================================================================
  // Sideband
  // ===========================================================================
  requester.io.activeAllowed := rdiActive
  requester.io.downAllowed := rdiUp && !leftDownState
  responder.io.activeAllowed := rdiActive
  responder.io.downAllowed := rdiUp && !leftDownState
  initSM.io.txAllowed := rdiActive

  // Each Active Entry needs a new handshake, which starts again when RDI leaves
  // Active and ends with a down state. A request that has left stays open until
  // its response arrives or RDI is down.
  requester.io.clearActive := !rdiActive || lsmDown
  requester.io.activeLost := !rdiUp
  requester.io.lsmDown := lsmDown

  // Once LinkReset or Disabled is agreed, the timeouts for Active must not turn
  // it into LinkError. Our answer counts as soon as it is queued, as nothing
  // removes it, and the remote's even in the cycle in which a timeout expires.
  val goesDown = lsmDown || responder.io.answersDown ||
    agreeLinkReset || agreeDisabled ||
    fsm.io.linkResetAgreed || fsm.io.disabledAgreed
  val activeTimesEnd = goesDown || requester.io.rspDownComes
  requester.io.goesDown := goesDown
  initSM.io.goesDown := activeTimesEnd

  val rdiEntersRetrain = retrainStatus && rdiPrev =/= RDIState.retrain
  requester.io.retrainStarts := rdiEntersRetrain
  responder.io.retrainStarts := rdiEntersRetrain

  // Remote doesn't repeat its request after a Retrain, so our answer counts
  // until the LSM has been in Active. The next Retrain ends that.
  val rdiBack = RegInit(true.B)
  when(inActiveColumn) {
    rdiBack := false.B
  }.elsewhen(rdiActive) {
    rdiBack := true.B
  }
  val activeAnswerOver = state === FDIState.retrain && !rdiBack && !rdiActive
  responder.io.activeAnswerOver := activeAnswerOver
  responder.io.clearActive := remoteDown || linkUntrained

  // No response can come once RDI is down, so our request doesn't time out
  requester.io.clearDown := leftDownState || !rdiUp

  // Handshakes for power management and parity continue through a Retrain and
  // end with their Link. A request before the next Link is trained is from the
  // old one.
  requester.io.clearPm := state === FDIState.linkError || !rdiUp
  responder.io.clearPending := state === FDIState.linkError || remoteDown ||
    linkUntrained

  requester.io.rx.valid := io.sb_rcv.valid
  requester.io.rx.bits := io.sb_rcv.bits
  responder.io.rx.valid := io.sb_rcv.valid
  responder.io.rx.bits := io.sb_rcv.bits
  initSM.io.rx.valid := io.sb_rcv.valid
  initSM.io.rx.bits := io.sb_rcv.bits

  // Exit from power management needs no NOP before Active
  val pmExit = state === FDIState.l1 || state === FDIState.l2 ||
    (state === FDIState.retrain && fsm.io.retrainFromPm)
  requester.io.reqActive := io.fdi_lp_state_req === FDIStateReq.active && (
    pmExit || (activeReqEdgeReg &&
      ((state === FDIState.reset &&
        initSM.io.state === LinkInitState.FDI_BRINGUP) ||
        state === FDIState.retrain))
  )

  requester.io.reqLinkReset := askLinkReset && !lsmDown &&
    !fsm.io.linkResetAgreed
  requester.io.reqDisable := askDisable &&
    (!lsmDown || state === FDIState.linkReset) && !fsm.io.disabledAgreed

  // Our flits are finished first, as the remote may stop its Acks after the
  // request
  io.retry.foreach { retry =>
    when(inActiveColumn && !retry.drained) {
      requester.io.reqLinkReset := false.B
      requester.io.reqDisable := false.B
    }
  }

  // Register, to break the path from the stall logic to the sideband
  val stallAcked = RegNext(stallDone, false.B)

  responder.io.rxActiveReady :=
    io.parity.foldLeft(rxActive.io.rxActive)(_ && _.rxOpens)

  initSM.io.timeoutCycles := io.timeoutCycles
  requester.io.timeoutCycles := io.timeoutCycles

  // Only Active and Active.PMNAK need a stall
  responder.io.fdiStallDone := !inActiveColumn || stallAcked
  responder.io.lsmState := state

  // Responses go first, as each completes a request of the remote
  io.sb_snd.valid := responder.io.tx.valid || requester.io.tx.valid ||
    initSM.io.tx.valid || parity.map(_.io.tx.valid).getOrElse(false.B)
  io.sb_snd.bits := Mux(
    responder.io.tx.valid,
    responder.io.tx.bits,
    Mux(
      requester.io.tx.valid,
      requester.io.tx.bits,
      parity.foldLeft(initSM.io.tx.bits)((rest, p) =>
        Mux(p.io.tx.valid, p.io.tx.bits, rest)
      )
    )
  )
  responder.io.tx.rdy := io.sb_rdy
  requester.io.tx.rdy := io.sb_rdy && !responder.io.tx.valid
  def turn = io.sb_rdy && !responder.io.tx.valid && !requester.io.tx.valid
  initSM.io.tx.rdy := parity.foldLeft(turn)(_ && !_.io.tx.valid)
  parity.foreach(_.io.tx.rdy := turn)
  for (
    tx <- Seq(responder.io.tx, requester.io.tx, initSM.io.tx) ++
      parity.map(_.io.tx)
  ) {
    tx.left := io.sb_left
    tx.dropped := !io.rdi_pl_inband_pres
    tx.next := io.sb_next
  }
  io.sb_drop := responder.io.tx.drop || requester.io.tx.drop ||
    initSM.io.tx.drop || parity.map(_.io.tx.drop).getOrElse(false.B)

  // Remote can send words after our answer, so the receiver stays open
  // until RDI leaves Active, the remote answers or the timeout expires. A stall
  // of RDI doesn't end this, as it can also lead to a Retrain.
  val rspHold = RegInit(false.B)
  val rspHoldExpired = RegInit(false.B)
  when(
    !inActiveColumn || !rdiActive || rspHoldExpired ||
      requester.io.rcvdRspLinkReset || requester.io.rcvdRspDisable
  ) {
    rspHold := false.B
  }.elsewhen(answeredLinkReset || answeredDisable) {
    rspHold := true.B
  }

  // Spec has no error code for this wait, so nothing is logged. The
  // register breaks a long path.
  rspHoldExpired := rspHold &&
    PhyTimers.expired(PhyTimers.cyclesWaited(rspHold), io.timeoutCycles)

  // Both Protocol Layers are already stalled for power management, so the
  // receiver shuts at once
  val rxQuiesce = fsm.io.linkErrorQuiesce || fsm.io.pmAgreed ||
    ((fsm.io.linkResetAgreed || fsm.io.disabledAgreed) && !rspHold)
  rxActive.io.enable := Mux(
    inActiveColumn,
    !(rxQuiesce || retrainStatus),
    !rxQuiesce && initSM.io.rxActiveReqEnable
  )

  // Only in Reset, Retrain or Active, as the spec forbids a rise in a down
  // state, which comes next once agreed
  rxActive.io.stateAllowsAssert := (state === FDIState.reset ||
    state === FDIState.retrain || state === FDIState.active) &&
    !fsm.io.linkResetAgreed && !fsm.io.disabledAgreed
  rxActive.io.lpRxActiveSts := io.fdi_lp_rx_active_sts
  rxActive.io.pathShut := io.rx_path_shut
  io.rx_path_wanted := rxActive.io.pathWanted

  // ===========================================================================
  // RDI state request
  // ===========================================================================
  // Holds until RDI shows Retrain, as the Protocol Layer may stop asking once
  // it is stalled. It ends with its Link.
  val linkOver = rdiDown || linkEnding
  val retrainHeld = RegInit(false.B)
  when(retrainStatus || linkOver || !inActiveColumn) {
    retrainHeld := false.B
  }.elsewhen(retrainRequest) {
    retrainHeld := true.B
  }

  // pl_inband_pres means that the format is settled, which the gates rely on
  io.retry.foreach { retry =>
    retry.answers := initSM.io.fdiPlInbandPres &&
      responder.io.sentRspActive && rdiActive && !rdiStalling &&
      (state === FDIState.reset || state === FDIState.retrain)
    retry.stallForDown := !rdiStalling && !retrainRequest && !retrainHeld
    retry.remoteDone := fsm.io.linkResetAgreed || fsm.io.disabledAgreed ||
      responder.io.peerReqLinkReset || responder.io.peerReqDisable
  }

  parity.zip(io.parity).foreach { case (sm, lsm) =>
    sm.io.regs := lsm.regs
    sm.io.timeoutCycles := io.timeoutCycles
    sm.io.hasFlits := io.param_exch_success && io.flit.get.format.isFlit
    sm.io.inRetrain := retrainStatus
    sm.io.retrainStarts := rdiEntersRetrain
    sm.io.linkOver := linkOver || lsmDown || io.rdi_pl_state_sts ===
      RDIState.reset
    sm.io.goesDown := activeTimesEnd
    sm.io.rx.valid := io.sb_rcv.valid
    sm.io.rx.bits := io.sb_rcv.bits
    responder.io.parity.get <> sm.io.answer
    lsm.mainband <> sm.io.mainband
    lsm.nakReceived := sm.io.nakReceived
  }

  val rdiDesired = WireDefault(RDIStateReq.nop)
  switch(state) {
    is(FDIState.reset) {
      when(initSM.io.wantRdiActive) { rdiDesired := RDIStateReq.active }
    }
    is(FDIState.active, FDIState.activePmNak) {
      // Only while RDI is Active. It can't be asked to leave Retrain, and in
      // other states the LSM is about to follow it.
      when(rdiActive) {
        rdiDesired := Mux(
          (retrainRequest && !linkOver) || retrainHeld,
          RDIStateReq.retrain,
          RDIStateReq.active
        )
      }
    }
    is(FDIState.retrain) {
      when(activeReqEdgeReg) { rdiDesired := RDIStateReq.active }
    }

    // RdiStateRequestSM adds the NOP if RDI goes to Retrain
    is(FDIState.l1, FDIState.l2) {
      rdiDesired := RDIStateReq.active
    }
    is(FDIState.linkError) {
      when(fsm.io.linkErrorRecoveryReady) { rdiDesired := RDIStateReq.active }
    }

    // NOP afterwards, so an RDI that returns to Reset isn't asked back
    is(FDIState.disabled) {
      rdiDesired := Mux(fsm.io.rdiDone, RDIStateReq.nop, RDIStateReq.disabled)
    }
    is(FDIState.linkReset) {
      rdiDesired := Mux(fsm.io.rdiDone, RDIStateReq.nop, RDIStateReq.linkReset)
    }
  }

  // Retry starts before FDI is Active, so it can also fail before that
  io.retry.foreach { retry =>
    when(
      retry.retrain && rdiActive &&
        (state === FDIState.reset || state === FDIState.retrain)
    ) {
      rdiDesired := RDIStateReq.retrain
    }
  }

  // Active would take RDI out of LinkReset or Disabled, so it waits until the
  // LSM has entered the down state that is due
  val owesDownState = linkEnding || takeLinkReset || takeDisable ||
    rdiLinkResetPending || rdiDisablePending || fsm.io.linkResetAgreed ||
    fsm.io.disabledAgreed || linkResetLeftOpen || disableLeftOpen
  when(!rdiUp && !lsmDown && owesDownState) {
    rdiDesired := RDIStateReq.nop
  }

  // Active waits until parity is negotiated and the last flit has ended
  rdiRequest.io.desired := parity.zip(io.parity).foldLeft(rdiDesired) {
    case (desired, (sm, lsm)) =>
      Mux(
        (sm.io.holdsRetrain || lsm.rxFlushes) && desired === RDIStateReq.active,
        RDIStateReq.nop,
        desired
      )
  }
  rdiRequest.io.plStateSts := io.rdi_pl_state_sts

  // High until FDI enters Active or LinkError. It doesn't rise for a Link that
  // went down as the exchange ended.
  val inbandPresReg = RegInit(false.B)
  when(state === FDIState.reset) {
    inbandPresReg := initSM.io.fdiPlInbandPres &&
      (inbandPresReg || (rdiUp && !linkEnding))
  }.elsewhen(
    state === FDIState.linkError || state === FDIState.disabled ||
      state === FDIState.linkReset
  ) {
    inbandPresReg := false.B
  }.otherwise {
    inbandPresReg := true.B
  }

  io.fdi_pl_state_sts := state
  io.fdi_pl_rx_active_req := rxActive.io.plRxActiveReq

  // Low at once in these states, as FDI can be in one for a single clock
  io.fdi_pl_inband_pres := inbandPresReg && state =/= FDIState.linkError &&
    state =/= FDIState.disabled && state =/= FDIState.linkReset
  io.rdi_lp_linkerror := fsm.io.rdiLpLinkError
  io.rdi_lp_state_req := rdiRequest.io.lpStateReq
  io.linkmgmt_stallreq := fsm.io.stallReq
  io.link_state := state
  io.link_ending := linkEnding

  // RDI can be up for the next Link before the LSM has followed
  io.param_exch_success := initSM.io.paramExchSuccess && !linkOver
  io.adv_cap_sent := initSM.io.advCapSent
  io.invalid_param_exchange := initSM.io.invalidParamExchange

  // Error code 0011b means that the remote answered our Active request but
  // didn't send its own within 8 ms. A Stall restarts the time. A late request
  // from the old Link also counts as received.
  val peerActiveComes = io.sb_rcv.valid &&
    AdapterLinkMsg.isRegular(io.sb_rcv.bits, SBM.LINKMGMT_ADAPTER0_REQ_ACTIVE)
  val peerActiveCame = RegInit(false.B)
  peerActiveCame := (peerActiveCame &&
    !(activeAnswerOver && responder.io.sentRspActive) || peerActiveComes) &&
    !remoteDown && (rdiActive || !linkUntrained)

  // Stall after our answer doesn't extend the time
  val peerActiveStalled = io.sb_rcv.valid && (
    AdapterLinkMsg.isStall(
      io.sb_rcv.bits,
      SBM.LINKMGMT_ADAPTER0_REQ_ACTIVE
    ) || !requester.io.rcvdRspActive && AdapterLinkMsg.isStall(
      io.sb_rcv.bits,
      SBM.LINKMGMT_ADAPTER0_RSP_ACTIVE
    )
  )
  val peerActiveWaiting = requester.io.leftReqActive && !peerActiveCame &&
    rdiActive && !peerActiveStalled && !activeTimesEnd
  val peerActiveTimer = PhyTimers.cyclesWaited(peerActiveWaiting)
  val activeEntryTimeout = peerActiveWaiting && requester.io.rcvdRspActive &&
    PhyTimers.expired(peerActiveTimer, io.timeoutCycles)

  // Order only selects the logged reason
  val exchangeTimeout =
    parity.foldLeft(initSM.io.paramExchTimeout)(_ || _.io.timeout)
  io.timeout.valid := exchangeTimeout || requester.io.timeout ||
    activeEntryTimeout
  io.timeout.bits.enc := Mux(
    exchangeTimeout,
    "b0001".U,
    Mux(requester.io.timeout, "b0010".U, "b0011".U)
  )
  io.timeout.bits.lsmResponse := Mux(
    requester.io.timeout,
    MuxLookup(requester.io.outstanding.asUInt, 0.U)(
      Seq(
        AdapterLSMRequest.active.asUInt -> "b001".U(3.W),
        AdapterLSMRequest.linkReset.asUInt -> "b100".U(3.W),
        AdapterLSMRequest.disable.asUInt -> "b101".U(3.W),
        AdapterLSMRequest.l1.asUInt -> "b010".U(3.W),
        AdapterLSMRequest.l2.asUInt -> "b011".U(3.W)
      )
    ),
    Mux(activeEntryTimeout, "b001".U(3.W), 0.U(3.W))
  )
}

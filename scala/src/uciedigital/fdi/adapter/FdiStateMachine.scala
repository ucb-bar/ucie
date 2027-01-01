package edu.berkeley.cs.uciedigital.fdi

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.SidebandParams
import edu.berkeley.cs.uciedigital.fdi._
import edu.berkeley.cs.uciedigital.rdi._

/** Adapter's state on FDI, which drives pl_state_sts.
  *
  *   - Active ends only once the receiver is shut and the stall is done, so no
  *     word is cut. LinkError only waits until pl_trdy is shut.
  *   - If RDI goes down, the state follows. An agreed LinkReset or Disabled is
  *     kept until it is entered.
  *   - LinkError lasts for its minimum time and until all causes are gone.
  *   - L1 and L2 are never entered.
  *
  * Next move waits until lp_stallack is low again, with the Adapter's timeout
  * as the limit.
  */
class FdiStateMachine(val sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val lpStateReq = Input(FDIStateReq())
    val lpLinkError = Input(Bool())
    val internalLinkError = Input(Bool())
    val plStateSts = Output(FDIState())

    val rdiPlStateSts = Input(RDIState())
    val rdiLpLinkError = Output(Bool())

    val rxDeactive = Input(Bool())
    val stallDone = Input(Bool())
    val stallBegun = Input(Bool())
    val stallOver = Input(Bool())

    // RDI's pl_trdy no longer reaches FDI
    val txShut = Input(Bool())

    val exchangeDone = Input(Bool())
    val activeEntryDone = Input(Bool())
    val agreeLinkReset = Input(Bool())
    val agreeDisabled = Input(Bool())

    // LSM still has to enter Disabled
    val disableDue = Input(Bool())

    // Our own request for LinkReset or Disabled is still open
    val downRequestOut = Input(Bool())

    val activeReqEdge = Input(Bool())
    val stallTrigger = Input(Bool())
    val pmNak = Input(Bool())
    val pmAgree = Input(Bool())
    val pmAgreeL2 = Input(Bool())
    val peerReqActive = Input(Bool())

    val stallReq = Output(Bool())
    val linkResetAgreed = Output(Bool())
    val disabledAgreed = Output(Bool())
    val rdiDone = Output(Bool())
    val linkErrorQuiesce = Output(Bool())
    val linkErrorRecoveryReady = Output(Bool())
    val pmAgreed = Output(Bool())
    val retrainFromPm = Output(Bool())
  })

  val stateReg = RegInit(FDIState.reset)
  val nextState = WireDefault(stateReg)
  stateReg := nextState
  val rdiLpLinkErrorReg = RegInit(false.B)

  // Both Adapters enter an agreed state, even if RDI leaves Active before
  val linkResetAgreed = RegInit(false.B)
  val disabledAgreed = RegInit(false.B)
  val stallReqReg = RegInit(false.B)
  io.plStateSts := stateReg
  io.rdiLpLinkError := io.lpLinkError || rdiLpLinkErrorReg

  val linkErrorPhySts = io.rdiPlStateSts === RDIState.linkError

  // LSM follows RDI into LinkError. This doesn't wait for `rxDeactive`,
  // only for pl_trdy to shut, which takes a few clocks with a separate transmit
  // clock.
  val inActiveColumn = stateReg === FDIState.active ||
    stateReg === FDIState.activePmNak
  val linkErrorWaits = RegInit(false.B)
  val linkErrorEntry = linkErrorPhySts || linkErrorWaits
  linkErrorWaits := linkErrorEntry && inActiveColumn && !io.txShut

  // Request alone doesn't shut the receiver, as words can arrive until RDI
  // shows LinkError
  io.linkErrorQuiesce := stateReg === FDIState.linkError || linkErrorEntry

  val rdiActive = io.rdiPlStateSts === RDIState.active
  val retrainPhySts = io.rdiPlStateSts === RDIState.retrain

  // Starts the stall. The LSM moves once RDI shows Retrain.
  val retrainRequested = io.lpStateReq === FDIStateReq.retrain

  // ===========================================================================
  // LinkError
  // ===========================================================================
  // Causes can be a pulse, so they are held until RDI shows LinkError
  when(io.rdiPlStateSts === RDIState.linkError) {
    rdiLpLinkErrorReg := false.B
  }.elsewhen(io.internalLinkError || io.lpLinkError) {
    rdiLpLinkErrorReg := true.B
  }

  val residencyWidth =
    math.max(1, log2Ceil(sbParams.linkErrorMinResidencyCycles))
  val linkErrorCount = RegInit(0.U(residencyWidth.W))
  val residencyDone = if (sbParams.linkErrorMinResidencyCycles == 1) {
    true.B
  } else {
    linkErrorCount === (sbParams.linkErrorMinResidencyCycles - 1).U
  }
  when(stateReg =/= FDIState.linkError) {
    linkErrorCount := 0.U
  }.elsewhen(!residencyDone) {
    linkErrorCount := linkErrorCount + 1.U
  }

  val linkErrorSourcesClear =
    !io.lpLinkError && !io.internalLinkError && !rdiLpLinkErrorReg

  // Counts only after the minimum time, as a request from before the error has
  // fallen by then. A new error clears it.
  val linkErrorActiveReqPendingReg = RegInit(false.B)
  when(
    stateReg =/= FDIState.linkError || !linkErrorPhySts ||
      !linkErrorSourcesClear
  ) {
    linkErrorActiveReqPendingReg := false.B
  }.elsewhen(residencyDone && io.lpStateReq === FDIStateReq.active) {
    linkErrorActiveReqPendingReg := true.B
  }

  // RDI follows into LinkReset and Disabled even from Reset, or a PHY would
  // train on the remote's pattern. Stored, as RDI's level can still hold when
  // FDI is back in Reset.
  val rdiInReset = io.rdiPlStateSts === RDIState.reset
  val rdiInLinkReset = io.rdiPlStateSts === RDIState.linkReset
  val rdiInDisabled = io.rdiPlStateSts === RDIState.disabled
  val inLinkReset = stateReg === FDIState.linkReset
  val inDisabled = stateReg === FDIState.disabled
  val leavesDown =
    (inLinkReset || inDisabled) && nextState === FDIState.reset
  def visited(there: Bool): Bool = {
    val seen = RegInit(false.B)
    when(leavesDown || !(there || rdiInReset)) {
      seen := false.B
    }.elsewhen(there && !RegNext(there, false.B)) {
      seen := true.B
    }
    seen
  }
  val linkResetVisited = visited(rdiInLinkReset)
  val disabledVisited = visited(rdiInDisabled)

  // Spec ends these states only after "all necessary actions", which
  // include RDI's. RDI is done while it shows the state, or once it is back in
  // Reset.
  io.rdiDone := Mux(
    inDisabled,
    rdiInDisabled || rdiInReset && disabledVisited,
    rdiInLinkReset || rdiInReset && linkResetVisited ||
      rdiInDisabled && !io.disableDue
  )

  // RDI has been back in Reset, even if it has left again for a training. If it
  // is in LinkError again, FDI stays.
  val rdiResetSeenReg = RegInit(false.B)
  when(stateReg =/= FDIState.linkError || linkErrorPhySts) {
    rdiResetSeenReg := false.B
  }.elsewhen(rdiInReset) {
    rdiResetSeenReg := true.B
  }
  val linkErrorResetExitReady = residencyDone && linkErrorSourcesClear &&
    io.rxDeactive && !linkErrorPhySts && (rdiResetSeenReg || rdiInReset)

  // RDI may be asked to leave LinkError
  io.linkErrorRecoveryReady := residencyDone && linkErrorSourcesClear &&
    (linkErrorActiveReqPendingReg || io.lpStateReq === FDIStateReq.active) &&
    io.rxDeactive && linkErrorPhySts

  // Raw Format needs a stall for every exit from Active. pl_stallreq can't fall
  // before its ack, even in LinkError. A stall that hasn't begun by then is
  // dropped, or it would start in a state with nothing to stall.
  when(
    inActiveColumn &&
      (linkResetAgreed || disabledAgreed || retrainPhySts ||
        retrainRequested || io.stallTrigger)
  ) {
    stallReqReg := true.B
  }.elsewhen(io.stallDone || !inActiveColumn && !io.stallBegun) {
    stallReqReg := false.B
  }
  io.stallReq := stallReqReg && (inActiveColumn || io.stallBegun)

  // Unused, as L1 and L2 are never agreed
  val pmAgreed = RegInit(false.B)
  val pmAgreedL2 = RegInit(false.B)
  when(io.pmAgree && stateReg === FDIState.active) {
    pmAgreed := true.B
    pmAgreedL2 := io.pmAgreeL2
  }
  when(stateReg =/= FDIState.active) {
    pmAgreed := false.B
  }
  io.pmAgreed := pmAgreed

  // After L1 a Retrain may end with a request for Active that is already high
  val retrainFromPm = RegInit(false.B)
  when(stateReg === FDIState.l1) {
    retrainFromPm := true.B
  }.elsewhen(stateReg =/= FDIState.retrain) {
    retrainFromPm := false.B
  }
  io.retrainFromPm := retrainFromPm

  // ===========================================================================
  // State transitions
  // ===========================================================================
  // The next move waits until lp_stallack is low. Only LinkError doesn't.

  // Receiver may already be open for the next Active, so it shuts first
  def goDown(): Unit = {
    when(io.rxDeactive && io.stallOver) {
      nextState := Mux(disabledAgreed, FDIState.disabled, FDIState.linkReset)
    }
  }

  switch(stateReg) {
    is(FDIState.reset) {
      when(linkErrorEntry) {
        nextState := FDIState.linkError
      }.elsewhen(disabledAgreed || linkResetAgreed) {
        goDown()
      }.elsewhen(io.exchangeDone && io.activeEntryDone && rdiActive) {
        nextState := FDIState.active
      }
    }
    is(FDIState.active) {
      when(linkErrorEntry) {
        when(io.txShut) { nextState := FDIState.linkError }
      }.elsewhen(disabledAgreed && io.rxDeactive && io.stallDone) {
        nextState := FDIState.disabled
      }.elsewhen(linkResetAgreed && io.rxDeactive && io.stallDone) {
        nextState := FDIState.linkReset
      }.elsewhen(retrainPhySts && io.rxDeactive && io.stallDone) {
        nextState := FDIState.retrain
      }.elsewhen(pmAgreed && io.rxDeactive && io.stallDone) {
        nextState := Mux(pmAgreedL2, FDIState.l2, FDIState.l1)
      }.elsewhen(io.pmNak) {
        nextState := FDIState.activePmNak
      }
    }
    is(FDIState.activePmNak) {
      // Same rules as in Active. A request for Active returns there without a
      // message.
      when(linkErrorEntry) {
        when(io.txShut) { nextState := FDIState.linkError }
      }.elsewhen(disabledAgreed && io.rxDeactive && io.stallDone) {
        nextState := FDIState.disabled
      }.elsewhen(linkResetAgreed && io.rxDeactive && io.stallDone) {
        nextState := FDIState.linkReset
      }.elsewhen(retrainPhySts && io.rxDeactive && io.stallDone) {
        nextState := FDIState.retrain
      }.elsewhen(io.lpStateReq === FDIStateReq.active) {
        nextState := FDIState.active
      }
    }

    // Remote's request for Active leads from L1 to Retrain and from L2 to
    // Reset
    is(FDIState.l1) {
      when(linkErrorEntry) {
        nextState := FDIState.linkError
      }.elsewhen(disabledAgreed) {
        nextState := FDIState.disabled
      }.elsewhen(linkResetAgreed) {
        nextState := FDIState.linkReset
      }.elsewhen(io.peerReqActive) {
        nextState := FDIState.retrain
      }
    }
    is(FDIState.l2) {
      when(linkErrorEntry) {
        nextState := FDIState.linkError
      }.elsewhen(disabledAgreed) {
        nextState := FDIState.disabled
      }.elsewhen(linkResetAgreed) {
        nextState := FDIState.linkReset
      }.elsewhen(io.peerReqActive) {
        nextState := FDIState.reset
      }
    }
    is(FDIState.retrain) {
      when(linkErrorEntry) {
        nextState := FDIState.linkError
      }.elsewhen(disabledAgreed || linkResetAgreed) {
        goDown()
      }.elsewhen(
        rdiActive && io.activeEntryDone && io.stallOver && (
          io.activeReqEdge ||
            (retrainFromPm && io.lpStateReq === FDIStateReq.active)
        )
      ) {
        // Also waits for a PM response that is still due
        nextState := FDIState.active
      }
    }
    is(FDIState.linkError) {
      when(linkErrorResetExitReady && io.stallOver) {
        nextState := FDIState.reset
      }
    }
    is(FDIState.disabled) {
      when(linkErrorEntry) {
        nextState := FDIState.linkError
      }.elsewhen(
        io.lpStateReq === FDIStateReq.active && io.rdiDone &&
          !io.downRequestOut && io.stallOver
      ) {
        // NOP is ignored here
        nextState := FDIState.reset
      }
    }
    is(FDIState.linkReset) {
      when(linkErrorEntry) {
        nextState := FDIState.linkError
      }.elsewhen(disabledAgreed && io.rxDeactive && io.stallOver) {
        nextState := FDIState.disabled
      }.elsewhen(
        io.lpStateReq === FDIStateReq.active && io.rdiDone &&
          !io.downRequestOut && !io.disableDue && !io.agreeDisabled &&
          io.stallOver
      ) {
        // NOP is ignored here. Disabled comes first, whether its message has
        // left or not.
        nextState := FDIState.reset
      }
    }
  }

  def entering(s: FDIState.Type): Bool = nextState === s && stateReg =/= s
  val inLinkError = stateReg === FDIState.linkError

  when(io.agreeLinkReset && !inLinkError) { linkResetAgreed := true.B }
  when(io.agreeDisabled && !inLinkError) { disabledAgreed := true.B }

  // After the sets, so that a clear has priority
  val agreementsEnd =
    entering(FDIState.linkError) || entering(FDIState.reset)
  when(
    entering(FDIState.linkReset) || entering(FDIState.disabled) ||
      agreementsEnd
  ) {
    linkResetAgreed := false.B
  }
  when(entering(FDIState.disabled) || agreementsEnd) {
    disabledAgreed := false.B
  }
  io.linkResetAgreed := linkResetAgreed
  io.disabledAgreed := disabledAgreed
}

package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.{
  AfeParams,
  SidebandParams,
  UcieTiming
}
import edu.berkeley.cs.uciedigital.rdi._
import edu.berkeley.cs.uciedigital.sideband._
import edu.berkeley.cs.uciedigital.utils.ResetRRArbiter

/** Link Training State Machine with its sub-state machines and test engines,
  * all on the control clock.
  *
  *   - Software's Start, a request of the Adapter or the remote's SBINIT
  *     pattern starts a training. A failed one is repeated as often as software
  *     allows. If all attempts fail and this side requested the training, RDI
  *     goes to LinkError.
  *   - Error goes to the remote through the TRAINERROR handshake. If the Link
  *     is up, RDI goes to LinkError first.
  *   - Settings are taken over only in RESET.
  *   - PHY has to answer every new rate and every change of the clock source.
  *     Otherwise the training waits in RESET or ends with the timeout of its
  *     state.
  */
class LinkTrainingSM(
    sbParams: SidebandParams,
    afeParams: AfeParams,
    retryW: Int
) extends Module {
  val io = IO(new Bundle {
    val pwrGood = Input(Bool())
    val retryTrainingAmt = Input(UInt(retryW.W))

    // MBINIT.REPAIRCLK passes without a test of the clock Lanes
    val repairClkBypass = Input(Bool())
    val localPhyParamSettings = Flipped(Valid(new PHYParamExchangeIO()))
    val linkTrainingParameters = new LinkOperationParameters()
    val swStartLinkTraining = Input(Bool())
    val phyInitControl = Input(UInt(3.W))
    val resumeTrainingPending = Input(Bool())
    val maxErrorThresholdPerLane = Input(UInt(16.W))
    val changeInRuntimeLinkCtrlRegsDetected = Input(Bool())
    val runtimeLinkCtrlBusyBit = Input(Bool())
    val runtimeRequestForRepair = Input(Bool())
    val runtimeLaneRepairId = Input(UInt(7.W))
    val injectStuckAt = Input(Bool())
    val linkOpParamOverride = Input(Bool())
    val remoteRxTerminated = Input(Bool())

    val ltState = Output(LTState())
    val currentState = Output(LTSMState())
    val trainingPaused = Output(Bool())
    val resumeTrainingDone = Output(Bool())
    val trainingTimedout = Output(Bool())
    val clearRuntimeLinkCtrlBusyBit = Output(Bool())
    val fatalTrainingError = Output(Bool())

    val fatalIsTimeout = Output(Bool())
    val forceRdiLinkError = Output(Bool())
    val sidebandDown = Output(Bool())
    val givenUp = Output(Bool())
    val doLaneReversal = Output(Bool())
    val negotiatedBy8 = Output(Bool())
    val stuckAtLaneMask = Output(UInt(afeParams.mbLanes.W))
    val currLocalTxFunctionalLanes = Input(UInt(3.W))
    val currRemoteTxFunctionalLanes = Input(UInt(3.W))
    val widthWrite = Output(new MainbandWidthWrite)
    val widthReset = Output(Bool())
    val initWidthCode = Input(UInt(3.W))
    val localTxFunctionalLanes = Output(UInt(3.W))
    val remoteTxFunctionalLanes = Output(UInt(3.W))
    val rxLaneMask = Output(UInt(16.W))
    val linkInitWidthCode = Output(UInt(3.W))
    val widthIsAsked = Output(Bool())

    // Lane codes are those of the current Link
    val widthSettled = Output(Bool())
    val negotiatedPhyParamSettings = Valid(new PHYParamExchangeIO())
    val remoteAdvertisedClockPhase = Output(UInt(1.W))
    val remoteEyeEdges = Valid(new EyeEdges)
    val rxClkCalSendFwClkPattern = Output(Bool())
    val rxClkCalSendTrkPattern = Output(Bool())

    // Last word that the PHY took has a running clock and Track
    val clockAndTrackRun = Input(Bool())
    val scramblerReset = Output(Bool())
    val recalInProgress = Output(Bool())
    val rxRecalCtrl = Input(new RxRecalCtrl)
    val rxRecalStatus = Output(new RxRecalStatus)

    // Wrong parity, or no valid source or destination for the Physical Layer,
    // in RAW mode
    val sbRawParityError = Output(Bool())
    val sbRawRouteError = Output(Bool())

    val rdi = new Bundle {
      val plStateSts = Input(RDIState())
      val lpStateReq = Input(RDIStateReq())

      // RDI is still going down for a request of the previous Link
      val downMovePending = Input(Bool())

      val stallRspReceived = Input(Bool())
      val doRdiBringup = Output(Bool())
    }

    val sbCtrlIo = new SidebandCtrlIO()
    val mbCtrlIo = new MainbandLaneCtrlIO(afeParams)
    val phyCtrlIo = new PhyCtrlIO()

    val phyTrainIo = Flipped(new PhyTrainIO(afeParams))

    val residencyTimeout = Input(UInt(LogPhyTrainerParams.residencyWidth.W))
    val handshakeTimeout = Input(UInt(UcieTiming.timerWidth.W))
    val resetMin = Input(UInt(UcieTiming.timerWidth.W))

    val sbLaneIo = new SidebandLaneIO(sbParams)

    val patternWriterIo = Flipped(new PatternWriterIO())
    val patternReaderIo = Flipped(new PatternReaderIO(afeParams.mbLanes))

    // Pattern of the last training is still being ended
    val patternStopping = Input(Bool())

    // Last words of a pattern may still be on their way to the PHY
    val patternSending = Input(Bool())
  })

  val mbSerializerRatio = afeParams.mbSerializerRatio

  val currentState = RegInit(LTState.sRESET)
  val nextState = WireInit(currentState)
  currentState := nextState

  val currentStateSpecific = WireDefault(LTSMState.sRESET)
  io.currentState := currentStateSpecific
  io.ltState := currentState

  // ===========================================================================
  // Timeouts
  // ===========================================================================
  val timeoutCycles = sbParams.trainingTimeoutCycles

  // Holds timeoutCycles itself, which log2Ceil alone doesn't for a power of
  // two, and any timeout that software sets
  val timeoutWidth =
    log2Ceil(timeoutCycles + 1) max LogPhyTrainerParams.residencyWidth
  val timeoutCounter = RegInit(0.U(timeoutWidth.W))
  val timeoutCntEn = Wire(Bool())
  val timeoutCntReset = Wire(Bool())
  val trainingTimedout = RegInit(
    false.B
  )

  // Only for the timeout of a state. An unanswered TRAINERROR handshake follows
  // from an earlier failure, which has its own cause.
  val stateTimedout = RegInit(false.B)
  val resetMinWait = RegInit(false.B)
  val substateTransitioning = Wire(Bool())

  // Stall restarts the timer only if it answers a request of ours, which the
  // sub-state machine that sent it detects, or RDI for its own
  val sbStallReceived = Wire(Bool())
  val trainErrorHandshakeTimedout = WireInit(false.B)

  // Last bit of the request has left the die
  val trainErrorReqSent = Wire(Bool())

  val trainingPaused = Wire(Bool())

  val triggerTrainErrorReq = WireInit(
    false.B
  )
  val waitTrainErrorResp = RegInit(
    false.B
  )

  val timedState = (currentState =/= LTState.sRESET) &&
    (currentState =/= LTState.sACTIVE) &&
    (currentState =/= LTState.sL1_L2) &&
    (currentState =/= LTState.sTRAINERROR)

  // 0 disables the timeout. If software sets it below the time already spent,
  // the state ends at once.
  val residencyHit = PhyTimers.expired(timeoutCounter, io.residencyTimeout)

  // Also measures the minimum time in RESET and the TRAINERROR handshake, which
  // a pause doesn't stop. Runs on after the timeout, so the time left is right
  // if software changes it.
  timeoutCntEn := !timeoutCounter.andR && ((!trainingPaused &&
    (timedState || (currentState === LTState.sRESET && !resetMinWait))) ||
    waitTrainErrorResp)

  // Restarts with every new sub-state, as each has its own timeout. The time of
  // the handshake starts when its request leaves, so the remote has all of it,
  // and nothing restarts it.
  substateTransitioning := false.B
  sbStallReceived := timedState && io.rdi.stallRspReceived
  timeoutCntReset := (nextState =/= currentState) || triggerTrainErrorReq ||
    (waitTrainErrorResp && !trainErrorReqSent) ||
    (!waitTrainErrorResp && (substateTransitioning || sbStallReceived))

  trainErrorHandshakeTimedout := waitTrainErrorResp &&
    PhyTimers.expired(timeoutCounter, io.handshakeTimeout)

  // Stored, as the counter restarts. TRAINERROR clears it, so that RDI can
  // leave LinkError.
  when(currentState === LTState.sTRAINERROR) {
    trainingTimedout := false.B
    stateTimedout := false.B
  }.elsewhen(timedState && !waitTrainErrorResp && residencyHit) {
    trainingTimedout := true.B
    stateTimedout := true.B
  }.elsewhen(trainErrorHandshakeTimedout) {
    trainingTimedout := true.B
  }

  when(timeoutCntReset) {
    timeoutCounter := 0.U
  }.otherwise {
    when(timeoutCntEn) {
      timeoutCounter := timeoutCounter + 1.U
    }
  }

  val enteringReset =
    (currentState =/= LTState.sRESET) && (nextState === LTState.sRESET)

  when(
    (timeoutCounter >= io.resetMin) && (currentState === LTState.sRESET)
  ) {
    resetMinWait := true.B
  }.elsewhen(enteringReset) {
    resetMinWait := false.B
  }

  val trainingRetryCounter = RegInit(0.U(retryW.W))
  val autoRetrain = Wire(Bool())
  val retryCounterEn = Wire(Bool())
  val retryAmtMax = RegInit(0.U(retryW.W))
  val trainingEpisodeActive = RegInit(false.B)
  val currentEpisodeIsLocal = RegInit(false.B)
  val fatalTrainingError = RegInit(false.B)
  val fatalTrainingSawLinkError = RegInit(false.B)
  val forceRdiLinkError = RegInit(false.B)

  val sbRxTxMode = WireDefault(SBRxTxMode.PACKET)

  io.trainingTimedout := trainingTimedout
  io.fatalTrainingError := fatalTrainingError

  // Holds as long as the fatal error, as the timeout itself is over when
  // software reads it
  val fatalIsTimeout = RegInit(false.B)
  when(!fatalTrainingError) {
    fatalIsTimeout := stateTimedout
  }
  io.fatalIsTimeout := fatalIsTimeout
  io.forceRdiLinkError := forceRdiLinkError

  io.sbCtrlIo.txEn := true.B
  io.sbCtrlIo.rxEn := true.B
  io.sbCtrlIo.rxTxMode := sbRxTxMode

  // Sideband receivers stay on in RESET, so only the entry resets them
  io.sbCtrlIo.sbReset := RegNext(enteringReset, false.B)

  // TRAINERROR from RESET keeps RAW mode, as the sideband was never
  // initialized. In PACKET mode the remote's SBINIT pattern would count as
  // damaged packets and take RDI to LinkError again.
  val errorFromReset = RegInit(false.B)
  when(currentState =/= nextState) {
    errorFromReset := (currentState === LTState.sRESET) &&
      (nextState === LTState.sTRAINERROR)
  }
  val sidebandDown = (currentState === LTState.sRESET) || errorFromReset
  io.sidebandDown := sidebandDown

  // Same from SBINIT, as words of our own pattern may still be queued and
  // those of the remote still arrive, and neither may be taken for a packet
  val errorFromSbinit = RegInit(false.B)
  when(currentState =/= nextState) {
    errorFromSbinit := (currentState === LTState.sSBINIT) &&
      (nextState === LTState.sTRAINERROR)
  }

  // Sideband transmitters are held low in this state
  io.sbCtrlIo.freezeAcceptingPackets := sidebandDown

  // 4 GT/s, the slowest rate
  val doFreqChange = WireInit(false.B)
  val newFreqSel = WireInit(SpeedMode.speed4)

  // Lock counts only once it refers to the requested rate
  val rateRequester = Module(new RateRequester)
  rateRequester.io.set.valid := doFreqChange || currentState === LTState.sRESET
  rateRequester.io.set.bits := Mux(doFreqChange, newFreqSel, SpeedMode.speed4)
  rateRequester.io.ack := io.phyCtrlIo.freqAck
  io.phyCtrlIo.freqSel := rateRequester.io.rate
  io.phyCtrlIo.freqReq := rateRequester.io.req
  val rateLocked = rateRequester.io.taken && io.phyCtrlIo.pllLock

  io.scramblerReset := false.B

  io.rdi.doRdiBringup := false.B

  // ===========================================================================
  // Training triggers
  // ===========================================================================
  // After LinkError, LinkReset or Disabled, a new training needs RDI in Reset
  // and a trigger from after that. A move to LinkError from one of the other
  // two counts as going down again.
  val rdiLinkError = io.rdi.plStateSts === RDIState.linkError
  val rdiDown = rdiLinkError ||
    (io.rdi.plStateSts === RDIState.linkReset) ||
    (io.rdi.plStateSts === RDIState.disabled)
  val rdiWentDown = (rdiDown && !RegNext(rdiDown, false.B)) ||
    (rdiLinkError && !RegNext(rdiLinkError, false.B))

  // Two consecutive iterations of the SBINIT pattern start a training
  val sbInitPatternCounter = RegInit(0.U(2.W))
  val remoteTriggerTraining = Wire(Bool())
  val sbInitClkPattern =
    PatternDefs.sbInitClock.U(64.W)
  remoteTriggerTraining := sbInitPatternCounter === 2.U

  val rdiTriggerTrainingWire = Wire(Bool())
  val rdiTriggerTraining = RegInit(false.B)

  // NOP counts only with RDI in Reset in the same clock. RDI applies the same
  // rule, so no training starts for a request that RDI ignores.
  val nopInReset = RegNext(
    (io.rdi.plStateSts === RDIState.reset) &&
      (io.rdi.lpStateReq === RDIStateReq.nop),
    false.B
  )
  rdiTriggerTrainingWire := (io.rdi.plStateSts === RDIState.reset) &&
    nopInReset && (io.rdi.lpStateReq === RDIStateReq.active)

  // Held until a training takes it, as the Adapter may return to NOP before.
  // RDI shows Reset during the whole training, so a trigger from this time
  // belongs to the current one.
  val trainingRuns = trainingEpisodeActive &&
    (currentState =/= LTState.sRESET) &&
    (currentState =/= LTState.sTRAINERROR)
  val trainingStarts = (currentState === LTState.sRESET) &&
    (nextState === LTState.sSBINIT)
  when(
    trainingStarts || (currentState === LTState.sACTIVE) || rdiWentDown
  ) {
    rdiTriggerTraining := false.B
  }.elsewhen(rdiTriggerTrainingWire && !trainingRuns) {
    rdiTriggerTraining := true.B
  }

  // Start stays set during the training, so each write counts for only one,
  // which takes it as it enters SBINIT. Until then the Start waits, also while
  // RDI is down.
  val swTriggerTraining = Wire(Bool())
  swTriggerTraining := io.swStartLinkTraining
  val startTaken = RegInit(false.B)
  startTaken := swTriggerTraining && (startTaken || trainingStarts)

  // Each trigger is evaluated separately, or one that arrives while another is
  // high would be lost
  val localTrainingTrigger = Wire(Bool())
  localTrainingTrigger := (swTriggerTraining && !startTaken) ||
    rdiTriggerTraining
  val freshTrainingTrigger = Wire(Bool())
  freshTrainingTrigger := localTrainingTrigger || remoteTriggerTraining

  // Only a Start has a special rule for a Link that is up, so its edge is
  // detected separately
  val prevSwTrigger = RegInit(false.B)
  prevSwTrigger := swTriggerTraining
  val freshSwStartTrigger = swTriggerTraining && !prevSwTrigger

  // Start while the Link is up takes it down for a full training
  val rdiUp = (io.rdi.plStateSts === RDIState.active) ||
    (io.rdi.plStateSts === RDIState.activePmNak) ||
    (io.rdi.plStateSts === RDIState.retrain)
  val liveStart = freshSwStartTrigger && rdiUp &&
    (currentState =/= LTState.sRESET) &&
    (currentState =/= LTState.sSBINIT) &&
    (currentState =/= LTState.sTRAINERROR)
  val liveStartPending = RegInit(false.B)
  when(
    (currentState === LTState.sRESET) ||
      (currentState === LTState.sTRAINERROR)
  ) {
    liveStartPending := false.B
  }.elsewhen(liveStart) {
    liveStartPending := true.B
  }

  // ===========================================================================
  // PHY parameters
  // ===========================================================================
  val localModuleId = RegInit(0.U(2.W))
  val localVoltageSwing = RegInit(0.U(5.W))
  val localMaxDataRate = RegInit(0.U(4.W))
  val localClockMode = RegInit(0.U(1.W))
  val localClockPhase = RegInit(0.U(1.W))
  val localUcieSx8 = RegInit(0.U(1.W))
  val localSbFeatExt = RegInit(0.U(1.W))
  val localTxAdjRuntime = RegInit(0.U(1.W))
  val localSettingsValid = RegInit(false.B)

  val remoteModuleId = RegInit(0.U(2.W))
  val negotiatedVoltageSwing = RegInit(0.U(5.W))
  val negotiatedMaxDataRate = RegInit(0.U(4.W))
  val negotiatedClockMode = RegInit(0.U(1.W))
  val negotiatedClockPhase = RegInit(0.U(1.W))
  val remoteAdvertisedClockPhase = RegInit(0.U(1.W))
  val negotiatedUcieSx8 = RegInit(0.U(1.W))
  val negotiatedSbFeatExt = RegInit(0.U(1.W))
  val negotiatedTxAdjRuntime = RegInit(0.U(1.W))
  val negotiatedSettingsValid = RegInit(false.B)

  // Taken over only in RESET, so a later write waits for the next training
  when(currentState === LTState.sRESET) {
    localSettingsValid := io.localPhyParamSettings.valid
    when(io.localPhyParamSettings.valid) {
      localModuleId := io.localPhyParamSettings.bits.moduleId
      localVoltageSwing := io.localPhyParamSettings.bits.voltageSwing
      localMaxDataRate := io.localPhyParamSettings.bits.maxDataRate
      localClockMode := io.localPhyParamSettings.bits.clockMode
      localClockPhase := io.localPhyParamSettings.bits.clockPhase
      localUcieSx8 := io.localPhyParamSettings.bits.ucieSx8
      localSbFeatExt := io.localPhyParamSettings.bits.sbFeatExt
      localTxAdjRuntime := io.localPhyParamSettings.bits.txAdjRuntime
    }
  }

  io.negotiatedPhyParamSettings.bits.moduleId := remoteModuleId
  io.negotiatedPhyParamSettings.bits.voltageSwing := negotiatedVoltageSwing
  io.negotiatedPhyParamSettings.bits.maxDataRate := negotiatedMaxDataRate
  io.negotiatedPhyParamSettings.bits.clockMode := negotiatedClockMode
  io.negotiatedPhyParamSettings.bits.clockPhase := negotiatedClockPhase
  io.remoteAdvertisedClockPhase := remoteAdvertisedClockPhase
  io.negotiatedPhyParamSettings.bits.ucieSx8 := negotiatedUcieSx8

  // Width is reduced only after PARAM, as the patterns before it need Lanes
  // 8 to 15 as well
  val negotiatedBy8 = negotiatedSettingsValid && negotiatedUcieSx8.asBool
  io.negotiatedBy8 := negotiatedBy8
  io.negotiatedPhyParamSettings.bits.sbFeatExt := negotiatedSbFeatExt
  io.negotiatedPhyParamSettings.bits.txAdjRuntime := negotiatedTxAdjRuntime
  io.negotiatedPhyParamSettings.valid := negotiatedSettingsValid

  // ===========================================================================
  // Sub-state machines
  // ===========================================================================
  // From nextState through a flop, which adds no delay and keeps glitches off
  // the asynchronous reset
  val ltsmInReset = RegInit(true.B)
  ltsmInReset := nextState === LTState.sRESET

  val subFsmModuleReset = (reset.asBool || ltsmInReset).asAsyncReset

  val sbInitSM = withReset(subFsmModuleReset) {
    Module(new SBInitSM(sbParams))
  }

  sbInitSM.io.fsmCtrl.start := false.B
  sbInitSM.io.txWordStarts := io.sbCtrlIo.txWordStarts
  sbInitSM.io.txIdle := io.sbCtrlIo.txIdle

  sbInitSM.io.requesterSbLaneIo.rx.valid := false.B
  sbInitSM.io.requesterSbLaneIo.rx.bits := 0.U.asTypeOf(
    chiselTypeOf(sbInitSM.io.requesterSbLaneIo.rx.bits)
  )
  sbInitSM.io.requesterSbLaneIo.tx.ready := false.B

  sbInitSM.io.responderSbLaneIo.rx.valid := false.B
  sbInitSM.io.responderSbLaneIo.rx.bits := 0.U.asTypeOf(
    chiselTypeOf(sbInitSM.io.responderSbLaneIo.rx.bits)
  )
  sbInitSM.io.responderSbLaneIo.tx.ready := false.B

  val mbInitSM = withReset(subFsmModuleReset) {
    Module(new MBInitSM(afeParams, sbParams))
  }

  // 011b and 100b need a Test and Compliance block, so they don't pause the
  // training
  val pauseAtMbInitParam = io.phyInitControl === 1.U
  val pauseAtMbTrainValVref = io.phyInitControl === 2.U

  // Set once for the whole training, as a Resume is valid until ACTIVE
  val trainingResumed = RegInit(false.B)
  val resumeFromRegister = io.resumeTrainingPending && trainingPaused
  io.trainingPaused := trainingPaused
  io.resumeTrainingDone := resumeFromRegister

  mbInitSM.io.fsmCtrl.start := false.B
  mbInitSM.io.pauseAfterParam := pauseAtMbInitParam && !trainingResumed

  // MBINIT.CAL depends on the implementation, so software ends it
  mbInitSM.io.mbInitCalDone := io.phyTrainIo.mbInitCalDone

  mbInitSM.io.repairClkBypass := io.repairClkBypass
  mbInitSM.io.patternSending := io.patternSending

  // Request holds until the PHY has answered, or a late answer could change
  // the clock after it is assumed to be back. It ends with MBINIT, so the
  // forwarded clock also returns after a timeout. The responder starts its
  // reader only after the answer.
  val inMbInit = currentState === LTState.sMBINIT
  val rxClkFromTxQReq = RegInit(false.B)
  rxClkFromTxQReq := (mbInitSM.io.rxClkFromTxQReq && inMbInit) ||
    (rxClkFromTxQReq && !io.phyCtrlIo.rxClkFromTxQAck)
  io.phyCtrlIo.rxClkFromTxQReq := rxClkFromTxQReq
  val rxClkReturned = !rxClkFromTxQReq && !io.phyCtrlIo.rxClkFromTxQAck

  // Reader request that is canceled at the end of MBINIT must not start again
  // when the PHY withdraws its answer
  mbInitSM.io.rxClkSrcSettled := inMbInit && Mux(
    mbInitSM.io.rxClkFromTxQReq,
    rxClkFromTxQReq && io.phyCtrlIo.rxClkFromTxQAck,
    rxClkReturned
  )

  // MBInitSM keeps its sub-state after a timeout, so the start is gated with
  // MBINIT and no calibration continues in TRAINERROR
  io.phyTrainIo.mbInitCalStart := mbInitSM.io.mbInitCalStart &&
    currentState === LTState.sMBINIT

  mbInitSM.io.localPhySettings.bits.moduleId := localModuleId
  mbInitSM.io.localPhySettings.bits.voltageSwing := localVoltageSwing

  // 0h is 4 GT/s. The remote then negotiates the lower one of the two rates.
  mbInitSM.io.localPhySettings.bits.maxDataRate :=
    Mux(io.phyTrainIo.cap4GT, 0.U, localMaxDataRate)
  mbInitSM.io.localPhySettings.bits.clockMode := localClockMode
  mbInitSM.io.localPhySettings.bits.clockPhase := localClockPhase
  mbInitSM.io.localPhySettings.bits.ucieSx8 := localUcieSx8
  mbInitSM.io.localPhySettings.bits.sbFeatExt := localSbFeatExt
  mbInitSM.io.localPhySettings.bits.txAdjRuntime := localTxAdjRuntime
  mbInitSM.io.localPhySettings.valid := localSettingsValid

  when(mbInitSM.io.negotiatedPhySettings.valid) {
    remoteModuleId := mbInitSM.io.negotiatedPhySettings.bits.moduleId
    negotiatedVoltageSwing := mbInitSM.io.negotiatedPhySettings.bits.voltageSwing
    negotiatedMaxDataRate := mbInitSM.io.negotiatedPhySettings.bits.maxDataRate
    negotiatedClockMode := mbInitSM.io.negotiatedPhySettings.bits.clockMode
    negotiatedClockPhase := mbInitSM.io.negotiatedPhySettings.bits.clockPhase
    remoteAdvertisedClockPhase := mbInitSM.io.remoteAdvertisedClockPhase
    negotiatedUcieSx8 := mbInitSM.io.negotiatedPhySettings.bits.ucieSx8
    negotiatedSbFeatExt := mbInitSM.io.negotiatedPhySettings.bits.sbFeatExt
    negotiatedTxAdjRuntime := mbInitSM.io.negotiatedPhySettings.bits.txAdjRuntime
    negotiatedSettingsValid := true.B
  }

  when(currentState === LTState.sRESET) {
    negotiatedSettingsValid := false.B
  }

  mbInitSM.io.requesterSbLaneIo.rx.valid := false.B
  mbInitSM.io.requesterSbLaneIo.rx.bits :=
    0.U.asTypeOf(chiselTypeOf(mbInitSM.io.requesterSbLaneIo.rx.bits))
  mbInitSM.io.requesterSbLaneIo.tx.ready := false.B

  mbInitSM.io.responderSbLaneIo.rx.valid := false.B
  mbInitSM.io.responderSbLaneIo.rx.bits :=
    0.U.asTypeOf(chiselTypeOf(mbInitSM.io.responderSbLaneIo.rx.bits))
  mbInitSM.io.responderSbLaneIo.tx.ready := false.B

  mbInitSM.io.txPtTestReqInterfaceIo.done := false.B
  mbInitSM.io.txPtTestReqInterfaceIo.ptTestResults.valid := false.B
  mbInitSM.io.txPtTestReqInterfaceIo.ptTestResults.bits :=
    0.U.asTypeOf(
      chiselTypeOf(mbInitSM.io.txPtTestReqInterfaceIo.ptTestResults.bits)
    )

  mbInitSM.io.txPtTestRespInterfaceIo.done := false.B

  val mbTrainSM = withReset(subFsmModuleReset) {
    Module(new MBTrainSM(afeParams, sbParams))
  }

  mbTrainSM.io.negotiatedMaxDataRate := negotiatedMaxDataRate(2, 0).asTypeOf(
    SpeedMode()
  )
  mbTrainSM.io.pllLock := rateLocked
  mbTrainSM.io.interpretBy8Lane := negotiatedUcieSx8
  mbTrainSM.io.maxErrorThresholdPerLane := io.maxErrorThresholdPerLane
  mbTrainSM.io.changeInRuntimeLinkCtrlRegs := io.changeInRuntimeLinkCtrlRegsDetected

  newFreqSel := mbTrainSM.io.freqSel.bits

  io.rxClkCalSendFwClkPattern := mbTrainSM.io.rxClkCalSendFwClkPattern
  io.rxClkCalSendTrkPattern := mbTrainSM.io.rxClkCalSendTrkPattern
  mbTrainSM.io.clockAndTrackRun := io.clockAndTrackRun

  io.phyCtrlIo.doElectricalIdleRx := mbTrainSM.io.doElectricalIdleRx
  io.phyCtrlIo.doElectricalIdleTx := mbTrainSM.io.doElectricalIdleTx

  mbTrainSM.io.fsmCtrl.start := false.B
  mbTrainSM.io.pauseAfterValVrefStart :=
    pauseAtMbTrainValVref && !trainingResumed

  trainingPaused := mbInitSM.io.pausedAtParam ||
    mbTrainSM.io.pausedAtValVrefStart
  val resumeFromPartner = mbInitSM.io.pauseSidebandResume ||
    mbTrainSM.io.pauseSidebandResume
  when(currentState === LTState.sRESET) {
    trainingResumed := false.B
  }.elsewhen(resumeFromRegister || resumeFromPartner) {
    trainingResumed := true.B
  }

  mbTrainSM.io.requesterSbLaneIo.rx.valid := false.B
  mbTrainSM.io.requesterSbLaneIo.rx.bits :=
    0.U.asTypeOf(chiselTypeOf(mbTrainSM.io.requesterSbLaneIo.rx.bits))
  mbTrainSM.io.requesterSbLaneIo.tx.ready := false.B

  mbTrainSM.io.responderSbLaneIo.rx.valid := false.B
  mbTrainSM.io.responderSbLaneIo.rx.bits :=
    0.U.asTypeOf(chiselTypeOf(mbTrainSM.io.responderSbLaneIo.rx.bits))
  mbTrainSM.io.responderSbLaneIo.tx.ready := false.B

  mbTrainSM.io.txPtTestReqIntfIo.done := false.B
  mbTrainSM.io.txPtTestReqIntfIo.ptTestResults.valid := false.B
  mbTrainSM.io.txPtTestReqIntfIo.ptTestResults.bits :=
    0.U.asTypeOf(
      chiselTypeOf(mbTrainSM.io.txPtTestReqIntfIo.ptTestResults.bits)
    )

  mbTrainSM.io.txPtTestRespIntfIo.done := false.B

  mbTrainSM.io.txEyeSweepReqIntfIo.done := false.B
  mbTrainSM.io.txEyeSweepReqIntfIo.eyeSweepTestResults.valid := false.B
  mbTrainSM.io.txEyeSweepReqIntfIo.eyeSweepTestResults.bits :=
    0.U.asTypeOf(
      chiselTypeOf(mbTrainSM.io.txEyeSweepReqIntfIo.eyeSweepTestResults.bits)
    )

  mbTrainSM.io.rxPtTestReqIntfIo.done := false.B
  mbTrainSM.io.rxPtTestReqIntfIo.ptTestResults.valid := false.B
  mbTrainSM.io.rxPtTestReqIntfIo.ptTestResults.bits :=
    0.U.asTypeOf(
      chiselTypeOf(mbTrainSM.io.rxPtTestReqIntfIo.ptTestResults.bits)
    )

  mbTrainSM.io.rxEyeSweepReqIntfIo.done := false.B
  mbTrainSM.io.rxEyeSweepReqIntfIo.eyeSweepTestResults.valid := false.B
  mbTrainSM.io.rxEyeSweepReqIntfIo.eyeSweepTestResults.bits :=
    0.U.asTypeOf(
      chiselTypeOf(mbTrainSM.io.rxEyeSweepReqIntfIo.eyeSweepTestResults.bits)
    )

  mbTrainSM.io.rxEyeSweepRespIntfIo.remoteEyeSweepTestResults.valid := false.B
  mbTrainSM.io.rxEyeSweepRespIntfIo.remoteEyeSweepTestResults.bits :=
    0.U.asTypeOf(
      chiselTypeOf(
        mbTrainSM.io.rxEyeSweepRespIntfIo.remoteEyeSweepTestResults.bits
      )
    )

  // MBTrainSM continues after the LTSM has stopped it, so the trainer is
  // connected only while MBTRAIN runs. Each handshake is cut on both sides, so
  // that neither sees a transfer that the other missed.
  val trainerInMbTrain = Wire(Bool())
  mbTrainSM.io.trainingCtrl.action.valid :=
    io.phyTrainIo.action.valid && trainerInMbTrain
  mbTrainSM.io.trainingCtrl.action.bits := io.phyTrainIo.action.bits
  io.phyTrainIo.action.ready :=
    mbTrainSM.io.trainingCtrl.action.ready && trainerInMbTrain
  io.phyTrainIo.result.valid :=
    mbTrainSM.io.trainingCtrl.result.valid && trainerInMbTrain
  io.phyTrainIo.result.bits := mbTrainSM.io.trainingCtrl.result.bits
  mbTrainSM.io.trainingCtrl.result.ready :=
    io.phyTrainIo.result.ready && trainerInMbTrain
  io.phyTrainIo.remoteResult.valid :=
    mbTrainSM.io.trainingCtrl.remoteResult.valid && trainerInMbTrain
  io.phyTrainIo.remoteResult.bits := mbTrainSM.io.trainingCtrl.remoteResult.bits
  mbTrainSM.io.trainingCtrl.remoteResult.ready :=
    io.phyTrainIo.remoteResult.ready && trainerInMbTrain
  io.phyTrainIo.txSelfCalStart :=
    mbTrainSM.io.currentState === MBTrainState.sTXSELFCAL && trainerInMbTrain
  io.phyTrainIo.rxClkCalStart :=
    mbTrainSM.io.rxClkCalStart && trainerInMbTrain

  // ===========================================================================
  // Training operations
  // ===========================================================================
  // Both continue after a timeout or an error has stopped them, so their tests
  // start and their widths count only while the training is live. The pattern
  // reader may still decode a test with the old width.
  val trainingLive = Wire(Bool())
  val testsLive = Wire(Bool())
  trainerInMbTrain := currentState === LTState.sMBTRAIN &&
    mbTrainSM.io.fsmCtrl.start && trainingLive

  // With the override, a test uses the pattern from its start req on both
  // sides. A VALTRAIN test has no data pattern to select.
  def requestedPattern(statePattern: PatternSelect.Type): PatternSelect.Type =
    Mux(
      io.linkOpParamOverride,
      LinkOperationParameters.patternFromReq(
        statePattern,
        io.linkTrainingParameters.dataPattern
      ),
      statePattern
    )

  val txPtReqIntf = Wire(new TxInitPtTestRequesterInterfaceIO(afeParams))
  val txPtRespIntf = Wire(new TxInitPtTestResponderInterfaceIO())

  txPtReqIntf.start := false.B
  txPtReqIntf.patternType := DontCare
  txPtReqIntf.linkTrainingParameters := DontCare

  txPtRespIntf.start := false.B
  txPtRespIntf.patternType := DontCare
  txPtRespIntf.detectIterations := false.B

  // Reset with the sub-state machines, so no test continues after TRAINERROR
  val txPtTestRequester = withReset(subFsmModuleReset) {
    Module(new TxD2CPointTestRequester(afeParams, sbParams))
  }
  val txPtTestResponder = withReset(subFsmModuleReset) {
    Module(new TxD2CPointTestResponder(afeParams, sbParams))
  }

  txPtTestRequester.io.start := txPtReqIntf.start && testsLive
  txPtTestRequester.io.patternType :=
    requestedPattern(txPtReqIntf.patternType)
  txPtTestRequester.io.linkTrainingParameters := txPtReqIntf.linkTrainingParameters

  txPtReqIntf.done := txPtTestRequester.io.done
  txPtReqIntf.ptTestResults := txPtTestRequester.io.txInitPtTestResults

  txPtTestRequester.io.sbLaneIo.rx.bits := io.sbLaneIo.rx.bits
  txPtTestRequester.io.sbLaneIo.rx.valid := io.sbLaneIo.rx.valid

  txPtTestResponder.io.start := txPtRespIntf.start && testsLive
  txPtTestResponder.io.patternType := txPtRespIntf.patternType
  txPtTestResponder.io.detectIterations := txPtRespIntf.detectIterations

  txPtRespIntf.done := txPtTestResponder.io.done

  txPtTestResponder.io.sbLaneIo.rx.bits := io.sbLaneIo.rx.bits
  txPtTestResponder.io.sbLaneIo.rx.valid := io.sbLaneIo.rx.valid

  val txEwReqIntf = Wire(new TxInitEyeWidthSweepRequesterInterfaceIO(afeParams))
  val txEwRespIntf = Wire(new TxInitEyeWidthSweepResponderInterfaceIO())

  txEwReqIntf.start := false.B
  txEwReqIntf.patternType := DontCare
  txEwReqIntf.linkTrainingParameters := DontCare

  txEwRespIntf.start := false.B
  txEwRespIntf.patternType := DontCare

  val txEwSweepRequester = withReset(subFsmModuleReset) {
    Module(new TxD2CEyeWidthSweepRequester(afeParams, sbParams))
  }
  val txEwSweepResponder = withReset(subFsmModuleReset) {
    Module(new TxD2CEyeWidthSweepResponder(afeParams, sbParams))
  }

  txEwSweepRequester.io.start := txEwReqIntf.start && testsLive
  txEwSweepRequester.io.patternType :=
    requestedPattern(txEwReqIntf.patternType)
  txEwSweepRequester.io.linkTrainingParameters := txEwReqIntf.linkTrainingParameters

  txEwReqIntf.done := txEwSweepRequester.io.done
  txEwReqIntf.eyeSweepTestResults := txEwSweepRequester.io.txInitEyeWidthSweepResults

  txEwSweepRequester.io.sbLaneIo.rx.bits := io.sbLaneIo.rx.bits
  txEwSweepRequester.io.sbLaneIo.rx.valid := io.sbLaneIo.rx.valid

  txEwSweepResponder.io.start := txEwRespIntf.start && testsLive
  txEwSweepResponder.io.patternType := txEwRespIntf.patternType

  txEwSweepResponder.io.sbLaneIo.rx.bits := io.sbLaneIo.rx.bits
  txEwSweepResponder.io.sbLaneIo.rx.valid := io.sbLaneIo.rx.valid

  val rxPtReqIntf = Wire(new RxInitPtTestRequesterInterfaceIO(afeParams))
  val rxPtRespIntf = Wire(new RxInitPtTestResponderInterfaceIO())

  rxPtReqIntf.start := false.B
  rxPtReqIntf.patternType := DontCare
  rxPtReqIntf.linkTrainingParameters := DontCare

  rxPtRespIntf.start := false.B
  rxPtRespIntf.patternType := DontCare

  val rxPtTestRequester = withReset(subFsmModuleReset) {
    Module(new RxD2CPointTestRequester(afeParams, sbParams))
  }
  val rxPtTestResponder = withReset(subFsmModuleReset) {
    Module(new RxD2CPointTestResponder(sbParams))
  }

  rxPtTestRequester.io.start := rxPtReqIntf.start && testsLive
  rxPtTestRequester.io.patternType :=
    requestedPattern(rxPtReqIntf.patternType)
  rxPtTestRequester.io.linkTrainingParameters := rxPtReqIntf.linkTrainingParameters

  rxPtReqIntf.done := rxPtTestRequester.io.done
  rxPtReqIntf.ptTestResults := rxPtTestRequester.io.rxInitPtTestLocalResults

  rxPtTestRequester.io.sbLaneIo.rx.bits := io.sbLaneIo.rx.bits
  rxPtTestRequester.io.sbLaneIo.rx.valid := io.sbLaneIo.rx.valid

  rxPtTestResponder.io.start := rxPtRespIntf.start && testsLive
  rxPtTestResponder.io.patternType := rxPtRespIntf.patternType

  rxPtTestResponder.io.sbLaneIo.rx.bits := io.sbLaneIo.rx.bits
  rxPtTestResponder.io.sbLaneIo.rx.valid := io.sbLaneIo.rx.valid

  rxPtTestResponder.io.txClockPhase <> io.phyTrainIo.txClockPhase

  val rxEwReqIntf = Wire(new RxInitEyeWidthSweepRequesterInterfaceIO(afeParams))
  val rxEwRespIntf = Wire(
    new RxInitEyeWidthSweepResponderInterfaceIO(afeParams)
  )

  rxEwReqIntf.start := false.B
  rxEwReqIntf.patternType := DontCare
  rxEwReqIntf.linkTrainingParameters := DontCare

  rxEwRespIntf.start := false.B
  rxEwRespIntf.patternType := DontCare

  val rxEwSweepRequester = withReset(subFsmModuleReset) {
    Module(new RxD2CEyeWidthSweepRequester(afeParams, sbParams))
  }
  val rxEwSweepResponder = withReset(subFsmModuleReset) {
    Module(new RxD2CEyeWidthSweepResponder(afeParams, sbParams))
  }

  rxEwSweepRequester.io.start := rxEwReqIntf.start && testsLive
  rxEwSweepRequester.io.patternType :=
    requestedPattern(rxEwReqIntf.patternType)
  rxEwSweepRequester.io.linkTrainingParameters := rxEwReqIntf.linkTrainingParameters

  rxEwReqIntf.done := rxEwSweepRequester.io.done
  rxEwReqIntf.eyeSweepTestResults := rxEwSweepRequester.io.rxInitEyeWidthSweepResults

  io.remoteEyeEdges := rxEwSweepRequester.io.remoteEyeEdges

  rxEwSweepRequester.io.sbLaneIo.rx.bits := io.sbLaneIo.rx.bits
  rxEwSweepRequester.io.sbLaneIo.rx.valid := io.sbLaneIo.rx.valid

  rxEwSweepResponder.io.start := rxEwRespIntf.start && testsLive
  rxEwSweepResponder.io.patternType := rxEwRespIntf.patternType

  rxEwRespIntf.remoteEyeSweepTestResults := rxEwSweepResponder.io.rxEyeWidthSweepRemoteResults

  rxEwSweepResponder.io.sbLaneIo.rx.bits := io.sbLaneIo.rx.bits
  rxEwSweepResponder.io.sbLaneIo.rx.valid := io.sbLaneIo.rx.valid

  val decisionTargetsTx = io.phyTrainIo.eyeDecision.bits.target ===
    PhyEyeDecisionTarget.TxRequester
  txEwSweepRequester.io.decision.valid :=
    io.phyTrainIo.eyeDecision.valid && decisionTargetsTx
  txEwSweepRequester.io.decision.bits := io.phyTrainIo.eyeDecision.bits.kind
  rxEwSweepResponder.io.decision.valid :=
    io.phyTrainIo.eyeDecision.valid && !decisionTargetsTx
  rxEwSweepResponder.io.decision.bits := io.phyTrainIo.eyeDecision.bits.kind

  rxEwSweepResponder.io.localEyeEdges := io.phyTrainIo.eyeEdges

  io.phyTrainIo.eyeDecision.ready := Mux(
    decisionTargetsTx,
    txEwSweepRequester.io.decision.ready,
    rxEwSweepResponder.io.decision.ready
  )

  io.phyTrainIo.ltsmState := currentStateSpecific
  io.phyTrainIo.speedMode := rateRequester.io.wanted

  // Limited to the largest value, as software would finish too early if it
  // wrapped. Without a timeout it always shows that value.
  io.phyTrainIo.residencyLeft := {
    val w = LogPhyTrainerParams.residencyWidth
    Mux(
      io.residencyTimeout === 0.U,
      ((BigInt(1) << w) - 1).U(w.W),
      Mux(
        residencyHit,
        0.U(w.W),
        (io.residencyTimeout - timeoutCounter)(w - 1, 0)
      )
    )
  }

  // ===========================================================================
  // Width codes and pattern arbitration
  // ===========================================================================
  val localTxFunctionalLanes = io.currLocalTxFunctionalLanes
  val remoteTxFunctionalLanes = io.currRemoteTxFunctionalLanes

  val txDatapathCode =
    PatternLaneMap.datapathCode(localTxFunctionalLanes, negotiatedBy8)
  val rxDatapathCode =
    PatternLaneMap.datapathCode(remoteTxFunctionalLanes, negotiatedBy8)

  // REVERSALMB uses all Lanes, even if the training starts with a smaller width
  val reversalMb = currentState === LTState.sMBINIT &&
    mbInitSM.io.currentState === MBInitState.sREVERSALMB
  val moduleCode = PatternLaneMap.datapathCode("b011".U(3.W), negotiatedBy8)
  val txEnCode = Mux(reversalMb, moduleCode, txDatapathCode)
  val rxEnCode = Mux(reversalMb, moduleCode, rxDatapathCode)

  val patternWriterClients = Seq(
    (mbInitSM.io.usingPatternWriter, mbInitSM.io.patternWriterIo),
    (
      txPtTestRequester.io.usingPatternWriter,
      txPtTestRequester.io.patternWriterIo
    ),
    (
      txEwSweepRequester.io.usingPatternWriter,
      txEwSweepRequester.io.patternWriterIo
    ),
    (
      rxPtTestResponder.io.usingPatternWriter,
      rxPtTestResponder.io.patternWriterIo
    ),
    (
      rxEwSweepResponder.io.usingPatternWriter,
      rxEwSweepResponder.io.patternWriterIo
    )
  )

  val patternReaderClients = Seq(
    (mbInitSM.io.usingPatternReader, mbInitSM.io.patternReaderIo),
    (
      txPtTestResponder.io.usingPatternReader,
      txPtTestResponder.io.patternReaderIo
    ),
    (
      txEwSweepResponder.io.usingPatternReader,
      txEwSweepResponder.io.patternReaderIo
    ),
    (
      rxPtTestRequester.io.usingPatternReader,
      rxPtTestRequester.io.patternReaderIo
    ),
    (
      rxEwSweepRequester.io.usingPatternReader,
      rxEwSweepRequester.io.patternReaderIo
    )
  )

  io.patternWriterIo.req.valid := false.B
  io.patternWriterIo.req.bits := DontCare

  patternWriterClients.foreach { case (isUsing, clientIo) =>
    clientIo.resp := io.patternWriterIo.resp
    clientIo.req.ready := false.B

    when(isUsing) {
      io.patternWriterIo.req.valid := clientIo.req.valid
      io.patternWriterIo.req.bits := clientIo.req.bits
      clientIo.req.ready := io.patternWriterIo.req.ready
    }
  }

  io.patternReaderIo.req.valid := false.B
  io.patternReaderIo.req.bits := DontCare
  io.patternReaderIo.done := false.B
  io.patternReaderIo.resp.ready := false.B
  io.patternReaderIo.remoteFuncLanes := rxEnCode

  patternReaderClients.foreach { case (isUsing, clientIo) =>
    clientIo.resp.valid := io.patternReaderIo.resp.valid
    clientIo.resp.bits := io.patternReaderIo.resp.bits
    clientIo.verdictFinal := io.patternReaderIo.verdictFinal
    clientIo.req.ready := false.B

    when(isUsing) {
      io.patternReaderIo.req.valid := clientIo.req.valid
      io.patternReaderIo.req.bits := clientIo.req.bits
      clientIo.req.ready := io.patternReaderIo.req.ready
      io.patternReaderIo.done := clientIo.done
      io.patternReaderIo.resp.ready := clientIo.resp.ready
    }
  }

  // ===========================================================================
  // Lane width and reversal
  // ===========================================================================
  val updateLocalTxFuncLanes = WireInit(false.B)
  val updateRemoteTxFuncLanes = WireInit(false.B)
  val newLocalTxFuncLanes = WireInit("b011".U(3.W))
  val newLocalRxFuncLanes = WireInit("b011".U(3.W))

  // Software selects a logical transmit Lane
  val swRepairLane =
    PatternLaneMap.laneHalf(
      io.runtimeLaneRepairId,
      negotiatedUcieSx8.asBool,
      afeParams.mbLanes
    )
  val swRepairLaneRelevant = swRepairLane.relevant

  // Lane that isn't used at the current width needs no repair
  val swRepairLaneInUse = swRepairLaneRelevant && PatternLaneMap
    .decodeLaneMap(
      PatternLaneMap
        .datapathCode(localTxFunctionalLanes, negotiatedUcieSx8.asBool),
      afeParams.mbLanes
    )(io.runtimeLaneRepairId(log2Ceil(afeParams.mbLanes) - 1, 0))

  // Repair means a width without this Lane
  val swTxDegradeTarget = PatternLaneMap.degradeTarget(
    localTxFunctionalLanes,
    swRepairLane.lower,
    swRepairLane.upper,
    negotiatedUcieSx8.asBool
  )

  // Stored in RESET, as the training uses the bits from its start
  val linkInitWidthCode = RegInit("b011".U(3.W))
  when(currentState === LTState.sRESET) {
    linkInitWidthCode := io.initWidthCode
  }
  mbInitSM.io.targetWidthCode := linkInitWidthCode

  // MBTRAIN.REPAIR starts at full width and reduces it from there
  val restoreFullWidth = WireInit(false.B)
  io.widthWrite.txValid := updateLocalTxFuncLanes || restoreFullWidth

  // Full width is the Target Link Width, so the Lanes that it excludes stay
  // off. This is an interpretation, as the spec doesn't define it. For UCIe-S
  // x8 the full code already means x8, as in MBINIT.REPAIRMB.
  val restoreCode =
    Mux(negotiatedUcieSx8.asBool, "b011".U(3.W), linkInitWidthCode)
  io.widthWrite.txCode :=
    Mux(restoreFullWidth, restoreCode, newLocalTxFuncLanes)
  io.widthWrite.rxValid := updateRemoteTxFuncLanes || restoreFullWidth
  io.widthWrite.rxCode :=
    Mux(restoreFullWidth, restoreCode, newLocalRxFuncLanes)
  io.widthReset := currentState === LTState.sRESET
  io.localTxFunctionalLanes := localTxFunctionalLanes
  io.remoteTxFunctionalLanes := remoteTxFunctionalLanes

  val rxLaneMask = PatternLaneMap.decodeLaneMap(rxDatapathCode, 16)

  io.rxLaneMask := rxLaneMask
  val moduleRxLaneMask = rxLaneMask(afeParams.mbLanes - 1, 0)
  txPtTestResponder.io.rxLaneMask := moduleRxLaneMask
  txEwSweepResponder.io.rxLaneMask := moduleRxLaneMask
  rxEwSweepRequester.io.rxLaneMask := moduleRxLaneMask

  io.linkInitWidthCode := linkInitWidthCode

  val mbLaneCtrlIo = Wire(new MainbandLaneCtrlIO(afeParams))

  // High impedance by default, as RESET, SBINIT and TRAINERROR require
  mbLaneCtrlIo.txDataEn.foreach(_ := false.B)
  mbLaneCtrlIo.txClkEn := false.B
  mbLaneCtrlIo.txValidEn := false.B
  mbLaneCtrlIo.txTrackEn := false.B
  mbLaneCtrlIo.txTrackPattern := false.B
  mbLaneCtrlIo.rxDataEn.foreach(_ := false.B)
  mbLaneCtrlIo.rxClkEn := false.B
  mbLaneCtrlIo.rxValidEn := false.B
  mbLaneCtrlIo.rxTrackEn := false.B

  val doLaneReversal = RegInit(false.B)

  val txEnMask = PatternLaneMap.decodeLaneMap(txEnCode, 16)
  val rxEnMask = PatternLaneMap.decodeLaneMap(rxEnCode, 16)
  for (i <- 0 until afeParams.mbLanes) {
    // Only the Transmitter reverses its Lanes, so only its enables are mirrored
    def mirror(n: Int): Int = if (i < n) n - 1 - i else i
    val txEn = Mux(
      doLaneReversal,
      Mux(
        negotiatedBy8,
        txEnMask(mirror(8)),
        txEnMask(mirror(afeParams.mbLanes))
      ),
      txEnMask(i)
    )
    io.mbCtrlIo.txDataEn(i) := mbLaneCtrlIo.txDataEn(i) && txEn
    io.mbCtrlIo.rxDataEn(i) := mbLaneCtrlIo.rxDataEn(i) && rxEnMask(i)
  }

  io.mbCtrlIo.txClkEn := mbLaneCtrlIo.txClkEn
  io.mbCtrlIo.txValidEn := mbLaneCtrlIo.txValidEn
  io.mbCtrlIo.txTrackEn := mbLaneCtrlIo.txTrackEn
  io.mbCtrlIo.txTrackPattern := mbLaneCtrlIo.txTrackPattern

  io.mbCtrlIo.rxClkEn := mbLaneCtrlIo.rxClkEn
  io.mbCtrlIo.rxValidEn := mbLaneCtrlIo.rxValidEn
  io.mbCtrlIo.rxTrackEn := mbLaneCtrlIo.rxTrackEn

  mbTrainSM.io.currLocalTxFunctionalLanes := localTxFunctionalLanes
  mbTrainSM.io.currRemoteTxFunctionalLanes := remoteTxFunctionalLanes

  // Set once REPAIRMB confirms the reversed order. Only a domain reset clears
  // it.
  val laneReversalKept = RegInit(false.B)
  val reversalTried = RegNext(mbInitSM.io.applyLaneReversal, false.B)

  when(mbInitSM.io.applyLaneReversal && !reversalTried) {
    doLaneReversal := !doLaneReversal
  }

  // TRAINERROR returns to the last confirmed order
  when(currentState === LTState.sTRAINERROR) {
    doLaneReversal := laneReversalKept
  }.elsewhen(mbInitSM.io.currentState === MBInitState.sREPAIRMB) {
    laneReversalKept := doLaneReversal
  }

  io.doLaneReversal := doLaneReversal

  // ===========================================================================
  // PHY retrain
  // ===========================================================================
  val retrainSbModule = withReset(subFsmModuleReset) {
    Module(new PhyRetrainSidebandHandshake(sbParams))
  }

  retrainSbModule.io.startPhyRetrainMsgExch := false.B
  retrainSbModule.io.waitForRemoteRequest := false.B

  retrainSbModule.io.requesterSbLaneIo.rx.valid := false.B
  retrainSbModule.io.requesterSbLaneIo.rx.bits :=
    0.U.asTypeOf(chiselTypeOf(retrainSbModule.io.requesterSbLaneIo.rx.bits))
  retrainSbModule.io.requesterSbLaneIo.tx.ready := false.B

  retrainSbModule.io.responderSbLaneIo.rx.valid := false.B
  retrainSbModule.io.responderSbLaneIo.rx.bits :=
    0.U.asTypeOf(chiselTypeOf(retrainSbModule.io.responderSbLaneIo.rx.bits))
  retrainSbModule.io.responderSbLaneIo.tx.ready := false.B

  val phyInRetrain = RegInit(false.B)

  when(currentState === LTState.sRESET || mbTrainSM.io.clearPhyInRetrainFlag) {
    phyInRetrain := false.B
  }

  mbTrainSM.io.phyInRetrain := phyInRetrain

  // MBTrainSM continues after the training has been given up. A Start that
  // software writes from then on is for the next Retrain, so LINKSPEED no
  // longer clears it.
  io.clearRuntimeLinkCtrlBusyBit :=
    mbTrainSM.io.clearRuntimeLinkCtrlBusyBit && !io.givenUp

  val busyBit = WireInit(io.runtimeLinkCtrlBusyBit.asUInt)
  val repairNeeded =
    WireInit(io.runtimeRequestForRepair && swRepairLaneInUse)

  // Our Receiver has the same width, so both directions have a target or
  // neither. For a Retrain only, so a first training ignores it.
  val repairResourcesAvailable = WireInit(swTxDegradeTarget =/= "b000".U)

  mbTrainSM.io.swDegradeTarget.valid := io.runtimeLinkCtrlBusyBit &&
    phyInRetrain && repairNeeded && repairResourcesAvailable

  // Stuck-at fault waits for the next Retrain. The Apply bit selects the
  // module.
  val stuckAtActive = io.injectStuckAt && io.runtimeRequestForRepair &&
    io.runtimeLinkCtrlBusyBit && phyInRetrain && swRepairLaneRelevant

  // Injected at the Transmitter, which the spec allows, so the results in
  // LINKSPEED show it. The mask counts pins, and with Lane reversal a logical
  // Lane is sent on the mirrored pin.
  val lastLane = Mux(negotiatedBy8, 7.U, (afeParams.mbLanes - 1).U)
  val stuckAtPin = Mux(
    doLaneReversal,
    lastLane - io.runtimeLaneRepairId,
    io.runtimeLaneRepairId
  )
  io.stuckAtLaneMask := Mux(
    stuckAtActive,
    UIntToOH(stuckAtPin, afeParams.mbLanes),
    0.U(afeParams.mbLanes.W)
  )
  mbTrainSM.io.swDegradeTarget.bits := swTxDegradeTarget

  val liveEncoding = RetrainResolution.localEncoding(
    busyBit === 1.U,
    repairNeeded,
    repairResourcesAvailable
  )

  // Holds from the entry into PHYRETRAIN, as our request contains it once and
  // both sides have to resolve the same values. Software may write Runtime Link
  // Test Control in the meantime.
  val localEncoding = RegInit(RetrainEncoding.TXSELFCAL)
  when(currentState =/= LTState.sPHYRETRAIN) {
    localEncoding := liveEncoding
  }

  val remoteReqEncoding = retrainSbModule.io.responderRemoteRetrainEncoding

  val resolutionDone = RegInit(false.B)
  val resolvedEncoding = RegInit(0.U(3.W))

  // Only in PHYRETRAIN, or a late encoding would affect the next Retrain
  when(remoteReqEncoding.valid && (currentState === LTState.sPHYRETRAIN)) {
    resolutionDone := true.B
    resolvedEncoding := RetrainResolution.resolve(
      localEncoding,
      remoteReqEncoding.bits
    )
  }

  retrainSbModule.io.responderLocalRetrainEncoding.valid := resolutionDone
  retrainSbModule.io.responderLocalRetrainEncoding.bits := resolvedEncoding

  retrainSbModule.io.requesterLocalRetrainEncoding.valid := (currentState === LTState.sPHYRETRAIN)
  retrainSbModule.io.requesterLocalRetrainEncoding.bits := localEncoding

  mbTrainSM.io.goToState.valid := false.B
  mbTrainSM.io.goToState.bits := MBTrainGoToState.goToSPEEDIDLE

  switch(resolvedEncoding) {
    is(RetrainEncoding.TXSELFCAL) {
      mbTrainSM.io.goToState.bits := MBTrainGoToState.goToTXSELFCAL
    }
    is(RetrainEncoding.REPAIR) {
      mbTrainSM.io.goToState.bits := MBTrainGoToState.goToREPAIR
    }
    is(RetrainEncoding.SPEEDIDLE) {
      mbTrainSM.io.goToState.bits := MBTrainGoToState.goToSPEEDIDLE
    }
  }

  // Only REPAIR restores the full width, as SPEEDIDLE keeps the current one
  when(mbTrainSM.io.goToState.valid) {
    switch(mbTrainSM.io.goToState.bits) {
      is(MBTrainGoToState.goToREPAIR) { restoreFullWidth := true.B }
    }
  }

  // Write that doesn't change the Lanes common to both directions only
  // adjusts one direction to the other
  def lanesInUse(txCode: UInt, rxCode: UInt): UInt =
    Seq(txCode, rxCode)
      .map(code =>
        PatternLaneMap.decodeLaneMap(
          PatternLaneMap.datapathCode(code, negotiatedUcieSx8.asBool),
          afeParams.mbLanes
        )
      )
      .reduce(_ & _)
  val linkKeepsLanes = lanesInUse(
    Mux(io.widthWrite.txValid, io.widthWrite.txCode, localTxFunctionalLanes),
    Mux(io.widthWrite.rxValid, io.widthWrite.rxCode, remoteTxFunctionalLanes)
  ) === lanesInUse(localTxFunctionalLanes, remoteTxFunctionalLanes)

  // Whether software requested the new width or errors caused it, for each
  // direction. The remote sends REPAIR only if its own software requested it,
  // so Lanes that it gives up aren't our degrade, although LINKSPEED finds them
  // off at our Transmitter. If it selects all Lanes, our Receiver uses the ones
  // that we selected, and this can be written before our Transmitter's width.
  val remoteAsksRepair = RegInit(false.B)
  val widthIsAsked = RegInit(false.B)
  val rxLanesAreAsked = Mux(
    mbTrainSM.io.rxFollowsTx,
    mbTrainSM.io.newLanesAreAsked,
    remoteAsksRepair
  )
  val newLanesAreAsked =
    (!io.widthWrite.txValid || mbTrainSM.io.newLanesAreAsked) &&
      (!io.widthWrite.rxValid || rxLanesAreAsked)
  when(currentState === LTState.sRESET) {
    remoteAsksRepair := false.B
    widthIsAsked := false.B
  }.otherwise {
    when(remoteReqEncoding.valid && currentState === LTState.sPHYRETRAIN) {
      remoteAsksRepair := remoteReqEncoding.bits === RetrainEncoding.REPAIR
    }.elsewhen(mbTrainSM.io.currentState === MBTrainState.sLINKSPEED) {
      remoteAsksRepair := false.B
    }
    when(io.widthWrite.txValid || io.widthWrite.rxValid) {
      widthIsAsked := restoreFullWidth ||
        widthIsAsked && (linkKeepsLanes || newLanesAreAsked)
    }
  }

  // Only one test runs at a time, so each hold combines those of all engines.
  // In RXCLKCAL the remote calibrates its clock path with our forwarded clock,
  // so our Transmitter may not change.
  io.phyTrainIo.txHold := txPtTestRequester.io.txHold ||
    txEwSweepRequester.io.txHold || rxPtTestResponder.io.txHold ||
    rxEwSweepResponder.io.txHold ||
    currentStateSpecific === LTSMState.sMBTRAIN_RXCLKCAL
  io.phyTrainIo.rxHold := rxPtTestRequester.io.rxHold ||
    rxEwSweepRequester.io.rxHold || txPtTestResponder.io.rxHold ||
    txEwSweepResponder.io.rxHold

  // ===========================================================================
  // Errors and TRAINERROR
  // ===========================================================================
  val errorDetected = Wire(Bool())

  errorDetected := mbInitSM.io.fsmCtrl.error || mbTrainSM.io.fsmCtrl.error

  // Either side may end the training, but the tuner not during a pause
  val tunerFail = io.phyTrainIo.fail && !trainingPaused &&
    (currentState === LTState.sMBINIT || currentState === LTState.sMBTRAIN)

  // Remote didn't answer a request of the recalibration. In TRAINERROR the
  // Link is already down.
  val recalFail = Wire(Bool())

  val localError = Wire(Bool())
  localError := trainingTimedout || errorDetected || tunerFail || recalFail

  val trainErrorRequester = withReset(subFsmModuleReset) {
    Module(new TrainErrorRequester(sbParams))
  }
  val trainErrorResponder = withReset(subFsmModuleReset) {
    Module(new TrainErrorResponder(sbParams))
  }

  // RDI in LinkError, LinkReset or Disabled ends a training at once
  val linkDownRequested = rdiDown && (currentState =/= LTState.sRESET)

  // If the Link is up, RDI goes to LinkError first, so that its request reaches
  // the remote first
  when(
    ((localError && !rdiUp) || linkDownRequested) &&
      !waitTrainErrorResp &&
      (currentState =/= LTState.sTRAINERROR) &&

      // No handshake in SBINIT, as the request would be sent in RAW mode
      (currentState =/= LTState.sSBINIT) &&

      // Not in RESET, as a request would restart the timer of that state
      (currentState =/= LTState.sRESET)
  ) {
    triggerTrainErrorReq := true.B
  }
  when(triggerTrainErrorReq) {
    waitTrainErrorResp := true.B
  }.elsewhen(
    trainErrorRequester.io.done ||
      currentState === LTState.sTRAINERROR ||
      currentState === LTState.sRESET
  ) {
    waitTrainErrorResp := false.B
  }
  trainErrorRequester.io.sendReq := waitTrainErrorResp
  trainErrorReqSent := trainErrorRequester.io.sent &&
    !io.sbCtrlIo.txCount.onTheWay(trainErrorRequester.io.sbLaneIo.tx.fire)

  // Also answered when this side is already in TRAINERROR, or the remote would
  // wait for its timeout
  trainErrorResponder.io.wakeUp := !sidebandDown

  // In RAW mode the receiver checks neither parity nor destination, but the
  // remote can request TRAINERROR, so its request is checked here
  val inRaw = sbRxTxMode === SBRxTxMode.RAW
  val rawParityBad = inRaw &&
    SidebandParity.check(io.sbLaneIo.rx.bits.data).any
  val rawRouteBad = inRaw &&
    SidebandSwitch.misroutedRaw(io.sbLaneIo.rx.bits.data)
  val rawTrainErrorReq = io.sbLaneIo.rx.valid && !sidebandDown &&
    SBMsgCompare(io.sbLaneIo.rx.bits.data, SBM.TRAINERROR_ENTRY_REQ)
  io.sbRawParityError := sbInitSM.io.parityError ||
    rawTrainErrorReq && rawParityBad
  io.sbRawRouteError := sbInitSM.io.routeError ||
    rawTrainErrorReq && rawRouteBad && !rawParityBad
  trainErrorResponder.io.sendResp := (currentState === LTState.sTRAINERROR) &&
    trainErrorResponder.io.remoteRequestingTrainError &&
    !trainErrorResponder.io.done

  // Leads to TRAINERROR, with RDI up only once RDI is in LinkError. A sub-state
  // machine's error is a pulse, so it is stored, and no state is left for the
  // next one meanwhile, or pl_inband_pres could rise on a Link that is going
  // down.
  val errorPending = RegInit(false.B)
  when(
    currentState === LTState.sTRAINERROR ||
      currentState === LTState.sRESET
  ) {
    errorPending := false.B
  }.elsewhen(localError) {
    errorPending := true.B
  }
  val handOverBlocked = localError || errorPending || linkDownRequested

  trainingLive := !handOverBlocked && !waitTrainErrorResp &&
    !trainErrorResponder.io.remoteRequestingTrainError
  testsLive := (mbInitSM.io.fsmCtrl.start || mbTrainSM.io.fsmCtrl.start) &&
    trainingLive

  // Remote may still send for the training or the Link that was given up,
  // until it learns of it
  io.givenUp := !trainingLive || currentState === LTState.sTRAINERROR

  // Lanes change one direction after the other, so the codes describe the
  // Link only once REPAIRMB or REPAIR is over. If the step fails, the Link
  // keeps its old Lanes. SBINIT starts with all Lanes again.
  val lanesChange =
    currentState === LTState.sMBINIT &&
      mbInitSM.io.currentState === MBInitState.sREPAIRMB ||
      currentState === LTState.sMBTRAIN &&
      mbTrainSM.io.currentState === MBTrainState.sREPAIR
  val widthSettled = currentState === LTState.sSBINIT ||
    !lanesChange && !io.givenUp && currentState =/= LTState.sRESET
  io.widthSettled := widthSettled
  io.widthIsAsked := Mux(
    widthSettled,
    widthIsAsked,
    RegEnable(widthIsAsked, false.B, widthSettled)
  )

  val transitionToTrainError = Wire(Bool())
  transitionToTrainError := (waitTrainErrorResp &&
    (trainErrorRequester.io.done || trainErrorHandshakeTimedout)) ||
    trainErrorResponder.io.remoteRequestingTrainError

  // MBTrainSM continues after a timeout or an error, so its rate is used only
  // while MBTRAIN is running, which excludes an error that is stored until
  // TRAINERROR. Only SPEEDIDLE changes the rate.
  doFreqChange := mbTrainSM.io.freqSel.valid && mbTrainSM.io.fsmCtrl.start &&
    trainingLive

  val responderFinished = !trainErrorResponder.io.remoteRequestingTrainError ||
    trainErrorResponder.io.done

  // TRAINERROR waits until all packets have left and RDI has been in LinkError.
  // `rdiUp` and `forceRdiLinkError` cover the cycles before RDI gets there.
  val rdiErrorDone = (io.rdi.plStateSts =/= RDIState.linkError) &&
    !forceRdiLinkError && !rdiUp
  val transitionToReset = Wire(Bool())
  transitionToReset := io.sbCtrlIo.allPacketsSent && rdiErrorDone

  val succeededThisCycle = Wire(Bool())
  succeededThisCycle := (currentState === LTState.sLINKINIT) && (nextState === LTState.sACTIVE)

  retryCounterEn := (currentState === LTState.sTRAINERROR) &&
    (nextState === LTState.sRESET) &&
    trainingEpisodeActive

  // Decided at the entry, or the escalation could arrive while TRAINERROR is
  // being left. An attempt that ends because RDI went down hasn't failed.
  val enteringTrainError = (currentState =/= LTState.sTRAINERROR) &&
    (nextState === LTState.sTRAINERROR)
  val episodeExhausted = enteringTrainError && trainingEpisodeActive &&
    (trainingRetryCounter === retryAmtMax) && !rdiWentDown

  autoRetrain := (currentState === LTState.sRESET) &&
    trainingEpisodeActive &&
    (trainingRetryCounter <= retryAmtMax)

  // Trigger in RESET between two attempts belongs to the same series of
  // attempts
  when(
    freshTrainingTrigger && (currentState === LTState.sRESET) &&
      !trainingEpisodeActive
  ) {
    trainingEpisodeActive := true.B
    currentEpisodeIsLocal := localTrainingTrigger
    trainingRetryCounter := 0.U
    retryAmtMax := io.retryTrainingAmt

    // pl_trainerror stays high until RDI changes from LinkError to Reset, and
    // RDI is held in LinkError until then
    when(!fatalTrainingError) {
      forceRdiLinkError := false.B
    }
  }.elsewhen(succeededThisCycle) {
    trainingEpisodeActive := false.B
    currentEpisodeIsLocal := false.B
    trainingRetryCounter := 0.U
  }.elsewhen(episodeExhausted) {
    trainingEpisodeActive := false.B
    when(currentEpisodeIsLocal || rdiTriggerTrainingWire) {
      fatalTrainingError := true.B
      forceRdiLinkError := true.B
    }
    currentEpisodeIsLocal := false.B
  }.elsewhen(retryCounterEn) {
    trainingRetryCounter := trainingRetryCounter + 1.U
  }

  // If this side also requests a training while the remote's waits in RESET,
  // its failure is escalated as ours. The same applies to a running one if the
  // Adapter requests a training.
  when(
    localTrainingTrigger && (currentState === LTState.sRESET) ||
      rdiTriggerTrainingWire
  ) {
    currentEpisodeIsLocal := true.B
  }

  // Attempts end when RDI goes down, and new ones start only once RDI is back
  // in Reset
  when(rdiDown) {
    trainingEpisodeActive := false.B
  }

  // RDI goes to LinkError first, so that its request reaches the remote. A
  // Start isn't a failure, so fatalTrainingError stays low.
  when(liveStart) {
    forceRdiLinkError := true.B
  }

  // Failure that takes down a Link that was up is fatal
  when(localError && rdiUp) {
    fatalTrainingError := true.B
    forceRdiLinkError := true.B
  }

  // On the remote's TRAINERROR request, RDI goes to LinkError without a fatal
  // error
  when(trainErrorResponder.io.remoteRequestingTrainError && rdiUp) {
    forceRdiLinkError := true.B
  }

  // RDI's handshake for Active can complete just as the LTSM gives up, without
  // a visible error. RDI must not stay up while the Link is down.
  when((currentState === LTState.sTRAINERROR) && rdiUp) {
    forceRdiLinkError := true.B
  }

  when(fatalTrainingError && (io.rdi.plStateSts === RDIState.linkError)) {
    fatalTrainingSawLinkError := true.B
    forceRdiLinkError := false.B
  }

  when(forceRdiLinkError && (io.rdi.plStateSts === RDIState.linkError)) {
    forceRdiLinkError := false.B
  }

  // RDI can leave LinkError in the cycle in which the fatal error is set, so
  // the request is repeated until RDI has been in LinkError together with it
  when(
    fatalTrainingError && !fatalTrainingSawLinkError &&
      (io.rdi.plStateSts =/= RDIState.linkError)
  ) {
    forceRdiLinkError := true.B
  }

  when(
    fatalTrainingError &&
      fatalTrainingSawLinkError &&
      (io.rdi.plStateSts === RDIState.reset)
  ) {
    fatalTrainingError := false.B
    fatalTrainingSawLinkError := false.B
  }

  // Spec recommends an Internal Error, LinkError and pl_trainerror here,
  // whichever side started the training
  val interopFailPrev =
    RegNext(mbInitSM.io.interoperableParamsNotFound, false.B)

  // Another attempt can't change the parameters, so this escalates at once
  when(mbInitSM.io.interoperableParamsNotFound && !interopFailPrev) {
    fatalTrainingError := true.B
    forceRdiLinkError := true.B

    // Ends the attempts, so that the escalation happens only once
    trainingEpisodeActive := false.B
  }

  // ===========================================================================
  // Runtime recalibration
  // ===========================================================================
  val runtimeRecal = withReset(subFsmModuleReset) {
    Module(new RuntimeRecalResponder(sbParams))
  }
  runtimeRecal.io.inActive := currentState === LTState.sACTIVE
  runtimeRecal.io.sidebandUp := io.sbCtrlIo.rxTxMode === SBRxTxMode.PACKET
  runtimeRecal.io.sidebandTxCount := io.sbCtrlIo.txCount
  io.recalInProgress := runtimeRecal.io.recalInProgress

  // Remote sends Track for our Receiver, and adjusts its Transmitter only
  // if it advertised that capability (TARR)
  val runtimeRecalRequester = withReset(subFsmModuleReset) {
    Module(new RuntimeRecalRequester(sbParams))
  }
  runtimeRecalRequester.io.inActive := currentState === LTState.sACTIVE
  runtimeRecalRequester.io.tarr := negotiatedTxAdjRuntime.asBool
  runtimeRecalRequester.io.ctrl := io.rxRecalCtrl
  io.rxRecalStatus := runtimeRecalRequester.io.status
  runtimeRecalRequester.io.handshakeTimeout := io.handshakeTimeout
  runtimeRecalRequester.io.sidebandTxCount := io.sbCtrlIo.txCount
  recalFail := runtimeRecalRequester.io.patternTimedOut &&
    (currentState =/= LTState.sTRAINERROR)

  // ===========================================================================
  // Sideband arbitration
  // ===========================================================================
  val activeReqSbLane = Wire(new SidebandLaneIO(sbParams))
  val activeRespSbLane = Wire(new SidebandLaneIO(sbParams))

  activeReqSbLane.tx.valid := false.B
  activeReqSbLane.tx.bits := 0.U.asTypeOf(chiselTypeOf(activeReqSbLane.tx.bits))
  activeReqSbLane.rx.ready := false.B

  activeRespSbLane.tx.valid := false.B
  activeRespSbLane.tx.bits := 0.U.asTypeOf(
    chiselTypeOf(activeRespSbLane.tx.bits)
  )
  activeRespSbLane.rx.ready := false.B

  val sidebandClients = Seq(
    activeReqSbLane,
    activeRespSbLane,
    trainErrorRequester.io.sbLaneIo,
    trainErrorResponder.io.sbLaneIo,
    txPtTestRequester.io.sbLaneIo,
    txPtTestResponder.io.sbLaneIo,
    txEwSweepRequester.io.sbLaneIo,
    txEwSweepResponder.io.sbLaneIo,
    rxPtTestRequester.io.sbLaneIo,
    rxPtTestResponder.io.sbLaneIo,
    rxEwSweepRequester.io.sbLaneIo,
    rxEwSweepResponder.io.sbLaneIo,
    runtimeRecal.io.patternSbLaneIo,
    runtimeRecal.io.adjustSbLaneIo,
    runtimeRecalRequester.io.patternSbLaneIo,
    runtimeRecalRequester.io.adjustSbLaneIo
  )

  sidebandClients.foreach { client =>
    client.rx.valid := io.sbLaneIo.rx.valid
    client.rx.bits := io.sbLaneIo.rx.bits
  }
  trainErrorResponder.io.sbLaneIo.rx.valid := io.sbLaneIo.rx.valid &&
    !rawParityBad && !rawRouteBad

  io.sbLaneIo.rx.ready := sidebandClients.map(_.rx.ready).reduce(_ || _)

  val txArbiter = Module(
    new ResetRRArbiter(
      chiselTypeOf(io.sbLaneIo.tx.bits),
      sidebandClients.length
    )
  )

  // Test engines are reset only in RESET, so in TRAINERROR they would
  // continue. Only the messages of the TRAINERROR handshake are sent.
  val inTrainError = currentState === LTState.sTRAINERROR
  val trainErrorClients =
    Seq(trainErrorRequester.io.sbLaneIo, trainErrorResponder.io.sbLaneIo)
  sidebandClients.zipWithIndex.foreach { case (client, index) =>
    val port = txArbiter.io.in(index)
    val open = trainErrorClients.exists(_ eq client).B || !inTrainError
    port.valid := client.tx.valid && open
    port.bits := client.tx.bits
    client.tx.ready := port.ready && open
  }

  io.sbLaneIo.tx <> txArbiter.io.out

  // ===========================================================================
  // State machine
  // ===========================================================================
  switch(currentState) {
    is(LTState.sRESET) {
      currentStateSpecific := LTSMState.sRESET
      sbRxTxMode := SBRxTxMode.RAW
      io.sbLaneIo.rx.ready := true.B
      when(io.sbLaneIo.rx.valid) {
        when(io.sbLaneIo.rx.bits.data(63, 0) === sbInitClkPattern) {
          when(sbInitPatternCounter =/= 2.U) {
            sbInitPatternCounter := sbInitPatternCounter + 1.U
          }
        }.otherwise {
          when(sbInitPatternCounter === 1.U) {
            sbInitPatternCounter := 0.U
          }
        }
      }

      // PHY stays in TRAINERROR as long as RDI is in LinkError. There is no
      // handshake, as the sideband isn't initialized.
      when(rdiLinkError) {
        nextState := LTState.sTRAINERROR
      }.elsewhen(
        io.pwrGood && rateLocked && rxClkReturned && resetMinWait &&
          !rdiDown && !io.rdi.downMovePending && !io.patternStopping &&
          (freshTrainingTrigger || autoRetrain)
      ) {
        nextState := LTState.sSBINIT
        sbInitPatternCounter := 0.U
      }.otherwise {
        nextState := LTState.sRESET
      }
    }
    is(LTState.sSBINIT) {
      currentStateSpecific := LTSMState.sSBINIT
      sbInitSM.io.fsmCtrl.start := !trainingTimedout && !sbInitSM.io.fsmCtrl.done

      // RAW mode stays, or a pattern in progress would be sent as a packet of
      // two words
      sbRxTxMode := SBRxTxMode.RAW
      activeReqSbLane <> sbInitSM.io.requesterSbLaneIo
      activeRespSbLane <> sbInitSM.io.responderSbLaneIo

      // Before Out of Reset, SBINIT takes every word only to empty the queue.
      // It sees the remote's TRAINERROR Entry req but leaves it to the
      // responder, so that only one module takes each packet.
      activeReqSbLane.rx.ready := sbInitSM.io.requesterSbLaneIo.rx.ready &&
        !trainErrorResponder.io.sbLaneIo.rx.ready

      // Local error or LinkError needs no handshake here
      when(transitionToTrainError || localError || rdiLinkError) {
        nextState := LTState.sTRAINERROR
      }.elsewhen(sbInitSM.io.fsmCtrl.done) {
        nextState := LTState.sMBINIT
      }
    }
    is(LTState.sMBINIT) {
      mbInitSM.io.fsmCtrl.start := !trainingTimedout && !mbInitSM.io.fsmCtrl.done

      mbLaneCtrlIo := mbInitSM.io.mbLaneCtrlIo

      txPtReqIntf <> mbInitSM.io.txPtTestReqInterfaceIo
      txPtRespIntf <> mbInitSM.io.txPtTestRespInterfaceIo

      activeReqSbLane <> mbInitSM.io.requesterSbLaneIo
      activeRespSbLane <> mbInitSM.io.responderSbLaneIo

      updateLocalTxFuncLanes := mbInitSM.io.widthApply.valid && trainingLive
      updateRemoteTxFuncLanes := mbInitSM.io.widthApply.valid && trainingLive
      newLocalTxFuncLanes := mbInitSM.io.widthApply.txCode
      newLocalRxFuncLanes := mbInitSM.io.widthApply.rxCode

      substateTransitioning := mbInitSM.io.fsmCtrl.substateTransitioning
      when(mbInitSM.io.fsmCtrl.stallReceived) { sbStallReceived := true.B }

      switch(mbInitSM.io.currentState) {
        is(MBInitState.sPARAM) {
          currentStateSpecific := LTSMState.sMBINIT_PARAM
        }
        is(MBInitState.sCAL) { currentStateSpecific := LTSMState.sMBINIT_CAL }
        is(MBInitState.sREPAIRCLK) {
          currentStateSpecific := LTSMState.sMBINIT_REPAIRCLK
        }
        is(MBInitState.sREPAIRVAL) {
          currentStateSpecific := LTSMState.sMBINIT_REPAIRVAL
        }
        is(MBInitState.sREVERSALMB) {
          currentStateSpecific := LTSMState.sMBINIT_REVERSALMB
        }
        is(MBInitState.sREPAIRMB) {
          currentStateSpecific := LTSMState.sMBINIT_REPAIRMB
        }

        // Shows the last sub-state, so that the output has no glitch
        is(MBInitState.sTOMBTRAIN) {
          currentStateSpecific := LTSMState.sMBINIT_REPAIRMB
        }
      }

      // LTSM stays in its state while the TRAINERROR request waits for its
      // answer
      when(transitionToTrainError) {
        nextState := LTState.sTRAINERROR
      }.elsewhen(waitTrainErrorResp || handOverBlocked) {
        nextState := LTState.sMBINIT
      }.elsewhen(mbInitSM.io.fsmCtrl.done) {
        nextState := LTState.sMBTRAIN
      }
    }
    is(LTState.sMBTRAIN) {
      mbTrainSM.io.fsmCtrl.start := !trainingTimedout && !mbTrainSM.io.fsmCtrl.done

      mbLaneCtrlIo := mbTrainSM.io.mbLaneCtrlIo

      activeReqSbLane <> mbTrainSM.io.requesterSbLaneIo
      activeRespSbLane <> mbTrainSM.io.responderSbLaneIo

      txPtReqIntf <> mbTrainSM.io.txPtTestReqIntfIo
      txPtRespIntf <> mbTrainSM.io.txPtTestRespIntfIo
      txEwReqIntf <> mbTrainSM.io.txEyeSweepReqIntfIo
      txEwRespIntf <> mbTrainSM.io.txEyeSweepRespIntfIo
      rxPtReqIntf <> mbTrainSM.io.rxPtTestReqIntfIo
      rxPtRespIntf <> mbTrainSM.io.rxPtTestRespIntfIo
      rxEwReqIntf <> mbTrainSM.io.rxEyeSweepReqIntfIo
      rxEwRespIntf <> mbTrainSM.io.rxEyeSweepRespIntfIo

      updateLocalTxFuncLanes := mbTrainSM.io.txWidthChanged && trainingLive
      updateRemoteTxFuncLanes := mbTrainSM.io.rxWidthChanged && trainingLive
      newLocalTxFuncLanes := mbTrainSM.io.newLocalFunctionalLanes
      newLocalRxFuncLanes := mbTrainSM.io.newRemoteFunctionalLanes

      substateTransitioning := mbTrainSM.io.fsmCtrl.substateTransitioning
      when(mbTrainSM.io.fsmCtrl.stallReceived) { sbStallReceived := true.B }

      switch(mbTrainSM.io.currentState) {
        is(MBTrainState.sVALVREF) {
          currentStateSpecific := LTSMState.sMBTRAIN_VALVREF
        }
        is(MBTrainState.sDATAVREF) {
          currentStateSpecific := LTSMState.sMBTRAIN_DATAVREF
        }
        is(MBTrainState.sSPEEDIDLE) {
          currentStateSpecific := LTSMState.sMBTRAIN_SPEEDIDLE
        }
        is(MBTrainState.sTXSELFCAL) {
          currentStateSpecific := LTSMState.sMBTRAIN_TXSELFCAL
        }
        is(MBTrainState.sRXCLKCAL) {
          currentStateSpecific := LTSMState.sMBTRAIN_RXCLKCAL
        }
        is(MBTrainState.sVALTRAINCENTER) {
          currentStateSpecific := LTSMState.sMBTRAIN_VALTRAINCENTER
        }
        is(MBTrainState.sVALTRAINVREF) {
          currentStateSpecific := LTSMState.sMBTRAIN_VALTRAINVREF
        }
        is(MBTrainState.sDATATRAINCENTER1) {
          currentStateSpecific := LTSMState.sMBTRAIN_DATATRAINCENTER1
        }
        is(MBTrainState.sDATATRAINVREF) {
          currentStateSpecific := LTSMState.sMBTRAIN_DATATRAINVREF
        }
        is(MBTrainState.sRXDESKEW) {
          currentStateSpecific := LTSMState.sMBTRAIN_RXDESKEW
        }
        is(MBTrainState.sDATATRAINCENTER2) {
          currentStateSpecific := LTSMState.sMBTRAIN_DATATRAINCENTER2
        }
        is(MBTrainState.sLINKSPEED) {
          currentStateSpecific := LTSMState.sMBTRAIN_LINKSPEED
        }
        is(MBTrainState.sREPAIR) {
          currentStateSpecific := LTSMState.sMBTRAIN_REPAIR
        }
        is(MBTrainState.sTOPHYRETRAIN) {
          currentStateSpecific := LTSMState.sMBTRAIN_LINKSPEED
        }
        is(MBTrainState.sTOLINKINIT) {
          currentStateSpecific := LTSMState.sMBTRAIN_LINKSPEED
        }
      }

      when(transitionToTrainError) {
        nextState := LTState.sTRAINERROR
      }.elsewhen(waitTrainErrorResp || handOverBlocked) {
        nextState := LTState.sMBTRAIN
      }.elsewhen(mbTrainSM.io.currentState === MBTrainState.sTOPHYRETRAIN) {
        // This Retrain has no handshake on RDI, so it doesn't wait for RDI's
        // Retrain
        nextState := LTState.sPHYRETRAIN
      }.elsewhen(mbTrainSM.io.currentState === MBTrainState.sTOLINKINIT) {
        nextState := LTState.sLINKINIT

        // LINKINIT starts with a reset scrambler LFSR
        io.scramblerReset := true.B
      }
    }
    is(LTState.sLINKINIT) {
      // Track, Data and Valid are held low here, so their drivers are on
      mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      mbLaneCtrlIo.txClkEn := true.B
      mbLaneCtrlIo.txValidEn := true.B
      mbLaneCtrlIo.txTrackEn := true.B

      // On as at the end of LINKSPEED. With a running clock, a word from a
      // Receiver that turns on only in ACTIVE would be taken for data.
      mbLaneCtrlIo.rxClkEn := true.B
      mbLaneCtrlIo.rxDataEn.foreach(_ := true.B)
      mbLaneCtrlIo.rxValidEn := true.B
      mbLaneCtrlIo.rxTrackEn := true.B

      currentStateSpecific := LTSMState.sLINKINIT
      io.rdi.doRdiBringup := true.B

      when(transitionToTrainError) {
        nextState := LTState.sTRAINERROR
      }.elsewhen(waitTrainErrorResp || handOverBlocked) {
        nextState := LTState.sLINKINIT
      }.elsewhen(io.rdi.plStateSts === RDIState.active) {
        // Doesn't wait for a divided clock, as those can stop
        nextState := LTState.sACTIVE
      }
    }
    is(LTState.sACTIVE) {
      currentStateSpecific := LTSMState.sACTIVE
      mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      mbLaneCtrlIo.txClkEn := true.B
      mbLaneCtrlIo.txValidEn := true.B

      // High impedance for a terminated remote, otherwise the idle level is
      // driven
      mbLaneCtrlIo.txTrackEn :=
        runtimeRecal.io.recalInProgress || !io.remoteRxTerminated

      // One signal sends Track and keeps the clock running
      mbLaneCtrlIo.txTrackPattern := runtimeRecal.io.recalInProgress
      mbLaneCtrlIo.rxDataEn.foreach(_ := true.B)
      mbLaneCtrlIo.rxClkEn := true.B
      mbLaneCtrlIo.rxValidEn := true.B
      mbLaneCtrlIo.rxTrackEn := true.B

      // Remote sends this once its own RDI is in Retrain. Our RDI may still
      // be waiting for our Receiver, so the request is taken here, and resolved
      // and answered in PHYRETRAIN.
      activeRespSbLane <> retrainSbModule.io.responderSbLaneIo
      retrainSbModule.io.waitForRemoteRequest := true.B

      // Start replaces the Retrain by a full training
      when(transitionToTrainError) {
        nextState := LTState.sTRAINERROR
      }.elsewhen(
        (io.rdi.plStateSts === RDIState.retrain) && !liveStart &&
          !liveStartPending && !waitTrainErrorResp
      ) {
        // Follows RDI's Retrain, as the runtime link test does
        nextState := LTState.sPHYRETRAIN
      }
    }
    is(LTState.sPHYRETRAIN) {
      // Track, Data, Valid and Clock are held low here, so their drivers are on
      mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      mbLaneCtrlIo.txClkEn := true.B
      mbLaneCtrlIo.txValidEn := true.B
      mbLaneCtrlIo.txTrackEn := true.B
      mbLaneCtrlIo.rxClkEn := true.B
      currentStateSpecific := LTSMState.sPHYRETRAIN
      phyInRetrain := true.B

      activeReqSbLane <> retrainSbModule.io.requesterSbLaneIo
      activeRespSbLane <> retrainSbModule.io.responderSbLaneIo

      retrainSbModule.io.startPhyRetrainMsgExch := true.B
      retrainSbModule.io.waitForRemoteRequest := true.B

      // TRAINERROR has priority, as a request from either side ends the Retrain
      when(transitionToTrainError) {
        resolutionDone := false.B
        nextState := LTState.sTRAINERROR
      }.elsewhen(
        retrainSbModule.io.done && !waitTrainErrorResp &&
          !handOverBlocked
      ) {
        resolutionDone := false.B
        mbTrainSM.io.goToState.valid := true.B
        nextState := LTState.sMBTRAIN
      }
    }
    is(LTState.sTRAINERROR) {
      currentStateSpecific := LTSMState.sTRAINERROR

      // Frozen last, so that the messages for LinkError can still leave
      io.sbCtrlIo.freezeAcceptingPackets := sidebandDown ||
        (responderFinished && rdiErrorDone)
      when(sidebandDown || errorFromSbinit) {
        sbRxTxMode := SBRxTxMode.RAW
        io.sbLaneIo.rx.ready := true.B
      }

      when(transitionToReset) {
        nextState := LTState.sRESET
      }
    }
    is(LTState.sL1_L2) {
      currentStateSpecific := LTSMState.sL1_L2

      // Never entered, as every request for power management gets PMNAK.
      // TRAINERROR is a safe exit until L1 and L2 are built.
      nextState := LTState.sTRAINERROR
    }
  }

  // Pattern of the remote from before RDI went down no longer counts
  when(rdiDown) {
    sbInitPatternCounter := 0.U
  }

  // Has to follow the state machine, as the last connection has priority
  when(io.linkOpParamOverride) {
    txPtReqIntf.linkTrainingParameters := io.linkTrainingParameters
    txEwReqIntf.linkTrainingParameters := io.linkTrainingParameters
    rxPtReqIntf.linkTrainingParameters := io.linkTrainingParameters
    rxEwReqIntf.linkTrainingParameters := io.linkTrainingParameters
  }
}

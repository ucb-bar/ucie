package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.{AfeParams, SidebandParams}
import edu.berkeley.cs.uciedigital.sideband._

/** States of MBTRAIN in their order, and its two exits. */
object MBTrainState extends ChiselEnum {
  val sVALVREF, sDATAVREF, sSPEEDIDLE, sTXSELFCAL, sRXCLKCAL, sVALTRAINCENTER,
      sVALTRAINVREF, sDATATRAINCENTER1, sDATATRAINVREF, sRXDESKEW,
      sDATATRAINCENTER2, sLINKSPEED, sREPAIR, sTOPHYRETRAIN, sTOLINKINIT = Value
}

/** State in which a Retrain enters MBTRAIN. */
object MBTrainGoToState extends ChiselEnum {
  val goToSPEEDIDLE, goToTXSELFCAL, goToREPAIR = Value
}

/** Sub-steps, with a different meaning in each state. */
object MBTrainSubstate extends ChiselEnum {
  val s0, s1, s2, s3, s4, s5, s6, s7, s8, s9, s10 = Value
}

/** Runs MBTRAIN from VALVREF, or from the state in which a Retrain enters, to
  * its exit.
  *
  *   - Requester and the responder are always in the same state.
  *   - State with a test waits for the tuner, which runs tests or finishes the
  *     state. LINKSPEED tests the Lanes by itself and leads to LINKINIT, a
  *     repair, a lower rate or PHYRETRAIN.
  *   - Exit holds until the LTSM selects the next state with `goToState`.
  *   - Module doesn't stop when `start` falls, so the LTSM has to ignore its
  *     outputs from then on.
  *   - `clockAndTrackRun` has to show what the PHY has taken, or the remote is
  *     told too early that it can calibrate.
  */
class MBTrainSM(afeParams: AfeParams, sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val goToState = Flipped(Valid(MBTrainGoToState()))
    val negotiatedMaxDataRate = Input(SpeedMode())
    val pllLock = Input(Bool())
    val phyInRetrain = Input(Bool())
    val interpretBy8Lane = Input(Bool())
    val maxErrorThresholdPerLane = Input(UInt(16.W))
    val changeInRuntimeLinkCtrlRegs = Input(Bool())
    val currLocalTxFunctionalLanes = Input(UInt(3.W))
    val currRemoteTxFunctionalLanes = Input(UInt(3.W))
    val swDegradeTarget = Input(Valid(UInt(3.W)))
    val pauseAfterValVrefStart = Input(Bool())

    val pausedAtValVrefStart = Output(Bool())
    val pauseSidebandResume = Output(Bool())
    val currentState = Output(MBTrainState())
    val mbLaneCtrlIo = new MainbandLaneCtrlIO(afeParams)
    val freqSel = Valid(SpeedMode())
    val doElectricalIdleTx = Output(Bool())
    val clearPhyInRetrainFlag = Output(Bool())
    val clearRuntimeLinkCtrlBusyBit = Output(Bool())
    val txWidthChanged = Output(Bool())
    val newLocalFunctionalLanes = Output(UInt(3.W))

    // Software selected these Lanes, not an error that LINKSPEED found
    val newLanesAreAsked = Output(Bool())
    val rxClkCalSendFwClkPattern = Output(Bool())
    val rxClkCalSendTrkPattern = Output(Bool())

    val clockAndTrackRun = Input(Bool())
    val rxClkCalStart = Output(Bool())
    val newRemoteFunctionalLanes = Output(UInt(3.W))
    val rxWidthChanged = Output(Bool())

    // Remote selected all Lanes, so our Receiver uses the same ones as our
    // Transmitter
    val rxFollowsTx = Output(Bool())
    val doElectricalIdleRx = Output(Bool())

    val fsmCtrl = new SubFsmControlIO()
    val requesterSbLaneIo = new SidebandLaneIO(sbParams)
    val responderSbLaneIo = new SidebandLaneIO(sbParams)
    val txPtTestReqIntfIo = new TxInitPtTestRequesterInterfaceIO(afeParams)
    val txEyeSweepReqIntfIo =
      new TxInitEyeWidthSweepRequesterInterfaceIO(afeParams)
    val rxPtTestReqIntfIo = new RxInitPtTestRequesterInterfaceIO(afeParams)
    val rxEyeSweepReqIntfIo =
      new RxInitEyeWidthSweepRequesterInterfaceIO(afeParams)
    val txPtTestRespIntfIo = new TxInitPtTestResponderInterfaceIO()
    val txEyeSweepRespIntfIo = new TxInitEyeWidthSweepResponderInterfaceIO()
    val rxPtTestRespIntfIo = new RxInitPtTestResponderInterfaceIO()
    val rxEyeSweepRespIntfIo =
      new RxInitEyeWidthSweepResponderInterfaceIO(afeParams)
    val trainingCtrl = new MbTrainBridgeIO(afeParams)
  })

  val requester = Module(new MBTrainRequester(afeParams, sbParams))
  val responder = Module(new MBTrainResponder(afeParams, sbParams))

  requester.io.start := io.fsmCtrl.start
  requester.io.responderRdy := responder.io.responderRdy
  requester.io.pauseAfterValVrefStart := io.pauseAfterValVrefStart

  // Step 1 consists of both start handshakes, so the pause is shown only once
  // the remote's start req has been answered as well
  io.pausedAtValVrefStart :=
    requester.io.pausedAtValVrefStart && responder.io.valVrefStartAnswered
  io.pauseSidebandResume := requester.io.pauseSidebandResume
  requester.io.goToState := io.goToState
  requester.io.maxErrorThresholdPerLane := io.maxErrorThresholdPerLane
  requester.io.negotiatedMaxDataRate := io.negotiatedMaxDataRate
  requester.io.pllLock := io.pllLock
  requester.io.interpretBy8Lane := io.interpretBy8Lane
  requester.io.phyInRetrain := io.phyInRetrain
  requester.io.changeInRuntimeLinkCtrlRegs := io.changeInRuntimeLinkCtrlRegs
  requester.io.currLocalTxFunctionalLanes := io.currLocalTxFunctionalLanes
  requester.io.currRemoteTxFunctionalLanes := io.currRemoteTxFunctionalLanes
  requester.io.swDegradeTarget := io.swDegradeTarget
  requester.io.remoteExitingToPhyretrain := responder.io.remoteExitingToPhyretrain
  requester.io.remotePhyRetrainReq := responder.io.remotePhyRetrainReq
  requester.io.remoteExitingToSpeedDegrade := responder.io.remoteExitingToSpeedDegrade
  requester.io.remoteSpeedDegradeReq := responder.io.remoteSpeedDegradeReq
  requester.io.remoteExitingToRepair := responder.io.remoteExitingToRepair
  requester.io.remoteErrorInLinkspeed := responder.io.remoteErrorInLinkspeed
  requester.io.degradeAnswered := responder.io.degradeAnswered
  requester.io.sbLaneIo <> io.requesterSbLaneIo
  requester.io.txPtTestReqIntfIo <> io.txPtTestReqIntfIo
  requester.io.txEyeSweepReqIntfIo <> io.txEyeSweepReqIntfIo
  requester.io.rxPtTestReqIntfIo <> io.rxPtTestReqIntfIo
  requester.io.rxEyeSweepReqIntfIo <> io.rxEyeSweepReqIntfIo

  responder.io.start := io.fsmCtrl.start
  responder.io.interpretBy8Lane := io.interpretBy8Lane
  responder.io.clockAndTrackRun := io.clockAndTrackRun
  responder.io.currRemoteTxFunctionalLanes := io.currRemoteTxFunctionalLanes
  responder.io.localTxFunctionalLanes := requester.io.newLocalFunctionalLanes
  responder.io.localTxWidthSet := requester.io.localTxWidthSet
  responder.io.goToState := io.goToState
  responder.io.requesterRdy := requester.io.requesterRdy
  responder.io.localInitiatingError := requester.io.initiatingError
  responder.io.localInitiatingWidthDegrade := requester.io.initiatingWidthDegrade
  responder.io.localInitiatingSpeedDegrade := requester.io.initiatingSpeedDegrade
  responder.io.localInitiatingDone := requester.io.initiatingDone
  responder.io.localInitiatingExitToPhyRetrain := requester.io.initiatingExitToPhyretrain
  responder.io.localCompletedSteps1And2 := requester.io.completedLinkspeedStep1And2
  responder.io.sbLaneIo <> io.responderSbLaneIo
  responder.io.txPtTestRespIntfIo <> io.txPtTestRespIntfIo
  responder.io.txEyeSweepRespIntfIo <> io.txEyeSweepRespIntfIo
  responder.io.rxPtTestRespIntfIo <> io.rxPtTestRespIntfIo
  responder.io.rxEyeSweepRespIntfIo <> io.rxEyeSweepRespIntfIo

  io.fsmCtrl.done := requester.io.done && responder.io.done
  io.fsmCtrl.error := requester.io.error | responder.io.error
  io.fsmCtrl.substateTransitioning := requester.io.transitioningState
  io.fsmCtrl.stallReceived := requester.io.stallReceived
  io.currentState := requester.io.currentState
  io.mbLaneCtrlIo := requester.io.mbLaneCtrlIo
  io.freqSel := requester.io.freqSel
  io.doElectricalIdleTx := requester.io.doElectricalIdleTx
  io.clearPhyInRetrainFlag := requester.io.clearPhyInRetrainFlag
  io.clearRuntimeLinkCtrlBusyBit := requester.io.clearRuntimeLinkCtrlBusyBit
  io.txWidthChanged := requester.io.txWidthChanged
  io.newLocalFunctionalLanes := requester.io.newLocalFunctionalLanes
  io.newLanesAreAsked := requester.io.newLanesAreAsked
  io.rxClkCalSendFwClkPattern := responder.io.rxClkCalSendFwClkPattern
  io.rxClkCalSendTrkPattern := responder.io.rxClkCalSendTrkPattern
  io.rxClkCalStart := requester.io.rxClkCalStart
  io.newRemoteFunctionalLanes := responder.io.newRemoteFunctionalLanes
  io.rxWidthChanged := responder.io.rxWidthChanged
  io.rxFollowsTx := responder.io.rxFollowsTx
  io.doElectricalIdleRx := responder.io.doElectricalIdleRx

  // ===========================================================================
  // Bridge
  // ===========================================================================
  // VALVREF, VALTRAINCENTER and VALTRAINVREF don't test the Data Lanes, so
  // those pass
  def toSlots(
      st: MBTrainState.Type,
      r: D2CTestResults,
      used: UInt
  ): PhyTrainResult = {
    val valTrain = st === MBTrainState.sVALVREF ||
      st === MBTrainState.sVALTRAINCENTER || st === MBTrainState.sVALTRAINVREF
    val out = Wire(new PhyTrainResult(afeParams))
    out.pass := VecInit(r.lanes.map(_.asBool || valTrain))
    out.used := used
    out.cumulative.valid := r.cumulative.valid && !valTrain
    out.cumulative.bits := r.cumulative.bits
    out.validPass := r.validPass
    out
  }

  // Our Transmitter is measured on the Lanes that the remote's Receiver uses,
  // our Receiver on its own
  def lanesOf(code: UInt): UInt = PatternLaneMap.decodeLaneMap(
    PatternLaneMap.datapathCode(code, io.interpretBy8Lane),
    afeParams.mbLanes
  )
  val txLanesUsed = lanesOf(
    PatternLaneMap.receiverLaneMap(
      io.currLocalTxFunctionalLanes,
      io.currRemoteTxFunctionalLanes
    )
  )
  val rxLanesUsed = lanesOf(io.currRemoteTxFunctionalLanes)
  val ownTestIsTx = requester.io.currentState.isOneOf(
    MBTrainState.sVALTRAINCENTER,
    MBTrainState.sDATATRAINCENTER1,
    MBTrainState.sDATATRAINCENTER2
  )

  // Results have no back pressure, so the queue holds each one for the trainer
  val resultQueue = Module(new Queue(new PhyTrainResult(afeParams), 1))
  val resultCaptured = RegInit(false.B)
  val legacyResultValid = requester.io.trainingCtrl.resp.results.valid
  resultQueue.io.enq.valid := legacyResultValid && !resultCaptured
  resultQueue.io.enq.bits := toSlots(
    requester.io.currentState,
    requester.io.trainingCtrl.resp.results.bits,
    Mux(ownTestIsTx, txLanesUsed, rxLanesUsed)
  )
  when(!legacyResultValid) {
    resultCaptured := false.B
  }.elsewhen(resultQueue.io.enq.fire) {
    resultCaptured := true.B
  }
  io.trainingCtrl.result <> resultQueue.io.deq

  val peerQueue = Module(new Queue(new PhyTrainResult(afeParams), 1))
  val peerCaptured = RegInit(false.B)
  val peerResultValid = responder.io.remoteRxSweepResults.valid
  peerQueue.io.enq.valid := peerResultValid && !peerCaptured
  peerQueue.io.enq.bits := toSlots(
    responder.io.currentState,
    responder.io.remoteRxSweepResults.bits,
    txLanesUsed
  )
  when(!peerResultValid) {
    peerCaptured := false.B
  }.elsewhen(peerQueue.io.enq.fire) {
    peerCaptured := true.B
  }
  io.trainingCtrl.remoteResult <> peerQueue.io.deq

  val isFinish =
    io.trainingCtrl.action.bits.kind === PhyTrainActionKind.FinishState
  io.trainingCtrl.action.ready :=
    requester.io.trainingCtrl.req.readyForReq && !resultQueue.io.deq.valid
  val actionFire = io.trainingCtrl.action.fire
  requester.io.trainingCtrl.req.start := actionFire && !isFinish
  requester.io.trainingCtrl.req.complete := actionFire && isFinish
  requester.io.trainingCtrl.req.testKind := io.trainingCtrl.action.bits.testKind
  requester.io.trainingCtrl.req.clockPhase :=
    io.trainingCtrl.action.bits.clockPhase
}

/** Sends our requests and runs the tests that we start. */
class MBTrainRequester(afeParams: AfeParams, sbParams: SidebandParams)
    extends Module {
  val io = IO(new Bundle {
    val start = Input(Bool())
    val responderRdy = Input(Bool())
    val goToState = Flipped(Valid(MBTrainGoToState()))
    val maxErrorThresholdPerLane = Input(UInt(16.W))
    val negotiatedMaxDataRate = Input(SpeedMode())
    val pllLock = Input(Bool())
    val interpretBy8Lane = Input(Bool())
    val phyInRetrain = Input(Bool())
    val changeInRuntimeLinkCtrlRegs = Input(Bool())
    val currLocalTxFunctionalLanes = Input(UInt(3.W))
    val currRemoteTxFunctionalLanes = Input(UInt(3.W))
    val swDegradeTarget = Input(Valid(UInt(3.W)))
    val remoteExitingToPhyretrain = Input(Bool())
    val remotePhyRetrainReq = Input(Bool())
    val remoteSpeedDegradeReq = Input(Bool())
    val remoteExitingToSpeedDegrade = Input(Bool())
    val remoteExitingToRepair = Input(Bool())
    val remoteErrorInLinkspeed = Input(Bool())

    // Our apply degrade resp in REPAIR has left, so the remote still has a
    // usable width
    val degradeAnswered = Input(Bool())
    val pauseAfterValVrefStart = Input(Bool())

    val pausedAtValVrefStart = Output(Bool())
    val pauseSidebandResume = Output(Bool())
    val done = Output(Bool())
    val error = Output(Bool())
    val requesterRdy = Output(Bool())
    val currentState = Output(MBTrainState())
    val rxClkCalStart = Output(Bool())
    val transitioningState = Output(Bool())
    val freqSel =
      Valid(SpeedMode())
    val doElectricalIdleTx = Output(Bool())
    val completedLinkspeedStep1And2 = Output(Bool())
    val initiatingError = Output(Bool())
    val initiatingExitToPhyretrain = Output(Bool())
    val clearPhyInRetrainFlag = Output(Bool())
    val clearRuntimeLinkCtrlBusyBit = Output(Bool())
    val initiatingSpeedDegrade = Output(Bool())
    val initiatingWidthDegrade = Output(Bool())
    val initiatingDone = Output(Bool())
    val stallReceived = Output(Bool())
    val txWidthChanged = Output(Bool())
    val newLocalFunctionalLanes = Output(UInt(3.W))
    val newLanesAreAsked = Output(Bool())
    val localTxWidthSet = Output(Bool())
    val mbLaneCtrlIo = new MainbandLaneCtrlIO(afeParams)

    val sbLaneIo = new SidebandLaneIO(sbParams)
    val txPtTestReqIntfIo = new TxInitPtTestRequesterInterfaceIO(afeParams)
    val txEyeSweepReqIntfIo =
      new TxInitEyeWidthSweepRequesterInterfaceIO(afeParams)
    val rxPtTestReqIntfIo = new RxInitPtTestRequesterInterfaceIO(afeParams)
    val rxEyeSweepReqIntfIo =
      new RxInitEyeWidthSweepRequesterInterfaceIO(afeParams)
    val trainingCtrl = Flipped(new MbTrainRequesterCtrlIO(afeParams))
  })

  val sbMsgExchanger = Module(new SidebandMessageExchanger(sbParams))

  val currentState = RegInit(MBTrainState.sVALVREF)
  val nextState = WireInit(currentState)
  currentState := nextState
  io.currentState := currentState
  io.transitioningState := currentState =/= nextState

  val substateReg = RegInit(MBTrainSubstate.s0)
  val nextSubstate = WireInit(substateReg)
  substateReg := nextSubstate

  val requesterRdyStatusReg = RegInit(false.B)
  val requesterRdy = WireInit(false.B)

  // Clear has priority, as a ready in the cycle of the change belongs to
  // the old state
  when((currentState =/= nextState) || (substateReg =/= nextSubstate)) {
    requesterRdyStatusReg := false.B
  }.elsewhen(requesterRdy) {
    requesterRdyStatusReg := true.B
  }
  io.requesterRdy := requesterRdyStatusReg || requesterRdy

  // Only the start of VALVREF can pause. Both halves hold, as each step needs
  // both ready signals. The stored pause gives the LTSM a stable level for its
  // timeout.
  val valVrefPauseHeld = RegInit(false.B)
  when(io.pauseAfterValVrefStart) {
    when(
      currentState === MBTrainState.sVALVREF &&
        substateReg === MBTrainSubstate.s0 && sbMsgExchanger.io.exchDone
    ) {
      valVrefPauseHeld := true.B
    }
  }.otherwise {
    valVrefPauseHeld := false.B
  }
  io.pausedAtValVrefStart := valVrefPauseHeld
  io.pauseSidebandResume := valVrefPauseHeld && io.sbLaneIo.rx.valid &&
    SBMsgCompare(io.sbLaneIo.rx.bits.data, SBM.MBTRAIN_VALVREF_END_REQ)

  val errorDetectedReg = RegInit(false.B)
  val errorDetectedWire = WireInit(false.B)
  val errorDetected = Wire(Bool())

  errorDetected := errorDetectedReg || errorDetectedWire
  when(errorDetectedWire) {
    errorDetectedReg := true.B
  }
  io.error := errorDetectedReg

  SidebandMessageExchanger.tieOff(sbMsgExchanger)

  // SBMsgCompare ignores MsgInfo, so the Stall (FFFFh) is detected here
  val linkspeedDoneRespIsStall =
    (currentState === MBTrainState.sLINKSPEED) &&
      (substateReg === MBTrainSubstate.s6) &&
      sbMsgExchanger.reply.valid &&
      SBMsgField.msgInfo(sbMsgExchanger.reply.bits) === "hFFFF".U

  // Stall only restarts the timers. The done req stays open, and only one may
  // be open at a time. So it is sent once, and a Stall prepares the exchanger
  // only for the next response.
  val doneReqGone = RegInit(false.B)
  when(currentState =/= nextState || substateReg =/= nextSubstate) {
    doneReqGone := false.B
  }.elsewhen(linkspeedDoneRespIsStall) {
    doneReqGone := true.B
  }
  val doneReqSent = sbMsgExchanger.sent || doneReqGone
  io.stallReceived := linkspeedDoneRespIsStall

  sbMsgExchanger.io.clear := (currentState =/= nextState) ||
    (substateReg =/= nextSubstate) || linkspeedDoneRespIsStall
  sbMsgExchanger.io.sbLaneIo <> io.sbLaneIo

  io.mbLaneCtrlIo.txDataEn.foreach(_ := false.B)
  io.mbLaneCtrlIo.txClkEn := false.B
  io.mbLaneCtrlIo.txValidEn := false.B
  io.mbLaneCtrlIo.txTrackEn := false.B
  io.mbLaneCtrlIo.txTrackPattern := false.B
  io.mbLaneCtrlIo.rxDataEn.foreach(x => x := false.B)
  io.mbLaneCtrlIo.rxClkEn := false.B
  io.mbLaneCtrlIo.rxValidEn := false.B

  // Track Receiver may stay disabled outside RXCLKCAL
  io.mbLaneCtrlIo.rxTrackEn := false.B

  io.txPtTestReqIntfIo.start := false.B
  io.txPtTestReqIntfIo.patternType := PatternSelect.VALTRAIN
  io.txPtTestReqIntfIo.linkTrainingParameters.clockPhase := 0.U
  io.txPtTestReqIntfIo.linkTrainingParameters.validPattern := 0.U
  io.txPtTestReqIntfIo.linkTrainingParameters.patternMode := 0.U
  io.txPtTestReqIntfIo.linkTrainingParameters.maxErrorThreshold := io.maxErrorThresholdPerLane
  io.txPtTestReqIntfIo.linkTrainingParameters.comparisonMode := 0.U

  io.txEyeSweepReqIntfIo.start := false.B
  io.txEyeSweepReqIntfIo.patternType := PatternSelect.VALTRAIN
  io.txEyeSweepReqIntfIo.linkTrainingParameters.clockPhase := 0.U
  io.txEyeSweepReqIntfIo.linkTrainingParameters.validPattern := 0.U
  io.txEyeSweepReqIntfIo.linkTrainingParameters.patternMode := 0.U
  io.txEyeSweepReqIntfIo.linkTrainingParameters.maxErrorThreshold := io.maxErrorThresholdPerLane
  io.txEyeSweepReqIntfIo.linkTrainingParameters.comparisonMode := 0.U

  io.rxPtTestReqIntfIo.start := false.B
  io.rxPtTestReqIntfIo.patternType := PatternSelect.VALTRAIN

  // In every Rx point test the remote sets the phase that the trainer requested
  io.rxPtTestReqIntfIo.linkTrainingParameters.clockPhase :=
    io.trainingCtrl.req.clockPhase.asUInt
  io.rxPtTestReqIntfIo.linkTrainingParameters.validPattern := 0.U
  io.rxPtTestReqIntfIo.linkTrainingParameters.patternMode := 0.U
  io.rxPtTestReqIntfIo.linkTrainingParameters.maxErrorThreshold := io.maxErrorThresholdPerLane
  io.rxPtTestReqIntfIo.linkTrainingParameters.comparisonMode := 0.U

  io.rxEyeSweepReqIntfIo.start := false.B
  io.rxEyeSweepReqIntfIo.patternType := PatternSelect.VALTRAIN
  io.rxEyeSweepReqIntfIo.linkTrainingParameters.clockPhase := 0.U
  io.rxEyeSweepReqIntfIo.linkTrainingParameters.validPattern := 0.U
  io.rxEyeSweepReqIntfIo.linkTrainingParameters.patternMode := 0.U
  io.rxEyeSweepReqIntfIo.linkTrainingParameters.maxErrorThreshold := io.maxErrorThresholdPerLane
  io.rxEyeSweepReqIntfIo.linkTrainingParameters.comparisonMode := 0.U

  // ===========================================================================
  // Speed change
  // ===========================================================================
  val fromDataVref = RegInit(false.B)
  val fromLinkspeed = RegInit(false.B)
  val currFreqSel = RegInit(SpeedMode.speed4)
  val speedChanged = RegInit(false.B)
  val isCurrFreqGreaterThan32 = Wire(Bool())

  // 2 is PHYRETRAIN. 1 would be L1, which this design never enters.
  val prevState = RegInit(0.U(2.W))

  // Set once SPEEDIDLE has selected its rate, so a degrade reduces it only once
  val rateSet = RegInit(false.B)

  isCurrFreqGreaterThan32 := (currFreqSel === SpeedMode.speed48) ||
    (currFreqSel === SpeedMode.speed64)

  when(io.freqSel.valid) {
    currFreqSel := io.freqSel.bits

    // Until the PHY takes the new rate, pllLock refers to the old one
    when(io.pllLock && (currFreqSel === io.freqSel.bits)) {
      speedChanged := true.B
    }
  }

  io.freqSel.valid := false.B
  io.freqSel.bits := SpeedMode.speed4

  val mbTrainTxSelfCalDoneReg = RegInit(false.B)
  when(
    io.trainingCtrl.req.complete && currentState === MBTrainState.sTXSELFCAL
  ) {
    mbTrainTxSelfCalDoneReg := true.B
  }

  // Remote starts its clock with the start req, so the calibration starts
  // after the response
  io.rxClkCalStart := currentState === MBTrainState.sRXCLKCAL &&
    substateReg =/= MBTrainSubstate.s0
  val mbTrainRxClkCalDoneReg = RegInit(false.B)
  when(
    io.trainingCtrl.req.complete && currentState === MBTrainState.sRXCLKCAL
  ) {
    mbTrainRxClkCalDoneReg := true.B
  }

  // ===========================================================================
  // LINKSPEED and REPAIR
  // ===========================================================================
  val clearRuntimeLinkCtrlBusyBit = WireInit(false.B)
  val clearPhyInRetrainFlag = WireInit(false.B)
  val initiatingExitToPhyretrainFlag = RegInit(false.B)

  // LINKSPEED compares Runtime Link Test Control only once. Software may write
  // it while the exit req is open, and the requester and the responder must not
  // read different values.
  val linkCtrlChangeSeen = RegInit(false.B)
  val completedLinkspeedStep1And2Flag = RegInit(false.B)
  val initiatingErrorFlag = RegInit(false.B)
  val initiatingSpeedDegradeFlag = RegInit(false.B)
  val initiatingWidthDegradeFlag = RegInit(false.B)
  val initiatingDoneFlag = RegInit(false.B)

  val currLocalTxFunctionalLanes = Wire(
    UInt(3.W)
  )
  val newTxFunctionalLanes = Wire(
    UInt(3.W)
  )
  val laneHasErrors = Wire(Bool())
  val faultInLowerLanes = Wire(Bool())
  val faultInUpperLanes = Wire(Bool())
  val isWidthDegradePossible = Wire(Bool())
  val linkOpsResults = RegInit(VecInit(Seq.fill(afeParams.mbLanes)(0.U(1.W))))
  val linkOpsResultsValid = RegInit(false.B)

  currLocalTxFunctionalLanes := io.currLocalTxFunctionalLanes

  val (lowerFault, upperFault) = PatternLaneMap.faultHalves(
    currLocalTxFunctionalLanes,
    linkOpsResults.map(_.asBool),
    afeParams.mbLanes,
    io.interpretBy8Lane
  )
  faultInLowerLanes := lowerFault
  faultInUpperLanes := upperFault

  newTxFunctionalLanes := PatternLaneMap.degradeTarget(
    currLocalTxFunctionalLanes,
    faultInLowerLanes,
    faultInUpperLanes,
    io.interpretBy8Lane
  )

  laneHasErrors := linkOpsResultsValid &&
    (newTxFunctionalLanes =/= currLocalTxFunctionalLanes)
  isWidthDegradePossible := (newTxFunctionalLanes =/= "b000".U)

  // New width may only contain Lanes without errors, so the errors that
  // LINKSPEED found have priority over software's request
  val softwareNames = io.swDegradeTarget.valid && !laneHasErrors
  val degradeToApply = Mux(
    softwareNames,
    io.swDegradeTarget.bits,
    newTxFunctionalLanes
  )

  io.initiatingError := initiatingErrorFlag
  io.clearPhyInRetrainFlag := clearPhyInRetrainFlag
  io.clearRuntimeLinkCtrlBusyBit := clearRuntimeLinkCtrlBusyBit
  io.initiatingExitToPhyretrain := initiatingExitToPhyretrainFlag
  io.completedLinkspeedStep1And2 := completedLinkspeedStep1And2Flag
  io.initiatingSpeedDegrade := initiatingSpeedDegradeFlag
  io.initiatingWidthDegrade := initiatingWidthDegradeFlag
  io.initiatingDone := initiatingDoneFlag
  io.doElectricalIdleTx := false.B

  val applyDegrade = WireInit(false.B)

  // Cancels our messages once the remote requests PHYRETRAIN, so none leaves
  // after its request
  val remoteRetrain = io.remoteExitingToPhyretrain || io.remotePhyRetrainReq

  // Selected once at the start of REPAIR, as software may write the target
  // meanwhile. The request, the error, our width and the answer to a remote
  // that selects all Lanes have to agree. The remote asks only after our init
  // resp.
  val heldDegrade = RegInit("b011".U(3.W))
  val heldIsAsked = RegInit(false.B)
  val degradeNamed = RegInit(false.B)
  when(currentState =/= MBTrainState.sREPAIR) {
    degradeNamed := false.B
  }

  // Not from laneHasErrors, as a degrade by software runs no test
  io.txWidthChanged := applyDegrade &&
    (heldDegrade =/= currLocalTxFunctionalLanes)
  io.newLocalFunctionalLanes := heldDegrade
  io.newLanesAreAsked := heldIsAsked

  // Our Transmitter uses the Lanes from our apply degrade req
  io.localTxWidthSet := currentState === MBTrainState.sREPAIR &&
    substateReg =/= MBTrainSubstate.s0 &&
    heldDegrade === currLocalTxFunctionalLanes

  // LINKINIT and PHYRETRAIN hold the Lanes low like LINKSPEED, and a running
  // clock may not stop, so all drivers stay on until then
  def keepLanesOn(): Unit = {
    io.mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
    io.mbLaneCtrlIo.txClkEn := true.B
    io.mbLaneCtrlIo.txTrackEn := true.B
    io.mbLaneCtrlIo.txValidEn := true.B
    io.mbLaneCtrlIo.rxDataEn.foreach(_ := true.B)
    io.mbLaneCtrlIo.rxClkEn := true.B
    io.mbLaneCtrlIo.rxValidEn := true.B
  }

  // ===========================================================================
  // State machine
  // ===========================================================================
  io.done := false.B

  io.trainingCtrl.req.readyForReq := false.B
  io.trainingCtrl.resp.done := false.B
  io.trainingCtrl.resp.results.valid := false.B
  io.trainingCtrl.resp.results.bits := 0.U.asTypeOf(
    io.trainingCtrl.resp.results.bits
  )

  switch(currentState) {
    is(MBTrainState.sVALVREF) {
      io.mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.txClkEn := true.B
      io.mbLaneCtrlIo.txTrackEn := true.B
      io.mbLaneCtrlIo.txValidEn := true.B
      io.mbLaneCtrlIo.rxDataEn.foreach(x => x := true.B)
      io.mbLaneCtrlIo.rxClkEn := true.B
      io.mbLaneCtrlIo.rxValidEn := true.B

      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          when(io.start) {
            errorDetectedReg := false.B
            fromDataVref := false.B
            fromLinkspeed := false.B
            speedChanged := false.B
            mbTrainTxSelfCalDoneReg := false.B
            mbTrainRxClkCalDoneReg := false.B
            prevState := 0.U
            currFreqSel := SpeedMode.speed4

            sbMsgExchanger.io.req.valid := true.B
            sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
              SBM.MBTRAIN_VALVREF_START_REQ
            )
            sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
            sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_VALVREF_START_RESP

            when(
              (sbMsgExchanger.io.exchDone || valVrefPauseHeld) &&
                !io.pauseAfterValVrefStart
            ) {
              nextSubstate := MBTrainSubstate.s1
            }
          }
        }
        is(MBTrainSubstate.s1) { // START RX-INITIATED LINK OPERATION
          io.trainingCtrl.req.readyForReq := true.B

          io.trainingCtrl.resp.done := false.B

          io.rxPtTestReqIntfIo.start := io.trainingCtrl.req.start &&
            io.trainingCtrl.req.testKind === TrainingTestType.PointTest
          io.rxPtTestReqIntfIo.patternType := PatternSelect.VALTRAIN

          io.rxEyeSweepReqIntfIo.start := io.trainingCtrl.req.start &&
            io.trainingCtrl.req.testKind === TrainingTestType.EyeWidthSweep
          io.rxEyeSweepReqIntfIo.patternType := PatternSelect.VALTRAIN

          when(
            io.trainingCtrl.req.start &&
              ((io.trainingCtrl.req.testKind === TrainingTestType.PointTest) ||
                (io.trainingCtrl.req.testKind === TrainingTestType.EyeWidthSweep))
          ) {
            nextSubstate := MBTrainSubstate.s2
          }.elsewhen(io.trainingCtrl.req.complete) {
            nextSubstate := MBTrainSubstate.s3
          }
        }
        is(MBTrainSubstate.s2) { // TEST IN PROGRESS
          io.trainingCtrl.resp.results.valid := io.rxPtTestReqIntfIo.ptTestResults.valid ||
            io.rxEyeSweepReqIntfIo.eyeSweepTestResults.valid

          when(io.rxPtTestReqIntfIo.ptTestResults.valid) {
            io.trainingCtrl.resp.results.bits := io.rxPtTestReqIntfIo.ptTestResults.bits
          }.elsewhen(io.rxEyeSweepReqIntfIo.eyeSweepTestResults.valid) {
            io.trainingCtrl.resp.results.bits := io.rxEyeSweepReqIntfIo.eyeSweepTestResults.bits
          }

          when(io.rxPtTestReqIntfIo.done || io.rxEyeSweepReqIntfIo.done) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s3) { // END
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_VALVREF_END_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_VALVREF_END_RESP

          requesterRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sDATAVREF
            nextSubstate := MBTrainSubstate.s0
          }
        }
      }
    }
    is(MBTrainState.sDATAVREF) {
      io.mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.txClkEn := true.B
      io.mbLaneCtrlIo.txTrackEn := true.B
      io.mbLaneCtrlIo.txValidEn := true.B
      io.mbLaneCtrlIo.rxDataEn.foreach(x => x := true.B)
      io.mbLaneCtrlIo.rxClkEn := true.B
      io.mbLaneCtrlIo.rxValidEn := true.B

      fromDataVref := true.B

      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_DATAVREF_START_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_DATAVREF_START_RESP

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // START RX-INITIATED LINK OPERATION
          io.trainingCtrl.req.readyForReq := true.B

          io.trainingCtrl.resp.done := false.B

          io.rxPtTestReqIntfIo.start := io.trainingCtrl.req.start &&
            io.trainingCtrl.req.testKind === TrainingTestType.PointTest
          io.rxPtTestReqIntfIo.patternType := PatternSelect.LFSR

          io.rxEyeSweepReqIntfIo.start := io.trainingCtrl.req.start &&
            io.trainingCtrl.req.testKind === TrainingTestType.EyeWidthSweep
          io.rxEyeSweepReqIntfIo.patternType := PatternSelect.LFSR

          when(
            io.trainingCtrl.req.start &&
              ((io.trainingCtrl.req.testKind === TrainingTestType.PointTest) ||
                (io.trainingCtrl.req.testKind === TrainingTestType.EyeWidthSweep))
          ) {
            nextSubstate := MBTrainSubstate.s2
          }.elsewhen(io.trainingCtrl.req.complete) {
            nextSubstate := MBTrainSubstate.s3
          }
        }
        is(MBTrainSubstate.s2) { // TEST IN PROGRESS
          io.trainingCtrl.resp.results.valid := io.rxPtTestReqIntfIo.ptTestResults.valid ||
            io.rxEyeSweepReqIntfIo.eyeSweepTestResults.valid

          when(io.rxPtTestReqIntfIo.ptTestResults.valid) {
            io.trainingCtrl.resp.results.bits := io.rxPtTestReqIntfIo.ptTestResults.bits
          }.elsewhen(io.rxEyeSweepReqIntfIo.eyeSweepTestResults.valid) {
            io.trainingCtrl.resp.results.bits := io.rxEyeSweepReqIntfIo.eyeSweepTestResults.bits
          }

          when(io.rxPtTestReqIntfIo.done || io.rxEyeSweepReqIntfIo.done) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s3) { // END
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_DATAVREF_END_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_DATAVREF_END_RESP

          requesterRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sSPEEDIDLE
            nextSubstate := MBTrainSubstate.s0
          }
        }
      }
    }
    is(MBTrainState.sSPEEDIDLE) {
      io.mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.txClkEn := true.B
      io.mbLaneCtrlIo.txTrackEn := true.B
      io.mbLaneCtrlIo.txValidEn := true.B
      io.mbLaneCtrlIo.rxDataEn.foreach(x => x := true.B)
      io.mbLaneCtrlIo.rxClkEn := true.B
      io.mbLaneCtrlIo.rxValidEn := true.B

      switch(substateReg) {
        // Rate depends on the state before SPEEDIDLE
        is(MBTrainSubstate.s0) { // SET SPEED
          when(rateSet) {
            io.freqSel.bits := currFreqSel
            io.freqSel.valid := true.B
          }.elsewhen(fromDataVref) {
            io.freqSel.bits := io.negotiatedMaxDataRate
            io.freqSel.valid := true.B
          }.elsewhen(prevState === 1.U) {
            io.freqSel.bits := currFreqSel
            io.freqSel.valid := true.B
          }.elsewhen(
            ((prevState === 2.U) || fromLinkspeed) && (currFreqSel =/= SpeedMode.speed4)
          ) {
            io.freqSel.bits := (currFreqSel.asUInt - 1.U).asTypeOf(SpeedMode())
            io.freqSel.valid := true.B
          }.otherwise {
            errorDetectedWire := true.B
          }
          rateSet := io.freqSel.valid

          when(!errorDetected && speedChanged) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // DONE
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_SPEEDIDLE_DONE_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_SPEEDIDLE_DONE_RESP

          requesterRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sTXSELFCAL
            nextSubstate := MBTrainSubstate.s0

            prevState := 0.U
            rateSet := false.B
            fromDataVref := false.B
            fromLinkspeed := false.B
            speedChanged := false.B
          }
        }
      }
    }
    is(MBTrainState.sTXSELFCAL) {
      // Transmitters are in high impedance here, which is the default of
      // the Lane controls
      io.trainingCtrl.req.readyForReq := !mbTrainTxSelfCalDoneReg
      sbMsgExchanger.io.req.valid := mbTrainTxSelfCalDoneReg
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
        SBM.MBTRAIN_TXSELFCAL_DONE_REQ
      )
      sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_TXSELFCAL_DONE_RESP

      requesterRdy := sbMsgExchanger.io.exchDone
      when(io.requesterRdy && io.responderRdy) {
        nextState := MBTrainState.sRXCLKCAL
        mbTrainTxSelfCalDoneReg := false.B
      }
    }
    is(MBTrainState.sRXCLKCAL) {
      io.mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.txClkEn := true.B
      io.mbLaneCtrlIo.txTrackEn := true.B
      io.mbLaneCtrlIo.txValidEn := true.B

      io.mbLaneCtrlIo.txTrackPattern := true.B
      io.mbLaneCtrlIo.rxClkEn := true.B
      io.mbLaneCtrlIo.rxValidEn := true.B

      // Remote sends Track for our calibration
      io.mbLaneCtrlIo.rxTrackEn := true.B

      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_RXCLKCAL_START_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_RXCLKCAL_START_RESP

          when(sbMsgExchanger.io.exchDone) {
            when(isCurrFreqGreaterThan32) {
              nextSubstate := MBTrainSubstate.s1
            }.otherwise {
              nextSubstate := MBTrainSubstate.s3
            }
          }
        }

        // TODO: Put the > 32 GT/s I/Q correction in s1 and s2
        is(MBTrainSubstate.s1) { // CALIBRATION FOR > 32 GT/S
          errorDetectedWire := true.B
        }
        is(MBTrainSubstate.s3) { // DONE
          io.trainingCtrl.req.readyForReq := !mbTrainRxClkCalDoneReg
          sbMsgExchanger.io.req.valid := mbTrainRxClkCalDoneReg
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_RXCLKCAL_DONE_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_RXCLKCAL_DONE_RESP

          requesterRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sVALTRAINCENTER
            nextSubstate := MBTrainSubstate.s0
            mbTrainRxClkCalDoneReg := false.B
          }
        }
      }
    }
    is(MBTrainState.sVALTRAINCENTER) {
      io.mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.txClkEn := true.B
      io.mbLaneCtrlIo.txTrackEn := true.B
      io.mbLaneCtrlIo.txValidEn := true.B
      io.mbLaneCtrlIo.rxDataEn.foreach(x => x := true.B)
      io.mbLaneCtrlIo.rxClkEn := true.B
      io.mbLaneCtrlIo.rxValidEn := true.B

      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_VALTRAINCENTER_START_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_VALTRAINCENTER_START_RESP

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // START TX-INITIATED LINK OPERATION
          io.trainingCtrl.req.readyForReq := true.B

          io.trainingCtrl.resp.done := false.B

          io.txPtTestReqIntfIo.start := io.trainingCtrl.req.start &&
            io.trainingCtrl.req.testKind === TrainingTestType.PointTest
          io.txPtTestReqIntfIo.patternType := PatternSelect.VALTRAIN

          io.txEyeSweepReqIntfIo.start := io.trainingCtrl.req.start &&
            io.trainingCtrl.req.testKind === TrainingTestType.EyeWidthSweep
          io.txEyeSweepReqIntfIo.patternType := PatternSelect.VALTRAIN

          when(
            io.trainingCtrl.req.start &&
              ((io.trainingCtrl.req.testKind === TrainingTestType.PointTest) ||
                (io.trainingCtrl.req.testKind === TrainingTestType.EyeWidthSweep))
          ) {
            nextSubstate := MBTrainSubstate.s2
          }.elsewhen(io.trainingCtrl.req.complete) {
            nextSubstate := MBTrainSubstate.s3
          }
        }
        is(MBTrainSubstate.s2) { // TEST IN PROGRESS
          io.trainingCtrl.resp.results.valid := io.txPtTestReqIntfIo.ptTestResults.valid ||
            io.txEyeSweepReqIntfIo.eyeSweepTestResults.valid

          when(io.txPtTestReqIntfIo.ptTestResults.valid) {
            io.trainingCtrl.resp.results.bits := io.txPtTestReqIntfIo.ptTestResults.bits
          }.elsewhen(io.txEyeSweepReqIntfIo.eyeSweepTestResults.valid) {
            io.trainingCtrl.resp.results.bits := io.txEyeSweepReqIntfIo.eyeSweepTestResults.bits
          }

          when(io.txPtTestReqIntfIo.done || io.txEyeSweepReqIntfIo.done) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s3) { // DONE
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_VALTRAINCENTER_DONE_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_VALTRAINCENTER_DONE_RESP

          requesterRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sVALTRAINVREF
            nextSubstate := MBTrainSubstate.s0
          }
        }
      }
    }
    is(MBTrainState.sVALTRAINVREF) {
      io.mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.txClkEn := true.B
      io.mbLaneCtrlIo.txTrackEn := true.B
      io.mbLaneCtrlIo.txValidEn := true.B
      io.mbLaneCtrlIo.rxDataEn.foreach(x => x := true.B)
      io.mbLaneCtrlIo.rxClkEn := true.B
      io.mbLaneCtrlIo.rxValidEn := true.B

      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_VALTRAINVREF_START_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_VALTRAINVREF_START_RESP

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // START RX-INITIATED LINK OPERATION
          io.trainingCtrl.req.readyForReq := true.B

          io.trainingCtrl.resp.done := false.B

          io.rxPtTestReqIntfIo.start := io.trainingCtrl.req.start &&
            io.trainingCtrl.req.testKind === TrainingTestType.PointTest
          io.rxPtTestReqIntfIo.patternType := PatternSelect.VALTRAIN

          io.rxEyeSweepReqIntfIo.start := io.trainingCtrl.req.start &&
            io.trainingCtrl.req.testKind === TrainingTestType.EyeWidthSweep
          io.rxEyeSweepReqIntfIo.patternType := PatternSelect.VALTRAIN

          when(
            io.trainingCtrl.req.start &&
              ((io.trainingCtrl.req.testKind === TrainingTestType.PointTest) ||
                (io.trainingCtrl.req.testKind === TrainingTestType.EyeWidthSweep))
          ) {
            nextSubstate := MBTrainSubstate.s2
          }.elsewhen(io.trainingCtrl.req.complete) {
            nextSubstate := MBTrainSubstate.s3
          }
        }
        is(MBTrainSubstate.s2) { // TEST IN PROGRESS
          io.trainingCtrl.resp.results.valid := io.rxPtTestReqIntfIo.ptTestResults.valid ||
            io.rxEyeSweepReqIntfIo.eyeSweepTestResults.valid

          when(io.rxPtTestReqIntfIo.ptTestResults.valid) {
            io.trainingCtrl.resp.results.bits := io.rxPtTestReqIntfIo.ptTestResults.bits
          }.elsewhen(io.rxEyeSweepReqIntfIo.eyeSweepTestResults.valid) {
            io.trainingCtrl.resp.results.bits := io.rxEyeSweepReqIntfIo.eyeSweepTestResults.bits
          }

          when(io.rxPtTestReqIntfIo.done || io.rxEyeSweepReqIntfIo.done) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s3) { // DONE
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_VALTRAINVREF_DONE_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_VALTRAINVREF_DONE_RESP

          requesterRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sDATATRAINCENTER1
            nextSubstate := MBTrainSubstate.s0
          }
        }
      }
    }
    is(MBTrainState.sDATATRAINCENTER1) {
      io.mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.txClkEn := true.B
      io.mbLaneCtrlIo.txTrackEn := true.B
      io.mbLaneCtrlIo.txValidEn := true.B
      io.mbLaneCtrlIo.rxDataEn.foreach(x => x := true.B)
      io.mbLaneCtrlIo.rxClkEn := true.B
      io.mbLaneCtrlIo.rxValidEn := true.B

      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_DATATRAINCENTER1_START_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_DATATRAINCENTER1_START_RESP

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // START TX-INITIATED LINK OPERATION
          io.trainingCtrl.req.readyForReq := true.B

          io.trainingCtrl.resp.done := false.B

          io.txPtTestReqIntfIo.start := io.trainingCtrl.req.start &&
            io.trainingCtrl.req.testKind === TrainingTestType.PointTest
          io.txPtTestReqIntfIo.patternType := PatternSelect.LFSR

          io.txEyeSweepReqIntfIo.start := io.trainingCtrl.req.start &&
            io.trainingCtrl.req.testKind === TrainingTestType.EyeWidthSweep
          io.txEyeSweepReqIntfIo.patternType := PatternSelect.LFSR

          when(
            io.trainingCtrl.req.start &&
              ((io.trainingCtrl.req.testKind === TrainingTestType.PointTest) ||
                (io.trainingCtrl.req.testKind === TrainingTestType.EyeWidthSweep))
          ) {
            nextSubstate := MBTrainSubstate.s2
          }.elsewhen(io.trainingCtrl.req.complete) {
            nextSubstate := MBTrainSubstate.s3
          }
        }
        is(MBTrainSubstate.s2) { // TEST IN PROGRESS
          io.trainingCtrl.resp.results.valid := io.txPtTestReqIntfIo.ptTestResults.valid ||
            io.txEyeSweepReqIntfIo.eyeSweepTestResults.valid

          when(io.txPtTestReqIntfIo.ptTestResults.valid) {
            io.trainingCtrl.resp.results.bits := io.txPtTestReqIntfIo.ptTestResults.bits
          }.elsewhen(io.txEyeSweepReqIntfIo.eyeSweepTestResults.valid) {
            io.trainingCtrl.resp.results.bits := io.txEyeSweepReqIntfIo.eyeSweepTestResults.bits
          }

          when(io.txPtTestReqIntfIo.done || io.txEyeSweepReqIntfIo.done) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s3) { // END
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_DATATRAINCENTER1_END_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_DATATRAINCENTER1_END_RESP

          requesterRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sDATATRAINVREF
            nextSubstate := MBTrainSubstate.s0
          }
        }
      }
    }
    is(MBTrainState.sDATATRAINVREF) {
      io.mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.txClkEn := true.B
      io.mbLaneCtrlIo.txTrackEn := true.B
      io.mbLaneCtrlIo.txValidEn := true.B
      io.mbLaneCtrlIo.rxDataEn.foreach(x => x := true.B)
      io.mbLaneCtrlIo.rxClkEn := true.B
      io.mbLaneCtrlIo.rxValidEn := true.B

      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_DATATRAINVREF_START_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_DATATRAINVREF_START_RESP

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // START RX-INITIATED LINK OPERATION
          io.trainingCtrl.req.readyForReq := true.B

          io.trainingCtrl.resp.done := false.B

          io.rxPtTestReqIntfIo.start := io.trainingCtrl.req.start &&
            io.trainingCtrl.req.testKind === TrainingTestType.PointTest
          io.rxPtTestReqIntfIo.patternType := PatternSelect.LFSR

          io.rxEyeSweepReqIntfIo.start := io.trainingCtrl.req.start &&
            io.trainingCtrl.req.testKind === TrainingTestType.EyeWidthSweep
          io.rxEyeSweepReqIntfIo.patternType := PatternSelect.LFSR

          when(
            io.trainingCtrl.req.start &&
              ((io.trainingCtrl.req.testKind === TrainingTestType.PointTest) ||
                (io.trainingCtrl.req.testKind === TrainingTestType.EyeWidthSweep))
          ) {
            nextSubstate := MBTrainSubstate.s2
          }.elsewhen(io.trainingCtrl.req.complete) {
            nextSubstate := MBTrainSubstate.s3
          }
        }
        is(MBTrainSubstate.s2) { // TEST IN PROGRESS
          io.trainingCtrl.resp.results.valid := io.rxPtTestReqIntfIo.ptTestResults.valid ||
            io.rxEyeSweepReqIntfIo.eyeSweepTestResults.valid

          when(io.rxPtTestReqIntfIo.ptTestResults.valid) {
            io.trainingCtrl.resp.results.bits := io.rxPtTestReqIntfIo.ptTestResults.bits
          }.elsewhen(io.rxEyeSweepReqIntfIo.eyeSweepTestResults.valid) {
            io.trainingCtrl.resp.results.bits := io.rxEyeSweepReqIntfIo.eyeSweepTestResults.bits
          }

          when(io.rxPtTestReqIntfIo.done || io.rxEyeSweepReqIntfIo.done) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s3) { // END
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_DATATRAINVREF_END_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_DATATRAINVREF_END_RESP

          requesterRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sRXDESKEW
            nextSubstate := MBTrainSubstate.s0
          }
        }
      }
    }
    is(MBTrainState.sRXDESKEW) {
      io.mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.txClkEn := true.B
      io.mbLaneCtrlIo.txTrackEn := true.B
      io.mbLaneCtrlIo.txValidEn := true.B
      io.mbLaneCtrlIo.rxDataEn.foreach(x => x := true.B)
      io.mbLaneCtrlIo.rxClkEn := true.B
      io.mbLaneCtrlIo.rxValidEn := true.B

      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_RXDESKEW_START_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_RXDESKEW_START_RESP

          when(sbMsgExchanger.io.exchDone) {
            when(isCurrFreqGreaterThan32) {
              nextSubstate := MBTrainSubstate.s1
            }.otherwise {
              nextSubstate := MBTrainSubstate.s2
            }
          }
        }

        // TODO: Put the > 32 GT/s EQ preset request in s1
        is(MBTrainSubstate.s1) { // EQ PRESET FOR > 32 GT/S
          errorDetectedWire := true.B
        }
        is(MBTrainSubstate.s2) { // START RX-INITIATED LINK OPERATION
          io.trainingCtrl.req.readyForReq := true.B

          io.trainingCtrl.resp.done := false.B

          io.rxPtTestReqIntfIo.start := io.trainingCtrl.req.start &&
            io.trainingCtrl.req.testKind === TrainingTestType.PointTest
          io.rxPtTestReqIntfIo.patternType := PatternSelect.LFSR

          io.rxEyeSweepReqIntfIo.start := io.trainingCtrl.req.start &&
            io.trainingCtrl.req.testKind === TrainingTestType.EyeWidthSweep
          io.rxEyeSweepReqIntfIo.patternType := PatternSelect.LFSR

          when(
            io.trainingCtrl.req.start &&
              ((io.trainingCtrl.req.testKind === TrainingTestType.PointTest) ||
                (io.trainingCtrl.req.testKind === TrainingTestType.EyeWidthSweep))
          ) {
            nextSubstate := MBTrainSubstate.s3
          }.elsewhen(io.trainingCtrl.req.complete) {
            nextSubstate := MBTrainSubstate.s4
          }
        }
        is(MBTrainSubstate.s3) { // TEST IN PROGRESS
          io.trainingCtrl.resp.results.valid := io.rxPtTestReqIntfIo.ptTestResults.valid ||
            io.rxEyeSweepReqIntfIo.eyeSweepTestResults.valid

          when(io.rxPtTestReqIntfIo.ptTestResults.valid) {
            io.trainingCtrl.resp.results.bits := io.rxPtTestReqIntfIo.ptTestResults.bits
          }.elsewhen(io.rxEyeSweepReqIntfIo.eyeSweepTestResults.valid) {
            io.trainingCtrl.resp.results.bits := io.rxEyeSweepReqIntfIo.eyeSweepTestResults.bits
          }

          when(io.rxPtTestReqIntfIo.done || io.rxEyeSweepReqIntfIo.done) {
            nextSubstate := MBTrainSubstate.s2
          }
        }
        is(MBTrainSubstate.s4) { // END
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_RXDESKEW_END_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_RXDESKEW_END_RESP

          requesterRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sDATATRAINCENTER2
            nextSubstate := MBTrainSubstate.s0
          }
        }
      }
    }
    is(MBTrainState.sDATATRAINCENTER2) {
      io.mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.txClkEn := true.B
      io.mbLaneCtrlIo.txTrackEn := true.B
      io.mbLaneCtrlIo.txValidEn := true.B
      io.mbLaneCtrlIo.rxDataEn.foreach(x => x := true.B)
      io.mbLaneCtrlIo.rxClkEn := true.B
      io.mbLaneCtrlIo.rxValidEn := true.B

      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_DATATRAINCENTER2_START_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_DATATRAINCENTER2_START_RESP

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // START TX-INITIATED LINK OPERATION
          io.trainingCtrl.req.readyForReq := true.B

          io.trainingCtrl.resp.done := false.B

          io.txPtTestReqIntfIo.start := io.trainingCtrl.req.start &&
            io.trainingCtrl.req.testKind === TrainingTestType.PointTest
          io.txPtTestReqIntfIo.patternType := PatternSelect.LFSR

          io.txEyeSweepReqIntfIo.start := io.trainingCtrl.req.start &&
            io.trainingCtrl.req.testKind === TrainingTestType.EyeWidthSweep
          io.txEyeSweepReqIntfIo.patternType := PatternSelect.LFSR

          when(
            io.trainingCtrl.req.start &&
              ((io.trainingCtrl.req.testKind === TrainingTestType.PointTest) ||
                (io.trainingCtrl.req.testKind === TrainingTestType.EyeWidthSweep))
          ) {
            nextSubstate := MBTrainSubstate.s2
          }.elsewhen(io.trainingCtrl.req.complete) {
            nextSubstate := MBTrainSubstate.s3
          }
        }
        is(MBTrainSubstate.s2) { // TEST IN PROGRESS
          io.trainingCtrl.resp.results.valid := io.txPtTestReqIntfIo.ptTestResults.valid ||
            io.txEyeSweepReqIntfIo.eyeSweepTestResults.valid

          when(io.txPtTestReqIntfIo.ptTestResults.valid) {
            io.trainingCtrl.resp.results.bits := io.txPtTestReqIntfIo.ptTestResults.bits
          }.elsewhen(io.txEyeSweepReqIntfIo.eyeSweepTestResults.valid) {
            io.trainingCtrl.resp.results.bits := io.txEyeSweepReqIntfIo.eyeSweepTestResults.bits
          }

          when(io.txPtTestReqIntfIo.done || io.txEyeSweepReqIntfIo.done) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s3) { // END
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_DATATRAINCENTER2_END_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_DATATRAINCENTER2_END_RESP

          requesterRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sLINKSPEED
            nextSubstate := MBTrainSubstate.s0
          }
        }
      }
    }
    is(MBTrainState.sLINKSPEED) {
      io.mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.txClkEn := true.B
      io.mbLaneCtrlIo.txTrackEn := true.B
      io.mbLaneCtrlIo.txValidEn := true.B
      io.mbLaneCtrlIo.rxDataEn.foreach(x => x := true.B)
      io.mbLaneCtrlIo.rxClkEn := true.B
      io.mbLaneCtrlIo.rxValidEn := true.B

      fromLinkspeed := true.B

      switch(substateReg) {
        is(MBTrainSubstate.s0) {
          // Cleared here, as an old error flag would hold the responder's ready
          // low
          completedLinkspeedStep1And2Flag := false.B
          initiatingErrorFlag := false.B
          initiatingExitToPhyretrainFlag := false.B
          linkCtrlChangeSeen := false.B
          initiatingSpeedDegradeFlag := false.B
          initiatingWidthDegradeFlag := false.B
          initiatingDoneFlag := false.B
          linkOpsResultsValid := false.B

          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_LINKSPEED_START_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_LINKSPEED_START_RESP

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // TX-INITIATED POINT TEST
          io.txPtTestReqIntfIo.start := true.B
          io.txPtTestReqIntfIo.patternType := PatternSelect.LFSR

          when(io.txPtTestReqIntfIo.ptTestResults.valid) {
            // Kept after REPAIR, where the width may be full again
            linkOpsResults := PatternLaneMap
              .usableResults(
                currLocalTxFunctionalLanes,
                io.currRemoteTxFunctionalLanes,
                io.txPtTestReqIntfIo.ptTestResults.bits.lanes.map(
                  _.asBool && io.txPtTestReqIntfIo.ptTestResults.bits.validPass
                ),
                afeParams.mbLanes,
                io.interpretBy8Lane
              )
              .map(_.asUInt)
            linkOpsResultsValid := true.B
          }

          when(io.txPtTestReqIntfIo.done) {
            completedLinkspeedStep1And2Flag := true.B
          }

          when(io.txPtTestReqIntfIo.done && remoteRetrain) {
            nextSubstate := MBTrainSubstate.s7
          }.elsewhen(io.txPtTestReqIntfIo.done && laneHasErrors) {
            nextSubstate := MBTrainSubstate.s2
          }.elsewhen(io.txPtTestReqIntfIo.done && !laneHasErrors) {
            nextSubstate := MBTrainSubstate.s5
          }
        }
        is(MBTrainSubstate.s2) { // ERRORS FOUND
          io.doElectricalIdleTx := true.B

          sbMsgExchanger.io.req.valid := !remoteRetrain
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_LINKSPEED_ERROR_REQ
          )
          initiatingErrorFlag := sbMsgExchanger.sent

          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_LINKSPEED_ERROR_RESP

          when(sbMsgExchanger.received) {
            // Busy is kept for the next Retrain
            clearPhyInRetrainFlag := true.B

            when(isWidthDegradePossible) {
              nextSubstate := MBTrainSubstate.s3 // EXIT TO REPAIR
            }.elsewhen(!isWidthDegradePossible) {
              nextSubstate := MBTrainSubstate.s4 // EXIT TO SPEED DEGRADE
            }
          }.elsewhen(remoteRetrain) {
            nextSubstate := MBTrainSubstate.s7 // LEAVE FOR PHYRETRAIN
          }
        }
        is(MBTrainSubstate.s3) { // EXIT TO REPAIR
          io.doElectricalIdleTx := true.B

          sbMsgExchanger.io.req.valid := !io.remoteSpeedDegradeReq
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_LINKSPEED_EXIT_TO_REPAIR_REQ
          )
          initiatingWidthDegradeFlag := sbMsgExchanger.sent

          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_LINKSPEED_EXIT_TO_REPAIR_RESP

          // Remote's speed degrade has priority
          when(io.remoteSpeedDegradeReq) {
            nextSubstate := MBTrainSubstate.s9 // LEAVE FOR SPEEDIDLE
          }.elsewhen(sbMsgExchanger.received) {
            requesterRdy := true.B
            when(io.requesterRdy && io.responderRdy) {
              nextSubstate := MBTrainSubstate.s0
              nextState := MBTrainState.sREPAIR
            }
          }
        }
        is(MBTrainSubstate.s4) { // EXIT TO SPEED DEGRADE
          io.doElectricalIdleTx := true.B

          sbMsgExchanger.io.req.valid := !io.remoteSpeedDegradeReq
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_LINKSPEED_EXIT_TO_SPEED_DEGRADE_REQ
          )
          initiatingSpeedDegradeFlag := sbMsgExchanger.sent

          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_LINKSPEED_EXIT_TO_SPEED_DEGRADE_RESP

          requesterRdy := sbMsgExchanger.io.exchDone

          // Remote leaves with our answer to its own speed degrade, so a
          // later request would never be answered
          when(io.remoteSpeedDegradeReq && !sbMsgExchanger.sent) {
            nextSubstate := MBTrainSubstate.s9 // LEAVE FOR SPEEDIDLE
          }.elsewhen(io.responderRdy && io.requesterRdy) {
            nextSubstate := MBTrainSubstate.s0
            nextState := MBTrainState.sSPEEDIDLE
          }
        }

        // DATATRAINCENTER2 has already set the best clock phase
        is(MBTrainSubstate.s5) { // NO ERRORS
          when(io.phyInRetrain) {
            when(io.changeInRuntimeLinkCtrlRegs || linkCtrlChangeSeen) {
              linkCtrlChangeSeen := true.B
              sbMsgExchanger.io.req.valid := !remoteRetrain
              sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
                SBM.MBTRAIN_LINKSPEED_EXIT_TO_PHY_RETRAIN_REQ
              )
              initiatingExitToPhyretrainFlag := sbMsgExchanger.sent

              sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
              sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_LINKSPEED_EXIT_TO_PHY_RETRAIN_RESP

              requesterRdy := sbMsgExchanger.io.exchDone
              when(remoteRetrain && !sbMsgExchanger.sent) {
                nextSubstate := MBTrainSubstate.s7
              }.elsewhen(io.requesterRdy && io.responderRdy) {
                nextSubstate := MBTrainSubstate.s0
                nextState := MBTrainState.sTOPHYRETRAIN
              }
            }.otherwise {
              clearRuntimeLinkCtrlBusyBit := true.B
              clearPhyInRetrainFlag := true.B
              nextSubstate := MBTrainSubstate.s6
            }
          }.otherwise {
            nextSubstate := MBTrainSubstate.s6
          }
        }
        is(MBTrainSubstate.s6) { // DONE
          sbMsgExchanger.io.req.valid := !remoteRetrain && !doneReqGone
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_LINKSPEED_DONE_REQ
          )
          initiatingDoneFlag := doneReqSent

          sbMsgExchanger.io.rxRefBitPattern.valid := doneReqSent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_LINKSPEED_DONE_RESP

          // Error req cancels an open done req
          requesterRdy := doneReqSent && sbMsgExchanger.received &&
            !io.remoteErrorInLinkspeed

          when(io.remoteExitingToPhyretrain) {
            nextSubstate := MBTrainSubstate.s7
          }.elsewhen(io.remoteExitingToRepair) {
            nextSubstate := MBTrainSubstate.s8
          }.elsewhen(io.remoteExitingToSpeedDegrade) {
            nextSubstate := MBTrainSubstate.s9
          }.elsewhen(io.requesterRdy && io.responderRdy) {
            nextSubstate := MBTrainSubstate.s0
            nextState := MBTrainState.sTOLINKINIT
          }
        }
        is(MBTrainSubstate.s7) { // LEAVE FOR PHYRETRAIN
          requesterRdy := true.B
          when(io.responderRdy && io.requesterRdy) {
            nextSubstate := MBTrainSubstate.s0
            nextState := MBTrainState.sTOPHYRETRAIN
          }
        }
        is(MBTrainSubstate.s8) { // LEAVE FOR REPAIR
          io.doElectricalIdleTx := true.B
          requesterRdy := true.B
          when(io.responderRdy && io.requesterRdy) {
            nextSubstate := MBTrainSubstate.s0
            nextState := MBTrainState.sREPAIR
          }
        }
        is(MBTrainSubstate.s9) { // LEAVE FOR SPEEDIDLE
          io.doElectricalIdleTx := true.B
          requesterRdy := true.B
          when(io.responderRdy && io.requesterRdy) {
            nextSubstate := MBTrainSubstate.s0
            nextState := MBTrainState.sSPEEDIDLE
          }
        }
      }
    }
    is(MBTrainState.sREPAIR) {
      // Driven low. The Lane map puts the unused Lanes in high impedance.
      io.mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.txValidEn := true.B
      io.mbLaneCtrlIo.txClkEn := true.B
      io.mbLaneCtrlIo.txTrackEn := true.B

      switch(substateReg) {
        is(MBTrainSubstate.s0) { // INIT
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_REPAIR_INIT_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_REPAIR_INIT_RESP
          when(!degradeNamed) {
            heldDegrade := degradeToApply
            heldIsAsked := softwareNames
            degradeNamed := true.B
          }

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // APPLY DEGRADE
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_REPAIR_APPLY_DEGRADE_REQ,
            msgInfo = Cat(0.U(12.W), heldDegrade)
          )
          applyDegrade := true.B

          // Sending degrade not possible also leads to TRAINERROR
          when(sbMsgExchanger.sent && heldDegrade === "b000".U) {
            errorDetectedWire := true.B
          }

          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_REPAIR_APPLY_DEGRADE_RESP

          // Waits for our own apply degrade resp, which leaves only after a
          // valid width from the remote. The responder can't wait here as well,
          // or an early end req of the remote would be lost.
          when(
            sbMsgExchanger.io.exchDone && !errorDetected && io.degradeAnswered
          ) {
            nextSubstate := MBTrainSubstate.s2
          }
        }
        is(MBTrainSubstate.s2) { // END
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_REPAIR_END_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_REPAIR_END_RESP

          requesterRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextSubstate := MBTrainSubstate.s0
            nextState := MBTrainState.sTXSELFCAL
          }
        }
      }
    }
    is(MBTrainState.sTOPHYRETRAIN) {
      keepLanesOn()
      nextSubstate := MBTrainSubstate.s0
      when(io.goToState.valid) {
        prevState := 2.U
        nextSubstate := MBTrainSubstate.s0
        switch(io.goToState.bits) {
          is(MBTrainGoToState.goToSPEEDIDLE) {
            nextState := MBTrainState.sSPEEDIDLE
          }
          is(MBTrainGoToState.goToTXSELFCAL) {
            nextState := MBTrainState.sTXSELFCAL
          }
          is(MBTrainGoToState.goToREPAIR) {
            nextState := MBTrainState.sREPAIR
          }
        }
      }
    }
    is(MBTrainState.sTOLINKINIT) {
      keepLanesOn()
      io.done := true.B
      when(io.goToState.valid) {
        // Link never enters L1, so MBTRAIN is entered again only through
        // PHYRETRAIN
        prevState := 2.U
        nextSubstate := MBTrainSubstate.s0
        switch(io.goToState.bits) {
          is(MBTrainGoToState.goToSPEEDIDLE) {
            nextState := MBTrainState.sSPEEDIDLE
          }
          is(MBTrainGoToState.goToTXSELFCAL) {
            nextState := MBTrainState.sTXSELFCAL
          }
          is(MBTrainGoToState.goToREPAIR) {
            nextState := MBTrainState.sREPAIR
          }
        }
      }
    }
  }

  // ===========================================================================
  // Pattern parameters
  // ===========================================================================
  // From patternType, so a start req always contains the right pattern
  val reqIntfs = Seq(
    io.txPtTestReqIntfIo.patternType -> io.txPtTestReqIntfIo.linkTrainingParameters,
    io.txEyeSweepReqIntfIo.patternType -> io.txEyeSweepReqIntfIo.linkTrainingParameters,
    io.rxPtTestReqIntfIo.patternType -> io.rxPtTestReqIntfIo.linkTrainingParameters,
    io.rxEyeSweepReqIntfIo.patternType -> io.rxEyeSweepReqIntfIo.linkTrainingParameters
  )
  reqIntfs.foreach { case (patternType, params) =>
    params.dataPattern := LinkOperationParameters.dataPatternFor(patternType)
    params.burstCount := LinkOperationParameters.burstCountFor(patternType)
    params.idleCount := 0.U
    params.iterationCount := 1.U
  }
}

/** Answers the remote's requests and its tests. */
class MBTrainResponder(afeParams: AfeParams, sbParams: SidebandParams)
    extends Module {
  val io = IO(new Bundle {
    val valVrefStartAnswered = Output(Bool())
    val start = Input(Bool())
    val interpretBy8Lane = Input(Bool())
    val currRemoteTxFunctionalLanes = Input(UInt(3.W))
    val localTxFunctionalLanes = Input(UInt(3.W))
    val localTxWidthSet = Input(Bool())
    val goToState = Flipped(Valid(MBTrainGoToState()))
    val requesterRdy = Input(Bool())
    val localInitiatingError = Input(Bool())
    val localInitiatingWidthDegrade = Input(Bool())
    val localInitiatingSpeedDegrade = Input(Bool())
    val localInitiatingDone = Input(Bool())
    val localInitiatingExitToPhyRetrain = Input(Bool())
    val localCompletedSteps1And2 = Input(Bool())

    val currentState = Output(MBTrainState())
    val done = Output(Bool())
    val error = Output(Bool())
    val rxClkCalSendFwClkPattern = Output(Bool())
    val rxClkCalSendTrkPattern = Output(Bool())
    val clockAndTrackRun = Input(Bool())
    val newRemoteFunctionalLanes = Output(UInt(3.W))
    val rxWidthChanged = Output(Bool())

    val rxFollowsTx = Output(Bool())
    val responderRdy = Output(Bool())
    val remoteErrorInLinkspeed = Output(Bool())
    val degradeAnswered = Output(Bool())
    val remoteExitingToRepair = Output(Bool())
    val remoteExitingToSpeedDegrade = Output(Bool())
    val remoteExitingToPhyretrain = Output(Bool())
    val remotePhyRetrainReq = Output(Bool())
    val remoteSpeedDegradeReq = Output(Bool())
    val doElectricalIdleRx = Output(Bool())
    val remoteRxSweepResults = Valid(new D2CTestResults(afeParams.mbLanes))

    val sbLaneIo = new SidebandLaneIO(sbParams)
    val txPtTestRespIntfIo = new TxInitPtTestResponderInterfaceIO()
    val txEyeSweepRespIntfIo = new TxInitEyeWidthSweepResponderInterfaceIO()
    val rxPtTestRespIntfIo = new RxInitPtTestResponderInterfaceIO()
    val rxEyeSweepRespIntfIo =
      new RxInitEyeWidthSweepResponderInterfaceIO(afeParams)
  })

  val sbMsgExchanger = Module(new SidebandMessageExchanger(sbParams))

  val currentState = RegInit(MBTrainState.sVALVREF)
  val nextState = WireInit(currentState)
  currentState := nextState
  io.currentState := currentState

  val substateReg = RegInit(MBTrainSubstate.s0)
  val nextSubstate = WireInit(substateReg)
  substateReg := nextSubstate

  val responderRdyStatusReg = RegInit(false.B)
  val responderRdy = WireInit(false.B)
  when((currentState =/= nextState) || (substateReg =/= nextSubstate)) {
    responderRdyStatusReg := false.B
  }.elsewhen(responderRdy) {
    responderRdyStatusReg := true.B
  }
  io.responderRdy := responderRdyStatusReg || responderRdy

  // Responder doesn't pause, as the remote doesn't either. So the remote's
  // tests are still answered, and so is its VALVREF end req, which also ends
  // the pause.
  io.valVrefStartAnswered := currentState === MBTrainState.sVALVREF &&
    substateReg =/= MBTrainSubstate.s0

  val errorDetectedReg = RegInit(false.B)
  val errorDetectedWire = WireInit(false.B)
  val errorDetected = Wire(Bool())

  errorDetected := errorDetectedReg || errorDetectedWire
  when(errorDetectedWire) {
    errorDetectedReg := true.B
  }
  io.error := errorDetectedReg
  io.degradeAnswered := currentState === MBTrainState.sREPAIR &&
    (substateReg === MBTrainSubstate.s1 && sbMsgExchanger.io.exchDone ||
      substateReg === MBTrainSubstate.s2)

  SidebandMessageExchanger.tieOff(sbMsgExchanger)
  sbMsgExchanger.io.clear := (currentState =/= nextState) || (substateReg =/= nextSubstate)
  sbMsgExchanger.io.sbLaneIo.tx <> io.sbLaneIo.tx
  sbMsgExchanger.io.sbLaneIo.rx.valid := io.sbLaneIo.rx.valid
  sbMsgExchanger.io.sbLaneIo.rx.bits.data := io.sbLaneIo.rx.bits.data

  // LINKSPEED replaces this default for the messages that it compares itself
  io.sbLaneIo.rx.ready := sbMsgExchanger.io.sbLaneIo.rx.ready

  io.txPtTestRespIntfIo.start := false.B
  io.txPtTestRespIntfIo.patternType := PatternSelect.LFSR
  io.txPtTestRespIntfIo.detectIterations := false.B

  io.txEyeSweepRespIntfIo.start := false.B
  io.txEyeSweepRespIntfIo.patternType := PatternSelect.LFSR

  io.rxPtTestRespIntfIo.start := false.B
  io.rxPtTestRespIntfIo.patternType := PatternSelect.LFSR

  io.rxEyeSweepRespIntfIo.start := false.B
  io.rxEyeSweepRespIntfIo.patternType := PatternSelect.LFSR

  // ===========================================================================
  // RXCLKCAL, LINKSPEED and REPAIR
  // ===========================================================================
  val rxClkCalSendFwClkPattern = RegInit(false.B)
  val rxClkCalSendTrkPattern = RegInit(false.B)

  io.rxClkCalSendFwClkPattern := rxClkCalSendFwClkPattern
  io.rxClkCalSendTrkPattern := rxClkCalSendTrkPattern

  val ptTestDoneInLinkSpeed = RegInit(false.B)
  val localCompletedSteps1And2 = Wire(Bool())
  val localNotInitiatingPhyRetrain = Wire(Bool())
  val localNotInitiatingSpeedDegrade = Wire(Bool())
  val remoteErrorInLinkspeedFlag = RegInit(false.B)
  val remoteExitingToRepairFlag = RegInit(false.B)
  val remoteExitingToSpeedDegradeFlag = RegInit(false.B)
  val remoteExitingToPhyretrainFlag = RegInit(false.B)

  localNotInitiatingSpeedDegrade := (io.localInitiatingError && io.localInitiatingWidthDegrade) ||
    io.localInitiatingDone
  localCompletedSteps1And2 := io.localCompletedSteps1And2
  localNotInitiatingPhyRetrain := io.localInitiatingError ^ io.localInitiatingDone
  io.remoteErrorInLinkspeed := remoteErrorInLinkspeedFlag
  io.remoteExitingToRepair := remoteExitingToRepairFlag
  io.remoteExitingToSpeedDegrade := remoteExitingToSpeedDegradeFlag
  io.remoteExitingToPhyretrain := remoteExitingToPhyretrainFlag
  io.remotePhyRetrainReq := remoteExitingToPhyretrainFlag ||
    (currentState === MBTrainState.sLINKSPEED) &&
    (substateReg === MBTrainSubstate.s6)
  io.remoteSpeedDegradeReq := remoteExitingToSpeedDegradeFlag ||
    (currentState === MBTrainState.sLINKSPEED) &&
    (substateReg === MBTrainSubstate.s5)
  io.doElectricalIdleRx := false.B

  val currRemoteFunctionalLanesWire = Wire(UInt(3.W))
  val incRemoteFuncLanesWire = Wire(UInt(3.W))
  val widthChanged = WireInit(false.B)

  currRemoteFunctionalLanesWire := io.currRemoteTxFunctionalLanes
  incRemoteFuncLanesWire := PatternLaneMap.remoteCode(
    sbMsgExchanger.reply.bits(42, 40),
    io.interpretBy8Lane
  )

  // If the remote sends 011b, our Receiver uses the Lanes of our Transmitter
  val rxLanes = PatternLaneMap.receiverLaneMap(
    incRemoteFuncLanesWire,
    io.localTxFunctionalLanes
  )
  io.newRemoteFunctionalLanes := rxLanes
  io.rxWidthChanged := widthChanged
  io.rxFollowsTx := PatternLaneMap.followsTransmitter(incRemoteFuncLanesWire)

  // ===========================================================================
  // State machine
  // ===========================================================================
  io.done := false.B
  io.remoteRxSweepResults.valid := false.B
  io.remoteRxSweepResults.bits := 0.U.asTypeOf(io.remoteRxSweepResults.bits)

  switch(currentState) {
    is(MBTrainState.sVALVREF) {
      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          when(io.start) {
            rxClkCalSendFwClkPattern := false.B
            rxClkCalSendTrkPattern := false.B

            sbMsgExchanger.io.rxRefBitPattern.valid := true.B
            sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_VALVREF_START_REQ

            sbMsgExchanger.io.req.valid := sbMsgExchanger.received
            sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
              SBM.MBTRAIN_VALVREF_START_RESP
            )

            when(sbMsgExchanger.io.exchDone) {
              nextSubstate := MBTrainSubstate.s1
            }
          }
        }

        // Here `start` only enables the responders. Each one runs with its own
        // request.
        is(MBTrainSubstate.s1) { // END
          io.rxPtTestRespIntfIo.start := !sbMsgExchanger.received
          io.rxEyeSweepRespIntfIo.start := !sbMsgExchanger.received
          io.rxPtTestRespIntfIo.patternType := PatternSelect.VALTRAIN
          io.rxEyeSweepRespIntfIo.patternType := PatternSelect.VALTRAIN

          // Result of the remote's sweep goes to software through the
          // result FIFO
          when(io.rxEyeSweepRespIntfIo.remoteEyeSweepTestResults.valid) {
            io.remoteRxSweepResults.valid := true.B
            io.remoteRxSweepResults.bits := io.rxEyeSweepRespIntfIo.remoteEyeSweepTestResults.bits
          }

          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_VALVREF_END_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_VALVREF_END_RESP
          )

          responderRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sDATAVREF
            nextSubstate := MBTrainSubstate.s0
          }
        }
      }
    }
    is(MBTrainState.sDATAVREF) {
      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_DATAVREF_START_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_DATAVREF_START_RESP
          )

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // END
          io.rxPtTestRespIntfIo.start := !sbMsgExchanger.received
          io.rxEyeSweepRespIntfIo.start := !sbMsgExchanger.received
          io.rxPtTestRespIntfIo.patternType := PatternSelect.LFSR
          io.rxEyeSweepRespIntfIo.patternType := PatternSelect.LFSR

          when(io.rxEyeSweepRespIntfIo.remoteEyeSweepTestResults.valid) {
            io.remoteRxSweepResults.valid := true.B
            io.remoteRxSweepResults.bits := io.rxEyeSweepRespIntfIo.remoteEyeSweepTestResults.bits
          }

          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_DATAVREF_END_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_DATAVREF_END_RESP
          )

          responderRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sSPEEDIDLE
            nextSubstate := MBTrainSubstate.s0
          }
        }
      }
    }
    is(MBTrainState.sSPEEDIDLE) {
      // Width is already set when SPEEDIDLE starts
      sbMsgExchanger.io.rxRefBitPattern.valid := true.B
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_SPEEDIDLE_DONE_REQ

      sbMsgExchanger.io.req.valid := sbMsgExchanger.received
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
        SBM.MBTRAIN_SPEEDIDLE_DONE_RESP
      )
      responderRdy := sbMsgExchanger.io.exchDone

      // There are no sub-steps here, so both ready signals can already be set
      // at the entry
      when(io.requesterRdy && io.responderRdy && sbMsgExchanger.io.exchDone) {
        nextState := MBTrainState.sTXSELFCAL
      }
    }
    is(MBTrainState.sTXSELFCAL) {
      sbMsgExchanger.io.rxRefBitPattern.valid := true.B
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_TXSELFCAL_DONE_REQ

      sbMsgExchanger.io.req.valid := sbMsgExchanger.received
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
        SBM.MBTRAIN_TXSELFCAL_DONE_RESP
      )
      responderRdy := sbMsgExchanger.io.exchDone
      when(io.requesterRdy && io.responderRdy) {
        nextState := MBTrainState.sRXCLKCAL
      }
    }
    is(MBTrainState.sRXCLKCAL) {
      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_RXCLKCAL_START_REQ

          when(sbMsgExchanger.received) {
            rxClkCalSendFwClkPattern := true.B
            rxClkCalSendTrkPattern := true.B
          }

          // Clock and Track start before the response, and only the word
          // that the PHY has taken shows that they run
          sbMsgExchanger.io.req.valid := sbMsgExchanger.received &&
            rxClkCalSendFwClkPattern && io.clockAndTrackRun
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_RXCLKCAL_START_RESP
          )

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // DONE
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_RXCLKCAL_DONE_REQ

          when(sbMsgExchanger.received) {
            rxClkCalSendFwClkPattern := false.B
            rxClkCalSendTrkPattern := false.B
          }

          // Track stops before this response, and in Strobe mode also the clock
          sbMsgExchanger.io.req.valid := sbMsgExchanger.received &&
            !rxClkCalSendFwClkPattern && !io.clockAndTrackRun
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_RXCLKCAL_DONE_RESP
          )

          responderRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sVALTRAINCENTER
            nextSubstate := MBTrainSubstate.s0
          }
        }
      }
    }
    is(MBTrainState.sVALTRAINCENTER) {
      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_VALTRAINCENTER_START_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_VALTRAINCENTER_START_RESP
          )

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // DONE
          io.txPtTestRespIntfIo.start := !sbMsgExchanger.received
          io.txEyeSweepRespIntfIo.start := !sbMsgExchanger.received
          io.txPtTestRespIntfIo.patternType := PatternSelect.VALTRAIN
          io.txEyeSweepRespIntfIo.patternType := PatternSelect.VALTRAIN

          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_VALTRAINCENTER_DONE_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_VALTRAINCENTER_DONE_RESP
          )

          responderRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sVALTRAINVREF
            nextSubstate := MBTrainSubstate.s0
          }
        }
      }
    }
    is(MBTrainState.sVALTRAINVREF) {
      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_VALTRAINVREF_START_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_VALTRAINVREF_START_RESP
          )

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // DONE
          io.rxPtTestRespIntfIo.start := !sbMsgExchanger.received
          io.rxEyeSweepRespIntfIo.start := !sbMsgExchanger.received
          io.rxPtTestRespIntfIo.patternType := PatternSelect.VALTRAIN
          io.rxEyeSweepRespIntfIo.patternType := PatternSelect.VALTRAIN

          when(io.rxEyeSweepRespIntfIo.remoteEyeSweepTestResults.valid) {
            io.remoteRxSweepResults.valid := true.B
            io.remoteRxSweepResults.bits := io.rxEyeSweepRespIntfIo.remoteEyeSweepTestResults.bits
          }

          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_VALTRAINVREF_DONE_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_VALTRAINVREF_DONE_RESP
          )

          responderRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sDATATRAINCENTER1
            nextSubstate := MBTrainSubstate.s0
          }
        }
      }
    }
    is(MBTrainState.sDATATRAINCENTER1) {
      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_DATATRAINCENTER1_START_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_DATATRAINCENTER1_START_RESP
          )

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // END
          io.txPtTestRespIntfIo.start := !sbMsgExchanger.received
          io.txEyeSweepRespIntfIo.start := !sbMsgExchanger.received
          io.txPtTestRespIntfIo.patternType := PatternSelect.LFSR
          io.txEyeSweepRespIntfIo.patternType := PatternSelect.LFSR

          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_DATATRAINCENTER1_END_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_DATATRAINCENTER1_END_RESP
          )

          responderRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sDATATRAINVREF
            nextSubstate := MBTrainSubstate.s0
          }
        }
      }
    }
    is(MBTrainState.sDATATRAINVREF) {
      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_DATATRAINVREF_START_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_DATATRAINVREF_START_RESP
          )

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // END
          io.rxPtTestRespIntfIo.start := !sbMsgExchanger.received
          io.rxEyeSweepRespIntfIo.start := !sbMsgExchanger.received
          io.rxPtTestRespIntfIo.patternType := PatternSelect.LFSR
          io.rxEyeSweepRespIntfIo.patternType := PatternSelect.LFSR

          when(io.rxEyeSweepRespIntfIo.remoteEyeSweepTestResults.valid) {
            io.remoteRxSweepResults.valid := true.B
            io.remoteRxSweepResults.bits := io.rxEyeSweepRespIntfIo.remoteEyeSweepTestResults.bits
          }

          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_DATATRAINVREF_END_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_DATATRAINVREF_END_RESP
          )

          responderRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sRXDESKEW
            nextSubstate := MBTrainSubstate.s0
          }
        }
      }
    }
    is(MBTrainState.sRXDESKEW) {
      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_RXDESKEW_START_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_RXDESKEW_START_RESP
          )

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // END
          io.rxPtTestRespIntfIo.start := !sbMsgExchanger.received
          io.rxEyeSweepRespIntfIo.start := !sbMsgExchanger.received
          io.rxPtTestRespIntfIo.patternType := PatternSelect.LFSR
          io.rxEyeSweepRespIntfIo.patternType := PatternSelect.LFSR

          when(io.rxEyeSweepRespIntfIo.remoteEyeSweepTestResults.valid) {
            io.remoteRxSweepResults.valid := true.B
            io.remoteRxSweepResults.bits := io.rxEyeSweepRespIntfIo.remoteEyeSweepTestResults.bits
          }

          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_RXDESKEW_END_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_RXDESKEW_END_RESP
          )

          responderRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sDATATRAINCENTER2
            nextSubstate := MBTrainSubstate.s0
          }
        }
      }
    }
    is(MBTrainState.sDATATRAINCENTER2) {
      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_DATATRAINCENTER2_START_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_DATATRAINCENTER2_START_RESP
          )

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // END
          io.txPtTestRespIntfIo.start := !sbMsgExchanger.received
          io.txEyeSweepRespIntfIo.start := !sbMsgExchanger.received
          io.txPtTestRespIntfIo.patternType := PatternSelect.LFSR
          io.txEyeSweepRespIntfIo.patternType := PatternSelect.LFSR

          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_DATATRAINCENTER2_END_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_DATATRAINCENTER2_END_RESP
          )

          responderRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBTrainState.sLINKSPEED
            nextSubstate := MBTrainSubstate.s0
          }
        }
      }
    }
    is(MBTrainState.sLINKSPEED) {
      // Remote that has answered our exit leaves at once, and may have
      // canceled a request or a test of its own. So this doesn't wait for it,
      // but a request that the remote did send is still answered below.
      when(
        io.requesterRdy && (substateReg === MBTrainSubstate.s0 ||
          substateReg === MBTrainSubstate.s1 ||
          substateReg === MBTrainSubstate.s2 ||
          substateReg === MBTrainSubstate.s3)
      ) {
        when(io.localInitiatingExitToPhyRetrain) {
          nextSubstate := MBTrainSubstate.s8
        }.elsewhen(io.localInitiatingWidthDegrade) {
          nextSubstate := MBTrainSubstate.s9
        }.elsewhen(io.localInitiatingSpeedDegrade) {
          nextSubstate := MBTrainSubstate.s10
        }
      }

      switch(substateReg) {
        is(MBTrainSubstate.s0) { // START
          ptTestDoneInLinkSpeed := false.B
          remoteErrorInLinkspeedFlag := false.B
          remoteExitingToRepairFlag := false.B
          remoteExitingToSpeedDegradeFlag := false.B
          remoteExitingToPhyretrainFlag := false.B

          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_LINKSPEED_START_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_LINKSPEED_START_RESP
          )

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) {
          io.txPtTestRespIntfIo.start := !ptTestDoneInLinkSpeed
          io.txPtTestRespIntfIo.patternType := PatternSelect.LFSR

          when(io.txPtTestRespIntfIo.done) {
            ptTestDoneInLinkSpeed := true.B
          }

          when(ptTestDoneInLinkSpeed && io.sbLaneIo.rx.valid) {
            when(
              SBMsgCompare(
                io.sbLaneIo.rx.bits.data,
                SBM.MBTRAIN_LINKSPEED_ERROR_REQ
              )
            ) {
              io.sbLaneIo.rx.ready := true.B
              nextSubstate := MBTrainSubstate.s2
            }.elsewhen(
              SBMsgCompare(
                io.sbLaneIo.rx.bits.data,
                SBM.MBTRAIN_LINKSPEED_EXIT_TO_PHY_RETRAIN_REQ
              )
            ) {
              io.sbLaneIo.rx.ready := true.B
              nextSubstate := MBTrainSubstate.s6
            }.elsewhen(
              SBMsgCompare(
                io.sbLaneIo.rx.bits.data,
                SBM.MBTRAIN_LINKSPEED_DONE_REQ
              )
            ) {
              io.sbLaneIo.rx.ready := true.B
              nextSubstate := MBTrainSubstate.s7
            }
          }
        }
        is(MBTrainSubstate.s2) { // ERROR REQ RECEIVED
          remoteErrorInLinkspeedFlag := true.B

          when(localCompletedSteps1And2 && localNotInitiatingPhyRetrain) {
            io.doElectricalIdleRx := true.B
            sbMsgExchanger.io.req.valid := true.B
            sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
              SBM.MBTRAIN_LINKSPEED_ERROR_RESP
            )
          }

          when(io.localInitiatingExitToPhyRetrain) {
            nextSubstate := MBTrainSubstate.s8
          }.elsewhen(sbMsgExchanger.sent) {
            nextSubstate := MBTrainSubstate.s3
          }
        }
        is(MBTrainSubstate.s3) { // WAIT FOR EXIT REQ
          io.doElectricalIdleRx := true.B
          when(io.sbLaneIo.rx.valid) {
            when(
              SBMsgCompare(
                io.sbLaneIo.rx.bits.data,
                SBM.MBTRAIN_LINKSPEED_EXIT_TO_REPAIR_REQ
              )
            ) {
              io.sbLaneIo.rx.ready := true.B
              nextSubstate := MBTrainSubstate.s4
            }.elsewhen(
              SBMsgCompare(
                io.sbLaneIo.rx.bits.data,
                SBM.MBTRAIN_LINKSPEED_EXIT_TO_SPEED_DEGRADE_REQ
              )
            ) {
              io.sbLaneIo.rx.ready := true.B
              nextSubstate := MBTrainSubstate.s5
            }
          }
        }
        is(MBTrainSubstate.s4) { // EXIT TO REPAIR REQ RECEIVED
          io.doElectricalIdleRx := true.B

          when(localNotInitiatingSpeedDegrade) {
            sbMsgExchanger.io.req.valid := true.B
            sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
              SBM.MBTRAIN_LINKSPEED_EXIT_TO_REPAIR_RESP
            )
          }

          remoteExitingToRepairFlag := sbMsgExchanger.sent

          responderRdy := remoteExitingToRepairFlag
          when(io.localInitiatingSpeedDegrade) {
            nextSubstate := MBTrainSubstate.s10
          }.elsewhen(io.responderRdy && io.requesterRdy) {
            nextSubstate := MBTrainSubstate.s0
            nextState := MBTrainState.sREPAIR
          }
        }
        is(MBTrainSubstate.s5) { // EXIT TO SPEED DEGRADE REQ RECEIVED
          io.doElectricalIdleRx := true.B

          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_LINKSPEED_EXIT_TO_SPEED_DEGRADE_RESP
          )

          remoteExitingToSpeedDegradeFlag := sbMsgExchanger.sent

          responderRdy := remoteExitingToSpeedDegradeFlag
          when(io.responderRdy && io.requesterRdy) {
            nextSubstate := MBTrainSubstate.s0
            nextState := MBTrainState.sSPEEDIDLE
          }
        }
        is(MBTrainSubstate.s6) { // EXIT TO PHY RETRAIN REQ RECEIVED
          // Remote leaves with our answer and would cut off a test of ours,
          // so that test ends first
          sbMsgExchanger.io.req.valid := localCompletedSteps1And2
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_LINKSPEED_EXIT_TO_PHY_RETRAIN_RESP
          )

          remoteExitingToPhyretrainFlag := sbMsgExchanger.sent

          responderRdy := remoteExitingToPhyretrainFlag
          when(io.requesterRdy && io.responderRdy) {
            nextSubstate := MBTrainSubstate.s0
            nextState := MBTrainState.sTOPHYRETRAIN
          }
        }
        is(MBTrainSubstate.s7) { // DONE REQ RECEIVED
          sbMsgExchanger.io.req.valid := io.localInitiatingDone
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_LINKSPEED_DONE_RESP
          )

          // Our error req cancels the done req
          responderRdy := sbMsgExchanger.sent && !io.localInitiatingError

          when(io.localInitiatingExitToPhyRetrain) {
            nextSubstate := MBTrainSubstate.s8
          }.elsewhen(io.localInitiatingWidthDegrade) {
            nextSubstate := MBTrainSubstate.s9
          }.elsewhen(io.localInitiatingSpeedDegrade) {
            nextSubstate := MBTrainSubstate.s10
          }.elsewhen(io.requesterRdy && io.responderRdy) {
            nextSubstate := MBTrainSubstate.s0
            nextState := MBTrainState.sTOLINKINIT
          }
        }
        is(MBTrainSubstate.s8) { // LEAVE FOR PHYRETRAIN
          responderRdy := true.B
          when(io.responderRdy && io.requesterRdy) {
            nextSubstate := MBTrainSubstate.s0
            nextState := MBTrainState.sTOPHYRETRAIN
          }
        }
        is(MBTrainSubstate.s9) { // LEAVE FOR REPAIR
          io.doElectricalIdleRx := true.B
          responderRdy := true.B
          when(io.responderRdy && io.requesterRdy) {
            nextSubstate := MBTrainSubstate.s0
            nextState := MBTrainState.sREPAIR
          }
        }
        is(MBTrainSubstate.s10) { // LEAVE FOR SPEEDIDLE
          io.doElectricalIdleRx := true.B
          responderRdy := true.B
          when(io.responderRdy && io.requesterRdy) {
            nextSubstate := MBTrainSubstate.s0
            nextState := MBTrainState.sSPEEDIDLE
          }
        }
      }
    }
    is(MBTrainState.sREPAIR) {
      switch(substateReg) {
        is(MBTrainSubstate.s0) { // INIT
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_REPAIR_INIT_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_REPAIR_INIT_RESP
          )

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s1
          }
        }
        is(MBTrainSubstate.s1) { // APPLY DEGRADE
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_REPAIR_APPLY_DEGRADE_REQ

          when(sbMsgExchanger.reply.valid) {
            val isWidth = PatternLaneMap
              .isWidth(incRemoteFuncLanesWire, io.interpretBy8Lane)
            errorDetectedWire := !isWidth
            widthChanged := isWidth && rxLanes =/= currRemoteFunctionalLanesWire
          }

          // Confirms that both of our widths are set. The remote's request can
          // arrive before ours, which waits for its init resp.
          sbMsgExchanger.io.req.valid := sbMsgExchanger.received &&
            io.localTxWidthSet && !errorDetected
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_REPAIR_APPLY_DEGRADE_RESP
          )

          // Waiting for both ready signals would be a deadlock, so this
          // continues with its own exchange
          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBTrainSubstate.s2
          }
        }
        is(MBTrainSubstate.s2) { // END
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBTRAIN_REPAIR_END_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBTRAIN_REPAIR_END_RESP
          )
          responderRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextSubstate := MBTrainSubstate.s0
            nextState := MBTrainState.sTXSELFCAL
          }
        }
      }
    }
    is(MBTrainState.sTOPHYRETRAIN) {
      when(io.goToState.valid) {
        nextSubstate := MBTrainSubstate.s0
        switch(io.goToState.bits) {
          is(MBTrainGoToState.goToSPEEDIDLE) {
            nextState := MBTrainState.sSPEEDIDLE
          }
          is(MBTrainGoToState.goToTXSELFCAL) {
            nextState := MBTrainState.sTXSELFCAL
          }
          is(MBTrainGoToState.goToREPAIR) {
            nextState := MBTrainState.sREPAIR
          }
        }
      }
    }
    is(MBTrainState.sTOLINKINIT) {
      io.done := true.B
      when(io.goToState.valid) {
        nextSubstate := MBTrainSubstate.s0
        switch(io.goToState.bits) {
          is(MBTrainGoToState.goToSPEEDIDLE) {
            nextState := MBTrainState.sSPEEDIDLE
          }
          is(MBTrainGoToState.goToTXSELFCAL) {
            nextState := MBTrainState.sTXSELFCAL
          }
          is(MBTrainGoToState.goToREPAIR) {
            nextState := MBTrainState.sREPAIR
          }
        }
      }
    }
  }
}

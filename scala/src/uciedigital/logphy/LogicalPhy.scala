/*
  The Logical PHY behind RDI, for the standard package in Raw format
 */

package edu.berkeley.cs.uciedigital.logphy

import edu.berkeley.cs.uciedigital.rdi._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.sideband._
import edu.berkeley.cs.uciedigital.utils.Sync3
import edu.berkeley.cs.uciedigital.utils.ResetRRArbiter
import chisel3._
import chisel3.layer.block
import chisel3.layers.Verification
import chisel3.util._

class LogicalPhySidebandStatusIO extends Bundle {
  val sbParityErrSeen = Output(Bool())
  val sbParityErrEvent = Output(Bool())
  val sbRxPriorityQueuesFullSeen = Output(Bool())
  val sbDeserializerTimedoutSeen = Output(Bool())
  val sbRdiHandshakeTimedoutSeen = Output(Bool())
  val sbInvalidRouteUpperSeen = Output(Bool())
  val sbInvalidRouteCurrSeen = Output(Bool())
  val sbInvalidRouteLowerSeen = Output(Bool())
  val sbUnhandledCurrentLayerMsgSeen = Output(Bool())
  val sbFirstFaultValid = Output(Bool())
  val sbFirstFaultOpcode = Output(UInt(5.W))
  val sbFirstFaultHeader = Output(UInt(64.W))
}

// Hand-built sites need VendorTrainerCtrl.tieOff and RxRecalCtrl.tieOff,
// or elaboration fails.
class LogicalPhyCtrlIO(retryW: Int, afeParams: AfeParams) extends Bundle {
  val pwrGood = Input(Bool())
  val retryTrainingAmt = Input(UInt(retryW.W))
  // MBINIT.REPAIRCLK reports every clock lane as passing without looking,
  // and asks the PHY for no clock-detect switch
  val repairClkBypass = Input(Bool())
  val localPhyParamSettings = Flipped(Valid(new PHYParamExchangeIO()))
  val linkTrainingParameters = new LinkOperationParameters()
  val swStartLinkTraining = Input(Bool())
  val remoteLinkErrorLogged = Input(Bool())
  val phyInitControl = Input(UInt(3.W))
  val resumeTrainingPending = Input(Bool())
  val trainingPaused = Output(Bool())
  val resumeTrainingDone = Output(Bool())
  val linkOpParamOverride = Input(Bool())
  val maxErrorThresholdPerLane = Input(UInt(16.W))
  val rxCompareLaneMask = Input(UInt(afeParams.mbLanes.W))
  val remoteRxTerminated = Input(Bool())
  // Postamble words our TX sends in strobe mode, in Active and in training
  // from MBTRAIN.VALTRAINCENTER, 0 for the spec's
  val remoteRxPostambleWords =
    Input(UInt(MainbandClockWaveform.postambleWordsWidth.W))
  // Our TX parks its forwarded clock low in every gap, not alternating
  val txClkParkLow = Input(Bool())
  val targetWidthCode = Input(UInt(3.W))
  val txEqEnable = Input(Bool())
  val rxTermEnable = Input(Bool())
  val changeInRuntimeLinkCtrlRegsDetected = Input(Bool())
  val runtimeLinkCtrlBusyBit = Input(Bool())
  val runtimeRequestForRepair = Input(Bool())
  val runtimeLaneRepairId = Input(UInt(7.W))
  val injectStuckAt = Input(Bool())
  val trainerCtrl = Input(new VendorTrainerCtrl(afeParams))
  val trainerStatus = Output(new VendorTrainerStatus(afeParams))
  val rxRecalCtrl = Input(new RxRecalCtrl)
  val rxRecalStatus = Output(new RxRecalStatus)
}

class LogicalPhyStatusIO extends Bundle {
  val ltState = Output(LTState())
  val currentState = Output(LTSMState())
  val trainingTimedout = Output(Bool())
  val clearRuntimeLinkCtrlBusyBit = Output(Bool())
  val fatalTrainingError = Output(Bool())
  val negotiatedPhyParamSettings = Valid(new PHYParamExchangeIO())
  val linkWidth = Output(LinkWidth())
  val freqSel = Output(SpeedMode())
  val doLaneReversal = Output(Bool())
  val widthDegraded = Output(Bool())
  val rxLaneMask = Output(UInt(16.W))
  val rxLaneMapCommit = Output(Bool())
  val remoteClockPhase = Output(Bool())
  val initLinkWidth = Output(LinkWidth())
  val remoteLinkErrorRequest = Output(Bool())
  val sideband = new LogicalPhySidebandStatusIO()
}

class LogicalPhyAnalogIO(afeParams: AfeParams, sbParams: SidebandParams)
    extends Bundle {
  val mainband = new MainbandLaneIO(afeParams)
  val sidebandLink = new SidebandPhyLinkIO(sbParams.sbLinkWidth)
  val phy = new AnalogSignalIO(afeParams)
}

// separateDivClocks false means one divided clock, so every crossing is a wire
class LogicalPhy(
    afeParams: AfeParams = new AfeParams(),
    sbParams: SidebandParams = new SidebandParams(),
    rdiParams: RdiParams = RdiParams(64, 32),
    retryW: Int = 10,
    desTimeoutCycles: Int = 512,
    queueDepths: SidebandPriorityQueueDepths = SidebandPriorityQueueDepths(),
    separateDivClocks: Boolean = false
) extends Module {
  val io = IO(new Bundle {
    val rdi = new Rdi(rdiParams)
    val ctrl = new LogicalPhyCtrlIO(retryW, afeParams)
    val status = new LogicalPhyStatusIO()
    val analog = new LogicalPhyAnalogIO(afeParams, sbParams)
    val clkRst = new MainbandClkRstIO
    val hwTuner = Flipped(new TunerIO(afeParams))
  })

  // ===========================================================================
  // Modules
  // ===========================================================================
  val ltsm = Module(new LinkTrainingSM(sbParams, afeParams, retryW))
  val rdiController = Module(new RDIController(sbParams))
  val trainer = Module(new Trainer(afeParams))
  val scramblerResetCrossing = Module(
    new ScramblerResetCrossing(separateDivClocks)
  )
  val logPhySidebandChannel = Module(
    new LogPhySidebandChannel(
      sbMsgWidth = sbParams.sbNodeMsgWidth,
      sbLinkWidth = sbParams.sbLinkWidth,
      rdiNcWidth = rdiParams.ncWidth,
      numCredits = sbParams.maxCrd,
      desTimeoutCycles = desTimeoutCycles,
      queueDepths = queueDepths
    )
  )

  // ===========================================================================
  // Sideband channel control
  // ===========================================================================
  val rdiStateSts = rdiController.io.rdi.plStateSts
  val previousRdiStateSts = RegNext(rdiStateSts, RDIState.reset)
  val newRdiEpoch = previousRdiStateSts === RDIState.reset &&
    rdiStateSts === RDIState.active

  // A flop, because it drives async clears in the sideband receiver
  val clearParityContainment = RegNext(
    previousRdiStateSts === RDIState.linkError &&
      rdiStateSts === RDIState.reset,
    false.B
  )
  val flushRegAccess =
    rdiStateSts === RDIState.reset ||
      rdiStateSts === RDIState.linkReset ||
      rdiStateSts === RDIState.linkError ||
      io.rdi.lpStateReq === RDIStateReq.linkReset ||
      io.rdi.lpLinkError || ltsm.io.forceRdiLinkError || newRdiEpoch
  logPhySidebandChannel.io.linkReset := ltsm.io.sbCtrlIo.sbReset
  logPhySidebandChannel.io.flushRegAccess := flushRegAccess
  logPhySidebandChannel.io.clearParityContainment := clearParityContainment
  val sidebandParityErrorEvent =
    logPhySidebandChannel.io.layer.status.sbParityErrEvent ||
      ltsm.io.sbInitParityError

  // ===========================================================================
  // Control and status
  // ===========================================================================
  ltsm.io.pwrGood := io.ctrl.pwrGood
  ltsm.io.retryTrainingAmt := io.ctrl.retryTrainingAmt
  ltsm.io.repairClkBypass := io.ctrl.repairClkBypass
  ltsm.io.localPhyParamSettings <> io.ctrl.localPhyParamSettings
  ltsm.io.linkTrainingParameters <> io.ctrl.linkTrainingParameters
  ltsm.io.swStartLinkTraining := io.ctrl.swStartLinkTraining
  ltsm.io.phyInitControl := io.ctrl.phyInitControl
  ltsm.io.resumeTrainingPending := io.ctrl.resumeTrainingPending
  io.ctrl.trainingPaused := ltsm.io.trainingPaused
  io.ctrl.resumeTrainingDone := ltsm.io.resumeTrainingDone
  ltsm.io.linkOpParamOverride := io.ctrl.linkOpParamOverride

  // No register carries the remote's termination, so the vendor block does
  ltsm.io.remoteRxTerminated := io.ctrl.remoteRxTerminated
  ltsm.io.rxRecalCtrl := io.ctrl.rxRecalCtrl
  io.ctrl.rxRecalStatus := ltsm.io.rxRecalStatus
  ltsm.io.maxErrorThresholdPerLane := io.ctrl.maxErrorThresholdPerLane
  ltsm.io.changeInRuntimeLinkCtrlRegsDetected := io.ctrl.changeInRuntimeLinkCtrlRegsDetected
  ltsm.io.runtimeLinkCtrlBusyBit := io.ctrl.runtimeLinkCtrlBusyBit
  ltsm.io.runtimeRequestForRepair := io.ctrl.runtimeRequestForRepair
  ltsm.io.runtimeLaneRepairId := io.ctrl.runtimeLaneRepairId
  ltsm.io.injectStuckAt := io.ctrl.injectStuckAt

  io.status.ltState := ltsm.io.ltState
  io.status.currentState := ltsm.io.currentState
  io.status.trainingTimedout := ltsm.io.trainingTimedout
  io.status.clearRuntimeLinkCtrlBusyBit := ltsm.io.clearRuntimeLinkCtrlBusyBit
  io.status.fatalTrainingError := ltsm.io.fatalTrainingError
  io.status.negotiatedPhyParamSettings := ltsm.io.negotiatedPhyParamSettings
  io.status.freqSel := ltsm.io.phyCtrlIo.freqSel
  io.status.doLaneReversal := ltsm.io.doLaneReversal
  io.status.widthDegraded := ltsm.io.widthDegraded

  // One cycle late, so rxLaneMask already holds the new map
  io.status.rxLaneMapCommit :=
    RegNext(ltsm.io.widthWrite.rxValid && !ltsm.io.widthReset, false.B)
  io.status.remoteClockPhase := ltsm.io.remoteAdvertisedClockPhase.asBool
  io.status.rxLaneMask := ltsm.io.rxLaneMask
  io.status.remoteLinkErrorRequest := rdiController.io.remoteLinkErrorRequest

  trainer.io.phyTrainIo <> ltsm.io.phyTrainIo

  // ===========================================================================
  // RDI control and sideband config
  // ===========================================================================
  val phyInRecenter =
    (ltsm.io.ltState === LTState.sSBINIT) ||
      (ltsm.io.ltState === LTState.sMBINIT) ||
      (ltsm.io.ltState === LTState.sMBTRAIN) ||
      (ltsm.io.ltState === LTState.sPHYRETRAIN)

  rdiController.io.rdi.lpStateReq := io.rdi.lpStateReq
  rdiController.io.rdi.lpWakeReq := io.rdi.lpWakeReq
  rdiController.io.rdi.lpClkAck := io.rdi.lpClkAck

  // lp_stallack comes on txLclk. The handshake waits on levels, so Sync3 is
  // safe.
  val lpStallAckSync =
    Sync3(io.rdi.lpStallAck, false.B, !separateDivClocks)
  rdiController.io.rdi.lpStallAck := lpStallAckSync
  rdiController.io.ltsmState := ltsm.io.ltState
  rdiController.io.doRdiBringup := ltsm.io.rdi.doRdiBringup
  rdiController.io.trainingTimeout := ltsm.io.trainingTimedout
  rdiController.io.internalLinkError :=
    ltsm.io.forceRdiLinkError || sidebandParityErrorEvent
  rdiController.io.linkErrorHold := io.rdi.lpLinkError

  // Ask for Reset once software clears the logged remote LinkError
  val remoteLinkErrorCleared =
    (ltsm.io.ltState === LTState.sTRAINERROR) &&
      rdiController.io.remoteOnlyLinkError && !io.ctrl.remoteLinkErrorLogged
  rdiController.io.internalReset :=
    (ltsm.io.ltState === LTState.sRESET) || remoteLinkErrorCleared
  rdiController.io.plPhyInRecenter := phyInRecenter
  rdiController.io.cfgSidebandActive := logPhySidebandChannel.io.rdi.activity

  ltsm.io.rdi.plStateSts := rdiController.io.rdi.plStateSts
  ltsm.io.rdi.lpStateReq := io.rdi.lpStateReq

  logPhySidebandChannel.io.rdi.in.valid := io.rdi.lpCfgVld
  logPhySidebandChannel.io.rdi.in.bits := io.rdi.lpCfg
  logPhySidebandChannel.io.rdi.txCreditReturn := io.rdi.lpCfgCrd

  // pl_cfg waits for lp_clk_ack, at a packet start only
  logPhySidebandChannel.io.rdi.txHold := !rdiController.io.cfgClockReady

  io.rdi.plCfg := logPhySidebandChannel.io.rdi.out.bits
  io.rdi.plCfgVld := logPhySidebandChannel.io.rdi.out.valid
  io.rdi.plCfgCrd := logPhySidebandChannel.io.rdi.rxCreditReturn

  // ===========================================================================
  // Sideband packet arbitration
  // ===========================================================================
  val sidebandRxQueue = Module(
    new Queue(
      new SbLinkRxWord(sbParams.sbNodeMsgWidth),
      1,
      pipe = true,
      flow = false
    )
  )
  sidebandRxQueue.io.enq <> logPhySidebandChannel.io.layer.out

  val sidebandRxReadyLtsm = WireDefault(false.B)
  val sidebandRxReadyRdi = WireDefault(false.B)
  val sidebandRxUnhandled = WireDefault(false.B)

  // In RESET only RAW words go to the LTSM, and RDI never takes a RAW word.
  val sidebandRxInReset = ltsm.io.ltState === LTState.sRESET
  val sidebandRxToLtsm =
    sidebandRxQueue.io.deq.bits.isRaw || !sidebandRxInReset

  ltsm.io.sbLaneIo.rx.valid := sidebandRxQueue.io.deq.valid && sidebandRxToLtsm
  ltsm.io.sbLaneIo.rx.bits.data := sidebandRxQueue.io.deq.bits.data
  sidebandRxReadyLtsm := ltsm.io.sbLaneIo.rx.ready && sidebandRxToLtsm

  // SBINIT drains every word, so a packet still in flight from before RESET
  // goes only to the LTSM there, or the RDI could take it too.
  val sidebandRxInSbinit = ltsm.io.ltState === LTState.sSBINIT
  rdiController.io.sbLaneIo.rx.valid :=
    sidebandRxQueue.io.deq.valid && !sidebandRxQueue.io.deq.bits.isRaw &&
      !sidebandRxInSbinit
  rdiController.io.sbLaneIo.rx.bits.data := sidebandRxQueue.io.deq.bits.data
  sidebandRxReadyRdi := rdiController.io.sbLaneIo.rx.ready

  sidebandRxUnhandled := sidebandRxQueue.io.deq.valid && !sidebandRxReadyLtsm && !sidebandRxReadyRdi

  // A packet left in the queue at RESET entry is dropped, and is no fault
  val sidebandRxFault = sidebandRxUnhandled && !sidebandRxInReset

  val sbParityErrSeen = RegInit(false.B)
  val sbRxPriorityQueuesFullSeen = RegInit(false.B)
  val sbDeserializerTimedoutSeen = RegInit(false.B)

  // The error log bit excludes training, so it is the RDI handshake timeout
  val rdiHandshakeTimedoutSeen = RegInit(false.B)
  when(rdiController.io.handshakeTimedOut) {
    rdiHandshakeTimedoutSeen := true.B
  }
  val sbInvalidRouteUpperSeen = RegInit(false.B)
  val sbInvalidRouteCurrSeen = RegInit(false.B)
  val sbInvalidRouteLowerSeen = RegInit(false.B)
  val sbUnhandledCurrentLayerMsgSeen = RegInit(false.B)
  val sbFirstFaultValid = RegInit(false.B)
  val sbFirstFaultOpcode = RegInit(0.U(5.W))
  val sbFirstFaultHeader = RegInit(0.U(64.W))

  when(
    logPhySidebandChannel.io.layer.status.sbParityErr ||
      ltsm.io.sbInitParityError
  ) {
    sbParityErrSeen := true.B
  }
  when(logPhySidebandChannel.io.layer.status.rxPriorityQueuesFull) {
    sbRxPriorityQueuesFullSeen := true.B
  }
  when(logPhySidebandChannel.io.layer.status.desTimedout) {
    sbDeserializerTimedoutSeen := true.B
  }
  when(logPhySidebandChannel.io.layer.status.invalidRouteUpper) {
    sbInvalidRouteUpperSeen := true.B
  }
  when(logPhySidebandChannel.io.layer.status.invalidRouteCurr) {
    sbInvalidRouteCurrSeen := true.B
  }
  when(logPhySidebandChannel.io.layer.status.invalidRouteLower) {
    sbInvalidRouteLowerSeen := true.B
  }

  // An unsupported Vendor Defined message is discarded with no error
  val rxIsVendorDefined =
    SBMsgField.isVendorDefined(sidebandRxQueue.io.deq.bits.data)
  val sidebandRxError = sidebandRxFault && !rxIsVendorDefined
  when(sidebandRxError) {
    sbUnhandledCurrentLayerMsgSeen := true.B
  }

  sidebandRxQueue.io.deq.ready := sidebandRxReadyLtsm || sidebandRxReadyRdi || sidebandRxUnhandled

  val sidebandTxArbiter = Module(
    new ResetRRArbiter(UInt(sbParams.sbNodeMsgWidth.W), 2)
  )
  sidebandTxArbiter.io.in(0).valid := ltsm.io.sbLaneIo.tx.valid
  sidebandTxArbiter.io.in(0).bits := ltsm.io.sbLaneIo.tx.bits.data
  ltsm.io.sbLaneIo.tx.ready := sidebandTxArbiter.io.in(0).ready

  sidebandTxArbiter.io.in(1).valid := rdiController.io.sbLaneIo.tx.valid
  sidebandTxArbiter.io.in(1).bits := rdiController.io.sbLaneIo.tx.bits.data
  rdiController.io.sbLaneIo.tx.ready := sidebandTxArbiter.io.in(1).ready

  val sidebandTxQueue = Module(
    new Queue(UInt(sbParams.sbNodeMsgWidth.W), 1, pipe = true, flow = false)
  )

  val sbTxFrozen = ltsm.io.sbCtrlIo.freezeAcceptingPackets
  sidebandTxQueue.io.enq.valid :=
    sidebandTxArbiter.io.out.valid && !sbTxFrozen
  sidebandTxQueue.io.enq.bits := sidebandTxArbiter.io.out.bits
  sidebandTxArbiter.io.out.ready :=
    sidebandTxQueue.io.enq.ready && !sbTxFrozen
  logPhySidebandChannel.io.layer.in <> sidebandTxQueue.io.deq

  // A discarded Vendor Defined message is no fault, so it never takes the log
  val firstFaultSeen = WireDefault(
    sidebandRxError ||
      logPhySidebandChannel.io.layer.status.invalidRouteCurr ||
      logPhySidebandChannel.io.layer.status.invalidRouteUpper ||
      logPhySidebandChannel.io.layer.status.invalidRouteLower ||
      logPhySidebandChannel.io.layer.status.sbParityErr ||
      logPhySidebandChannel.io.layer.status.rxPriorityQueuesFull ||
      logPhySidebandChannel.io.layer.status.desTimedout
  )
  val firstFaultPacket = WireDefault(0.U(sbParams.sbNodeMsgWidth.W))
  when(sidebandRxError) {
    firstFaultPacket := sidebandRxQueue.io.deq.bits.data
  }.elsewhen(logPhySidebandChannel.io.layer.status.invalidRouteCurr) {
    firstFaultPacket := sidebandTxQueue.io.deq.bits
  }

  when(!sbFirstFaultValid && firstFaultSeen) {
    sbFirstFaultValid := true.B
    sbFirstFaultOpcode := firstFaultPacket(4, 0)
    sbFirstFaultHeader := firstFaultPacket(63, 0)
  }

  logPhySidebandChannel.io.link.ctrl.txMode := ltsm.io.sbCtrlIo.rxTxMode
  // A flop, because the receiver samples it on the remote's clock and the
  // state decode can glitch.
  logPhySidebandChannel.io.link.ctrl.rxMode :=
    RegNext(ltsm.io.sbCtrlIo.rxTxMode, SBRxTxMode.RAW)
  logPhySidebandChannel.io.link.ctrl.freezeAcceptingPackets := ltsm.io.sbCtrlIo.freezeAcceptingPackets
  ltsm.io.sbCtrlIo.allPacketsSent := logPhySidebandChannel.io.link.ctrl.allPacketsSent

  io.analog.sidebandLink.out <> logPhySidebandChannel.io.link.out
  logPhySidebandChannel.io.link.in <> io.analog.sidebandLink.in

  io.status.sideband.sbParityErrSeen := sbParityErrSeen
  io.status.sideband.sbParityErrEvent := sidebandParityErrorEvent
  io.status.sideband.sbRxPriorityQueuesFullSeen := sbRxPriorityQueuesFullSeen
  io.status.sideband.sbDeserializerTimedoutSeen := sbDeserializerTimedoutSeen
  io.status.sideband.sbRdiHandshakeTimedoutSeen := rdiHandshakeTimedoutSeen
  io.status.sideband.sbInvalidRouteUpperSeen := sbInvalidRouteUpperSeen
  io.status.sideband.sbInvalidRouteCurrSeen := sbInvalidRouteCurrSeen
  io.status.sideband.sbInvalidRouteLowerSeen := sbInvalidRouteLowerSeen
  io.status.sideband.sbUnhandledCurrentLayerMsgSeen := sbUnhandledCurrentLayerMsgSeen
  io.status.sideband.sbFirstFaultValid := sbFirstFaultValid
  io.status.sideband.sbFirstFaultOpcode := sbFirstFaultOpcode
  io.status.sideband.sbFirstFaultHeader := sbFirstFaultHeader

  // ===========================================================================
  // PHY control
  // ===========================================================================
  // The LTSM sets every control by state, and the PHY takes them as given
  val analog = io.analog.phy
  val laneCtrl = ltsm.io.mbCtrlIo
  analog.lanes.mbTxDataEn := laneCtrl.txDataEn
  analog.lanes.mbTxClkEn := laneCtrl.txClkEn
  analog.lanes.mbTxValidEn := laneCtrl.txValidEn
  analog.lanes.mbTxTrackEn := laneCtrl.txTrackEn
  analog.lanes.mbRxDataEn := laneCtrl.rxDataEn
  analog.lanes.mbRxClkEn := laneCtrl.rxClkEn
  analog.lanes.mbRxValidEn := laneCtrl.rxValidEn
  analog.lanes.mbRxTrackEn := laneCtrl.rxTrackEn
  analog.lanes.sbTxDataEn := ltsm.io.sbCtrlIo.txEn
  analog.lanes.sbTxClkEn := ltsm.io.sbCtrlIo.txEn
  analog.lanes.sbRxDataEn := ltsm.io.sbCtrlIo.rxEn
  analog.lanes.sbRxClkEn := ltsm.io.sbCtrlIo.rxEn
  analog.freqSel := ltsm.io.phyCtrlIo.freqSel
  analog.doElectricalIdleTx := ltsm.io.phyCtrlIo.doElectricalIdleTx
  analog.doElectricalIdleRx := ltsm.io.phyCtrlIo.doElectricalIdleRx

  // TX EQ enable is a software setting, so the LTSM has no part in it
  analog.txEqEnable := io.ctrl.txEqEnable
  // Software's setting gated by the rate, as Rx Termination Status shows it
  analog.rxTermEnable := io.ctrl.rxTermEnable
  ltsm.io.phyCtrlIo.pllLock := analog.pllLock
  // REPAIRCLK's clock-detect switch, a request and its acknowledge
  analog.rxClkFromTxQReq := ltsm.io.phyCtrlIo.rxClkFromTxQReq
  ltsm.io.phyCtrlIo.rxClkFromTxQAck := analog.rxClkFromTxQAck

  // VendorTrainerCtrl is one way, so ready returns as jobTaken and fifoPop
  val trainCtrl = io.ctrl.trainerCtrl
  val trainSts = io.ctrl.trainerStatus
  val swTuner = trainer.io.sw

  trainer.io.swJobsEn := trainCtrl.swJobsEn
  trainer.io.hwFullRate := trainCtrl.hwFullRate
  trainer.io.autoFinishEn := trainCtrl.autoFinishEn
  trainer.io.finishWatermark := trainCtrl.finishWatermark
  ltsm.io.residencyTimeout := trainCtrl.timeoutCycles

  swTuner.job.valid := trainCtrl.job.valid
  swTuner.job.bits := trainCtrl.job.bits
  swTuner.finish := trainCtrl.finish
  swTuner.abort := trainCtrl.abort
  swTuner.repeat := trainCtrl.repeat
  swTuner.fail := trainCtrl.fail
  swTuner.phaseDone := trainCtrl.phaseDone
  swTuner.calDone := trainCtrl.swCalDone
  swTuner.ourEdges := trainCtrl.ourEdges
  swTuner.result.ready := trainCtrl.fifoPop

  trainSts.jobTaken := swTuner.job.fire
  trainSts.jobBusy := swTuner.jobBusy
  trainSts.swActive := trainer.io.swActive
  trainSts.phaseReq := swTuner.phaseReq
  trainSts.txHold := swTuner.txHold
  trainSts.rxHold := swTuner.rxHold
  trainSts.waitingForJob := swTuner.waitingForJob
  trainSts.sweepWaiting := swTuner.sweepWaiting
  trainSts.refused := swTuner.refused
  trainSts.overflow := swTuner.overflow
  trainSts.calPending := swTuner.calPending
  trainSts.fifoLevel := swTuner.fifoLevel
  trainSts.substate := swTuner.substate
  trainSts.residencyLeft := swTuner.residencyLeft
  trainSts.remoteEdges := swTuner.remoteEdges
  trainSts.remoteSwing := swTuner.remoteSwing
  trainSts.result.valid := swTuner.result.valid
  trainSts.result.bits := swTuner.result.bits

  // The hardware side, which a PHY with fixed codes ties to DefaultTuner
  io.hwTuner <> trainer.io.hw

  trainer.io.remote.edges := ltsm.io.remoteEyeEdges
  trainer.io.remote.swing.valid := ltsm.io.negotiatedPhyParamSettings.valid
  trainer.io.remote.swing.bits :=
    ltsm.io.negotiatedPhyParamSettings.bits.voltageSwing

  // ===========================================================================
  // Mainband clock domains
  // ===========================================================================
  val isActive = ltsm.io.ltState === LTState.sACTIVE
  val mainbandActive = isActive && rdiStateSts === RDIState.active &&
    !sidebandParityErrorEvent && !ltsm.io.trainingTimedout &&
    !ltsm.io.forceRdiLinkError && !io.rdi.lpLinkError

  // Strobe mode before RXCLKCAL and after a LINKSPEED error
  val ltsmState = ltsm.io.currentState
  // The training whose bursts follow the negotiated clock mode
  val clockModeTraining =
    ltsmState.asUInt >= LTSMState.sMBTRAIN_VALTRAINCENTER.asUInt &&
      ltsmState.asUInt <= LTSMState.sMBTRAIN_LINKSPEED.asUInt
  val freeRunningState = clockModeTraining ||
    ltsmState === LTSMState.sLINKINIT || ltsmState === LTSMState.sACTIVE

  // The remote's request sets our Tx mode, and a flop shields Sync3
  val negotiatedContinuous = RegNext(
    ltsm.io.negotiatedPhyParamSettings.valid &&
      ltsm.io.negotiatedPhyParamSettings.bits.clockMode.asBool &&
      freeRunningState,
    false.B
  )

  // Quadrature is only for 24 and 32 GT/s
  val operatingQuarterRate =
    ltsm.io.negotiatedPhyParamSettings.valid &&
      ltsm.io.negotiatedPhyParamSettings.bits.clockPhase.asBool &&
      ((ltsm.io.phyCtrlIo.freqSel === SpeedMode.speed24) ||
        (ltsm.io.phyCtrlIo.freqSel === SpeedMode.speed32))

  // rxDivClk has no edge in RESET or SBINIT, so these reset asynchronously
  val txDivRst = io.clkRst.txDivRst.asAsyncReset
  val rxDivRst = io.clkRst.rxDivRst.asAsyncReset
  val mainbandTx = withClockAndReset(io.clkRst.txDivClk, txDivRst) {
    Module(new MainbandTxDomain(afeParams, rdiParams, separateDivClocks))
  }
  val mainbandRx = withClockAndReset(io.clkRst.rxDivClk, rxDivRst) {
    Module(new MainbandRxDomain(afeParams, rdiParams, separateDivClocks))
  }

  // The engines are in the divided domains, so hosts present their interfaces
  val patternWriterCross = Module(
    new PatternWriterCrossHost(!separateDivClocks)
  )
  val patternReaderCross = Module(
    new PatternReaderCrossHost(afeParams, !separateDivClocks)
  )
  patternWriterCross.io.engine <> ltsm.io.patternWriterIo
  patternReaderCross.io.engine <> ltsm.io.patternReaderIo
  patternReaderCross.io.ltsmInReset := ltsm.io.ltState === LTState.sRESET
  mainbandTx.io.patternCross <> patternWriterCross.io.cross
  mainbandRx.io.patternCross <> patternReaderCross.io.cross

  mainbandTx.io.rdi.lpIrdy := io.rdi.lpIrdy
  mainbandTx.io.rdi.lpValid := io.rdi.lpValid
  mainbandTx.io.rdi.lpData := io.rdi.lpData

  // Levels leave from a flop, so Sync3 never sees a decode glitch.
  // One stage for all of them keeps their order.
  def divLevel[T <: Data](x: T): T =
    if (separateDivClocks) RegNext(x, 0.U.asTypeOf(x)) else x

  mainbandTx.io.ctrl.mainbandActive := divLevel(mainbandActive)
  mainbandTx.io.ctrl.stallDrain := divLevel(rdiController.io.stallDrain)
  mainbandTx.io.ctrl.isActive := divLevel(isActive)
  mainbandTx.io.ctrl.inLinkInit :=
    divLevel(ltsm.io.ltState === LTState.sLINKINIT)
  mainbandTx.io.ctrl.inPatternState := divLevel(
    (ltsm.io.ltState === LTState.sMBINIT) ||
      (ltsm.io.ltState === LTState.sMBTRAIN)
  )

  // The composer owns the pair in ACTIVE and LINKINIT, so they do not set it
  mainbandTx.io.ctrl.txClkHeldLow := divLevel(ltsm.io.mbCtrlIo.txClkHeldLow)

  // Substates drive Pattern Mode 0, so only the override selects burst mode
  mainbandTx.io.ctrl.patternBurst.enable := divLevel(
    io.ctrl.linkOpParamOverride &&
      io.ctrl.linkTrainingParameters.patternMode.asBool
  )
  mainbandTx.io.ctrl.patternBurst.burstCount :=
    io.ctrl.linkTrainingParameters.burstCount
  mainbandTx.io.ctrl.patternBurst.idleCount :=
    io.ctrl.linkTrainingParameters.idleCount
  mainbandTx.io.ctrl.patternBurst.iterationCount :=
    io.ctrl.linkTrainingParameters.iterationCount

  // One module holds the width codes, so no reader sees a stale value
  val mainbandWidth = Module(new MainbandWidth)
  mainbandWidth.io.resetWidth := ltsm.io.widthReset
  mainbandWidth.io.hw := ltsm.io.widthWrite
  ltsm.io.initWidthCode := io.ctrl.targetWidthCode
  ltsm.io.currLocalTxFunctionalLanes := mainbandWidth.io.txCode
  ltsm.io.currRemoteTxFunctionalLanes := mainbandWidth.io.rxCode

  // On UCIe-S x8, 011b means eight Lanes, so only the datapath narrows it
  mainbandTx.io.ctrl.localTxFunctionalLanes := divLevel(
    PatternLaneMap.datapathCode(
      ltsm.io.localTxFunctionalLanes,
      ltsm.io.negotiatedBy8
    )
  )
  mainbandTx.io.ctrl.laneReversal := ltsm.io.doLaneReversal
  mainbandTx.io.ctrl.negotiatedBy8 := divLevel(ltsm.io.negotiatedBy8)

  // The word select. The driver enable goes to the PHY with the lane enables
  mainbandTx.io.ctrl.txTrackPattern :=
    divLevel(ltsm.io.mbCtrlIo.txTrackPattern)

  // An idle driven Track level, which alternates in ACTIVE
  mainbandTx.io.ctrl.txTrackLevel := divLevel(ltsm.io.mbCtrlIo.txTrackLevel)
  mainbandTx.io.ctrl.stuckAtLaneMask := divLevel(ltsm.io.stuckAtLaneMask)

  // The clock never gates for free running or recal, so one term covers both
  mainbandTx.io.ctrl.continuous :=
    divLevel(negotiatedContinuous || ltsm.io.recalInProgress)
  mainbandTx.io.ctrl.quarterRate := divLevel(operatingQuarterRate)
  mainbandTx.io.ctrl.postambleWords := divLevel(io.ctrl.remoteRxPostambleWords)
  mainbandTx.io.ctrl.clockModeTraining := divLevel(clockModeTraining)
  mainbandTx.io.ctrl.parkLowOnly := divLevel(io.ctrl.txClkParkLow)
  mainbandTx.io.ctrl.rxClkCalSendFwClkPattern :=
    ltsm.io.rxClkCalSendFwClkPattern
  mainbandTx.io.ctrl.rxClkCalSendTrkPattern := ltsm.io.rxClkCalSendTrkPattern
  mainbandTx.io.ctrl.scramblerResetLfsr :=
    scramblerResetCrossing.io.txResetLfsr

  io.analog.mainband.tx <> mainbandTx.io.analogTx

  mainbandRx.io.ctrl.mainbandActive :=
    (if (separateDivClocks) RegNext(mainbandActive, false.B)
     else mainbandActive)

  // Read the remote's 011b the same way, as eight Lanes on a x8 Link
  mainbandRx.io.ctrl.localRxFunctionalLanes := divLevel(
    PatternLaneMap.datapathCode(
      ltsm.io.remoteTxFunctionalLanes,
      ltsm.io.negotiatedBy8
    )
  )

  mainbandRx.io.ctrl.laneMaskRx := io.ctrl.rxCompareLaneMask

  // rxDivClk can park, so hold the LINKINIT reset as a level
  mainbandRx.io.ctrl.linkInitReset :=
    (if (separateDivClocks)
       RegNext(ltsm.io.ltState === LTState.sLINKINIT, false.B)
     else ltsm.io.scramblerReset)
  mainbandRx.io.analogRx <> io.analog.mainband.rx

  // Sticky in rxDivClk, so a level synchroniser is enough
  val framingErrorSync =
    Sync3(mainbandRx.io.ctrl.validFramingError, false.B, !separateDivClocks)

  // Retrain on the rising edge. LINKINIT re-arms it.
  val framingErrorPrev = RegNext(framingErrorSync, false.B)
  rdiController.io.internalRetrainRequest :=
    framingErrorSync && !framingErrorPrev

  scramblerResetCrossing.io.pulse := ltsm.io.scramblerReset
  scramblerResetCrossing.io.txDivClk := io.clkRst.txDivClk
  scramblerResetCrossing.io.txDivRst := io.clkRst.txDivRst

  // ===========================================================================
  // RDI outputs
  // ===========================================================================
  // One source, so pl_lnk_cfg and the datapath agree on the width
  val negotiatedBy8 = ltsm.io.negotiatedBy8

  // The directions have separate codes, but their widths must match.
  val linkWidth =
    PatternLaneMap.linkWidth(ltsm.io.localTxFunctionalLanes, negotiatedBy8)
  val rxLinkWidth =
    PatternLaneMap.linkWidth(ltsm.io.remoteTxFunctionalLanes, negotiatedBy8)
  io.status.linkWidth := linkWidth
  io.status.initLinkWidth :=
    PatternLaneMap.linkWidth(ltsm.io.linkInitWidthCode, negotiatedBy8)

  // pl_trainerror holds until RDI goes from LinkError to Reset
  val phyFatalReg = RegInit(false.B)
  val phyFatalSawLinkErrorReg = RegInit(false.B)
  when(sidebandParityErrorEvent || rdiController.io.liveLinkTimeout) {
    phyFatalReg := true.B
    phyFatalSawLinkErrorReg := false.B
  }.elsewhen(phyFatalReg && rdiStateSts === RDIState.linkError) {
    phyFatalSawLinkErrorReg := true.B
  }.elsewhen(
    phyFatalReg && phyFatalSawLinkErrorReg &&
      rdiStateSts === RDIState.reset
  ) {
    phyFatalReg := false.B
    phyFatalSawLinkErrorReg := false.B
  }

  // Exported, so the SoC can attach its own crossing
  io.rdi.txLclk := io.clkRst.txDivClk
  io.rdi.rxLclk := io.clkRst.rxDivClk

  // In the divided build pl_trdy trails pl_state_sts, against the RDI rules.
  // It is safe, because a stall sets lp_valid low first.
  io.rdi.plTrdy := mainbandTx.io.rdi.plTrdy

  io.rdi.plValid := mainbandRx.io.rdi.plValid
  io.rdi.plData := mainbandRx.io.rdi.plData
  io.rdi.plStateSts := rdiStateSts
  io.rdi.plInbandPres := rdiController.io.rdi.plInbandPres

  // The pin is on txLclk, so it comes from a txDivClk flop
  io.rdi.plStallReq :=
    withClockAndReset(io.clkRst.txDivClk, txDivRst) {
      Sync3(rdiController.io.rdi.plStallReq, false.B, !separateDivClocks)
    }
  io.rdi.plClkReq := rdiController.io.rdi.plClkReq
  io.rdi.plWakeAck := rdiController.io.rdi.plWakeAck
  io.rdi.plSpeedmode := ltsm.io.phyCtrlIo.freqSel
  io.rdi.plLnkCfg := linkWidth

  // A new pl_nferror source must exit clock gating before its pulse
  io.rdi.plNfError := false.B
  io.rdi.plTrainError := ltsm.io.fatalTrainingError || phyFatalReg
  io.rdi.plPhyInRecenter := phyInRecenter
  io.rdi.plError := mainbandRx.io.rdi.plError

  // Each PHY fault retrains or goes to LinkError, so none is correctable
  io.rdi.plCError := false.B

  // This may change only in RDI Reset, and the LTSM order ensures it
  io.rdi.plMaxSpeedmode :=
    ltsm.io.negotiatedPhyParamSettings.valid &&
      (ltsm.io.negotiatedPhyParamSettings.bits.maxDataRate >
        SpeedMode.speed32.asUInt)

  // ===========================================================================
  // Verification
  // ===========================================================================
  block(Verification) {
    block(Verification.Assert) {
      assert(
        PopCount(Seq(sidebandRxReadyLtsm, sidebandRxReadyRdi)) <= 1.U,
        "FATAL: Multiple LogicalPhy sideband consumers asserted RX ready in the same cycle"
      )
    }
    block(Verification.Cover) {
      cover(sidebandRxUnhandled)
    }
  }

  block(Verification) {
    block(Verification.Assert) {
      when(mainbandActive) {
        assert(
          linkWidth === rxLinkWidth,
          "FATAL: TX and RX Lane maps decode to different Link widths"
        )
      }
    }
  }
}

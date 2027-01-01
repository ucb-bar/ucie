package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.{
  AfeParams,
  RdiParams,
  SidebandParams,
  SidebandPriorityQueueDepths
}
import edu.berkeley.cs.uciedigital.rdi._
import edu.berkeley.cs.uciedigital.sideband._
import edu.berkeley.cs.uciedigital.utils.{MainbandRxGate, ResetRRArbiter, Sync3}

/** Errors of the sideband. Each flag that ends in `Seen` stays high until a
  * reset.
  */
class LogicalPhySidebandStatusIO extends Bundle {
  val sbParityErrSeen = Output(Bool())

  // Pulses for the error log, which software can clear while the flags stay
  // high. A handshake that the Adapter doesn't complete counts as a fault.
  val sbErrorEvent = Output(Bool())
  val rdiTimeoutEvent = Output(Bool())
  val sbRxPriorityQueuesFullSeen = Output(Bool())
  val sbPacketLostSeen = Output(Bool())
  val sbInvalidRouteUpperSeen = Output(Bool())
  val sbInvalidRouteCurrSeen = Output(Bool())
  val sbInvalidRouteLowerSeen = Output(Bool())
  val sbUnhandledCurrentLayerMsgSeen = Output(Bool())
}

/** Settings from the registers and the chip. Without the registers,
  * `VendorTrainerCtrl.tieOff` and `RxRecalCtrl.tieOff` have to be used, or
  * elaboration fails.
  */
class LogicalPhyCtrlIO(retryW: Int, afeParams: AfeParams) extends Bundle {
  val pwrGood = Input(Bool())
  val retryTrainingAmt = Input(UInt(retryW.W))

  // MBINIT.REPAIRCLK reports every clock Lane as good without a test, and
  // doesn't request the other clock source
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

  // Postamble words in strobe mode, in Active and in training from
  // MBTRAIN.VALTRAINCENTER on. 0 selects the spec's length.
  val remoteRxPostambleWords =
    Input(UInt(MainbandClockWaveform.postambleWordsWidth.W))

  // Our forwarded clock parks low in every pause instead of alternating
  val txClkParkLow = Input(Bool())

  // Words that our PHY can hold, set before training
  val txWordsInPhy = Input(UInt(AfeParams.wordsInPhyWidth.W))
  val rxWordsInPhy = Input(UInt(AfeParams.wordsInPhyWidth.W))
  val targetWidthCode = Input(UInt(3.W))
  val txEqEnable = Input(Bool())
  val rxTermEnable = Input(Bool())
  val changeInRuntimeLinkCtrlRegsDetected = Input(Bool())
  val runtimeLinkCtrlBusyBit = Input(Bool())
  val runtimeRequestForRepair = Input(Bool())
  val runtimeLaneRepairId = Input(UInt(7.W))
  val injectStuckAt = Input(Bool())
  val trainerCtrl = Input(new VendorTrainerCtrl)
  val trainerStatus = Output(new VendorTrainerStatus(afeParams.slots))
  val rxRecalCtrl = Input(new RxRecalCtrl)
  val rxRecalStatus = Output(new RxRecalStatus)
  val timers = Input(new PhyTimers)
}

/** State and results of the training, for the registers. */
class LogicalPhyStatusIO extends Bundle {
  val ltState = Output(LTState())
  val currentState = Output(LTSMState())
  val trainingTimedout = Output(Bool())
  val clearRuntimeLinkCtrlBusyBit = Output(Bool())
  val fatalTrainingError = Output(Bool())
  val fatalIsTimeout = Output(Bool())
  val negotiatedPhyParamSettings = Valid(new PHYParamExchangeIO())
  val linkWidth = Output(LinkWidth())
  val freqSel = Output(SpeedMode())
  val doLaneReversal = Output(Bool())
  val widthDegraded = Output(Bool())
  val rxLaneMask = Output(UInt(16.W))
  val rxLaneMapCommit = Output(Bool())
  val remoteClockPhase = Output(Bool())
  val initLinkWidth = Output(LinkWidth())

  // Software requested this width, so hardware didn't choose it
  val widthIsAsked = Output(Bool())
  val remoteLinkErrorRequest = Output(Bool())
  val sideband = new LogicalPhySidebandStatusIO()
}

/** All signals between the controller and the PHY. */
class LogicalPhyAnalogIO(afeParams: AfeParams, sbParams: SidebandParams)
    extends Bundle {
  val mainband = new MainbandLaneIO(afeParams)
  val sidebandLink = new SidebandPhyLinkIO(sbParams.sbLinkWidth)
  val phy = new AnalogSignalIO(afeParams)
}

/** Logical PHY below RDI, for a Standard Package. It trains the Link, holds the
  * RDI state and transfers the data.
  *
  *   - Mainband and the data pins of RDI run on the PHY's two divided clocks,
  *     everything else on the control clock. Without `separateDivClocks` there
  *     is one clock, and every crossing is a wire.
  *   - Sideband packet that no module takes is dropped and reported. A damaged
  *     or misrouted one from the remote takes the Link down.
  */
class LogicalPhy(
    afeParams: AfeParams,
    sbParams: SidebandParams,
    rdiParams: RdiParams,
    retryW: Int,
    queueDepths: SidebandPriorityQueueDepths,
    separateDivClocks: Boolean
) extends Module {
  val io = IO(new Bundle {
    val rdi = new Rdi(rdiParams)
    val ctrl = new LogicalPhyCtrlIO(retryW, afeParams)
    val status = new LogicalPhyStatusIO()
    val analog = new LogicalPhyAnalogIO(afeParams, sbParams)
    val clkRst = new MainbandClkRstIO
    val hwTuner = Flipped(new TunerIO(afeParams))

    // See `RDIController`
    val rxDrop = Output(Bool())
  })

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
      remoteResetCycles = sbParams.remoteResetCycles,
      queueDepths = queueDepths
    )
  )

  val rdiStateSts = rdiController.io.rdi.plStateSts

  // Until SBINIT is done the sideband is in RAW mode and the remote can't be
  // reached. So the Adapter's register accesses are answered here, as a waiting
  // one could outlive a return to RESET.
  logPhySidebandChannel.io.urRegAccess :=
    ltsm.io.sbCtrlIo.rxTxMode === SBRxTxMode.RAW
  logPhySidebandChannel.io.linkReset := ltsm.io.sbCtrlIo.sbReset

  // Wrong parity or no valid destination. The spec doesn't define what such a
  // packet means, so it can't be interpreted safely.
  val sidebandFatalEvent =
    logPhySidebandChannel.io.layer.status.sbParityErrEvent ||
      logPhySidebandChannel.io.layer.status.invalidRouteLower ||
      ltsm.io.sbRawParityError || ltsm.io.sbRawRouteError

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

  // From a vendor register, as the spec has none for the remote's termination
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
  io.status.fatalIsTimeout := ltsm.io.fatalIsTimeout
  io.status.negotiatedPhyParamSettings := ltsm.io.negotiatedPhyParamSettings
  io.status.freqSel := ltsm.io.phyCtrlIo.freqSel
  io.status.doLaneReversal := ltsm.io.doLaneReversal

  // New Lane map is used only once REPAIR is over without an error
  val rxLaneMapIsNew = RegInit(false.B)
  when(ltsm.io.widthReset) {
    rxLaneMapIsNew := false.B
  }.elsewhen(ltsm.io.widthWrite.rxValid) {
    rxLaneMapIsNew := true.B
  }.elsewhen(ltsm.io.widthSettled) {
    rxLaneMapIsNew := false.B
  }
  io.status.rxLaneMapCommit := rxLaneMapIsNew && ltsm.io.widthSettled
  io.status.remoteClockPhase := ltsm.io.remoteAdvertisedClockPhase.asBool
  io.status.rxLaneMask := ltsm.io.rxLaneMask
  io.status.remoteLinkErrorRequest := rdiController.io.remoteLinkErrorRequest

  trainer.io.phyTrainIo <> ltsm.io.phyTrainIo

  // ===========================================================================
  // RDI control and sideband config
  // ===========================================================================
  // Tells the Adapter that a Link is being trained. So it also covers the first
  // cycle of LINKINIT, before pl_inband_pres is high.
  val phyInRecenter =
    (ltsm.io.ltState === LTState.sSBINIT) ||
      (ltsm.io.ltState === LTState.sMBINIT) ||
      (ltsm.io.ltState === LTState.sMBTRAIN) ||
      (ltsm.io.ltState === LTState.sPHYRETRAIN) ||
      (ltsm.io.ltState === LTState.sLINKINIT &&
        !rdiController.io.rdi.plInbandPres)

  rdiController.io.rdi.lpStateReq := io.rdi.lpStateReq
  rdiController.io.rdi.lpWakeReq := io.rdi.lpWakeReq
  rdiController.io.rdi.lpClkAck := io.rdi.lpClkAck

  // lp_stallack may come from another clock. The handshake waits for each
  // level, so Sync3 is enough.
  val lpStallAckSync =
    Sync3(io.rdi.lpStallAck, false.B, !separateDivClocks)
  rdiController.io.rdi.lpStallAck := lpStallAckSync
  rdiController.io.ltsmState := ltsm.io.ltState
  rdiController.io.sidebandDown := ltsm.io.sidebandDown
  rdiController.io.doRdiBringup := ltsm.io.rdi.doRdiBringup
  rdiController.io.trainingTimeout := ltsm.io.trainingTimedout
  rdiController.io.internalLinkError :=
    ltsm.io.forceRdiLinkError || sidebandFatalEvent
  rdiController.io.linkErrorHold := io.rdi.lpLinkError
  rdiController.io.handshakeTimeout := io.ctrl.timers.handshakeTimeout
  rdiController.io.linkErrorMin := io.ctrl.timers.linkErrorMin

  // Requests Reset once software clears the logged LinkError of the remote
  val remoteLinkErrorCleared =
    (ltsm.io.ltState === LTState.sTRAINERROR) &&
      rdiController.io.remoteOnlyLinkError && !io.ctrl.remoteLinkErrorLogged

  // Link that is down puts RDI into Reset, but only the Adapter or software's
  // clear ends LinkError
  rdiController.io.internalReset :=
    (ltsm.io.ltState === LTState.sRESET &&
      rdiController.io.rdi.plStateSts =/= RDIState.linkError) ||
      remoteLinkErrorCleared
  rdiController.io.plPhyInRecenter := phyInRecenter
  rdiController.io.cfgSidebandActive := logPhySidebandChannel.io.rdi.activity

  ltsm.io.rdi.plStateSts := rdiController.io.rdi.plStateSts
  ltsm.io.rdi.downMovePending := rdiController.io.downMovePending
  ltsm.io.rdi.lpStateReq := io.rdi.lpStateReq
  ltsm.io.rdi.stallRspReceived := rdiController.io.stallRspReceived

  logPhySidebandChannel.io.rdi.in.valid := io.rdi.lpCfgVld
  logPhySidebandChannel.io.rdi.in.bits := io.rdi.lpCfg
  logPhySidebandChannel.io.rdi.txCreditReturn := io.rdi.lpCfgCrd

  // Packet on pl_cfg waits for lp_clk_ack before it starts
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

  // Before SBINIT only RAW words are valid, and a packet is left from the last
  // Link. It is dropped, as a {LinkError req} that can't be answered any more
  // would keep RDI in LinkError.
  val sidebandRxInReset = ltsm.io.sidebandDown

  // Training message with an undefined MsgInfo is ignored. Checked as it
  // enters the queue, as the path behind the queue is long.
  val sidebandRxInfoDefined = RegEnable(
    PhyMessages.isInfoDefined(sidebandRxQueue.io.enq.bits.data),
    sidebandRxQueue.io.enq.fire
  )
  val sidebandRxToLtsm = sidebandRxQueue.io.deq.bits.isRaw ||
    !sidebandRxInReset && sidebandRxInfoDefined

  ltsm.io.sbLaneIo.rx.valid := sidebandRxQueue.io.deq.valid && sidebandRxToLtsm
  ltsm.io.sbLaneIo.rx.bits.data := sidebandRxQueue.io.deq.bits.data
  sidebandRxReadyLtsm := ltsm.io.sbLaneIo.rx.ready && sidebandRxToLtsm

  // LTSM takes every word in RAW mode. A packet that is left over isn't
  // offered to RDI, or both could take it.
  rdiController.io.sbLaneIo.rx.valid :=
    sidebandRxQueue.io.deq.valid && !sidebandRxQueue.io.deq.bits.isRaw &&
      ltsm.io.sbCtrlIo.rxTxMode =/= SBRxTxMode.RAW
  rdiController.io.sbLaneIo.rx.bits.data := sidebandRxQueue.io.deq.bits.data
  sidebandRxReadyRdi := rdiController.io.sbLaneIo.rx.ready

  sidebandRxUnhandled := sidebandRxQueue.io.deq.valid && !sidebandRxReadyLtsm && !sidebandRxReadyRdi

  // No error if the packet is left in the queue at the start of RESET, or if
  // the remote sent it before it knew that the Link was going down or cut it
  // off as it went down itself
  val linkGivenUp = sidebandRxInReset || ltsm.io.givenUp
  val sidebandRxFault = sidebandRxUnhandled && !linkGivenUp
  val sidebandPacketLost =
    logPhySidebandChannel.io.layer.status.packetLost && !linkGivenUp

  val sbParityErrSeen = RegInit(false.B)
  val sbRxPriorityQueuesFullSeen = RegInit(false.B)
  val sbPacketLostSeen = RegInit(false.B)
  val sbInvalidRouteUpperSeen = RegInit(false.B)
  val sbInvalidRouteCurrSeen = RegInit(false.B)
  val sbInvalidRouteLowerSeen = RegInit(false.B)
  val sbUnhandledCurrentLayerMsgSeen = RegInit(false.B)

  when(
    logPhySidebandChannel.io.layer.status.sbParityErr ||
      ltsm.io.sbRawParityError
  ) {
    sbParityErrSeen := true.B
  }
  when(logPhySidebandChannel.io.layer.status.rxPriorityQueuesFull) {
    sbRxPriorityQueuesFullSeen := true.B
  }
  when(sidebandPacketLost) {
    sbPacketLostSeen := true.B
  }
  when(logPhySidebandChannel.io.layer.status.invalidRouteUpper) {
    sbInvalidRouteUpperSeen := true.B
  }
  when(logPhySidebandChannel.io.layer.status.invalidRouteCurr) {
    sbInvalidRouteCurrSeen := true.B
  }
  when(
    logPhySidebandChannel.io.layer.status.invalidRouteLower ||
      ltsm.io.sbRawRouteError
  ) {
    sbInvalidRouteLowerSeen := true.B
  }

  // Unsupported Vendor Defined message is dropped and isn't an error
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

  // Answer to a request for power management has a time limit, so words of
  // the LTSM wait for it. Ahead of it go the queued word and the one that RDI
  // offers, with up to two packets with data before the first and one before
  // the second.
  val ltsmMaySend = !rdiController.io.pmAnswerOpen
  val messageCycles = sbParams.sbNodeMsgWidth / 2 + 32
  val dataPacketCycles = 2 * messageCycles
  require(
    sbParams.pmNakFloorCycles >= 3 * dataPacketCycles + messageCycles + 8,
    "a PMNAK may be offered before the words ahead of it have left"
  )
  sidebandTxArbiter.io.in(0).valid := ltsm.io.sbLaneIo.tx.valid && ltsmMaySend
  sidebandTxArbiter.io.in(0).bits := ltsm.io.sbLaneIo.tx.bits.data
  ltsm.io.sbLaneIo.tx.ready := sidebandTxArbiter.io.in(0).ready && ltsmMaySend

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

  val sidebandTxCount = SidebandTxCount(
    takes = sidebandTxQueue.io.enq.fire,
    leaves = logPhySidebandChannel.io.layer.txLeft
  )
  rdiController.io.sbTxCount := sidebandTxCount
  ltsm.io.sbCtrlIo.txCount := sidebandTxCount

  logPhySidebandChannel.io.link.ctrl.txMode := ltsm.io.sbCtrlIo.rxTxMode

  // From a flop, as the receiver samples it on the remote's clock and the
  // decoded state can glitch
  logPhySidebandChannel.io.link.ctrl.rxMode :=
    RegNext(ltsm.io.sbCtrlIo.rxTxMode, SBRxTxMode.RAW)
  logPhySidebandChannel.io.link.ctrl.freezeAcceptingPackets := ltsm.io.sbCtrlIo.freezeAcceptingPackets
  ltsm.io.sbCtrlIo.allPacketsSent := logPhySidebandChannel.io.link.ctrl.allPacketsSent
  ltsm.io.sbCtrlIo.txIdle := logPhySidebandChannel.io.link.ctrl.txIdle &&
    !sidebandTxQueue.io.deq.valid

  // Forwarded clock runs with each word and stops between two words
  val sbTxClockRuns = logPhySidebandChannel.io.link.out.fwClockD0.asBool
  ltsm.io.sbCtrlIo.txWordStarts :=
    sbTxClockRuns && !RegNext(sbTxClockRuns, false.B)

  io.analog.sidebandLink.out <> logPhySidebandChannel.io.link.out
  logPhySidebandChannel.io.link.in <> io.analog.sidebandLink.in

  io.status.sideband.sbParityErrSeen := sbParityErrSeen
  io.status.sideband.sbErrorEvent := sidebandFatalEvent || sidebandRxError ||
    logPhySidebandChannel.io.layer.status.rxPriorityQueuesFull ||
    logPhySidebandChannel.io.layer.status.invalidRouteUpper ||
    logPhySidebandChannel.io.layer.status.invalidRouteCurr ||
    sidebandPacketLost || rdiController.io.adapterTimeout

  // Error log bit covers only the timeout of the RDI handshake, which stays
  // high until the handshake is over
  val rdiTimedout = rdiController.io.handshakeTimedOut
  io.status.sideband.rdiTimeoutEvent :=
    rdiTimedout && !RegNext(rdiTimedout, false.B)
  io.status.sideband.sbRxPriorityQueuesFullSeen := sbRxPriorityQueuesFullSeen
  io.status.sideband.sbPacketLostSeen := sbPacketLostSeen
  io.status.sideband.sbInvalidRouteUpperSeen := sbInvalidRouteUpperSeen
  io.status.sideband.sbInvalidRouteCurrSeen := sbInvalidRouteCurrSeen
  io.status.sideband.sbInvalidRouteLowerSeen := sbInvalidRouteLowerSeen
  io.status.sideband.sbUnhandledCurrentLayerMsgSeen := sbUnhandledCurrentLayerMsgSeen

  // ===========================================================================
  // PHY control
  // ===========================================================================
  // The PHY uses these controls without further checks, so they leave from a
  // flop and can't glitch. The rate request does too, so the Lane enables
  // change no later than the rate.
  def fromFlop[T <: Data](x: T): T = RegNext(x, 0.U.asTypeOf(x))
  val analog = io.analog.phy
  val laneCtrl = fromFlop(ltsm.io.mbCtrlIo)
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
  analog.freqReq := ltsm.io.phyCtrlIo.freqReq
  ltsm.io.phyCtrlIo.freqAck := analog.freqAck
  analog.doElectricalIdleTx := fromFlop(ltsm.io.phyCtrlIo.doElectricalIdleTx)
  analog.doElectricalIdleRx := fromFlop(ltsm.io.phyCtrlIo.doElectricalIdleRx)

  // Setting of software, independent of the training
  analog.txEqEnable := io.ctrl.txEqEnable

  // Software's setting for the current rate, as in Rx Termination Status
  analog.rxTermEnable := fromFlop(io.ctrl.rxTermEnable)
  ltsm.io.phyCtrlIo.pllLock := analog.pllLock

  // Pattern reader's control sees the change of the clock source one clock
  // before the PHY, so none of its signals changes with the first edge of the
  // new clock
  val rxClkFromTxQReq = ltsm.io.phyCtrlIo.rxClkFromTxQReq
  val rxClkFromTxQAsked = RegNext(rxClkFromTxQReq, false.B)
  analog.rxClkFromTxQReq := rxClkFromTxQAsked
  ltsm.io.phyCtrlIo.rxClkFromTxQAck := analog.rxClkFromTxQAck

  // VendorTrainerCtrl has only one direction, so ready returns as `jobTaken`
  // and `fifoPop`
  val trainCtrl = io.ctrl.trainerCtrl
  val trainSts = io.ctrl.trainerStatus
  val swTuner = trainer.io.sw

  trainer.io.swJobsEn := trainCtrl.swJobsEn
  trainer.io.hwFullRate := trainCtrl.hwFullRate
  trainer.io.autoFinishEn := trainCtrl.autoFinishEn
  trainer.io.finishWatermark := trainCtrl.finishWatermark
  ltsm.io.residencyTimeout := trainCtrl.timeoutCycles
  ltsm.io.handshakeTimeout := io.ctrl.timers.handshakeTimeout
  ltsm.io.resetMin := io.ctrl.timers.resetMin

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

  // Hardware tuner. A PHY with fixed codes uses DefaultTuner.
  io.hwTuner <> trainer.io.hw

  trainer.io.remote.edges := ltsm.io.remoteEyeEdges
  trainer.io.remote.swing.valid := ltsm.io.negotiatedPhyParamSettings.valid
  trainer.io.remote.swing.bits :=
    ltsm.io.negotiatedPhyParamSettings.bits.voltageSwing

  // ===========================================================================
  // Mainband clock domains
  // ===========================================================================
  val isActive = ltsm.io.ltState === LTState.sACTIVE

  // Remote continues to send in Active.PMNAK, and a word dropped here would
  // put the descrambler out of step
  val rdiActive = rdiStateSts === RDIState.active ||
    rdiStateSts === RDIState.activePmNak
  val mainbandActive = isActive && rdiActive &&
    !sidebandFatalEvent && !ltsm.io.trainingTimedout &&
    !ltsm.io.forceRdiLinkError && !io.rdi.lpLinkError &&
    !rdiController.io.txHold

  val ltsmState = ltsm.io.currentState

  // Remote's clock mode applies from its start req in RXCLKCAL. The LTSM
  // requests the calibration clock from then until the done req.
  val clockModeInForce = RegInit(false.B)
  val rxClkCalStarted = ltsmState === LTSMState.sMBTRAIN_RXCLKCAL &&
    (clockModeInForce || ltsm.io.rxClkCalSendFwClkPattern)
  clockModeInForce := rxClkCalStarted

  // Training states whose bursts use the negotiated clock mode
  val clockModeTraining =
    ltsmState.asUInt >= LTSMState.sMBTRAIN_VALTRAINCENTER.asUInt &&
      ltsmState.asUInt <= LTSMState.sMBTRAIN_LINKSPEED.asUInt

  // Strobe mode is used before that request and after an error in LINKSPEED
  val freeRunningState = rxClkCalStarted || clockModeTraining ||
    ltsmState === LTSMState.sLINKINIT || ltsmState === LTSMState.sACTIVE

  // The remote requests the clock mode of our Transmitter. The flop keeps
  // glitches off Sync3.
  val negotiatedContinuous = RegNext(
    ltsm.io.negotiatedPhyParamSettings.valid &&
      ltsm.io.negotiatedPhyParamSettings.bits.clockMode.asBool &&
      freeRunningState,
    false.B
  )

  // Only 24 and 32 GT/s use quadrature clocking
  val operatingQuarterRate =
    ltsm.io.negotiatedPhyParamSettings.valid &&
      ltsm.io.negotiatedPhyParamSettings.bits.clockPhase.asBool &&
      ((ltsm.io.phyCtrlIo.freqSel === SpeedMode.speed24) ||
        (ltsm.io.phyCtrlIo.freqSel === SpeedMode.speed32))

  // rxDivClk has no edge in RESET or SBINIT, so these resets are asynchronous
  val txDivRst = io.clkRst.txDivRst.asAsyncReset
  val rxDivRst = io.clkRst.rxDivRst.asAsyncReset
  val mainbandTx = withClockAndReset(io.clkRst.txDivClk, txDivRst) {
    Module(new MainbandTxDomain(afeParams, rdiParams, separateDivClocks))
  }
  val mainbandRx = withClockAndReset(io.clkRst.rxDivClk, rxDivRst) {
    Module(new MainbandRxDomain(afeParams, rdiParams, separateDivClocks))
  }

  // Pattern engines run on the divided clocks, and these connect them to
  // the control clock
  val patternWriterCross = Module(
    new PatternWriterCrossHost(!separateDivClocks)
  )
  val patternReaderCross = Module(
    new PatternReaderCrossHost(afeParams, !separateDivClocks)
  )
  patternWriterCross.io.engine <> ltsm.io.patternWriterIo
  patternReaderCross.io.engine <> ltsm.io.patternReaderIo
  patternWriterCross.io.ltsmInReset := ltsm.io.ltState === LTState.sRESET
  ltsm.io.patternStopping := patternWriterCross.io.stopping
  ltsm.io.patternSending := patternWriterCross.io.sending
  patternReaderCross.io.ltsmInReset := ltsm.io.ltState === LTState.sRESET
  patternReaderCross.io.wordsInPhy := io.ctrl.rxWordsInPhy

  patternReaderCross.io.clockMoves :=
    rxClkFromTxQReq =/= analog.rxClkFromTxQAck ||
      rxClkFromTxQReq =/= rxClkFromTxQAsked
  mainbandTx.io.patternCross <> patternWriterCross.io.cross
  mainbandRx.io.patternCross <> patternReaderCross.io.cross

  mainbandTx.io.rdi.lpIrdy := io.rdi.lpIrdy
  mainbandTx.io.rdi.lpValid := io.rdi.lpValid
  mainbandTx.io.rdi.lpData := io.rdi.lpData

  // From a flop, so no glitch reaches Sync3. A single stage for all of them
  // keeps their order.
  def divLevel[T <: Data](x: T): T =
    if (separateDivClocks) RegNext(x, 0.U.asTypeOf(x)) else x

  mainbandTx.io.ctrl.mainbandActive := divLevel(mainbandActive)
  mainbandTx.io.ctrl.stallDrain := divLevel(rdiController.io.stallDrain)
  mainbandTx.io.ctrl.trdyEnable := divLevel(rdiController.io.trdyEnable)
  rdiController.io.trdyOpen :=
    Sync3(mainbandTx.io.trdyOpen, false.B, !separateDivClocks)
  mainbandTx.io.ctrl.isActive := divLevel(isActive)
  mainbandTx.io.ctrl.inLinkInit :=
    divLevel(ltsm.io.ltState === LTState.sLINKINIT)
  mainbandTx.io.ctrl.inPatternState := divLevel(
    (ltsm.io.ltState === LTState.sMBINIT) ||
      (ltsm.io.ltState === LTState.sMBTRAIN)
  )

  // Stores the width codes, so all users see the same value
  val mainbandWidth = Module(new MainbandWidth)
  mainbandWidth.io.resetWidth := ltsm.io.widthReset
  mainbandWidth.io.hw := ltsm.io.widthWrite
  ltsm.io.initWidthCode := io.ctrl.targetWidthCode
  ltsm.io.currLocalTxFunctionalLanes := mainbandWidth.io.txCode
  ltsm.io.currRemoteTxFunctionalLanes := mainbandWidth.io.rxCode

  // On UCIe-S x8, 011b means eight Lanes. Only the datapath converts the code.
  mainbandTx.io.ctrl.localTxFunctionalLanes := divLevel(
    PatternLaneMap.datapathCode(
      ltsm.io.localTxFunctionalLanes,
      ltsm.io.negotiatedBy8
    )
  )
  mainbandTx.io.ctrl.laneReversal := ltsm.io.doLaneReversal
  mainbandTx.io.ctrl.negotiatedBy8 := divLevel(ltsm.io.negotiatedBy8)

  // Selects the pattern for the words of Track. The driver enable goes to the
  // PHY with the Lane enables.
  mainbandTx.io.ctrl.txTrackPattern :=
    divLevel(ltsm.io.mbCtrlIo.txTrackPattern)

  mainbandTx.io.ctrl.stuckAtLaneMask := divLevel(ltsm.io.stuckAtLaneMask)
  mainbandTx.io.ctrl.remoteRxTerminated :=
    divLevel(io.ctrl.remoteRxTerminated)

  // No gating in continuous mode and during a recalibration
  mainbandTx.io.ctrl.continuous :=
    divLevel(negotiatedContinuous || ltsm.io.recalInProgress)
  mainbandTx.io.ctrl.quarterRate := divLevel(operatingQuarterRate)
  mainbandTx.io.ctrl.postambleWords := divLevel(io.ctrl.remoteRxPostambleWords)
  mainbandTx.io.ctrl.clockModeTraining := divLevel(clockModeTraining)
  mainbandTx.io.ctrl.parkLowOnly := divLevel(io.ctrl.txClkParkLow)
  mainbandTx.io.ctrl.wordsInPhy := divLevel(io.ctrl.txWordsInPhy)
  mainbandTx.io.ctrl.rxClkCalSendFwClkPattern :=
    ltsm.io.rxClkCalSendFwClkPattern
  mainbandTx.io.ctrl.rxClkCalSendTrkPattern := ltsm.io.rxClkCalSendTrkPattern

  // Answers in RXCLKCAL depend on whether the clock runs, so this checks
  // the words that the PHY has taken. A running clock has an edge within any
  // four UI, at half and at quarter rate.
  val clockAndTrackRun = withClockAndReset(io.clkRst.txDivClk, txDivRst) {
    val tx = mainbandTx.io.analogTx
    def runs(lane: UInt): Bool = lane(3, 0).orR && !lane(3, 0).andR
    RegEnable(
      tx.valid && runs(tx.bits.clkP) && runs(tx.bits.trk),
      false.B,
      tx.ready
    )
  }
  ltsm.io.clockAndTrackRun :=
    Sync3(clockAndTrackRun, false.B, !separateDivClocks)
  mainbandTx.io.ctrl.scramblerResetLfsr :=
    scramblerResetCrossing.io.txResetLfsr

  io.analog.mainband.tx <> mainbandTx.io.analogTx

  // RDI leaves Active only once the receive side is shut, as pl_error may be
  // high only in Active
  val rxGate = Module(new MainbandRxGate(!separateDivClocks))
  rxGate.io.want := mainbandActive && !rdiController.io.rxHold
  rxGate.io.clockParked := patternReaderCross.io.rxParked
  rxGate.io.clockAlive := patternReaderCross.io.rxAlive
  rxGate.io.echo := mainbandRx.io.ctrl.activeEcho
  mainbandRx.io.ctrl.mainbandActive := rxGate.io.active
  mainbandRx.io.ctrl.activeParked := rxGate.io.parked
  rdiController.io.rxShut := rxGate.io.shut
  io.rxDrop := rdiController.io.rxDrop

  // Same conversion of 011b for the remote's code
  mainbandRx.io.ctrl.localRxFunctionalLanes := divLevel(
    PatternLaneMap.datapathCode(
      ltsm.io.remoteTxFunctionalLanes,
      ltsm.io.negotiatedBy8
    )
  )

  mainbandRx.io.ctrl.laneMaskRx := io.ctrl.rxCompareLaneMask

  // Level, as rxDivClk may stop
  mainbandRx.io.ctrl.linkInitReset :=
    (if (separateDivClocks)
       RegNext(ltsm.io.ltState === LTState.sLINKINIT, false.B)
     else ltsm.io.scramblerReset)
  mainbandRx.io.analogRx <> io.analog.mainband.rx

  // Flag stays set in the domain of rxDivClk, so a level synchronizer is
  // enough
  val framingErrorSync =
    Sync3(mainbandRx.io.ctrl.validFramingError, false.B, !separateDivClocks)

  // Rising edge causes one Retrain, and LINKINIT clears the flag
  val framingErrorPrev = RegNext(framingErrorSync, false.B)
  rdiController.io.internalRetrainRequest :=
    framingErrorSync && !framingErrorPrev

  scramblerResetCrossing.io.pulse := ltsm.io.scramblerReset
  scramblerResetCrossing.io.txDivClk := io.clkRst.txDivClk
  scramblerResetCrossing.io.txDivRst := io.clkRst.txDivRst

  // ===========================================================================
  // RDI outputs
  // ===========================================================================
  // A single source, so pl_lnk_cfg and the datapath always agree
  val negotiatedBy8 = ltsm.io.negotiatedBy8

  val txLinkWidth =
    PatternLaneMap.linkWidth(ltsm.io.localTxFunctionalLanes, negotiatedBy8)
  val rxLinkWidth =
    PatternLaneMap.linkWidth(ltsm.io.remoteTxFunctionalLanes, negotiatedBy8)

  // Link has the width of the narrower direction, as one may reduce its
  // Lanes a pass of REPAIR earlier. The last width holds until the new one is
  // final, so a Link that fails in REPAIR never shows another width.
  val narrowerWidth =
    Mux(txLinkWidth.asUInt < rxLinkWidth.asUInt, txLinkWidth, rxLinkWidth)
  val lastLinkWidth =
    RegEnable(narrowerWidth, LinkWidth.x4, ltsm.io.widthSettled)
  val linkWidth = Mux(ltsm.io.widthSettled, narrowerWidth, lastLinkWidth)
  val initLinkWidth =
    PatternLaneMap.linkWidth(ltsm.io.linkInitWidthCode, negotiatedBy8)
  io.status.linkWidth := linkWidth
  io.status.widthIsAsked := ltsm.io.widthIsAsked
  io.status.initLinkWidth := initLinkWidth

  // Width that Link Control requested isn't a degrade
  io.status.widthDegraded := linkWidth.asUInt < initLinkWidth.asUInt

  // pl_trainerror stays high until RDI changes from LinkError to Reset
  val phyFatalReg = RegInit(false.B)
  val phyFatalSawLinkErrorReg = RegInit(false.B)
  when(sidebandFatalEvent || rdiController.io.liveLinkTimeout) {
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

  // For the chip, which can add its own crossing
  io.rdi.txLclk := io.clkRst.txDivClk
  io.rdi.rxLclk := io.clkRst.rxDivClk

  io.rdi.plTrdy := mainbandTx.io.rdi.plTrdy

  io.rdi.plValid := mainbandRx.io.rdi.plValid
  io.rdi.plData := mainbandRx.io.rdi.plData
  io.rdi.plStateSts := rdiStateSts
  io.rdi.plInbandPres := rdiController.io.rdi.plInbandPres

  // Belongs to txLclk, so it comes from a flop on txDivClk
  io.rdi.plStallReq :=
    withClockAndReset(io.clkRst.txDivClk, txDivRst) {
      Sync3(rdiController.io.rdi.plStallReq, false.B, !separateDivClocks)
    }
  io.rdi.plClkReq := rdiController.io.rdi.plClkReq
  io.rdi.plWakeAck := rdiController.io.rdi.plWakeAck
  io.rdi.plSpeedmode := SpeedMode.toPin(ltsm.io.phyCtrlIo.freqSel)

  io.rdi.plLnkCfg := linkWidth

  // Source for pl_nferror would have to request the clocks before its pulse
  io.rdi.plNfError := false.B
  io.rdi.plTrainError := ltsm.io.fatalTrainingError || phyFatalReg
  io.rdi.plPhyInRecenter := phyInRecenter
  io.rdi.plError := mainbandRx.io.rdi.plError

  // Every fault of the PHY causes a Retrain or LinkError, so none is
  // correctable
  io.rdi.plCError := false.B

  // May change only in RDI's Reset, which the order of the training states
  // ensures
  io.rdi.plMaxSpeedmode :=
    ltsm.io.negotiatedPhyParamSettings.valid &&
      (ltsm.io.negotiatedPhyParamSettings.bits.maxDataRate >
        SpeedMode.speed32.asUInt)
}

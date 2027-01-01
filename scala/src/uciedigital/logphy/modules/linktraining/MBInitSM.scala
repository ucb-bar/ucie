package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common.SpeedMode
import edu.berkeley.cs.uciedigital.config.{AfeParams, SidebandParams}
import edu.berkeley.cs.uciedigital.sideband._

/** Our parameters for the exchange, those of the remote, and whether they are
  * compatible.
  */
class MbInitParamsIO extends Bundle {
  val localPhySettings = Flipped(Valid(new PHYParamExchangeIO()))
  val remotePhySettings = Valid(new PHYParamExchangeIO())
  val interoperableParamsFound = Input(Bool())
}

/** Steps of MBINIT in their order. */
object MBInitState extends ChiselEnum {
  val sPARAM, sCAL, sREPAIRCLK, sREPAIRVAL, sREVERSALMB, sREPAIRMB, sTOMBTRAIN =
    Value
}

/** Sub-steps, with a different meaning in each step. */
object MBInitSubstate extends ChiselEnum {
  val s0, s1, s2, s3, s4 = Value
}

/** Runs MBINIT from PARAM to REPAIRMB, once after each reset.
  *
  *   - Requester and the responder leave each step together.
  *   - Settings are valid only if both sides agree on them, otherwise `error`
  *     ends the training. `done` and the settings hold until the reset.
  *   - Pattern reader starts before the answer that lets the remote send, so no
  *     pattern is missed.
  *   - CAL waits for the tuner.
  *
  * Module has no timeout and doesn't stop when `start` falls. The LTSM has to
  * measure the time and to ignore the outputs after that.
  */
class MBInitSM(afeParams: AfeParams, sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val pauseAfterParam = Input(Bool())
    val pausedAtParam = Output(Bool())
    val pauseSidebandResume = Output(Bool())
    val mbInitCalDone = Input(Bool())
    val localPhySettings = Flipped(Valid(new PHYParamExchangeIO()))
    val targetWidthCode = Input(UInt(3.W))

    // REPAIRCLK reports every clock Lane as good without a test, and requests
    // nothing from the PHY
    val repairClkBypass = Input(Bool())

    // Makes the PHY sample the forwarded clock as data in REPAIRCLK. Decoded
    // from the state, so the LTSM has to register it. `rxClkSrcSettled` is high
    // while the PHY uses the requested source, both in REPAIRCLK and after it.
    val rxClkFromTxQReq = Output(Bool())
    val rxClkSrcSettled = Input(Bool())

    val currentState = Output(MBInitState())
    val mbLaneCtrlIo = new MainbandLaneCtrlIO(afeParams)
    val mbInitCalStart = Output(Bool())
    val applyLaneReversal = Output(Bool())
    val widthApply = Output(new MainbandWidthApply)
    val interoperableParamsNotFound =
      Output(Bool())
    val negotiatedPhySettings = Valid(new PHYParamExchangeIO())
    val remoteAdvertisedClockPhase = Output(UInt(1.W))
    val usingPatternWriter = Output(Bool())
    val usingPatternReader = Output(Bool())

    val fsmCtrl = new SubFsmControlIO()
    val patternWriterIo = Flipped(new PatternWriterIO)

    val patternSending = Input(Bool())
    val patternReaderIo = Flipped(new PatternReaderClientIO(afeParams.mbLanes))
    val requesterSbLaneIo = new SidebandLaneIO(sbParams)
    val responderSbLaneIo = new SidebandLaneIO(sbParams)
    val txPtTestReqInterfaceIo = new TxInitPtTestRequesterInterfaceIO(afeParams)
    val txPtTestRespInterfaceIo = new TxInitPtTestResponderInterfaceIO()
  })

  val requester = Module(new MBInitRequester(afeParams, sbParams))
  val responder = Module(new MBInitResponder(afeParams, sbParams))

  // ===========================================================================
  // Parameter exchange
  // ===========================================================================
  val remoteModuleId = RegInit(0.U(2.W))
  val remoteVoltageSwing = RegInit(0.U(5.W))
  val remoteMaxDataRate = RegInit(0.U(4.W))
  val remoteClockMode = RegInit(0.U(1.W))
  val remoteClockPhase = RegInit(0.U(1.W))
  val remoteUcieSx8 = RegInit(0.U(1.W))
  val remoteSbFeatExt = RegInit(0.U(1.W))
  val remoteTxAdjRuntime = RegInit(0.U(1.W))
  val remoteSettingsValid = RegInit(false.B)

  when(responder.io.phyParams.remotePhySettings.valid) {
    remoteModuleId := responder.io.phyParams.remotePhySettings.bits.moduleId
    remoteVoltageSwing := responder.io.phyParams.remotePhySettings.bits.voltageSwing
    remoteMaxDataRate := responder.io.phyParams.remotePhySettings.bits.maxDataRate
    remoteClockMode := responder.io.phyParams.remotePhySettings.bits.clockMode
    remoteClockPhase := responder.io.phyParams.remotePhySettings.bits.clockPhase
    remoteUcieSx8 := responder.io.phyParams.remotePhySettings.bits.ucieSx8
    remoteSbFeatExt := responder.io.phyParams.remotePhySettings.bits.sbFeatExt
    remoteTxAdjRuntime := responder.io.phyParams.remotePhySettings.bits.txAdjRuntime
    remoteSettingsValid := true.B
  }

  val localNegotiatedTxAdjRuntime = RegInit(0.U(1.W))
  val localNegotiatedSbFeatExt = RegInit(0.U(1.W))
  val localNegotiatedClockPhase = RegInit(0.U(1.W))
  val localNegotiatedClockMode = RegInit(0.U(1.W))
  val localNegotiatedMaxDataRate = RegInit(0.U(4.W))
  val localNegotiatedParamsValid = RegInit(false.B)

  // Codes increase with the rate, so the common rate is the minimum
  val negotiatedMaxRate = Mux(
    remoteMaxDataRate < io.localPhySettings.bits.maxDataRate,
    remoteMaxDataRate,
    io.localPhySettings.bits.maxDataRate
  )

  // Clock Phase applies only at 24 and 32 GT/s
  val quarterRateAllowed =
    (negotiatedMaxRate === SpeedMode.speed24.asUInt) ||
      (negotiatedMaxRate === SpeedMode.speed32.asUInt)

  when(remoteSettingsValid) {
    localNegotiatedTxAdjRuntime := remoteTxAdjRuntime & io.localPhySettings.bits.txAdjRuntime
    localNegotiatedSbFeatExt := remoteSbFeatExt & io.localPhySettings.bits.sbFeatExt

    // Response confirms the remote's requests, and Clock Phase depends on
    // the rate
    localNegotiatedClockPhase := remoteClockPhase & quarterRateAllowed.asUInt
    localNegotiatedClockMode := remoteClockMode
    localNegotiatedMaxDataRate := negotiatedMaxRate
    localNegotiatedParamsValid := true.B
  }

  // Stored, as the remote's response can arrive before its request
  val remoteNegotiatedTxAdjRuntime = RegInit(0.U(1.W))
  val remoteNegotiatedSbFeatExt = RegInit(0.U(1.W))
  val remoteNegotiatedClockPhase = RegInit(0.U(1.W))
  val remoteNegotiatedClockMode = RegInit(0.U(1.W))
  val remoteNegotiatedMaxDataRate = RegInit(0.U(4.W))
  val remoteNegotiatedParamsValid = RegInit(false.B)

  when(requester.io.phyParams.remotePhySettings.valid) {
    remoteNegotiatedTxAdjRuntime := requester.io.phyParams.remotePhySettings.bits.txAdjRuntime
    remoteNegotiatedSbFeatExt := requester.io.phyParams.remotePhySettings.bits.sbFeatExt
    remoteNegotiatedClockPhase := requester.io.phyParams.remotePhySettings.bits.clockPhase
    remoteNegotiatedClockMode := requester.io.phyParams.remotePhySettings.bits.clockMode
    remoteNegotiatedMaxDataRate := requester.io.phyParams.remotePhySettings.bits.maxDataRate
    remoteNegotiatedParamsValid := true.B
  }
  val interoperableParamsComparison = Wire(Bool())
  val interoperableParamsFound = Wire(Bool())
  val interoperableParamsErrorFlag = Wire(Bool())

  // Remote's response confirms our request, so its Clock Phase and Clock
  // Mode are compared with ours. Below 24 GT/s Clock Phase has no effect, so a
  // remote that only returns our bit still trains.
  interoperableParamsComparison := (localNegotiatedTxAdjRuntime === remoteNegotiatedTxAdjRuntime) &&
    (localNegotiatedSbFeatExt === remoteNegotiatedSbFeatExt) &&
    (!quarterRateAllowed ||
      remoteNegotiatedClockPhase === io.localPhySettings.bits.clockPhase) &&
    (remoteNegotiatedClockMode === io.localPhySettings.bits.clockMode) &&
    (localNegotiatedMaxDataRate === remoteNegotiatedMaxDataRate)

  interoperableParamsFound := interoperableParamsComparison &&
    remoteNegotiatedParamsValid && localNegotiatedParamsValid
  interoperableParamsErrorFlag := !interoperableParamsComparison &&
    remoteNegotiatedParamsValid && localNegotiatedParamsValid

  val interpretBy8Lane = Wire(Bool())
  interpretBy8Lane := (io.localPhySettings.bits.ucieSx8 & io.localPhySettings.valid) |
    (remoteUcieSx8 & remoteSettingsValid)

  requester.io.start := io.fsmCtrl.start
  requester.io.mbInitCalDone := io.mbInitCalDone
  requester.io.responderRdy := responder.io.responderRdy
  requester.io.pauseAfterParam := io.pauseAfterParam
  responder.io.pauseAfterParam := io.pauseAfterParam
  io.pausedAtParam :=
    requester.io.pausedAtParam || responder.io.pausedAtParam
  io.pauseSidebandResume :=
    requester.io.pauseSidebandResume || responder.io.pauseSidebandResume
  requester.io.interpretBy8Lane := interpretBy8Lane
  requester.io.targetWidthCode := io.targetWidthCode
  requester.io.rxWidthChanged := responder.io.rxWidthChanged
  requester.io.remoteCodeChanged := responder.io.remoteCodeChanged
  requester.io.remoteTestsAgain := responder.io.remoteTestsAgain
  requester.io.remoteEnded := responder.io.remoteEnded
  requester.io.phyParams.localPhySettings := io.localPhySettings
  requester.io.phyParams.interoperableParamsFound := interoperableParamsFound

  responder.io.start := io.fsmCtrl.start
  responder.io.requesterRdy := requester.io.requesterRdy
  responder.io.interpretBy8Lane := interpretBy8Lane
  responder.io.txWidthChanged := requester.io.txWidthChanged
  responder.io.requesterAtEnd := requester.io.atRepairEnd
  responder.io.localTxFunctionalLanes := requester.io.localFunctionalLanes
  responder.io.localTxCodeValid := requester.io.localTxCodeValid
  requester.io.rxCodeInUse := responder.io.rxCodeInUse
  responder.io.phyParams.localPhySettings.valid := localNegotiatedParamsValid

  // These three fields are reserved in the response
  responder.io.phyParams.localPhySettings.bits.voltageSwing := 0.U
  responder.io.phyParams.localPhySettings.bits.ucieSx8 := 0.U
  responder.io.phyParams.localPhySettings.bits.moduleId := 0.U
  responder.io.phyParams.localPhySettings.bits.txAdjRuntime := localNegotiatedTxAdjRuntime
  responder.io.phyParams.localPhySettings.bits.sbFeatExt := localNegotiatedSbFeatExt
  responder.io.phyParams.localPhySettings.bits.clockPhase := localNegotiatedClockPhase
  responder.io.phyParams.localPhySettings.bits.clockMode := localNegotiatedClockMode
  responder.io.phyParams.localPhySettings.bits.maxDataRate := localNegotiatedMaxDataRate
  responder.io.phyParams.interoperableParamsFound := interoperableParamsFound

  // Both halves enter and leave REPAIRCLK together, so either one shows it
  io.rxClkFromTxQReq := !io.repairClkBypass &&
    (requester.io.currentState === MBInitState.sREPAIRCLK ||
      responder.io.currentState === MBInitState.sREPAIRCLK)
  responder.io.rxClkSrcSettled := io.rxClkSrcSettled
  responder.io.repairClkBypass := io.repairClkBypass

  io.fsmCtrl.done := requester.io.done && responder.io.done
  io.fsmCtrl.substateTransitioning := requester.io.transitioningState
  io.fsmCtrl.error := requester.io.error | responder.io.error | interoperableParamsErrorFlag

  // Only the sideband feature exchange can Stall, and this design doesn't
  // advertise that feature
  io.fsmCtrl.stallReceived := false.B
  io.currentState := requester.io.currentState
  io.mbLaneCtrlIo := requester.io.mbLaneCtrlIo
  io.mbInitCalStart := requester.io.mbInitCalStart
  io.applyLaneReversal := requester.io.applyLaneReversal
  io.widthApply := responder.io.widthApply
  io.requesterSbLaneIo <> requester.io.sbLaneIo
  io.responderSbLaneIo <> responder.io.sbLaneIo
  io.patternWriterIo <> requester.io.patternWriterIo
  requester.io.patternSending := io.patternSending
  io.patternReaderIo <> responder.io.patternReaderIo
  io.txPtTestReqInterfaceIo <> requester.io.txPtTestReqInterfaceIo
  io.txPtTestRespInterfaceIo <> responder.io.txPtTestRespInterfaceIo
  io.interoperableParamsNotFound := interoperableParamsErrorFlag
  io.usingPatternWriter := requester.io.usingPatternWriter
  io.usingPatternReader := responder.io.usingPatternReader

  // `clockMode` is the mode of our Transmitter, as requested by the remote
  io.negotiatedPhySettings.valid := interoperableParamsFound
  io.negotiatedPhySettings.bits.voltageSwing := remoteVoltageSwing
  io.negotiatedPhySettings.bits.maxDataRate := localNegotiatedMaxDataRate
  io.negotiatedPhySettings.bits.clockMode := localNegotiatedClockMode
  io.negotiatedPhySettings.bits.clockPhase := localNegotiatedClockPhase
  io.negotiatedPhySettings.bits.ucieSx8 := interpretBy8Lane
  io.negotiatedPhySettings.bits.sbFeatExt := localNegotiatedSbFeatExt
  io.negotiatedPhySettings.bits.txAdjRuntime := localNegotiatedTxAdjRuntime
  io.negotiatedPhySettings.bits.moduleId := remoteModuleId
  io.remoteAdvertisedClockPhase := remoteClockPhase
}

/** Sends our requests and patterns. */
class MBInitRequester(afeParams: AfeParams, sbParams: SidebandParams)
    extends Module {
  val io = IO(new Bundle {
    val start = Input(Bool())
    val mbInitCalDone = Input(Bool())
    val responderRdy = Input(Bool())
    val targetWidthCode = Input(UInt(3.W))
    val interpretBy8Lane = Input(Bool())
    val rxWidthChanged = Input(Bool())

    // For REPAIRMB, the width that the remote sent and what it does after a
    // round
    val remoteCodeChanged = Input(Bool())
    val remoteTestsAgain = Input(Bool())
    val remoteEnded = Input(Bool())
    val atRepairEnd = Output(Bool())

    // Width code of our Receiver since the last round of REPAIRMB
    val rxCodeInUse = Input(UInt(3.W))
    val pauseAfterParam = Input(Bool())

    val pausedAtParam = Output(Bool())
    val pauseSidebandResume = Output(Bool())
    val done = Output(Bool())
    val transitioningState = Output(Bool())
    val currentState = Output(MBInitState())
    val mbLaneCtrlIo = new MainbandLaneCtrlIO(afeParams)
    val mbInitCalStart = Output(Bool())
    val requesterRdy = Output(Bool())
    val applyLaneReversal = Output(Bool())
    val localFunctionalLanes = Output(UInt(3.W))
    val localTxCodeValid = Output(Bool())
    val txWidthChanged = Output(Bool())
    val error = Output(Bool())
    val usingPatternWriter = Output(Bool())

    val sbLaneIo = new SidebandLaneIO(sbParams)
    val phyParams = new MbInitParamsIO()
    val patternWriterIo = Flipped(new PatternWriterIO)
    val patternSending = Input(Bool())
    val txPtTestReqInterfaceIo = new TxInitPtTestRequesterInterfaceIO(afeParams)
  })

  val sbMsgExchanger = Module(
    new SidebandMessageExchanger(
      sbParams,
      readsReceived = false
    )
  )

  val currentState = RegInit(MBInitState.sPARAM)
  val nextState = WireInit(currentState)
  currentState := nextState
  io.currentState := currentState

  val substateReg = RegInit(MBInitSubstate.s0)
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

  io.mbInitCalStart := currentState === MBInitState.sCAL

  val errorDetectedReg = RegInit(false.B)
  val errorDetectedWire = WireInit(false.B)
  val errorDetected = Wire(Bool())

  errorDetected := errorDetectedReg || errorDetectedWire
  when(errorDetectedWire) {
    errorDetectedReg := true.B
  }

  io.error := errorDetectedReg
  io.transitioningState := currentState =/= nextState
  io.done := false.B

  SidebandMessageExchanger.tieOff(sbMsgExchanger)
  sbMsgExchanger.io.clear := (currentState =/= nextState) || (substateReg =/= nextSubstate)
  sbMsgExchanger.io.sbLaneIo <> io.sbLaneIo

  io.mbLaneCtrlIo.txDataEn.foreach(_ := false.B)
  io.mbLaneCtrlIo.txClkEn := false.B
  io.mbLaneCtrlIo.txValidEn := false.B
  io.mbLaneCtrlIo.txTrackEn := false.B
  io.mbLaneCtrlIo.txTrackPattern := false.B
  io.mbLaneCtrlIo.rxDataEn.foreach(_ := false.B)
  io.mbLaneCtrlIo.rxClkEn := false.B
  io.mbLaneCtrlIo.rxValidEn := false.B
  io.mbLaneCtrlIo.rxTrackEn := false.B

  io.patternWriterIo.req.valid := false.B
  io.patternWriterIo.req.bits.patternType := PatternSelect.VALTRAIN

  // There is no start req for these patterns, so each has the length of its
  // state
  io.patternWriterIo.req.bits.mode := PatternModeSetup.fixed
  io.usingPatternWriter := false.B

  io.txPtTestReqInterfaceIo.start := false.B
  io.txPtTestReqInterfaceIo.patternType := PatternSelect.PERLANEID

  // Eye center, Per Lane ID, VALTRAIN, continuous mode and comparison per Lane
  io.txPtTestReqInterfaceIo.linkTrainingParameters.clockPhase := 0.U
  io.txPtTestReqInterfaceIo.linkTrainingParameters.dataPattern := 1.U
  io.txPtTestReqInterfaceIo.linkTrainingParameters.validPattern := 0.U
  io.txPtTestReqInterfaceIo.linkTrainingParameters.patternMode := 0.U
  io.txPtTestReqInterfaceIo.linkTrainingParameters.iterationCount := 1.U
  io.txPtTestReqInterfaceIo.linkTrainingParameters.idleCount := 0.U
  io.txPtTestReqInterfaceIo.linkTrainingParameters.burstCount := 2048.U
  io.txPtTestReqInterfaceIo.linkTrainingParameters.maxErrorThreshold := 0.U
  io.txPtTestReqInterfaceIo.linkTrainingParameters.comparisonMode := 0.U

  val mbInitParamReqDataBits = Wire(UInt(64.W))
  mbInitParamReqDataBits := Cat(
    0.U(48.W), // Reserved
    io.phyParams.localPhySettings.bits.txAdjRuntime,
    io.phyParams.localPhySettings.bits.sbFeatExt,
    io.phyParams.localPhySettings.bits.ucieSx8,
    io.phyParams.localPhySettings.bits.moduleId,
    io.phyParams.localPhySettings.bits.clockPhase,
    io.phyParams.localPhySettings.bits.clockMode,
    io.phyParams.localPhySettings.bits.voltageSwing,
    io.phyParams.localPhySettings.bits.maxDataRate
  )

  io.phyParams.remotePhySettings.valid := false.B
  io.phyParams.remotePhySettings.bits.txAdjRuntime := sbMsgExchanger.reply
    .bits(79)
  io.phyParams.remotePhySettings.bits.sbFeatExt := sbMsgExchanger.reply.bits(
    78
  )
  io.phyParams.remotePhySettings.bits.ucieSx8 := 0.U
  io.phyParams.remotePhySettings.bits.moduleId := 0.U
  io.phyParams.remotePhySettings.bits.clockPhase := sbMsgExchanger.reply.bits(
    74
  )
  io.phyParams.remotePhySettings.bits.clockMode := sbMsgExchanger.reply.bits(
    73
  )
  io.phyParams.remotePhySettings.bits.voltageSwing := 0.U
  io.phyParams.remotePhySettings.bits.maxDataRate := sbMsgExchanger.reply
    .bits(67, 64)

  // Bits 40 to 42 are MsgInfo[2:0], and all three have to pass
  val repairClkSuccess = Wire(Bool())
  repairClkSuccess := sbMsgExchanger.reply.bits(40) &&
    sbMsgExchanger.reply.bits(41) &&
    sbMsgExchanger.reply.bits(42)
  val repairValSuccess = Wire(Bool())
  repairValSuccess := sbMsgExchanger.reply.bits(40)
  val reversalMbSuccess = Wire(Bool())

  val perLaneResults = SBMsgField.data(sbMsgExchanger.reply.bits)

  // Exactly half of the Lanes already means reversal, so a pass needs more than
  // half
  val reversalLanes = afeParams.mbLanes

  // PopCount is a tree of adders, so this can be a long path
  when(io.interpretBy8Lane) {
    // x16 module that runs as UCIe-S x8 counts only Lanes 7:0
    reversalMbSuccess := PopCount(perLaneResults(7, 0)) > 4.U
  }.otherwise {
    reversalMbSuccess :=
      PopCount(perLaneResults(reversalLanes - 1, 0)) > (reversalLanes / 2).U
  }

  // ===========================================================================
  // Calibration, reversal and width
  // ===========================================================================
  // Software completes the calibration, and the done req waits for it
  val mbInitCalDoneReg = RegInit(false.B)
  when(io.mbInitCalDone) { mbInitCalDoneReg := true.B }

  val applyReversalMbTxReg = RegInit(false.B)
  io.applyLaneReversal := applyReversalMbTxReg

  // From when the writer takes a request until it is complete
  val patternRunning = RegInit(false.B)
  when(io.patternWriterIo.req.fire) {
    patternRunning := true.B
  }.elsewhen(io.patternWriterIo.resp.complete) {
    patternRunning := false.B
  }

  // In REPAIRVAL the Valid driver is on only for VALTRAIN, until its last word
  // and its postamble have left. The writer is done some words before that.
  val valTrainOut = RegInit(false.B)
  when(
    currentState === MBInitState.sREPAIRVAL && io.patternWriterIo.req.fire
  ) {
    valTrainOut := true.B
  }.elsewhen(!patternRunning && !io.patternSending) {
    valTrainOut := false.B
  }

  val localTxFunctionalLanesReg = RegInit(
    "b011".U(3.W) // all Lanes functional
  )
  val faultInLowerLanes = RegInit(false.B)
  val faultInUpperLanes = RegInit(false.B)
  val localFuncLanesWire = Wire(UInt(3.W))
  val widthChange = Wire(Bool())

  // All users see the results, so `start` selects the one that stores them
  when(
    io.txPtTestReqInterfaceIo.start && io.txPtTestReqInterfaceIo.ptTestResults.valid
  ) {
    val (lowerFault, upperFault) = PatternLaneMap.faultHalves(
      localTxFunctionalLanesReg,
      PatternLaneMap.usableResults(
        localTxFunctionalLanesReg,
        io.rxCodeInUse,
        io.txPtTestReqInterfaceIo.ptTestResults.bits.lanes.map(
          _.asBool && io.txPtTestReqInterfaceIo.ptTestResults.bits.validPass
        ),
        afeParams.mbLanes,
        io.interpretBy8Lane
      ),
      afeParams.mbLanes,
      io.interpretBy8Lane
    )
    faultInLowerLanes := lowerFault
    faultInUpperLanes := upperFault
  }

  val testedTarget = PatternLaneMap.degradeTarget(
    localTxFunctionalLanesReg,
    faultInLowerLanes,
    faultInUpperLanes,
    io.interpretBy8Lane
  )

  // Target Link Width of x8 reduces a x16 code to Lanes 0 to 7 here, so
  // REPAIRMB sends it to the remote. For UCIe-S x8 the full code already means
  // x8.
  val narrowToTarget = !io.interpretBy8Lane &&
    io.targetWidthCode === "b001".U && testedTarget === "b011".U
  val degradeTargetWire = Mux(narrowToTarget, "b001".U(3.W), testedTarget)

  localFuncLanesWire := localTxFunctionalLanesReg
  widthChange := localTxFunctionalLanesReg =/= localFuncLanesWire

  io.txWidthChanged := widthChange
  io.localFunctionalLanes := localTxFunctionalLanesReg
  io.localTxCodeValid := currentState === MBInitState.sREPAIRMB &&
    substateReg === MBInitSubstate.s2
  io.atRepairEnd := currentState === MBInitState.sREPAIRMB &&
    substateReg === MBInitSubstate.s3

  // Both sides test again after a width has changed. The remote may already
  // have reduced its Transmitter when our code arrives, which only it knows. So
  // if nothing changed here, its next message decides.
  val awaitRemote = RegInit(false.B)

  // ===========================================================================
  // Pause
  // ===========================================================================
  // Pause code 001b stops after PARAM, so this holds the exit from it
  val paramExitReady = Wire(Bool())
  val paramPauseHeld = RegInit(false.B)
  paramExitReady := (io.requesterRdy && io.responderRdy) || paramPauseHeld

  // Stored, as holding only the ready pair could leave one half behind. Only
  // PARAM pauses, so a later request never stops another state or disables its
  // timeout.
  when(currentState =/= nextState) {
    paramPauseHeld := false.B
  }.elsewhen(
    currentState === MBInitState.sPARAM && paramExitReady &&
      io.pauseAfterParam
  ) {
    paramPauseHeld := true.B
  }

  // LTSM uses this level for the resume and for the timeout
  io.pausedAtParam := paramPauseHeld

  // MBINIT.CAL Done req is the message that ends a pause in MBINIT
  io.pauseSidebandResume := paramPauseHeld && io.sbLaneIo.rx.valid &&
    SBMsgCompare(io.sbLaneIo.rx.bits.data, SBM.MBINIT_CAL_DONE_REQ)

  // ===========================================================================
  // State machine
  // ===========================================================================
  switch(currentState) {
    is(MBInitState.sPARAM) {
      // High impedance in PARAM and CAL
      when(io.start) {
        errorDetectedReg := false.B
        applyReversalMbTxReg := false.B

        // All Lanes that PARAM negotiated, as in MainbandWidth
        localTxFunctionalLanesReg := "b011".U
        faultInLowerLanes := false.B
        faultInUpperLanes := false.B
        mbInitCalDoneReg := false.B

        sbMsgExchanger.io.req.valid := io.phyParams.localPhySettings.valid
        sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
          SBM.MBINIT_PARAM_CONFIGURATION_REQ,
          data = mbInitParamReqDataBits
        )
        sbMsgExchanger.io.rxRefBitPattern.valid := true.B
        sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_PARAM_CONFIGURATION_RESP

        io.phyParams.remotePhySettings.valid := sbMsgExchanger.reply.valid

        requesterRdy := sbMsgExchanger.io.exchDone && io.phyParams.interoperableParamsFound

        when(paramExitReady && !io.pauseAfterParam) {
          nextState := MBInitState.sCAL
        }
      }
    }
    is(MBInitState.sCAL) {
      sbMsgExchanger.io.req.valid := mbInitCalDoneReg
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(SBM.MBINIT_CAL_DONE_REQ)
      sbMsgExchanger.io.rxRefBitPattern.valid := sbMsgExchanger.sent
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_CAL_DONE_RESP

      requesterRdy := sbMsgExchanger.io.exchDone

      when(io.requesterRdy && io.responderRdy) {
        nextState := MBInitState.sREPAIRCLK
      }
    }
    is(MBInitState.sREPAIRCLK) {
      // Valid stays in high impedance until its own repair
      io.mbLaneCtrlIo.txClkEn := true.B

      // Clock repair pattern is also sent on TTRK_L
      io.mbLaneCtrlIo.txTrackEn := true.B
      io.mbLaneCtrlIo.txTrackPattern := true.B
      io.mbLaneCtrlIo.rxClkEn := true.B
      io.mbLaneCtrlIo.rxValidEn := true.B
      io.mbLaneCtrlIo.rxTrackEn := true.B

      io.usingPatternWriter := true.B

      switch(substateReg) {
        is(MBInitSubstate.s0) { // INIT
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRCLK_INIT_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRCLK_INIT_RESP

          io.patternWriterIo.req.valid := sbMsgExchanger.io.exchDone && io.patternWriterIo.req.ready
          io.patternWriterIo.req.bits.patternType := PatternSelect.CLKREPAIR

          when(io.patternWriterIo.resp.complete) {
            nextSubstate := MBInitSubstate.s1
          }
        }
        is(MBInitSubstate.s1) { // RESULT
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRCLK_RESULT_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRCLK_RESULT_RESP

          errorDetectedWire := sbMsgExchanger.reply.valid && !repairClkSuccess

          when(
            (sbMsgExchanger.reply.valid && repairClkSuccess) && !errorDetected
          ) {
            nextSubstate := MBInitSubstate.s2
          }
        }
        is(MBInitSubstate.s2) { // DONE
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRCLK_DONE_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRCLK_DONE_RESP

          requesterRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBInitState.sREPAIRVAL
            nextSubstate := MBInitSubstate.s0
          }
        }
      }
    }
    is(MBInitState.sREPAIRVAL) {
      // Data Lanes are on without a pattern, so they are held low
      io.mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.txClkEn := true.B

      // Spec doesn't define Track here, so it is driven low as in
      // REVERSALMB
      io.mbLaneCtrlIo.txTrackEn := true.B
      io.mbLaneCtrlIo.rxClkEn := true.B
      io.mbLaneCtrlIo.rxValidEn := true.B

      // High impedance outside VALTRAIN
      io.mbLaneCtrlIo.txValidEn := valTrainOut

      io.usingPatternWriter := true.B

      switch(substateReg) {
        is(MBInitSubstate.s0) { // INIT
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRVAL_INIT_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRVAL_INIT_RESP

          io.patternWriterIo.req.valid := sbMsgExchanger.io.exchDone && io.patternWriterIo.req.ready
          io.patternWriterIo.req.bits.patternType := PatternSelect.VALTRAIN

          when(io.patternWriterIo.resp.complete) {
            nextSubstate := MBInitSubstate.s1
          }
        }
        is(MBInitSubstate.s1) { // RESULT
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRVAL_RESULT_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRVAL_RESULT_RESP

          errorDetectedWire := sbMsgExchanger.reply.valid && !repairValSuccess

          when(
            sbMsgExchanger.reply.valid && repairValSuccess && !errorDetected
          ) {
            nextSubstate := MBInitSubstate.s2
          }
        }
        is(MBInitSubstate.s2) { // DONE
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRVAL_DONE_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRVAL_DONE_RESP

          requesterRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBInitState.sREVERSALMB
            nextSubstate := MBInitSubstate.s0
          }
        }
      }
    }
    is(MBInitState.sREVERSALMB) {
      io.mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.txClkEn := true.B
      io.mbLaneCtrlIo.txTrackEn := true.B
      io.mbLaneCtrlIo.txValidEn := true.B
      io.mbLaneCtrlIo.rxDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.rxClkEn := true.B
      io.mbLaneCtrlIo.rxValidEn := true.B

      io.usingPatternWriter := true.B

      switch(substateReg) {
        is(MBInitSubstate.s0) { // INIT
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REVERSALMB_INIT_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REVERSALMB_INIT_RESP

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBInitSubstate.s1
          }
        }
        is(MBInitSubstate.s1) { // CLEAR ERROR
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REVERSALMB_CLEAR_ERROR_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REVERSALMB_CLEAR_ERROR_RESP

          io.patternWriterIo.req.valid := sbMsgExchanger.io.exchDone && io.patternWriterIo.req.ready
          io.patternWriterIo.req.bits.patternType := PatternSelect.PERLANEID

          when(io.patternWriterIo.resp.complete) {
            nextSubstate := MBInitSubstate.s2
          }
        }
        is(MBInitSubstate.s2) { // RESULT
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REVERSALMB_RESULT_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REVERSALMB_RESULT_RESP

          // Reversal is tried only once, so a second failure ends the training
          errorDetectedWire := sbMsgExchanger.reply.valid &&
            !reversalMbSuccess &&
            applyReversalMbTxReg

          when(
            sbMsgExchanger.reply.valid && reversalMbSuccess && !errorDetected
          ) {
            nextSubstate := MBInitSubstate.s3
          }.elsewhen(
            sbMsgExchanger.reply.valid && !reversalMbSuccess &&
              !applyReversalMbTxReg && !errorDetected
          ) {
            nextSubstate := MBInitSubstate.s1
            applyReversalMbTxReg := true.B
          }
        }
        is(MBInitSubstate.s3) { // DONE
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REVERSALMB_DONE_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REVERSALMB_DONE_RESP

          requesterRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBInitState.sREPAIRMB
            nextSubstate := MBInitSubstate.s0
          }
        }
      }
    }
    is(MBInitState.sREPAIRMB) {
      io.mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.txClkEn := true.B
      io.mbLaneCtrlIo.txTrackEn := true.B
      io.mbLaneCtrlIo.txValidEn := true.B
      io.mbLaneCtrlIo.rxDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.rxClkEn := true.B
      io.mbLaneCtrlIo.rxValidEn := true.B

      switch(substateReg) {
        is(MBInitSubstate.s0) { // START
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRMB_START_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRMB_START_RESP

          when(sbMsgExchanger.io.exchDone) {
            awaitRemote := false.B
            nextSubstate := MBInitSubstate.s1
          }
        }
        is(MBInitSubstate.s1) { // TX INIT D2C POINT TEST
          io.txPtTestReqInterfaceIo.start := !awaitRemote || io.remoteTestsAgain

          when(awaitRemote && io.remoteEnded) {
            nextSubstate := MBInitSubstate.s3
          }.elsewhen(io.txPtTestReqInterfaceIo.done) {
            nextSubstate := MBInitSubstate.s2
          }
        }
        is(MBInitSubstate.s2) { // APPLY DEGRADE
          localFuncLanesWire := degradeTargetWire

          // `localFunctionalLanes` always has to show the current code
          when(widthChange) {
            io.localFunctionalLanes := localFuncLanesWire
          }

          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRMB_APPLY_DEGRADE_REQ,
            msgInfo = Cat(0.U(13.W), localFuncLanesWire)
          )

          // Request with 000b is still sent, but has no response
          val degradeNotPossible = degradeTargetWire === "b000".U
          when(!degradeNotPossible) {
            sbMsgExchanger.io.rxRefBitPattern.valid := true.B
            sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRMB_APPLY_DEGRADE_RESP
          }

          when(sbMsgExchanger.sent && degradeNotPossible) {
            errorDetectedWire := true.B
          }
          requesterRdy := sbMsgExchanger.io.exchDone & !errorDetected

          // Takes over the width once the remote has changed its own and sent
          // its request
          when(io.requesterRdy && io.responderRdy) {
            localTxFunctionalLanesReg := localFuncLanesWire
            val ownWidthChanged = widthChange || io.rxWidthChanged
            awaitRemote := !ownWidthChanged
            nextSubstate := Mux(
              !io.remoteEnded && (ownWidthChanged || io.remoteCodeChanged),
              MBInitSubstate.s1,
              MBInitSubstate.s3
            )
          }
        }
        is(MBInitSubstate.s3) { // END
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRMB_END_REQ
          )
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRMB_END_RESP
          requesterRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBInitState.sTOMBTRAIN
          }
        }
      }
    }
    is(MBInitState.sTOMBTRAIN) {
      // VALVREF also holds the Lanes low, so they stay driven in between
      io.mbLaneCtrlIo.txDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.txClkEn := true.B
      io.mbLaneCtrlIo.txTrackEn := true.B
      io.mbLaneCtrlIo.txValidEn := true.B
      io.mbLaneCtrlIo.rxDataEn.foreach(_ := true.B)
      io.mbLaneCtrlIo.rxClkEn := true.B
      io.mbLaneCtrlIo.rxValidEn := true.B
      io.done := true.B
    }
  }
}

/** Answers the remote's requests and checks its patterns. */
class MBInitResponder(afeParams: AfeParams, sbParams: SidebandParams)
    extends Module {
  val io = IO(new Bundle {
    val pauseAfterParam = Input(Bool())
    val pausedAtParam = Output(Bool())
    val pauseSidebandResume = Output(Bool())
    val start = Input(Bool())
    val requesterRdy = Input(Bool())
    val interpretBy8Lane = Input(Bool())
    val txWidthChanged = Input(Bool())
    val localTxFunctionalLanes = Input(UInt(3.W))
    val localTxCodeValid = Input(Bool())

    val rxClkSrcSettled = Input(Bool())
    val repairClkBypass = Input(Bool())

    val done = Output(Bool())
    val error = Output(Bool())
    val currentState = Output(MBInitState())
    val responderRdy = Output(Bool())
    val rxWidthChanged = Output(Bool())
    val requesterAtEnd = Input(Bool())
    val remoteCodeChanged = Output(Bool())
    val remoteTestsAgain = Output(Bool())
    val remoteEnded = Output(Bool())
    val rxCodeInUse = Output(UInt(3.W))
    val widthApply = Output(new MainbandWidthApply)
    val usingPatternReader = Output(Bool())

    val sbLaneIo = new SidebandLaneIO(sbParams)
    val patternReaderIo = Flipped(new PatternReaderClientIO(afeParams.mbLanes))
    val txPtTestRespInterfaceIo = new TxInitPtTestResponderInterfaceIO()
    val phyParams = new MbInitParamsIO
  })

  val sbMsgExchanger = Module(new SidebandMessageExchanger(sbParams))

  // s0 or s3 of REVERSALMB can already take the clear error req that s1 answers
  val gotLFSRClearReq = RegInit(false.B)

  // Reader's clock, rxDivClk, starts only with the remote's pattern, so
  // each init response only waits until the request to the reader is in the
  // crossing
  val readerArmed = RegInit(false.B)
  val reversalSecondPass = RegInit(false.B)

  val currentState = RegInit(MBInitState.sPARAM)
  val nextState = WireInit(currentState)
  currentState := nextState
  io.currentState := currentState

  val substateReg = RegInit(MBInitSubstate.s0)
  val nextSubstate = WireInit(substateReg)
  substateReg := nextSubstate

  when(currentState =/= nextState || substateReg =/= nextSubstate) {
    readerArmed := false.B
  }

  val responderRdyStatusReg = RegInit(false.B)
  val responderRdy = WireInit(false.B)
  when((currentState =/= nextState) || (substateReg =/= nextSubstate)) {
    responderRdyStatusReg := false.B
  }.elsewhen(responderRdy) {
    responderRdyStatusReg := true.B
  }
  io.responderRdy := responderRdyStatusReg || responderRdy

  val errorDetectedReg = RegInit(false.B)
  val errorDetectedWire = WireInit(false.B)
  val errorDetected = Wire(Bool())

  errorDetected := errorDetectedReg || errorDetectedWire
  when(errorDetectedWire) {
    errorDetectedReg := true.B
  }

  io.error := errorDetectedReg
  io.done := false.B

  SidebandMessageExchanger.tieOff(sbMsgExchanger)
  sbMsgExchanger.io.clear := (currentState =/= nextState) || (substateReg =/= nextSubstate)
  sbMsgExchanger.io.sbLaneIo.tx <> io.sbLaneIo.tx
  sbMsgExchanger.io.sbLaneIo.rx.valid := io.sbLaneIo.rx.valid
  sbMsgExchanger.io.sbLaneIo.rx.bits.data := io.sbLaneIo.rx.bits.data

  // s3 waits for one of two messages, so it drives rx.ready itself
  when(
    (currentState === MBInitState.sREVERSALMB) && (substateReg === MBInitSubstate.s3)
  ) {
    io.sbLaneIo.rx.ready := false.B
  }.otherwise {
    io.sbLaneIo.rx.ready := sbMsgExchanger.io.sbLaneIo.rx.ready
  }

  io.patternReaderIo.req.valid := false.B
  io.patternReaderIo.req.bits.patternType := PatternSelect.PERLANEID
  io.patternReaderIo.req.bits.comparisonMode := ComparisonMode.PERLANE
  io.patternReaderIo.req.bits.errorThreshold := 0.U

  // In MBINIT a Lane passes with 16 consecutive correct iterations
  io.patternReaderIo.req.bits.doConsecutiveCount := true.B

  // Every pattern of MBINIT is continuous, and 16 iterations in it are enough
  io.patternReaderIo.req.bits.burstMode := false.B
  io.patternReaderIo.req.bits.patternUi := 0.U
  io.patternReaderIo.req.bits.iterationCount := 0.U
  io.patternReaderIo.req.bits.idleUi := 0.U
  io.patternReaderIo.done := false.B
  io.patternReaderIo.resp.ready := false.B
  io.usingPatternReader := false.B

  io.txPtTestRespInterfaceIo.start := false.B
  io.txPtTestRespInterfaceIo.patternType := PatternSelect.PERLANEID
  io.txPtTestRespInterfaceIo.detectIterations := true.B

  io.phyParams.remotePhySettings.valid := false.B
  io.phyParams.remotePhySettings.bits.txAdjRuntime := sbMsgExchanger.reply
    .bits(79)
  io.phyParams.remotePhySettings.bits.sbFeatExt := sbMsgExchanger.reply.bits(
    78
  )
  io.phyParams.remotePhySettings.bits.ucieSx8 := sbMsgExchanger.reply.bits(77)
  io.phyParams.remotePhySettings.bits.moduleId := sbMsgExchanger.reply
    .bits(76, 75)
  io.phyParams.remotePhySettings.bits.clockPhase := sbMsgExchanger.reply.bits(
    74
  )
  io.phyParams.remotePhySettings.bits.clockMode := sbMsgExchanger.reply.bits(
    73
  )
  io.phyParams.remotePhySettings.bits.voltageSwing := sbMsgExchanger.reply
    .bits(72, 68)
  io.phyParams.remotePhySettings.bits.maxDataRate := sbMsgExchanger.reply
    .bits(67, 64)

  // MsgInfo[3] is RRDCK_L, which doesn't exist in a Standard Package, so it
  // passes. With the bypass, all other Lanes pass too.
  val mbRepairClkResult = Wire(UInt(16.W))
  mbRepairClkResult := Cat(
    0.U(12.W),
    1.U(1.W),
    io.repairClkBypass || io.patternReaderIo.resp.bits.perLaneStatusBits(2),
    io.repairClkBypass || io.patternReaderIo.resp.bits.perLaneStatusBits(1),
    io.repairClkBypass || io.patternReaderIo.resp.bits.perLaneStatusBits(0)
  )

  // MsgInfo[1] is RRDVLD_L, which passes for the same reason as RRDCK_L
  val mbRepairValResult = Wire(UInt(16.W))
  mbRepairValResult := Cat(
    0.U(14.W),
    1.U(1.W),
    io.patternReaderIo.resp.bits.perLaneStatusBits(0)
  )

  // Only RD_L[7:0] is used for UCIe-S x8
  val reversalLaneMask = Mux(
    io.interpretBy8Lane,
    "hFF".U(afeParams.mbLanes.W),
    Fill(afeParams.mbLanes, 1.U(1.W))
  )
  val mbReversalMbResult = Wire(UInt(64.W))
  mbReversalMbResult := Cat(
    0.U((64 - afeParams.mbLanes).W),
    io.patternReaderIo.resp.bits.perLaneStatusBits.asUInt & reversalLaneMask
  )

  val mbInitParamRespDataBits = Wire(UInt(64.W))

  // `localPhySettings` contains the values that MBInitSM negotiated for the
  // response
  mbInitParamRespDataBits := Cat(
    0.U(48.W), // Reserved
    io.phyParams.localPhySettings.bits.txAdjRuntime,
    io.phyParams.localPhySettings.bits.sbFeatExt,
    0.U(3.W),
    io.phyParams.localPhySettings.bits.clockPhase,
    io.phyParams.localPhySettings.bits.clockMode,
    0.U(5.W),
    io.phyParams.localPhySettings.bits.maxDataRate
  )

  // ===========================================================================
  // Width degrade
  // ===========================================================================
  // Width code that our Receiver uses
  val currRemoteTxFunctionalLanes = RegInit(
    "b011".U(3.W) // all Lanes functional
  )
  val newRemoteTxFunctionalLanes = RegInit("b011".U(3.W))
  val prevRemoteTxFunctionalLanes = RegInit("b011".U(3.W))
  val incRemoteFuncLanesWire = Wire(UInt(3.W))
  val widthChange = WireInit(false.B)

  incRemoteFuncLanesWire := PatternLaneMap.remoteCode(
    sbMsgExchanger.reply.bits(42, 40),
    io.interpretBy8Lane
  )

  // The only change of the width in MBINIT
  val widthApplyValid = WireInit(false.B)
  io.widthApply.valid := widthApplyValid
  io.widthApply.txCode := io.localTxFunctionalLanes
  val rxCode = PatternLaneMap.receiverLaneMap(
    newRemoteTxFunctionalLanes,
    io.localTxFunctionalLanes
  )
  io.widthApply.rxCode := rxCode

  widthChange := currRemoteTxFunctionalLanes =/= rxCode
  io.remoteCodeChanged :=
    prevRemoteTxFunctionalLanes =/= newRemoteTxFunctionalLanes

  // After a round the remote either tests again or ends REPAIRMB, even if our
  // own width still requires another test on this side
  val testedBefore = RegInit(false.B)
  val remoteTestsAgain = RegInit(false.B)
  val gotEndReq = RegInit(false.B)
  io.remoteTestsAgain := remoteTestsAgain
  io.remoteEnded := gotEndReq
  io.rxCodeInUse := currRemoteTxFunctionalLanes
  io.rxWidthChanged := widthChange

  // ===========================================================================
  // Pause
  // ===========================================================================
  // The same pause and resume as in the requester
  val paramExitReady = Wire(Bool())
  val paramPauseHeld = RegInit(false.B)
  paramExitReady := (io.requesterRdy && io.responderRdy) || paramPauseHeld
  when(currentState =/= nextState) {
    paramPauseHeld := false.B
  }.elsewhen(
    currentState === MBInitState.sPARAM && paramExitReady &&
      io.pauseAfterParam
  ) {
    paramPauseHeld := true.B
  }
  io.pausedAtParam := paramPauseHeld
  io.pauseSidebandResume := paramPauseHeld && io.sbLaneIo.rx.valid &&
    SBMsgCompare(io.sbLaneIo.rx.bits.data, SBM.MBINIT_CAL_DONE_REQ)

  // Message that ends the pause is also the request that CAL answers, so it
  // is taken here
  val gotCalDoneReq = RegInit(false.B)
  when(io.pauseSidebandResume) {
    io.sbLaneIo.rx.ready := true.B
    gotCalDoneReq := true.B
  }

  // ===========================================================================
  // State machine
  // ===========================================================================
  switch(currentState) {
    is(MBInitState.sPARAM) {
      when(io.start) {
        // Both sides start with all Lanes that PARAM negotiated
        currRemoteTxFunctionalLanes := "b011".U
        newRemoteTxFunctionalLanes := "b011".U
        prevRemoteTxFunctionalLanes := "b011".U
        errorDetectedReg := false.B
        gotLFSRClearReq := false.B

        sbMsgExchanger.io.rxRefBitPattern.valid := true.B
        sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_PARAM_CONFIGURATION_REQ

        io.phyParams.remotePhySettings.valid := sbMsgExchanger.reply.valid

        sbMsgExchanger.io.req.valid := io.phyParams.localPhySettings.valid
        sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
          SBM.MBINIT_PARAM_CONFIGURATION_RESP,
          data = mbInitParamRespDataBits
        )

        responderRdy := sbMsgExchanger.io.exchDone && io.phyParams.interoperableParamsFound

        when(paramExitReady && !io.pauseAfterParam) {
          nextState := MBInitState.sCAL
        }
      }
    }
    is(MBInitState.sCAL) {
      sbMsgExchanger.io.rxRefBitPattern.valid := !gotCalDoneReq
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_CAL_DONE_REQ

      val calDoneReqSeen = sbMsgExchanger.received || gotCalDoneReq
      sbMsgExchanger.io.req.valid := calDoneReqSeen
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(SBM.MBINIT_CAL_DONE_RESP)

      responderRdy := sbMsgExchanger.sent && calDoneReqSeen
      when(io.requesterRdy && io.responderRdy) {
        nextState := MBInitState.sREPAIRCLK
      }
    }
    is(MBInitState.sREPAIRCLK) {
      io.usingPatternReader := true.B
      switch(substateReg) {
        is(MBInitSubstate.s0) { // INIT
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRCLK_INIT_REQ

          // Reader starts only once the receiver samples the forwarded
          // clock as data. The response, and with it the remote's pattern,
          // waits for that.
          io.patternReaderIo.req.bits.patternType := PatternSelect.CLKREPAIR
          io.patternReaderIo.req.valid :=
            sbMsgExchanger.received && !readerArmed &&
              io.rxClkSrcSettled
          when(io.patternReaderIo.req.fire) {
            readerArmed := true.B
          }

          sbMsgExchanger.io.req.valid := readerArmed
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRCLK_INIT_RESP
          )

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBInitSubstate.s1
          }
        }
        is(MBInitSubstate.s1) { // RESULT
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRCLK_RESULT_REQ

          io.patternReaderIo.done := sbMsgExchanger.received

          // Last words may still be in the crossing, so the response waits
          // for the final result
          sbMsgExchanger.io.req.valid :=
            io.patternReaderIo.resp.valid && io.patternReaderIo.verdictFinal
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRCLK_RESULT_RESP,
            msgInfo = mbRepairClkResult
          )

          when(sbMsgExchanger.io.exchDone) {
            io.patternReaderIo.resp.ready := true.B
            nextSubstate := MBInitSubstate.s2
          }
        }
        is(MBInitSubstate.s2) { // DONE
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRCLK_DONE_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRCLK_DONE_RESP
          )

          responderRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBInitState.sREPAIRVAL
            nextSubstate := MBInitSubstate.s0
          }
        }
      }
    }
    is(MBInitState.sREPAIRVAL) {
      io.usingPatternReader := true.B
      switch(substateReg) {
        is(MBInitSubstate.s0) { // INIT
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRVAL_INIT_REQ

          // Only once the receiver uses the forwarded clock again after
          // REPAIRCLK
          io.patternReaderIo.req.bits.patternType := PatternSelect.VALTRAIN
          io.patternReaderIo.req.valid :=
            sbMsgExchanger.received && !readerArmed &&
              io.rxClkSrcSettled
          when(io.patternReaderIo.req.fire) {
            readerArmed := true.B
          }

          sbMsgExchanger.io.req.valid := readerArmed
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRVAL_INIT_RESP
          )

          when(sbMsgExchanger.io.exchDone) {
            nextSubstate := MBInitSubstate.s1
          }
        }
        is(MBInitSubstate.s1) { // RESULT
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRVAL_RESULT_REQ

          io.patternReaderIo.done := sbMsgExchanger.received

          sbMsgExchanger.io.req.valid :=
            io.patternReaderIo.resp.valid && io.patternReaderIo.verdictFinal
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRVAL_RESULT_RESP,
            msgInfo = mbRepairValResult
          )
          when(sbMsgExchanger.io.exchDone) {
            io.patternReaderIo.resp.ready := true.B
            nextSubstate := MBInitSubstate.s2
          }
        }
        is(MBInitSubstate.s2) { // DONE
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRVAL_DONE_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRVAL_DONE_RESP
          )

          responderRdy := sbMsgExchanger.io.exchDone
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBInitState.sREVERSALMB
            nextSubstate := MBInitSubstate.s0
          }
        }
      }
    }
    is(MBInitState.sREVERSALMB) {
      io.usingPatternReader := true.B
      switch(substateReg) {
        is(MBInitSubstate.s0) { // INIT
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REVERSALMB_INIT_REQ

          io.patternReaderIo.req.bits.patternType := PatternSelect.PERLANEID
          io.patternReaderIo.req.valid :=
            sbMsgExchanger.received && !readerArmed
          when(io.patternReaderIo.req.fire) {
            readerArmed := true.B
          }

          sbMsgExchanger.io.req.valid := readerArmed
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REVERSALMB_INIT_RESP
          )

          // Takes an early clear error req here, or the queue would drop it
          when(
            io.sbLaneIo.rx.valid && SBMsgCompare(
              io.sbLaneIo.rx.bits.data,
              SBM.MBINIT_REVERSALMB_CLEAR_ERROR_REQ
            )
          ) {
            io.sbLaneIo.rx.ready := true.B
            gotLFSRClearReq := true.B
          }

          when(sbMsgExchanger.io.exchDone) {
            reversalSecondPass := false.B
            nextSubstate := MBInitSubstate.s1
          }
        }
        is(MBInitSubstate.s1) { // CLEAR ERROR
          when(!gotLFSRClearReq) {
            sbMsgExchanger.io.rxRefBitPattern.valid := true.B
            sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REVERSALMB_CLEAR_ERROR_REQ
          }

          val clearReqSeen = sbMsgExchanger.received || gotLFSRClearReq

          // Reader starts first, as this response starts the remote's
          // second pass
          io.patternReaderIo.req.bits.patternType := PatternSelect.PERLANEID
          io.patternReaderIo.req.valid :=
            reversalSecondPass && clearReqSeen && !readerArmed
          when(io.patternReaderIo.req.fire) {
            readerArmed := true.B
          }

          sbMsgExchanger.io.req.valid :=
            clearReqSeen && (!reversalSecondPass || readerArmed)
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REVERSALMB_CLEAR_ERROR_RESP
          )

          // If s0 or s3 took the request, `received` stays low, so this ends
          // with `sent`
          when(sbMsgExchanger.sent) {
            gotLFSRClearReq := false.B
            nextSubstate := MBInitSubstate.s2
          }
        }
        is(MBInitSubstate.s2) { // RESULT
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REVERSALMB_RESULT_REQ

          io.patternReaderIo.done := sbMsgExchanger.received

          sbMsgExchanger.io.req.valid :=
            io.patternReaderIo.resp.valid && io.patternReaderIo.verdictFinal
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REVERSALMB_RESULT_RESP,
            data = mbReversalMbResult
          )

          when(sbMsgExchanger.io.exchDone) {
            io.patternReaderIo.resp.ready := true.B
            nextSubstate := MBInitSubstate.s3
          }
        }
        is(MBInitSubstate.s3) { // WAIT FOR CLEAR ERROR OR DONE
          when(io.sbLaneIo.rx.valid) {
            when(
              SBMsgCompare(
                io.sbLaneIo.rx.bits.data,
                SBM.MBINIT_REVERSALMB_CLEAR_ERROR_REQ
              )
            ) {
              io.sbLaneIo.rx.ready := true.B
              gotLFSRClearReq := true.B
              reversalSecondPass := true.B
              nextSubstate := MBInitSubstate.s1
            }.elsewhen(
              SBMsgCompare(
                io.sbLaneIo.rx.bits.data,
                SBM.MBINIT_REVERSALMB_DONE_REQ
              )
            ) {
              io.sbLaneIo.rx.ready := true.B
              nextSubstate := MBInitSubstate.s4
            }
          }
        }
        is(MBInitSubstate.s4) { // DONE
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REVERSALMB_DONE_RESP
          )

          // Waits for both ready signals, or the requester would lose the one
          // that it needs
          responderRdy := sbMsgExchanger.sent
          when(io.requesterRdy && io.responderRdy) {
            nextState := MBInitState.sREPAIRMB
            nextSubstate := MBInitSubstate.s0
          }
        }
      }
    }
    is(MBInitState.sREPAIRMB) {
      switch(substateReg) {
        is(MBInitSubstate.s0) {
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRMB_START_REQ

          sbMsgExchanger.io.req.valid := sbMsgExchanger.received
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRMB_START_RESP
          )

          when(sbMsgExchanger.io.exchDone) {
            testedBefore := false.B
            remoteTestsAgain := false.B
            gotEndReq := false.B
            nextSubstate := MBInitSubstate.s1
          }
        }
        is(MBInitSubstate.s1) { // TX INIT D2C POINT TEST
          io.txPtTestRespInterfaceIo.start := true.B

          // Remote either starts a round with its test or ends REPAIRMB, so
          // the first message decides. The responder of the test takes the
          // start req, so it is only observed here.
          when(
            !sbMsgExchanger.received && io.sbLaneIo.rx.valid &&
              SBMsgCompare(
                io.sbLaneIo.rx.bits.data,
                SBM.START_TX_INIT_D2C_POINT_TEST_REQ
              )
          ) {
            remoteTestsAgain := true.B
          }
          sbMsgExchanger.io.rxRefBitPattern.valid :=
            testedBefore && !remoteTestsAgain
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRMB_END_REQ

          when(sbMsgExchanger.received) {
            gotEndReq := true.B
            nextSubstate := MBInitSubstate.s3
          }.elsewhen(io.txPtTestRespInterfaceIo.done) {
            nextSubstate := MBInitSubstate.s2
          }
        }
        is(MBInitSubstate.s2) { // APPLY DEGRADE
          sbMsgExchanger.io.rxRefBitPattern.valid := true.B
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRMB_APPLY_DEGRADE_REQ

          when(sbMsgExchanger.reply.valid) {
            errorDetectedWire := !PatternLaneMap
              .isWidth(incRemoteFuncLanesWire, io.interpretBy8Lane)
            newRemoteTxFunctionalLanes := incRemoteFuncLanesWire
          }

          // Both widths are set before this response. The width of our
          // Transmitter is known only once our own point test is done.
          val applyWidth = sbMsgExchanger.received &&
            io.localTxCodeValid && !errorDetected
          widthApplyValid := applyWidth
          sbMsgExchanger.io.req.valid := applyWidth
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRMB_APPLY_DEGRADE_RESP
          )

          responderRdy := sbMsgExchanger.io.exchDone

          when(io.requesterRdy && io.responderRdy) {
            currRemoteTxFunctionalLanes := rxCode
            prevRemoteTxFunctionalLanes := newRemoteTxFunctionalLanes
            testedBefore := true.B
            remoteTestsAgain := false.B
            nextSubstate := Mux(
              widthChange || io.txWidthChanged || io.remoteCodeChanged,
              MBInitSubstate.s1,
              MBInitSubstate.s3
            )
          }
        }
        is(MBInitSubstate.s3) {
          sbMsgExchanger.io.rxRefBitPattern.valid := !gotEndReq
          sbMsgExchanger.io.rxRefBitPattern.bits := SBM.MBINIT_REPAIRMB_END_REQ

          val endReqSeen = sbMsgExchanger.received || gotEndReq
          sbMsgExchanger.io.req.valid := endReqSeen
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.MBINIT_REPAIRMB_END_RESP
          )
          responderRdy := sbMsgExchanger.sent && endReqSeen

          // Our own last test may still be running
          when(io.requesterAtEnd && io.requesterRdy && io.responderRdy) {
            nextState := MBInitState.sTOMBTRAIN
          }
        }
      }
    }
    is(MBInitState.sTOMBTRAIN) {
      io.done := true.B
    }
  }
}

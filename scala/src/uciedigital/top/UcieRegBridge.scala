package edu.berkeley.cs.uciedigital.top

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.AfeParams
import edu.berkeley.cs.uciedigital.d2dadapter.AdapterRegIO
import edu.berkeley.cs.uciedigital.fdi._
import edu.berkeley.cs.uciedigital.logphy._
import edu.berkeley.cs.uciedigital.rdi._
import edu.berkeley.cs.uciedigital.regs._

/** Chip's settings for the Link. */
class UcieRegBridgeCtrlIO(retryW: Int) extends Bundle {
  val linkReset = Input(Bool())
  val pwrGood = Input(Bool())
  val retryTrainingAmt = Input(UInt(retryW.W))

  // Skips the check of the clock Lanes in MBINIT.REPAIRCLK
  val repairClkBypass = Input(Bool())
}

/** Status that the chip reports. */
class UcieRegBridgeChipIO extends Bundle {
  val rxOverflow = Input(Bool())
}

/** Connects the registers to the three layers. States and errors set status
  * bits, and software's bits become requests.
  *
  *   - Start of the Link holds until the training that it began is over.
  *   - Timeouts, overflows, internal errors and a failed parameter exchange
  *     take the Link down whatever their masks say.
  *   - `rxOverflow` has to be a level, or it can be missed.
  *
  * It is reset with the controller, so requests that must survive are in the
  * registers.
  */
class UcieRegBridge(
    params: UcieRegParams,
    afeParams: AfeParams,
    retryW: Int
) extends Module {
  require(
    params.maxLinkWidth == afeParams.mbLanes,
    "Register and logical PHY training parameters must match"
  )

  val io = IO(new Bundle {
    val ctrl = new UcieRegBridgeCtrlIO(retryW)
    val chip = new UcieRegBridgeChipIO()
    val phyCtrl = Flipped(new LogicalPhyCtrlIO(retryW, afeParams))
    val phyStatus = Flipped(new LogicalPhyStatusIO())
    val protoCtrl = Flipped(new ProtocolLayerCtrlIO())
    val protoStatus = Flipped(new ProtocolLayerStatusIO())
    val adapter = Flipped(new AdapterRegIO(params.flits))
    val regs = Flipped(new UcieRegBlockIO(params))
  })

  val n = params.numModules
  val regsToPhy = io.regs.regsToPhy
  val regsToLink = io.regs.regsToLink
  val regsToAdapter = io.regs.regsToAdapter
  val phyToRegs = io.regs.phyToRegs
  val linkToRegs = io.regs.linkToRegs
  val adapterToRegs = io.regs.adapterToRegs

  io.regs.linkReset := io.ctrl.linkReset
  io.regs.controllerUp := RegNext(true.B, false.B)

  def rose(x: Bool): Bool = {
    val prev = RegInit(false.B)
    prev := x
    x && !prev
  }

  // ===========================================================================
  // Link state and status
  // ===========================================================================
  val ltState = io.phyStatus.ltState
  val linkUp = io.protoStatus.linkState === FDIState.active
  val phyTraining = (ltState === LTState.sSBINIT) ||
    (ltState === LTState.sMBINIT) ||
    (ltState === LTState.sMBTRAIN) ||
    (ltState === LTState.sLINKINIT) ||
    (ltState === LTState.sPHYRETRAIN)

  // Bit 0 shows what was negotiated, not what Link Control asks for
  val rawFormatEnabled = io.protoStatus.negotiatedProtocolValid &&
    (io.protoStatus.negotiatedFlitFormat === FDIFlitFormat.rawFormat)

  val widthEnabled = io.phyStatus.linkWidth.asUInt
  val speedEnabled = io.phyStatus.freqSel.asUInt

  val retrainInFlight = RegInit(false.B)
  when(ltState === LTState.sPHYRETRAIN) {
    retrainInFlight := true.B
  }.elsewhen(ltState === LTState.sACTIVE || ltState === LTState.sRESET) {
    retrainInFlight := false.B
  }
  val retrainDone = retrainInFlight && (ltState === LTState.sACTIVE)

  // Link Status bit 15 needs both FDI and RDI up
  val fdiState = io.protoStatus.linkState
  val fdiUp = linkUp || fdiState === FDIState.activePmNak ||
    fdiState === FDIState.retrain || fdiState === FDIState.l1 ||
    fdiState === FDIState.l2

  // Without L1 and L2, as RDI is never asked for them
  val rdiUp = io.adapter.rdiState === RDIState.active ||
    io.adapter.rdiState === RDIState.activePmNak ||
    io.adapter.rdiState === RDIState.retrain
  val linkStatusUp = fdiUp && rdiUp
  linkToRegs.linkStatusUp := linkStatusUp

  // Software waits for this to fall at the end of a Retrain, so it covers RDI
  // and FDI. The first training ends with bit 10 instead, as FDI may stay in
  // Reset after it.
  linkToRegs.linkTraining := phyTraining ||
    io.adapter.rdiState === RDIState.retrain || fdiState === FDIState.retrain
  linkToRegs.phyTraining := phyTraining
  linkToRegs.rawFormatEnabled := rawFormatEnabled

  // Standard Package has at most 16 Lanes
  linkToRegs.x32AdvPkgEnabled := false.B
  linkToRegs.linkWidthEnabled := widthEnabled
  linkToRegs.linkSpeedEnabled := speedEnabled
  linkToRegs.flitFormat := io.protoStatus.negotiatedFlitFormat.asUInt

  // Both Link Control bits clear when training ends, successful or not
  val trainingFailed = io.phyStatus.trainingTimedout ||
    io.phyStatus.fatalTrainingError ||
    (ltState === LTState.sTRAINERROR)

  // RDI is Active by then. FDI may follow much later or never.
  val phyTrainingComplete = ltState === LTState.sACTIVE

  // Start completes only with a training that it began. An earlier
  // TRAINERROR, a Link that is already up or a LinkError without a training
  // doesn't count.
  val startArmed = RegInit(false.B)
  val startDone = startArmed && regsToLink.startTrainingPending &&
    (phyTrainingComplete || trainingFailed)
  when(rose(ltState === LTState.sSBINIT)) {
    // Start from the last cycle of RESET shows here and also began this
    // training
    startArmed := regsToLink.startTrainingPending
  }.elsewhen(startDone || !regsToLink.startTrainingPending) {
    startArmed := false.B
  }
  linkToRegs.trainingDone := startDone
  linkToRegs.retrainDone := retrainDone || trainingFailed

  // ===========================================================================
  // Error escalation
  // ===========================================================================
  val adapterStatePrev = RegInit(FDIState.reset)
  adapterStatePrev := io.adapter.linkState
  val adapterRetrainEntry = (io.adapter.linkState === FDIState.retrain) &&
    (adapterStatePrev =/= FDIState.retrain)

  // Bit 2 covers every LinkError on RDI. A cause in the Adapter sets its own
  // bit earlier, so First Fatal still names it.
  val rdiStatePrev = RegInit(RDIState.reset)
  rdiStatePrev := io.adapter.rdiState
  val rdiLinkErrorEntry = (io.adapter.rdiState === RDIState.linkError) &&
    (rdiStatePrev =/= RDIState.linkError)
  val phyFatalErrorEntry = rose(io.adapter.phyFatalError)

  val uncorrSet = Wire(Vec(6, Bool()))
  val corrSet = Wire(Vec(5, Bool()))

  // Bit 0 covers every timeout of the Adapter, including register accesses
  uncorrSet(0) := io.adapter.remoteRegAccessTimeout ||
    io.adapter.adapterTimeout.valid

  // Only the sideband queues, as Header Log 2 has no other codes
  uncorrSet(1) := io.adapter.sideband.fdiRxQueuesFull ||
    io.adapter.sideband.rdiRxQueuesFull

  // Chip's queue has no code in Header Log 2, so its overflow is a data
  // path error. So is a bad flit without Retry.
  val lostFlit = io.adapter.flit.map(_.lostFlit).getOrElse(false.B)
  val retryBroken = io.adapter.flit.map(_.retryBroken).getOrElse(false.B)
  uncorrSet(2) := io.adapter.sideband.invalidRoute ||
    lostFlit || retryBroken ||
    io.chip.rxOverflow ||
    io.adapter.sideband.parityErrEvent ||
    rdiLinkErrorEntry ||
    phyFatalErrorEntry
  uncorrSet(3) := io.adapter.sideband.errMsgFatal

  // Like a non-fatal {ErrMsg}
  uncorrSet(4) := io.adapter.sideband.errMsgNonFatal ||
    io.adapter.phyNonFatalError
  uncorrSet(5) := io.adapter.invalidParamExchange

  // Always 0 in Raw Format, which has no CRC and no parity
  corrSet(0) := io.adapter.flit.map(_.crcError).getOrElse(false.B)
  corrSet(1) := adapterRetrainEntry

  // Protocol Layer logs its pl_error elsewhere
  corrSet(2) := io.adapter.phyCorrError ||
    io.adapter.flit.map(_.retryCorrected).getOrElse(false.B)
  corrSet(3) := io.adapter.sideband.errMsgCorrectable
  corrSet(4) :=
    io.adapter.flit.map(_.parityStatus.laneErrors.orR).getOrElse(false.B)

  adapterToRegs.uncorrErrSet := uncorrSet
  adapterToRegs.corrErrSet := corrSet

  adapterToRegs.headerLog1.valid := false.B
  adapterToRegs.headerLog1.bits := 0.U
  adapterToRegs.headerLog1Rearm := false.B

  // Register block keeps the first timeout, so the order matters only
  // within a cycle
  adapterToRegs.headerLog2.timeoutEnc := Mux(
    io.adapter.adapterTimeout.valid,
    io.adapter.adapterTimeout.bits.enc,
    Mux(io.adapter.remoteRegAccessTimeout, 7.U, 0.U)
  )

  // 011b is FDI and 100b RDI. The register block keeps the first overflow.
  adapterToRegs.headerLog2.rxOverflowEnc := Mux(
    io.adapter.sideband.rdiRxQueuesFull,
    "b100".U,
    Mux(io.adapter.sideband.fdiRxQueuesFull, "b011".U, 0.U)
  )
  adapterToRegs.headerLog2.lsmResponse :=
    Mux(
      io.adapter.adapterTimeout.valid,
      io.adapter.adapterTimeout.bits.lsmResponse,
      0.U
    )

  // Only LSM 0 exists with one stack
  adapterToRegs.headerLog2.lsmId := false.B
  adapterToRegs.headerLog2.paramExchSuccess := io.adapter.paramExchSuccess
  adapterToRegs.headerLog2.flitFormat :=
    io.protoStatus.negotiatedFlitFormat.asUInt
  adapterToRegs.advCapAdapter := io.adapter.sideband.advCapAdapter

  // FinCap.Adapter is never exchanged
  adapterToRegs.finCapAdapter.valid := false.B
  adapterToRegs.finCapAdapter.bits := 0.U

  val severity = regsToAdapter.uncorrSeverity
  val uncorrActive = uncorrSet.asUInt & (~regsToAdapter.uncorrMask).asUInt
  val corrActive = corrSet.asUInt & (~regsToAdapter.corrMask).asUInt

  // Link Status shows every logged error, as the masks only apply to FDI
  linkToRegs.corrErr := corrSet.asUInt.orR
  linkToRegs.uncorrFatal := (uncorrSet.asUInt & severity).orR
  linkToRegs.uncorrNonFatal := (uncorrSet.asUInt & (~severity).asUInt).orR
  io.adapter.rawFormatEnable := regsToLink.rawFormatEnable
  io.adapter.flit.zip(regsToLink.flitFormatEnable).foreach {
    case (adapter, enable) =>
      adapter.formatEnable := enable
      val retry = io.regs.vendorToPhy.flatMap(_.retry)
      adapter.retry.drainCycles :=
        retry.map(_.drainCycles).getOrElse(params.retryDrainCycles.U)
      adapter.retry.ignoreNs :=
        retry.map(_.ignoreNs).getOrElse(params.retryIgnoreNs.U)
      adapter.retry.fillNops.foreach(
        _ := retry.flatMap(_.fillNops).getOrElse(params.retryFillNops.U)
      )
      regsToAdapter.crcInjection.foreach(adapter.injection.regs := _)
      adapterToRegs.crcInjectionBusy.foreach(_ := adapter.injection.busy)
      regsToAdapter.linkParity.foreach(adapter.parity := _)
      adapterToRegs.linkParity.foreach(_ := adapter.parityStatus)
  }

  // Status is sticky but pl_cerror a pulse, so this takes the edge
  val corrActiveReg = RegNext(corrActive.orR, false.B)
  val corrActivePrevReg = RegNext(corrActiveReg, false.B)
  io.adapter.internalCorrError := corrActiveReg && !corrActivePrevReg
  io.adapter.internalFatalError := (uncorrActive & severity).orR
  io.adapter.internalNonFatalError := (uncorrActive & (~severity).asUInt).orR

  // Mask only stops the report to the Protocol Layer, not the end of the
  // Link
  io.adapter.linkDownError := uncorrSet(0) || uncorrSet(1) ||
    uncorrSet(2) || uncorrSet(5)

  io.adapter.remoteRegAccessThreshold := regsToAdapter.remoteRegAccessThreshold
  io.adapter.linkReset := io.ctrl.linkReset

  // ===========================================================================
  // PHY status and logs
  // ===========================================================================
  val negParam = io.phyStatus.negotiatedPhyParamSettings
  val phyStatusOut = phyToRegs.phyStatus

  // Whether this die terminates at the current rate. The table comes from the
  // vendor registers, or from the build without them.
  val builtTermAtRate = UcieRegParams
    .rxTermAtRateBits(params.phyCapability)
    .U(SpeedMode.all.length.W)
  def atOperatingRate(perRate: UInt): Bool =
    MuxLookup(io.phyStatus.freqSel, false.B)(
      SpeedMode.all.zipWithIndex.map { case (mode, i) => mode -> perRate(i) }
    )
  val terminatedAtOperatingRate = atOperatingRate(
    io.regs.vendorToPhy.map(_.rxTermAtRate).getOrElse(builtTermAtRate)
  )

  // PHY Control bit 3 can only turn termination off
  val rxTerminated =
    regsToPhy.phyControl.rxTerminationControl && terminatedAtOperatingRate
  phyStatusOut.rxTerminationStatus := rxTerminated
  io.phyCtrl.rxTermEnable := rxTerminated

  // Repeats PHY Control bit 4, as the analog part gives no status
  phyStatusOut.txEqStatus := regsToPhy.phyControl.txEqEnable
  phyStatusOut.clockModeStatus.valid := negParam.valid
  phyStatusOut.clockModeStatus.bits := negParam.bits.clockMode.asBool

  // Depends on the rate, so it can differ from what the remote advertised
  phyStatusOut.clockPhaseStatus.valid := negParam.valid
  phyStatusOut.clockPhaseStatus.bits := io.phyStatus.remoteClockPhase
  phyStatusOut.laneReversal := io.phyStatus.doLaneReversal

  // Only for rates above 32 GT/s, which aren't built
  phyStatusOut.iqCorrectionParam := 0.U
  phyStatusOut.eqPresetSetting := 0.U

  // Ends with the Link that negotiated it
  phyStatusOut.tarrStatus := negParam.valid &&
    negParam.bits.txAdjRuntime.asBool && ltState =/= LTState.sTRAINERROR

  val sb = io.phyStatus.sideband

  val curState = WireDefault(0.U(8.W))
  curState := io.phyStatus.currentState.asUInt

  // Events, as software may clear a bit while its cause is still present
  val fatalTrainingEvent = rose(io.phyStatus.fatalTrainingError)

  for (m <- 0 until n) {
    // Only Module 0 exists. The others read 0.
    val isM0 = (m == 0).B
    val elog = phyToRegs.errorLog(m)
    elog.state := Mux(isM0, curState, 0.U)
    elog.laneReversal := io.phyStatus.doLaneReversal
    elog.widthDegrade := io.phyStatus.widthDegraded
    elog.linkValid := isM0 && ltState =/= LTState.sRESET &&
      ltState =/= LTState.sTRAINERROR

    // LTSM retries after a timeout, so only one that ends in a fatal error
    // counts
    phyToRegs.errLog1Set(m)(0) :=
      fatalTrainingEvent && io.phyStatus.fatalIsTimeout && isM0

    // Only RDI's state handshake, as the spec excludes Link Training messages,
    // which include the recalibration
    phyToRegs.errLog1Set(m)(1) := sb.rdiTimeoutEvent && isM0

    phyToRegs.errLog1Set(m)(2) := io.phyStatus.remoteLinkErrorRequest && isM0

    // Internal errors without their own bit, such as a sideband packet that
    // breaks off
    phyToRegs.errLog1Set(m)(3) := isM0 && (sb.sbErrorEvent ||
      (fatalTrainingEvent && !io.phyStatus.fatalIsTimeout))

    // Receive map in bits 15:0. It can differ from the transmit map after a
    // width degrade.
    phyToRegs.currentLaneMap(m).valid := io.phyStatus.rxLaneMapCommit && isM0
    phyToRegs.currentLaneMap(m).bits := io.phyStatus.rxLaneMask
  }

  // Done once LINKSPEED or the Retrain that took it ends
  val retrainBegins = rose(ltState === LTState.sPHYRETRAIN)
  phyToRegs.linkTestTried := io.phyStatus.clearRuntimeLinkCtrlBusyBit
  phyToRegs.retrainBegins := retrainBegins
  phyToRegs.retrainOver := ltState === LTState.sACTIVE ||
    ltState === LTState.sTRAINERROR || ltState === LTState.sRESET

  // Bit 18 reports a width or speed that hardware changed in a Retrain, so this
  // compares with the last Active. The registers keep the result after the end
  // of the Link.
  val activeEntry = rose(io.adapter.rdiState === RDIState.active)
  val linkFalls = RegNext(linkStatusUp, false.B) && !linkStatusUp
  val activeWidth = RegEnable(widthEnabled, 0.U, activeEntry)
  val activeSpeed = RegEnable(speedEnabled, 0.U, activeEntry)

  // Next Active belongs to a new training
  val linkFell = RegInit(true.B)
  when(linkFalls) {
    linkFell := true.B
  }.elsewhen(activeEntry) {
    linkFell := false.B
  }

  // Width that software asked for or a return to the initial width doesn't
  // count. A Retrain only ever lowers the speed.
  val widthChosen = widthEnabled =/= activeWidth &&
    !io.phyStatus.widthIsAsked &&
    widthEnabled =/= io.phyStatus.initLinkWidth.asUInt
  val hwBwChanged = widthChosen || speedEnabled =/= activeSpeed
  linkToRegs.bwChanged :=
    activeEntry && linkStatusUp && !linkFell && hwBwChanged
  linkToRegs.bwChanging := !activeEntry && hwBwChanged

  // ===========================================================================
  // Control outputs to the datapath
  // ===========================================================================
  val tsOverride =
    io.regs.vendorToPhy.map(_.tsOverrideEnable).getOrElse(false.B)

  val ts1 = regsToPhy.ts1(0)
  val ts2 = regsToPhy.ts2(0)
  val ts3 = regsToPhy.ts3(0)
  val ts4 = regsToPhy.ts4(0)

  val ltp = io.phyCtrl.linkTrainingParameters
  ltp.dataPattern := ts1(2, 0)
  ltp.validPattern := ts1(5, 3)
  ltp.clockPhase := ts1(9, 6)
  ltp.patternMode := ts1(10)
  ltp.burstCount := ts1(26, 11)
  ltp.idleCount := ts2(15, 0)
  ltp.iterationCount := ts2(31, 16)

  // [15:4] is the threshold per Lane, [31:16] the aggregate one. The mode is
  // fixed to per Lane.
  ltp.maxErrorThreshold := ts4(15, 4)

  ltp.comparisonMode := 0.U

  io.phyCtrl.linkOpParamOverride := tsOverride

  // Without vendor registers the remote counts as built like this die
  io.phyCtrl.remoteRxTerminated := atOperatingRate(
    io.regs.vendorToPhy.map(_.remoteRxTermAtRate).getOrElse(builtTermAtRate)
  ) && io.regs.vendorToPhy.map(_.remoteRxTerminated).getOrElse(true.B)
  io.phyCtrl.remoteRxPostambleWords :=
    io.regs.vendorToPhy.map(_.remoteRxPostambleWords).getOrElse(0.U)
  io.phyCtrl.txClkParkLow :=
    io.regs.vendorToPhy.map(_.txClkParkLow).getOrElse(false.B)
  io.phyCtrl.txWordsInPhy :=
    io.regs.vendorToPhy.map(_.txWordsInPhy).getOrElse(params.txWordsInPhy.U)
  io.phyCtrl.rxWordsInPhy :=
    io.regs.vendorToPhy.map(_.rxWordsInPhy).getOrElse(params.rxWordsInPhy.U)
  io.phyCtrl.maxErrorThresholdPerLane := ts4(15, 4)

  // Module 0 only. Standard Package has no Lane repair, so its mask isn't
  // connected.
  io.phyCtrl.rxCompareLaneMask := ts3(
    io.phyCtrl.rxCompareLaneMask.getWidth - 1,
    0
  )

  io.phyCtrl.pwrGood := io.ctrl.pwrGood
  io.phyCtrl.retryTrainingAmt := io.ctrl.retryTrainingAmt
  io.phyCtrl.repairClkBypass := io.ctrl.repairClkBypass
  io.phyCtrl.remoteLinkErrorLogged := regsToPhy.remoteLinkErrorLogged

  io.phyCtrl.txEqEnable := regsToPhy.phyControl.txEqEnable

  // Only x8 narrows the Link, to the lower eight Lanes, as the field has no
  // code for x4
  val targetWidthIsX8 = regsToLink.targetWidth === 1.U

  // Spec names the lower half only as an example. The module keeps 16
  // Lanes.
  io.phyCtrl.targetWidthCode := Mux(
    targetWidthIsX8 && (afeParams.mbLanes > 8).B,
    "b001".U(3.W),
    "b011".U(3.W)
  )

  io.phyCtrl.phyInitControl := regsToPhy.phyInitControl
  io.phyCtrl.resumeTrainingPending := regsToPhy.resumeTrainingPending
  phyToRegs.trainingPaused := io.phyCtrl.trainingPaused
  phyToRegs.resumeTrainingDone := io.phyCtrl.resumeTrainingDone

  // Only marks the register as valid. Link Control bit 11 starts the Retrain.
  io.phyCtrl.runtimeLinkCtrlBusyBit := regsToPhy.linkTestBusy

  // LINKSPEED compares this with its value at the entry to PHYRETRAIN. Without
  // Busy, which would then never clear, and without Start.
  val rltControlValue = Cat(
    regsToPhy.injectStuckAt,
    regsToPhy.applyLaneRepair.asUInt,
    regsToPhy.laneRepairId.asUInt
  )
  val rltControlAtRetrainEntry = RegInit(0.U(rltControlValue.getWidth.W))
  when(retrainBegins) {
    rltControlAtRetrainEntry := RegNext(rltControlValue)
  }
  io.phyCtrl.changeInRuntimeLinkCtrlRegsDetected :=
    rltControlAtRetrainEntry =/= rltControlValue
  io.phyCtrl.runtimeRequestForRepair :=
    regsToPhy.applyLaneRepair.reduce(_ || _)

  // Module 0 only
  io.phyCtrl.runtimeLaneRepairId := regsToPhy.laneRepairId(0)
  io.phyCtrl.injectStuckAt := regsToPhy.injectStuckAt

  // Without vendor registers the hardware tuner is selected, as software can't
  // run jobs
  io.regs.vendorToPhy match {
    case Some(v) => io.phyCtrl.trainerCtrl := v.trainer
    case None    => VendorTrainerCtrl.tieOff(io.phyCtrl.trainerCtrl)
  }

  io.regs.vendorToPhy match {
    case Some(v) => io.phyCtrl.rxRecalCtrl := v.rxRecal
    case None    => RxRecalCtrl.tieOff(io.phyCtrl.rxRecalCtrl)
  }

  io.regs.vendorToPhy match {
    case Some(v) =>
      io.phyCtrl.timers := v.timers
      io.adapter.timeoutCycles := v.adapterTimeout
    case None =>
      io.adapter.timeoutCycles := params.adapterTimeoutCycles.U
      io.phyCtrl.timers.handshakeTimeout := params.handshakeTimeoutCycles.U
      io.phyCtrl.timers.resetMin := params.resetMinCycles.U
      io.phyCtrl.timers.linkErrorMin := params.linkErrorMinCycles.U
  }

  val lp = io.phyCtrl.localPhyParamSettings
  lp.valid := true.B

  // Software can set the voltage swing of its part
  lp.bits.voltageSwing := regsToPhy.txVswingCode
  lp.bits.maxDataRate := regsToLink.targetSpeed
  lp.bits.clockMode := regsToPhy.phyControl.rxClockModeSelect

  // Only 24 and 32 GT/s have a quarter-rate clock
  lp.bits.clockPhase := regsToPhy.phyControl.rxClockPhaseSelect &&
    regsToLink.targetSpeed >= UcieRegParams.speedEncoding(24).U

  // SPMW is bit 22 as in the register chapter. MBINIT.PARAM calls it bit 20.
  lp.bits.ucieSx8 := regsToLink.spmw || regsToPhy.phyControl.forceX8Width
  lp.bits.sbFeatExt := 0.U

  // Already masked with the TARR capability
  lp.bits.txAdjRuntime := regsToPhy.phyControl.tarrEnable
  lp.bits.moduleId := 0.U

  // Start waits while one of these is set
  val vendorD2d = io.regs.vendorToD2d
  val protoLinkReset = vendorD2d.map(_.protoLinkReset).getOrElse(false.B)
  val protoDisable = vendorD2d.map(_.protoDisable).getOrElse(false.B)
  val protoLinkError = vendorD2d.map(_.protoLinkError).getOrElse(false.B)
  val protoDownHeld = protoLinkReset || protoDisable || protoLinkError
  io.protoCtrl.requestActive :=
    regsToLink.startTrainingPending && !protoDownHeld
  io.phyCtrl.swStartLinkTraining :=
    regsToLink.startTrainingPending && !protoDownHeld
  io.protoCtrl.requestRetrain := regsToLink.retrainPending
  io.adapter.swRetrain := regsToLink.retrainPending
  io.protoCtrl.requestLinkReset := protoLinkReset
  io.protoCtrl.requestDisable := protoDisable
  io.protoCtrl.requestLinkError := protoLinkError

  // Enables the Protocol Layer's reports. The FDI pins follow the Adapter's
  // status, masks and severity.
  io.protoCtrl.corrProtoReport := regsToLink.corrProtoReport
  io.protoCtrl.nonFatalProtoReport := regsToLink.nonFatalProtoReport
  io.protoCtrl.fatalProtoReport := regsToLink.fatalProtoReport

  io.regs.phyToVendor.foreach { v =>
    v.trainer := io.phyCtrl.trainerStatus
    v.rxRecal := io.phyCtrl.rxRecalStatus
    v.sidebandFaults.routeFromAdapter := sb.sbInvalidRouteUpperSeen
    v.sidebandFaults.routeFromPhy := sb.sbInvalidRouteCurrSeen
    v.sidebandFaults.routeFromRemote := sb.sbInvalidRouteLowerSeen
    v.sidebandFaults.unhandledMessage := sb.sbUnhandledCurrentLayerMsgSeen
    v.sidebandFaults.rxQueueFull := sb.sbRxPriorityQueuesFullSeen
    v.sidebandFaults.parity := sb.sbParityErrSeen
    v.sidebandFaults.packetLost := sb.sbPacketLostSeen
  }

  // Spec leaves this log to the Protocol Layer, so it is in the vendor
  // registers
  io.regs.d2dToVendor.foreach { vendor =>
    vendor.plErrorReceived := io.protoStatus.errUncorrectable
    val parity = io.adapter.flit.map(_.parityStatus)
    vendor.parityTxRuns.zip(parity).foreach { case (v, p) => v := p.txRuns }
    vendor.parityRxRuns.zip(parity).foreach { case (v, p) => v := p.rxRuns }
  }

  io.adapter.mailboxSideband.req.valid := io.regs.mailboxSideband.req.valid
  io.adapter.mailboxSideband.req.bits := io.regs.mailboxSideband.req.bits
  io.regs.mailboxSideband.req.ready := io.adapter.mailboxSideband.req.ready
  io.regs.mailboxSideband.resp.valid := io.adapter.mailboxSideband.resp.valid
  io.regs.mailboxSideband.resp.bits := io.adapter.mailboxSideband.resp.bits
  io.adapter.mailboxSideband.resp.ready := io.regs.mailboxSideband.resp.ready

  io.regs.sidebandRegTarget.req.valid := io.adapter.sidebandRegTarget.req.valid
  io.regs.sidebandRegTarget.req.bits := io.adapter.sidebandRegTarget.req.bits
  io.adapter.sidebandRegTarget.req.ready := io.regs.sidebandRegTarget.req.ready
  io.adapter.sidebandRegTarget.resp.valid := io.regs.sidebandRegTarget.resp.valid
  io.adapter.sidebandRegTarget.resp.bits := io.regs.sidebandRegTarget.resp.bits
  io.regs.sidebandRegTarget.resp.ready := io.adapter.sidebandRegTarget.resp.ready
}

/** Connects a register block of the chip to the bridge. */
object UcieRegBridge {
  def attach(block: UcieRegBlockIO, bridge: UcieRegBlockIO): Unit = {
    block.linkReset := bridge.linkReset
    block.controllerUp := bridge.controllerUp
    block.adapterToRegs := bridge.adapterToRegs
    block.phyToRegs := bridge.phyToRegs
    block.linkToRegs := bridge.linkToRegs
    bridge.regsToAdapter := block.regsToAdapter
    bridge.regsToPhy := block.regsToPhy
    bridge.regsToLink := block.regsToLink

    bridge.mailboxSideband.req.valid := block.mailboxSideband.req.valid
    bridge.mailboxSideband.req.bits := block.mailboxSideband.req.bits
    block.mailboxSideband.req.ready := bridge.mailboxSideband.req.ready
    block.mailboxSideband.resp.valid := bridge.mailboxSideband.resp.valid
    block.mailboxSideband.resp.bits := bridge.mailboxSideband.resp.bits
    bridge.mailboxSideband.resp.ready := block.mailboxSideband.resp.ready

    block.sidebandRegTarget.req.valid := bridge.sidebandRegTarget.req.valid
    block.sidebandRegTarget.req.bits := bridge.sidebandRegTarget.req.bits
    bridge.sidebandRegTarget.req.ready := block.sidebandRegTarget.req.ready
    bridge.sidebandRegTarget.resp.valid := block.sidebandRegTarget.resp.valid
    bridge.sidebandRegTarget.resp.bits := block.sidebandRegTarget.resp.bits
    block.sidebandRegTarget.resp.ready := bridge.sidebandRegTarget.resp.ready

    block.vendorToPhy.zip(bridge.vendorToPhy).foreach { case (b, br) =>
      br := b
    }
    block.phyToVendor.zip(bridge.phyToVendor).foreach { case (b, br) =>
      b := br
    }
    block.vendorToD2d.zip(bridge.vendorToD2d).foreach { case (b, br) =>
      br := b
    }
    block.d2dToVendor.zip(bridge.d2dToVendor).foreach { case (b, br) =>
      b := br
    }
  }
}

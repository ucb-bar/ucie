package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.layer.block
import chisel3.layers.Verification
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.{
  FdiParams,
  RdiParams,
  SidebandParams,
  SidebandPriorityQueueDepths,
  UcieTiming
}
import edu.berkeley.cs.uciedigital.fdi._
import edu.berkeley.cs.uciedigital.rdi._
import edu.berkeley.cs.uciedigital.regs.UciePackageType
import edu.berkeley.cs.uciedigital.utils._

/** Connects FDI to RDI for the Streaming protocol, in Raw Format or, as a build
  * setting, in the flit formats of docs/flit_formats.md.
  *
  *   - FDI becomes Active after the parameter exchange and the Active Entry
  *     handshake, and follows RDI down. A handshake or a stall of FDI that
  *     exceeds the timeout register ends in LinkError. L1 and L2 are refused.
  *   - No word is stored here, so RDI's stall is acknowledged only once the
  *     Protocol Layer has stopped. Words offered after RDI went down are
  *     dropped.
  *   - Transmit words run on txDivClk, received words on rxDivClk and
  *     everything else on the control clock. A stall can't end without
  *     txDivClk, but rxDivClk may stop.
  *
  * With separate clocks the PHY has to raise pl_trdy without waiting for
  * lp_irdy after a stall that ends in Active, or FDI stays stalled. If RDI
  * leaves Active instead, pl_trdy has to stay low from the end of the stall, or
  * words are lost.
  */
class D2DAdapter(
    val fdiParams: FdiParams,
    val rdiParams: RdiParams,
    val sbParams: SidebandParams,
    val queueDepths: SidebandPriorityQueueDepths,
    val regLocators: Seq[(BigInt, BigInt)],
    val separateDivClocks: Boolean,

    // UI per Lane in one RDI word, which gives the slowest divided clock
    val mbSerializerRatio: Int,
    val flits: FlitParams,

    // Decides at which rates the flit formats need Retry
    val packageType: UciePackageType.Value
) extends Module {
  val io = IO(new D2DAdapterIO(fdiParams, rdiParams, flits))
  val bypass = !separateDivClocks

  require(fdiParams.nBytes == rdiParams.nBytes)
  require(fdiParams.ncWidth == rdiParams.ncWidth)
  flits.validateFor(fdiParams.nBytes)
  require(fdiParams.flits == flits.built, "FDI needs the pins of the formats")

  val linkManager =
    Module(new AdapterLSM(fdiParams, rdiParams, sbParams, flits))
  val fdiStallRequester = Module(new StallRequester)
  val rdiStallResponder = Module(new RdiStallResponder())
  val fdiClockRequester = Module(new ReqAckRequester())
  val fdiWakeResponder = Module(new ReqAckResponder())
  val rdiClockResponder = Module(new ReqAckResponder())
  val rdiWakeRequester = Module(new ReqAckRequester())

  val d2dSideband = Module(
    new D2DSidebandModule(fdiParams, sbParams, queueDepths, regLocators)
  )
  val d2dMainband = Module(
    new D2DMainbandModule(
      fdiParams,
      rdiParams,
      separateDivClocks,
      mbSerializerRatio,
      flits
    )
  )

  val retry =
    if (flits.built)
      Some(
        Module(
          new RetryControl(fdiParams.nBytes, mbSerializerRatio, flits.has68B)
        )
      )
    else None
  val retryAckTimeout = retry.map(_.io.ackTimeout).getOrElse(false.B)

  // ===========================================================================
  // FDI status and errors
  // ===========================================================================
  val fdiPlStateSts = linkManager.io.fdi_pl_state_sts
  val fdiPlStatePrev = RegNext(fdiPlStateSts, FDIState.reset)
  val fdiLinkErrorToReset =
    fdiPlStatePrev === FDIState.linkError &&
      fdiPlStateSts === FDIState.reset

  // High until FDI goes from LinkError to Reset. An error in the last clock of
  // LinkError comes too late to hold FDI there, and takes the Link down again.
  // The flop breaks a long path.
  val trainErrorReg = RegInit(false.B)
  val fatalErrorPrev = RegNext(io.regs.internalFatalError, false.B)
  when(io.regs.internalFatalError) {
    trainErrorReg := true.B
  }.elsewhen(fdiLinkErrorToReset && !fatalErrorPrev) {
    trainErrorReg := false.B
  }

  io.fdi.txLclk := io.rdi.txLclk
  io.fdi.rxLclk := io.rdi.rxLclk

  // Valid only in Active and Retrain. FDI can follow RDI out of these some
  // clocks later, so it keeps the last values.
  val rdiRuns = io.rdi.plStateSts === RDIState.active ||
    io.rdi.plStateSts === RDIState.retrain
  io.fdi.plSpeedmode := Mux(
    rdiRuns,
    io.rdi.plSpeedmode,
    RegEnable(io.rdi.plSpeedmode, 0.U, rdiRuns)
  )
  io.fdi.plLnkCfg := Mux(
    rdiRuns,
    io.rdi.plLnkCfg,
    RegEnable(io.rdi.plLnkCfg, LinkWidth.x4, rdiRuns)
  )

  // May change only while FDI is in Reset. RDI can be in Reset with a new value
  // while FDI is still in LinkReset or Disabled.
  val fdiInReset = fdiPlStateSts === FDIState.reset
  io.fdi.plMaxSpeedmode := Mux(
    fdiInReset,
    io.rdi.plMaxSpeedmode,
    RegEnable(io.rdi.plMaxSpeedmode, false.B, fdiInReset)
  )

  io.fdi.plStateSts := fdiPlStateSts
  io.fdi.plStream := StreamId.stack0Streaming
  io.fdi.plInbandPres := linkManager.io.fdi_pl_inband_pres
  io.fdi.plTrainError := trainErrorReg && !fdiLinkErrorToReset

  // Protocol Layer's clock may be off after a reset, so an error waits for
  // the first clock handshake. pl_clk_req stays high from then on.
  val plClockRuns = RegNext(io.fdi.plClkReq && io.fdi.lpClkAck, false.B)
  def oncePlClockRuns(error: Bool): Bool = {
    val waiting = RegInit(false.B)
    waiting := (error || waiting) && !plClockRuns
    (error || waiting) && plClockRuns
  }

  // Internal errors of the Adapter, or RDI's pl_nferror. The register enable
  // bits only apply to the Protocol Layer's own reports.
  io.fdi.plNfError :=
    oncePlClockRuns(io.rdi.plNfError || io.regs.internalNonFatalError)

  // In Raw Format RDI's pl_cerror is only logged, and the log reports it
  // through `internalCorrError`
  io.fdi.plCError := oncePlClockRuns(io.regs.internalCorrError)

  // High while RDI trains or the LSM isn't up. Active.PMNAK, L1 and L2 count as
  // up. From a flop, as the pin must not glitch.
  val lsmNotUp = linkManager.io.link_state === FDIState.reset ||
    linkManager.io.link_state === FDIState.retrain ||
    linkManager.io.link_state === FDIState.linkReset ||
    linkManager.io.link_state === FDIState.disabled ||
    linkManager.io.link_state === FDIState.linkError
  io.fdi.plPhyInRecenter :=
    RegNext(io.rdi.plPhyInRecenter || lsmNotUp, false.B)

  // L1 and L2 are refused
  io.fdi.plPhyInL1 := false.B
  io.fdi.plPhyInL2 := false.B

  // Falls only with LinkError or Reset, not with pl_inband_pres
  val protocolVldReg = RegInit(false.B)
  val enteredReset = fdiPlStateSts === FDIState.reset &&
    fdiPlStatePrev =/= FDIState.reset
  val enteredLinkError = fdiPlStateSts === FDIState.linkError &&
    fdiPlStatePrev =/= FDIState.linkError
  when(enteredReset || enteredLinkError) {
    protocolVldReg := false.B
  }.elsewhen(linkManager.io.fdi_pl_inband_pres) {
    protocolVldReg := true.B
  }
  io.fdi.plProtocolVld := protocolVldReg

  // 0 until pl_protocol_vld is high, as both have no meaning before
  io.fdi.plProtocol := Mux(
    protocolVldReg,
    FDIProtocol.streamingNoManagementTransport,
    0.U.asTypeOf(FDIProtocol())
  )
  io.fdi.plProtocolFlitFmt := Mux(
    protocolVldReg,
    linkManager.io.flit
      .map { f =>
        FDIFlitFormat.safe(0.U(1.W) ## f.format.number)._1
      }
      .getOrElse(FDIFlitFormat.rawFormat),
    FDIFlitFormat.reserved
  )
  io.fdi.plRxActiveReq := linkManager.io.fdi_pl_rx_active_req

  // Adapter doesn't gate its clocks, so its requests stay high and the
  // other side's are acknowledged at once
  fdiClockRequester.io.ctrl.startHandshake := true.B
  fdiClockRequester.io.ctrl.releaseReq := false.B
  fdiClockRequester.io.ack := io.fdi.lpClkAck
  io.fdi.plClkReq := fdiClockRequester.io.req

  fdiWakeResponder.io.ctrl.clocksUngatedAndStable := true.B
  fdiWakeResponder.io.req := io.fdi.lpWakeReq
  io.fdi.plWakeAck := fdiWakeResponder.io.ack

  rdiClockResponder.io.ctrl.clocksUngatedAndStable := true.B
  rdiClockResponder.io.req := io.rdi.plClkReq
  io.rdi.lpClkAck := rdiClockResponder.io.ack

  rdiWakeRequester.io.ctrl.startHandshake := true.B
  rdiWakeRequester.io.ctrl.releaseReq := false.B
  rdiWakeRequester.io.ack := io.rdi.plWakeAck
  io.rdi.lpWakeReq := rdiWakeRequester.io.req

  // ===========================================================================
  // Link state machine
  // ===========================================================================
  // These take the Link down whatever the mask says. The flop breaks a long
  // path.
  val flitHaltTimedOut = if (flits.built) Some(Wire(Bool())) else None
  val internalLinkErrorRequest = RegNext(
    d2dSideband.io.linkErrorRequest ||
      d2dSideband.io.regs.parityErrEvent ||
      d2dSideband.io.regs.invalidRoute ||
      d2dSideband.io.regs.fdiRxQueuesFull ||
      d2dSideband.io.regs.rdiRxQueuesFull ||
      fdiStallRequester.io.ctrl.timedOut ||
      flitHaltTimedOut.getOrElse(false.B) ||
      linkManager.io.timeout.valid || retryAckTimeout ||
      linkManager.io.invalid_param_exchange ||
      io.regs.internalFatalError ||
      io.regs.linkDownError,
    false.B
  )
  linkManager.io.fdi_lp_state_req := io.fdi.lpStateReq
  linkManager.io.fdi_lp_linkerror := io.fdi.lpLinkError
  linkManager.io.internal_linkerror := internalLinkErrorRequest
  linkManager.io.fdi_lp_rx_active_sts := io.fdi.lpRxActiveSts
  linkManager.io.fdi_clocks_on := fdiClockRequester.io.req && io.fdi.lpClkAck
  linkManager.io.sw_retrain :=
    retry.map(_.io.retrain).foldLeft(io.regs.swRetrain)(_ || _)
  linkManager.io.timeoutCycles := io.regs.timeoutCycles

  io.rdi.lpLinkError := linkManager.io.rdi_lp_linkerror
  io.rdi.lpStateReq := linkManager.io.rdi_lp_state_req
  linkManager.io.rdi_pl_state_sts := io.rdi.plStateSts
  linkManager.io.rdi_pl_inband_pres := io.rdi.plInbandPres
  linkManager.io.rdi_pl_phyinrecenter := io.rdi.plPhyInRecenter

  // Raw Format resets to 0 on a Root Port, so software sets it before training.
  // The other bits are fixed.
  def advCapBase = Cat(
    0.U(56.W),
    true.B, // bit 7 Stack0_Enable
    0.U(2.W),
    true.B, // bit 4 Streaming
    0.U(3.W),
    io.regs.rawFormatEnable // bit 0 Raw Format
  )

  // Build with flit formats always advertises Retry
  val advCapFormats = io.regs.flit.toSeq.flatMap { flit =>
    for ((format, i) <- FlitFormatNumber.all.zipWithIndex if flits.has(format))
      yield Mux(
        flit.formatEnable(i),
        (BigInt(1) << AdvCapBit.format(format)).U(64.W),
        0.U
      )
  }
  val advCapRetry =
    if (flits.built) Seq((BigInt(1) << AdvCapBit.retry).U(64.W)) else Nil
  linkManager.io.adv_cap_payload :=
    (advCapFormats ++ advCapRetry).foldLeft(advCapBase)(_ | _)

  io.regs.linkState := linkManager.io.link_state
  io.regs.paramExchSuccess := linkManager.io.param_exch_success
  io.regs.invalidParamExchange := linkManager.io.invalid_param_exchange
  io.regs.adapterTimeout := linkManager.io.timeout
  when(retryAckTimeout && !linkManager.io.timeout.valid) {
    io.regs.adapterTimeout.valid := true.B
    io.regs.adapterTimeout.bits.enc := "b0100".U
    io.regs.adapterTimeout.bits.lsmResponse := 0.U
  }
  io.regs.sideband <> d2dSideband.io.regs

  // Log shows the sent {AdvCap.Adapter}, so this overrides the bulk
  // connection
  io.regs.sideband.advCapAdapter := linkManager.io.adv_cap_sent
  io.regs.remoteRegAccessTimeout := d2dSideband.io.remoteRegAccessTimeout

  io.regs.rdiState := io.rdi.plStateSts
  io.regs.phyFatalError := io.rdi.plTrainError
  io.regs.phyCorrError := io.rdi.plCError && !RegNext(io.rdi.plCError, false.B)
  io.regs.phyNonFatalError :=
    io.rdi.plNfError && !RegNext(io.rdi.plNfError, false.B)

  d2dSideband.io.mailbox <> io.regs.mailboxSideband
  d2dSideband.io.regTarget <> io.regs.sidebandRegTarget
  d2dSideband.io.timeoutCycles := io.regs.timeoutCycles
  d2dSideband.io.remoteRegAccessThreshold := io.regs.remoteRegAccessThreshold
  d2dSideband.io.linkReset := io.regs.linkReset

  // Uses RDI's state, so that the mailbox works before the LSM is up
  d2dSideband.io.linkErrorOut := linkManager.io.rdi_lp_linkerror
  d2dSideband.io.rdiState := io.rdi.plStateSts
  d2dSideband.io.rdiInbandPres := io.rdi.plInbandPres
  d2dSideband.io.rdiPhyInRecenter := io.rdi.plPhyInRecenter

  d2dSideband.io.sb.sntValid := linkManager.io.sb_snd.valid
  d2dSideband.io.sb.sntBits := linkManager.io.sb_snd.bits
  linkManager.io.sb_rcv.valid := d2dSideband.io.sb.rcvValid
  linkManager.io.sb_rcv.bits := d2dSideband.io.sb.rcvBits
  linkManager.io.sb_rdy := d2dSideband.io.sb.rdy
  linkManager.io.sb_left := d2dSideband.io.sb.left
  linkManager.io.sb_next := d2dSideband.io.sb.next
  d2dSideband.io.sb.drop := linkManager.io.sb_drop

  io.fdi.plCfg := d2dSideband.io.fdi.plCfg
  io.fdi.plCfgVld := d2dSideband.io.fdi.plCfgVld
  d2dSideband.io.fdi.lpCfgCrd := io.fdi.lpCfgCrd
  d2dSideband.io.fdi.lpCfg := io.fdi.lpCfg
  d2dSideband.io.fdi.lpCfgVld := io.fdi.lpCfgVld
  d2dSideband.io.fdi.lpClkAck := io.fdi.lpClkAck
  io.fdi.plCfgCrd := d2dSideband.io.fdi.plCfgCrd

  d2dSideband.io.rdi.plCfg := io.rdi.plCfg
  d2dSideband.io.rdi.plCfgVld := io.rdi.plCfgVld
  d2dSideband.io.rdi.plCfgCrd := io.rdi.plCfgCrd
  d2dSideband.io.rdi.plWakeAck := io.rdi.plWakeAck
  io.rdi.lpCfg := d2dSideband.io.rdi.lpCfg
  io.rdi.lpCfgVld := d2dSideband.io.rdi.lpCfgVld
  io.rdi.lpCfgCrd := d2dSideband.io.rdi.lpCfgCrd

  // ===========================================================================
  // Mainband
  // ===========================================================================
  d2dMainband.io.clkRst := io.clkRst

  val rdiState = io.rdi.plStateSts
  val lsmState = linkManager.io.link_state
  val fdiActive =
    lsmState === FDIState.active || lsmState === FDIState.activePmNak

  // RDI can go on to Reset, or even show Active on its way to the next
  // LinkReset, while FDI is still in the Active of the old Link. No word leaves
  // until FDI has followed.
  val linkEnding = linkManager.io.link_ending
  val rdiDown = rdiState === RDIState.linkReset ||
    rdiState === RDIState.disabled || rdiState === RDIState.linkError ||
    linkEnding
  val stalled = fdiStallRequester.io.ctrl.isStalled
  val flitMode = linkManager.io.flit.map(_.format.isFlit).getOrElse(false.B)

  // The Protocol Layer offers no word while lp_stallack is high, and pl_trdy
  // may not rise then. The ack also counts before and after our own stall state
  // shows it.
  val fdiHalted = stalled || io.fdi.lpStallAck

  // LinkError alone doesn't shut the gate, as a word on RDI has to stay until
  // pl_trdy or until RDI leaves Active. The LSM leaves Active after RDI, or
  // once the Protocol Layer is stalled.
  val bothActive = rdiState === RDIState.active && fdiActive && !linkEnding

  // Flits need no stall, as the gate shuts at the end of one. With Retry it is
  // also open for the last Acks, and for Acks before FDI is Active.
  val retryDrains = retry.map(_.io.drains).getOrElse(false.B)
  val retryAnswers = linkManager.io.retry
    .zip(retry)
    .map { case (lsm, control) => lsm.answers && control.io.on }
    .headOption
    .getOrElse(false.B)
  def haltsFlits =
    flitMode && linkManager.io.linkmgmt_stallreq && !retryDrains

  // If RDI goes down within a flit, the rest is taken and dropped, even if RDI
  // comes back meanwhile
  val cutFlit = retry.map { control =>
    val gateOpen = !d2dMainband.io.state.txGateSettled ||
      d2dMainband.io.state.txGateCmd
    val held = RegInit(false.B)
    val cut = control.io.on && gateOpen &&
      (rdiState =/= RDIState.active || linkEnding)
    held := (cut || held) && gateOpen
    (cut || held, held)
  }

  // No gate opens before the mainband has the parity setting, or in the same
  // clock. RDI can be Active earlier if the remote breaks the agreement.
  val parityInUse = linkManager.io.parity.map(parity =>
    parity.mainband.follows && RegNext(parity.mainband.follows, false.B)
  )
  val txGate =
    if (flits.built)
      ((bothActive && !fdiHalted && !haltsFlits) ||
        (retryAnswers && !linkEnding)) && !cutFlit.get._2 &&
      parityInUse.getOrElse(true.B)
    else bothActive && !fdiHalted

  // If RDI goes down, an open FDI stall can't be withdrawn, and the sink drops
  // the words that still arrive before its ack. The sink also opens before a
  // stall has begun, as FDI follows RDI into LinkError one clock later.
  val awaitingFdiAck = fdiStallRequester.io.ctrl.awaitingAck
  def txSinkForStall = linkManager.io.linkmgmt_stallreq && rdiDown &&
    !fdiHalted && (awaitingFdiAck || rdiState =/= RDIState.linkError ||
      d2dMainband.io.state.txSinkCmd)

  // Takes the rest of a flit once RDI is down
  val txSink =
    if (flits.built)
      Mux(
        flitMode,
        (fdiActive && !bothActive) || cutFlit.get._1,
        txSinkForStall
      )
    else txSinkForStall

  d2dMainband.io.state.txGate := txGate
  d2dMainband.io.state.txSink := txSink

  // Protocol Layer may still answer the handshake of the last Link. The
  // path stays shut until the sequence numbers are reset, which needs all gates
  // shut.
  val rxAllowed =
    retry.foldLeft(linkManager.io.rx_path_wanted)((wanted, control) =>
      wanted && !control.io.busy
    )

  // Shuts once in each Retrain, as a flit from before may have no end and would
  // shift all later ones. It opens again before RDI returns to Active, as the
  // remote may already have our Rsp.Active.
  val rxFlushes = Option.when(flits.built) {
    val inRetrain = rdiState === RDIState.retrain
    val begins = inRetrain && !RegNext(inRetrain, false.B)

    // Holds until the gate is shut, whatever RDI does
    val owed = RegInit(false.B)
    owed := (owed || begins) && !d2dMainband.io.state.rxShut
    owed || begins
  }
  d2dMainband.io.state.rxWanted :=
    (parityInUse ++ rxFlushes.map(!_)).foldLeft(rxAllowed)(_ && _)
  linkManager.io.rx_path_shut := d2dMainband.io.state.rxShut
  linkManager.io.parity.foreach { lsm =>
    lsm.rxOpens := d2dMainband.io.state.rxWanted
    lsm.rxFlushes := rxFlushes.get
  }
  d2dMainband.io.state.txAsk := linkManager.io.rdi_tx_ask
  d2dMainband.io.state.rdiActive := io.rdi.plStateSts === RDIState.active
  linkManager.io.rdi_tx_answered := d2dMainband.io.state.txAnswered
  val gateShut = d2dMainband.io.state.txGateSettled &&
    !d2dMainband.io.state.txGateCmd
  val sinkShut = d2dMainband.io.state.txSinkSettled &&
    !d2dMainband.io.state.txSinkCmd

  // Requested sink opens in the next clock
  def allShut =
    gateShut && sinkShut && !txSink && d2dMainband.io.state.rxShut

  d2dMainband.io.fdi.lpIrdy := io.fdi.lpIrdy
  d2dMainband.io.fdi.lpValid := io.fdi.lpValid
  d2dMainband.io.fdi.lpData := io.fdi.lpData
  io.fdi.plTrdy := d2dMainband.io.fdi.plTrdy
  io.fdi.plValid := d2dMainband.io.fdi.plValid
  io.fdi.plData := d2dMainband.io.fdi.plData.asUInt

  // Mainband already gates these, and another AND would add delay
  io.rdi.lpIrdy := d2dMainband.io.rdi.lpIrdy
  io.rdi.lpValid := d2dMainband.io.rdi.lpValid
  io.rdi.lpData := d2dMainband.io.rdi.lpData.asUInt
  d2dMainband.io.rdi.plTrdy := io.rdi.plTrdy
  d2dMainband.io.rdi.plStallReq := io.rdi.plStallReq
  d2dMainband.io.rdi.plValid := io.rdi.plValid
  d2dMainband.io.rdi.plData := io.rdi.plData

  // pl_error comes in the same cycle as its word, and the mainband gates it
  d2dMainband.io.rdi.plError := io.rdi.plError
  io.fdi.plError := d2dMainband.io.fdi.plError

  io.fdi.plFlit.zip(d2dMainband.io.fdi.flit).foreach { case (pin, verdict) =>
    pin := verdict
  }
  linkManager.io.flit.zip(d2dMainband.io.state.flit).foreach {
    case (lsm, mainband) =>
      mainband.format := lsm.format
      mainband.isRaw := linkManager.io.param_exch_success && !lsm.format.isFlit
      mainband.mayCut := rdiDown ||
        linkManager.io.link_state === FDIState.linkError
      mainband.timeoutCycles := io.regs.timeoutCycles
      lsm.ready := mainband.ready && parityInUse.get && !retry.get.io.busy
      lsm.allShut := allShut
      lsm.retryNeeded :=
        FormatNegotiation.retryNeeded(io.rdi.plSpeedmode, packageType)
  }
  io.regs.flit.zip(d2dMainband.io.state.flit).foreach { case (regs, mainband) =>
    regs.lostFlit := mainband.error
    regs.crcError := mainband.retry.crcError
    regs.retryCorrected :=
      mainband.retry.events.timedOut || mainband.retry.lostPlace ||
        mainband.retry.lostWord
    regs.retryBroken := mainband.retry.events.badAck ||
      mainband.retry.badNumber || mainband.retry.events.bufferError
    mainband.injection <> regs.injection

    val lsm = linkManager.io.parity.get
    lsm.regs := regs.parity
    lsm.mainband <> mainband.parity.control
    regs.parityStatus.nak := lsm.nakReceived
    regs.parityStatus.txRuns := lsm.mainband.tx
    regs.parityStatus.rxRuns := lsm.mainband.rx

    // Errors are reported some clocks after their bytes, when RDI may have left
    // Active. This keeps the width at which they arrived.
    val isActive = io.rdi.plStateSts === RDIState.active
    val lanes = Mux(
      isActive,
      io.rdi.plLnkCfg,
      RegEnable(io.rdi.plLnkCfg, LinkWidth.x4, isActive)
    )
    regs.parityStatus.laneErrors := LinkParity.byLane(
      mainband.parity.errors,
      LinkWidth.all.zipWithIndex.map { case (code, i) =>
        (lanes === code) -> (4 << i)
      }
    )
  }
  retry.foreach { control =>
    control.io.on := linkManager.io.flit.get.retry
    control.io.regs := io.regs.flit.get.retry
    control.io.timeoutCycles := io.regs.timeoutCycles
    control.io.rdiActive := rdiState === RDIState.active
    control.io.rdiReset := rdiState === RDIState.reset
    control.io.speed := io.rdi.plSpeedmode
    control.io.laneCount := io.rdi.plLnkCfg
    control.io.linkUp := bothActive
    control.io.allShut := allShut
    control.io.halt := linkManager.io.linkmgmt_stallreq
    control.io.forDown := linkManager.io.retry.get.stallForDown
    control.io.remoteDone := linkManager.io.retry.get.remoteDone
    linkManager.io.retry.get.drained := control.io.drained
    linkManager.io.retry.get.retrain := control.io.retrain
    control.io.mainband <> d2dMainband.io.state.flit.get.retry
  }

  // ===========================================================================
  // Stall handshakes
  // ===========================================================================
  // There is no buffer, so FDI's stall lies within RDI's. The lp_stallack of
  // RDI waits for the gate, which shuts with FDI's ack.

  // Handshake works with any delay, so a synchronizer is enough
  val rdiStallReq = Sync3(io.rdi.plStallReq, bypass = bypass)
  rdiStallResponder.io.plStallReq := rdiStallReq
  io.rdi.lpStallAck := rdiStallResponder.io.lpStallAck
  linkManager.io.rdi_pl_stallreq := rdiStallReq
  linkManager.io.rdi_lp_stallack := rdiStallResponder.io.lpStallAck

  // Uses the current gate, so that the end of an earlier stall can't answer
  // this one. While both sides are Active, only an FDI stall that is still
  // requested shuts the gate.
  val fdiHeld = (stalled || flitMode) && linkManager.io.linkmgmt_stallreq
  rdiStallResponder.io.mainbandStallDone := gateShut &&
    (!bothActive || fdiHeld) && d2dMainband.io.state.txAskShut

  // Low request releases the stall
  fdiStallRequester.io.ctrl.startStall :=
    linkManager.io.linkmgmt_stallreq && !flitMode
  fdiStallRequester.io.ctrl.releaseStall := !linkManager.io.linkmgmt_stallreq

  // Spec gives no limit, so the Adapter's timeout applies
  fdiStallRequester.io.timeout := io.regs.timeoutCycles
  io.fdi.plStallReq := fdiStallRequester.io.req
  fdiStallRequester.io.ack := io.fdi.lpStallAck
  linkManager.io.linkmgmt_stallbegun := awaitingFdiAck || stalled
  linkManager.io.tx_path_shut := gateShut
  linkManager.io.linkmgmt_stallover :=
    !fdiStallRequester.io.req && !io.fdi.lpStallAck

  // FDI's stall may begin only while the gate or the sink stays open
  fdiStallRequester.io.ctrl.downstreamStopped :=
    !(txGate && d2dMainband.io.state.txGateCmd) &&
      !(txSink && d2dMainband.io.state.txSinkCmd)

  // FDI leaves Active only once both are shut, so that pl_trdy is low by then
  def stallDone = gateShut && sinkShut &&
    ((fdiStallRequester.io.ctrl.awaitingAck && io.fdi.lpStallAck) || fdiHeld)

  // Shut gate means that no flit is open, so the sink gives no pl_trdy either
  linkManager.io.linkmgmt_stalldone :=
    stallDone || (haltsFlits && gateShut)

  // Flit that never ends times out like a stall
  flitHaltTimedOut.foreach { timedOut =>
    val waits = haltsFlits && !gateShut
    timedOut := waits &&
      PhyTimers.expired(PhyTimers.cyclesWaited(waits), io.regs.timeoutCycles)
  }

  block(Verification) {
    // Tied pl_phyinl1 and pl_phyinl2 rely on this
    assert(
      io.rdi.plStateSts =/= RDIState.l1 && io.rdi.plStateSts =/= RDIState.l2,
      "RDI reported a PM state the Adapter never asked for"
    )

    // Three round trips of 3 divided and 4 control clock edges. FDI's own
    // timeout covers the wait for its stall.
    val divClockRatio =
      if (bypass) 1 else UcieTiming.slowestWordCycles(mbSerializerRatio)
    val rdiStallWaitBound =
      math.max(32, 3 * (3 * divClockRatio + 4) + 3)
    val rdiStallPending = rdiStallReq && !io.rdi.lpStallAck &&
      !(linkManager.io.linkmgmt_stallreq && !stalled)
    val rdiStallWait =
      RegInit(0.U(math.max(8, log2Ceil(rdiStallWaitBound + 1)).W))
    when(rdiStallPending) {
      rdiStallWait := rdiStallWait + 1.U
    }.otherwise {
      rdiStallWait := 0.U
    }
    assert(
      rdiStallWait < rdiStallWaitBound.U,
      "RDI pl_stallreq must draw lp_stallack in every state, not only Active"
    )
  }
}

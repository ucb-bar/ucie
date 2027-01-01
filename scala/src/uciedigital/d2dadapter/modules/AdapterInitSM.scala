package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.{SidebandParams, UcieTiming}
import edu.berkeley.cs.uciedigital.sideband._

/** Negotiated flit format, from the parameter exchange to the mainband. */
class AdapterFormatIO(formats: Set[Int]) extends Bundle {
  // Flit formats need Retry at this speed
  val retryNeeded = Input(Bool())

  // All levels low means Raw Format
  val format = Output(new FlitFormatLevels(formats))

  // Both sides advertise Retry, and a flit format is in use
  val retry = Output(Bool())

  // Mainband uses the format
  val ready = Input(Bool())

  // No flit of the last Link is left
  val allShut = Input(Bool())
}

/** Exchanges {AdvCap.Adapter} with the remote once RDI is Active, then raises
  * pl_inband_pres on FDI.
  *
  *   - Both sides need Stack 0, Streaming and a common format, and the remote
  *     no Retimer. Otherwise `invalidParamExchange` pulses.
  *   - Timeout counts only while RDI is Active. A Stall from the remote
  *     restarts it.
  *   - pl_inband_pres rises only once lp_clk_ack is high.
  *
  * AdapterLSM runs the Active Entry handshake, as each Retrain repeats it.
  */
class AdapterInitSM(
    val sbParams: SidebandParams,
    val flits: FlitParams = FlitParams()
) extends Module {
  val io = IO(new Bundle {
    val timeoutCycles = Input(UInt(UcieTiming.timerWidth.W))
    val rdiPlInbandPres = Input(Bool())
    val rdiActive = Input(Bool())

    // lp_clk_ack is high
    val fdiClocksOn = Input(Bool())

    val transitionToActive = Input(Bool())

    val peerReqActive = Input(Bool())
    val fdiActive = Input(Bool())

    val rx = new AdapterSbRxIO(sbParams)
    val tx = new AdapterSbTxIO(sbParams)
    val txAllowed = Input(Bool())
    val advCapPayload = Input(UInt(64.W))
    // Starts a new exchange for the next Link
    val restart = Input(Bool())
    // LSM is down, so nothing is sent
    val hold = Input(Bool())

    // LinkReset or Disabled is next, so the exchange no longer matters
    val goesDown = Input(Bool())

    // RDI is down, which voids the remote's message
    val remoteDown = Input(Bool())

    val resumeFdiBringup = Input(Bool())

    val state = Output(LinkInitState())
    val fdiPlInbandPres = Output(Bool())
    val rxActiveReqEnable = Output(Bool())
    val rdiUp = Input(Bool())
    val wantRdiActive = Output(Bool())
    val paramExchSuccess = Output(Bool())
    val paramExchTimeout = Output(Bool())
    val invalidParamExchange = Output(Bool())
    val advCapSent = Output(Valid(UInt(64.W)))
    val flit =
      if (flits.built) Some(new AdapterFormatIO(flits.formats)) else None
  })

  val stateReg = RegInit(LinkInitState.INIT_START)

  // Sent means that the message has left on RDI, as a queued one can still be
  // lost
  val advCapQueued = RegInit(false.B)
  val advCapSentFlag = RegInit(false.B)
  val advCapRcvdFlag = RegInit(false.B)

  io.state := stateReg

  // FDI may request Active before pl_inband_pres, as this Adapter doesn't gate
  // its clocks
  val leaveInitStart = io.rdiPlInbandPres || io.transitionToActive

  io.wantRdiActive := stateReg =/= LinkInitState.INIT_START
  io.fdiPlInbandPres := stateReg === LinkInitState.FDI_BRINGUP ||
    stateReg === LinkInitState.INIT_DONE
  io.rxActiveReqEnable := Mux(
    stateReg === LinkInitState.FDI_BRINGUP,
    io.peerReqActive,
    stateReg === LinkInitState.INIT_DONE
  )

  val queuedAdvCap = new QueuedLinkMessage(io.tx, SBM.ADVCAP_ADAPTER)
  io.tx.drop := queuedAdvCap.drop
  val sendAdvCap = stateReg === LinkInitState.PARAM_EXCH && !advCapQueued &&
    !queuedAdvCap.waiting
  io.tx.valid := sendAdvCap && io.txAllowed
  io.tx.bits := AdapterLinkMsg.create(SBM.ADVCAP_ADAPTER, io.advCapPayload)
  val advCapAccepted = io.tx.valid && io.tx.rdy

  // Software may change the payload after this
  val advCapSentPayload = Reg(UInt(64.W))
  when(advCapAccepted) {
    advCapQueued := true.B
    advCapSentPayload := io.advCapPayload
  }
  val advCapLeft =
    advCapQueued && !advCapSentFlag && queuedAdvCap.left && io.rdiUp
  when(advCapLeft) {
    advCapSentFlag := true.B
  }

  // Logs what was sent, even if the Link goes down right after. A pulse, so
  // that the RW1C bit stays clear after software clears it.
  io.advCapSent.valid := queuedAdvCap.left
  io.advCapSent.bits := advCapSentPayload

  // Remote sends only once and may be first, as Streaming defines no order.
  // Its message is kept until the Link ends, and a second one changes nothing.
  val advCapRcvdPayload = Reg(UInt(64.W))
  when(io.remoteDown) {
    advCapRcvdFlag := false.B
  }.elsewhen(
    io.rx.valid && !advCapRcvdFlag &&
      AdapterLinkMsg.isRegular(io.rx.bits, SBM.ADVCAP_ADAPTER)
  ) {
    advCapRcvdFlag := true.B
    advCapRcvdPayload := io.rx.bits(127, 64)
  }

  // Bit 0 is Raw Format, 4 is Streaming, 7 is Stack0_Enable and 11 is Retimer.
  // This Adapter only has Stack 0, and without a flit format Streaming needs
  // Raw Format. A Retimer is refused, as its credits aren't counted here.
  def streamingRawStack0(p: UInt): Bool = p(0) && p(4) && p(7)
  lazy val common = advCapSentPayload & advCapRcvdPayload
  val flitFormat =
    io.flit.map(_ => FormatNegotiation.resolve(common, flits.formats))
  val bothResolve = io.flit.zip(flitFormat).headOption match {
    case None =>
      streamingRawStack0(advCapSentPayload) &&
      streamingRawStack0(advCapRcvdPayload) && !advCapRcvdPayload(11)
    case Some((flit, format)) =>
      val flitWorks = format.isFlit &&
        (common(AdvCapBit.retry) || !flit.retryNeeded)
      common(AdvCapBit.streaming) && common(AdvCapBit.stack0Enable) &&
      !advCapRcvdPayload(AdvCapBit.retimer) &&
      (common(AdvCapBit.rawFormat) || flitWorks)
  }
  val resolvedReg = RegInit(false.B)
  val invalidReg = RegInit(false.B)

  // Flits of the last Link end in their old format
  def onceShut(done: Bool): Bool = io.flit.foldLeft(done)(_ && _.allShut)
  val resolveNow = onceShut(
    advCapSentFlag && advCapRcvdFlag && io.rdiActive &&
      !resolvedReg && !invalidReg
  )
  when(resolveNow) {
    resolvedReg := bothResolve
    invalidReg := !bothResolve
  }

  // Raw Format has priority if both sides advertise it
  io.flit.zip(flitFormat).foreach { case (flit, format) =>
    val none = 0.U.asTypeOf(format)
    flit.format := RegEnable(
      Mux(common(AdvCapBit.rawFormat), none, format),
      none,
      resolveNow && bothResolve
    )
  }
  io.flit.zip(flitFormat).foreach { case (flit, format) =>
    flit.retry := RegEnable(
      common(AdvCapBit.retry) && !common(AdvCapBit.rawFormat) && format.isFlit,
      false.B,
      resolveNow && bothResolve
    )
  }

  // Format has to be in use before the Protocol Layer sees the Link
  val formatReady = io.flit.map(_.ready).getOrElse(true.B)

  // Pulse, for the same reason as `advCapSent`
  io.invalidParamExchange := resolveNow && !bothResolve

  // Without a common format the exchange isn't successful
  io.paramExchSuccess := resolvedReg

  // One 8 ms timer for both directions. A Retrain pauses but doesn't restart
  // it, or Retrains could prevent the timeout. A Stall of any capability
  // message restarts it, even in the cycle in which it expires.
  val paramExchDone =
    onceShut(advCapSentFlag && advCapRcvdFlag) || resolvedReg || invalidReg
  val capStall = io.rx.valid && Seq(
    SBM.ADVCAP_ADAPTER,
    SBM.FINCAP_ADAPTER,
    SBM.ADVCAP_CXL,
    SBM.FINCAP_CXL,
    SBM.MULTIPROT_ADVCAP_ADAPTER,
    SBM.MULTIPROT_FINCAP_ADAPTER
  ).map(AdapterLinkMsg.isStall(io.rx.bits, _)).reduce(_ || _)
  val paramTimerRestarts =
    paramExchDone || capStall || io.restart || io.goesDown
  val paramWaiting = io.rdiActive && !paramTimerRestarts
  val paramTimer = PhyTimers.cyclesCounted(paramWaiting, paramTimerRestarts)

  // Uncorrectable internal error, which leads to LinkError
  io.paramExchTimeout := paramWaiting &&
    PhyTimers.expired(paramTimer, io.timeoutCycles)

  switch(stateReg) {
    is(LinkInitState.INIT_START) {
      when(leaveInitStart) {
        stateReg := LinkInitState.RDI_BRINGUP
      }
    }
    is(LinkInitState.RDI_BRINGUP) {
      when(io.rdiActive) {
        stateReg := LinkInitState.PARAM_EXCH
      }
    }
    is(LinkInitState.PARAM_EXCH) {
      // Needs a successful exchange, and RDI may have left Active meanwhile.
      // With its clocks off, the Protocol Layer could miss pl_inband_pres.
      when(
        resolvedReg && io.rdiActive && io.fdiClocksOn && formatReady
      ) {
        stateReg := LinkInitState.FDI_BRINGUP
      }
    }
    is(LinkInitState.FDI_BRINGUP) {
      // If RDI leaves Active first, the handshake runs again
      when(io.fdiActive) {
        stateReg := LinkInitState.INIT_DONE
      }
    }
  }

  // Exit from L2 keeps the finished exchange
  when(io.resumeFdiBringup) {
    stateReg := LinkInitState.FDI_BRINGUP
  }

  when(io.hold) {
    stateReg := LinkInitState.INIT_START
  }
  when(io.restart) {
    stateReg := LinkInitState.INIT_START
    advCapQueued := false.B
    advCapSentFlag := false.B
    resolvedReg := false.B
    invalidReg := false.B
  }
}

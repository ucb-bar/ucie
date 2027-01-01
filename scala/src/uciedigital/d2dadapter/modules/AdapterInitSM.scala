package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common.PhyTimers
import edu.berkeley.cs.uciedigital.config.{SidebandParams, UcieTiming}
import edu.berkeley.cs.uciedigital.sideband._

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
class AdapterInitSM(val sbParams: SidebandParams) extends Module {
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

  // Raw Format is bit 0, Streaming bit 4 and Stack0_Enable bit 7. Streaming
  // needs Raw Format, and this Adapter only has Stack 0. A remote with a
  // Retimer (bit 11) is refused, as this Adapter doesn't count the credits of
  // its receive buffer.
  def streamingRawStack0(p: UInt): Bool = p(0) && p(4) && p(7)
  val bothResolve = streamingRawStack0(advCapSentPayload) &&
    streamingRawStack0(advCapRcvdPayload) && !advCapRcvdPayload(11)
  val resolvedReg = RegInit(false.B)
  val invalidReg = RegInit(false.B)
  val resolveNow = advCapSentFlag && advCapRcvdFlag && io.rdiActive &&
    !resolvedReg && !invalidReg
  when(resolveNow) {
    resolvedReg := bothResolve
    invalidReg := !bothResolve
  }

  // Pulse, for the same reason as `advCapSent`
  io.invalidParamExchange := resolveNow && !bothResolve

  // Without a common format the exchange isn't successful
  io.paramExchSuccess := resolvedReg

  // One 8 ms timer for both directions. A Retrain pauses but doesn't restart
  // it, or Retrains could prevent the timeout. A Stall of any capability
  // message restarts it, even in the cycle in which it expires.
  val paramExchDone =
    advCapSentFlag && advCapRcvdFlag || resolvedReg || invalidReg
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
      when(resolvedReg && io.rdiActive && io.fdiClocksOn) {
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

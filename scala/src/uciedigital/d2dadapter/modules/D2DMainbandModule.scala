package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.{FdiParams, RdiParams, UcieTiming}
import edu.berkeley.cs.uciedigital.utils._

/** Adapter's mainband path between FDI and RDI. Words pass in the same cycle,
  * and none is stored.
  *
  *   - Word from FDI goes out on RDI, or is dropped while the sink is open. The
  *     gate and the sink are never open together.
  *   - No word or error reaches FDI while the receive path is shut, which
  *     `rxShut` reports. It opens without an edge of rxDivClk, as that may be
  *     stopped. It may open only while no word is due, or that word can be
  *     lost.
  *
  * Transmit words run on txDivClk, received words on rxDivClk and the controls
  * on the Adapter's clock. With separate clocks RDI has to raise pl_trdy after
  * a stall that ends in Active without waiting for lp_irdy, or `txAnswered`
  * never rises and FDI stays stalled.
  */
class D2DMainbandModule(
    val fdiParams: FdiParams,
    val rdiParams: RdiParams,
    val separateDivClocks: Boolean,
    val mbSerializerRatio: Int
) extends Module {
  val io = IO(new Bundle {
    val clkRst = new MainbandClkRstIO
    val state = new D2DMainbandStateIO
    val rdi = new Bundle {
      val lpIrdy = Output(Bool())
      val lpValid = Output(Bool())
      val lpData = Output(Bits((8 * rdiParams.nBytes).W))
      val plTrdy = Input(Bool())
      val plStallReq = Input(Bool())

      val plValid = Input(Bool())
      val plData = Input(Bits((8 * rdiParams.nBytes).W))
      val plError = Input(Bool())
    }
    val fdi = new Bundle {
      val lpIrdy = Input(Bool())
      val lpValid = Input(Bool())
      val lpData = Input(Bits((8 * fdiParams.nBytes).W))
      val plTrdy = Output(Bool())

      val plValid = Output(Bool())
      val plData = Output(Bits((8 * fdiParams.nBytes).W))
      val plError = Output(Bool())
    }
  })

  // With one clock the crossings are wires. Otherwise the resets are
  // asynchronous, to reach a domain whose clock is stopped.
  val bypass = !separateDivClocks
  val ctrlClock = clock
  val ctrlReset = reset.asBool
  val txClock = if (separateDivClocks) io.clkRst.txDivClk else ctrlClock
  val txReset: Reset =
    if (separateDivClocks) io.clkRst.txDivRst.asAsyncReset else ctrlReset
  val rxClock = if (separateDivClocks) io.clkRst.rxDivClk else ctrlClock
  val rxReset: Reset =
    if (separateDivClocks) io.clkRst.rxDivRst.asAsyncReset else ctrlReset

  def crossing(): SettledLevel = {
    val s = Module(new SettledLevel(bypass = bypass))
    s.io.dstClock := txClock
    s.io.dstReset := txReset.asBool
    s
  }
  val txGate = crossing()
  val txSink = crossing()

  // One waits while the other changes, or txDivClk could see both open
  txGate.io.desired := io.state.txGate &&
    !(txSink.io.cmd && !txSink.io.settled)
  txSink.io.desired := io.state.txSink &&
    !(txGate.io.cmd && !txGate.io.settled)
  io.state.txGateCmd := txGate.io.cmd
  io.state.txGateSettled := txGate.io.settled
  io.state.txSinkCmd := txSink.io.cmd
  io.state.txSinkSettled := txSink.io.settled

  // Shows after a stall that RDI stays in Active. lp_irdy asks without a word,
  // as a PHY may wait for it. It has to fall in the same cycle as RDI's Active,
  // which a separate clock can't do, so pl_trdy then has to rise without it.
  val txAsk = crossing()
  val txAsking = withClockAndReset(txClock, txReset) {
    txAsk.io.out && Sync3.from(ctrlClock, ctrlReset)(
      io.state.rdiActive,
      bypass = bypass
    )
  }

  // pl_trdy may pulse for one cycle before the question arrives, so any pl_trdy
  // since the end of the stall counts. A PHY that leaves Active keeps it low
  // from there on.
  val answered = withClockAndReset(txClock, txReset) {
    val sinceStall = RegInit(false.B)
    sinceStall := !io.rdi.plStallReq && (sinceStall || io.rdi.plTrdy)
    RegNext(txAsking && sinceStall, false.B)
  }
  val answerSeen = Sync3(answered, bypass = bypass)

  // Waits until the last answer is gone
  txAsk.io.desired := io.state.txAsk && (txAsk.io.cmd || !answerSeen)
  io.state.txAnswered := txAsk.io.cmd && answerSeen
  io.state.txAskShut := txAsk.io.settled && !txAsk.io.cmd

  // ===========================================================================
  // Transmit path
  // ===========================================================================
  // lp_data has no gate, as it counts only with lp_valid
  io.rdi.lpData := io.fdi.lpData

  // All three share one gate, so a word is never split. The sink takes a word
  // without sending it.
  io.rdi.lpValid := txGate.io.out && io.fdi.lpValid
  io.rdi.lpIrdy := (txGate.io.out && io.fdi.lpIrdy) ||
    (if (bypass) txAsking else false.B)
  io.fdi.plTrdy := (txGate.io.out && io.rdi.plTrdy) || txSink.io.out

  // ===========================================================================
  // Receive path
  // ===========================================================================
  // A stopped clock may bring a word with its first edge, so the gate opens
  // without one. `rxShut` comes before pl_rx_active_req falls.
  val rxGate = Module(new MainbandRxGate(bypass))
  rxGate.io.want := io.state.rxWanted
  io.state.rxShut := rxGate.io.shut
  if (bypass) {
    rxGate.io.clockParked := false.B
    rxGate.io.clockAlive := false.B
  } else {
    val rxClockWatch = Module(
      new ClockWatch(UcieTiming.parkedAfterCycles(mbSerializerRatio))
    )
    rxClockWatch.io.watchedClock := rxClock
    rxClockWatch.io.watchedReset := rxReset.asBool
    rxGate.io.clockParked := rxClockWatch.io.parked
    rxGate.io.clockAlive := rxClockWatch.io.alive
  }

  val rxDevice = withClockAndReset(rxClock, rxReset) {
    MainbandRxGate.device(rxGate.io.active, rxGate.io.parked, bypass)
  }
  rxGate.io.echo := rxDevice.echo

  // PHY may raise pl_error without a word, so it has the same gate
  io.fdi.plData := io.rdi.plData
  io.fdi.plValid := rxDevice.open && io.rdi.plValid
  io.fdi.plError := rxDevice.open && io.rdi.plError
}

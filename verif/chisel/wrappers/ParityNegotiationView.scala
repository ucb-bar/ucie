package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.{
  RdiParams,
  SidebandParams,
  UcieTiming
}
import edu.berkeley.cs.uciedigital.d2dadapter._
import edu.berkeley.cs.uciedigital.fdi.FDIState

/** Parts of the Adapter that agree on parity with the remote and that answer
  * its requests. They share the sideband as in the link manager, where an
  * answer goes first.
  */
class ParityNegotiationView(sbParams: SidebandParams, rdiParams: RdiParams)
    extends RawModule {
  override def desiredName = "ParityNegotiationView"

  private val packet = sbParams.sbNodeMsgWidth

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val timeout_cycles = IO(Input(UInt(UcieTiming.timerWidth.W)))
  val tx_enable = IO(Input(Bool()))
  val rx_enable = IO(Input(Bool()))
  val inserts = IO(Input(UInt(3.W)))
  val has_flits = IO(Input(Bool()))
  val in_retrain = IO(Input(Bool()))
  val retrain_starts = IO(Input(Bool()))
  val link_over = IO(Input(Bool()))
  val goes_down = IO(Input(Bool()))

  // Remote can be reached, so an answer may go out
  val rdi_up = IO(Input(Bool()))

  // Link that the remote's request came with is gone
  val link_gone = IO(Input(Bool()))

  val rx_valid = IO(Input(Bool()))
  val rx_packet = IO(Input(UInt(packet.W)))
  val tx_valid = IO(Output(Bool()))
  val tx_packet = IO(Output(UInt(packet.W)))
  val tx_ready = IO(Input(Bool()))
  val tx_left = IO(Input(Bool()))
  val tx_left_header = IO(Input(UInt(64.W)))
  val tx_next = IO(Input(Bool()))
  val tx_next_header = IO(Input(UInt(64.W)))
  val tx_dropped = IO(Input(Bool()))
  val tx_drop = IO(Output(Bool()))

  val follows = IO(Input(Bool()))
  val tx_on = IO(Output(Bool()))
  val rx_on = IO(Output(Bool()))
  val inserts_used = IO(Output(UInt(3.W)))
  val holds = IO(Output(Bool()))
  val nak_received = IO(Output(Bool()))
  val timed_out = IO(Output(Bool()))

  withClockAndReset(clk, rst.asAsyncReset) {
    val dut = Module(new ParityNegotiation(sbParams, rdiParams.nBytes))
    val responder = Module(new AdapterLSMResponder(sbParams, hasParity = true))
    dut.io.regs.txEnable := tx_enable
    dut.io.regs.rxEnable := rx_enable
    dut.io.regs.inserts := inserts
    dut.io.timeoutCycles := timeout_cycles
    dut.io.hasFlits := has_flits
    dut.io.inRetrain := in_retrain
    dut.io.retrainStarts := retrain_starts
    dut.io.linkOver := link_over
    dut.io.goesDown := goes_down
    dut.io.mainband.follows := follows
    tx_on := dut.io.mainband.tx
    rx_on := dut.io.mainband.rx
    inserts_used := dut.io.mainband.inserts
    holds := dut.io.holdsRetrain
    nak_received := dut.io.nakReceived
    timed_out := dut.io.timeout

    // Adapter's target checks the remote's other requests
    responder.io.activeAllowed := false.B
    responder.io.downAllowed := rdi_up
    responder.io.clearActive := true.B
    responder.io.activeAnswerOver := false.B
    responder.io.linkDown := true.B
    responder.io.noLink := true.B
    responder.io.clearPending := link_gone
    responder.io.retrainStarts := retrain_starts
    responder.io.rxActiveReady := false.B
    responder.io.fdiStallDone := false.B
    responder.io.lsmState := FDIState.retrain
    responder.io.parity.get <> dut.io.answer

    for (tx <- Seq(dut.io.tx, responder.io.tx)) {
      tx.left.valid := tx_left
      tx.left.bits := tx_left_header
      tx.dropped := tx_dropped
      tx.next.valid := tx_next
      tx.next.bits := tx_next_header
    }
    for (rx <- Seq(dut.io.rx, responder.io.rx)) {
      rx.valid := rx_valid
      rx.bits := rx_packet
    }
    tx_valid := dut.io.tx.valid || responder.io.tx.valid
    tx_packet :=
      Mux(responder.io.tx.valid, responder.io.tx.bits, dut.io.tx.bits)
    responder.io.tx.rdy := tx_ready
    dut.io.tx.rdy := tx_ready && !responder.io.tx.valid
    tx_drop := dut.io.tx.drop || responder.io.tx.drop
  }
}

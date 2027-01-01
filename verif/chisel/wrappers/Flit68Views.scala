package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import chisel3.util.log2Ceil
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.d2dadapter._

/** Transmit path of the 68B format, with plain pins. */
class Flit68TxView(nBytes: Int) extends RawModule {
  override def desiredName = "Flit68TxView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val on = IO(Input(Bool()))
  val open = IO(Input(Bool()))
  val sink = IO(Input(Bool()))
  val busy = IO(Output(Bool()))
  val fill_nops = IO(Input(UInt(RetryRegs.fillWidth.W)))
  val fdi_irdy = IO(Input(Bool()))
  val fdi_valid = IO(Input(Bool()))
  val fdi_data = IO(Input(UInt((8 * nBytes).W)))
  val fdi_trdy = IO(Output(Bool()))
  val rdi_irdy = IO(Output(Bool()))
  val rdi_valid = IO(Output(Bool()))
  val rdi_data = IO(Output(UInt((8 * nBytes).W)))
  val rdi_trdy = IO(Input(Bool()))

  // Interface to Retry
  val retry_on = IO(Input(Bool()))
  val retry_run = IO(Input(Bool()))
  val retry_may = IO(Input(UInt(3.W)))
  val replay_first = IO(Input(Bool()))
  val last_sent = IO(Input(UInt(RetryNumber.width.W)))
  val payload_command = IO(Input(UInt(2.W)))
  val payload_number = IO(Input(UInt(8.W)))
  val replay_command = IO(Input(UInt(2.W)))
  val replay_number = IO(Input(UInt(8.W)))
  val nop_command = IO(Input(UInt(2.W)))
  val nop_number = IO(Input(UInt(8.W)))
  val row = IO(Input(UInt((8 * nBytes).W)))
  val row_bad = IO(Input(Bool()))
  val starts = IO(Output(Bool()))
  val start_kind = IO(Output(UInt(3.W)))
  val under_way = IO(Output(Bool()))
  val beat_taken = IO(Output(Bool()))
  val beat_kind = IO(Output(UInt(3.W)))
  val beat_data = IO(Output(UInt((8 * nBytes).W)))
  val chunk_ends = IO(Output(Bool()))

  // CRC bits that software wants inverted
  val flip = IO(Input(UInt(CrcInjection.mostBits.W)))
  val flip_free = IO(Output(Bool()))
  val flit_done = IO(Output(Bool()))

  withClockAndReset(clk, rst.asAsyncReset) {
    val dut = Module(new Flit68Tx(nBytes, retryBeats = 1))
    dut.io.injection.flip := flip
    flip_free := dut.io.injection.free
    flit_done := dut.io.injection.done
    dut.io.on := on
    dut.io.retryOn := retry_on
    dut.io.open := open
    dut.io.sink := sink
    dut.io.fillNops := fill_nops
    busy := dut.io.busy
    dut.io.fdi.irdy := fdi_irdy
    dut.io.fdi.valid := fdi_valid
    dut.io.fdi.data := fdi_data
    fdi_trdy := dut.io.fdi.trdy
    rdi_irdy := dut.io.rdi.irdy
    rdi_valid := dut.io.rdi.valid
    rdi_data := dut.io.rdi.data
    dut.io.rdi.trdy := rdi_trdy

    val retry = dut.io.retry
    retry.run := retry_run
    FlitKindPins.connect(retry.may, retry_may)
    retry.replayFirst.foreach(_ := replay_first)
    retry.lastSent.foreach(_ := last_sent)
    retry.forPayload.command := payload_command
    retry.forPayload.number := payload_number
    retry.forReplay.command := replay_command
    retry.forReplay.number := replay_number
    retry.forNop.command := nop_command
    retry.forNop.number := nop_number
    retry.row := row
    retry.rowBad := row_bad
    starts := retry.starts
    start_kind := FlitKindPins.from(retry.startKind)
    under_way := retry.underWay
    beat_taken := retry.taken
    beat_kind := FlitKindPins.from(retry.kind)
    beat_data := retry.data
    chunk_ends := retry.chunkEnds.get
  }
}

/** Receive path of the 68B format, with plain pins. */
class Flit68RxView(nBytes: Int) extends RawModule {
  override def desiredName = "Flit68RxView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // New Link, which starts the numbers again
  val number_rst = IO(Input(Bool()))
  val on = IO(Input(Bool()))
  val open = IO(Input(Bool()))
  val rdi_valid = IO(Input(Bool()))
  val rdi_data = IO(Input(UInt((8 * nBytes).W)))
  val rdi_error = IO(Input(Bool()))
  val fdi_valid = IO(Output(Bool()))
  val fdi_data = IO(Output(UInt((8 * nBytes).W)))
  val fdi_error = IO(Output(Bool()))
  val flit_error = IO(Output(Bool()))

  val retry_on = IO(Input(Bool()))
  val epoch = IO(Input(Bool()))
  val record_valid = IO(Output(Bool()))
  val record = IO(Output(new FlitRecord))
  val crc_error = IO(Output(Bool()))
  val lost_place = IO(Output(Bool()))
  val bad_number = IO(Output(Bool()))

  withClockAndReset(clk, rst.asAsyncReset) {
    val dut = Module(new Flit68Rx(nBytes))
    dut.io.on := on
    dut.io.open := open
    dut.io.rdi.valid := rdi_valid
    dut.io.rdi.data := rdi_data
    dut.io.rdi.error := rdi_error
    fdi_valid := dut.io.fdi.valid
    fdi_data := dut.io.fdi.data
    fdi_error := dut.io.fdi.error
    flit_error := dut.io.flitError
    dut.io.retry.on := retry_on
    dut.io.retry.reset := number_rst.asAsyncReset
    dut.io.retry.epoch := epoch
    record_valid := dut.io.retry.record.valid
    record := dut.io.retry.record.bits
    crc_error := dut.io.retry.crcError
    lost_place := dut.io.retry.lostPlace
    bad_number := dut.io.retry.badNumber
  }
}

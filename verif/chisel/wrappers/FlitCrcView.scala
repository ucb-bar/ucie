package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import chisel3.util._
import chisel3.util.experimental.BoringUtils
import edu.berkeley.cs.uciedigital.d2dadapter._

/** CRC blocks of the 256B formats, with every pin free. */
class Flit256BCrcView(nBytes: Int) extends RawModule {
  override def desiredName = "Flit256BCrcView"

  private val beats = Flit256B.bytes / nBytes
  private val halvesPerBeat = (nBytes / Flit256B.halfBytes).max(1)

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val data = IO(Input(UInt((8 * nBytes).W)))
  val accept = IO(Input(Bool()))
  val beat = IO(Input(UInt(log2Ceil(beats).max(1).W)))
  val latency_optimized = IO(Input(Bool()))
  val crc = IO(Output(UInt((FlitCrc.width * halvesPerBeat).W)))
  val first_crc = IO(Output(UInt(FlitCrc.width.W)))
  val wrong = IO(Output(UInt(halvesPerBeat.W)))
  val first_wrong = IO(Output(Bool()))

  // CRC of the first beat of a half while the last one is awaited, for a helper
  val first_part = IO(Output(UInt(FlitCrc.width.W)))

  withClockAndReset(clk, rst.asAsyncReset) {
    val dut = Module(new Flit256BCrc(nBytes))
    dut.io.data := data
    dut.io.accept := accept
    dut.io.beat := beat
    dut.io.latencyOptimized := latency_optimized
    crc := dut.io.crc.asUInt
    first_crc := dut.io.firstCrc
    wrong := dut.io.wrong.asUInt
    first_wrong := dut.io.firstWrong
    first_part :=
      dut.firstPart.map(BoringUtils.tapAndRead(_)).getOrElse(0.U)
  }
}

/** CRC blocks of the 68B format, with every pin free. The transmit CRC is
  * computed where the header joins the payload, and the check where the flit
  * arrives from the Link.
  */
class Flit68BCrcView(nBytes: Int) extends RawModule {
  override def desiredName = "Flit68BCrcView"

  private val slots = nBytes / Flit68B.slotBytes

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val message = IO(Input(UInt((8 * Flit68B.messageBytes).W)))
  val message_crc = IO(Output(UInt(FlitCrc.width.W)))
  val data = IO(Input(UInt((8 * nBytes).W)))
  val accept = IO(Input(Bool()))
  val start_slot = IO(Input(UInt(log2Ceil(slots).W)))
  val end_slot = IO(Input(UInt(log2Ceil(slots).W)))
  val wrong = IO(Output(Bool()))
  val restart = IO(Input(Bool()))
  val first_wrong = IO(Output(Bool()))

  // CRC of the first part of a flit while the rest is awaited, for a helper
  val start_part = IO(Output(UInt(FlitCrc.width.W)))

  message_crc := Flit68B.crc(message)
  withClockAndReset(clk, rst.asAsyncReset) {
    val dut = Module(new Flit68BCrcCheck(nBytes, findsFirst = true))
    dut.io.data := data
    dut.io.accept := accept
    dut.io.startSlot := start_slot
    dut.io.endSlot := end_slot
    wrong := dut.io.wrong
    dut.io.restart.foreach(_ := restart)
    first_wrong := dut.io.firstWrong.get
    start_part := BoringUtils.tapAndRead(dut.startPart)
  }
}

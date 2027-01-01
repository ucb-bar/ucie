package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import chisel3.util.Valid
import edu.berkeley.cs.uciedigital.d2dadapter._

/** Queue that transfers the receive side's flit records to the transmit clock.
  */
class FlitRecordQueueView extends RawModule {
  override def desiredName = "FlitRecordQueueView"

  val clk = IO(Input(Clock()))
  val rx_clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // Receive side drives it, so it is checked on the edges of rx_clk
  val in = IO(Input(Valid(new FlitRecord)))
  val out = IO(Output(Valid(new FlitRecord)))
  val overflow = IO(Output(Bool()))

  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new FlitRecordQueue(bypass = false))
  }
  dut.io.srcClock := rx_clk
  dut.io.srcReset := rst
  dut.io.in := in
  out := dut.io.out
  overflow := dut.io.overflow
}

/** Control of Retry, which starts and ends a Link. */
class RetryControlView(nBytes: Int, ratio: Int) extends RawModule {
  override def desiredName = "RetryControlView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new RetryControl(nBytes, ratio))
  }
  val io = IO(chiselTypeOf(dut.io))
  io <> dut.io
}

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.utils.EventCrossing

/** Crossing that reports a flit error to the control clock. Its source clock
  * may stop right after the error.
  */
class ErrorCrossingView extends RawModule {
  override def desiredName = "ErrorCrossingView"

  val clk = IO(Input(Clock()))
  val rx_clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // Logic behind the word drives it, so it is checked on the edges of rx_clk
  val error = IO(Input(Bool()))

  // Input of the flop on clk that drives `rearm`
  val rearm_in = IO(Input(Bool()))
  val rearm = IO(Output(Bool()))
  val report = IO(Output(Bool()))

  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new EventCrossing(hasRearm = true))
  }

  withClockAndReset(clk, rst.asAsyncReset) {
    rearm := RegNext(rearm_in, true.B)
  }

  dut.io.srcClock := rx_clk
  dut.io.srcReset := rst
  dut.io.event := error
  dut.io.rearm.foreach(_ := rearm)
  report := dut.io.report
}

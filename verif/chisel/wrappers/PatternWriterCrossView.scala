/*
  Both halves of the writer crossing, the host on clk and the device on
  tx_clk. The writer itself is left out, and its side becomes ports the
  checker drives.
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.logphy.{
  PatternSelect,
  PatternWriterCrossDevice,
  PatternWriterCrossHost
}

class PatternWriterCrossView extends RawModule {
  override def desiredName = "PatternWriterCrossView"

  val clk = IO(Input(Clock()))
  val tx_clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // Control side
  val req_valid = IO(Input(Bool()))
  val req_ready = IO(Output(Bool()))
  val req_type = IO(Input(UInt(2.W)))
  val complete = IO(Output(Bool()))

  // Writer side
  val tx_start = IO(Output(Bool()))
  val tx_type = IO(Output(UInt(2.W)))
  val tx_ready = IO(Input(Bool()))
  val tx_complete = IO(Input(Bool()))
  // Whether the writer can run the request as its burst registers stand.
  // The crossing cannot see them, so it is free, for the checker only.
  val tx_acceptable = IO(Input(Bool()))

  val host = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new PatternWriterCrossHost)
  }
  val device = withClockAndReset(tx_clk, rst.asAsyncReset) {
    Module(new PatternWriterCrossDevice)
  }
  device.io.cross <> host.io.cross

  host.io.engine.req.valid := req_valid
  req_ready := host.io.engine.req.ready
  host.io.engine.req.bits.patternType := PatternSelect(req_type)
  complete := host.io.engine.resp.complete

  tx_start := device.io.engine.req.valid
  tx_type := device.io.engine.req.bits.patternType.asUInt
  device.io.engine.req.ready := tx_ready
  device.io.engine.resp.complete := tx_complete
}

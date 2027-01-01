package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.{
  SidebandParams,
  SidebandPriorityQueueDepths
}
import edu.berkeley.cs.uciedigital.sideband.LogPhySidebandChannel

/** LogPhySidebandChannel with every port free. The proof cuts out the link
  * serializer and deserializer, which have their own targets, so a packet
  * doesn't take a cycle for each bit.
  */
class LogPhySidebandChannelView(
    sb: SidebandParams,
    ncWidth: Int,
    numCredits: Int,
    remoteResetCycles: Int,
    depths: SidebandPriorityQueueDepths
) extends RawModule {
  override def desiredName = "LogPhySidebandChannelView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(
      new LogPhySidebandChannel(
        sbMsgWidth = sb.sbNodeMsgWidth,
        sbLinkWidth = sb.sbLinkWidth,
        rdiNcWidth = ncWidth,
        numCredits = numCredits,
        remoteResetCycles = remoteResetCycles,
        queueDepths = depths
      )
    )
  }
  val io = FlatIO(chiselTypeOf(dut.io))
  io <> dut.io
}

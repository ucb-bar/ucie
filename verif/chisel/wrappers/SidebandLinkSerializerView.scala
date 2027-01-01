package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.SidebandParams
import edu.berkeley.cs.uciedigital.sideband.SidebandLinkSerializer

/** SidebandLinkSerializer with every port free, in the widths of the sideband
  * link.
  */
class SidebandLinkSerializerView(sb: SidebandParams) extends RawModule {
  override def desiredName = "SidebandLinkSerializerView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  val dut = withClockAndReset(clk, rst) {
    Module(new SidebandLinkSerializer(sb.sbLinkWidth, sb.sbNodeMsgWidth))
  }
  val io = FlatIO(chiselTypeOf(dut.io))
  io <> dut.io
}

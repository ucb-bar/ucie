package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.SidebandParams
import edu.berkeley.cs.uciedigital.sideband.SidebandMessageExchanger

/** SidebandMessageExchanger with every port free. */
class SidebandMessageExchangerView(sb: SidebandParams) extends RawModule {
  override def desiredName = "SidebandMessageExchangerView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new SidebandMessageExchanger(sb))
  }
  val io = FlatIO(chiselTypeOf(dut.io))
  io <> dut.io
}

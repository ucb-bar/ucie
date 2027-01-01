package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.SidebandPriorityQueueDepths
import edu.berkeley.cs.uciedigital.sideband.SidebandInterfaceNode

/** SidebandInterfaceNode with every port free, in the sizes that LogicalPhy
  * uses on RDI.
  */
class SidebandInterfaceNodeView(
    ncWidth: Int,
    numCredits: Int,
    depths: SidebandPriorityQueueDepths
) extends RawModule {
  override def desiredName = "SidebandInterfaceNodeView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new SidebandInterfaceNode(128, ncWidth, numCredits, depths))
  }
  val io = FlatIO(chiselTypeOf(dut.io))
  io <> dut.io
}

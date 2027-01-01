package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.SidebandParams
import edu.berkeley.cs.uciedigital.rdi.RDIController

/** RDIController with every port free. */
class RdiControllerView(sbParams: SidebandParams) extends RawModule {
  override def desiredName = "RdiControllerView"

  val clk = IO(Input(Clock()))

  // `por` starts the proof, and a domain reset can come at any time after it.
  // The checker sees both as `rst`.
  val por = IO(Input(Bool()))
  val dom_rst = IO(Input(Bool()))
  val rst = dontTouch(WireDefault(por || dom_rst))

  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new RDIController(sbParams))
  }
  val io = FlatIO(chiselTypeOf(dut.io))
  io <> dut.io
}

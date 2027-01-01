package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.{FdiParams, RdiParams}
import edu.berkeley.cs.uciedigital.fdi._
import edu.berkeley.cs.uciedigital.rdi._

/** Ports of the Adapter with FDI, RDI, the clocks and the registers. */
class D2DAdapterIO(
    val fdiParams: FdiParams,
    val rdiParams: RdiParams,
    flits: FlitParams = FlitParams()
) extends Bundle {
  val clkRst = new MainbandClkRstIO
  val fdi = Flipped(new Fdi(fdiParams))
  val rdi = Flipped(new Rdi(rdiParams))
  val regs = new AdapterRegIO(flits)
}

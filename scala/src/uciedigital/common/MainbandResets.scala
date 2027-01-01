package edu.berkeley.cs.uciedigital.common

import chisel3._
import freechips.rocketchip.util.ResetCatchAndSync

/** Creates the resets of the word clock domains.
  *
  * They follow only the chip's reset, not a rate change or a reset of the PHY.
  * Each asserts at once and is released on its own clock, so a domain stays in
  * reset until its clock runs.
  */
class MainbandResets(separateDivClocks: Boolean) extends Module {
  val io = IO(new Bundle {
    val phy = if (separateDivClocks) Some(new MainbandDivClkIO) else None
    val out = Output(new MainbandClkRstIO)
  })

  io.phy match {
    // Released in step with its clock, so that no flop leaves reset close to an
    // edge
    case Some(phy) =>
      io.out.txDivClk := phy.txDivClk
      io.out.txDivRst := ResetCatchAndSync(phy.txDivClk, reset.asBool)
      io.out.rxDivClk := phy.rxDivClk
      io.out.rxDivRst := ResetCatchAndSync(phy.rxDivClk, reset.asBool)

    // One clock, as in the spec's RDI. There is no PHY port, as an undriven
    // Clock input fails elaboration.
    case None =>
      io.out.txDivClk := clock
      io.out.txDivRst := reset.asBool
      io.out.rxDivClk := clock
      io.out.rxDivRst := reset.asBool
  }
}

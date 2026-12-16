/*
  The mainband domain clocks and resets the controller runs on, in both
  builds. The PHY gives only its divided clocks, so nothing the PHY does,
  such as a rate change or a datapath reset, resets the controller.
 */

package edu.berkeley.cs.uciedigital.common

import chisel3._
import freechips.rocketchip.util.ResetCatchAndSync

class MainbandResets(separateDivClocks: Boolean) extends Module {
  val io = IO(new Bundle {
    val phy = if (separateDivClocks) Some(new MainbandDivClkIO) else None
    val out = Output(new MainbandClkRstIO)
  })

  io.phy match {
    // The chip reset asserts at once and releases on each divided clock, so
    // no flop in a domain leaves reset on an edge near the release
    case Some(phy) =>
      io.out.txDivClk := phy.txDivClk
      io.out.txDivRst := ResetCatchAndSync(phy.txDivClk, reset.asBool)
      io.out.rxDivClk := phy.rxDivClk
      io.out.rxDivRst := ResetCatchAndSync(phy.rxDivClk, reset.asBool)
    // With no PHY port (an undriven Input Clock fails elaboration), both
    // domains are the control clock, the single-lclk RDI
    case None =>
      io.out.txDivClk := clock
      io.out.txDivRst := reset.asBool
      io.out.rxDivClk := clock
      io.out.rxDivRst := reset.asBool
  }
}

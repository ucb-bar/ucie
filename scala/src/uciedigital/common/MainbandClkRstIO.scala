package edu.berkeley.cs.uciedigital.common

import chisel3._

/** Divided clocks from the PHY. */
class MainbandDivClkIO extends Bundle {
  val txDivClk = Input(Clock())
  val rxDivClk = Input(Clock())
}

/** Divided clocks with their resets. Transmit data stays on txDivClk and
  * receive data on rxDivClk through all layers.
  */
class MainbandClkRstIO extends Bundle {
  val txDivClk = Input(Clock())
  val txDivRst = Input(Bool())
  val rxDivClk = Input(Clock())
  val rxDivRst = Input(Bool())
}

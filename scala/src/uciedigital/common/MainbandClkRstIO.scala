/*
  The PHY's divided clocks and their resets. RDI and FDI carry transmit data
  on txDivClk and receive data on rxDivClk, so the mainband data path has no
  clock crossing. The spec wants one lclk, so this is a KNOWN deviation. Each
  reset is already synchronised to its clock.
 */

package edu.berkeley.cs.uciedigital.common

import chisel3._

// The PHY's divided clocks alone. The controller makes their resets.
class MainbandDivClkIO extends Bundle {
  val txDivClk = Input(Clock())
  val rxDivClk = Input(Clock())
}

class MainbandClkRstIO extends Bundle {
  val txDivClk = Input(Clock())
  val txDivRst = Input(Bool())
  val rxDivClk = Input(Clock())
  val rxDivRst = Input(Bool())
}

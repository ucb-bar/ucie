/*
  The mainband domain resets in the divided clock build, with the chip reset
  and both divided clocks left free. rst only starts the proof, and chip_rst
  lets the chip reset rise again at any time.
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.common.MainbandResets

class MainbandResetsView extends RawModule {
  override def desiredName = "MainbandResetsView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val chip_rst = IO(Input(Bool()))
  val tx_clk = IO(Input(Clock()))
  val rx_clk = IO(Input(Clock()))
  val tx_rst = IO(Output(Bool()))
  val rx_rst = IO(Output(Bool()))

  withClockAndReset(clk, rst || chip_rst) {
    val resets = Module(new MainbandResets(separateDivClocks = true))
    val phy = resets.io.phy.get
    phy.txDivClk := tx_clk
    phy.rxDivClk := rx_clk
    tx_rst := resets.io.out.txDivRst
    rx_rst := resets.io.out.rxDivRst
  }
}

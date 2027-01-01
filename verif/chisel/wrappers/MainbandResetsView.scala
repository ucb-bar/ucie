package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.common.MainbandResets

/** Mainband domain resets with divided clocks. The chip reset and both divided
  * clocks are free. `rst` only starts the proof, and with `chip_rst` the chip
  * reset can rise again at any time.
  */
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

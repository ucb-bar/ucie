package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.common.{MainbandClkRstIO, MainbandResets}

/** Control clock, the divided clocks and the resets of a block on both sides of
  * FDI or RDI. MainbandResets creates the domain resets as on the chip, so a
  * checker needs no assumption about them.
  */
trait DividedClocks { this: RawModule =>
  // False is one clock, as the spec has for FDI and RDI
  def separate: Boolean

  // Software can reset the controller alone, and its domains with it
  def controllerResets: Boolean = false

  val clk = IO(Input(Clock()))

  // `rst` starts the proof. `chip_rst` can rise again at any time.
  val rst = IO(Input(Bool()))
  val chip_rst = IO(Input(Bool()))
  val tx_clk = Option.when(separate)(IO(Input(Clock())))
  val rx_clk = Option.when(separate)(IO(Input(Clock())))
  val controller_rst_next = Option.when(controllerResets)(IO(Input(Bool())))
  val dom_rst = IO(Output(Bool()))
  val tx_rst = IO(Output(Bool()))
  val rx_rst = IO(Output(Bool()))

  dom_rst := rst || chip_rst

  // Register of the control clock as on the chip, so it changes only with it
  val controller_rst = controller_rst_next.map { next =>
    val reg = withClockAndReset(clk, dom_rst)(RegNext(next, true.B))
    dontTouch(reg.suggestName("controller_rst"))
  }
  protected val controllerReset = dom_rst || controller_rst.getOrElse(false.B)
  val clkRst: MainbandClkRstIO = withClockAndReset(clk, controllerReset) {
    val resets = Module(new MainbandResets(separate))
    resets.io.phy.foreach { phy =>
      phy.txDivClk := tx_clk.get
      phy.rxDivClk := rx_clk.get
    }
    resets.io.out
  }
  tx_rst := clkRst.txDivRst
  rx_rst := clkRst.rxDivRst

  // The chip resets the controller asynchronously
  protected def onChipReset[T](gen: => T): T =
    withClockAndReset(clk, dom_rst.asAsyncReset)(gen)
}

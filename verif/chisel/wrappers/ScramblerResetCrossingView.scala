/*
  The LINKINIT scrambler reset crossing in the separate clocks build, with the
  control side on clk and the transmit side on tx_clk
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.logphy.ScramblerResetCrossing

class ScramblerResetCrossingView extends RawModule {
  override def desiredName = "ScramblerResetCrossingView"

  val clk = IO(Input(Clock()))
  val tx_clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // The _in ports are what the LTSM and the clocking compute, and the flops
  // after them make the inputs move only on clk
  val pulse_in = IO(Input(Bool()))
  val pulse = IO(Output(Bool()))
  val tx_run_in = IO(Input(Bool()))
  val tx_run = IO(Output(Bool()))
  val tx_reset_lfsr = IO(Output(Bool()))

  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new ScramblerResetCrossing(separateDivClocks = true))
  }

  withClock(clk) {
    pulse := RegNext(pulse_in)
    tx_run := RegNext(tx_run_in)
  }

  // The chip top drives txDivRst from the chip reset
  dut.io.pulse := pulse
  dut.io.txDivClk := tx_clk
  dut.io.txDivRst := rst
  tx_reset_lfsr := dut.io.txResetLfsr
}

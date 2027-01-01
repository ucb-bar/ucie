package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.logphy.ScramblerResetCrossing

/** Crossing of the scrambler reset in LINKINIT with separate clocks, from `clk`
  * to `tx_clk`.
  */
class ScramblerResetCrossingView extends RawModule {
  override def desiredName = "ScramblerResetCrossingView"

  val clk = IO(Input(Clock()))
  val tx_clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // LTSM computes it, and a flop makes the input change only on clk
  val pulse_in = IO(Input(Bool()))
  val pulse = IO(Output(Bool()))
  val tx_reset_lfsr = IO(Output(Bool()))

  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new ScramblerResetCrossing(separateDivClocks = true))
  }

  withClock(clk) {
    pulse := RegNext(pulse_in)
  }

  dut.io.pulse := pulse
  dut.io.txDivClk := tx_clk

  // From the chip reset, as in the top
  dut.io.txDivRst := rst
  tx_reset_lfsr := dut.io.txResetLfsr
}

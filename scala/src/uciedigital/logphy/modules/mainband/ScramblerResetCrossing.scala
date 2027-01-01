package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import edu.berkeley.cs.uciedigital.utils._

/** Pulse on the control clock and on the transmit clock. */
class ScramblerResetCrossingIO extends Bundle {
  val pulse = Input(Bool())
  val txDivClk = Input(Clock())
  val txDivRst = Input(Bool())
  val txResetLfsr = Output(Bool())
}

/** Transfers the scrambler reset in LINKINIT to the transmit word clock. A
  * second pulse before the first one has completed its round trip is lost, and
  * the seeds are loaded only once the transmit clock runs. The receive
  * direction isn't included, as rxDivClk can stay parked throughout LINKINIT.
  */
class ScramblerResetCrossing(separateDivClocks: Boolean) extends Module {
  val io = IO(new ScramblerResetCrossingIO)

  val bypass = !separateDivClocks

  // Nothing waits for the acknowledge, as no word leaves without edges of
  // txDivClk
  val txSource = Module(new TogglePulseSource(bypass))

  // Reset without an edge of txDivClk, like the transmit domain
  val txSink = withClockAndReset(io.txDivClk, io.txDivRst.asAsyncReset) {
    Module(new TogglePulseSink(bypass))
  }

  txSource.io.pulse := io.pulse
  txSink.io.reqToggle := txSource.io.reqToggle
  txSource.io.ackToggle := txSink.io.ackToggle

  // One cycle is enough, as loading the seed has priority over a step
  io.txResetLfsr := txSink.io.pulse
}

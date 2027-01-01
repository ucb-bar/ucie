package edu.berkeley.cs.uciedigital.common

import chisel3._
import edu.berkeley.cs.uciedigital.config.UcieTiming

/** Settings of Retry. */
class RetryRegs(has68B: Boolean = false) extends Bundle {
  // Limit for the last Acks before LinkReset and Disabled, in clock cycles
  val drainCycles = UInt(UcieTiming.timerWidth.W)

  // Time to ignore more Naks for the same flit
  val ignoreNs = UInt(RetryRegs.ignoreWidth.W)

  // NOPs that fill a gap between 68B flits before the stream pauses. A pause
  // takes at least three beats.
  val fillNops = Option.when(has68B)(UInt(RetryRegs.fillWidth.W))
}

/** Widths of the Retry registers. */
object RetryRegs {
  val ignoreWidth = 10
  val fillWidth = 6
}

package edu.berkeley.cs.uciedigital.common

import chisel3._
import edu.berkeley.cs.uciedigital.config.UcieTiming

/** Timers that software can change, in sideband clock cycles. The spec lets
  * none run short, so software raises them for a faster sideband clock.
  */
class PhyTimers extends Bundle {
  // For every sideband and RDI handshake, 0 for none
  val handshakeTimeout = UInt(UcieTiming.timerWidth.W)

  val resetMin = UInt(UcieTiming.timerWidth.W)
  val linkErrorMin = UInt(UcieTiming.timerWidth.W)
}

/** Measures a wait against a timer. */
object PhyTimers {
  def expired(cycles: UInt, timeout: UInt): Bool =
    timeout =/= 0.U && cycles >= timeout

  // Full cycles in a row with `waiting` high, so no timeout comes early. It
  // counts past the timeout, so that a register write during the wait compares
  // with all of it.
  def cyclesWaited(waiting: Bool): UInt = {
    val cycles = RegInit(0.U(UcieTiming.timerWidth.W))
    cycles := Mux(waiting, oneMore(cycles), 0.U)
    cycles
  }

  // Cycles with `counting` high since the last `restart`, for a wait that can
  // pause
  def cyclesCounted(counting: Bool, restart: Bool): UInt = {
    val cycles = RegInit(0.U(UcieTiming.timerWidth.W))
    when(restart) {
      cycles := 0.U
    }.elsewhen(counting) {
      cycles := oneMore(cycles)
    }
    cycles
  }

  def oneMore(cycles: UInt): UInt = Mux(cycles.andR, cycles, cycles + 1.U)
}

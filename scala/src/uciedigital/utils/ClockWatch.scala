package edu.berkeley.cs.uciedigital.utils

import chisel3._
import chisel3.util._

/** Reports to the control clock whether another clock runs. `parked` rises
  * after `quietMax` clocks without a sign of it, which has to cover a round
  * trip at the slowest rate.
  */
class ClockWatch(quietMax: Int, hasStill: Boolean = false) extends Module {
  val io = IO(new Bundle {
    val watchedClock = Input(Clock())
    val watchedReset = Input(Bool())

    // At least three edges since the last pulse
    val alive = Output(Bool())
    val parked = Output(Bool())

    // Like `parked`, but falls at the first sign of an edge
    val still = if (hasStill) Some(Output(Bool())) else None
  })

  // Flips only once the last flip is echoed, so none is missed at any clock
  // ratio
  val echo = WireDefault(false.B)
  val flip = withClockAndReset(io.watchedClock, io.watchedReset.asAsyncReset) {
    val flipReg = RegInit(false.B)
    when(Sync3(echo) === flipReg) {
      flipReg := !flipReg
    }
    flipReg
  }
  echo := Sync3(flip)

  val change = echo =/= RegNext(echo, false.B)
  val quiet = RegInit(0.U(log2Ceil(quietMax + 1).W))
  when(change) {
    quiet := 0.U
  }.elsewhen(quiet =/= quietMax.U) {
    quiet := quiet + 1.U
  }

  // Two flips, as the first may be an old one
  val parkedReg = RegInit(false.B)
  val oneChange = RegInit(false.B)
  when(change) {
    oneChange := true.B
    when(oneChange) { parkedReg := false.B }
  }.elsewhen(quiet === quietMax.U) {
    parkedReg := true.B
    oneChange := false.B
  }

  io.alive := change
  io.parked := parkedReg
  io.still.foreach(_ := quiet === quietMax.U)
}

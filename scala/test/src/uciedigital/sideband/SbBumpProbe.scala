package edu.berkeley.cs.uciedigital.sideband

import chisel3._

/** Reads a sideband bump pair the way the sideband receiver does, for a harness
  * that peeks once per clock.
  *
  * A peek lands in the half of the cycle where each bump driver sends its
  * second bit, and for the forwarded clock that bit is always 0, so the bumps
  * cannot be peeked directly. Here the data bump is taken on the falling edge
  * of the forwarded clock, mid-bit, as the deserializer takes it. `pulse` is
  * set for the one cycle after each forwarded clock pulse, and `bit` holds that
  * pulse's data.
  */
class SbBumpProbe extends RawModule {
  val io = IO(new Bundle {
    // The clock the bump drivers run on
    val clock = Input(Clock())
    val reset = Input(AsyncReset())
    val data = Input(Bool())
    val fwClock = Input(Bool())
    val pulse = Output(Bool())
    val bit = Output(Bool())
  })

  val (bit, toggle) =
    withClockAndReset((!io.fwClock).asClock, io.reset) {
      val toggle = RegInit(false.B)
      toggle := !toggle
      (RegNext(io.data, false.B), toggle)
    }

  // The forwarded clock falls on the rising edge of `clock`, so the toggle is
  // steady at the falling edge
  val toggleSeen =
    withClockAndReset((!io.clock.asBool).asClock, io.reset) {
      RegNext(toggle, false.B)
    }

  io.pulse := toggle =/= toggleSeen
  io.bit := bit
}

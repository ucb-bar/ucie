package edu.berkeley.cs.uciedigital.utils

import chisel3._
import chisel3.util._

/** Carries a level to another clock through three flops. It has to hold for
  * three edges of that clock, or it can be missed. With `bypass`, for a build
  * with one clock, this is a wire.
  */
object Sync3 {
  def apply(in: Bool, init: Bool = false.B, bypass: Boolean = false): Bool =
    if (bypass) in else RegNext(RegNext(RegNext(in, init), init), init)

  // Bits arrive separately, so not for a value that counts
  def word(in: UInt, bypass: Boolean = false): UInt =
    if (bypass) in
    else VecInit(in.asBools.map(b => apply(b))).asUInt

  // Through a flop of the source clock first, as decoded logic can glitch.
  // Called from the destination's clock scope.
  def from(srcClock: Clock, srcReset: Bool)(
      in: Bool,
      init: Bool = false.B,
      bypass: Boolean = false
  ): Bool =
    if (bypass) in
    else apply(withClockAndReset(srcClock, srcReset)(RegNext(in, init)), init)

  // While parked, `raw` passes straight through, so the first edge after a park
  // reads the current value.
  //
  //   - `parked` comes from a flop of this clock, or the Mux could glitch. It
  //     falls at least three edges after the clock restarts.
  //   - `raw` is a copy of `in` that rests while the clock runs, for the same
  //     reason.
  def parkable(
      in: Bool,
      raw: Bool,
      parked: Bool,
      bypass: Boolean = false
  ): Bool =
    if (bypass) in
    else {
      // These paths need a false path, as they have no destination flop. `in`
      // must be stable as `parked` falls.
      Mux(parked, raw, apply(in))
    }
}

/** Carries a level to another clock and reports when it has arrived. An echo
  * comes back, so at most one change is in flight. While `settled` is high, the
  * destination has the value of `cmd`. With `bypass` this is a single flop.
  */
class SettledLevel(
    init: Boolean = false,
    bypass: Boolean = false,
    hasEcho: Boolean = false
) extends Module {
  val io = IO(new Bundle {
    val desired = Input(Bool())
    val cmd = Output(Bool())
    val settled = Output(Bool())
    val dstClock = Input(Clock())
    val dstReset = Input(Bool())
    val out = Output(Bool())

    // From a destination that acts later than `out`
    val echo = if (hasEcho) Some(Input(Bool())) else None
  })

  if (bypass) {
    // Register, so that a build with one clock also gates from a flop
    val cmd = RegNext(io.desired, init.B)
    io.cmd := cmd
    io.settled := io.echo.map(_ === cmd).getOrElse(true.B)
    io.out := cmd
  } else {
    val cmd = RegInit(init.B)

    // Asynchronous, so the destination has `init` while its clock is parked
    val out = withClockAndReset(io.dstClock, io.dstReset.asAsyncReset) {
      Sync3(cmd, init.B)
    }
    val settled = Sync3(io.echo.getOrElse(out), init.B) === cmd
    when(settled) {
      cmd := io.desired
    }
    io.cmd := cmd
    io.settled := settled
    io.out := out
  }
}

/** Sends an event to another clock as a toggle with an acknowledge, as rxDivClk
  * can stop and lose a pulse. With `bypass` this is a wire.
  */
class TogglePulseSource(bypass: Boolean = false) extends Module {
  val io = IO(new Bundle {
    val pulse = Input(Bool())
    val ackToggle = Input(Bool())
    val reqToggle = Output(Bool())
  })

  if (bypass) {
    // State machines need the event in the same cycle
    io.reqToggle := io.pulse
  } else {
    val req = RegInit(false.B)
    val ackSync = Sync3(io.ackToggle)

    // From the toggles, as a separate flag could get out of step
    val outstanding = req =/= ackSync

    // Pulse while another is in flight is dropped
    when(io.pulse && !outstanding) {
      req := !req
    }

    io.reqToggle := req
  }
}

/** Outputs the event as a pulse and acknowledges it in the same cycle. */
class TogglePulseSink(bypass: Boolean = false) extends Module {
  val io = IO(new Bundle {
    val reqToggle = Input(Bool())
    val pulse = Output(Bool())
    val ackToggle = Output(Bool())
  })

  if (bypass) {
    io.pulse := io.reqToggle
    io.ackToggle := false.B
  } else {
    val reqSync = Sync3(io.reqToggle)
    val acked = RegNext(reqSync, false.B)

    io.pulse := reqSync =/= acked
    io.ackToggle := acked
  }
}

/** Carries error pulses to another clock without an acknowledge, even if the
  * source clock stops right after them.
  *
  * Each rising edge is an event. Events that arrive before the last one is
  * reported count as one, and reports have a gap between them. The source clock
  * may be up to eight times as fast as the destination clock.
  */
class EventCrossing(bypass: Boolean = false, hasRearm: Boolean = false)
    extends Module {
  val io = IO(new Bundle {
    val srcClock = Input(Clock())
    val srcReset = Input(Bool())
    val event = Input(Bool())
    val report = Output(Bool())

    // Clears the edge detector if the clock stopped with the event high. Only
    // while no event can come.
    val rearm = if (hasRearm && !bypass) Some(Input(Bool())) else None
  })

  private def lastEvent = io.rearm match {
    case None => RegNext(io.event, false.B)
    case Some(rearm) =>
      withReset((io.srcReset || rearm).asAsyncReset) {
        RegNext(io.event, false.B)
      }
  }

  if (bypass) {
    io.report := io.event
  } else {
    // Each event flips the next of eight bits, so a bit holds for 16 source
    // edges, enough for the synchronizer
    val flips = withClockAndReset(io.srcClock, io.srcReset.asAsyncReset) {
      val ring = RegInit(0.U(8.W))
      when(io.event && !lastEvent) {
        ring := Cat(ring(6, 0), !ring(7))
      }
      ring
    }
    val seen = Sync3.word(flips)
    val reported = RegInit(0.U(8.W))
    val report = seen =/= reported && !RegNext(io.report, false.B)
    when(report) {
      reported := seen
    }
    io.report := report
  }
}

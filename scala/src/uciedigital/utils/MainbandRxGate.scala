package edu.berkeley.cs.uciedigital.utils

import chisel3._
import chisel3.util._

/** Opens and shuts the receive path of a layer, which is RDI in the Physical
  * Layer and FDI in the Adapter.
  *
  *   - Once `shut` is high no word comes out until `want` rises again, whatever
  *     the remote does with its clock. The layer waits for it before it leaves
  *     Active.
  *   - Gate opens without an edge of the receive clock, and also shuts without
  *     one if that clock is parked. So `want` may change only while no word is
  *     due, or that word can be corrupted.
  *   - `tailQuietMax` adds the tail, for a path that finishes a unit behind the
  *     shut gate. A unit counts as at rest after that many clocks.
  *
  * This module runs on the control clock and `device` on the receive clock.
  * With one clock the gate is only wires.
  */
class MainbandRxGate(
    bypass: Boolean = false,
    tailQuietMax: Option[Int] = None
) extends Module {
  val io = IO(new Bundle {
    val want = Input(Bool())

    // No word comes out until `want` rises again
    val shut = Output(Bool())

    // From a ClockWatch on the receive clock
    val clockParked = Input(Bool())
    val clockAlive = Input(Bool())

    // To the receive domain, and the synchronized copy back. `parked` isn't
    // synchronized there, so it holds while the gate is open. It rises as the
    // gate shuts, or at the first pause after that if the copy hasn't followed
    // yet.
    val active = Output(Bool())
    val parked = Output(Bool())
    val echo = Input(Bool())

    val tail =
      Option.when(tailQuietMax.isDefined && !bypass)(new MainbandRxTailIO)
  })

  if (bypass) {
    io.active := io.want
    io.parked := false.B
    io.shut := !io.want
  } else {
    val active = RegInit(false.B)
    val parked = RegInit(false.B)
    val echo = Sync3(io.echo)

    // One change at a time, so that a low echo is never an old one. Opening
    // never waits, as the echo is settled by then.
    val activeNext = Mux(parked || echo === active, io.want, active)
    active := activeNext

    // Clock can restart just as the gate moves, with the old level still in
    // Sync3. So the direct path stays until the second sign of life, at least
    // three edges later.
    val moved = active =/= RegNext(active, false.B)
    val signs = RegInit(0.U(2.W))
    when(moved) {
      signs := 0.U
    }.elsewhen(io.clockAlive && signs =/= 2.U) {
      signs := signs + 1.U
    }
    val settled = signs === 2.U && !moved
    val parkedNext = io.clockParked || (parked && !settled)
    parked := parkedNext

    // Needed only while the receive domain's copy may still be high. It falls
    // after each pause in Active, when `open` could glitch.
    val parkedShut = RegInit(false.B)
    when(activeNext) {
      parkedShut := false.B
    }.elsewhen(parkedNext && (active || !settled)) {
      parkedShut := true.B
    }

    io.active := active
    io.parked := parkedShut
    io.tail match {
      case None       => io.shut := !active && (parked || !echo)
      case Some(tail) =>
        // Whatever has started shows in `busy` after three flops and one edge
        // of uncertainty
        val settled = 4
        val busy = Sync3(tail.busy)
        val off = !active && (parked || !echo)
        val waited = RegInit(0.U(log2Ceil(settled + 1).W))
        when(!off) {
          waited := 0.U
        }.elsewhen(waited =/= settled.U) {
          waited := waited + 1.U
        }

        // Counts from when the unit was seen as open, as a restarted clock
        // still looks parked for a few edges
        val isOpen = Sync3(tail.isOpen)
        val quietMax = tailQuietMax.get
        val quiet = RegInit(0.U(log2Ceil(quietMax + 1).W))
        when(!isOpen || io.clockAlive) {
          quiet := 0.U
        }.elsewhen(quiet =/= quietMax.U) {
          quiet := quiet + 1.U
        }
        val rests = isOpen && quiet === quietMax.U

        // Ends by itself, or waits for clock edges unless the unit may be cut.
        // The reset clears the rest.
        val over = !io.want && off && waited === settled.U
        val cleared = RegInit(true.B)
        cleared := !io.want && (cleared ||
          over && (!busy || Mux(isOpen, rests && tail.mayCut, tail.still)))
        tail.clear := cleared
        tail.waits := over && !cleared && rests
        tail.goesOn := over && !cleared && isOpen
        io.shut := cleared && !io.want
    }
  }
}

/** For a receive path that continues after the gate has shut. */
class MainbandRxTailIO extends Bundle {
  // From flops of the receive domain. `isOpen` means that a unit still has to
  // end.
  val busy = Input(Bool())
  val isOpen = Input(Bool())

  // Clock counts as parked
  val still = Input(Bool())

  // Nobody waits for the end of an open unit
  val mayCut = Input(Bool())

  // Open unit has no clock edges to end it
  val waits = Output(Bool())

  // Unit is open behind the shut gate
  val goesOn = Output(Bool())

  // Resets the path, so that a restarted clock brings out nothing old
  val clear = Output(Bool())
}

/** Receive domain's part, called from its clock scope. */
object MainbandRxGate {
  class Device extends Bundle {
    val open = Bool()
    val echo = Bool()
  }

  // Opens without a clock edge, and shuts without one while the clock is
  // parked. The paths through `open` need a false path or a max delay, as they
  // have no destination flop.
  def device(active: Bool, parked: Bool, bypass: Boolean): Device = {
    val d = Wire(new Device)
    if (bypass) {
      d.open := active
      d.echo := active
    } else {
      val late = Sync3(active)
      d.open := active || (!parked && late)
      d.echo := late
    }
    d
  }
}

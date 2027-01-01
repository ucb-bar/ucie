package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common.CrcInjectionRegs
import edu.berkeley.cs.uciedigital.utils._

/** Connects a flit path with the injection, on the transmit clock. */
class CrcInjectionFlitIO extends Bundle {
  val flip = Input(UInt(CrcInjection.mostBits.W))

  // No flit is open after this cycle, so the mask may change
  val free = Output(Bool())

  // Last beat of a flit with a CRC leaves on RDI
  val done = Output(Bool())
}

/** CRC bits that each code of the enable inverts. */
object CrcInjection {
  val mostBits = 3
  def mask(enable: UInt): UInt =
    VecInit(Seq.tabulate(mostBits + 1)(n => ((1 << n) - 1).U(mostBits.W)))(
      enable
    )

  // One bad flit in this many, by the code of the count. The good ones come
  // first.
  val intervals = Seq(1, 8, 16, 64)
  val leftWidth = log2Ceil(intervals.max)
  def goodFlits(count: UInt): UInt =
    VecInit(intervals.map(n => (n - 1).U(leftWidth.W)))(count)
}

/** Breaks CRCs on software's request, to test the remote's check.
  *
  *   - Mask changes only between flits. A replayed flit is good again unless it
  *     is selected itself.
  *   - Setting is stable while the transmit side reads it. A new one is taken
  *     once the old one is off, and starts a new count.
  */
class CrcInjection(bypass: Boolean) extends Module {
  import CrcInjection._

  val io = IO(new Bundle {
    val regs = Input(new CrcInjectionRegs)

    // Link uses a flit format
    val hasFlits = Input(Bool())
    val isRaw = Input(Bool())
    val busy = Output(Bool())

    val txClock = Input(Clock())
    val txReset = Input(Bool())
    val flit = Flipped(new CrcInjectionFlitIO)
  })

  val level = Module(new SettledLevel(bypass = bypass, hasEcho = true))
  level.io.dstClock := io.txClock
  level.io.dstReset := io.txReset

  // One clock later than the echo, as `over` can arrive that late
  val isKnown = level.io.settled && RegNext(level.io.settled, false.B)
  val wasOn = RegInit(false.B)
  wasOn := level.io.cmd || wasOn && !isKnown
  val isOff = level.io.settled && !level.io.cmd && !wasOn
  val held =
    RegEnable(io.regs, 0.U.asTypeOf(new CrcInjectionRegs), isOff)
  val wanted = io.regs.enable =/= 0.U

  // Setting that changes and changes back also counts as new
  val isStale = RegInit(false.B)
  val changed = !wanted || held.asUInt =/= io.regs.asUInt
  isStale := !isOff && (isStale || changed)

  // Single bad flit isn't repeated until software writes again. One still on
  // its way for the old value doesn't count.
  val over = Wire(Bool())
  val ends = !changed && !isStale && wasOn && isKnown &&
    Sync3(over, bypass = bypass)
  val finished = RegInit(false.B)
  val isDone = !changed && (finished || ends)
  finished := isDone
  val goes = wanted && !(isDone && io.regs.count === 0.U)

  // Needs a flit format to begin, continues over the end of a Link, and stops
  // if the next one uses Raw Format
  val running = RegInit(false.B)
  val hasBegun = running || io.hasFlits
  level.io.desired := Mux(
    level.io.settled,
    goes && !changed && !isStale && !io.isRaw && hasBegun &&
      (level.io.cmd || isOff),
    level.io.cmd
  )

  // Low only once no flit can be broken any more
  when(goes && !io.isRaw) {
    running := hasBegun
  }.elsewhen(level.io.settled && (!level.io.cmd || ends)) {
    running := false.B
  }
  io.busy := (running || goes && io.hasFlits) && !io.isRaw

  val txClock = if (bypass) clock else io.txClock
  val txReset: Reset = if (bypass) reset else io.txReset.asAsyncReset
  withClockAndReset(txClock, txReset) {
    val on = RegInit(false.B)
    val isSingle = RegInit(false.B)
    val overReg = RegInit(false.B)
    val goodLeft = RegInit(0.U(leftWidth.W))
    val flip = RegInit(0.U(mostBits.W))

    // Stable while the level is high, so no synchronizer
    when(io.flit.done && on) {
      when(flip =/= 0.U) {
        flip := 0.U
        overReg := isSingle
        goodLeft := goodFlits(held.count)
      }.elsewhen(!overReg) {
        goodLeft := goodLeft - 1.U
        when(goodLeft === 1.U) {
          flip := mask(held.enable)
        }
      }
    }
    when(io.flit.free && level.io.out =/= on) {
      on := level.io.out
      flip := 0.U
      when(level.io.out) {
        isSingle := held.count === 0.U
        overReg := false.B
        goodLeft := goodFlits(held.count)
        flip := Mux(held.count === 0.U, mask(held.enable), 0.U)
      }
    }

    // One clock later, so that `over` never rises after the echo
    over := overReg
    level.io.echo.get := RegNext(on, false.B)
    io.flit.flip := flip
  }
}

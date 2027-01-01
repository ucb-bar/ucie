package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.utils._

/** What the transmit side needs from a received flit. */
class FlitRecord extends Bundle {
  // Remote's Ack or Nak, and its number
  val hasAck = Bool()
  val isNak = Bool()
  val number = UInt(RetryNumber.width.W)

  // Our last good number, and whether a flit is missing
  val good = UInt(RetryNumber.width.W)
  val nak = Bool()
  val ackDue = Bool()
  val inStep = Bool()

  // Changes when the gates have shut, so that older records are ignored
  val epoch = Bool()
}

/** Combines a flit's header with its verdict. */
object FlitRecord {
  def of(
      flit: RetryRules.RxFlit,
      decision: RetryRules.RxDecision,
      good: UInt,
      epoch: Bool
  ): FlitRecord = {
    val r = Wire(new FlitRecord)
    r.hasAck := flit.valid && decision.inStep &&
      flit.command =/= RetryRules.explicitNumber && flit.number =/= 0.U
    r.isNak := flit.command === RetryRules.nak
    r.number := flit.number
    r.good := Mux(decision.take, decision.count, good)
    r.nak := decision.nak
    r.ackDue := decision.ackDue
    r.inStep := decision.inStep
    r.epoch := epoch
    r
  }
}

/** Carries a record of each received flit to the transmit side, where Retry
  * runs.
  *
  * It is written with the flit's last beat, as no further edge may follow.
  * There is no ready, as the source couldn't see it with its clock stopped. So
  * it needs more places than flits can end before the transmit side reads them.
  */
class FlitRecordQueue(bypass: Boolean) extends Module {
  val places = 16

  // Edge of the source takes up to four of ours to arrive, and reading
  // continues meanwhile. So an overwritten record has at least this many ahead
  // of it.
  val aheadIfLost = places - 4

  val io = IO(new Bundle {
    val srcClock = Input(Clock())
    val srcReset = Input(Bool())
    val in = Flipped(Valid(new FlitRecord))
    val out = Valid(new FlitRecord)

    // Source was too fast, and a record may be lost
    val overflow = Output(Bool())
  })

  if (bypass) {
    io.out.valid := RegNext(io.in.valid, false.B)
    io.out.bits := RegEnable(io.in.bits, io.in.valid)
    io.overflow := false.B
  } else {
    // One extra bit distinguishes full from empty, and the other detects a
    // second overrun
    val placeWidth = log2Ceil(places)
    val pointerWidth = placeWidth + 2
    def gray(n: UInt): UInt = n ^ (n >> 1)
    def binary(g: UInt): UInt =
      VecInit(Seq.tabulate(pointerWidth)(i => (g >> i).xorR)).asUInt

    val (records, written) =
      withClockAndReset(io.srcClock, io.srcReset.asAsyncReset) {
        val records = Reg(Vec(places, new FlitRecord))
        val write = RegInit(0.U(pointerWidth.W))
        val written = RegInit(0.U(pointerWidth.W))
        when(io.in.valid) {
          records(write(placeWidth - 1, 0)) := io.in.bits
          write := write + 1.U
          written := gray(write + 1.U)
        }
        (records, written)
      }

    // Gray code, so a value reads as itself or as the one before
    val seen = Sync3.word(written)
    val read = RegInit(0.U(pointerWidth.W))
    val some = seen =/= gray(read)
    when(some) {
      read := read + 1.U
    }

    // Late bit can make `seen` older than `read`, which isn't a large
    // distance
    val ahead = binary(seen) - read
    val isFull = ahead >= aheadIfLost.U && !ahead(pointerWidth - 1, 3).andR
    io.overflow := isFull && !RegNext(isFull, false.B)

    io.out.valid := RegNext(some, false.B)
    io.out.bits := RegEnable(records(read(placeWidth - 1, 0)), some)
  }
}

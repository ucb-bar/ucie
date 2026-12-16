package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._

// Timing of a real UCIe link, for modeling it on a UciePacketIO. See
// docs/ucie-link-model.md.

// The path the real link's frames take, which sets its frame rate
sealed trait UcieLinkMode
object UcieLinkMode {
  case object Controller extends UcieLinkMode // controllerSel = ucie
  case object MainbandTL extends UcieLinkMode // mainbandMode = tl
}

case class UcieLinkModelParams(
    mode: UcieLinkMode = UcieLinkMode.Controller,
    laneRateGTs: Double = 16.0,
    fSbusMHz: Double = 1000.0, // The dies' link clock
    linkLatency: Int = 83, // One-way, in fSbusMHz cycles; measured at 16 GT/s
    sidebandMHz: Double = 800.0, // The controller's clock
    bypass: Boolean = false // One frame per cycle
) {
  require(laneRateGTs > 0 && fSbusMHz > 0 && sidebandMHz > 0)
  require(linkLatency >= 0, s"linkLatency must be non-negative: $linkLatency")
  // Faster than this, `txDivClk` outruns the sideband clock and the controller
  // overflows `rxUcieFifo`.
  require(
    mode != UcieLinkMode.Controller || txDivClkMHz <= sidebandMHz,
    s"$laneRateGTs GT/s is too fast for the controller: txDivClk " +
      s"($txDivClkMHz MHz) must not exceed the sideband clock ($sidebandMHz MHz)"
  )

  def txDivClkMHz: Double = laneRateGTs * 1000.0 / 32

  def fLimitMHz: Double = mode match {
    case UcieLinkMode.Controller => math.min(sidebandMHz, txDivClkMHz)
    case UcieLinkMode.MainbandTL => txDivClkMHz
  }

  def framesPerCycle: Double =
    if (bypass) 1.0 else math.min(1.0, fLimitMHz / fSbusMHz)

  def latencyCycles: Int = linkLatency
}

// Limits a sender to framesPerCycle frames per cycle. An idle link can't save up a burst.
class UcieTokenBucket(framesPerCycle: Double, fracBits: Int = 16)
    extends Module {
  require(framesPerCycle > 0 && framesPerCycle <= 1)
  val io = IO(new Bundle {
    val fire = Input(Bool())
    val ready = Output(Bool())
  })

  val one = BigInt(1) << fracBits
  val inc = BigInt(math.round(framesPerCycle * one.toDouble))
  require(inc > 0, s"framesPerCycle $framesPerCycle rounds to 0")

  // Below one frame plus one cycle's fill, so under two frames. Starts full, so
  // the first frame goes out right away.
  val level = RegInit(one.U((fracBits + 1).W))
  io.ready := level >= one.U
  when(io.fire) {
    level := level - one.U + inc.U
  }.elsewhen(io.ready) {
    level := one.U
  }.otherwise {
    level := level + inc.U
  }
}

object UcieLinkModel {

  // Rate-limits io's sends. Call it after `connect`, which leaves txReady high.
  def apply(io: UciePacketIO, params: UcieLinkModelParams): Unit = {
    if (params.framesPerCycle >= 1.0) {
      io.txReady := true.B
    } else {
      val bucket = withClockAndReset(io.clock, io.reset) {
        Module(new UcieTokenBucket(params.framesPerCycle))
      }
      bucket.io.fire := io.tx.valid
      io.txReady := bucket.io.ready
    }
  }

  // Joins two dies' links with the model's rate and latency. RTL sim only; one clock.
  def connect(
      a: UciePacketIO,
      b: UciePacketIO,
      params: UcieLinkModelParams
  ): Unit = {
    Seq(a, b).foreach(apply(_, params))
    withClockAndReset(a.clock, a.reset) {
      for ((from, to) <- Seq((a, b), (b, a))) {
        to.rx := ShiftRegister(
          from.tx,
          params.latencyCycles,
          0.U.asTypeOf(from.tx),
          true.B
        )
      }
    }
  }
}

// The controller's RX crossing from a slower clock: frames land only on that clock's edges
class UcieRxCrossingModel(
    frameBits: Int,
    ratio: Double,
    depth: Int = 4,
    fracBits: Int = 16
) extends Module {
  require(ratio > 0 && ratio <= 1)
  val io = IO(new Bundle {
    val in = Flipped(Valid(UInt(frameBits.W)))
    val out = Valid(UInt(frameBits.W))
  })
  val one = BigInt(1) << fracBits
  val inc = BigInt(math.round(ratio * one.toDouble))
  val phase = RegInit(0.U((fracBits + 1).W))
  val next = phase +& inc.U
  val edge = next >= one.U
  phase := Mux(edge, next - one.U, next)

  val q = Module(new Queue(UInt(frameBits.W), depth))
  q.io.enq.valid := io.in.valid
  q.io.enq.bits := io.in.bits
  assert(!io.in.valid || q.io.enq.ready, "UcieRxCrossingModel overflow")
  q.io.deq.ready := edge
  io.out.valid := q.io.deq.valid && edge
  io.out.bits := q.io.deq.bits
}

object UcieRxCrossingModel {
  def apply(in: Valid[UInt], ratio: Double): Valid[UInt] = {
    val c = Module(new UcieRxCrossingModel(in.bits.getWidth, ratio))
    c.io.in := in
    c.io.out
  }
}

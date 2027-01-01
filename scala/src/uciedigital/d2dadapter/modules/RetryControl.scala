package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.UcieTiming

/** Times of Retry, in clock cycles. */
object RetryTiming {
  // Transmit clock cycles for 256 bytes on the Lanes in use
  def flitTime(laneCount: UInt, nBytes: Int, ratio: Int): UInt = {
    val lanes = Seq(
      LinkWidth.x4 -> 4,
      LinkWidth.x8 -> 8,
      LinkWidth.x16 -> 16,
      LinkWidth.x32 -> 32,
      LinkWidth.x64 -> 64,
      LinkWidth.x128 -> 128,
      LinkWidth.x256 -> 256
    )
    val fullLanes = 8 * nBytes / ratio
    val choices = lanes.collect {
      case (code, active) if active <= fullLanes =>
        (laneCount === code.asUInt) ->
          (8 * Flit256B.bytes / (active * ratio))
            .max(1)
            .U(
              RetryTx.flitTimeWidth.W
            )
    }
    MuxCase(choices.head._2, choices)
  }

  // cycles = ns * GT/s / ratio. All rates are multiples of 4 GT/s.
  def cycles(ns: UInt, speed: UInt, ratio: Int): UInt = {
    val byRate = SpeedMode.all.zip(SpeedMode.gtsPerCode).map {
      case (mode, gts) => (speed === SpeedMode.toPin(mode)) -> ns * gts.U
    }
    val wide = Mux1H(byRate) +& (ratio - 1).U
    val count = (wide >> log2Ceil(ratio)).asUInt
    val most = Fill(RetryTx.latencyWidth, 1.U(1.W))
    Mux(count > most, most, count)(RetryTx.latencyWidth - 1, 0)
  }
}

/** Part of Retry on the control clock.
  *
  * It resets the sequence numbers for each Link and keeps the transmit side
  * open until everything is acknowledged. Errors that a replay can't solve lead
  * to a Retrain or a timeout.
  */
class RetryControl(nBytes: Int, ratio: Int, has68B: Boolean = false)
    extends Module {
  val io = IO(new Bundle {
    val on = Input(Bool())
    val regs = Input(new RetryRegs(has68B))
    val timeoutCycles = Input(UInt(UcieTiming.timerWidth.W))

    val rdiActive = Input(Bool())
    val rdiReset = Input(Bool())
    val speed = Input(UInt(SpeedMode.pinWidth.W))
    val laneCount = Input(LinkWidth())

    // Both sides are Active, and the Link isn't about to end
    val linkUp = Input(Bool())

    val allShut = Input(Bool())

    // LSM stops the transmit side. `forDown` leaves time for the last Acks.
    val halt = Input(Bool())
    val forDown = Input(Bool())
    val remoteDone = Input(Bool())

    // Transmit side stays open despite the halt
    val drains = Output(Bool())

    // All our flits are acknowledged, or the time for that is over
    val drained = Output(Bool())

    val mainband = Flipped(new D2DMainbandRetryIO(has68B))

    // Numbers are being reset, so no gate may open
    val busy = Output(Bool())
    val retrain = Output(Bool())
    val ackTimeout = Output(Bool())
  })

  // RDI may leave Reset before all gates are shut
  val owed = RegInit(true.B)
  val clear = RegInit(true.B)
  owed := io.rdiReset || (owed && !clear)
  clear := owed && io.allShut
  io.mainband.clear := clear
  io.busy := owed || clear || RegNext(clear, true.B)

  io.mainband.on := io.on
  io.mainband.settings.flitTime :=
    RetryTiming.flitTime(io.laneCount.asUInt, nBytes, ratio)
  io.mainband.settings.ignoreTime :=
    RetryTiming.cycles(io.regs.ignoreNs, io.speed, ratio)

  io.mainband.settings.fillNops.zip(io.regs.fillNops).foreach {
    case (setting, reg) => setting := reg
  }

  // Until both sides are ready, our flits only answer the remote's
  io.mainband.mayStart := io.linkUp
  io.mainband.payloadOpen := io.linkUp && !io.halt

  // Waits for the last Acks before a down state. The Link ends in any case, so
  // this only gives open flits a chance. The remote may still need Acks after
  // ours are complete. The gate doesn't open again within one halt.
  val drained = RegInit(false.B)
  val over = RegInit(false.B)
  val drains =
    io.on && io.halt && io.forDown && io.linkUp && !over
  val timer = PhyTimers.cyclesWaited(drains && !drained)
  when(!io.halt) {
    drained := false.B
    over := false.B
  }.otherwise {
    when(!drains || io.mainband.quiet || timer >= io.regs.drainCycles) {
      drained := true.B
    }
    when(!drains || (drained && io.remoteDone)) {
      over := true.B
    }
  }
  io.drains := drains
  io.drained := drained

  val retrain = RegInit(false.B)
  when(!io.rdiActive) {
    retrain := false.B
  }.elsewhen(
    io.mainband.events.outOfTries || io.mainband.events.handshakeFailed ||
      io.mainband.lostWord
  ) {
    retrain := true.B
  }
  io.retrain := retrain

  // For a remote that sends nothing at all. It pauses outside Active, or
  // repeated Retrains would prevent it forever.
  val owesNone = !io.on || io.rdiReset || !io.mainband.waitsForAck ||
    io.mainband.events.answered
  val waits = !owesNone && io.rdiActive
  io.ackTimeout := waits && PhyTimers.expired(
    PhyTimers.cyclesCounted(waits, restart = owesNone),
    io.timeoutCycles
  )
}

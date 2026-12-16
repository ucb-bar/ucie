/*
  Clock crossings between the training state machines (control clock) and the
  pattern writer (txDivClk) and reader (rxDivClk)
 */

package edu.berkeley.cs.uciedigital.logphy

import edu.berkeley.cs.uciedigital.utils._
import chisel3._
import chisel3.util.{log2Ceil, Fill}

// txDivClk can be parked, so arming has no ack. Completion does.
class PatternWriterCrossIO extends Bundle {
  val armToggle = Output(Bool())
  val reqBits = Output(new PatternWriterReq)
  val completeToggle = Input(Bool())
  val completeAckToggle = Output(Bool())
}

// rxDivClk stops between bursts, so nothing here waits on an ack from it.
class PatternReaderCrossIO(numMbLanes: Int) extends Bundle {
  val armToggle = Output(Bool())
  val reqBits = Output(new PatternReaderReq)
  val doneToggle = Output(Bool())
  val remoteFuncLanes = Output(UInt(3.W))
  val rxParked = Output(Bool())
  val aliveEcho = Output(Bool())
  val verdictPerLane = Input(UInt(numMbLanes.W))
  val verdictAggregate = Input(Bool())
  val served = Input(Bool())
  val finished = Input(Bool())
  val alive = Input(Bool())
}

class PatternWriterCrossHost(bypass: Boolean = false) extends Module {
  val io = IO(new Bundle {
    val engine = new PatternWriterIO
    val cross = new PatternWriterCrossIO
  })

  val armed = RegInit(false.B)
  val armToggle = RegInit(false.B)
  val reqBits = RegInit(0.U.asTypeOf(new PatternWriterReq))

  io.engine.req.ready := !armed
  when(io.engine.req.fire) {
    armed := true.B
    armToggle := !armToggle
    reqBits := io.engine.req.bits
  }

  io.cross.armToggle := armToggle
  io.cross.reqBits := reqBits

  val completeSink = Module(new TogglePulseSink(bypass))
  completeSink.io.reqToggle := io.cross.completeToggle
  io.cross.completeAckToggle := completeSink.io.ackToggle
  io.engine.resp.complete := completeSink.io.pulse
  when(completeSink.io.pulse) {
    armed := false.B
  }
}

class PatternReaderCrossHost(afeParams: AfeParams, bypass: Boolean = false)
    extends Module {
  val numMbLanes = afeParams.mbLanes
  val io = IO(new Bundle {
    val engine = new PatternReaderIO(numMbLanes)
    val cross = new PatternReaderCrossIO(numMbLanes)
    val ltsmInReset = Input(Bool())
  })

  // ===========================================================================
  // Window
  // ===========================================================================
  val armed = RegInit(false.B)
  val armToggle = RegInit(false.B)
  val reqBits = RegInit(0.U.asTypeOf(new PatternReaderReq))

  // A requester can drop done without reading the verdict, which closes the
  // window. LTSM reset closes it too, and stands in for the missing done.
  val doneSeen = RegInit(false.B)

  io.engine.req.ready := !armed
  when(armed && io.engine.done) {
    doneSeen := true.B
  }

  when(io.engine.resp.fire) {
    armed := false.B
    doneSeen := false.B
  }
  when(doneSeen && !io.engine.done) {
    armed := false.B
    doneSeen := false.B
  }
  when(io.ltsmInReset) {
    armed := false.B
    doneSeen := false.B
  }
  when(io.engine.req.fire) {
    armed := true.B
    doneSeen := false.B
    armToggle := !armToggle
    reqBits := io.engine.req.bits
  }

  // done can be a one cycle pulse, so it crosses as a toggle. It flips once
  // per window, so matching armToggle means the window is closed.
  val doneToggle = RegInit(false.B)
  when(armed && !doneSeen && (io.engine.done || io.ltsmInReset)) {
    doneToggle := !doneToggle
  }

  io.cross.armToggle := armToggle
  io.cross.reqBits := reqBits
  io.cross.doneToggle := doneToggle

  // Flopped, since a parked device reads it raw
  io.cross.remoteFuncLanes :=
    (if (bypass) io.engine.remoteFuncLanes
     else RegNext(io.engine.remoteFuncLanes, 0.U))

  // ===========================================================================
  // Parked clock
  // ===========================================================================
  // The device flips alive each time we echo its last flip, so we see every
  // flip at any clock ratio. No flip for 3 x serRatio cycles means rxDivClk
  // is parked. That timeout covers a round trip at 4 GT/s, the slowest rate.
  val aliveSync = if (bypass) false.B else Sync3(io.cross.alive)
  io.cross.aliveEcho := aliveSync

  val rxParked =
    if (bypass) false.B
    else {
      val change = aliveSync =/= RegNext(aliveSync, false.B)
      val quietMax = 3 * afeParams.mbSerializerRatio
      val quiet = RegInit(0.U(log2Ceil(quietMax + 1).W))
      val parked = RegInit(false.B)
      val oneChange = RegInit(false.B)
      when(change) {
        quiet := 0.U
      }.elsewhen(quiet =/= quietMax.U) {
        quiet := quiet + 1.U
      }

      // Wait for a second flip, so the device's Sync3s are fresh before it
      // leaves the raw path
      when(change) {
        oneChange := true.B
        when(oneChange) { parked := false.B }
      }.elsewhen(quiet === quietMax.U) {
        parked := true.B
        oneChange := false.B
      }
      parked
    }
  io.cross.rxParked := rxParked

  // ===========================================================================
  // Verdict
  // ===========================================================================
  io.engine.resp.valid := armed && io.engine.done

  // A window the reader never started reads as a fail
  val started =
    if (bypass) true.B
    else {
      val servedSync = Sync3(io.cross.served)
      val servedPrev = RegNext(servedSync, false.B)

      // If served already matches the new arm toggle, the reader never
      // started the last window, so wait for two flips instead of one.
      val flips = RegInit(0.U(2.W))
      val needTwo = RegInit(false.B)
      when(io.engine.req.fire) {
        flips := 0.U
        needTwo := servedSync =/= armToggle
      }.elsewhen(servedSync =/= servedPrev && flips =/= 2.U) {
        flips := flips + 1.U
      }
      servedSync === armToggle && flips >= Mux(needTwo, 2.U, 1.U)
    }

  // The device marks a run finished with its window's parity, so a run left
  // over from an earlier window can't pass for this one's. With rxDivClk
  // parked the counts can't move, so take them as they are.
  val finishedSync = Sync3(io.cross.finished, false.B, bypass)
  val finalNow =
    (started && finishedSync === armToggle) || (doneSeen && rxParked)

  // A restart moves served and finished on one edge, and either Sync3 can
  // land a cycle late. Two cycles in a row rules that out, and gives the
  // lane Sync3s time to catch up.
  val finalSeen = RegNext(finalNow && !io.engine.req.fire, false.B)
  val verdictFinal = RegInit(false.B)
  when(finalNow && finalSeen) {
    verdictFinal := true.B
  }
  when(io.engine.req.fire) {
    verdictFinal := false.B
  }
  io.engine.verdictFinal := verdictFinal

  // The verdict bits are flops in the reader, so a per-bit Sync3 is fine.
  // They hold once final, since a parked reader can still start later.
  val lanes = Sync3.word(io.cross.verdictPerLane, bypass) &
    Fill(numMbLanes, started)
  val aggregate = Sync3(io.cross.verdictAggregate, false.B, bypass) && started
  val heldLanes = RegInit(0.U(numMbLanes.W))
  val heldAggregate = RegInit(false.B)
  when(!verdictFinal) {
    heldLanes := lanes
    heldAggregate := aggregate
  }
  io.engine.resp.bits.perLaneStatusBits :=
    VecInit(Mux(verdictFinal, heldLanes, lanes).asBools)
  io.engine.resp.bits.aggregateStatus :=
    Mux(verdictFinal, heldAggregate, aggregate)
}

class PatternWriterCrossDevice(bypass: Boolean = false) extends Module {
  val io = IO(new Bundle {
    val cross = Flipped(new PatternWriterCrossIO)
    val engine = Flipped(new PatternWriterIO)
  })

  val armSync = Sync3(io.cross.armToggle, false.B, bypass)
  val lastServed = RegInit(false.B)
  when(io.engine.req.fire) {
    lastServed := armSync
  }

  io.engine.req.valid := armSync =/= lastServed
  io.engine.req.bits := io.cross.reqBits

  val completeSource = Module(new TogglePulseSource(bypass))
  completeSource.io.pulse := io.engine.resp.complete
  completeSource.io.ackToggle := io.cross.completeAckToggle
  io.cross.completeToggle := completeSource.io.reqToggle
}

class PatternReaderCrossDevice(numMbLanes: Int, bypass: Boolean = false)
    extends Module {
  val io = IO(new Bundle {
    val cross = Flipped(new PatternReaderCrossIO(numMbLanes))
    val engine = Flipped(new PatternReaderIO(numMbLanes))
  })

  // Raw while parked, so the first edge of a burst already sees the arming.
  def level(x: Bool): Bool = Sync3.parkable(x, io.cross.rxParked, bypass)

  // The lane map can move on the edge the host arms, and either Sync3 can
  // land a cycle late, so the arming takes one more flop than the lane map
  // and never starts a window on the old one.
  val armIn =
    if (bypass) io.cross.armToggle
    else
      Mux(
        io.cross.rxParked,
        io.cross.armToggle,
        RegNext(Sync3(io.cross.armToggle), false.B)
      )
  val lastServed = RegInit(false.B)
  val newWindow = armIn =/= lastServed

  io.engine.req.valid := newWindow

  // Stable from one arming to the next. False path.
  io.engine.req.bits := io.cross.reqBits

  // The window is closed once doneToggle catches up with its arming. Hold
  // done until the reader takes it.
  val doneIn = level(io.cross.doneToggle)
  val doneTaken = RegInit(true.B)
  val donePending = doneIn === lastServed && !doneTaken
  io.engine.done := donePending && !newWindow
  when(newWindow) {
    lastServed := armIn
    doneTaken := false.B
  }.elsewhen(donePending && io.engine.req.ready) {
    doneTaken := true.B
  }
  io.engine.remoteFuncLanes :=
    VecInit(io.cross.remoteFuncLanes.asBools.map(level)).asUInt

  // The host reads the verdict through the crossing, not this handshake
  io.engine.resp.ready := true.B

  io.cross.verdictPerLane := io.engine.resp.bits.perLaneStatusBits.asUInt
  io.cross.verdictAggregate := io.engine.resp.bits.aggregateStatus

  // finished takes the window's parity on the edge the reader goes final,
  // and the other parity on a start. served moves on the start edge too, so
  // the host sees a start even if rxDivClk parks right after it.
  val finished = RegInit(false.B)
  val detecting = !io.engine.req.ready && !io.engine.resp.valid
  when(newWindow) {
    finished := !armIn
  }.elsewhen(io.engine.done && detecting) {
    finished := lastServed
  }
  io.cross.finished := finished
  io.cross.served := lastServed
  io.cross.alive :=
    (if (bypass) false.B
     else {
       val alive = RegInit(false.B)
       when(Sync3(io.cross.aliveEcho) === alive) {
         alive := !alive
       }
       alive
     })
}

package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util.{Fill, log2Ceil}
import edu.berkeley.cs.uciedigital.config.{AfeParams, UcieTiming}
import edu.berkeley.cs.uciedigital.utils._

/** Signals between the two halves of the writer's crossing. txDivClk can be
  * parked, so only the completion has an acknowledge, not the start.
  */
class PatternWriterCrossIO extends Bundle {
  val armToggle = Output(Bool())
  val reqBits = Output(new PatternWriterReq)
  val completeToggle = Input(Bool())
  val completeAckToggle = Output(Bool())

  // Ends the current run. Holds until the device answers with `stopped`.
  val stop = Output(Bool())
  val stopped = Input(Bool())

  // Burst or its postamble may still be on its way out of the PHY
  val sending = Input(Bool())
}

/** How the control clock detects that rxDivClk has stopped. */
object PatternReaderCross {
  // Gray coded, as each bit can arrive a cycle late. Six bits allow up to
  // eleven edges in one control clock, as at 64 GT/s with words of 8 UI.
  val stirBits = 6

  // Cycles until an unchanged count means a stopped clock. Covers the slowest
  // word, at 4 GT/s, and edges that hide each other at the top rate.
  def stillAfter(serRatio: Int): Int =
    math.max(5, UcieTiming.slowestWordCycles(serRatio))
}

/** Signals between the two halves of the reader's crossing. rxDivClk stops
  * between bursts, so nothing here waits for an acknowledge from it.
  */
class PatternReaderCrossIO(numMbLanes: Int) extends Bundle {
  val armToggle = Output(Bool())
  val reqBits = Output(new PatternReaderReq)

  // Transferred with the request, as a parked rxDivClk has no edge for a Sync3
  val wordsInPhy = Output(UInt(AfeParams.wordsInPhyWidth.W))
  val doneToggle = Output(Bool())
  val remoteFuncLanes = Output(UInt(3.W))

  // Makes the device read `rawArm` and `rawFuncLanes` without synchronizers,
  // and `rawEcho` shows when it does. Both change only while rxDivClk is parked
  // and no restart is near.
  val readRaw = Output(Bool())
  val rawArm = Output(Bool())
  val rawFuncLanes = Output(UInt(3.W))
  val rawEcho = Input(Bool())
  val aliveEcho = Output(Bool())
  val verdictPerLane = Input(UInt(numMbLanes.W))
  val verdictAggregate = Input(Bool())
  val verdictValid = Input(Bool())

  // Gray coded count of the edges that could change the result
  val stirs = Input(UInt(PatternReaderCross.stirBits.W))
  val served = Input(Bool())
  val alive = Input(Bool())
}

/** Writer's crossing on the control clock. Each request starts the pattern
  * writer once and has one answer, unless RESET ends the run.
  */
class PatternWriterCrossHost(bypass: Boolean = false) extends Module {
  val io = IO(new Bundle {
    val engine = new PatternWriterIO
    val cross = new PatternWriterCrossIO
    val ltsmInReset = Input(Bool())

    val stopping = Output(Bool())

    // Until the PHY has sent the last word and postamble, after `complete`
    val sending = Output(Bool())
  })

  val armed = RegInit(false.B)
  val armToggle = RegInit(false.B)
  val reqBits = RegInit(0.U.asTypeOf(new PatternWriterReq))

  // LTSM's reset doesn't reach the writer, so RESET stops it after every
  // run. Otherwise the next REPAIRCLK would take the end of an old run for its
  // own, or send an old postamble. A stopped run never completes, and requests
  // wait until the stop is over.
  val ranSinceStop = RegInit(false.B)
  val stop = RegInit(false.B)
  val stopped = Sync3(io.cross.stopped, false.B, bypass)
  val stopping = stop || stopped
  io.cross.stop := stop
  io.stopping := stopping
  io.sending := armed || Sync3(io.cross.sending, false.B, bypass)

  io.engine.req.ready := !armed && !stopping
  when(io.engine.req.fire) {
    armed := true.B
    ranSinceStop := true.B
    armToggle := !armToggle
    reqBits := io.engine.req.bits
  }

  io.cross.armToggle := armToggle
  io.cross.reqBits := reqBits

  val completeSink = Module(new TogglePulseSink(bypass))
  completeSink.io.reqToggle := io.cross.completeToggle
  io.cross.completeAckToggle := completeSink.io.ackToggle
  io.engine.resp.complete := completeSink.io.pulse && !stopping
  when(completeSink.io.pulse) {
    armed := false.B
  }

  when(stop && stopped) {
    stop := false.B
    armed := false.B
    ranSinceStop := false.B
  }.elsewhen(io.ltsmInReset && ranSinceStop) {
    stop := true.B
  }
}

/** Reader's crossing on the control clock. It also provides the result.
  *
  * rxDivClk can park or restart at any time:
  *
  *   - Start is a toggle, and the device serves it if it differs from the last
  *     one. With a running clock it crosses through a Sync3. A parked one may
  *     bring the first word with its first edge, so the device then reads
  *     stable copies without a synchronizer (`readRaw`).
  *   - `ready` follows once the device will see the first word, and only then
  *     may the remote start its clock. The training handshakes ensure this, or
  *     the device could sample a request that is still changing.
  *   - Result is sampled here, once no edge can change it any more.
  *
  * RESET ends every open test.
  */
class PatternReaderCrossHost(afeParams: AfeParams, bypass: Boolean = false)
    extends Module {
  val numMbLanes = afeParams.mbLanes
  val io = IO(new Bundle {
    val engine = new PatternReaderIO(numMbLanes)
    val cross = new PatternReaderCrossIO(numMbLanes)
    val ltsmInReset = Input(Bool())

    // Source of rxDivClk changes. It may start from the next clock on.
    val clockMoves = Input(Bool())

    // Words that the PHY can still hold after the remote's clock has stopped
    val wordsInPhy = Input(UInt(AfeParams.wordsInPhyWidth.W))

    // `rxAlive` is a pulse for each round trip over rxDivClk, and `rxParked` is
    // high once there has been none for long enough
    val rxAlive = Output(Bool())
    val rxParked = Output(Bool())
  })
  require(
    bypass || afeParams.mbSerializerRatio >= 8,
    "the edge count is too short for more than eleven rxDivClk edges a clock"
  )

  // Window is one test, from its request to its `done`
  val armed = RegInit(false.B)
  val opening = RegInit(false.B)
  val armToggle = RegInit(false.B)
  val reqBits = RegInit(0.U.asTypeOf(new PatternReaderReq))
  val wordsInPhy = RegInit(0.U(AfeParams.wordsInPhyWidth.W))
  io.cross.wordsInPhy := wordsInPhy

  // Window closes as `done` falls, even if nobody read the result. RESET
  // also closes it, in place of a `done`.
  val doneSeen = RegInit(false.B)

  // After a change of its source, rxDivClk first has to show that it runs or is
  // parked. Its first edge could serve an old window, mistaken for the new one.
  val clockUnsure = RegInit(false.B)
  val clockKnown = WireDefault(true.B)
  clockUnsure := io.clockMoves || clockUnsure && !clockKnown

  // Values that the device reads without synchronizers may not change while
  // rxDivClk runs, so a request waits until it no longer reads them
  val mayMove = WireDefault(true.B)

  val take = io.engine.req.valid && !armed && !io.clockMoves &&
    !clockUnsure && mayMove

  // Requester left before `ready`, which also closes the window
  val gaveUp = opening && !io.engine.req.valid

  when(armed && io.engine.done) {
    doneSeen := true.B
  }
  when(io.engine.req.ready) {
    opening := false.B
  }

  when(io.engine.resp.fire) {
    armed := false.B
    doneSeen := false.B
  }
  when(doneSeen && !io.engine.done) {
    armed := false.B
    doneSeen := false.B
  }
  when(gaveUp || io.ltsmInReset) {
    armed := false.B
    opening := false.B
    doneSeen := false.B
  }
  when(take) {
    armed := true.B
    opening := (!bypass).B
    doneSeen := false.B
    reqBits := io.engine.req.bits
    wordsInPhy := io.wordsInPhy
  }

  // Start toggles two cycles after the request is taken. A device without
  // synchronizers then reads a stable request and Lane map.
  val armSoon = RegNext(take, false.B)
  val armNow = RegNext(armSoon, false.B)

  // If rxDivClk never ran, the last toggle is still unserved, and another one
  // would cancel it. So it is used again, and `doneToggle` flips back to open
  // the window. A burst and a request are at least 64 cycles apart, so `served`
  // has crossed.
  val servedSync = if (bypass) io.cross.served else Sync3(io.cross.served)
  val lastUnserved = if (bypass) false.B else servedSync =/= armToggle

  // No toggle with a new clock, for a request that was withdrawn just before
  val reuse = lastUnserved || io.clockMoves
  val armNext = armToggle ^ (armNow && !reuse)
  armToggle := armNext

  // Toggle, as `done` can last one cycle. The window is closed while it
  // equals `armToggle`.
  val doneToggle = RegInit(false.B)
  val doneNow = armed && !doneSeen &&
    (io.engine.done || io.ltsmInReset || gaveUp)
  doneToggle := doneToggle ^ doneNow ^ (armNow && reuse)

  io.cross.armToggle := armToggle
  io.cross.reqBits := reqBits
  io.cross.doneToggle := doneToggle

  // From a flop, as it crosses to another clock
  io.cross.remoteFuncLanes :=
    (if (bypass) io.engine.remoteFuncLanes
     else RegNext(io.engine.remoteFuncLanes, 0.U))

  // ===========================================================================
  // Parked clock
  // ===========================================================================
  // The device toggles `alive` after each echo, so no toggle is missed at any
  // clock ratio. None for `quietMax` cycles means that rxDivClk is parked.
  val aliveSync = if (bypass) false.B else Sync3(io.cross.alive)
  io.cross.aliveEcho := aliveSync
  io.rxAlive := false.B

  val rxParked =
    if (bypass) false.B
    else {
      val change = aliveSync =/= RegNext(aliveSync, false.B)
      io.rxAlive := change
      val quietMax =
        UcieTiming.parkedAfterCycles(afeParams.mbSerializerRatio)
      val quiet = RegInit(0.U(log2Ceil(quietMax + 1).W))
      val parked = RegInit(false.B)
      val oneChange = RegInit(false.B)
      when(change) {
        quiet := 0.U
      }.elsewhen(quiet =/= quietMax.U) {
        quiet := quiet + 1.U
      }

      // Two toggles show that rxDivClk runs. The first may have been on its
      // way, but the second takes three device edges, so the synchronizers hold
      // no old start, which would open a false window.
      val crossMoved = RegNext(armNow, false.B)
      when(change) {
        oneChange := true.B
        when(oneChange && !crossMoved) { parked := false.B }
      }.elsewhen(quiet === quietMax.U) {
        parked := true.B
        oneChange := false.B
      }

      // New start restarts this. A new Lane map doesn't, or the LTSM could
      // make a running clock look parked, and the start would skip its
      // synchronizer. The map changes only between windows or two cycles before
      // a start.
      when(crossMoved) { oneChange := false.B }

      // Changed clock runs after two toggles, once it has served the last
      // start. Without a toggle for `quietMax` cycles it is parked.
      val runs = RegInit(false.B)
      when(change && oneChange) { runs := true.B }
      clockKnown := runs && !lastUnserved || quiet === quietMax.U

      // `parked` selects how the device reads the start, so it holds while the
      // clock may start
      when(io.clockMoves) {
        quiet := 0.U
        oneChange := false.B
        runs := false.B
        parked := parked
      }
      parked
    }
  io.rxParked := rxParked

  // Ready once a running clock has served the start. A parked one reads it on
  // its first edge, so there it only has to be stable.
  val armOut = opening && !armSoon && !armNow
  val readRaw =
    if (bypass) {
      io.cross.rawArm := false.B
      io.cross.rawFuncLanes := 0.U
      false.B
    } else {
      // Selected before the start toggles, or if the clock parks without
      // serving it. Never after `ready`, as the clock may run from then on.
      val raw = RegInit(true.B)
      val rawNext = rxParked && (raw || armSoon || armOut && lastUnserved)
      raw := rawNext

      // Copies that rest while the clock runs, as synthesis may build a
      // multiplexer that lets its other input through. If the clock runs again
      // before the start toggles, the start comes only through the
      // synchronizer.
      val rawArm = RegInit(false.B)
      val rawFuncLanes = RegInit(0.U(3.W))
      when(rawNext) {
        rawArm := armNext
        rawFuncLanes := io.engine.remoteFuncLanes
      }
      io.cross.rawArm := rawArm
      io.cross.rawFuncLanes := rawFuncLanes
      raw
    }
  io.cross.readRaw := readRaw
  val rawSync = if (bypass) false.B else Sync3(io.cross.rawEcho, true.B)
  mayMove := !rawSync || rxParked

  val listening = !lastUnserved || readRaw
  io.engine.req.ready := (if (bypass) !armed else armOut && listening)

  // ===========================================================================
  // Verdict
  // ===========================================================================
  io.engine.resp.valid := armed && io.engine.done

  // Window that the reader never started fails. One toggle serves each
  // window, its own or an older one that wasn't served.
  val started =
    if (bypass) true.B
    else {
      val servedPrev = RegNext(servedSync, false.B)
      val flipped = RegInit(false.B)
      when(take) {
        flipped := false.B
      }.elsewhen(servedSync =/= servedPrev) {
        flipped := true.B
      }
      servedSync === armToggle && flipped
    }

  // Sample can be wrong while the reader's logic changes. It counts only if
  // `stirs`, `readRaw` (which selects the Lane map) and `served` stood still
  // around it, so the last word needs no further edge.
  val stirs = Sync3.word(io.cross.stirs, bypass)
  val stirred = stirs =/= RegNext(stirs, 0.U) ||
    rawSync =/= RegNext(rawSync, true.B) ||
    started =/= RegNext(started, false.B)

  // Long enough that the sample left the reader after `done`
  val sampleAt = 5
  val finalAt = sampleAt +
    PatternReaderCross.stillAfter(afeParams.mbSerializerRatio)
  val still = RegInit(0.U(log2Ceil(finalAt + 1).W))
  when(take || !doneSeen || stirred) {
    still := 0.U
  }.elsewhen(still =/= finalAt.U) {
    still := still + 1.U
  }
  val verdictFinal = RegInit(false.B)
  val finalNow = doneSeen && still === finalAt.U && !stirred && !take

  // Held, as a parked reader can still start later
  val lanes = Sync3.word(io.cross.verdictPerLane, bypass) &
    Fill(numMbLanes, started)
  val aggregate = Sync3(io.cross.verdictAggregate, false.B, bypass) && started
  val valid = Sync3(io.cross.verdictValid, false.B, bypass) && started
  val heldLanes = RegInit(0.U(numMbLanes.W))
  val heldAggregate = RegInit(false.B)
  val heldValid = RegInit(false.B)
  when(!verdictFinal && still === sampleAt.U) {
    heldLanes := lanes
    heldAggregate := aggregate
    heldValid := valid
  }
  when(finalNow) {
    verdictFinal := true.B
  }
  when(take) {
    verdictFinal := false.B
  }
  io.engine.verdictFinal := verdictFinal
  io.engine.resp.bits.perLaneStatusBits := VecInit(heldLanes.asBools)
  io.engine.resp.bits.aggregateStatus := heldAggregate
  io.engine.resp.bits.validStatus := heldValid
}

/** Writer's crossing on the transmit word clock. */
class PatternWriterCrossDevice(bypass: Boolean = false) extends Module {
  val io = IO(new Bundle {
    val cross = Flipped(new PatternWriterCrossIO)
    val engine = Flipped(new PatternWriterIO)

    // Writer cancels its run while this is high
    val stop = Output(Bool())

    // PHY is taking a word of a burst or of its postamble
    val wordOut = Input(Bool())

    // Largest number of edges until the PHY has sent it, set before training
    val wordsInPhy = Input(UInt(AfeParams.wordsInPhyWidth.W))
  })

  val armSync = Sync3(io.cross.armToggle, false.B, bypass)
  val stop = Sync3(io.cross.stop, false.B, bypass)
  io.stop := stop
  io.cross.stopped := RegNext(stop, false.B)

  val sending = RegInit(false.B)
  val wordsLeft = RegInit(0.U(AfeParams.wordsInPhyWidth.W))
  io.cross.sending := sending
  when(io.wordOut) {
    sending := true.B
    wordsLeft := io.wordsInPhy - (io.wordsInPhy =/= 0.U)
  }.otherwise {
    sending := wordsLeft =/= 0.U
    when(wordsLeft =/= 0.U) { wordsLeft := wordsLeft - 1.U }
  }

  // Stop also cancels a request that the writer hasn't taken yet
  val lastServed = RegInit(false.B)
  when(io.engine.req.fire || stop) {
    lastServed := armSync
  }

  io.engine.req.valid := armSync =/= lastServed && !stop
  io.engine.req.bits := io.cross.reqBits

  val completeSource = Module(new TogglePulseSource(bypass))
  completeSource.io.pulse := io.engine.resp.complete
  completeSource.io.ackToggle := io.cross.completeAckToggle
  io.cross.completeToggle := completeSource.io.reqToggle
}

/** Reader's crossing on the receive word clock. While that clock is parked, it
  * reads the request without an edge.
  */
class PatternReaderCrossDevice(numMbLanes: Int, bypass: Boolean = false)
    extends Module {
  val io = IO(new Bundle {
    val cross = Flipped(new PatternReaderCrossIO(numMbLanes))
    val engine = Flipped(new PatternReaderIO(numMbLanes))
    val wordsInPhy = Output(UInt(AfeParams.wordsInPhyWidth.W))
  })

  // Set by the host without an edge, before the remote may send, so the first
  // edge of a burst sees the start. Cleared by our own edges, as the
  // multiplexer can glitch even with equal inputs, which would open a false
  // window.
  val raw =
    if (bypass) false.B
    else
      withReset(io.cross.readRaw.asAsyncReset) {
        Sync3(false.B, true.B)
      }
  io.cross.rawEcho := raw

  // One flop more than the Lane map, as each Sync3 can be a cycle late, so a
  // start never meets the old map. `armLate` follows the start read without a
  // synchronizer, or its old value would open a false window later.
  val armIn =
    if (bypass) io.cross.armToggle
    else {
      val armLate = RegNext(
        Sync3.parkable(io.cross.armToggle, io.cross.rawArm, raw),
        false.B
      )
      Mux(raw, io.cross.rawArm, armLate)
    }
  val lastServed = RegInit(false.B)
  val newWindow = armIn =/= lastServed

  io.engine.req.valid := newWindow

  // Constant from one start to the next, so this is a false path
  io.engine.req.bits := io.cross.reqBits
  io.wordsInPhy := io.cross.wordsInPhy

  // Only stops the reader. Always through a Sync3, as a burst can restart
  // rxDivClk while it changes. That can still show an old window, so `done`
  // counts from the third edge of a window on, and holds until taken.
  val doneIn = Sync3(io.cross.doneToggle, false.B, bypass)
  val fresh = RegInit(0.U(2.W))
  val doneTaken = RegInit(true.B)
  val donePending =
    doneIn === lastServed && !doneTaken && (fresh === 3.U || bypass.B)
  io.engine.done := donePending && !newWindow
  when(newWindow) {
    lastServed := armIn
    doneTaken := false.B
    fresh := 0.U
  }.otherwise {
    when(fresh =/= 3.U) { fresh := fresh + 1.U }
    when(donePending && io.engine.req.ready) { doneTaken := true.B }
  }
  io.engine.remoteFuncLanes := VecInit(
    io.cross.remoteFuncLanes.asBools
      .zip(io.cross.rawFuncLanes.asBools)
      .map { case (lane, rawLane) =>
        Sync3.parkable(lane, rawLane, raw, bypass)
      }
  ).asUInt

  // Host reads the result through the crossing, not this handshake
  io.engine.resp.ready := true.B

  io.cross.verdictPerLane := io.engine.resp.bits.perLaneStatusBits.asUInt
  io.cross.verdictAggregate := io.engine.resp.bits.aggregateStatus
  io.cross.verdictValid := io.engine.resp.bits.validStatus

  // Result can change with a start, with each edge until the reader stops,
  // and with the one after that
  val comparing = !io.engine.verdictFinal
  val stir = newWindow || comparing || RegNext(comparing, false.B)
  val stirCount = RegInit(0.U(PatternReaderCross.stirBits.W))
  val stirGray = RegInit(0.U(PatternReaderCross.stirBits.W))
  when(stir) {
    val next = stirCount + 1.U
    stirCount := next
    stirGray := next ^ (next >> 1)
  }
  io.cross.stirs := stirGray

  // Changes with the edge of the start, as rxDivClk may park right after it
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

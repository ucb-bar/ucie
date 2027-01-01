package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._

/** Content of a flit, which is payload, a replay or a NOP. */
class FlitKind extends Bundle {
  val payload = Bool()
  val replay = Bool()
  val nop = Bool()
}

/** Header fields of Retry. */
class FlitSequence extends Bundle {
  val command = UInt(2.W)
  val number = UInt(RetryNumber.width.W)
}

/** Connects Retry with the path that builds the flits. */
class RetryFlitIO(nBytes: Int, beats: Int, has68B: Boolean = false)
    extends Bundle {
  // New flits may start
  val run = Output(Bool())

  // Kinds that may start now. A replay goes before payload, and payload before
  // a NOP.
  val may = Output(new FlitKind)
  val forPayload = Output(new FlitSequence)
  val forReplay = Output(new FlitSequence)
  val forNop = Output(new FlitSequence)

  // Replayed flit's beat at `place`, and whether it is damaged
  val row = Output(UInt((8 * nBytes).W))
  val rowBad = Output(Bool())

  // First cycle of a flit, and its kind
  val starts = Input(Bool())
  val startKind = Input(new FlitKind)

  // Flit is being sent or waits for RDI
  val underWay = Input(Bool())

  // Flit was dropped with its Link
  val dropped = Input(Bool())

  // Beat has left, or was dropped
  val taken = Input(Bool())
  val kind = Input(new FlitKind)
  val place = Input(UInt(log2Ceil(beats).max(1).W))
  val data = Input(UInt((8 * nBytes).W))

  // Replay of 68B flits needs a pause first, which carries the last number
  // sent
  val replayFirst = Option.when(has68B)(Output(Bool()))
  val lastSent = Option.when(has68B)(Output(UInt(RetryNumber.width.W)))

  // 256 bytes have left, pauses included. This is Retry's unit of time.
  val chunkEnds = Option.when(has68B)(Input(Bool()))
}

/** Connects both flit paths to the one retry engine. */
object RetryFlitIO {
  // Only the path in use may start a flit
  def share(
      engine: RetryFlitIO,
      path256B: RetryFlitIO,
      path68B: RetryFlitIO,
      on68B: Bool
  ): Unit = {
    for ((path, on) <- Seq(path256B -> !on68B, path68B -> on68B)) {
      path.run := engine.run && on
      path.may := engine.may
      path.forPayload := engine.forPayload
      path.forReplay := engine.forReplay
      path.forNop := engine.forNop
      path.row := engine.row
      path.rowBad := engine.rowBad
    }
    path68B.replayFirst.zip(engine.replayFirst).foreach { case (a, b) =>
      a := b
    }
    path68B.lastSent.zip(engine.lastSent).foreach { case (a, b) => a := b }
    engine.chunkEnds.zip(path68B.chunkEnds).foreach { case (a, b) => a := b }

    def used[T <: Data](of: RetryFlitIO => T): T =
      Mux(on68B, of(path68B), of(path256B))
    engine.starts := used(_.starts)
    engine.startKind := used(_.startKind)
    engine.underWay := used(_.underWay)
    engine.dropped := used(_.dropped)
    engine.taken := used(_.taken)
    engine.kind := used(_.kind)
    engine.place := used(_.place)
    engine.data := used(_.data)
  }
}

/** Settings from the control clock, stable while the gate is open. */
class RetrySettings(has68B: Boolean = false) extends Bundle {
  // In cycles of the transmit clock. The first is the time for 256 bytes, the
  // second the longest time to ignore repeated Naks.
  val flitTime = UInt(RetryTx.flitTimeWidth.W)
  val ignoreTime = UInt(RetryTx.latencyWidth.W)

  // Only for the 68B path, also without Retry
  val fillNops = Option.when(has68B)(UInt(RetryRegs.fillWidth.W))
}

/** Pulse for each event of the retry engine. */
class RetryEvents extends Bundle {
  val timedOut = Bool()
  val outOfTries = Bool()
  val handshakeFailed = Bool()
  val badAck = Bool()
  val bufferError = Bool()

  // Not an error, but shows that the remote is alive
  val answered = Bool()
}

/** Link's state for the retry engine, and its status. */
class RetryControlIO extends Bundle {
  val on = Input(Bool())
  val open = Input(Bool())

  // This side may begin the Sequence Number Handshake, not only answer it
  val mayStart = Input(Bool())
  val payloadOpen = Input(Bool())
  val epoch = Input(Bool())
  val settings = Input(new RetrySettings)

  // Everything is acknowledged, and nothing more can arrive or is due
  val quiet = Output(Bool())
  val waitsForAck = Output(Bool())
  val events = Output(new RetryEvents)
}

/** Sizes of the retry buffer and its fields. */
object RetryTx {
  def beats(nBytes: Int, flits: FlitParams): Int =
    if (flits.has256B) Flit256B.bytes / nBytes else 1

  val flitTimeWidth = 8
  val latencyWidth = 12
}

/** Transmit side of Retry. It numbers the flits, stores them until the remote
  * acknowledges them, and selects the kind of the next flit.
  */
class RetryTx(nBytes: Int, flits: FlitParams) extends Module {
  import RetryNumber._

  // One row for a 68B flit, and one per beat for a 256B flit
  private val bufferRows = flits.retryBufferRows
  val beats = RetryTx.beats(nBytes, flits)
  val slots = if (flits.has68B) bufferRows else bufferRows / beats
  private val slotWidth = log2Ceil(slots)
  require(
    bufferRows / beats >= 2,
    s"a buffer of $bufferRows rows holds no two flits"
  )

  val io = IO(new Bundle {
    val control = new RetryControlIO
    val record = Flipped(Valid(new FlitRecord))
    val flit = new RetryFlitIO(nBytes, beats, flits.has68B)

    // 68B format is in use, in a build that also has others
    val rowPerFlit =
      Option.when(flits.has68B && flits.has256B)(Input(Bool()))
  })
  private val control = io.control
  private val flit = io.flit
  private val record = io.record.bits

  private def most(slots: Int): UInt = slots.min(RetryRules.maxUnacked).U
  private val maxFlits = io.rowPerFlit
    .map(Mux(_, most(bufferRows), most(bufferRows / beats)))
    .getOrElse(most(slots))

  val lastSent = RegInit(last.U(width.W))
  val lastAcked = RegInit(RetryRules.nothingAcked.U(width.W))
  val nextNumber = RegInit(RetryRules.firstNumber.U(width.W))
  val unacked = RegInit(0.U(log2Ceil(slots + 1).W))
  val oldestSlot = RegInit(0.U(slotWidth.W))
  val newSlot = RegInit(0.U(slotWidth.W))

  val lastBeat = io.rowPerFlit.foldLeft(flit.place === (beats - 1).U)(_ || _)
  val ends = flit.taken && lastBeat && control.on
  val payloadEnds = ends && flit.kind.payload
  when(payloadEnds) {
    lastSent := nextNumber
    nextNumber := next(nextNumber)
    newSlot := newSlot + 1.U
  }

  val hasAck = io.record.valid && record.hasAck
  val inRange =
    RetryRules.ackInRange(record.number, lastSent, lastAcked, maxFlits)
  val goodAck = hasAck && inRange
  val gotAck = goodAck && !record.isNak
  val gotNak = goodAck && record.isNak
  val freed = Mux(goodAck, steps(lastAcked, record.number), 0.U)
  val progress = freed =/= 0.U
  control.events.badAck := hasAck && !inRange
  control.events.answered := goodAck

  when(goodAck) {
    lastAcked := record.number
  }
  oldestSlot := (oldestSlot + freed)(slotWidth - 1, 0)
  unacked := unacked + payloadEnds - freed

  // Only the next flit is missing, so there is nothing to replay
  val nakOfNext = record.number === lastSent

  // Remote repeats its Nak until the flit arrives, so more Naks for the
  // same one are ignored for a time. 0 means none.
  val ignored = RegInit(0.U(width.W))
  val ignoreStarted = RegInit(false.B)
  val ignoreCount = RegInit(0.U(RetryTx.latencyWidth.W))
  val ignoreLimit = Wire(UInt(RetryTx.latencyWidth.W))
  val ignores = ignored === record.number && ignoreStarted &&
    ignoreCount < ignoreLimit

  // ===========================================================================
  // Replay
  // ===========================================================================
  val scheduled = RegInit(false.B)

  // First number of the replay. Some may have been acknowledged since.
  val scheduledFrom = RegInit(0.U(width.W))
  val replaying = RegInit(false.B)
  val tries = RegInit(0.U(RetryRules.triesWidth.W))
  val forNak = RegInit(false.B)

  // Waits for a requested Retrain
  val stuck = RegInit(false.B)

  val timeoutCount = RegInit(0.U(RetryRules.timeoutCountWidth.W))
  val timedOut = !io.record.valid && control.open && !scheduled &&
    !replaying && unacked =/= 0.U &&
    timeoutCount >= RetryRules.timeoutFlits.U
  control.events.timedOut := timedOut

  val nakReplays =
    gotNak && !nakOfNext && !scheduled && !replaying && !ignores
  val ackTakesBack = gotAck &&
    steps(scheduledFrom, record.number) < maxFlits
  val nothingLeft = goodAck && nakOfNext

  val replayStarts = flit.starts && flit.startKind.replay
  val replayBegins = replayStarts && !replaying
  when(nakReplays || timedOut) {
    scheduled := true.B
    scheduledFrom := Mux(timedOut, next(lastAcked), next(record.number))
    forNak := nakReplays
  }.elsewhen(replayBegins || ackTakesBack || nothingLeft) {
    scheduled := false.B
  }

  // Ack during a replay doesn't shorten it, as the remote counts flits
  // without a number
  val replayNumber = RegInit(RetryRules.firstNumber.U(width.W))
  val replaySlot = RegInit(0.U(slotWidth.W))
  val replayEnds = ends && flit.kind.replay

  val replayNumberNext = WireDefault(replayNumber)
  val replaySlotNext = WireDefault(replaySlot)
  when(replayEnds) {
    replayNumberNext := next(replayNumber)
    replaySlotNext := replaySlot + 1.U
  }.elsewhen(!replaying && !replayStarts) {
    replayNumberNext := next(lastAcked)
    replaySlotNext := oldestSlot
  }
  replayNumber := replayNumberNext
  replaySlot := replaySlotNext

  val replayDone = replayEnds && replayNumber === lastSent
  replaying := (replaying || replayStarts) && !replayDone

  // Number and the row are correct only after two cycles
  val ready = scheduled && RegNext(scheduled && !goodAck, false.B)

  // ===========================================================================
  // The next flit
  // ===========================================================================
  val good = RegInit(RetryRules.nothingAcked.U(width.W))
  val nakWanted = RegInit(false.B)
  val acksOwed = RegInit(0.U(log2Ceil(RetryRules.acksAfterNak + 1).W))
  val explicitOwed = RegInit(false.B)
  val lastWasExplicit = RegInit(false.B)
  val naksSent = RegInit(0.U(log2Ceil(RetryRules.naksInRow + 1).W))

  val handshake = RegInit(true.B)
  val explicitSent =
    RegInit(0.U(log2Ceil(RetryRules.handshakeExplicit + 1).W))
  val acksSent = RegInit(0.U(log2Ceil(RetryRules.handshakeAcks + 1).W))
  val flitsSent = RegInit(0.U(log2Ceil(RetryRules.handshakeMaxFlits + 1).W))

  // Remote has sent a flit, and one with an explicit number
  val heard = RegInit(false.B)
  val heardNumber = RegInit(false.B)

  val ackDue = nakWanted || acksOwed =/= 0.U
  val naksDone = naksSent === 0.U || naksSent === RetryRules.naksInRow.U

  // Explicit numbers may only follow each other if no other flit is due, and a
  // replay may not follow one directly
  val explicitTurn = Mux(
    handshake,
    !lastWasExplicit,
    naksDone && !(lastWasExplicit && (ackDue || scheduled))
  )
  val replayTurn = ready && explicitTurn && !lastWasExplicit
  val giveUp = replayTurn && RetryRules.outOfTries(tries)
  control.events.outOfTries := giveUp && !stuck && control.open

  flit.run := control.open &&
    (!control.on || (control.mayStart || heard) && !stuck)
  flit.may.replay :=
    control.on && (replaying || (replayTurn && !giveUp))
  flit.may.payload := !control.on || (control.payloadOpen && !scheduled &&
    !replaying && unacked < maxFlits)
  flit.may.nop := control.on &&
    (handshake || ackDue || explicitOwed || (ready && !replayTurn))

  private def sequence(own: UInt): FlitSequence = {
    val s = Wire(new FlitSequence)
    s.command := Mux(
      explicitTurn,
      RetryRules.explicitNumber,
      Mux(nakWanted, RetryRules.nak, RetryRules.ack)
    )
    s.number := Mux(explicitTurn, own, good)
    s
  }
  flit.forPayload := sequence(nextNumber)
  flit.forReplay := sequence(replayNumber)
  flit.forNop := sequence(lastSent)
  flit.replayFirst.foreach(_ := !replaying)
  flit.lastSent.foreach(_ := lastSent)

  val starts = flit.starts && control.on
  val sendsExplicit = starts && explicitTurn
  val sendsNak = starts && !explicitTurn && nakWanted
  val sendsAck = starts && !explicitTurn && !nakWanted

  // Sent after a Nak that was served, in case the last Ack is lost
  val nakServed = (sendsExplicit && explicitOwed) || (replayDone && forNak)
  val acksLeft = acksOwed - (sendsAck && acksOwed =/= 0.U)
  acksOwed := Mux(
    nakServed,
    RetryRules.acksAfterNak.U,
    Mux(
      io.record.valid && record.ackDue && acksLeft === 0.U,
      1.U,
      acksLeft
    )
  )
  when(gotNak && nakOfNext) {
    explicitOwed := true.B
  }.elsewhen(sendsExplicit) {
    explicitOwed := false.B
  }

  when(io.record.valid) {
    good := record.good
    nakWanted := record.nak
    when(record.epoch === control.epoch) {
      heard := true.B
      heardNumber := heardNumber || record.inStep
    }
  }
  when(starts) {
    lastWasExplicit := explicitTurn
    naksSent := Mux(
      sendsNak,
      Mux(naksDone && naksSent =/= 0.U, naksSent, naksSent + 1.U),
      0.U
    )
  }

  when(handshake) {
    when(sendsExplicit && explicitSent =/= RetryRules.handshakeExplicit.U) {
      explicitSent := explicitSent + 1.U
    }
    when(
      sendsAck && heardNumber && acksSent =/= RetryRules.handshakeAcks.U
    ) {
      acksSent := acksSent + 1.U
    }
    when(ends) {
      flitsSent := flitsSent + 1.U
    }
  }
  val handshakeDone = explicitSent === RetryRules.handshakeExplicit.U &&
    acksSent === RetryRules.handshakeAcks.U
  val handshakeFails = handshake && !handshakeDone &&
    flitsSent === RetryRules.handshakeMaxFlits.U
  when(handshakeDone) {
    handshake := false.B
  }
  control.events.handshakeFailed := handshakeFails && !stuck && control.open

  when(progress) {
    tries := 0.U
  }.elsewhen(replayBegins || control.events.outOfTries) {
    tries := tries + RetryRules.triesPerReplay.U
  }
  when(control.events.outOfTries || control.events.handshakeFailed) {
    stuck := true.B
  }

  // Counts 256 bytes sent, or the same time without any
  val chunkEnds = flit.chunkEnds.foldLeft(ends) { case (flitEnds, chunk) =>
    io.rowPerFlit.foldLeft(chunk && control.on)((now, on) =>
      Mux(on, now, flitEnds)
    )
  }
  val sinceFlit = RegInit(0.U(RetryTx.flitTimeWidth.W))
  val quietFlitTime = sinceFlit === control.settings.flitTime - 1.U
  sinceFlit := Mux(
    chunkEnds || quietFlitTime || !control.open,
    0.U,
    sinceFlit + 1.U
  )
  when(progress || timedOut) {
    timeoutCount := 0.U
  }.elsewhen(
    control.open && (unacked =/= 0.U || payloadEnds) &&
      (chunkEnds || quietFlitTime) && !timeoutCount.andR
  ) {
    timeoutCount := timeoutCount + 1.U
  }

  // ===========================================================================
  // Latency of an Ack
  // ===========================================================================
  // The longest latency on this Link, without lost flits
  val latency = RegInit(0.U(RetryTx.latencyWidth.W))
  val measuring = RegInit(false.B)
  val measuredNumber = RegInit(0.U(width.W))
  val measuredTime = RegInit(0.U(RetryTx.latencyWidth.W))
  val measured = measuring && goodAck &&
    steps(measuredNumber, record.number) < RetryRules.maxUnacked.U
  when(measured && measuredTime > latency) {
    latency := measuredTime
  }
  when(measured || scheduled || !control.open) {
    measuring := false.B
  }.elsewhen(payloadEnds && !measuring) {
    measuring := true.B
    measuredNumber := nextNumber
    measuredTime := 0.U
  }.elsewhen(measuring && !measuredTime.andR) {
    measuredTime := measuredTime + 1.U
  }

  val withLatency =
    latency +& control.settings.flitTime * RetryRules.ignoreExtraFlits.U
  ignoreLimit := Mux(
    latency === 0.U || withLatency > control.settings.ignoreTime,
    control.settings.ignoreTime,
    withLatency
  )

  // Starts with the flit that the first Nak requested
  val explicitPayload = RegInit(false.B)
  when(starts) {
    explicitPayload := explicitTurn && !flit.startKind.nop
  }
  val sentNumber = Mux(flit.kind.replay, replayNumber, nextNumber)
  val ignoreBegins = ends && !flit.kind.nop && ignored =/= 0.U &&
    Mux(starts, explicitTurn, explicitPayload) &&
    sentNumber === next(ignored)
  val ignoredNext = WireDefault(ignored)
  when(gotAck) {
    ignoredNext := 0.U
  }.elsewhen(gotNak) {
    when(nakOfNext || nakReplays) {
      ignoredNext := record.number
    }.elsewhen(record.number =/= ignored) {
      ignoredNext := 0.U
    }
  }
  ignored := ignoredNext
  when(ignoredNext =/= ignored || nakReplays) {
    ignoreStarted := false.B
  }.elsewhen(ignoreBegins) {
    ignoreStarted := true.B
  }
  when(ignoreBegins) {
    ignoreCount := 0.U
  }.elsewhen(ignoreStarted && !ignoreCount.andR) {
    ignoreCount := ignoreCount + 1.U
  }

  // Payload with a parity bit. The header and the CRC are created again for
  // each replay.
  val buffer = SyncReadMem(bufferRows, UInt((8 * nBytes + 1).W))
  private def rowAt(slot: UInt, place: UInt): UInt =
    if (beats == 1) slot
    else
      io.rowPerFlit.foldLeft(Cat(slot, place)(log2Ceil(bufferRows) - 1, 0))(
        (rest, on) => Mux(on, slot, rest)
      )
  when(flit.taken && flit.kind.payload && control.on) {
    buffer.write(rowAt(newSlot, flit.place), Cat(flit.data.xorR, flit.data))
  }

  // Read on the edge that changes `place`, so that the row is ready in time
  val placeNext = Mux(
    flit.taken,
    if (beats == 1) 0.U else flit.place + 1.U,
    Mux((flit.underWay || flit.starts) && !flit.dropped, flit.place, 0.U)
  )
  val stored = buffer.read(
    rowAt(replaySlotNext, placeNext),
    scheduled || replaying
  )
  flit.row := stored(8 * nBytes - 1, 0)
  flit.rowBad := stored.xorR
  control.events.bufferError := flit.taken && flit.kind.replay && flit.rowBad

  // Each entry to Active needs a new handshake
  when(!control.open) {
    handshake := true.B
    explicitSent := 0.U
    acksSent := 0.U
    flitsSent := 0.U
    heard := false.B
    heardNumber := false.B
    lastWasExplicit := false.B
    naksSent := 0.U
    explicitOwed := false.B
    stuck := false.B
  }.elsewhen(timedOut) {
    // Replay after a timeout doesn't wait for its turn
    lastWasExplicit := false.B
    naksSent := 0.U
  }

  control.waitsForAck := RegNext(unacked =/= 0.U, false.B)
  control.quiet := RegNext(
    !control.payloadOpen && unacked === 0.U && !ackDue && !explicitOwed &&
      !handshake && !flit.underWay && !flit.starts,
    false.B
  )
}

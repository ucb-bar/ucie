package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._

/** Connects the receive side to Retry. The answer comes in the same cycle, for
  * the verdict on FDI.
  */
class FlitRxRetryIO extends Bundle {
  val on = Input(Bool())

  // Only a new Link resets the numbers, not a Retrain
  val reset = Input(Reset())
  val epoch = Input(Bool())
  val record = Valid(new FlitRecord)

  val crcError = Output(Bool())
  val lostPlace = Output(Bool())
  val badNumber = Output(Bool())
}

/** Finds the 256B flits in the beats of RDI and decides which of them count.
  *
  * Beat goes to FDI in the cycle in which it arrives. The verdict comes with
  * the last beat, or with each half if it has its own CRC.
  */
class FlitRx(nBytes: Int, formats: Set[Int]) extends Module {
  val io = IO(new Bundle {
    val format = Input(new FlitFormatLevels(formats))
    val open = Input(Bool())

    // Gate is shut and RDI has left Active, so no more words come
    val over = Input(Bool())

    // Word or a verdict may still come out
    val busy = Output(Bool())
    val busyNext = Output(Bool())

    // Flit is open after the next edge
    val openNext = Output(Bool())

    val rdi = new Bundle {
      val valid = Input(Bool())
      val data = Input(UInt((8 * nBytes).W))
      val error = Input(Bool())
    }
    val fdi = new Bundle {
      val valid = Output(Bool())
      val data = Output(UInt((8 * nBytes).W))
      val error = Output(Bool())
    }
    val verdict = new FlitVerdict

    // Separate from the module's reset, as the last verdict can still wait for
    // an edge of a stopped clock
    val verdictReset = Input(Reset())

    // Without Retry this ends the Link
    val flitError = Output(Bool())

    val retry = new FlitRxRetryIO
  })

  val beats = Flit256B.bytes / nBytes
  val place = RegInit(0.U(log2Ceil(beats).max(1).W))
  val midFlit = place =/= 0.U
  val isFlit = io.format.isFlit
  val halvesAlone = io.format.halvesAlone

  // Open flit is taken to its end behind the gate, with gaps of any length.
  // After an error the position in the stream is lost, so no more words are
  // taken, and filler beats end the flit.
  val failed = RegInit(false.B)
  val takes = (io.open || midFlit) && !failed
  val word = takes && io.rdi.valid
  val gaveUp = midFlit && !failed && !io.rdi.valid && io.over
  val filler = gaveUp || midFlit && failed
  val beat = word || filler

  when(beat && isFlit) {
    place := (if (beats == 1) 0.U else place + 1.U)
  }

  io.fdi.valid := beat
  io.fdi.data := io.rdi.data
  io.fdi.error := takes && io.rdi.error

  private def headerAt(format: Int): (Bool, UInt) = {
    val byte = Flit256BLayout.headerByte(format)
    val first = byte % nBytes
    (place === (byte / nBytes).U) ->
      io.rdi.data(8 * (first + FlitHeader.bytes) - 1, 8 * first)
  }

  // Only the format with the lowest number can have its header at the end
  private val (atEndPlace, endHeader) = headerAt(
    formats.minOption.getOrElse(FlitFormatNumber.Std256BEndHeader)
  )
  private val (atStartPlace, startHeader) = headerAt(
    formats.maxOption.getOrElse(FlitFormatNumber.Std256BStartHeader)
  )
  val header = Mux(io.format.headerAtEnd, endHeader, startHeader)
  val headerHere = Mux(io.format.headerAtEnd, atEndPlace, atStartPlace)
  val nopNow = FlitHeader.protocolId(header) === FlitHeader.adapterNop

  // Only Stack 0 and the regular type exist
  val undefinedNow = FlitHeader.flitType(header) =/= FlitHeader.regularType ||
    (!nopNow && FlitHeader.stack(header)) ||
    (io.retry.on && !RetryRules.commandDefined(FlitHeader.command(header)))
  def fromHeader[T <: Data](now: T): T =
    if (beats == 1) now
    else
      Mux(
        headerHere,
        now,
        RegEnable(now, 0.U.asTypeOf(now), beat && headerHere)
      )
  val isNop = fromHeader(nopNow)
  val undefined = fromHeader(undefinedNow)

  val crc = Module(new Flit256BCrc(nBytes))
  crc.io.data := io.rdi.data
  crc.io.accept := beat && isFlit
  crc.io.beat := place
  crc.io.latencyOptimized := halvesAlone

  val lastBeat = place === (beats - 1).U
  val firstHalfEnds =
    halvesAlone && place === ((beats + 1) / Flit256B.halves - 1).max(0).U
  val firstWrong = crc.io.wrong(0) || undefined
  val lastWrong = crc.io.wrong(crc.halvesPerBeat - 1) || undefined ||
    (!halvesAlone && crc.io.firstWrong)
  val wrong = (firstHalfEnds && firstWrong) || (lastBeat && lastWrong)

  val badWord = isFlit && ((word && wrong) || io.fdi.error)
  io.flitError := badWord && !io.retry.on
  when(Mux(io.retry.on, isFlit && io.fdi.error, badWord) || gaveUp) {
    failed := true.B
  }

  val state = withReset(io.retry.reset) {
    val start = Wire(new RetryRules.RxState)
    start.good := RetryRules.nothingAcked.U
    start.count := RetryRules.nothingAcked.U
    start.nak := false.B
    start.inStep := false.B
    RegInit(start)
  }

  // Reset in each Retrain, together with this module
  val inStep = RegInit(false.B)

  // Good first half is used even if the flit is bad, so the replay must not
  // deliver it again
  val halfUsed = withReset(io.retry.reset) { RegInit(false.B) }

  val firstBad = RegEnable(
    firstWrong || io.fdi.error || filler,
    false.B,
    beat && firstHalfEnds
  )
  val flitBad = lastWrong || io.fdi.error || filler ||
    (halvesAlone && (if (beats == 1) firstWrong else firstBad))

  val now = Wire(new RetryRules.RxState)
  now := state
  now.inStep := inStep
  val flit = Wire(new RetryRules.RxFlit)
  flit.payload := !isNop
  flit.command := fromHeader(FlitHeader.command(header))
  flit.number := fromHeader(FlitHeader.number(header))
  flit.valid := !flitBad
  val decision = RetryRules.receive(now, flit)

  // First half is judged as if the rest is good
  val ifRight = WireDefault(flit)
  ifRight.valid := true.B
  val firstDrop = firstWrong || io.fdi.error || filler || halfUsed ||
    !RetryRules.receive(now, ifRight).take

  val flitEnds = beat && isFlit && lastBeat && io.retry.on
  when(flitEnds) {
    state.good := Mux(decision.take, decision.count, state.good)
    state.count := decision.count
    state.nak := decision.nak
    inStep := decision.inStep
    when(decision.take) { halfUsed := false.B }
  }.elsewhen(beat && isFlit && firstHalfEnds && io.retry.on && !firstDrop) {
    halfUsed := true.B
  }

  val record = io.retry.record
  record.valid := flitEnds
  record.bits.hasAck := flit.valid && decision.inStep &&
    flit.command =/= RetryRules.explicitNumber && flit.number =/= 0.U
  record.bits.isNak := flit.command === RetryRules.nak
  record.bits.number := flit.number
  record.bits.good := Mux(decision.take, decision.count, state.good)
  record.bits.nak := decision.nak
  record.bits.ackDue := decision.ackDue
  record.bits.inStep := decision.inStep
  record.bits.epoch := io.retry.epoch

  val crcWrong = (firstHalfEnds && crc.io.wrong(0)) || (lastBeat &&
    (crc.io.wrong(crc.halvesPerBeat - 1) ||
      (!halvesAlone && crc.io.firstWrong)))
  io.retry.crcError := io.retry.on && isFlit && word && crcWrong
  io.retry.lostPlace := io.retry.on && isFlit && io.fdi.error
  io.retry.badNumber := flitEnds && decision.badNumber

  io.verdict.end := beat && isFlit && (firstHalfEnds || lastBeat)
  io.verdict.drop := io.verdict.end && Mux(
    io.retry.on,
    Mux(lastBeat, !decision.take, firstDrop),
    isNop || wrong || io.fdi.error || filler
  )

  // Repeated on FDI one cycle later
  io.verdict.cancel := withReset(io.verdictReset) {
    RegNext(io.verdict.drop, false.B)
  }

  io.busy := midFlit || io.verdict.cancel
  io.openNext := isFlit && Mux(beat, place =/= (beats - 1).U, midFlit)
  io.busyNext := io.verdict.drop || io.openNext
}

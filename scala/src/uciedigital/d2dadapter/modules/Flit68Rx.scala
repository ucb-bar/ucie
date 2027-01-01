package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._

/** Finds the 68B flits in the beats of RDI. Each begins 4 bytes after the end
  * of the last one. The payload goes to FDI in the cycle of its last bytes, if
  * the CRC is correct.
  */
class Flit68Rx(nBytes: Int) extends Module {
  import Flit68B._

  require(nBytes == 64, s"no support for transfers of ${nBytes}B")
  val slots = nBytes / slotBytes

  val io = IO(new Bundle {
    val on = Input(Bool())
    val open = Input(Bool())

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

    // Without Retry this ends the Link
    val flitError = Output(Bool())
    val retry = new FlitRxRetryIO
  })

  // Error loses the position in the stream, so nothing is taken until the
  // gate opens again
  val failed = RegInit(false.B)
  val live = io.on && io.open && !failed
  val lost = live && io.rdi.error
  val beat = live && io.rdi.valid && !io.rdi.error
  when(lost) { failed := true.B }

  // Last beat, and the flit that began in it
  val last = RegEnable(io.rdi.data, 0.U((8 * nBytes).W), beat)
  val began = RegInit(false.B)
  val beganSlot = RegInit(0.U(log2Ceil(slots).W))
  val beganHeader = RegInit(0.U((8 * FlitHeader.bytes).W))
  val chunkPlace = RegInit(0.U(log2Ceil(Flit68Stream.beatsPerChunk).W))
  val zerosLeft =
    RegInit(0.U(log2Ceil(Flit68Stream.mostZeroBeats + 1).W))
  val pausing = zerosLeft =/= 0.U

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

  // Judged one beat after its header, as the count needs the flit that ended
  // there. With Retry the next flit has to confirm the pause, as its header may
  // contain errors.
  val pauseSigns = Seq(
    Flit68Header.pauseBit(beganHeader),
    beganHeader(15),
    beganHeader(14),
    FlitHeader.command(beganHeader) === RetryRules.explicitNumber &&
      FlitHeader.number(beganHeader) === ~state.count
  )
  val isPause = began && Mux(
    io.retry.on,
    PopCount(pauseSigns) >= 2.U,
    pauseSigns(0) && pauseSigns(1)
  )
  val doubt = RegInit(false.B)

  class Judged extends Bundle {
    val flit = new RetryRules.RxFlit
    val defined = Bool()
  }
  def judge(header: UInt): Judged = {
    val j = Wire(new Judged)
    val id = FlitHeader.protocolId(header)
    val isNop = id === FlitHeader.adapterNop
    j.flit.payload := !isNop
    j.flit.command := FlitHeader.command(header)
    j.flit.number := FlitHeader.number(header)
    j.flit.valid := false.B

    // Without Retry the second bit of the type is reserved
    val typeDefined = !header(15) && !(io.retry.on && header(14))
    j.defined := typeDefined && !Flit68Header.pauseBit(header) &&
      (isNop || id === FlitHeader.protocolId(Flit68Header.fromProtocol)) &&
      (isNop || !FlitHeader.stack(header)) &&
      !(io.retry.on &&
        !RetryRules.commandDefined(FlitHeader.command(header)))
    j
  }

  // Explicit number that shows that no flit is missing any more
  def isAwaited(flit: RetryRules.RxFlit): Bool =
    flit.isExplicit && flit.number === Mux(
      flit.payload,
      RetryNumber.next(state.good),
      state.good
    )

  val check = Module(new Flit68BCrcCheck(nBytes, findsFirst = true))
  check.io.data := io.rdi.data
  check.io.accept := beat
  check.io.endSlot := beganSlot

  val ends = beat && began && !isPause
  val judged = judge(beganHeader)

  // Missing flit may mean a wrong position. A replay starts with a beat, so
  // each beat is tried.
  val seeks = io.retry.on && (state.nak || !inStep || doubt)
  val lastValid = RegInit(false.B)
  when(beat) { lastValid := true.B }
  val sought = judge(last(8 * FlitHeader.bytes - 1, 0))
  val inPlace = began && !isPause && beganSlot === 0.U
  val isSought = seeks && lastValid && !inPlace && sought.defined &&
    isAwaited(sought.flit)
  val found = beat && isSought && !check.io.firstWrong.get

  // Payload's position comes from flops, so a flit found by the search
  // waits for a replay
  val streamFlit = WireDefault(judged.flit)
  streamFlit.valid := !check.io.wrong && judged.defined &&
    !(isSought && judged.flit.payload) &&
    (!doubt || isAwaited(judged.flit))
  val soughtFlit = WireDefault(sought.flit)
  soughtFlit.valid := true.B
  val lostFlit = WireDefault(judged.flit)
  lostFlit.valid := false.B

  val now = WireDefault(state)
  now.inStep := inStep
  val decision = Mux(
    found,
    RetryRules.receive(now, soughtFlit),
    RetryRules.receive(now, Mux(lost, lostFlit, streamFlit))
  )
  val flit = Mux(found, soughtFlit, Mux(lost, lostFlit, streamFlit))
  val ended = ends || found || lost

  val bad = ends && !streamFlit.valid || lost
  io.flitError := bad && !io.retry.on
  when(bad && !io.retry.on) { failed := true.B }

  when(ended && io.retry.on) {
    state.good := Mux(decision.take, decision.count, state.good)
    state.count := decision.count
    state.nak := decision.nak
    inStep := decision.inStep
    doubt := false.B
  }

  // Next flit begins after the one that was found
  val startSlot = Mux(began, beganSlot +& 1.U, 0.U)
  val beatFull = startSlot === slots.U
  val headers = VecInit(Seq.tabulate(slots) { s =>
    val first = 8 * slotBytes * s
    io.rdi.data(first + 8 * FlitHeader.bytes - 1, first)
  })
  check.io.startSlot := startSlot
  check.io.restart.get := found
  when(beat) {
    began := found || !(isPause || pausing || beatFull)
    beganSlot := Mux(found, 1.U, startSlot)
    beganHeader := Mux(
      found,
      headers(1),
      headers(startSlot(log2Ceil(slots) - 1, 0))
    )
    chunkPlace := Mux(found, 2.U, chunkPlace + 1.U)
    when(found) {
      zerosLeft := 0.U
    }.elsewhen(isPause) {
      zerosLeft := Flit68Stream.zeroBeats(chunkPlace - 1.U) - 1.U
      doubt := io.retry.on && (doubt || !pauseSigns.reduce(_ && _))
    }.elsewhen(pausing) {
      zerosLeft := zerosLeft - 1.U
    }
  }

  val payloads = {
    // Flit may end anywhere in this beat
    val both = Cat(io.rdi.data, last)
    VecInit(Seq.tabulate(slots) { s =>
      val first = 8 * (slotBytes * s + FlitHeader.bytes)
      both(first + 8 * nBytes - 1, first)
    })
  }
  io.fdi.valid := Mux(
    io.retry.on,
    ended && decision.take,
    ends && streamFlit.valid && streamFlit.payload
  )
  io.fdi.data := payloads(Mux(isSought, 0.U, beganSlot))
  io.fdi.error := lost

  // FDI only gets valid flits, so nothing is canceled
  io.verdict.end := io.fdi.valid
  io.verdict.drop := false.B
  io.verdict.cancel := false.B

  val record = io.retry.record
  record.valid := ended && io.retry.on
  record.bits := FlitRecord.of(flit, decision, state.good, io.retry.epoch)
  io.retry.crcError := io.retry.on && ends && !found && check.io.wrong
  io.retry.lostPlace := io.retry.on && lost
  io.retry.badNumber := record.valid && decision.badNumber
}

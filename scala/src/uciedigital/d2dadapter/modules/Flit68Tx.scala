package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._

/** Layout of a stream of 68B flits, which ends with a pause. */
object Flit68Stream {
  val beatsPerChunk = Flit256B.bytes / 64

  // At least two beats of zeros follow the pause header, up to a 256B boundary
  val leastZeroBeats = 2
  def zeroBeats(place: Int): Int = {
    val sent = place + 1 + leastZeroBeats
    leastZeroBeats + (beatsPerChunk - sent % beatsPerChunk) % beatsPerChunk
  }
  val mostZeroBeats = (0 until beatsPerChunk).map(zeroBeats).max
  def zeroBeats(place: UInt): UInt = VecInit(
    Seq.tabulate(beatsPerChunk)(zeroBeats(_).U(log2Ceil(mostZeroBeats + 1).W))
  )(place)
}

/** Header fields that are specific to this format. */
object Flit68Header {
  // Marks the Protocol Layer's flits, as it gives no header
  val fromProtocol = "h40".U(8.W)

  // Set together with its own flit type
  def pauseBit(header: UInt): Bool = header(4)
  val pauseType = 3.U(2.W)

  // Inverted number distinguishes a pause from a flit
  def pause(lastSent: UInt, retryOn: Bool): UInt = {
    val number = ~lastSent & Fill(RetryNumber.width, retryOn)
    Cat(
      pauseType,
      RetryRules.explicitNumber,
      number(3, 0),
      "b0001".U(4.W),
      number(7, 4)
    )
  }
}

/** Puts 68B flits into the beats of RDI. Each begins 4 bytes after the end of
  * the last one, so its end waits in a register for the next beat. The payload
  * leaves in the cycle in which FDI gives it.
  */
class Flit68Tx(nBytes: Int, retryBeats: Int) extends Module {
  import Flit68B._

  require(nBytes == 64, s"no support for transfers of ${nBytes}B")
  val slots = nBytes / slotBytes

  val io = IO(new Bundle {
    // Format is in use
    val on = Input(Bool())
    val retryOn = Input(Bool())
    val open = Input(Bool())

    // RDI takes no more beats, so the stream ends
    val sink = Input(Bool())
    val busy = Output(Bool())

    // NOPs that fill a gap before the stream pauses
    val fillNops = Input(UInt(RetryRegs.fillWidth.W))
    val retry = Flipped(new RetryFlitIO(nBytes, retryBeats, has68B = true))
    val injection = new CrcInjectionFlitIO

    val fdi = new Bundle {
      val irdy = Input(Bool())
      val valid = Input(Bool())
      val data = Input(UInt((8 * nBytes).W))
      val trdy = Output(Bool())
    }
    val rdi = new Bundle {
      val irdy = Output(Bool())
      val valid = Output(Bool())
      val data = Output(UInt((8 * nBytes).W))
      val trdy = Input(Bool())
    }
  })

  // Stream is open, so RDI gets a beat in every cycle
  val inStream = RegInit(false.B)

  // Where the next flit begins. After the last slot, the end of a flit fills
  // the beat.
  val slot = RegInit(0.U(log2Ceil(slots + 1).W))
  val beatFull = slot === slots.U
  val chunkPlace = RegInit(0.U(log2Ceil(Flit68Stream.beatsPerChunk).W))
  val zerosLeft =
    RegInit(0.U(log2Ceil(Flit68Stream.mostZeroBeats + 1).W))
  val pausing = zerosLeft =/= 0.U
  val tail = RegInit(0.U((8 * nBytes).W))

  // Beat on RDI stays until it is taken
  val committed = RegInit(false.B)
  val fdiOffer = io.fdi.irdy && io.fdi.valid
  val may = io.retry.may
  val canStart = io.retry.run && !beatFull && !pausing

  // Remote looks for a replay at a 256B boundary
  val replayWaits = may.replay && io.retry.replayFirst.get && inStream
  val replayGoes = may.replay && !replayWaits
  val payloadGoes = !may.replay && may.payload

  // Without Retry a stream can't begin with a NOP, as it would look like the
  // pause
  val fills = RegInit(0.U(RetryRegs.fillWidth.W))
  val fillGoes = inStream && fills < io.fillNops
  val nopGoes = !may.replay && (may.nop || fillGoes) && !(may.payload &&
    fdiOffer)

  val picked = Wire(new FlitKind)
  picked.replay := canStart && replayGoes
  picked.payload := canStart && payloadGoes && fdiOffer
  picked.nop := canStart && nopGoes
  val pickedFlit = picked.asUInt.orR
  val pickedPause = inStream && !beatFull && !pausing && !pickedFlit

  val kindHeld = RegEnable(picked, 0.U.asTypeOf(new FlitKind), !committed)
  val pauseHeld = RegEnable(pickedPause, false.B, !committed)
  val kind = Mux(committed, kindHeld, picked)
  val pause = Mux(committed, pauseHeld, pickedPause)
  val isFlit = kind.asUInt.orR

  val live = io.on && !io.sink

  // FDI keeps its own offer until it is taken
  val offer = live &&
    (isFlit && (!kind.payload || fdiOffer) || pause || beatFull || pausing)
  val taken = offer && io.rdi.trdy

  when(!live) {
    committed := false.B
  }.elsewhen(offer) {
    committed := !taken
  }

  when(!live) {
    inStream := false.B
    slot := 0.U
    chunkPlace := 0.U
    zerosLeft := 0.U
    fills := 0.U
  }.elsewhen(taken) {
    // 0 at the end of each stream
    chunkPlace := chunkPlace + 1.U
    when(pausing) {
      zerosLeft := zerosLeft - 1.U
      inStream := zerosLeft =/= 1.U
    }.elsewhen(beatFull) {
      slot := 0.U
    }.elsewhen(pause) {
      slot := 0.U
      zerosLeft := Flit68Stream.zeroBeats(chunkPlace)
    }.otherwise {
      slot := slot + 1.U
      inStream := true.B
    }
    when(isFlit) {
      fills := Mux(kind.nop, fills + !fills.andR, 0.U)
    }
  }

  // Gate is shut only once the stream has paused
  io.busy := RegNext(io.open || live && (offer || inStream), false.B)

  io.retry.starts := live && !committed && pickedFlit
  io.retry.startKind := picked
  io.retry.underWay := committed && isFlit
  io.retry.dropped := !live
  io.retry.taken := taken && isFlit
  io.retry.kind := kind
  io.retry.place := 0.U
  io.retry.data := io.fdi.data
  io.retry.chunkEnds.get := taken && chunkPlace.andR

  // Pause has no CRC
  io.injection.done := taken && isFlit
  io.injection.free := !(committed || live && pickedFlit) || taken || !live

  io.rdi.valid := offer
  io.rdi.irdy := offer

  // pl_trdy may not depend on lp_valid, so it only shows that payload could
  // leave
  io.fdi.trdy := live && io.rdi.trdy &&
    Mux(committed, kindHeld.payload, canStart && payloadGoes)

  // Unchanged while the flit waits for RDI
  def held[D <: Data](now: D): D =
    Mux(committed, RegEnable(now, 0.U.asTypeOf(now), !committed), now)
  val sequence = held(
    Mux(
      picked.replay,
      io.retry.forReplay,
      Mux(picked.nop, io.retry.forNop, io.retry.forPayload)
    )
  )
  val pauseHeader =
    held(Flit68Header.pause(io.retry.lastSent.get, io.retryOn))
  val header = FlitHeader.pack(
    Mux(kind.nop, 0.U, Flit68Header.fromProtocol),
    io.retryOn,
    sequence
  )
  val payload = Mux(
    kind.replay,
    io.retry.row,
    Mux(kind.nop, 0.U, io.fdi.data)
  )
  val message = Cat(payload, header)

  // CRC is always in the next beat, so the XOR tree ends in a register. It
  // is inverted for a row damaged in the retry buffer, so that the remote
  // refuses it.
  val crc = Flit68B.crc(message) ^
    (Fill(FlitCrc.width, kind.replay && io.retry.rowBad) | io.injection.flip)

  // Parts of the flit in this beat and in the next one, for each slot
  val bits = 8 * nBytes
  private def at(slot: Int, flit: UInt): UInt =
    (flit << (8 * slotBytes * slot)).asUInt.pad(2 * bits)
  val place = slot(log2Ceil(slots) - 1, 0)
  val here = VecInit(
    Seq.tabulate(slots)(s => at(s, message)(bits - 1, 0))
  )(place)
  val next = VecInit(
    Seq.tabulate(slots)(s => at(s, Cat(crc, message))(2 * bits - 1, bits))
  )(place)
  val pauseHere = VecInit(
    Seq.tabulate(slots)(s => at(s, pauseHeader)(bits - 1, 0))
  )(place)

  io.rdi.data := tail |
    Mux(isFlit, here, 0.U) | Mux(pause, pauseHere, 0.U)
  when(!live) {
    tail := 0.U
  }.elsewhen(taken) {
    tail := Mux(isFlit, next, 0.U)
  }
}

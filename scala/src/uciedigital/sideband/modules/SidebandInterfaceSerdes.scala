package edu.berkeley.cs.uciedigital.sideband

import chisel3._
import chisel3.util._
import scala.math.max

/** Length of a packet, which the opcode alone shows. */
object SidebandInterfaceFraming {
  def headerOnly(opcode: UInt): Bool =
    SBMsgOpcode.OpsWithoutData.map(_.asUInt === opcode).reduce(_ || _)
}

/** Sends a packet over FDI or RDI in beats without pauses, and takes the next
  * one with the last beat.
  */
class SidebandInterfaceSerializer(sbMsgWidth: Int, ncWidth: Int)
    extends Module {
  val io = IO(new Bundle {
    val in = Flipped(Decoupled(UInt(sbMsgWidth.W)))
    val out = Valid(UInt(ncWidth.W))
    val outLast = Output(Bool())
  })

  require(
    sbMsgWidth == 128 && Seq(8, 16, 32).contains(ncWidth),
    s"FDI and RDI carry sideband packets over 8, 16 or 32 bits, got $ncWidth"
  )

  val numBeats = (sbMsgWidth / ncWidth)
  val maxBeats = numBeats - 1
  val headerBeats = 64 / ncWidth
  val counterWidth = max(1, log2Ceil(numBeats))

  val beatCounter = RegInit(0.U(counterWidth.W))
  val dataReg = RegInit(0.U(sbMsgWidth.W))
  val inProgress = RegInit(false.B)
  val lastBeat = RegInit(maxBeats.U(counterWidth.W))
  val isLastBeat = WireDefault(beatCounter === lastBeat)
  val loadLastBeat = Mux(
    SidebandInterfaceFraming.headerOnly(io.in.bits(4, 0)),
    (headerBeats - 1).U,
    maxBeats.U
  )

  io.out.bits := dataReg(ncWidth - 1, 0)
  io.out.valid := inProgress
  io.outLast := inProgress && isLastBeat

  io.in.ready := !inProgress || isLastBeat

  when(inProgress) {
    when(!isLastBeat) {
      // Shifts by a constant, as a variable amount could infer a barrel shifter
      dataReg := dataReg >> ncWidth
      beatCounter := beatCounter + 1.U
    }.otherwise {
      // Next packet follows without a pause
      when(io.in.valid) {
        dataReg := io.in.bits
        lastBeat := loadLastBeat
        beatCounter := 0.U
      }.otherwise {
        inProgress := false.B
        beatCounter := 0.U
      }
    }
  }

  when(!inProgress && io.in.valid) {
    dataReg := io.in.bits
    lastBeat := loadLastBeat
    inProgress := true.B
    beatCounter := 0.U
  }
}

/** Assembles the packets from FDI or RDI and checks their headers.
  *
  * Pause ends a packet, and the next beat starts a new one. Only complete
  * packets are passed on. Each header is checked as soon as it has arrived, for
  * its parity and for the kinds accepted here. A packet is valid for only one
  * clock and is lost if it isn't taken then.
  */
class SidebandInterfaceDeserializer(
    sbMsgWidth: Int,
    ncWidth: Int,

    // Accepted opcodes, or None for all
    accepts: Option[UInt => Bool] = None
) extends Module {
  val io = IO(new Bundle {
    val in = Flipped(Valid(UInt(ncWidth.W)))
    val flushRegAccessCompletion = Input(Bool())
    val flushRegAccessRequest = Input(Bool())
    val out = Valid(
      UInt(sbMsgWidth.W)
    )
    val outInvalid = Output(Bool())
    val invalidatedRequest = Output(Bool())

    // Pulse for a header with a wrong CP. Data behind it is never passed on.
    val headerError = Output(Bool())

    // Pulse for a good header whose opcode isn't accepted. That packet is
    // never passed on.
    val headerRefused = accepts.map(_ => Output(Bool()))
  })

  require(
    sbMsgWidth == 128 && Seq(8, 16, 32).contains(ncWidth),
    s"FDI and RDI carry sideband packets over 8, 16 or 32 bits, got $ncWidth"
  )

  val numBeats = (sbMsgWidth / ncWidth)
  val maxBeats = numBeats - 1
  val headerBeats = 64 / ncWidth
  val counterWidth = max(1, log2Ceil(numBeats))

  val beatCounter = RegInit(0.U(counterWidth.W))
  val dataReg = RegInit(VecInit.fill(numBeats)(0.U(ncWidth.W)))
  val inProgress = RegInit(false.B)
  val invalidatePacket = RegInit(false.B)

  // First beat contains the opcode, so the length is known from then on. A
  // header has at least two beats.
  val lastBeat = RegInit(maxBeats.U(counterWidth.W))

  // Wrong bit in the opcode can turn a packet without data into one with
  // data, which would never arrive. So the header is checked alone.
  val headerIn =
    RegNext(io.in.valid && beatCounter === (headerBeats - 1).U, false.B)

  // Holds until the rest of the packet has arrived
  val headerBad = RegInit(false.B)
  io.headerError := headerIn && SidebandParity.cpWrong(dataReg.asUInt)

  // Packet of an undefined kind has no known length and can end early, so its
  // kind is also checked here
  val headerRefused = accepts
    .map(accepted =>
      headerIn && !io.headerError && !accepted(dataReg.asUInt(4, 0))
    )
    .getOrElse(false.B)
  io.headerRefused.foreach(_ := headerRefused)
  headerBad := inProgress && beatCounter =/= 0.U &&
    (io.headerError || headerRefused || headerBad)

  // Valid for one cycle only
  val packetEnded = inProgress && beatCounter === 0.U
  io.out.bits := dataReg.asUInt
  io.out.valid := packetEnded && !headerBad && !headerRefused
  val packetOpcode = dataReg.asUInt(4, 0)
  val packetIsRegRequest = SBM.isRegAccessRequest(packetOpcode)
  val packetIsRegCompletion = SBM.isRegAccessComplete(packetOpcode)
  val packetIsRegAccess = packetIsRegRequest || packetIsRegCompletion
  val flushThisPacket = (packetIsRegRequest && io.flushRegAccessRequest) ||
    (packetIsRegCompletion && io.flushRegAccessCompletion)

  // Completion that arrived before the flush is still good, so only a flush
  // during one of its beats counts
  io.outInvalid := io.out.valid && packetIsRegAccess && (invalidatePacket ||
    (packetIsRegRequest && io.flushRegAccessRequest))

  val partialPacket = inProgress && beatCounter =/= 0.U
  val abortingPacket = partialPacket && !io.in.valid
  io.invalidatedRequest :=
    (io.outInvalid && packetIsRegRequest) ||
      (abortingPacket && packetIsRegRequest && !headerBad &&
        (invalidatePacket || io.flushRegAccessRequest))

  val firstBeat = io.in.valid && beatCounter === 0.U
  val firstBeatOpcode = io.in.bits.pad(5)(4, 0)
  val invalidateFirstBeat = firstBeat &&
    ((SBM.isRegAccessRequest(firstBeatOpcode) && io.flushRegAccessRequest) ||
      (SBM.isRegAccessComplete(firstBeatOpcode) &&
        io.flushRegAccessCompletion))
  val invalidatePartialPacket = partialPacket && io.in.valid && flushThisPacket

  // Cleared with its packet, even if that is dropped for its header, or it
  // would drop the next one
  when(packetEnded || abortingPacket) {
    invalidatePacket := false.B
  }
  when(invalidateFirstBeat || invalidatePartialPacket) {
    invalidatePacket := true.B
  }

  val firstHeaderOnly =
    SidebandInterfaceFraming.headerOnly(firstBeatOpcode)

  // Beats come in consecutive cycles, so a pause ends the packet
  when(io.in.valid) {
    dataReg(beatCounter) := io.in.bits
    inProgress := true.B

    when(beatCounter =/= lastBeat) {
      beatCounter := beatCounter + 1.U
    }.otherwise {
      beatCounter := 0.U
    }
  }.otherwise {
    inProgress := false.B
    beatCounter := 0.U
  }

  when(firstBeat) {
    lastBeat := Mux(firstHeaderOnly, (headerBeats - 1).U, maxBeats.U)
    when(firstHeaderOnly) {
      for (i <- headerBeats until numBeats) dataReg(i) := 0.U
    }
  }
}

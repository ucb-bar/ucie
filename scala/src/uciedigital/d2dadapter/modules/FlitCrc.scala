package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.utils._

/** CRC of the flit formats, ready in the cycle of the last beat that it covers.
  */
object FlitCrc {
  val width = 16
  val polynomial = 0x8005
  val crcBytes = width / 8

  // Shorter messages are padded with zeros to this length
  val messageBytes = 128

  val serial = new SerialCrc(width, polynomial)

  // CRC of each single bit of a full message
  val messageColumns: IndexedSeq[Int] = serial.ofOnes(8 * messageBytes, 0)

  // CRC part of the bytes from `firstByte` on. The XOR of all parts is the CRC.
  def part(bytes: UInt, firstByte: Int): UInt =
    maskedPart(bytes, firstByte)(_ => true.B)

  // Every message starts and ends at an even byte
  val groupBytes = 2
  def maskedPart(bytes: UInt, firstByte: Int)(keepByte: Int => Bool): UInt =
    ParallelCrc.masked(
      bytes,
      columnsAt(bytes, firstByte),
      width,
      8 * groupBytes
    )(group => keepByte(groupBytes * group))

  private def columnsAt(bytes: UInt, firstByte: Int) =
    messageColumns.slice(8 * firstByte, 8 * firstByte + bytes.getWidth)
}

/** Sizes of a 256B flit. */
object Flit256B {
  val bytes = 256
  val halves = 2
  val halfBytes = bytes / halves

  // Message bytes of each half, by format
  val latOptMessage = halfBytes - FlitCrc.crcBytes
  val standardMessage = Seq(halfBytes, 114)
}

/** CRCs of the two halves of a 256B flit. */
class Flit256BCrc(nBytes: Int) extends Module {
  import Flit256B._

  require(
    bytes % nBytes == 0 && nBytes >= halfBytes / 2,
    s"no support for transfers of ${nBytes}B"
  )

  val beats = bytes / nBytes
  val halvesPerBeat = (nBytes / halfBytes).max(1)

  val io = IO(new Bundle {
    // Includes the header. The CRC bytes are ignored.
    val data = Input(UInt((8 * nBytes).W))
    val accept = Input(Bool())
    val beat = Input(UInt(log2Ceil(beats).max(1).W))
    val latencyOptimized = Input(Bool())

    // For each half in this beat, valid in its last beat
    val crc = Output(Vec(halvesPerBeat, UInt(FlitCrc.width.W)))

    // For the first half, valid in the last beat of the flit
    val firstCrc = Output(UInt(FlitCrc.width.W))

    // Received CRC differs. Without latency optimization both CRCs are at
    // the end of the flit.
    val wrong = Output(Vec(halvesPerBeat, Bool()))
    val firstWrong = Output(Bool())
  })

  // Bytes outside the message count as zeros
  private def covered(half: Bool, byte: Int): Bool =
    Mux(
      io.latencyOptimized,
      (byte < latOptMessage).B,
      Mux(
        half,
        (byte < standardMessage(1)).B,
        (byte < standardMessage(0)).B
      )
    )

  private def messagePart(bits: UInt, firstByte: Int, half: Bool): UInt =
    FlitCrc.maskedPart(bits, firstByte)(i => covered(half, firstByte + i))

  // CRC part of the first beat. `columns` already includes the zeros after it.
  val firstPart =
    Option.when(nBytes < halfBytes)(RegInit(0.U(FlitCrc.width.W)))
  firstPart.foreach { part =>
    val lastOfHalf = io.beat(0)
    when(io.accept && !lastOfHalf) {
      part := FlitCrc.part(io.data, 0)
    }
    io.crc(0) := part ^ messagePart(io.data, nBytes, io.beat(1))
  }
  if (nBytes >= halfBytes) {
    io.crc := VecInit(Seq.tabulate(halvesPerBeat) { h =>
      val half = if (halvesPerBeat == halves) (h == 1).B else io.beat(0)
      messagePart(
        io.data(8 * halfBytes * (h + 1) - 1, 8 * halfBytes * h),
        0,
        half
      )
    })
  }

  if (halvesPerBeat == halves) {
    io.firstCrc := io.crc(0)
  } else {
    val firstCrc = RegInit(0.U(FlitCrc.width.W))
    when(io.accept && io.beat === (beats / halves - 1).U) {
      firstCrc := io.crc(0)
    }
    io.firstCrc := firstCrc
  }

  // Last two bytes of a half
  private def crcField(end: Int): UInt =
    io.data(8 * end - 1, 8 * (end - FlitCrc.crcBytes))
  for (h <- 0 until halvesPerBeat) {
    io.wrong(h) := io.crc(h) =/= crcField(nBytes / halvesPerBeat * (h + 1))
  }
  io.firstWrong := io.firstCrc =/= crcField(nBytes - FlitCrc.crcBytes)
}

/** Sizes of a 68B flit. */
object Flit68B {
  val bytes = 68
  val headerBytes = 2
  val messageBytes = bytes - FlitCrc.crcBytes

  // Offset of each flit from the start position of the last one
  val slotBytes = 4

  // FDI has the header and the payload in the same place for every flit
  def crc(message: UInt): UInt = {
    require(message.getWidth == 8 * messageBytes)
    FlitCrc.part(message, 0)
  }
}

/** Checks each 68B flit where it lies in the beats. The check works for any
  * position, so no byte shifter is needed.
  */
class Flit68BCrcCheck(nBytes: Int, findsFirst: Boolean = false) extends Module {
  import Flit68B._

  require(nBytes == 64, s"no support for transfers of ${nBytes}B")
  val slots = nBytes / slotBytes

  val io = IO(new Bundle {
    val data = Input(UInt((8 * nBytes).W))
    val accept = Input(Bool())

    // Flit starts in this beat, in this slot
    val startSlot = Input(UInt(log2Ceil(slots).W))

    // Flit from the last beat ends here, with its CRC in the second half of
    // the slot
    val endSlot = Input(UInt(log2Ceil(slots).W))

    // Flit from the start of the last beat is wrong, whatever the slots say.
    // If it counts, `restart` puts the next one in the second slot of this
    // beat.
    val firstWrong = Option.when(findsFirst)(Output(Bool()))
    val restart = Option.when(findsFirst)(Input(Bool()))
    val wrong = Output(Bool())
  })

  private val beatBits = 8 * nBytes

  val startPart = RegInit(0.U(FlitCrc.width.W))
  when(io.accept) {
    val atSlot =
      FlitCrc.maskedPart(io.data, 0)(i => (i / slotBytes).U >= io.startSlot)

    // `restart` arrives late, so both cases are calculated ahead
    startPart := io.restart.foldLeft(atSlot) { (part, restart) =>
      val behindFirst = io.data(beatBits - 1, 8 * slotBytes)
      Mux(restart, FlitCrc.part(behindFirst, slotBytes), part)
    }
  }
  val endPart = FlitCrc.maskedPart(io.data, nBytes) { i =>
    val slot = (i / slotBytes).U
    if (i % slotBytes < slotBytes - FlitCrc.crcBytes) slot <= io.endSlot
    else slot < io.endSlot
  }

  // Parts belong to a message that starts with the beat, so the CRC is
  // moved to the start of the flit
  private val zerosBehind =
    8 * (FlitCrc.messageBytes - Flit68B.messageBytes)
  val crcPart = VecInit(Seq.tabulate(slots) { slot =>
    val end = 8 * slotBytes * (slot + 1)
    val field = io.data(end - 1, end - FlitCrc.width)
    val bitsBehind = beatBits - (end - FlitCrc.width)
    ParallelCrc(
      field,
      IndexedSeq.tabulate(FlitCrc.width)(i =>
        FlitCrc.serial.shift(1 << i, bitsBehind - zerosBehind)
      ),
      FlitCrc.width
    )
  })(io.endSlot)

  io.wrong := (startPart ^ endPart ^ crcPart).orR

  io.firstWrong.foreach { wrong =>
    val before = RegInit(0.U(FlitCrc.width.W))
    when(io.accept) { before := FlitCrc.part(io.data, 0) }
    val rest = Flit68B.messageBytes - nBytes
    val crc = before ^ FlitCrc.part(io.data(8 * rest - 1, 0), nBytes)
    wrong := crc =/= io.data(8 * slotBytes - 1, 8 * rest)
  }
}

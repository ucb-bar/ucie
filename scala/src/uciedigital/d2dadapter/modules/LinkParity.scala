package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._

/** Parity between the flits, which measures the quality of a running Link.
  *
  * After each block of data the transmit side inserts parity bytes, 64 bytes
  * for each 64 KB. Bit 0 of each is the parity of all data bytes at its
  * position. Both sides count every beat on RDI, so this sits between the flit
  * paths and RDI, which see such a beat as not ready or not valid.
  */
object LinkParity {
  val unitBytes = 64

  // 64, 128 or 256 bytes at a time
  val insertCodes = Seq(1, 2, 4)

  // Data for each parity byte
  val blockUnits = 1024

  // Bits in a parity log
  val logBytes = 64

  // Parity of less than a beat would shift all later data
  def fits(nBytes: Int, code: UInt): Bool =
    VecInit(
      Seq.tabulate(8)(c =>
        insertCodes.lift(c).exists(n => n * unitBytes % nBytes == 0).B
      )
    )(code)

  def mostBeats(nBytes: Int): Int = insertCodes.max * unitBytes / nBytes

  def lastBeat(nBytes: Int, code: UInt): UInt = {
    val beats = insertCodes.map(n => (n * unitBytes / nBytes).max(1))
    val width = log2Ceil(mostBeats(nBytes)).max(1)
    MuxLookup(code, (beats.last - 1).U(width.W))(
      beats.zipWithIndex.map { case (n, c) => c.U -> (n - 1).U(width.W) }
    )
  }

  def byteParity(data: UInt): UInt =
    VecInit(data.asBools.grouped(8).map(VecInit(_).asUInt.xorR).toSeq).asUInt

  // Bytes of a beat go to the Lanes in turn
  def byLane(bytes: UInt, widths: Seq[(Bool, Int)]): UInt = {
    val folded = widths.collect {
      case (isWidth, n) if n <= logBytes =>
        isWidth ->
          bytes.asBools
            .grouped(n)
            .map(VecInit(_).asUInt)
            .reduce(_ | _)
            .pad(logBytes)
    }
    MuxCase(bytes, folded)
  }
}

/** Position of the next beat in its block, and the parity so far. */
class LinkParityCount(nBytes: Int) {
  import LinkParity._
  private val beatWidth = log2Ceil(mostBeats(nBytes)).max(1)

  // One data beat for each parity beat
  private val round = RegInit(0.U(log2Ceil(blockUnits).W))
  val beat: UInt = RegInit(0.U(beatWidth.W))

  val isParity: Bool = RegInit(false.B)
  val sums: Vec[UInt] =
    RegInit(VecInit(Seq.fill(mostBeats(nBytes))(0.U(nBytes.W))))

  val halfway: Bool = round === (blockUnits / 2).U
  private def place(b: UInt): UInt =
    if (mostBeats(nBytes) == 1) 0.U else b(beatWidth - 1, 0)
  def sum: UInt = sums(place(beat))

  def advance(taken: Bool, last: UInt): Unit =
    when(taken) {
      beat := Mux(beat === last, 0.U, beat + 1.U)
      when(beat === last) {
        round := Mux(isParity, 0.U, round + 1.U)
        isParity := !isParity && round.andR
      }
      when(isParity) { sums(place(beat)) := 0.U }
    }
  def add(at: UInt, parity: UInt): Unit =
    sums(place(at)) := sums(place(at)) ^ parity
  def clear(): Unit = {
    round := 0.U
    beat := 0.U
    isParity := false.B
    sums.foreach(_ := 0.U)
  }
}

/** Inserts the parity bytes between the flits, which wait meanwhile. */
class LinkParityTx(nBytes: Int) extends Module {
  import LinkParity._

  val io = IO(new Bundle {
    // Both change only while the flit paths are shut
    val on = Input(Bool())
    val inserts = Input(UInt(3.W))

    // RDI is down
    val sink = Input(Bool())
    val busy = Output(Bool())

    // From the flit paths
    val irdy = Input(Bool())
    val valid = Input(Bool())
    val data = Input(UInt((8 * nBytes).W))
    val trdy = Output(Bool())
    val rdi = new Bundle {
      val irdy = Output(Bool())
      val valid = Output(Bool())
      val data = Output(UInt((8 * nBytes).W))
      val trdy = Input(Bool())
    }
  })

  val count = new LinkParityCount(nBytes)
  val runs = io.on && !io.sink
  val inserts = count.isParity
  val taken = runs && io.rdi.trdy && (inserts || io.irdy && io.valid)

  // Separates the CRC trees from the parity trees. Parity that follows directly
  // takes the last word from here.
  val waits = RegNext(taken && !inserts, false.B)
  val word = RegEnable(io.data, taken && !inserts)
  val waiting = byteParity(word)
  val waitingAt = RegEnable(count.beat, taken)

  when(waits) { count.add(waitingAt, waiting) }
  count.advance(taken, lastBeat(nBytes, io.inserts))
  when(!runs) { count.clear() }

  val parity = count.sum ^
    Mux(waits && waitingAt === count.beat, waiting, 0.U)
  val parityBytes =
    VecInit(parity.asBools.map(bit => Cat(0.U(7.W), bit))).asUInt

  // Parity follows without a gap, and a beat stays until RDI takes it
  io.rdi.irdy := io.irdy || inserts
  io.rdi.valid := io.valid || inserts
  io.rdi.data := Mux(inserts, parityBytes, io.data)
  io.trdy := io.rdi.trdy && !inserts
  io.busy := inserts
}

/** Checks and removes the parity bytes, without an added cycle. */
class LinkParityRx(nBytes: Int) extends Module {
  import LinkParity._

  val io = IO(new Bundle {
    // Both change only while this module is in reset
    val on = Input(Bool())
    val inserts = Input(UInt(3.W))

    // Beat that passes the gate
    val valid = Input(Bool())
    val data = Input(UInt((8 * nBytes).W))

    // Hides this beat from the flit paths
    val isParity = Output(Bool())

    // Only for a new Link, as errors are still reported after the gate has shut
    val errorReset = Input(Reset())

    // RDI bytes with an error. Each level holds for half a block, as the clock
    // may stop.
    val errors = Output(UInt(logBytes.W))
  })

  val count = new LinkParityCount(nBytes)
  val taken = io.on && io.valid

  // Bits 7 to 1 of a parity byte are reserved
  val received = VecInit(io.data.asBools.grouped(8).map(_.head).toSeq).asUInt
  val wrong = Mux(taken && count.isParity, received ^ count.sum, 0.U)

  when(taken && !count.isParity) {
    count.add(count.beat, byteParity(io.data))
  }
  count.advance(taken, lastBeat(nBytes, io.inserts))
  io.isParity := count.isParity

  val errors = withReset(io.errorReset)(RegInit(0.U(logBytes.W)))
  val folded =
    wrong.asBools.grouped(logBytes).map(VecInit(_).asUInt).reduce(_ | _)
  errors := Mux(taken && count.halfway, 0.U, errors) | folded
  io.errors := errors
}

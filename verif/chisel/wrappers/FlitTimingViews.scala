package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.{AfeParams, RdiParams}
import edu.berkeley.cs.uciedigital.d2dadapter._
import edu.berkeley.cs.uciedigital.logphy._

/** Longest paths of the flit formats, for a timing run. Every pin goes through
  * a flop, so a path starts and ends inside the module.
  *
  * CRC blocks and the PHY logic are the real ones. The few gates between them
  * stand for the flit paths of the Adapter.
  */
trait Flopped { this: Module =>
  def fromPin[T <: Data](gen: T): T = {
    val pin = IO(Input(gen))
    pin.suggestName(s"pin_${pins}")
    pins += 1
    RegNext(pin)
  }
  def toPin[T <: Data](value: T): Unit = {
    val pin = IO(Output(chiselTypeOf(value)))
    pin.suggestName(s"pin_${pins}")
    pins += 1
    pin := RegNext(value)
  }
  private var pins = 0
}

/** From FDI or the retry buffer through header, CRC and the PHY's transmit
  * logic to the Lanes.
  */
class FlitTxTimingView(afe: AfeParams, rdi: RdiParams)
    extends Module
    with Flopped {
  private val nBytes = rdi.nBytes
  val fromFdi = fromPin(UInt((8 * nBytes).W))
  val fromBuffer = fromPin(UInt((8 * nBytes).W))
  val replays = fromPin(Bool())
  val header = fromPin(UInt((8 * Flit68B.headerBytes).W))
  val headerAtEnd = fromPin(Bool())
  val latencyOptimized = fromPin(Bool())
  val beat = fromPin(UInt(2.W))
  val valid = fromPin(Bool())

  private def bytesOf(bits: UInt, n: Int = nBytes) =
    bits.asTypeOf(Vec(n, UInt(8.W)))

  val crc = Module(new Flit256BCrc(nBytes))
  val withHeader = WireInit(
    bytesOf(Mux(replays, fromBuffer, fromFdi))
  )
  for (i <- 0 until Flit68B.headerBytes) {
    when(beat === 0.U && !headerAtEnd) {
      withHeader(i) := bytesOf(header, 2)(i)
    }
    when(beat === 3.U && headerAtEnd) {
      withHeader(236 % nBytes + i) := bytesOf(header, 2)(i)
    }
  }
  crc.io.data := withHeader.asUInt
  crc.io.beat := beat
  crc.io.latencyOptimized := latencyOptimized

  val lpData = WireInit(withHeader)
  for (i <- 0 until FlitCrc.crcBytes) {
    when(beat === 3.U || (beat === 1.U && latencyOptimized)) {
      lpData(nBytes - 2 + i) := bytesOf(crc.io.crc(0), 2)(i)
    }
    when(beat === 3.U && !latencyOptimized) {
      lpData(nBytes - 4 + i) := bytesOf(crc.io.firstCrc, 2)(i)
    }
  }

  val phy = Module(new MainbandTxController(afe, rdi))
  phy.io.rdi.lpIrdy := valid
  phy.io.rdi.lpValid := valid
  phy.io.rdi.lpData := lpData.asUInt
  phy.io.ctrl := fromPin(chiselTypeOf(phy.io.ctrl))
  phy.io.compose.mainbandActive := fromPin(Bool())
  phy.io.compose.laneReversal := fromPin(Bool())
  phy.io.compose.lfsr := fromPin(chiselTypeOf(phy.io.compose.lfsr))
  phy.io.compose.patternSelected := fromPin(Bool())
  phy.io.compose.patternData := fromPin(chiselTypeOf(phy.io.compose.lfsr))
  phy.io.compose.parkActive := fromPin(Bool())
  phy.io.compose.parkLevel := fromPin(chiselTypeOf(phy.io.compose.parkLevel))
  phy.io.lanes.ready := fromPin(Bool())
  crc.io.accept := valid && phy.io.rdi.plTrdy
  toPin(phy.io.lanes.bits)
  toPin(phy.io.rdi.plTrdy)
}

/** From the PHY word through the aligner, the descrambler and the byte
  * gathering, connected as in MainbandRxDomain.
  */
abstract class FlitRxFront(afe: AfeParams, rdi: RdiParams)
    extends Module
    with Flopped {
  val lanes = fromPin(new MainbandLanes(afe.mbLanes, afe.mbSerializerRatio))
  val lanesValid = fromPin(Bool())
  val active = fromPin(Bool())

  val aligner = Module(new MainbandRxAligner(afe))
  aligner.io.in := lanes
  aligner.io.inValid := lanesValid
  aligner.io.active := active
  aligner.io.test := fromPin(chiselTypeOf(aligner.io.test))

  val awaitBurst = RegInit(true.B)
  when(!active) {
    awaitBurst := true.B
  }.elsewhen(aligner.io.burstStart) {
    awaitBurst := false.B
  }
  val live = lanesValid && active && !(awaitBurst && !aligner.io.burstStart)

  val descrambler = Module(new MainbandRxDescrambler(afe))
  descrambler.io.in := aligner.io.out
  descrambler.io.advance := live
  descrambler.io.advanceWord := fromPin(Bool())
  descrambler.io.wordGroups :=
    fromPin(chiselTypeOf(descrambler.io.wordGroups))
  descrambler.io.resetLfsr := fromPin(Bool())

  val controller = Module(new MainbandRxController(afe, rdi))
  controller.io.lanes.valid := live
  controller.io.lanes.bits := descrambler.io.out
  controller.io.ctrl.clear := !active
  controller.io.ctrl.clearFramingHistory := fromPin(Bool())
  controller.io.ctrl.localRxFunctionalLanes := fromPin(UInt(3.W))
  val suppress = fromPin(Bool())
  val plValid = controller.io.rdi.plValid && active && !suppress
  val plData = Mux(active, controller.io.rdi.plData, 0.U)

  // User's queue takes each beat at the edge with which it arrives
  def toQueue(valid: Bool, data: UInt): Unit = {
    val places = 8
    val place = RegInit(0.U(log2Ceil(places).W))
    val rows = Reg(Vec(places, UInt(data.getWidth.W)))
    when(valid) {
      place := place + 1.U
      rows(place) := data
    }
    val read = fromPin(UInt(log2Ceil(places).W))
    toPin(rows(read))
  }
}

/** Receive path of the 256B formats up to the CRC check. */
class Flit256BRxTimingView(afe: AfeParams, rdi: RdiParams)
    extends FlitRxFront(afe, rdi) {
  val latencyOptimized = fromPin(Bool())
  val headerAtEnd = fromPin(Bool())
  val beat = RegInit(0.U(2.W))
  when(plValid) { beat := beat + 1.U }

  val crc = Module(new Flit256BCrc(rdi.nBytes))
  crc.io.data := plData
  crc.io.accept := plValid
  crc.io.beat := beat
  crc.io.latencyOptimized := latencyOptimized

  // Number may come with the last beat, beside the CRC
  val bytes = plData.asTypeOf(Vec(rdi.nBytes, UInt(8.W)))
  def number(at: Int) = Cat(bytes(at)(3, 0), bytes(at + 1)(3, 0))
  val early = RegEnable(number(0), plValid && beat === 0.U)
  val expected = RegInit(1.U(8.W))
  val asExpected =
    Mux(headerAtEnd, number(236 % rdi.nBytes), early) === expected

  val ends = plValid && (beat === 3.U || (beat === 1.U && latencyOptimized))
  val wrong = crc.io.wrong(0) || (!latencyOptimized && crc.io.firstWrong)
  val drop = wrong || !asExpected
  toPin(ends)
  toPin(ends && drop)
  when(ends && !drop && beat === 3.U) { expected := expected + 1.U }
  toQueue(plValid, plData)
}

/** Receive path of the 68B format up to the CRC check. */
class Flit68BRxTimingView(afe: AfeParams, rdi: RdiParams)
    extends FlitRxFront(afe, rdi) {
  val nBytes = rdi.nBytes
  val slot = RegInit(0.U(log2Ceil(nBytes / Flit68B.slotBytes).W))
  val started = RegInit(false.B)
  val before = RegEnable(plData, plValid)
  when(plValid) {
    slot := slot + 1.U
    started := true.B
  }

  val check = Module(new Flit68BCrcCheck(nBytes))
  check.io.data := plData
  check.io.accept := plValid
  check.io.startSlot := slot
  check.io.endSlot := slot - 1.U

  // Payload lies behind the header, across the two beats
  val both = Cat(plData, before)
  val payload = VecInit(Seq.tabulate(nBytes / Flit68B.slotBytes) { s =>
    val first = s * Flit68B.slotBytes + Flit68B.headerBytes
    both(8 * (first + nBytes) - 1, 8 * first)
  })(check.io.endSlot)
  toQueue(plValid && started && !check.io.wrong, payload)
}

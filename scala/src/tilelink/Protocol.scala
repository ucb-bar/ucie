package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._
import org.chipsalliance.cde.config.Parameters
import org.chipsalliance.diplomacy.lazymodule._
import freechips.rocketchip.diplomacy.BufferParams
import freechips.rocketchip.tilelink.TLBundle

// Streaming protocols over UCIe. See docs/streaming-protocol.md.

sealed trait UcieFlowControl
object UcieFlowControl {
  case object Credits extends UcieFlowControl
  case object NoCredits extends UcieFlowControl // Beats that find a full rx buffer are dropped
}

case class UcieStreamChannel(
    name: String,
    gen: Data,
    priority: Int = 0 // Higher goes first; ties go to the lower channel index
)

// Channels in one pool share credits and an rx buffer, so they stay in order
case class UcieCreditPool(channels: UcieStreamChannel*) {
  require(channels.nonEmpty, "a credit pool needs at least one channel")
}

// Frame layout. Channels are tagged in order, pool by pool.
case class UcieStreamLayout(
    pools: Seq[UcieCreditPool],
    flowControl: UcieFlowControl,
    creditBits: Int
) {
  require(pools.nonEmpty, "a streaming protocol needs at least one pool")

  val channels: Seq[UcieStreamChannel] = pools.flatMap(_.channels)
  val nChannels = channels.size
  val nPools = pools.size
  val poolOf: Seq[Int] = // Pool index of each channel
    pools.zipWithIndex.flatMap { case (pool, p) => pool.channels.map(_ => p) }
  val credits = flowControl == UcieFlowControl.Credits
  val tagBits = log2Ceil(nChannels)
  val headerBits = if (credits) 2 + nPools * creditBits else 0
  val payloadBits = channels.map(_.gen.getWidth)
  val recordBits = payloadBits.map(_ + headerBits)
  val frameBits = recordBits.max + tagBits

  def poolChannels(p: Int): Seq[Int] =
    (0 until nChannels).filter(poolOf(_) == p)
}

class UcieStreamEngineStatus(nChannels: Int, nPools: Int, payloadBits: Int)
    extends Bundle {
  val rxOverflow = Bool() // Sticky: a received beat was dropped
  val rxDropped = UInt(32.W) // Saturating
  val avail = Vec(nPools, Bool()) // Pool has a credit
  val rxBeat = Vec(nChannels, Bool())
  val rxEnq = Vec(nChannels, Bool())
  val rxPayload = UInt(payloadBits.W)
}

// Arbitration, framing, flow control and rx buffering for a streaming protocol
class UcieStreamEngine(
    params: UcieTLParams,
    val pools: Seq[UcieCreditPool],
    val flowControl: UcieFlowControl
) extends Module {
  val layout = UcieStreamLayout(pools, flowControl, params.creditBits)
  val creditBits = params.creditBits

  val io = IO(new Bundle {
    val txBeats = Flipped(MixedVec(layout.channels.map(c => Decoupled(c.gen))))
    val rxBeats = MixedVec(layout.channels.map(c => Decoupled(c.gen)))
    val tx = Decoupled(UInt(layout.frameBits.W))
    val rx = Flipped(Valid(UInt(layout.frameBits.W))) // No backpressure
    val creditFlowEnable = Input(Bool()) // false holds the credit counters at their defaults
    val creditRetEnable = Input(Bool())
    val status = Output(
      new UcieStreamEngineStatus(layout.nChannels, layout.nPools, layout.payloadBits.max)
    )
  })

  // ---------------------------------------------------------------- receive

  // One rx buffer per pool. Entries are {channel index within the pool, payload}.
  val poolIdxBits = (0 until layout.nPools).map(p => log2Ceil(layout.poolChannels(p).size))
  val poolPayloadBits =
    (0 until layout.nPools).map(p => layout.poolChannels(p).map(layout.payloadBits).max)
  val rxBuffers = (0 until layout.nPools).map { p =>
    Module(
      new Queue(
        UInt((poolIdxBits(p) + poolPayloadBits(p)).W),
        params.tlBufferDepth
      )
    )
  }

  val rxTag =
    if (layout.tagBits == 0) 0.U else io.rx.bits(layout.tagBits - 1, 0)
  val rxIsCh = (0 until layout.nChannels).map(c => rxTag === c.U)
  val rxRecord = (0 until layout.nChannels).map { c =>
    io.rx.bits(layout.tagBits + layout.recordBits(c) - 1, layout.tagBits)
  }
  val rxPayloads = (0 until layout.nChannels).map(c => rxRecord(c)(layout.payloadBits(c) - 1, 0))
  val rxBeatValid = (0 until layout.nChannels).map { c =>
    if (layout.credits) rxRecord(c)(layout.recordBits(c) - 1) else true.B
  }
  val rxBeat = (0 until layout.nChannels).map(c => io.rx.valid && rxIsCh(c) && rxBeatValid(c))

  for (p <- 0 until layout.nPools) {
    val chs = layout.poolChannels(p)
    val enq = rxBuffers(p).io.enq
    enq.valid := chs.map(rxBeat).reduce(_ || _)
    val entries = chs.zipWithIndex.map { case (c, j) =>
      val payload = rxPayloads(c).pad(poolPayloadBits(p))
      if (poolIdxBits(p) == 0) payload else Cat(j.U(poolIdxBits(p).W), payload)
    }
    enq.bits :=
      (if (chs.size == 1) entries.head else Mux1H(chs.map(rxIsCh), entries))

    val deq = rxBuffers(p).io.deq
    val idx =
      if (poolIdxBits(p) == 0) 0.U
      else deq.bits(poolIdxBits(p) + poolPayloadBits(p) - 1, poolPayloadBits(p))
    deq.ready := false.B
    for ((c, j) <- chs.zipWithIndex) {
      val out = io.rxBeats(c)
      val mine = if (chs.size == 1) true.B else idx === j.U
      out.valid := deq.valid && mine
      out.bits := deq.bits(layout.payloadBits(c) - 1, 0).asTypeOf(out.bits)
      when(mine) { deq.ready := out.ready }
    }
  }

  // Drop beats that find their buffer full. With credits, the partner overran them.
  val rxDrop = (0 until layout.nPools)
    .map(p => rxBuffers(p).io.enq.valid && !rxBuffers(p).io.enq.ready)
    .reduce(_ || _)
  val rxOverflow = RegInit(false.B)
  val rxDropped = RegInit(0.U(32.W))
  when(rxDrop) {
    rxOverflow := true.B
    when(!rxDropped.andR) { rxDropped := rxDropped + 1.U }
  }

  // ------------------------------------------------------------------- send

  // A channel can send when no higher-priority channel has a beat
  def ahead(c: Int, o: Int): Boolean = {
    val (pc, po) = (layout.channels(c).priority, layout.channels(o).priority)
    po > pc || (po == pc && o < c)
  }
  val clear = (0 until layout.nChannels).map { c =>
    !(0 until layout.nChannels)
      .filter(ahead(c, _))
      .map(io.txBeats(_).valid)
      .foldLeft(false.B)(_ || _)
  }
  val avail = Wire(Vec(layout.nPools, Bool()))
  for (c <- 0 until layout.nChannels) {
    io.txBeats(c).ready := io.tx.ready && avail(layout.poolOf(c)) && clear(c)
  }
  val beatFire = (0 until layout.nChannels).map(io.txBeats(_).fire)
  val beatOffered = (0 until layout.nChannels).map { c =>
    io.txBeats(c).valid && avail(layout.poolOf(c)) && clear(c)
  }

  // Credit-only frames go out with channel 0's tag
  val picked = (0 until layout.nChannels).map(c => io.txBeats(c).valid && clear(c))
  val anyPicked = picked.reduce(_ || _)
  val txSel = (0 until layout.nChannels).map { c =>
    if (c == 0) picked(c) || !anyPicked else picked(c)
  }

  // ---------------------------------------------------------------- credits

  val owed = Seq.fill(layout.nPools)(RegInit(0.U(creditBits.W))) // Credits to return to the partner
  val creditRetValid = WireDefault(false.B)

  val creditCounters: Seq[CreditCounter] = if (layout.credits) {
    val creditRetTimer = RegInit(0.U(params.creditRetTimerWidth.W))
    creditRetTimer := creditRetTimer + 1.U
    val creditsFull = owed.map(_ === 0.U).reduce(_ && _)
    creditRetValid := (beatFire.reduce(_ || _) ||
      creditRetTimer === (1 << params.creditRetTimerWidth - 1).U ||
      owed.map(_ > params.creditRetThreshhold.U).reduce(_ || _)) &&
      !creditsFull &&
      io.creditRetEnable

    // Owed credits only clear once the frame carrying them is sent
    val creditRetSent = creditRetValid && io.tx.fire
    for (p <- 0 until layout.nPools) {
      when(rxBuffers(p).io.deq.fire) { owed(p) := owed(p) + 1.U }
      when(creditRetSent) {
        owed(p) := Mux(rxBuffers(p).io.deq.fire, 1.U, 0.U)
      }
    }

    def field(c: Int, p: Int): UInt = {
      val lo = layout.payloadBits(c) + (layout.nPools - 1 - p) * creditBits
      rxRecord(c)(lo + creditBits - 1, lo)
    }
    val rxCreditValid = io.rx.valid &&
      Mux1H(rxIsCh, (0 until layout.nChannels).map(c => rxRecord(c)(layout.recordBits(c) - 2)))
    (0 until layout.nPools).map { p =>
      val counter = Module(
        new CreditCounter(params.creditCounterSize, params.tlBufferDepth)
      )
      counter.io.used := layout.poolChannels(p).map(beatFire).reduce(_ || _)
      counter.io.ret.valid := rxCreditValid
      counter.io.ret.bits := Mux1H(rxIsCh, (0 until layout.nChannels).map(field(_, p)))
      counter.io.mode := io.creditFlowEnable
      avail(p) := counter.io.avail
      counter
    }
  } else {
    avail.foreach(_ := true.B)
    Nil
  }

  // ------------------------------------------------------------------ frame

  def record(c: Int): UInt = {
    val payload = io.txBeats(c).bits.asUInt
    if (layout.credits) Cat(Seq(beatFire(c), creditRetValid) ++ owed :+ payload)
    else payload
  }
  def framed(c: Int): UInt = {
    val f = if (layout.tagBits == 0) record(c) else Cat(record(c), c.U(layout.tagBits.W))
    f.pad(layout.frameBits)
  }
  io.tx.valid := beatOffered.reduce(_ || _) || creditRetValid
  io.tx.bits := Mux1H(txSel, (0 until layout.nChannels).map(framed))

  io.status.rxOverflow := rxOverflow
  io.status.rxDropped := rxDropped
  io.status.avail := avail
  io.status.rxBeat := VecInit(rxBeat)
  io.status.rxEnq := VecInit((0 until layout.nChannels).map { c =>
    rxBeat(c) && rxBuffers(layout.poolOf(c)).io.enq.ready
  })
  io.status.rxPayload :=
    Mux1H(rxIsCh, rxPayloads.map(_.pad(layout.payloadBits.max)))
}

// TL A/D beats at the fixed wire widths
class UcieTLPortIO extends Bundle {
  val managerA = Flipped(Decoupled(new UcieTLBundleA))
  val managerD = Decoupled(new UcieTLBundleD)
  val clientA = Decoupled(new UcieTLBundleA)
  val clientD = Flipped(Decoupled(new UcieTLBundleD))
}

class UcieStreamingProtocolIO(frameBits: Int) extends Bundle {
  val tl = new UcieTLPortIO
  val tx = Decoupled(UInt(frameBits.W))
  val rx = Flipped(Valid(UInt(frameBits.W)))
  val creditFlowEnable = Input(Bool())
  val creditRetEnable = Input(Bool())
  val rxOverflow = Output(Bool())
  val rxDropped = Output(UInt(32.W))
}

abstract class UcieStreamingProtocol(val params: UcieTLParams)(implicit
    p: Parameters
) extends LazyModule {
  def pools: Seq[UcieCreditPool] // Order sets the channel tags, so it is part of the wire format
  def flowControl: UcieFlowControl = UcieFlowControl.Credits

  // Only call during module elaboration
  def frameBits: Int =
    UcieStreamLayout(pools, flowControl, params.creditBits).frameBits

  override def module: UcieStreamingProtocolImp
}

// Subclasses connect io.tl to engine.io.txBeats and engine.io.rxBeats
abstract class UcieStreamingProtocolImp(outer: UcieStreamingProtocol)
    extends LazyModuleImp(outer) {
  val engine = Module(
    new UcieStreamEngine(outer.params, outer.pools, outer.flowControl)
  )
  val io = IO(new UcieStreamingProtocolIO(engine.layout.frameBits))

  io.tx <> engine.io.tx
  engine.io.rx := io.rx
  engine.io.creditFlowEnable := io.creditFlowEnable
  engine.io.creditRetEnable := io.creditRetEnable
  io.rxOverflow := engine.io.status.rxOverflow
  io.rxDropped := engine.io.status.rxDropped
}

// Set by UcieTLParams.protocol
trait UcieProtocolFactory {
  def build(params: UcieTLParams)(implicit p: Parameters): UcieStreamingProtocol
}

object UcieStreamingProtocol {

  // Connects a protocol's fixed-width TL ports to the link's manager and client ports
  def connectTL(
      port: UcieTLPortIO,
      manager: TLBundle,
      client: TLBundle,
      managerBuffer: BufferParams = BufferParams.none
  ): Unit = {
    // TODO: width converter instead of requiring 32-byte ports
    for ((name, tl) <- Seq("manager" -> manager, "client" -> client))
      require(
        tl.params.dataBits == UcieTLFrame.dataBits,
        s"UCIe TL $name port is ${tl.params.dataBits / 8} bytes wide; the " +
          s"wire format needs ${UcieTLFrame.beatBytes}"
      )
    val managerA = managerBuffer(manager.a)
    port.managerA.valid := managerA.valid
    port.managerA.bits := UcieTLFrame.fromTL(managerA.bits)
    managerA.ready := port.managerA.ready
    manager.d <> managerBuffer(
      port.managerD.map(UcieTLFrame.toTL(_, manager.d.bits))
    )
    client.a <> port.clientA.map(UcieTLFrame.toTL(_, client.a.bits))
    port.clientD.valid := client.d.valid
    port.clientD.bits := UcieTLFrame.fromTL(client.d.bits)
    client.d.ready := port.clientD.ready
  }
}

// TileLink: A and D in separate pools, D first
class UcieTLProtocol(params: UcieTLParams)(implicit p: Parameters)
    extends UcieStreamingProtocol(params) {
  def pools: Seq[UcieCreditPool] = Seq(
    UcieCreditPool(UcieStreamChannel("a", new UcieTLBundleA)),
    UcieCreditPool(UcieStreamChannel("d", new UcieTLBundleD, priority = 1))
  )

  override lazy val module = new UcieTLProtocolImp(this)
}

object UcieTLProtocol extends UcieProtocolFactory {
  def build(params: UcieTLParams)(implicit p: Parameters) =
    new UcieTLProtocol(params)
}

class UcieTLProtocolImp(outer: UcieTLProtocol)
    extends UcieStreamingProtocolImp(outer) {
  val params = outer.params
  engine.io.txBeats(0) <> io.tl.managerA
  engine.io.txBeats(1) <> io.tl.clientD
  io.tl.clientA <> engine.io.rxBeats(0)
  io.tl.managerD <> engine.io.rxBeats(1)
  dontTouch(io.tl.managerD.bits.opcode)

  // Latency monitor printfs. Log formats are in docs/streaming-protocol.md.
  if (params.latencyMonitor) {
    val managerA = io.tl.managerA
    val managerD = io.tl.managerD
    val clientA = io.tl.clientA
    val clientD = io.tl.clientD
    val status = engine.io.status
    val dAvail = status.avail(1)
    val cycle = RegInit(0.U(64.W))
    cycle := cycle + 1.U
    def chan(isD: Bool): UInt = Mux(isD, 'D'.U(8.W), 'A'.U(8.W))
    val txIsD = UcieTLFrame.isD(io.tx.bits)
    val rxIsD = UcieTLFrame.isD(io.rx.bits)
    val rxTlValid = status.rxBeat.asUInt.orR
    when(io.tx.fire && (clientD.fire || managerA.fire)) {
      printf("ucie-lat tx %c %d\n", chan(txIsD), cycle)
    }
    when(rxTlValid) {
      printf("ucie-lat rx %c %d\n", chan(rxIsD), cycle)
    }
    val txHasBeat = clientD.fire || managerA.fire
    when(io.tx.fire) {
      printf(
        "ucie-frm %m %c %d\n",
        Mux(txHasBeat, chan(txIsD), 'C'.U(8.W)),
        cycle
      )
    }
    when(rxTlValid) {
      printf("ucie-frx %m %c %d\n", chan(rxIsD), cycle)
    }

    def req(ev: String, valid: Bool, source: UInt): Unit =
      when(valid) {
        printf(s"ucie-req %m $ev %d %d\n", source, cycle)
      }
    val rxA = status.rxPayload.asTypeOf(new UcieTLBundleA)
    val rxD = status.rxPayload.asTypeOf(new UcieTLBundleD)
    val aWaiting = RegInit(false.B)
    when(managerA.fire) {
      aWaiting := false.B
    }.elsewhen(managerA.valid) {
      aWaiting := true.B
    }
    req("av", managerA.valid && !aWaiting, managerA.bits.source)
    req("af", managerA.fire, managerA.bits.source)
    req("ra", status.rxEnq(0), rxA.source)
    req("ca", clientA.fire, clientA.bits.source)

    // Cycles a waiting client D beat spent without tx.ready or without a D credit
    val dWaiting = RegInit(false.B)
    val dNotReady = RegInit(0.U(32.W))
    val dNoCredit = RegInit(0.U(32.W))
    when(clientD.fire) {
      dWaiting := false.B
      dNotReady := 0.U
      dNoCredit := 0.U
    }.elsewhen(clientD.valid) {
      dWaiting := true.B
      dNotReady := dNotReady + !io.tx.ready
      dNoCredit := dNoCredit + !dAvail
    }
    req("dv", clientD.valid && !dWaiting, clientD.bits.source)
    when(clientD.fire) {
      printf(
        "ucie-dst %m %d %d %d %d\n",
        clientD.bits.source,
        dNotReady,
        dNoCredit,
        cycle
      )
    }
    req("cd", clientD.fire, clientD.bits.source)
    req("rd", status.rxEnq(1), rxD.source)
    req("md", managerD.fire, managerD.bits.source)
  }
}

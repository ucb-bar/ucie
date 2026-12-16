package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._
import org.chipsalliance.cde.config.Parameters
import org.chipsalliance.diplomacy.lazymodule._
import freechips.rocketchip.diplomacy.BufferParams
import freechips.rocketchip.regmapper.RegField
import freechips.rocketchip.tilelink.{TLBundle, TLRegisterNode}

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

// Channels and pools of a protocol. Channels are numbered in order, pool by pool.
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
  val payloadBits = channels.map(_.gen.getWidth)

  def poolChannels(p: Int): Seq[Int] =
    (0 until nChannels).filter(poolOf(_) == p)
}

// One frame's contents, before packing and after unpacking
class UcieFrameContents(layout: UcieStreamLayout) extends Bundle {
  val channel = UInt(log2Up(layout.nChannels).W)
  val beatValid = Bool()
  val creditValid = Bool()
  val credits = Vec(layout.nPools, UInt(layout.creditBits.W))
  val payload = UInt(layout.payloadBits.max.W) // Zero-extended
}

sealed trait UcieFrameField
object UcieFrameField {
  case object BeatValid extends UcieFrameField
  case object CreditValid extends UcieFrameField
  case object Credits extends UcieFrameField // Every pool's credits, pool 0 first
  case class Credit(pool: Int, bits: Int = 0) extends UcieFrameField // 0: UcieTLParams.creditBits
  case class Tag(bits: Int = 0) extends UcieFrameField // 0: just wide enough for the channels
  case class Payload(padTo: Int = 0) extends UcieFrameField // 0: each channel's own width
  case class Pad(bits: Int) extends UcieFrameField
}

// The fields of a frame, MSB first. Set with UcieTLParams.frameFormat.
case class UcieFrameFormat(fields: UcieFrameField*) {
  import UcieFrameField._

  // The fields of channel c's frames, with concrete widths. Credit fields are
  // dropped without credits, and a default-width tag with one channel.
  def resolve(l: UcieStreamLayout, c: Int): Seq[UcieFrameField] = fields.flatMap {
    case BeatValid | CreditValid | Credit(_, _) | Credits if !l.credits => Nil
    case Credits => (0 until l.nPools).map(Credit(_, l.creditBits))
    case Credit(p, b) => Seq(Credit(p, if (b == 0) l.creditBits else b))
    case Tag(0) if l.nChannels == 1 => Nil
    case Tag(b) => Seq(Tag(if (b == 0) log2Ceil(l.nChannels) else b))
    case Payload(b) => Seq(Payload(if (b == 0) l.payloadBits(c) else b))
    case f => Seq(f)
  }

  def width(f: UcieFrameField): Int = f match {
    case BeatValid | CreditValid => 1
    case Credit(_, b) => b
    case Tag(b) => b
    case Payload(b) => b
    case Pad(b) => b
    case Credits => throw new IllegalArgumentException("resolve Credits first")
  }

  // (field, hi, lo) of channel c's frames
  def ranges(l: UcieStreamLayout, c: Int): Seq[(UcieFrameField, Int, Int)] = {
    val fs = resolve(l, c)
    val los = fs.map(width).scanRight(0)(_ + _).tail
    fs.zip(los).map { case (f, lo) => (f, lo + width(f) - 1, lo) }
  }

  def frameBits(l: UcieStreamLayout): Int =
    (0 until l.nChannels).map(resolve(l, _).map(width).sum).max

  def check(l: UcieStreamLayout): Unit = {
    val fs = resolve(l, 0)
    def count(p: PartialFunction[UcieFrameField, Boolean]): Int =
      fs.count(p.applyOrElse(_, (_: UcieFrameField) => false))
    require(count { case Payload(_) => true } == 1, "a frame format needs one Payload")
    val tags = count { case Tag(_) => true }
    require(tags <= 1, "a frame format can have only one Tag")
    require(tags == 1 || l.nChannels == 1, "a frame format with several channels needs a Tag")
    // Explicit widths, as written
    fields.foreach {
      case Tag(b) if b > 0 =>
        require(b >= log2Ceil(l.nChannels), s"Tag($b) is too narrow for ${l.nChannels} channels")
      case Payload(b) if b > 0 =>
        require(b >= l.payloadBits.max, s"Payload(padTo = $b) is narrower than the ${l.payloadBits.max}-bit payload")
      case Credit(p, b) =>
        require(p < l.nPools, s"Credit($p) names a pool that does not exist")
        require(b == 0 || b >= l.creditBits, s"Credit($p, $b) is narrower than ${l.creditBits} credit bits")
      case Pad(b) => require(b > 0, "Pad needs a positive width")
      case _ =>
    }
    if (l.credits) {
      require(count { case BeatValid => true } == 1, "a frame format with credits needs one BeatValid")
      require(count { case CreditValid => true } == 1, "a frame format with credits needs one CreditValid")
      for (p <- 0 until l.nPools)
        require(count { case Credit(q, _) => q == p } == 1, s"a frame format with credits needs one credit field for pool $p")
    }
    // The receiver reads the tag before it knows the channel
    val tagAt = (0 until l.nChannels).map(c => ranges(l, c).collectFirst { case (Tag(_), _, lo) => lo })
    require(tagAt.distinct.size == 1, s"the tag moves with the channel (bits ${tagAt.flatten.mkString(", ")}); put it below the payload or pad the payload")
  }

  def pack(l: UcieStreamLayout, x: UcieFrameContents): UInt = {
    val frames = (0 until l.nChannels).map { c =>
      val bits: Seq[UInt] = resolve(l, c).map {
        case BeatValid => x.beatValid
        case CreditValid => x.creditValid
        case Credit(p, b) => x.credits(p).pad(b)
        case Tag(b) => c.U(b.W)
        case Payload(b) => x.payload(l.payloadBits(c) - 1, 0).pad(b)
        case Pad(b) => 0.U(b.W)
        case Credits => 0.U
      }
      Cat(bits).pad(frameBits(l))
    }
    Mux1H((0 until l.nChannels).map(x.channel === _.U), frames)
  }

  def unpack(l: UcieStreamLayout, frame: UInt): UcieFrameContents = {
    val x = Wire(new UcieFrameContents(l))
    def bits(c: Int)(p: PartialFunction[UcieFrameField, Boolean]): UInt = {
      val (_, hi, lo) = ranges(l, c).find(r => p.applyOrElse(r._1, (_: UcieFrameField) => false)).get
      frame(hi, lo)
    }
    def fit(u: UInt, w: Int): UInt = u.pad(w)(w - 1, 0)

    x.channel := ranges(l, 0)
      .collectFirst { case (Tag(_), hi, lo) => fit(frame(hi, lo), x.channel.getWidth) }
      .getOrElse(0.U)
    val isCh = (0 until l.nChannels).map(x.channel === _.U)
    def pick(w: Int)(p: PartialFunction[UcieFrameField, Boolean]): UInt =
      Mux1H(isCh, (0 until l.nChannels).map(c => fit(bits(c)(p), w)))

    x.payload := Mux1H(
      isCh,
      (0 until l.nChannels).map { c =>
        bits(c) { case Payload(_) => true }(l.payloadBits(c) - 1, 0).pad(l.payloadBits.max)
      }
    )
    if (l.credits) {
      x.beatValid := pick(1) { case BeatValid => true }.asBool
      x.creditValid := pick(1) { case CreditValid => true }.asBool
      for (p <- 0 until l.nPools)
        x.credits(p) := pick(l.creditBits) { case Credit(q, _) => q == p }
    } else {
      x.beatValid := true.B
      x.creditValid := false.B
      x.credits.foreach(_ := 0.U)
    }
    x
  }

  // Bit ranges of every channel's frames, with payload fields indented below the payload
  def describe(l: UcieStreamLayout): String = {
    def range(hi: Int, lo: Int) = if (hi == lo) s"[$hi]" else s"[$hi:$lo]"
    val out = new StringBuilder(s"UCIe frame format, ${frameBits(l)} bits\n")
    for (c <- 0 until l.nChannels) {
      val ch = l.channels(c)
      out ++= s"  channel ${ch.name} (tag $c)\n"
      for ((f, hi, lo) <- ranges(l, c)) {
        val name = f match {
          case BeatValid => "beatValid"
          case CreditValid => "creditValid"
          case Credit(p, _) => s"credit$p"
          case Tag(_) => "tag"
          case Payload(_) => s"payload (${ch.gen.getClass.getSimpleName})"
          case _ => "pad"
        }
        out ++= f"    ${range(hi, lo)}%-12s $name\n"
        (f, ch.gen) match {
          case (Payload(_), b: Bundle) =>
            for ((n, fhi, flo) <- UcieWireBundle.ranges(b))
              out ++= f"      ${range(lo + fhi, lo + flo)}%-12s $n\n"
          case _ =>
        }
      }
    }
    out.toString
  }
}

object UcieFrameFormat {
  import UcieFrameField._
  val default = UcieFrameFormat(BeatValid, CreditValid, Credits, Payload(), Tag())
}

// A payload's wire layout is its bundle: fields in declaration order, the first
// at the MSB. These map between a wire bundle and another bundle by field name.
object UcieWireBundle {

  // (name, hi, lo) of each field, MSB first
  def ranges(b: Bundle): Seq[(String, Int, Int)] = {
    val es = b.elements.toSeq.reverse // elements lists the LSB first
    val los = es.map(_._2.getWidth).scanRight(0)(_ + _).tail
    es.zip(los).map { case ((n, d), lo) => (n, lo + d.getWidth - 1, lo) }
  }

  private def fit(u: UInt, w: Int): UInt = if (w == 0) 0.U else u.pad(w)(w - 1, 0)

  // Every src field (except ignored and zero-width ones) needs a wire field at
  // least as wide, unless it is in truncate. Wire-only fields are sent as 0.
  def toWire[T <: Bundle](
      gen: T,
      src: Bundle,
      ignore: Set[String] = Set.empty,
      truncate: Set[String] = Set.empty
  ): T = {
    val w = Wire(gen)
    val used = src.elements.filter { case (n, d) => !ignore(n) && d.getWidth > 0 }
    val wireName = gen.getClass.getSimpleName
    for ((n, d) <- used) {
      val dst = w.elements.getOrElse(
        n,
        throw new IllegalArgumentException(s"wire bundle $wireName has no field $n")
      )
      require(
        dst.getWidth >= d.getWidth || truncate(n),
        s"wire field $wireName.$n is ${dst.getWidth} bits, narrower than the ${d.getWidth}-bit source"
      )
    }
    for ((n, dst) <- w.elements)
      dst := fit(used.get(n).map(_.asUInt).getOrElse(0.U), dst.getWidth).asTypeOf(dst)
    w
  }

  // Fields the wire bundle lacks read as 0
  def fromWire[T <: Bundle](gen: T, wire: Bundle): T = {
    val w = Wire(gen)
    for ((n, dst) <- w.elements)
      dst := fit(wire.elements.get(n).map(_.asUInt).getOrElse(0.U), dst.getWidth).asTypeOf(dst)
    w
  }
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
    val flowControl: UcieFlowControl,
    val format: UcieFrameFormat,
    val bufferDepth: Int // Entries per rx buffer; with credits, also the partner's credits per pool
) extends Module {
  val layout = UcieStreamLayout(pools, flowControl, params.creditBits)
  format.check(layout)
  println(format.describe(layout))
  val frameBits = format.frameBits(layout)
  val creditBits = params.creditBits

  val io = IO(new Bundle {
    val txBeats = Flipped(MixedVec(layout.channels.map(c => Decoupled(c.gen))))
    val rxBeats = MixedVec(layout.channels.map(c => Decoupled(c.gen)))
    val tx = Decoupled(UInt(frameBits.W))
    val rx = Flipped(Valid(UInt(frameBits.W))) // No backpressure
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
        bufferDepth
      )
    )
  }

  val rxFields = format.unpack(layout, io.rx.bits)
  val rxIsCh = (0 until layout.nChannels).map(c => rxFields.channel === c.U)
  val rxPayloads = (0 until layout.nChannels).map(c => rxFields.payload(layout.payloadBits(c) - 1, 0))
  val rxBeat = (0 until layout.nChannels).map(c => io.rx.valid && rxIsCh(c) && rxFields.beatValid)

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

    (0 until layout.nPools).map { p =>
      val counter = Module(
        new CreditCounter(params.creditCounterSize, bufferDepth)
      )
      counter.io.used := layout.poolChannels(p).map(beatFire).reduce(_ || _)
      counter.io.ret.valid := io.rx.valid && rxFields.creditValid
      counter.io.ret.bits := rxFields.credits(p)
      counter.io.mode := io.creditFlowEnable
      avail(p) := counter.io.avail
      counter
    }
  } else {
    avail.foreach(_ := true.B)
    Nil
  }

  // ------------------------------------------------------------------ frame

  val txFields = Wire(new UcieFrameContents(layout))
  txFields.channel := OHToUInt(txSel)
  txFields.beatValid := beatFire.reduce(_ || _)
  txFields.creditValid := creditRetValid
  txFields.credits := VecInit(owed)
  txFields.payload := Mux1H(
    txSel,
    (0 until layout.nChannels).map(io.txBeats(_).bits.asUInt.pad(layout.payloadBits.max))
  )
  io.tx.valid := beatOffered.reduce(_ || _) || creditRetValid
  io.tx.bits := format.pack(layout, txFields)

  io.status.rxOverflow := rxOverflow
  io.status.rxDropped := rxDropped
  io.status.avail := avail
  io.status.rxBeat := VecInit(rxBeat)
  io.status.rxEnq := VecInit((0 until layout.nChannels).map { c =>
    rxBeat(c) && rxBuffers(layout.poolOf(c)).io.enq.ready
  })
  io.status.rxPayload := rxFields.payload
}

// TL A/D beats as fixed-width bundles, mapped from the link's TL ports by field name
class UcieTLPortIO(aGen: Bundle, dGen: Bundle) extends Bundle {
  val managerA = Flipped(Decoupled(aGen))
  val managerD = Decoupled(dGen)
  val clientA = Decoupled(aGen)
  val clientD = Flipped(Decoupled(dGen))
}

class UcieStreamingProtocolIO(frameBits: Int, aGen: Bundle, dGen: Bundle) extends Bundle {
  val tl = new UcieTLPortIO(aGen, dGen)
  val tx = Decoupled(UInt(frameBits.W))
  val rx = Flipped(Valid(UInt(frameBits.W)))
  val creditFlowEnable = Input(Bool())
  val creditRetEnable = Input(Bool())
  val rxOverflow = Output(Bool())
  val rxDropped = Output(UInt(32.W))
  val txValid = Output(UInt(32.W)) // Valid-lane pattern for frames under PhyTest
}

abstract class UcieStreamingProtocol(val params: UcieTLParams)(implicit
    p: Parameters
) extends LazyModule {
  def pools: Seq[UcieCreditPool] // Order sets the channel tags, so it is part of the wire format
  def flowControl: UcieFlowControl = UcieFlowControl.Credits
  def frameFormat: UcieFrameFormat = params.frameFormat
  def rxBufferDepth: Int = params.tlBufferDepth
  def regNode: Option[TLRegisterNode] = None // Attached to the link's register port

  // Bundles for io.tl. TL defaults to its wire bundles.
  def tlPortGens: (Bundle, Bundle) = (new UcieTLBundleA, new UcieTLBundleD)

  // pools with UcieTLParams.wireBundles applied
  def wirePools: Seq[UcieCreditPool] =
    pools.map { pool =>
      val chs = pool.channels.map { ch =>
        params.wireBundles.get(ch.name).fold(ch)(gen => ch.copy(gen = gen()))
      }
      UcieCreditPool(chs: _*)
    }

  // The following are only valid during module elaboration
  def layout: UcieStreamLayout =
    UcieStreamLayout(wirePools, flowControl, params.creditBits)
  def frameBits: Int = frameFormat.frameBits(layout)

  override def module: UcieStreamingProtocolImp
}

// Subclasses connect io.tl to engine.io.txBeats and engine.io.rxBeats
abstract class UcieStreamingProtocolImp(outer: UcieStreamingProtocol)
    extends LazyModuleImp(outer) {
  val engine = Module(
    new UcieStreamEngine(
      outer.params,
      outer.wirePools,
      outer.flowControl,
      outer.frameFormat,
      outer.rxBufferDepth
    )
  )
  val io = IO({
    val (aGen, dGen) = outer.tlPortGens
    new UcieStreamingProtocolIO(engine.frameBits, aGen, dGen)
  })

  io.tx <> engine.io.tx
  engine.io.rx := io.rx
  engine.io.creditFlowEnable := io.creditFlowEnable
  engine.io.creditRetEnable := io.creditRetEnable
  io.rxOverflow := engine.io.status.rxOverflow
  io.rxDropped := engine.io.status.rxDropped
  io.txValid := UcieStreamingProtocol.defaultTxValid.U

  def regmap: Seq[RegField.Map] = Nil // Offsets from the protocol's register base
}

// Set by UcieTLParams.protocols. regBase is where the protocol's registers go,
// None on a link without a register port.
trait UcieProtocolFactory {
  def build(params: UcieTLParams, regBase: Option[BigInt])(implicit p: Parameters): UcieStreamingProtocol
}

object UcieStreamingProtocol {
  val defaultTxValid = BigInt(0xffff)

  // Every wireBundles key must name a channel of some protocol
  def checkWireBundles(params: UcieTLParams, protocols: Seq[UcieStreamingProtocol]): Unit = {
    val names = protocols.flatMap(_.pools.flatMap(_.channels.map(_.name)))
    for (n <- params.wireBundles.keys)
      require(names.contains(n), s"wireBundles names $n, which is not a channel (${names.distinct.mkString(", ")})")
  }


  // TL fields that are not carried, and D's sink, which is always 0 here
  val tlIgnore = Set("user", "echo")
  val tlTruncate = Set("sink")

  // Connects a protocol's TL ports to the link's manager and client ports
  def connectTL(
      port: UcieTLPortIO,
      manager: TLBundle,
      client: TLBundle,
      managerBuffer: BufferParams = BufferParams.none
  ): Unit = {
    // A narrower port's data and mask ride zero-extended. Both dies need the
    // same port width.
    val wireDataBits = port.managerA.bits.elements("data").getWidth
    for ((name, tl) <- Seq("manager" -> manager, "client" -> client))
      require(
        tl.params.dataBits <= wireDataBits,
        s"UCIe TL $name port is ${tl.params.dataBits / 8} bytes wide; the " +
          s"wire format carries at most ${wireDataBits / 8}"
      )
    val aGen = chiselTypeOf(port.managerA.bits)
    val dGen = chiselTypeOf(port.managerD.bits)
    val managerA = managerBuffer(manager.a)
    port.managerA.valid := managerA.valid
    port.managerA.bits := UcieWireBundle.toWire(aGen, managerA.bits, tlIgnore)
    managerA.ready := port.managerA.ready
    manager.d <> managerBuffer(
      port.managerD.map(UcieWireBundle.fromWire(chiselTypeOf(manager.d.bits), _))
    )
    client.a <> port.clientA.map(UcieWireBundle.fromWire(chiselTypeOf(client.a.bits), _))
    port.clientD.valid := client.d.valid
    port.clientD.bits := UcieWireBundle.toWire(dGen, client.d.bits, tlIgnore, tlTruncate)
    client.d.ready := port.clientD.ready
  }
}

// TileLink: A and D in separate pools, D first
class UcieTLProtocol(params: UcieTLParams)(implicit p: Parameters)
    extends UcieStreamingProtocol(params) {
  def pools: Seq[UcieCreditPool] = UcieTLProtocol.pools

  override def tlPortGens: (Bundle, Bundle) = {
    val gens = layout.channels.map(_.gen)
    require(
      gens.forall(_.isInstanceOf[Bundle]),
      "TL wire bundles must be Bundles"
    )
    (gens(0).asInstanceOf[Bundle], gens(1).asInstanceOf[Bundle])
  }

  override lazy val module = new UcieTLProtocolImp(this)
}

object UcieTLProtocol extends UcieProtocolFactory {
  def pools: Seq[UcieCreditPool] = Seq(
    UcieCreditPool(UcieStreamChannel("a", new UcieTLBundleA)),
    UcieCreditPool(UcieStreamChannel("d", new UcieTLBundleD, priority = 1))
  )

  def build(params: UcieTLParams, regBase: Option[BigInt])(implicit p: Parameters) =
    new UcieTLProtocol(params)
}

class UcieTLProtocolImp(outer: UcieTLProtocol)
    extends UcieStreamingProtocolImp(outer) {
  val params = outer.params
  engine.io.txBeats(0) <> io.tl.managerA
  engine.io.txBeats(1) <> io.tl.clientD
  io.tl.clientA <> engine.io.rxBeats(0)
  io.tl.managerD <> engine.io.rxBeats(1)
  dontTouch(io.tl.managerD.bits.elements("opcode"))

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
    val txIsD = clientD.fire
    val rxIsD = status.rxBeat(1)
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
    def sourceOf(b: Bundle): UInt = b.elements("source").asUInt
    val rxA = sourceOf(status.rxPayload.asTypeOf(chiselTypeOf(clientA.bits)))
    val rxD = sourceOf(status.rxPayload.asTypeOf(chiselTypeOf(managerD.bits)))
    val aWaiting = RegInit(false.B)
    when(managerA.fire) {
      aWaiting := false.B
    }.elsewhen(managerA.valid) {
      aWaiting := true.B
    }
    req("av", managerA.valid && !aWaiting, sourceOf(managerA.bits))
    req("af", managerA.fire, sourceOf(managerA.bits))
    req("ra", status.rxEnq(0), rxA)
    req("ca", clientA.fire, sourceOf(clientA.bits))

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
    req("dv", clientD.valid && !dWaiting, sourceOf(clientD.bits))
    when(clientD.fire) {
      printf(
        "ucie-dst %m %d %d %d %d\n",
        sourceOf(clientD.bits),
        dNotReady,
        dNoCredit,
        cycle
      )
    }
    req("cd", clientD.fire, sourceOf(clientD.bits))
    req("rd", status.rxEnq(1), rxD)
    req("md", managerD.fire, sourceOf(managerD.bits))
  }
}

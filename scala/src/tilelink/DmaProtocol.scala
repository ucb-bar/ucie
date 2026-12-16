package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._
import org.chipsalliance.cde.config.Parameters
import org.chipsalliance.diplomacy.lazymodule._
import freechips.rocketchip.diplomacy.{AddressSet, SimpleDevice}
import freechips.rocketchip.regmapper.{RegField, RegFieldDesc, RegWriteFn}
import freechips.rocketchip.tilelink.{TLMessages, TLRegisterNode}
import freechips.rocketchip.util.MaskGen
import edu.berkeley.cs.uciedigital.phy.Phy

// DMA mode: raw packets, one per mainband word, between memory and the link,
// for partners that speak none of our protocols. No credits, so RX drops what
// it has no room for.
case class UcieDmaProtocol(rxBufferDepth: Int = 8, maxInflight: Int = 8)
    extends UcieProtocolFactory {
  def build(params: UcieTLParams, regBase: Option[BigInt])(implicit
      p: Parameters
  ) = {
    require(
      regBase.isDefined,
      "DMA mode needs a register port, which a link without a PHY lacks"
    )
    new UcieDma(params, regBase.get, rxBufferDepth, maxInflight)
  }
}

class UcieDma(
    params: UcieTLParams,
    regBase: BigInt,
    bufferDepth: Int,
    val maxInflight: Int = 8
)(implicit
    p: Parameters
) extends UcieStreamingProtocol(params) {
  require(isPow2(maxInflight), "maxInflight must be a power of 2")
  require(
    2 * maxInflight <= (1 << params.clientIdBits),
    "maxInflight needs 2 * maxInflight client sources"
  )
  val packetBits = params.numLanes * Phy.SerdesRatio

  def pools = Seq(
    UcieCreditPool(UcieStreamChannel("packet", UInt(packetBits.W)))
  )
  override def flowControl = UcieFlowControl.NoCredits
  override def frameFormat = UcieFrameFormat(
    UcieFrameField.Payload()
  ) // Raw, whatever params.frameFormat says
  override def rxBufferDepth = bufferDepth

  val node = TLRegisterNode(
    Seq(AddressSet(regBase, 0xfff)),
    new SimpleDevice("ucie_dma", Seq("ucbbar,ucie-dma")),
    "reg/control",
    beatBytes = UcieTL.regBeatBytes
  )
  override def regNode = Some(node)

  override lazy val module = new UcieDmaImp(this)
}

object UcieDma {
  // Register order; each is 8 bytes after the last
  val regNames = Seq(
    "dmaRxBase",
    "dmaRxSize",
    "dmaRxBytesPerPacket",
    "dmaRxStride",
    "dmaRxRing",
    "dmaRxEnable",
    "dmaRxMatchMask",
    "dmaRxMatchPattern",
    "dmaRxCount",
    "dmaRxDropped",
    "dmaRxDone",
    "dmaRxOverflow",
    "dmaRxBusError",
    "dmaTxBase",
    "dmaTxCount",
    "dmaTxGap",
    "dmaTxValidPattern",
    "dmaTxGo",
    "dmaTxBusy",
    "dmaTxSent",
    "dmaTxBusError"
  )
  def offset(name: String): Int = {
    require(regNames.contains(name), s"no DMA register $name")
    regNames.indexOf(name) * 8
  }

}

class UcieDmaImp(outer: UcieDma) extends UcieStreamingProtocolImp(outer) {
  import UcieDma._

  val packetBits = outer.packetBits
  val packetBytes = packetBits / 8
  val beatBits = UcieTLFrame.dataBits
  val beatBytes = beatBits / 8
  val packetBeats = packetBytes / beatBytes
  val lgBeatBytes = log2Ceil(beatBytes)
  val n =
    outer.maxInflight // Reads or writes outstanding per direction; sources [0, n) write, [n, 2n) read

  // ---------------------------------------------------------------- registers

  val rxBase = RegInit(0.U(64.W))
  val rxSize = RegInit(0.U(64.W)) // Bytes the RX buffer may take
  val rxBytesPerPacket = RegInit(
    packetBytes.U(8.W)
  ) // 8, 16, 32 or 64; others act as 64
  val rxStride = RegInit(packetBytes.U(64.W))
  val rxRing = RegInit(false.B) // Wrap at rxSize instead of stopping
  val rxEnable = RegInit(false.B)
  val rxMatchMask = RegInit(
    0.U(64.W)
  ) // Store only if (packet & mask) == (pattern & mask), low 64 bits
  val rxMatchPattern = RegInit(0.U(64.W))
  val rxCount = RegInit(0.U(32.W))
  val rxDropped = RegInit(0.U(32.W))
  val rxOverflow = RegInit(false.B)
  val rxBusError = RegInit(false.B)
  val txBase = RegInit(0.U(64.W))
  val txCount = RegInit(0.U(32.W))
  val txGap = RegInit(0.U(32.W)) // Chip cycles between packets
  val txValidPattern = RegInit(UcieStreamingProtocol.defaultTxValid.U(32.W))
  val txGo = WireDefault(false.B)
  val txBusy = RegInit(false.B)
  val txSent = RegInit(0.U(32.W))
  val txBusError = RegInit(false.B)

  io.txValid := txValidPattern

  // Not served in DMA mode. Software keeps it unreachable through the router.
  io.tl.managerA.ready := false.B
  io.tl.managerD.valid := false.B
  io.tl.managerD.bits := DontCare

  // RX writes and TX reads share the client port
  val clientA = io.tl.clientA
  val clientD = io.tl.clientD
  val d = clientD.bits.asTypeOf(new UcieTLBundleD)
  clientD.ready := true.B

  def aBeat(
      opcode: UInt,
      lgSize: UInt,
      source: UInt,
      address: UInt,
      mask: UInt,
      data: UInt
  ): UcieTLBundleA = {
    val a = Wire(new UcieTLBundleA)
    a.opcode := opcode
    a.param := 0.U
    a.size := lgSize
    a.address := address
    a.mask := mask
    a.data := data
    a.source := source
    a.corrupt := false.B
    a
  }

  // ------------------------------------------------------------------ receive

  // A matching packet is written to rxBase + offset, and offset moves on by
  // rxStride. Without ring mode, writing stops once a record would pass rxSize.
  // Up to maxInflight writes are outstanding, each with its own source.
  val rx = engine.io.rxBeats(0)
  val packet = rx.bits.asUInt
  val lgRecBytes = MuxLookup(rxBytesPerPacket, log2Ceil(packetBytes).U)(
    Seq(8.U -> 3.U, 16.U -> 4.U, 32.U -> 5.U)
  )
  val recBytes = (1.U << lgRecBytes).pad(64)
  val offset = RegInit(0.U(64.W))
  val fits = offset +& recBytes <= rxSize
  val wraps = rxRing && recBytes <= rxSize
  val matches = ((packet(63, 0) ^ rxMatchPattern) & rxMatchMask) === 0.U
  val rxDone = !rxRing && !fits

  val rxIdle = RegInit(true.B)
  val rxFree = RegInit(
    VecInit(Seq.fill(n)(true.B))
  ) // Sources without a write outstanding
  val rxSrc = Reg(UInt(log2Ceil(n).W))
  val rxPacket = Reg(UInt(packetBits.W))
  val rxAddr = Reg(UInt(64.W))
  val rxLgSize = Reg(UInt(3.W))
  val rxBeat = RegInit(0.U(log2Up(packetBeats).W))
  val limitDrop = WireDefault(false.B)

  rx.ready := rxIdle && rxFree.asUInt.orR
  when(rx.fire && rxEnable && matches) {
    when(fits || wraps) {
      val at = Mux(fits, offset, 0.U)
      val src = PriorityEncoder(rxFree)
      rxFree(src) := false.B
      rxSrc := src
      rxPacket := packet
      rxAddr := (rxBase + at) & ~(recBytes - 1.U) // Aligned, so the write is legal
      rxLgSize := lgRecBytes
      rxBeat := 0.U
      offset := at + rxStride
      rxIdle := false.B
    }.otherwise {
      limitDrop := true.B
    }
  }

  // Records smaller than a beat go in their lanes; a packet-sized one takes every beat
  val rxPartial = rxLgSize < lgBeatBytes.U
  val rxBeats = Mux(rxPartial, 1.U, (1.U << rxLgSize) >> lgBeatBytes)
  val rxLastBeat = rxBeat === rxBeats - 1.U
  val rxLane = rxAddr(lgBeatBytes - 1, 0)
  val rxData = Mux(
    rxPartial,
    (rxPacket(beatBits - 1, 0) << Cat(rxLane, 0.U(3.W)))(beatBits - 1, 0),
    (rxPacket >> (rxBeat * beatBits.U))(beatBits - 1, 0)
  )
  val rxA = aBeat(
    TLMessages.PutFullData,
    rxLgSize,
    rxSrc.pad(8),
    rxAddr,
    MaskGen(rxAddr, rxLgSize, beatBytes),
    rxData
  )

  // Drops: the buffer was full, or the record would pass rxSize
  val bufferDrop = engine.io.status.rxBeat(0) && !engine.io.status.rxEnq(0)
  when(bufferDrop || limitDrop) {
    rxOverflow := true.B
    rxDropped := rxDropped + bufferDrop.asUInt + limitDrop.asUInt
  }

  // --------------------------------------------------------------------- send

  // On dmaTxGo, read txCount packets from txBase and send them in order, txGap
  // cycles apart. Up to maxInflight reads are outstanding, each filling its
  // own slot of a ring the sender drains.
  val txAddr = Reg(UInt(64.W))
  val txToFetch = Reg(UInt(32.W))
  val txLeft = Reg(UInt(32.W))
  val txGapLeft = RegInit(0.U(32.W))
  val txSlots = Reg(Vec(n, Vec(packetBeats, UInt(beatBits.W))))
  val txFilled = RegInit(VecInit(Seq.fill(n)(false.B)))
  val txSlotDenied = Reg(Vec(n, Bool()))
  val txFetchPtr = RegInit(0.U(log2Ceil(n).W))
  val txSendPtr = RegInit(0.U(log2Ceil(n).W))
  val txUsed = RegInit(
    0.U(log2Ceil(n + 1).W)
  ) // Slots fetched or being fetched, not yet freed
  val txAbort = RegInit(false.B) // A read was denied: drain, then stop
  val txDBeat = RegInit(0.U(log2Up(packetBeats).W))
  val txDDenied = RegInit(false.B)

  when(txGo && !txBusy && txCount =/= 0.U) {
    txBusy := true.B
    txSent := 0.U
    txBusError := false.B
    txAddr := txBase & ~(packetBytes - 1).U(64.W)
    txToFetch := txCount
    txLeft := txCount
    txGapLeft := 0.U
  }

  val txA = aBeat(
    TLMessages.Get,
    log2Ceil(packetBytes).U,
    (txFetchPtr +& n.U).pad(8),
    txAddr,
    Fill(beatBytes, 1.U(1.W)),
    0.U
  )
  val txWantA = txBusy && !txAbort && txToFetch =/= 0.U && txUsed =/= n.U

  // Hold the A channel for whoever is waiting on it, and for the rest of a write
  val aLocked = RegInit(false.B)
  val aLockedRx = Reg(Bool())
  val aRx = Mux(aLocked, aLockedRx, !rxIdle)
  clientA.valid := Mux(aRx, !rxIdle, txWantA)
  clientA.bits := Mux(aRx, rxA, txA)
  when(clientA.valid && !clientA.ready) {
    aLocked := true.B
    aLockedRx := aRx
  }
  when(clientA.fire) {
    aLocked := aRx && !rxLastBeat
    aLockedRx := aRx
  }
  val rxPutFire = clientA.fire && aRx
  val txGetFire = clientA.fire && !aRx

  when(rxPutFire) {
    rxBeat := rxBeat + 1.U
    when(rxLastBeat) { rxIdle := true.B }
  }
  val dRx = d.source < n.U
  when(clientD.fire && dRx) {
    rxFree(d.source(log2Ceil(n) - 1, 0)) := true.B
    when(d.denied) {
      rxBusError := true.B
    }.otherwise {
      rxCount := rxCount + 1.U
    }
  }

  when(txGetFire) {
    txAddr := txAddr + packetBytes.U
    txToFetch := txToFetch - 1.U
    txFetchPtr := txFetchPtr + 1.U
  }
  // A read's beats arrive together, so one beat counter serves every slot
  when(clientD.fire && !dRx) {
    val slot = (d.source - n.U)(log2Ceil(n) - 1, 0)
    txSlots(slot)(txDBeat) := d.data
    txDBeat := txDBeat + 1.U
    txDDenied := txDDenied || d.denied
    when(txDBeat === (packetBeats - 1).U) {
      txDBeat := 0.U
      txDDenied := false.B
      txFilled(slot) := true.B
      txSlotDenied(slot) := txDDenied || d.denied
    }
  }

  when(txGapLeft =/= 0.U) { txGapLeft := txGapLeft - 1.U }
  val headReady = txFilled(txSendPtr)
  val headDenied = txSlotDenied(txSendPtr)
  val tx = engine.io.txBeats(0)
  tx.valid := txBusy && !txAbort && headReady && !headDenied && txGapLeft === 0.U
  tx.bits := txSlots(txSendPtr).asUInt
  val txFree = tx.fire || (headReady && (txAbort || headDenied))
  when(txBusy && headReady && headDenied && !txAbort) {
    txAbort := true.B
    txBusError := true.B
  }
  when(txFree) {
    txFilled(txSendPtr) := false.B
    txSendPtr := txSendPtr + 1.U
  }
  txUsed := txUsed + txGetFire.asUInt - txFree.asUInt
  when(tx.fire) {
    txSent := txSent + 1.U
    txLeft := txLeft - 1.U
    txGapLeft := txGap
    when(txLeft === 1.U) { txBusy := false.B }
  }
  when(txAbort && txUsed === 0.U) {
    txAbort := false.B
    txBusy := false.B
  }

  // ---------------------------------------------------------------- regmap

  def rw(r: UInt, name: String, desc: String): (String, RegField) =
    name -> RegField(r.getWidth, r, RegFieldDesc(name, desc))
  def ro(r: UInt, name: String, desc: String): (String, RegField) =
    name -> RegField.r(r.getWidth, r, RegFieldDesc(name, desc))

  // Written last, so a register write wins over the datapath in the same cycle
  val fields = Map(
    rw(rxBase, "dmaRxBase", "Address of the first RX record"),
    rw(rxSize, "dmaRxSize", "Bytes the RX buffer may take"),
    rw(
      rxBytesPerPacket,
      "dmaRxBytesPerPacket",
      "Bytes stored per packet: 8, 16, 32 or 64"
    ),
    rw(rxStride, "dmaRxStride", "Bytes between records"),
    rw(rxRing, "dmaRxRing", "Wrap at dmaRxSize instead of stopping"),
    "dmaRxEnable" -> RegField(
      1,
      rxEnable,
      RegWriteFn((valid, data) => {
        when(valid) {
          rxEnable := data(0)
          when(!data(0)) { // Clearing it rewinds the buffer and clears the counts
            offset := 0.U
            rxCount := 0.U
            rxDropped := 0.U
            rxOverflow := false.B
            rxBusError := false.B
          }
        }
        true.B
      }),
      RegFieldDesc(
        "dmaRxEnable",
        "Arm the receiver; clearing it resets the counts"
      )
    ),
    rw(
      rxMatchMask,
      "dmaRxMatchMask",
      "Low-64-bit match mask; 0 stores every packet"
    ),
    rw(rxMatchPattern, "dmaRxMatchPattern", "Low-64-bit match pattern"),
    ro(rxCount, "dmaRxCount", "Records written"),
    ro(
      rxDropped,
      "dmaRxDropped",
      "Packets dropped: buffer full or limit reached"
    ),
    ro(rxDone, "dmaRxDone", "The next record would pass dmaRxSize"),
    ro(rxOverflow, "dmaRxOverflow", "Sticky: a packet was dropped"),
    ro(rxBusError, "dmaRxBusError", "Sticky: a write was denied"),
    rw(txBase, "dmaTxBase", "Address of the first packet to send"),
    rw(txCount, "dmaTxCount", "Packets to send"),
    rw(txGap, "dmaTxGap", "Chip cycles between packets"),
    rw(
      txValidPattern,
      "dmaTxValidPattern",
      "Valid-lane pattern per packet under PhyTest"
    ),
    "dmaTxGo" -> RegField.w(
      1,
      RegWriteFn((valid, data) => {
        when(valid && data(0)) { txGo := true.B }
        true.B
      }),
      RegFieldDesc("dmaTxGo", "Write 1 to start a send")
    ),
    ro(txBusy, "dmaTxBusy", "Send in progress"),
    ro(txSent, "dmaTxSent", "Packets sent"),
    ro(
      txBusError,
      "dmaTxBusError",
      "Sticky until the next send: a read was denied"
    )
  )
  require(fields.keySet == regNames.toSet)
  override val regmap: Seq[RegField.Map] =
    regNames.map(n => UcieDma.offset(n) -> Seq(fields(n)))
  outer.node.regmap(regmap: _*)
}

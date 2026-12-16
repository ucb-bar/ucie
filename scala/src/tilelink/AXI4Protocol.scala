package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._
import org.chipsalliance.cde.config.Parameters
import org.chipsalliance.diplomacy.lazymodule._
import freechips.rocketchip.amba.axi4._
import freechips.rocketchip.devices.tilelink.{DevNullParams, TLError}
import freechips.rocketchip.diplomacy.{
  AddressSet,
  IdRange,
  RegionType,
  TransferSizes
}
import freechips.rocketchip.tilelink._

// AXI4 wire bundles. AR uses the AW layout.
class UcieAXI4BundleAx extends Bundle {
  val id = UInt(8.W)
  val addr = UInt(64.W)
  val len = UInt(8.W)
  val size = UInt(3.W)
  val burst = UInt(2.W)
  val lock = UInt(1.W)
  val cache = UInt(4.W)
  val prot = UInt(3.W)
  val qos = UInt(4.W)
  val region = UInt(
    4.W
  ) // Not in rocket-chip's AXI4: sent as 0, ignored on receive
}

class UcieAXI4BundleW extends Bundle {
  val data = UInt(UcieTLFrame.dataBits.W)
  val strb = UInt((UcieTLFrame.dataBits / 8).W)
  val last = Bool()
}

class UcieAXI4BundleB extends Bundle {
  val id = UInt(8.W)
  val resp = UInt(2.W)
}

class UcieAXI4BundleR extends Bundle {
  val id = UInt(8.W)
  val data = UInt(UcieTLFrame.dataBits.W)
  val resp = UInt(2.W)
  val last = Bool()
}

// AXI4 over UCIe. Our TL requests go out as AXI4 through TLToAXI4, and the
// partner's AXI4 requests come in through AXI4ToTL. Requests and responses
// are separate credit pools, so a W stays behind its AW.
class UcieAXI4Protocol(params: UcieTLParams)(implicit p: Parameters)
    extends UcieStreamingProtocol(params) {
  import UcieAXI4Protocol._

  def pools: Seq[UcieCreditPool] = UcieAXI4Protocol.pools

  // Outbound: io.tl.managerA/D <-> outClient -> TLToAXI4 -> outSlave <-> AW/W/AR, B/R
  val outClient = TLClientNode(
    Seq(
      TLMasterPortParameters.v1(
        Seq(
          TLMasterParameters.v1("ucie-axi4-out", sourceId = IdRange(0, 1 << 8))
        )
      )
    )
  )
  val outSlave = AXI4SlaveNode(
    Seq(
      AXI4SlavePortParameters(
        Seq(
          AXI4SlaveParameters(
            address = Seq(AddressSet(0, (BigInt(1) << 64) - 1)),
            regionType = RegionType.UNCACHED,
            executable = true,
            supportsWrite = TransferSizes(1, outMaxTransfer),
            supportsRead = TransferSizes(1, outMaxTransfer),
            interleavedId =
              Some(0) // Assumes the partner doesn't interleave R beats
          )
        ),
        beatBytes = UcieTLFrame.beatBytes
      )
    )
  )
  outSlave := AXI4UserYanker() := AXI4IdIndexer(idBits =
    8
  ) := TLToAXI4() := outClient

  // Inbound: AW/W/AR, B/R <-> inMaster -> AXI4ToTL -> inManager <-> io.tl.clientA/D.
  // AXI4ToTL needs a TLError for addresses nothing supports.
  val inMaster = AXI4MasterNode(
    Seq(
      AXI4MasterPortParameters(
        Seq(AXI4MasterParameters("ucie-axi4-in", id = IdRange(0, 1 << 8)))
      )
    )
  )
  val inManager = TLManagerNode(
    Seq(
      TLSlavePortParameters.v1(
        Seq(
          TLSlaveParameters.v1(
            address = Seq(AddressSet(0, (BigInt(1) << 63) - 1)),
            regionType = RegionType.UNCACHED,
            executable = true,
            supportsGet = TransferSizes(1, inMaxTransfer),
            supportsPutFull = TransferSizes(1, inMaxTransfer),
            supportsPutPartial = TransferSizes(1, inMaxTransfer),
            fifoId = Some(0)
          )
        ),
        beatBytes = UcieTLFrame.beatBytes
      )
    )
  )
  val error = LazyModule(
    new TLError(
      DevNullParams(
        Seq(AddressSet(BigInt(1) << 63, 0xfff)),
        maxAtomic = 1,
        maxTransfer = inMaxTransfer
      ),
      beatBytes = UcieTLFrame.beatBytes
    )
  )
  val xbar = TLXbar()
  inManager := xbar
  error.node := xbar
  xbar := TLSourceShrinker(1 << params.clientIdBits) := TLFIFOFixer(
    TLFIFOFixer.all
  ) :=
    AXI4ToTL() := AXI4UserYanker(Some(inMaxFlight)) := AXI4Fragmenter() :=
    AXI4IdIndexer(inIdBits) := inMaster

  override lazy val module = new UcieAXI4ProtocolImp(this)
}

object UcieAXI4Protocol extends UcieProtocolFactory {
  val outMaxTransfer = 4096
  val inMaxTransfer = 64 // Inbound bursts are split to this size
  val inIdBits = 4 // Inbound AXI IDs are compressed to this many bits
  val inMaxFlight = 4 // Per inbound ID

  def pools: Seq[UcieCreditPool] = Seq(
    UcieCreditPool(
      UcieStreamChannel("aw", new UcieAXI4BundleAx),
      UcieStreamChannel("w", new UcieAXI4BundleW),
      UcieStreamChannel("ar", new UcieAXI4BundleAx)
    ),
    UcieCreditPool(
      UcieStreamChannel("b", new UcieAXI4BundleB, priority = 1),
      UcieStreamChannel("r", new UcieAXI4BundleR, priority = 1)
    )
  )

  def build(params: UcieTLParams, regBase: Option[BigInt])(implicit
      p: Parameters
  ) =
    new UcieAXI4Protocol(params)
}

class UcieAXI4ProtocolImp(outer: UcieAXI4Protocol)
    extends UcieStreamingProtocolImp(outer) {
  import UcieTLPortIO.{tlIgnore, tlTruncate}
  val axiIgnore = Set("user", "echo")

  def toWire(wire: DecoupledIO[Data], axi: ReadyValidIO[Bundle]): Unit = {
    wire.valid := axi.valid
    wire.bits := UcieWireBundle.toWire(
      chiselTypeOf(wire.bits).asInstanceOf[Bundle],
      axi.bits,
      axiIgnore
    )
    axi.ready := wire.ready
  }
  def fromWire(axi: ReadyValidIO[Bundle], wire: DecoupledIO[Data]): Unit = {
    axi.valid := wire.valid
    axi.bits := UcieWireBundle.fromWire(
      chiselTypeOf(axi.bits),
      wire.bits.asInstanceOf[Bundle]
    )
    wire.ready := axi.ready
  }

  // ------------------------------------------------------------------ outbound

  val (tlOut, _) = outer.outClient.out(0)
  tlOut.a.valid := io.tl.managerA.valid
  tlOut.a.bits := UcieWireBundle.fromWire(
    chiselTypeOf(tlOut.a.bits),
    io.tl.managerA.bits
  )
  io.tl.managerA.ready := tlOut.a.ready
  io.tl.managerD.valid := tlOut.d.valid
  io.tl.managerD.bits :=
    UcieWireBundle.toWire(
      chiselTypeOf(io.tl.managerD.bits),
      tlOut.d.bits,
      tlIgnore,
      tlTruncate
    )
  tlOut.d.ready := io.tl.managerD.ready

  val (axiOut, _) = outer.outSlave.in(0)
  toWire(engine.io.txBeats(0), axiOut.aw)
  toWire(engine.io.txBeats(1), axiOut.w)
  toWire(engine.io.txBeats(2), axiOut.ar)
  fromWire(axiOut.b, engine.io.rxBeats(3))
  fromWire(axiOut.r, engine.io.rxBeats(4))

  // ------------------------------------------------------------------- inbound

  val (axiIn, _) = outer.inMaster.out(0)
  fromWire(axiIn.aw, engine.io.rxBeats(0))
  fromWire(axiIn.w, engine.io.rxBeats(1))
  fromWire(axiIn.ar, engine.io.rxBeats(2))
  toWire(engine.io.txBeats(3), axiIn.b)
  toWire(engine.io.txBeats(4), axiIn.r)

  val (tlIn, _) = outer.inManager.in(0)
  io.tl.clientA.valid := tlIn.a.valid
  io.tl.clientA.bits :=
    UcieWireBundle.toWire(
      chiselTypeOf(io.tl.clientA.bits),
      tlIn.a.bits,
      tlIgnore
    )
  tlIn.a.ready := io.tl.clientA.ready
  tlIn.d.valid := io.tl.clientD.valid
  tlIn.d.bits := UcieWireBundle.fromWire(
    chiselTypeOf(tlIn.d.bits),
    io.tl.clientD.bits
  )
  io.tl.clientD.ready := tlIn.d.ready
}

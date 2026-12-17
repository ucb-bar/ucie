package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._
import org.chipsalliance.cde.config.Parameters
import freechips.rocketchip.diplomacy.BufferParams
import freechips.rocketchip.tilelink.TLBundle

// TL A/D beats as fixed-width bundles, mapped from the link's TL ports by field name
class UcieTLPortIO(aGen: Bundle, dGen: Bundle) extends Bundle {
  val managerA = Flipped(Decoupled(aGen))
  val managerD = Decoupled(dGen)
  val clientA = Decoupled(aGen)
  val clientD = Flipped(Decoupled(dGen))
}

object UcieTLPortIO {
  // TL fields that are not carried, and D's sink, which is always 0 here
  val tlIgnore = Set("user", "echo")
  val tlTruncate = Set("sink")

  // Connects a protocol's TL ports to the link's manager and client ports
  def connect(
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
      port.managerD.map(
        UcieWireBundle.fromWire(chiselTypeOf(manager.d.bits), _)
      )
    )
    client.a <> port.clientA.map(
      UcieWireBundle.fromWire(chiselTypeOf(client.a.bits), _)
    )
    port.clientD.valid := client.d.valid
    port.clientD.bits := UcieWireBundle.toWire(
      dGen,
      client.d.bits,
      tlIgnore,
      tlTruncate
    )
    client.d.ready := port.clientD.ready
  }
}

// TileLink: A and D in separate pools; D has priority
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

  def build(params: UcieTLParams, regBase: Option[BigInt])(implicit
      p: Parameters
  ) =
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

  // Latency monitor printfs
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

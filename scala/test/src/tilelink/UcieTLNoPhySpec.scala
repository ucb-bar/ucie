package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._
import chisel3.util.experimental.BoringUtils
import chisel3.simulator.HasSimulator
import chisel3.simulator.scalatest.ChiselSim
import org.chipsalliance.cde.config.Parameters
import org.chipsalliance.diplomacy.lazymodule._
import freechips.rocketchip.diplomacy.AddressSet
import freechips.rocketchip.tilelink._
import org.scalatest.funspec.AnyFunSpec

/** How the test joins the dies' `UciePacketIO`s. */
sealed trait UcieNoPhyLink
object UcieNoPhyLink {

  /** One die, its frames fed back with `loopback`: it serves its own requests.
    */
  case object Loopback extends UcieNoPhyLink

  /** Two dies joined with `connect`. */
  case object Connect extends UcieNoPhyLink

  /** Two dies whose frames reach each other `cycles` later. */
  case class Delayed(cycles: Int) extends UcieNoPhyLink

  /** Two dies joined by `UcieLinkModel.connect`: rate-limited and delayed. */
  case class Modeled(params: UcieLinkModelParams) extends UcieNoPhyLink
}

/** One or two `UcieTLNoPhy`s, each with a scripted driver (and scoreboard) on
  * its manager port and a `TLRAM` on its client port.
  */
class UcieTLNoPhyTest(
    link: UcieNoPhyLink,
    nReqs: Int,
    seed: Int,
    val beatBytes: Int = UcieTLFrame.beatBytes,
    frameFormat: UcieFrameFormat = UcieFrameFormat.default,
    wireBundles: Map[String, () => Bundle] = Map.empty,
    protocol: UcieProtocolFactory = UcieTLProtocol
)(implicit
    p: Parameters
) extends LazyModule {
  val params = UcieTLParams(
    phy = false,
    frameFormat = frameFormat,
    wireBundles = wireBundles,
    protocols = Seq(protocol)
  )
  val region = AddressSet(0x10000, 0xffff)
  val nDies = if (link == UcieNoPhyLink.Loopback) 1 else 2

  val dies = Seq.fill(nDies)(
    LazyModule(new UcieTLNoPhy(params, Seq(region), beatBytes, beatBytes))
  )
  val drivers = Seq.tabulate(nDies) { i =>
    LazyModule(
      new UcieTLTrafficDriver(
        s"driver$i",
        UcieTLRequest.script(nReqs, seed + i, region, beatBytes),
        nSources = 128,
        beatBytes
      )
    )
  }
  val rams = Seq.fill(nDies)(
    LazyModule(new TLRAM(region, cacheable = false, beatBytes = beatBytes))
  )
  for (i <- 0 until nDies) {
    dies(i).managerNode := drivers(i).node
    rams(i).node := dies(i).clientNode
  }

  lazy val module = new Impl
  class Impl extends LazyModuleImp(this) {
    val io = IO(new Bundle {
      val done = Output(Bool())
      val error = Output(Bool())

      /** Credits each die holds per channel (A, D). */
      val credits = Output(Vec(nDies, Vec(2, UInt(8.W))))
    })

    drivers.foreach { d =>
      d.module.io.start := true.B
      d.module.io.dReady := true.B
    }

    val ios = dies.map(_.module.io)
    link match {
      case UcieNoPhyLink.Loopback => ios(0).loopback
      case UcieNoPhyLink.Connect  => ios(0).connect(ios(1))
      case UcieNoPhyLink.Modeled(params) =>
        UcieLinkModel.connect(ios(0), ios(1), params)
      case UcieNoPhyLink.Delayed(cycles) =>
        for (i <- 0 until 2) {
          ios(i).txReady := true.B
          ios(1 - i).rx := ShiftRegister(
            ios(i).tx,
            cycles,
            0.U.asTypeOf(ios(i).tx),
            true.B
          )
        }
    }

    val counterBits = log2Up(params.creditCounterSize)
    def held(counter: CreditCounter): UInt = {
      val gnt = BoringUtils.tapAndRead(counter.cred_gnt)
      val used = BoringUtils.tapAndRead(counter.cred_used)
      (gnt - used)(counterBits - 1, 0)
    }
    for (i <- 0 until nDies) {
      val engine = dies(i).protocol.module.engine
      io.credits(i)(0) := held(engine.creditCounters(0))
      io.credits(i)(1) := held(engine.creditCounters(1))
    }

    io.error := drivers.map(_.module.io.error).reduce(_ || _)
    // Done once every script has completed and owed credits have had time to
    // go back (the return timer fires every 2^creditRetTimerWidth cycles).
    val finished = drivers.map(_.module.io.finished).reduce(_ && _)
    val quietCycles = RegInit(0.U(32.W))
    when(finished) { quietCycles := quietCycles + 1.U }
    io.done := quietCycles >= (4 * (1 << params.creditRetTimerWidth) + 200).U
  }
}

/** `UcieTLNoPhy` over each way of joining `UciePacketIO`s: TL traffic must
  * complete with correct data, and every credit must come back.
  *
  * Waveforms land in
  * `build/chiselsim/UcieTLNoPhySpec/<describe>/<it>/workdir-vcs/trace.fsdb`.
  */
class UcieTLNoPhySpec extends AnyFunSpec with ChiselSim {
  implicit val simulator: HasSimulator = HasSimulator.simulators.vcs(
    svsim.CommonCompilationSettings(),
    svsim.vcs.Backend.CompilationSettings(
      traceSettings = svsim.vcs.Backend.CompilationSettings.TraceSettings(
        fsdbSettings = Some(
          svsim.vcs.Backend.CompilationSettings.TraceSettings.FsdbSettings(
            sys.env.getOrElse(
              "VERDI_HOME",
              "/ecad/tools/synopsys/verdi/V-2023.12-SP1-1"
            )
          )
        )
      ),
      waitForLicenseIfUnavailable = true
    )
  )

  val depth = UcieTLParams().tlBufferDepth

  def run(
      link: UcieNoPhyLink,
      nReqs: Int = 300,
      timeout: Int = 50000,
      frameFormat: UcieFrameFormat = UcieFrameFormat.default,
      wireBundles: Map[String, () => Bundle] = Map.empty,
      protocol: UcieProtocolFactory = UcieTLProtocol,
      beatBytes: Int = UcieTLFrame.beatBytes
  ): Unit = {
    implicit val p: Parameters = Parameters.empty
    val dut = LazyModule(
      new UcieTLNoPhyTest(
        link,
        nReqs,
        seed = 1,
        frameFormat = frameFormat,
        wireBundles = wireBundles,
        protocol = protocol,
        beatBytes = beatBytes
      )
    )
    simulate(dut.module) { c =>
      enableWaves()
      c.reset.poke(true.B)
      c.clock.step(5)
      c.reset.poke(false.B)
      var cycles = 0
      while (
        !c.io.done.peek().litToBoolean && !c.io.error.peek().litToBoolean &&
        cycles < timeout
      ) {
        c.clock.step(16)
        cycles += 16
      }
      assert(!c.io.error.peek().litToBoolean, "a driver got a wrong response")
      assert(
        c.io.done.peek().litToBoolean,
        s"traffic did not complete within $timeout cycles"
      )
      for (i <- 0 until dut.nDies; ch <- 0 until 2) {
        assert(
          c.io.credits(i)(ch).peek().litValue == depth,
          s"die $i pool $ch holds " +
            s"${c.io.credits(i)(ch).peek().litValue} credits at rest"
        )
      }
    }
  }

  def expectElabError(
      message: String
  )(dut: Parameters => UcieTLNoPhyTest): Unit = {
    val e = intercept[Exception] {
      _root_.circt.stage.ChiselStage
        .emitCHIRRTL(LazyModule(dut(Parameters.empty)).module)
    }
    val messages =
      Iterator.iterate[Throwable](e)(_.getCause).takeWhile(_ != null)
    assert(
      messages.exists(t => Option(t.getMessage).exists(_.contains(message))),
      s"unexpected failure: $e"
    )
  }

  describe("UcieTLNoPhy with AXI4") {
    it("serves its own requests over a loopback") {
      run(UcieNoPhyLink.Loopback, protocol = UcieAXI4Protocol)
    }
    it("carries two-way traffic over a 40-cycle link") {
      run(UcieNoPhyLink.Delayed(40), protocol = UcieAXI4Protocol)
    }
    it("carries two-way traffic over the modeled 16 GT/s link at 1 GHz") {
      run(
        UcieNoPhyLink.Modeled(UcieLinkModelParams()),
        timeout = 100000,
        protocol = UcieAXI4Protocol
      )
    }
  }

  describe("UcieTLNoPhy") {
    it("serves its own requests over a loopback") {
      run(UcieNoPhyLink.Loopback)
    }
    it("carries two-way traffic between connected dies") {
      run(UcieNoPhyLink.Connect)
    }
    it("carries two-way traffic over a 40-cycle link") {
      run(UcieNoPhyLink.Delayed(40))
    }
    it("carries two-way traffic over the modeled 16 GT/s link at 1 GHz") {
      run(UcieNoPhyLink.Modeled(UcieLinkModelParams()), timeout = 100000)
    }
    it("carries two-way traffic with a frame format set in its params") {
      run(
        UcieNoPhyLink.Delayed(40),
        frameFormat = UcieTestFrameFormats.headerLow
      )
    }
    it("carries two-way traffic with wire bundles set in its params") {
      run(
        UcieNoPhyLink.Delayed(40),
        wireBundles = Map(
          "a" -> (() => new UcieTestWireA),
          "d" -> (() => new UcieTestWireD)
        )
      )
    }
    it("carries two-way traffic over 8-byte TL ports") {
      run(UcieNoPhyLink.Delayed(40), beatBytes = 8)
    }
    it("refuses TL ports wider than the 32-byte wire format") {
      expectElabError("wire format")(
        new UcieTLNoPhyTest(UcieNoPhyLink.Loopback, 1, 1, beatBytes = 64)(_)
      )
    }
    it("refuses a wire field narrower than the TL field") {
      expectElabError("narrower")(
        new UcieTLNoPhyTest(
          UcieNoPhyLink.Loopback,
          1,
          1,
          wireBundles = Map("a" -> (() => new UcieNarrowWireA))
        )(_)
      )
    }
    it("refuses wire bundles for a channel that does not exist") {
      expectElabError("not a channel")(
        new UcieTLNoPhyTest(
          UcieNoPhyLink.Loopback,
          1,
          1,
          wireBundles = Map("x" -> (() => new UcieTLBundleA))
        )(_)
      )
    }
    it("refuses a frame format whose tag moves with the channel") {
      import UcieFrameField._
      val format =
        UcieFrameFormat(Tag(), Payload(), BeatValid, CreditValid, Credits)
      expectElabError("tag moves")(
        new UcieTLNoPhyTest(UcieNoPhyLink.Loopback, 1, 1, frameFormat = format)(
          _
        )
      )
    }
  }
}

// TL A and D in another order, with a reserved field and wider fields
class UcieTestWireA extends Bundle {
  val data = UInt(256.W)
  val mask = UInt(32.W)
  val rsvd = UInt(5.W)
  val address = UInt(48.W)
  val source = UInt(10.W)
  val size = UInt(4.W)
  val param = UInt(3.W)
  val opcode = UInt(3.W)
  val corrupt = Bool()
}

class UcieTestWireD extends Bundle {
  val source = UInt(8.W)
  val data = UInt(256.W)
  val opcode = UInt(3.W)
  val param = UInt(2.W)
  val size = UInt(4.W)
  val sink = UInt(1.W)
  val denied = Bool()
  val corrupt = Bool()
}

// TL A with an 8-bit address, too narrow for the test's 0x10000 region
class UcieNarrowWireA extends Bundle {
  val opcode = UInt(3.W)
  val param = UInt(3.W)
  val size = UInt(4.W)
  val address = UInt(8.W)
  val mask = UInt(32.W)
  val data = UInt(256.W)
  val source = UInt(8.W)
  val corrupt = Bool()
}

/*
  Description:
    Top-level tests for D2DAdapter. Two adapters are wired into a full D2D link:
    their RDI sideband config ports carry link-management messages between the
    dies, and their RDI mainband ports carry data. Each adapter also gets a
    small physical-layer model (state status, inband presence, stall request,
    always-ready TX, a wake acknowledge) and a small protocol-layer model that
    answers pl_rx_active_req, pl_stallreq and pl_clk_req one cycle later.

    With that in place the tests drive the protocol (FDI) state requests and
    the physical-layer status only, and observe the link come up to Active,
    carry data, stall, and exit through link reset or link error. This
    exercises the link state machine, both stall handshakes, the sideband
    path and the mainband path together.
 */
package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.simulator.scalatest.ChiselSim
import edu.berkeley.cs.uciedigital.common.{LinkWidth, SpeedMode}
import edu.berkeley.cs.uciedigital.fdi._
import edu.berkeley.cs.uciedigital.rdi._
import edu.berkeley.cs.uciedigital.sideband.SidebandParams
import org.scalatest.funspec.AnyFunSpec

/** Protocol-side controls and observables for one adapter, plus the knobs of
  * its physical-layer model.
  */
class D2DAdapterDiePort(fdiParams: FdiParams) extends Bundle {
  // Protocol layer -> adapter
  val lpStateReq = Input(FDIStateReq())
  val lpLinkError = Input(Bool())
  val lpIrdy = Input(Bool())
  val lpValid = Input(Bool())
  val lpData = Input(UInt((fdiParams.nBytes * 8).W))

  // Adapter -> protocol layer
  val plStateSts = Output(FDIState())
  val plInbandPres = Output(Bool())
  val plRxActiveReq = Output(Bool())
  val plStallReq = Output(Bool())
  val plTrdy = Output(Bool())
  val plValid = Output(Bool())
  val plData = Output(UInt((fdiParams.nBytes * 8).W))
  val plProtocolVld = Output(Bool())
  val plProtocol = Output(FDIProtocol())
  val plProtocolFlitFmt = Output(FDIFlitFormat())

  // Physical-layer model knobs and observables
  val phyState = Input(RDIState())
  val phyInbandPres = Input(Bool())
  val phyStallReq = Input(Bool())
  val rdiLpStateReq = Output(RDIStateReq())
  val rdiLpStallAck = Output(Bool())
  val rdiLpLinkError = Output(Bool())
  val rdiLpValid = Output(Bool())

  // Register block
  val paramExchSuccess = Output(Bool())
}

class D2DAdapterPairHarness(
    fdiParams: FdiParams,
    rdiParams: RdiParams,
    sbParams: SidebandParams
) extends Module {
  val io = IO(new Bundle {
    val a = new D2DAdapterDiePort(fdiParams)
    val b = new D2DAdapterDiePort(fdiParams)
  })

  private val dieA = Module(new D2DAdapter(fdiParams, rdiParams, sbParams))
  private val dieB = Module(new D2DAdapter(fdiParams, rdiParams, sbParams))

  private def hookup(adapter: D2DAdapter, port: D2DAdapterDiePort): Unit = {
    // One clock: the divided clocks are this clock and the crossings are
    // wires.
    adapter.io.clkRst.txDivClk := clock
    adapter.io.clkRst.txDivRst := reset.asBool
    adapter.io.clkRst.rxDivClk := clock
    adapter.io.clkRst.rxDivRst := reset.asBool

    // Protocol (FDI) side. The state request and the data come from the
    // test. The handshakes answer one cycle after the adapter asks, as a
    // registered protocol layer does.
    val fdi = adapter.io.fdi
    fdi.lpStateReq := port.lpStateReq
    fdi.lpLinkError := port.lpLinkError
    fdi.lpIrdy := port.lpIrdy
    fdi.lpValid := port.lpValid
    fdi.lpData := port.lpData
    fdi.lpStream := StreamId.stack0Streaming
    fdi.lpRxActiveSts := RegNext(fdi.plRxActiveReq, false.B)
    fdi.lpStallAck := RegNext(fdi.plStallReq, false.B)
    fdi.lpClkAck := RegNext(fdi.plClkReq, false.B)
    fdi.lpWakeReq := false.B
    fdi.lpCfg := 0.U
    fdi.lpCfgVld := false.B
    fdi.lpCfgCrd := false.B

    port.plStateSts := fdi.plStateSts
    port.plInbandPres := fdi.plInbandPres
    port.plRxActiveReq := fdi.plRxActiveReq
    port.plStallReq := fdi.plStallReq
    port.plTrdy := fdi.plTrdy
    port.plValid := fdi.plValid
    port.plData := fdi.plData
    port.plProtocolVld := fdi.plProtocolVld
    port.plProtocol := fdi.plProtocol
    port.plProtocolFlitFmt := fdi.plProtocolFlitFmt

    // Physical (RDI) side model: status comes from the test, the PHY always
    // accepts TX beats, answers the wake request a cycle later, keeps its
    // clock request up, and injects no errors.
    val rdi = adapter.io.rdi
    rdi.txLclk := clock
    rdi.rxLclk := clock
    rdi.plStateSts := port.phyState
    rdi.plInbandPres := port.phyInbandPres
    rdi.plStallReq := port.phyStallReq
    rdi.plTrdy := true.B
    rdi.plError := false.B
    rdi.plCError := false.B
    rdi.plNfError := false.B
    rdi.plTrainError := false.B
    rdi.plPhyInRecenter := false.B
    rdi.plSpeedmode := SpeedMode.speed4
    rdi.plMaxSpeedmode := false.B
    rdi.plLnkCfg := LinkWidth.x16
    rdi.plClkReq := true.B
    rdi.plWakeAck := RegNext(rdi.lpWakeReq, false.B)

    port.rdiLpStateReq := rdi.lpStateReq
    port.rdiLpStallAck := rdi.lpStallAck
    port.rdiLpLinkError := rdi.lpLinkError
    port.rdiLpValid := rdi.lpValid

    // Register block: Raw Format enabled, no register access traffic and no
    // injected errors.
    val regs = adapter.io.regs
    regs.mailboxSideband.req.valid := false.B
    regs.mailboxSideband.req.bits := DontCare
    regs.mailboxSideband.resp.ready := true.B
    regs.sidebandRegTarget.req.ready := true.B
    regs.sidebandRegTarget.resp.valid := false.B
    regs.sidebandRegTarget.resp.bits := DontCare
    regs.remoteRegAccessThreshold := 0.U
    regs.linkReset := false.B
    regs.swRetrain := false.B
    regs.rawFormatEnable := true.B
    regs.internalCorrError := false.B
    regs.internalNonFatalError := false.B
    regs.internalFatalError := false.B
    regs.linkDownError := false.B
    port.paramExchSuccess := regs.paramExchSuccess
  }

  hookup(dieA, io.a)
  hookup(dieB, io.b)

  // D2D link, sideband: each die's config transmit side feeds the partner's
  // receive side, with credits returned the other way.
  dieB.io.rdi.plCfg := dieA.io.rdi.lpCfg
  dieB.io.rdi.plCfgVld := dieA.io.rdi.lpCfgVld
  dieA.io.rdi.plCfgCrd := dieB.io.rdi.lpCfgCrd
  dieA.io.rdi.plCfg := dieB.io.rdi.lpCfg
  dieA.io.rdi.plCfgVld := dieB.io.rdi.lpCfgVld
  dieB.io.rdi.plCfgCrd := dieA.io.rdi.lpCfgCrd

  // D2D link, mainband: one die's TX beat becomes the partner's RX beat.
  dieB.io.rdi.plValid := dieA.io.rdi.lpValid
  dieB.io.rdi.plData := dieA.io.rdi.lpData
  dieA.io.rdi.plValid := dieB.io.rdi.lpValid
  dieA.io.rdi.plData := dieB.io.rdi.lpData
}

class D2DAdapterTest extends AnyFunSpec with ChiselSim {
  private val fdiParams = FdiParams(nBytes = 64, ncWidth = 32)
  private val rdiParams = RdiParams(nBytes = 64, ncWidth = 32)
  private val sbParams = SidebandParams()

  private def harness =
    new D2DAdapterPairHarness(fdiParams, rdiParams, sbParams)

  private def initDie(p: D2DAdapterDiePort): Unit = {
    p.lpStateReq.poke(FDIStateReq.nop)
    p.lpLinkError.poke(false.B)
    p.lpIrdy.poke(false.B)
    p.lpValid.poke(false.B)
    p.lpData.poke(0.U)
    p.phyState.poke(RDIState.reset)
    p.phyInbandPres.poke(false.B)
    p.phyStallReq.poke(false.B)
  }

  private def waitUntil(c: D2DAdapterPairHarness, maxCycles: Int, what: String)(
      cond: => Boolean
  ): Unit = {
    var guard = 0
    while (!cond && guard < maxCycles) {
      c.clock.step()
      guard += 1
    }
    assert(guard < maxCycles, s"timed out waiting for $what")
  }

  private def is(p: D2DAdapterDiePort, s: FDIState.Type): Boolean =
    p.plStateSts.peek().litValue == s.litValue

  /** Bring both dies from reset up to Active, driving only the protocol state
    * requests and the physical-layer status.
    */
  private def bringUpLink(c: D2DAdapterPairHarness): Unit = {
    val dies = Seq(c.io.a, c.io.b)
    dies.foreach(initDie)
    c.clock.step(4)

    // Physical layers report presence. Each adapter asks its RDI for Active,
    // and the PHY goes there.
    for (p <- dies) p.phyInbandPres.poke(true.B)
    waitUntil(c, 40, "both adapters to ask RDI for Active") {
      dies.forall(
        _.rdiLpStateReq.peek().litValue == RDIStateReq.active.litValue
      )
    }
    for (p <- dies) p.phyState.poke(RDIState.active)

    // The adapters exchange capabilities and signal inband presence upward.
    waitUntil(c, 400, "both dies to signal inband presence") {
      dies.forall(_.plInbandPres.peek().litToBoolean)
    }
    for (p <- dies) p.paramExchSuccess.expect(true.B)

    // Now the protocol layers request Active.
    for (p <- dies) p.lpStateReq.poke(FDIStateReq.active)
    waitUntil(c, 400, "both dies to reach Active") {
      dies.forall(is(_, FDIState.active))
    }
    // pl_protocol_vld is registered off inband presence.
    c.clock.step(2)
  }

  describe("D2DAdapter pair") {
    it("Brought the link up to Active from both sides") {
      simulate(harness) { c =>
        bringUpLink(c)

        for (p <- Seq(c.io.a, c.io.b)) {
          p.plInbandPres.expect(true.B)
          p.plRxActiveReq.expect(true.B)
          p.plProtocolVld.expect(true.B)
          p.plProtocol.expect(FDIProtocol.streamingNoManagementTransport)
          p.plProtocolFlitFmt.expect(FDIFlitFormat.rawFormat)
          p.rdiLpStateReq.expect(RDIStateReq.active)
          p.plStallReq.expect(false.B)
          p.plTrdy.expect(true.B)
        }
      }
    }

    it("Carried protocol data from each die to the other") {
      simulate(harness) { c =>
        bringUpLink(c)

        // Raw Format passes a beat through both adapters in the cycle it is
        // offered: die A's protocol layer pushes it, and die B's protocol
        // layer sees it, unmodified, with no added latency.
        val a = BigInt("0123456789abcdef", 16)
        val b = BigInt("fedcba9876543210", 16) << 256
        c.io.a.plTrdy.expect(true.B)
        c.io.a.lpData.poke(a.U)
        c.io.a.lpValid.poke(true.B)
        c.io.a.lpIrdy.poke(true.B)
        c.io.b.lpData.poke(b.U)
        c.io.b.lpValid.poke(true.B)
        c.io.b.lpIrdy.poke(true.B)
        c.io.b.plValid.expect(true.B)
        c.io.b.plData.expect(a.U)
        c.io.a.plValid.expect(true.B)
        c.io.a.plData.expect(b.U)
        c.clock.step()

        for (p <- Seq(c.io.a, c.io.b)) {
          p.lpValid.poke(false.B)
          p.lpIrdy.poke(false.B)
        }
        c.io.a.plValid.expect(false.B)
        c.io.b.plValid.expect(false.B)
      }
    }

    it("Ran the physical-layer stall handshake through the mainband") {
      simulate(harness) { c =>
        bringUpLink(c)

        // The physical layer of die A requests a stall. The mainband has no
        // buffer, so the adapter first stalls its protocol layer over FDI,
        // shuts the transmit gate, and only then acknowledges on RDI.
        c.io.a.rdiLpStallAck.expect(false.B)
        c.io.a.phyStallReq.poke(true.B)
        var fdiStalled = false
        waitUntil(c, 40, "die A to acknowledge the physical-layer stall") {
          fdiStalled ||= c.io.a.plStallReq.peek().litToBoolean
          c.io.a.rdiLpStallAck.peek().litToBoolean
        }
        assert(fdiStalled, "the RDI stall was acked without an FDI stall")
        c.io.a.plStallReq.expect(true.B)

        // While stalled the protocol side is back-pressured, and the link
        // stays Active.
        for (_ <- 0 until 4) {
          c.io.a.plTrdy.expect(false.B)
          c.io.a.rdiLpValid.expect(false.B)
          c.io.a.plStateSts.expect(FDIState.active)
          c.clock.step()
        }

        // Releasing the request completes the 4-phase handshake.
        c.io.a.phyStallReq.poke(false.B)
        waitUntil(c, 40, "die A to release the stall acknowledgement") {
          !c.io.a.rdiLpStallAck.peek().litToBoolean
        }
        waitUntil(c, 40, "die A to accept protocol beats again") {
          c.io.a.plTrdy.peek().litToBoolean
        }
        c.io.a.plStallReq.expect(false.B)
        c.io.a.plStateSts.expect(FDIState.active)
      }
    }

    it("Answered a physical-layer stall while the link was not Active") {
      simulate(harness) { c =>
        Seq(c.io.a, c.io.b).foreach(initDie)
        c.clock.step(4)

        // The transmit gate never opened, so there is nothing to drain and no
        // FDI stall to run: the RDI stall is acked at once.
        c.io.a.plTrdy.expect(false.B)
        c.io.a.phyStallReq.poke(true.B)
        waitUntil(c, 10, "die A to acknowledge the physical-layer stall") {
          c.io.a.plStallReq.expect(false.B)
          c.io.a.rdiLpStallAck.peek().litToBoolean
        }
        c.io.a.phyStallReq.poke(false.B)
        waitUntil(c, 10, "die A to release the stall acknowledgement") {
          !c.io.a.rdiLpStallAck.peek().litToBoolean
        }
      }
    }

    it("Stalled the protocol layer and exited Active on a link reset") {
      simulate(harness) { c =>
        bringUpLink(c)
        val dies = Seq(c.io.a, c.io.b)

        // Die A's protocol layer requests a link reset. The adapter must first
        // stall the protocol layer over FDI.
        c.io.a.lpStateReq.poke(FDIStateReq.linkReset)
        waitUntil(c, 200, "die A to stall its protocol layer") {
          c.io.a.plStallReq.peek().litToBoolean
        }

        // Die B answers once its own protocol layer is stalled, and die A
        // leaves Active and asks its RDI for LinkReset.
        waitUntil(c, 400, "die A to reach linkReset") {
          is(c.io.a, FDIState.linkReset)
        }
        waitUntil(c, 10, "die A to ask RDI for LinkReset") {
          c.io.a.rdiLpStateReq.peek().litValue ==
            RDIStateReq.linkReset.litValue
        }
        c.io.b.plStallReq.expect(true.B)

        // The PHYs carry the LinkReset: each stalls its adapter, then both
        // RDIs move to LinkReset.
        c.io.b.lpStateReq.poke(FDIStateReq.nop)
        for (p <- dies) p.phyStallReq.poke(true.B)
        waitUntil(c, 40, "both RDI stall acknowledgements") {
          dies.forall(_.rdiLpStallAck.peek().litToBoolean)
        }
        for (p <- dies) {
          p.phyState.poke(RDIState.linkReset)
          p.phyStallReq.poke(false.B)
        }

        waitUntil(c, 400, "both dies to reach linkReset") {
          dies.forall(is(_, FDIState.linkReset))
        }
        // Inband presence is registered off the state, so let it settle.
        c.clock.step(2)
        for (p <- dies) {
          p.plInbandPres.expect(false.B)
          p.plTrdy.expect(false.B)
        }
      }
    }

    it("Reported a protocol link error to the physical layer") {
      simulate(harness) { c =>
        bringUpLink(c)

        // lp_linkerror is forwarded from FDI to RDI, and the physical layer
        // reporting linkError takes the adapter out of Active.
        c.io.a.rdiLpLinkError.expect(false.B)
        c.io.a.lpLinkError.poke(true.B)
        c.io.a.rdiLpLinkError.expect(true.B)
        c.clock.step()
        c.io.a.plTrdy.expect(false.B)
        c.io.a.phyState.poke(RDIState.linkError)
        waitUntil(c, 200, "die A to enter linkError") {
          is(c.io.a, FDIState.linkError)
        }
        waitUntil(c, 10, "die A to drop pl_rx_active_req") {
          !c.io.a.plRxActiveReq.peek().litToBoolean
        }
        c.clock.step(2)
        c.io.a.plInbandPres.expect(false.B)
        c.io.a.plProtocolVld.expect(false.B)
      }
    }
  }
}

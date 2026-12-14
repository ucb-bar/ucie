/*
  Description:
    Tests for D2DSidebandModule, the adapter's bridge onto the sideband
    network. It owns a D2DSidebandChannel (FDI node + RDI node + D2D switch)
    and the register access mailbox. The Adapter LSM builds whole 128-bit
    sideband packets, and this module forwards them with priority over the
    mailbox and hands every received packet back to the LSM.

    The harness cross-connects two modules over their RDI (physical-side)
    config ports, which is where remote traffic leaves and enters the die. A
    packet offered by one module therefore travels through its channel, over
    the link, and back up through the partner's channel.
 */
package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.simulator.scalatest.ChiselSim
import edu.berkeley.cs.uciedigital.fdi.FdiParams
import edu.berkeley.cs.uciedigital.rdi.RDIState
import edu.berkeley.cs.uciedigital.sideband.SidebandParams
import org.scalatest.funspec.AnyFunSpec

/** Scala-side encodings of the Adapter's sideband messages, so tests can poke
  * and check whole packets. The layout follows SBMsgCreate: opcode [4:0],
  * msgCode [21:14], srcid [31:29], msgSubcode [39:32], msgInfo [55:40], dstid
  * [58:56], CP [62], DP [63] and data [127:64].
  */
object AdapterSbMsg {
  final case class Msg(name: String, opcode: Int, code: Int, sub: Int)

  private val noData = 0x12 // MessageWithoutData
  private val with64 = 0x1b // MessageWith64bData

  val ReqActive = Msg("Req.Active", noData, 0x03, 0x01)
  val ReqL1 = Msg("Req.L1", noData, 0x03, 0x04)
  val ReqL2 = Msg("Req.L2", noData, 0x03, 0x08)
  val ReqLinkReset = Msg("Req.LinkReset", noData, 0x03, 0x09)
  val ReqDisable = Msg("Req.Disable", noData, 0x03, 0x0c)
  val RspActive = Msg("Rsp.Active", noData, 0x04, 0x01)
  val RspPmNak = Msg("Rsp.PMNAK", noData, 0x04, 0x02)
  val RspL1 = Msg("Rsp.L1", noData, 0x04, 0x04)
  val RspL2 = Msg("Rsp.L2", noData, 0x04, 0x08)
  val RspLinkReset = Msg("Rsp.LinkReset", noData, 0x04, 0x09)
  val RspDisable = Msg("Rsp.Disable", noData, 0x04, 0x0c)
  val AdvCap = Msg("AdvCap.Adapter", with64, 0x01, 0x00)
  val ErrCorrectable = Msg("ErrMsg.Correctable", noData, 0x09, 0x00)
  val ErrNonFatal = Msg("ErrMsg.NonFatal", noData, 0x09, 0x01)
  val ErrFatal = Msg("ErrMsg.Fatal", noData, 0x09, 0x02)
  val ParityReq = Msg("ParityFeature.Req", noData, 0x07, 0x00)
  val ParityNak = Msg("ParityFeature.Nak", noData, 0x08, 0x01)

  val linkManagement: Seq[Msg] = Seq(
    ReqActive,
    ReqL1,
    ReqL2,
    ReqLinkReset,
    ReqDisable,
    RspActive,
    RspPmNak,
    RspL1,
    RspL2,
    RspLinkReset,
    RspDisable
  )
  val all: Seq[Msg] = linkManagement ++ Seq(
    AdvCap,
    ErrCorrectable,
    ErrNonFatal,
    ErrFatal,
    ParityReq,
    ParityNak
  )

  private val d2d = 0x1
  private val remoteD2d = 0x5

  /** A D2D to remote D2D packet, as the Adapter LSM builds it. */
  def packet(m: Msg, data: BigInt = 0, msgInfo: Int = 0): BigInt =
    (data << 64) | (BigInt(remoteD2d) << 56) | (BigInt(msgInfo) << 40) |
      (BigInt(m.sub) << 32) | (BigInt(d2d) << 29) | (BigInt(m.code) << 14) |
      BigInt(m.opcode)

  /** The Stall form of a message, MsgInfo FFFFh. */
  def stall(m: Msg): BigInt = packet(m, msgInfo = 0xffff)

  def is(p: BigInt, m: Msg): Boolean =
    (p & 0x1f) == m.opcode && ((p >> 14) & 0xff) == m.code &&
      ((p >> 32) & 0xff) == m.sub

  def isStall(p: BigInt, m: Msg): Boolean =
    is(p, m) && ((p >> 40) & 0xffff) == 0xffff

  def data(p: BigInt): BigInt = p >> 64

  /** Header and payload, without the parity bits the transmit node sets. */
  def withoutParity(p: BigInt): BigInt = p & ~(BigInt(3) << 62)

  def nameOf(p: BigInt): String =
    all.find(is(p, _)).map(_.name).getOrElse(f"unknown 0x$p%x")
}

class D2DSidebandPairHarness(fdiParams: FdiParams, sbParams: SidebandParams)
    extends Module {
  val io = IO(new Bundle {
    val a = new D2DSidebandModuleIO(sbParams)
    val b = new D2DSidebandModuleIO(sbParams)
    val aRegs = new AdapterSidebandStatusIO
    val bRegs = new AdapterSidebandStatusIO
    // RDI pl_wake_ack on both dies. RDI sideband sends wait for it.
    val wakeAck = Input(Bool())
    // Die A's protocol-facing FDI config port, to watch for misrouting.
    val aFdiPlCfgVld = Output(Bool())
    val aRdiLpCfgVld = Output(Bool())
  })

  private val dieA = Module(new D2DSidebandModule(fdiParams, sbParams))
  private val dieB = Module(new D2DSidebandModule(fdiParams, sbParams))

  dieA.io.sb <> io.a
  dieB.io.sb <> io.b
  io.aRegs <> dieA.io.regs
  io.bRegs <> dieB.io.regs

  for (die <- Seq(dieA, dieB)) {
    // No register access traffic: the mailbox and the register target idle.
    die.io.mailbox.req.valid := false.B
    die.io.mailbox.req.bits := DontCare
    die.io.mailbox.resp.ready := true.B
    die.io.regTarget.req.ready := true.B
    die.io.regTarget.resp.valid := false.B
    die.io.regTarget.resp.bits := DontCare
    die.io.remoteRegAccessThreshold := 0.U
    die.io.linkReset := false.B
    die.io.rdiState := RDIState.active
    die.io.adapterLinkInvalid := false.B
    die.io.rdi.plWakeAck := io.wakeAck

    // The FDI port idles, with lp_clk_ack high so that anything routed to it
    // would show on pl_cfg_vld.
    die.io.fdi.lpCfg := 0.U
    die.io.fdi.lpCfgVld := false.B
    die.io.fdi.lpCfgCrd := false.B
    die.io.fdi.lpClkAck := true.B
  }
  io.aFdiPlCfgVld := dieA.io.fdi.plCfgVld
  io.aRdiLpCfgVld := dieA.io.rdi.lpCfgVld

  // D2D link over the RDI config ports: each die's transmit side feeds the
  // other's receive side, and credits are returned the other way.
  dieB.io.rdi.plCfg := dieA.io.rdi.lpCfg
  dieB.io.rdi.plCfgVld := dieA.io.rdi.lpCfgVld
  dieA.io.rdi.plCfgCrd := dieB.io.rdi.lpCfgCrd
  dieA.io.rdi.plCfg := dieB.io.rdi.lpCfg
  dieA.io.rdi.plCfgVld := dieB.io.rdi.lpCfgVld
  dieB.io.rdi.plCfgCrd := dieA.io.rdi.lpCfgCrd
}

class D2DSidebandModuleTest extends AnyFunSpec with ChiselSim {
  import AdapterSbMsg._

  private val fdiParams = FdiParams(nBytes = 64, ncWidth = 32)
  private val sbParams = SidebandParams()

  private def harness = new D2DSidebandPairHarness(fdiParams, sbParams)

  private def initIdle(c: D2DSidebandPairHarness): Unit = {
    for (p <- Seq(c.io.a, c.io.b)) {
      p.sntValid.poke(false.B)
      p.sntBits.poke(0.U)
    }
    c.io.wakeAck.poke(true.B)
  }

  /** Offer one packet and hold it until the channel accepts it. */
  private def offer(
      c: D2DSidebandPairHarness,
      from: D2DSidebandModuleIO,
      pkt: BigInt
  ): Unit = {
    from.sntValid.poke(true.B)
    from.sntBits.poke(pkt.U)
    var guard = 0
    while (!from.rdy.peek().litToBoolean && guard < 60) {
      c.clock.step()
      guard += 1
    }
    assert(guard < 60, s"${nameOf(pkt)}: the channel never took the packet")
    c.clock.step()
    from.sntValid.poke(false.B)
  }

  /** Wait for the partner to hand the packet to its LSM, exactly once. */
  private def expectDelivered(
      c: D2DSidebandPairHarness,
      to: D2DSidebandModuleIO,
      pkt: BigInt
  ): Unit = {
    var seen = 0
    var guard = 0
    while (seen == 0 && guard < 120) {
      if (to.rcvValid.peek().litToBoolean) {
        val got = to.rcvBits.peek().litValue
        assert(
          withoutParity(got) == withoutParity(pkt),
          f"expected ${nameOf(pkt)} 0x$pkt%x, the partner got 0x$got%x"
        )
        seen += 1
      }
      c.clock.step()
      guard += 1
    }
    assert(seen == 1, s"${nameOf(pkt)}: the partner never received it")
    // A packet is handed over in a single cycle.
    for (_ <- 0 until 8) {
      to.rcvValid.expect(false.B)
      c.clock.step()
    }
  }

  private def send(
      c: D2DSidebandPairHarness,
      from: D2DSidebandModuleIO,
      to: D2DSidebandModuleIO,
      pkt: BigInt
  ): Unit = {
    offer(c, from, pkt)
    expectDelivered(c, to, pkt)
  }

  describe("D2DSidebandModule") {
    it("Carried every Adapter link-management message over the link") {
      simulate(harness) { c =>
        initIdle(c)
        c.clock.step(4)
        c.io.a.rcvValid.expect(false.B)
        c.io.b.rcvValid.expect(false.B)

        for (m <- linkManagement) {
          send(c, c.io.a, c.io.b, packet(m))
        }
        // The capability advertisement carries its 64-bit payload intact.
        send(c, c.io.a, c.io.b, packet(AdvCap, data = BigInt("91", 16)))
        send(
          c,
          c.io.a,
          c.io.b,
          packet(AdvCap, data = BigInt("a5a5a5a55a5a5a5a", 16))
        )
      }
    }

    it("Carried messages in the reverse direction as well") {
      simulate(harness) { c =>
        initIdle(c)
        c.clock.step(4)
        // Same path, driven from die B: the harness link and the module's
        // receive path are symmetric.
        send(c, c.io.b, c.io.a, packet(ReqActive))
        send(c, c.io.b, c.io.a, stall(RspLinkReset))
      }
    }

    it("Kept the channel idle while no message was offered") {
      simulate(harness) { c =>
        initIdle(c)
        // With nothing offered, nothing is accepted, sent or delivered.
        for (_ <- 0 until 20) {
          c.io.a.rdy.expect(false.B)
          c.io.b.rdy.expect(false.B)
          c.io.a.rcvValid.expect(false.B)
          c.io.b.rcvValid.expect(false.B)
          c.io.aRdiLpCfgVld.expect(false.B)
          c.clock.step()
        }
      }
    }

    it("Ran a request/response exchange in both directions") {
      simulate(harness) { c =>
        initIdle(c)
        c.clock.step(4)
        // Die A requests Active and die B answers: the pattern every adapter
        // state transition uses.
        send(c, c.io.a, c.io.b, packet(ReqActive))
        send(c, c.io.b, c.io.a, packet(RspActive))
      }
    }

    it("Handed an unrecognised message to the LSM without logging it") {
      simulate(harness) { c =>
        initIdle(c)
        c.clock.step(4)

        // The LSM builds the packets, so no opcode is translated here. On
        // receive, every packet goes to the LSM, whose parts each take only
        // their own messages. A packet none of them owns must not be logged
        // as an error or a capability, and must not wedge the channel.
        val unknown = packet(Msg("undefined", 0x12, 0x03, 0x77))
        offer(c, c.io.a, unknown)
        var guard = 0
        while (!c.io.b.rcvValid.peek().litToBoolean && guard < 120) {
          c.io.bRegs.errMsgFatal.expect(false.B)
          c.clock.step()
          guard += 1
        }
        assert(guard < 120, "die B never received the packet")
        c.io.bRegs.errMsgFatal.expect(false.B)
        c.io.bRegs.errMsgNonFatal.expect(false.B)
        c.io.bRegs.errMsgCorrectable.expect(false.B)
        c.io.bRegs.advCapAdapter.valid.expect(false.B)
        c.clock.step()

        // A defined message still works afterwards.
        send(c, c.io.a, c.io.b, packet(ReqActive))
      }
    }

    it("Logged ErrMsg and AdvCap messages from the remote") {
      simulate(harness) { c =>
        initIdle(c)
        c.clock.step(4)

        def expectLogged(pkt: BigInt, flag: AdapterSidebandStatusIO => Bool) = {
          offer(c, c.io.a, pkt)
          var guard = 0
          while (!c.io.b.rcvValid.peek().litToBoolean && guard < 120) {
            c.clock.step()
            guard += 1
          }
          assert(guard < 120, s"${nameOf(pkt)} never arrived")
          // The status pulses with the delivery, and only its own bit.
          val regs = c.io.bRegs
          val flags = Seq(
            regs.errMsgFatal,
            regs.errMsgNonFatal,
            regs.errMsgCorrectable,
            regs.advCapAdapter.valid
          )
          for (f <- flags) f.expect((f eq flag(regs)).B)
          c.clock.step()
          for (f <- flags) f.expect(false.B)
        }

        expectLogged(packet(ErrFatal), _.errMsgFatal)
        expectLogged(packet(ErrNonFatal), _.errMsgNonFatal)
        expectLogged(packet(ErrCorrectable), _.errMsgCorrectable)

        val payload = BigInt("0000000000000091", 16)
        offer(c, c.io.a, packet(AdvCap, data = payload))
        var guard = 0
        while (
          !c.io.bRegs.advCapAdapter.valid.peek().litToBoolean && guard < 120
        ) {
          c.clock.step()
          guard += 1
        }
        assert(guard < 120, "AdvCap was never logged")
        c.io.bRegs.advCapAdapter.bits.expect(payload.U)
      }
    }

    it("Kept D2D link traffic off the protocol-facing FDI port") {
      simulate(harness) { c =>
        initIdle(c)
        c.clock.step(4)

        // A link-management message is addressed to the partner D2D layer, so
        // the switch must route it out on RDI only: die A's protocol-facing
        // FDI output must stay quiet for the whole exchange.
        c.io.a.sntValid.poke(true.B)
        c.io.a.sntBits.poke(packet(ReqActive).U)
        var guard = 0
        while (!c.io.a.rdy.peek().litToBoolean && guard < 60) {
          c.io.aFdiPlCfgVld.expect(false.B)
          c.clock.step()
          guard += 1
        }
        assert(guard < 60, "the sideband channel never accepted the message")
        c.clock.step()
        c.io.a.sntValid.poke(false.B)

        var seen = false
        var sentOnRdi = false
        guard = 0
        while (!seen && guard < 120) {
          c.io.aFdiPlCfgVld.expect(false.B)
          sentOnRdi ||= c.io.aRdiLpCfgVld.peek().litToBoolean
          seen = c.io.b.rcvValid.peek().litToBoolean
          c.clock.step()
          guard += 1
        }
        assert(seen, "die B never received the message")
        assert(sentOnRdi, "the message never appeared on die A's RDI")
      }
    }

    it("Held RDI sideband traffic until RDI acknowledged the wake") {
      simulate(harness) { c =>
        initIdle(c)
        c.io.wakeAck.poke(false.B)
        c.clock.step(4)

        // lp_cfg waits for pl_wake_ack, so the message stays on this die,
        // whether or not the channel has taken it in yet.
        val pkt = packet(ReqLinkReset)
        c.io.a.sntValid.poke(true.B)
        c.io.a.sntBits.poke(pkt.U)
        var accepted = false
        for (_ <- 0 until 40) {
          c.io.aRdiLpCfgVld.expect(false.B)
          c.io.b.rcvValid.expect(false.B)
          if (!accepted && c.io.a.rdy.peek().litToBoolean) accepted = true
          c.clock.step()
          if (accepted) c.io.a.sntValid.poke(false.B)
        }

        // With the wake acknowledged, it goes out and arrives once.
        c.io.wakeAck.poke(true.B)
        if (!accepted) offer(c, c.io.a, pkt)
        expectDelivered(c, c.io.b, pkt)
      }
    }
  }
}

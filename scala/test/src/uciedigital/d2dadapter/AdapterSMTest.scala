/*
  Description:
    Tests for AdapterLSM, the D2D adapter link state machine (Stage 3 link
    init, the Active Entry handshake, LinkReset, Disabled, Retrain and
    LinkError).

    Two harness styles are used:
      - Single instance, with the test playing the protocol layer (FDI), the
        physical layer (RDI) and the remote partner's sideband. This gives
        direct control over every arc, including error and abort paths.
      - Back-to-back pair whose sideband message ports are cross-connected, so
        the request/response exchanges run against a real partner and the full
        RESET -> ACTIVE bring-up is exercised end to end.

    The protocol layer model answers pl_rx_active_req with lp_rx_active_sts
    and linkmgmt_stallreq with linkmgmt_stalldone one cycle later, as a
    registered protocol layer would. A test turns either off to hold it.
 */
package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util.Valid
import chisel3.simulator.scalatest.ChiselSim
import edu.berkeley.cs.uciedigital.fdi.{FDIState, FDIStateReq, FdiParams}
import edu.berkeley.cs.uciedigital.rdi.{RDIState, RDIStateReq, RdiParams}
import edu.berkeley.cs.uciedigital.sideband.SidebandParams
import org.scalatest.funspec.AnyFunSpec

/** Two AdapterLSMs with their sideband message ports cross-connected: what one
  * sends this cycle, the other receives the next. Mirrors the D2D link where
  * both dies run the same state machine. The channel is always ready.
  */
class AdapterLSMPairHarness(
    fdiParams: FdiParams,
    rdiParams: RdiParams,
    sbParams: SidebandParams
) extends Module {
  val io = IO(new Bundle {
    val a = new AdapterLSMIO(fdiParams, rdiParams, sbParams)
    val b = new AdapterLSMIO(fdiParams, rdiParams, sbParams)
  })

  private val dieA = Module(new AdapterLSM(fdiParams, rdiParams, sbParams))
  private val dieB = Module(new AdapterLSM(fdiParams, rdiParams, sbParams))
  dieA.io <> io.a
  dieB.io <> io.b

  // The io.a/io.b sb_rcv and sb_rdy inputs are unused: the pair drives its
  // own sideband.
  private def link(from: AdapterLSM, to: AdapterLSM): Unit = {
    val wire = RegInit(0.U.asTypeOf(Valid(UInt(sbParams.sbNodeMsgWidth.W))))
    wire := from.io.sb_snd
    to.io.sb_rcv := wire
    from.io.sb_rdy := true.B
  }
  link(dieA, dieB)
  link(dieB, dieA)
}

class AdapterSMTest extends AnyFunSpec with ChiselSim {
  import AdapterSbMsg._

  private val fdiParams = FdiParams(nBytes = 64, ncWidth = 32)
  private val rdiParams = RdiParams(nBytes = 64, ncWidth = 32)

  // LinkError holds for 16 ms. The residency is a parameter, so these tests
  // use a short one to reach the recovery arcs.
  private val residency = 16
  private val sbParams = SidebandParams(linkErrorMinResidencyCycles = residency)

  // Raw Format, Streaming and Stack0_Enable, as D2DAdapter advertises
  private val advCapPayload = BigInt("91", 16)

  private def dut = new AdapterLSM(fdiParams, rdiParams, sbParams)
  private def pair = new AdapterLSMPairHarness(fdiParams, rdiParams, sbParams)

  // ==========================================================================
  // Models of the protocol layer, the physical layer and the partner
  // ==========================================================================

  private class Die(val io: AdapterLSMIO, val name: String) {
    var followRx = true
    var followStall = true
  }

  private class Bench(clock: Clock, val dies: Seq[Die]) {
    def step(n: Int = 1): Unit = for (_ <- 0 until n) {
      val seen = dies.map { d =>
        (
          d.io.fdi_pl_rx_active_req.peek().litToBoolean,
          d.io.linkmgmt_stallreq.peek().litToBoolean
        )
      }
      clock.step()
      for ((d, (rx, stall)) <- dies.zip(seen)) {
        if (d.followRx) d.io.fdi_lp_rx_active_sts.poke(rx.B)
        if (d.followStall) d.io.linkmgmt_stalldone.poke(stall.B)
      }
    }

    def waitUntil(what: String, maxCycles: Int = 200)(cond: => Boolean): Int = {
      var n = 0
      while (!cond && n < maxCycles) {
        step()
        n += 1
      }
      assert(n < maxCycles, s"timed out waiting for $what")
      n
    }

    def state(d: Die): BigInt = d.io.fdi_pl_state_sts.peek().litValue
    def rdiReq(d: Die): BigInt = d.io.rdi_lp_state_req.peek().litValue

    def waitForState(d: Die, s: FDIState.Type, maxCycles: Int = 300): Unit = {
      waitUntil(s"${d.name} to reach $s", maxCycles)(state(d) == s.litValue)
      // pl_inband_pres is registered off the state, so let it settle.
      step(2)
    }

    def offered(d: Die, m: Msg): Boolean =
      d.io.sb_snd.valid.peek().litToBoolean &&
        is(d.io.sb_snd.bits.peek().litValue, m)

    /** Wait until the adapter offers a message, check the whole packet, then
      * let the channel take it.
      */
    def expectSb(d: Die, m: Msg, data: BigInt = 0, maxCycles: Int = 60) = {
      waitUntil(s"${d.name} to offer ${m.name}", maxCycles)(offered(d, m))
      d.io.sb_snd.bits.expect(packet(m, data).U)
      d.io.sb_rdy.poke(true.B)
      step()
      d.io.sb_rdy.poke(false.B)
    }

    /** Deliver one packet from the remote partner. */
    def rcv(d: Die, pkt: BigInt): Unit = {
      d.io.sb_rcv.valid.poke(true.B)
      d.io.sb_rcv.bits.poke(pkt.U)
      step()
      d.io.sb_rcv.valid.poke(false.B)
    }

    /** Idle inputs. sb_rdy starts low, so an outgoing message stays offered
      * until the test lets the channel take it.
      */
    def init(d: Die): Unit = {
      d.io.fdi_lp_state_req.poke(FDIStateReq.nop)
      d.io.fdi_lp_linkerror.poke(false.B)
      d.io.internal_linkerror.poke(false.B)
      d.io.fdi_lp_rx_active_sts.poke(false.B)
      d.io.rdi_pl_state_sts.poke(RDIState.reset)
      d.io.rdi_pl_stallreq.poke(false.B)
      d.io.sw_retrain.poke(false.B)
      d.io.rdi_pl_inband_pres.poke(false.B)
      d.io.sb_rcv.valid.poke(false.B)
      d.io.sb_rcv.bits.poke(0.U)
      d.io.sb_rdy.poke(false.B)
      d.io.linkmgmt_stalldone.poke(false.B)
      d.io.adv_cap_payload.poke(advCapPayload.U)
    }

    /** The PHY reports presence, the adapter asks RDI for Active, and the PHY
      * goes there.
      */
    def bringUpRdi(d: Die): Unit = {
      d.io.rdi_pl_inband_pres.poke(true.B)
      waitUntil(s"${d.name} to ask RDI for Active")(
        rdiReq(d) == RDIStateReq.active.litValue
      )
      d.io.rdi_pl_state_sts.poke(RDIState.active)
    }

    /** RDI up and both capability advertisements exchanged: FDI_BRINGUP. */
    def reachFdiBringup(d: Die): Unit = {
      init(d)
      step(2)
      bringUpRdi(d)
      expectSb(d, AdvCap, advCapPayload)
      rcv(d, packet(AdvCap, data = advCapPayload))
      waitUntil(s"${d.name} pl_inband_pres")(
        d.io.fdi_pl_inband_pres.peek().litToBoolean
      )
    }

    /** Walk a single instance from RESET to ACTIVE, playing a compliant
      * protocol layer, physical layer and partner. The protocol layer then
      * holds Active, as it does while the status is Active.
      */
    def bringUpToActive(d: Die): Unit = {
      reachFdiBringup(d)
      // NOP was held since reset, so this is the NOP to Active edge.
      d.io.fdi_lp_state_req.poke(FDIStateReq.active)
      expectSb(d, ReqActive)
      rcv(d, packet(RspActive))
      rcv(d, packet(ReqActive))
      // Rsp.Active follows the rx_active handshake.
      expectSb(d, RspActive)
      waitForState(d, FDIState.active)
    }
  }

  private def single(c: AdapterLSM): (Bench, Die) = {
    val d = new Die(c.io, "adapter")
    (new Bench(c.clock, Seq(d)), d)
  }

  // ==========================================================================
  // Link initialisation
  // ==========================================================================
  describe("AdapterLSM link initialisation") {
    it("Walked the link-init sub-states from reset to active") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.init(d)
        b.step(2)
        c.io.fdi_pl_state_sts.expect(FDIState.reset)
        c.io.fdi_pl_inband_pres.expect(false.B)
        c.io.rdi_lp_state_req.expect(RDIStateReq.nop)

        // INIT_START: nothing is requested until the PHY reports presence.
        b.step(2)
        c.io.rdi_lp_state_req.expect(RDIStateReq.nop)

        // RDI_BRINGUP: the adapter asks RDI for Active.
        c.io.rdi_pl_inband_pres.poke(true.B)
        b.waitUntil("the RDI Active request")(
          b.rdiReq(d) == RDIStateReq.active.litValue
        )

        // PARAM_EXCH waits for RDI Active before advertising.
        for (_ <- 0 until 4) {
          c.io.sb_snd.valid.expect(false.B)
          b.step()
        }
        c.io.rdi_pl_state_sts.poke(RDIState.active)
        b.waitUntil("the capability advertisement")(b.offered(d, AdvCap))
        c.io.sb_snd.bits.expect(packet(AdvCap, advCapPayload).U)

        // The log records what this adapter sent, when the channel takes it.
        c.io.adv_cap_sent.valid.expect(false.B)
        c.io.sb_rdy.poke(true.B)
        c.io.adv_cap_sent.valid.expect(true.B)
        c.io.adv_cap_sent.bits.expect(advCapPayload.U)
        b.step()
        c.io.sb_rdy.poke(false.B)
        c.io.param_exch_success.expect(false.B)

        // The partner advertises too -> FDI_BRINGUP, inband presence rises.
        b.rcv(d, packet(AdvCap, data = advCapPayload))
        b.waitUntil("pl_inband_pres")(
          c.io.fdi_pl_inband_pres.peek().litToBoolean
        )
        c.io.param_exch_success.expect(true.B)
        c.io.invalid_param_exchange.expect(false.B)

        // The partner requests Active; the adapter asks the protocol layer
        // to open its receiver.
        b.rcv(d, packet(ReqActive))
        b.waitUntil("pl_rx_active_req")(
          c.io.fdi_pl_rx_active_req.peek().litToBoolean
        )

        // The protocol layer opens its receiver -> the adapter answers.
        b.expectSb(d, RspActive)

        // The local Active request goes out on the protocol layer's NOP to
        // Active edge, and its response completes init -> ACTIVE.
        c.io.fdi_lp_state_req.poke(FDIStateReq.active)
        b.expectSb(d, ReqActive)
        c.io.fdi_pl_state_sts.expect(FDIState.reset)
        b.rcv(d, packet(RspActive))
        b.waitForState(d, FDIState.active)
        c.io.fdi_pl_rx_active_req.expect(true.B)
        c.io.fdi_pl_inband_pres.expect(true.B)
        c.io.rdi_lp_state_req.expect(RDIStateReq.active)
        c.io.timeout.valid.expect(false.B)
      }
    }

    it("Sent a local Active request when the protocol layer asked first") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.reachFdiBringup(d)

        // In FDI_BRINGUP with no partner request seen yet, a NOP -> Active
        // edge from the protocol layer makes the adapter issue Req.Active.
        c.io.fdi_lp_state_req.poke(FDIStateReq.active)
        b.expectSb(d, ReqActive)
      }
    }

    it("Ignored an Active request that no NOP preceded") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.init(d)
        // Active held from reset is not a NOP to Active transition.
        c.io.fdi_lp_state_req.poke(FDIStateReq.active)
        b.step(2)
        b.bringUpRdi(d)
        b.expectSb(d, AdvCap, advCapPayload)
        b.rcv(d, packet(AdvCap, data = advCapPayload))
        b.waitUntil("pl_inband_pres")(
          c.io.fdi_pl_inband_pres.peek().litToBoolean
        )
        for (_ <- 0 until 40) {
          c.io.sb_snd.valid.expect(false.B)
          b.step()
        }

        // A NOP and then Active is the edge.
        c.io.fdi_lp_state_req.poke(FDIStateReq.nop)
        b.step(2)
        c.io.fdi_lp_state_req.poke(FDIStateReq.active)
        b.expectSb(d, ReqActive)
      }
    }
  }

  // ==========================================================================
  // State exits
  // ==========================================================================
  describe("AdapterLSM state exits") {
    it("Entered linkReset from active after the stall handshake") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.bringUpToActive(d)

        d.followStall = false
        c.io.fdi_lp_state_req.poke(FDIStateReq.linkReset)
        b.waitUntil("the FDI stall request")(
          c.io.linkmgmt_stallreq.peek().litToBoolean
        )
        b.expectSb(d, ReqLinkReset)
        b.rcv(d, packet(RspLinkReset))

        // Agreed, but Active is left only once the protocol layer is stalled.
        for (_ <- 0 until 10) {
          c.io.fdi_pl_state_sts.expect(FDIState.active)
          b.step()
        }
        d.followStall = true
        b.waitForState(d, FDIState.linkReset)
        c.io.fdi_pl_inband_pres.expect(false.B)
        c.io.rdi_lp_state_req.expect(RDIStateReq.linkReset)

        // The PHY follows. Once RDI reports the state the request is NOP.
        c.io.rdi_pl_state_sts.poke(RDIState.linkReset)
        b.step(2)
        c.io.rdi_lp_state_req.expect(RDIStateReq.nop)

        // Requesting Active again returns the adapter to reset, and the
        // adapter asks RDI back up.
        c.io.fdi_lp_state_req.poke(FDIStateReq.active)
        b.waitForState(d, FDIState.reset)
        b.waitUntil("the RDI Active request")(
          b.rdiReq(d) == RDIStateReq.active.litValue
        )
      }
    }

    it("Answered a remote link-reset request once its protocol layer stalled") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.bringUpToActive(d)

        // The partner initiates the link reset. The response also says this
        // side sends nothing more, so it waits for the FDI stall.
        d.followStall = false
        b.rcv(d, packet(ReqLinkReset))
        b.waitUntil("the FDI stall request")(
          c.io.linkmgmt_stallreq.peek().litToBoolean
        )
        for (_ <- 0 until 10) {
          c.io.sb_snd.valid.expect(false.B)
          b.step()
        }
        d.followStall = true
        b.expectSb(d, RspLinkReset)

        // The partner may still send until its LinkReset reaches this RDI, so
        // the receiver stays open and the adapter stays Active.
        c.io.fdi_lp_state_req.poke(FDIStateReq.nop)
        for (_ <- 0 until 10) {
          c.io.fdi_pl_state_sts.expect(FDIState.active)
          c.io.fdi_pl_rx_active_req.expect(true.B)
          b.step()
        }

        // The remote's LinkReset arrives as an RDI stall.
        c.io.rdi_pl_stallreq.poke(true.B)
        b.waitForState(d, FDIState.linkReset)
      }
    }

    it("Entered disabled from active and returned to reset") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.bringUpToActive(d)

        c.io.fdi_lp_state_req.poke(FDIStateReq.disabled)
        b.expectSb(d, ReqDisable)
        b.rcv(d, packet(RspDisable))
        b.waitForState(d, FDIState.disabled)
        c.io.fdi_pl_inband_pres.expect(false.B)
        c.io.rdi_lp_state_req.expect(RDIStateReq.disabled)

        c.io.rdi_pl_state_sts.poke(RDIState.disabled)
        b.step(2)
        c.io.rdi_lp_state_req.expect(RDIStateReq.nop)

        c.io.fdi_lp_state_req.poke(FDIStateReq.active)
        b.waitForState(d, FDIState.reset)
        b.waitUntil("the RDI Active request")(
          b.rdiReq(d) == RDIStateReq.active.litValue
        )
      }
    }

    it(
      "Answered a remote disable and left Disabled only on an Active request"
    ) {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.bringUpToActive(d)
        b.rcv(d, packet(ReqDisable))
        b.expectSb(d, RspDisable)
        c.io.fdi_lp_state_req.poke(FDIStateReq.nop)
        c.io.rdi_pl_stallreq.poke(true.B)
        b.waitForState(d, FDIState.disabled)
        c.io.rdi_pl_stallreq.poke(false.B)
        c.io.rdi_lp_state_req.expect(RDIStateReq.disabled)
        c.io.rdi_pl_state_sts.poke(RDIState.disabled)
        b.step(2)

        // The physical layer drops back to reset on its own. The LSM stays in
        // Disabled, and RDI is not asked back up.
        c.io.rdi_pl_state_sts.poke(RDIState.reset)
        for (_ <- 0 until 20) {
          b.step()
          c.io.fdi_pl_state_sts.expect(FDIState.disabled)
          c.io.rdi_lp_state_req.expect(RDIStateReq.nop)
        }

        // Disabled exits to Reset on Active.
        c.io.fdi_lp_state_req.poke(FDIStateReq.active)
        b.waitForState(d, FDIState.reset)
      }
    }

    it("Followed the physical layer into retrain and out to linkReset") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.bringUpToActive(d)

        // The PHY reports retrain: the adapter stalls the protocol layer and
        // drops RX before following. RDI can't be asked out of Retrain, so
        // the RDI request is NOP.
        c.io.rdi_pl_state_sts.poke(RDIState.retrain)
        b.waitUntil("the FDI stall request")(
          c.io.linkmgmt_stallreq.peek().litToBoolean
        )
        c.io.rdi_lp_state_req.expect(RDIStateReq.nop)
        b.waitForState(d, FDIState.retrain)
        c.io.rdi_lp_state_req.expect(RDIStateReq.nop)

        // From retrain a link reset can still be requested.
        c.io.fdi_lp_state_req.poke(FDIStateReq.linkReset)
        b.expectSb(d, ReqLinkReset)
        b.rcv(d, packet(RspLinkReset))
        b.waitForState(d, FDIState.linkReset)
      }
    }

    it("Entered disabled directly from retrain") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.bringUpToActive(d)
        c.io.rdi_pl_state_sts.poke(RDIState.retrain)
        b.waitForState(d, FDIState.retrain)

        c.io.fdi_lp_state_req.poke(FDIStateReq.disabled)
        b.expectSb(d, ReqDisable)
        b.rcv(d, packet(RspDisable))
        b.waitForState(d, FDIState.disabled)
      }
    }

    it("Entered disabled from linkReset") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.bringUpToActive(d)
        c.io.fdi_lp_state_req.poke(FDIStateReq.linkReset)
        b.expectSb(d, ReqLinkReset)
        b.rcv(d, packet(RspLinkReset))
        b.waitForState(d, FDIState.linkReset)

        // In linkReset only the disabled flow is arbitrated onto sideband.
        c.io.fdi_lp_state_req.poke(FDIStateReq.disabled)
        b.expectSb(d, ReqDisable)
        b.rcv(d, packet(RspDisable))
        b.waitForState(d, FDIState.disabled)
      }
    }

    it("Entered linkError from active and recovered to reset") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.bringUpToActive(d)

        // The PHY reports linkError. The adapter follows at once, with RX
        // still open, and closes the receiver.
        d.followRx = false
        c.io.rdi_pl_state_sts.poke(RDIState.linkError)
        b.waitForState(d, FDIState.linkError)
        c.io.fdi_pl_inband_pres.expect(false.B)
        b.waitUntil("pl_rx_active_req to drop")(
          !c.io.fdi_pl_rx_active_req.peek().litToBoolean
        )

        // The protocol layer asks for Active but still holds RX up. The
        // adapter neither asks RDI out of linkError nor leaves it until RX is
        // down, even after the minimum residency.
        c.io.fdi_lp_state_req.poke(FDIStateReq.active)
        for (_ <- 0 until 3 * residency) {
          c.io.rdi_lp_state_req.expect(RDIStateReq.nop)
          c.io.fdi_pl_state_sts.expect(FDIState.linkError)
          b.step()
        }

        // Dropping RX lets the adapter ask RDI for Active, and the PHY's
        // Reset completes the exit.
        d.followRx = true
        b.waitUntil("the RDI Active request")(
          b.rdiReq(d) == RDIStateReq.active.litValue
        )
        c.io.fdi_pl_state_sts.expect(FDIState.linkError)
        c.io.rdi_pl_state_sts.poke(RDIState.reset)
        b.waitForState(d, FDIState.reset)
      }
    }

    it("Entered linkError from reset and held its minimum residency") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.init(d)
        c.io.rdi_pl_inband_pres.poke(true.B)
        b.step(3)
        c.io.rdi_pl_state_sts.poke(RDIState.linkError)
        b.waitUntil("linkError")(b.state(d) == FDIState.linkError.litValue)
        c.io.fdi_lp_state_req.poke(FDIStateReq.active)

        // The RDI_BRINGUP request is a flop, so it can still be on the pin in
        // the first LinkError cycle. The PHY holds its own residency, so that
        // cycle cannot end LinkError.
        val stale = b.waitUntil("the request from link init to drop", 3)(
          b.rdiReq(d) == RDIStateReq.nop.litValue
        )

        // RX never opened, so only the residency holds the Active request.
        val waited = stale + b.waitUntil("the RDI Active request")(
          b.rdiReq(d) == RDIStateReq.active.litValue
        )
        assert(waited >= residency - 1, s"asked RDI up after $waited cycles")
        c.io.fdi_pl_inband_pres.expect(false.B)
      }
    }

    it("Entered linkError from linkReset") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.bringUpToActive(d)
        c.io.fdi_lp_state_req.poke(FDIStateReq.linkReset)
        b.expectSb(d, ReqLinkReset)
        b.rcv(d, packet(RspLinkReset))
        b.waitForState(d, FDIState.linkReset)

        // The PHY still reports Active here, so the adapter stays in
        // linkReset until the error is injected.
        c.io.rdi_pl_state_sts.poke(RDIState.linkError)
        b.waitForState(d, FDIState.linkError)
        c.io.fdi_pl_inband_pres.expect(false.B)
      }
    }

    it("Entered linkError from retrain") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.bringUpToActive(d)
        c.io.rdi_pl_state_sts.poke(RDIState.retrain)
        b.waitForState(d, FDIState.retrain)

        c.io.rdi_pl_state_sts.poke(RDIState.linkError)
        b.waitForState(d, FDIState.linkError)
        c.io.fdi_pl_inband_pres.expect(false.B)
      }
    }

    it("Entered linkError from disabled") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.bringUpToActive(d)
        c.io.fdi_lp_state_req.poke(FDIStateReq.disabled)
        b.expectSb(d, ReqDisable)
        b.rcv(d, packet(RspDisable))
        b.waitForState(d, FDIState.disabled)

        c.io.rdi_pl_state_sts.poke(RDIState.linkError)
        b.waitForState(d, FDIState.linkError)
      }
    }

    it("Entered linkReset straight out of reset during link init") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.init(d)
        b.step(2)
        b.bringUpRdi(d)
        b.step(3)

        // A link-reset request during link init: the NOP -> linkReset edge is
        // latched while still in reset, so the adapter leaves for linkReset
        // without ever reaching Active. RX is down throughout.
        c.io.fdi_lp_state_req.poke(FDIStateReq.linkReset)
        b.expectSb(d, ReqLinkReset)
        b.rcv(d, packet(RspLinkReset))
        b.waitForState(d, FDIState.linkReset)
        c.io.fdi_pl_inband_pres.expect(false.B)
      }
    }

    it("Entered disabled straight out of reset during link init") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.init(d)
        b.step(2)
        b.bringUpRdi(d)
        b.step(3)

        c.io.fdi_lp_state_req.poke(FDIStateReq.disabled)
        b.expectSb(d, ReqDisable)
        b.rcv(d, packet(RspDisable))
        b.waitForState(d, FDIState.disabled)
        c.io.fdi_pl_inband_pres.expect(false.B)
      }
    }

    it("Entered linkReset with no sideband handshake while RDI was in Reset") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.init(d)
        b.step(3)

        // RDI in Reset: the partner cannot be reached and needs no answer.
        c.io.fdi_lp_state_req.poke(FDIStateReq.linkReset)
        var offered = false
        b.waitUntil("linkReset") {
          offered ||= c.io.sb_snd.valid.peek().litToBoolean
          b.state(d) == FDIState.linkReset.litValue
        }
        assert(!offered, "a sideband message went out with RDI in Reset")
      }
    }

    it("Restarted link init when the link left reset mid-bringup") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        // Reach FDI_BRINGUP (inband presence is the observable marker) ...
        b.reachFdiBringup(d)
        c.io.param_exch_success.expect(true.B)

        // ... then have the physical layer report an error. The link state
        // leaves reset, so the link-init sub-state machine must rewind all
        // the way to INIT_START rather than resuming mid-bringup.
        c.io.rdi_pl_state_sts.poke(RDIState.linkError)
        b.waitForState(d, FDIState.linkError)
        c.io.fdi_pl_inband_pres.expect(false.B)
        c.io.param_exch_success.expect(false.B)

        // Recovering re-runs link init from the beginning: the capability
        // advertisement is sent again.
        c.io.fdi_lp_state_req.poke(FDIStateReq.active)
        b.waitUntil("the RDI Active request")(
          b.rdiReq(d) == RDIStateReq.active.litValue
        )
        c.io.rdi_pl_state_sts.poke(RDIState.reset)
        b.waitForState(d, FDIState.reset)
        b.waitUntil("the RDI Active request")(
          b.rdiReq(d) == RDIStateReq.active.litValue
        )
        c.io.rdi_pl_state_sts.poke(RDIState.active)
        b.expectSb(d, AdvCap, advCapPayload)
      }
    }

    it("Switched from its own Active request to answering the partner's") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.reachFdiBringup(d)

        // The protocol layer asks for Active first, so the adapter offers
        // Req.Active (held, because the channel is not ready).
        c.io.fdi_lp_state_req.poke(FDIStateReq.active)
        b.waitUntil("Req.Active")(b.offered(d, ReqActive))

        // The partner's own request then arrives. Once the receiver is open,
        // answering it takes priority, so the offered message switches from
        // Req.Active to Rsp.Active without an idle cycle in between.
        b.rcv(d, packet(ReqActive))
        b.waitUntil("Rsp.Active") {
          c.io.sb_snd.valid.expect(true.B)
          b.offered(d, RspActive)
        }

        // The request was not lost: it goes out after the response.
        b.expectSb(d, RspActive)
        b.expectSb(d, ReqActive)
      }
    }

    it("Returned to Active after the physical layer finished retraining") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.bringUpToActive(d)

        // PHY retrains; the adapter follows it into retrain.
        c.io.rdi_pl_state_sts.poke(RDIState.retrain)
        b.waitForState(d, FDIState.retrain)

        // The Retrain exit needs a NOP to Active edge from the protocol
        // layer. The adapter then asks RDI for Active.
        c.io.fdi_lp_state_req.poke(FDIStateReq.nop)
        b.step(3)
        c.io.fdi_lp_state_req.poke(FDIStateReq.active)
        b.waitUntil("the RDI Active request")(
          b.rdiReq(d) == RDIStateReq.active.litValue
        )
        c.io.rdi_pl_state_sts.poke(RDIState.active)

        // Every entry to Active runs the Active Entry handshake again.
        b.expectSb(d, ReqActive)
        b.rcv(d, packet(RspActive))
        b.step(4)
        c.io.fdi_pl_state_sts.expect(FDIState.retrain)
        b.rcv(d, packet(ReqActive))
        b.expectSb(d, RspActive)
        b.waitForState(d, FDIState.active, maxCycles = 80)
      }
    }

    it("Propagated link-error flags to the physical layer") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.init(d)
        b.step()
        c.io.rdi_lp_linkerror.expect(false.B)

        // The protocol layer's lp_linkerror is a level, passed through.
        c.io.fdi_lp_linkerror.poke(true.B)
        b.step()
        c.io.rdi_lp_linkerror.expect(true.B)
        c.io.fdi_lp_linkerror.poke(false.B)
        b.step()
        c.io.rdi_lp_linkerror.expect(false.B)

        // The adapter's own errors are events, held until RDI reports
        // LinkError.
        c.io.internal_linkerror.poke(true.B)
        b.step()
        c.io.internal_linkerror.poke(false.B)
        for (_ <- 0 until 5) {
          c.io.rdi_lp_linkerror.expect(true.B)
          b.step()
        }
        c.io.rdi_pl_state_sts.poke(RDIState.linkError)
        b.step()
        c.io.rdi_lp_linkerror.expect(false.B)
      }
    }

    it("Held the sideband message until the channel accepted it") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.bringUpToActive(d)

        // sb_rdy stays low, so the request is presented indefinitely.
        c.io.fdi_lp_state_req.poke(FDIStateReq.linkReset)
        b.step(2)
        c.io.sb_snd.valid.expect(true.B)
        c.io.sb_snd.bits.expect(packet(ReqLinkReset).U)
        b.step(4)
        c.io.sb_snd.valid.expect(true.B)
        c.io.sb_snd.bits.expect(packet(ReqLinkReset).U)

        // Once accepted, the exchange can complete.
        b.expectSb(d, ReqLinkReset)
        b.rcv(d, packet(RspLinkReset))
        b.waitForState(d, FDIState.linkReset)
      }
    }

    it("Prioritised a disable request over a link reset") {
      simulate(dut) { c =>
        val (b, d) = single(c)
        b.bringUpToActive(d)

        // Both flows pending before the stall completes: the disabled
        // response must go first, and the link reset is still answered.
        d.followStall = false
        b.rcv(d, packet(ReqLinkReset))
        b.rcv(d, packet(ReqDisable))
        b.waitUntil("the FDI stall request")(
          c.io.linkmgmt_stallreq.peek().litToBoolean
        )
        d.followStall = true
        b.waitUntil("a response")(c.io.sb_snd.valid.peek().litToBoolean)
        assert(
          b.offered(d, RspDisable),
          s"offered ${nameOf(c.io.sb_snd.bits.peek().litValue)} first"
        )
        b.expectSb(d, RspDisable)
        b.expectSb(d, RspLinkReset)
      }
    }
  }

  // ==========================================================================
  // Back-to-back pair
  // ==========================================================================
  describe("AdapterLSM pair") {
    def bench(c: AdapterLSMPairHarness): Bench =
      new Bench(
        c.clock,
        Seq(new Die(c.io.a, "die A"), new Die(c.io.b, "die B"))
      )

    def bringUpPair(b: Bench): Unit = {
      b.dies.foreach(b.init)
      b.step(2)

      // Both physical layers come up; the adapters exchange capabilities on
      // their own and reach FDI_BRINGUP, signalled by inband presence.
      for (d <- b.dies) d.io.rdi_pl_inband_pres.poke(true.B)
      b.waitUntil("both RDI Active requests")(
        b.dies.forall(b.rdiReq(_) == RDIStateReq.active.litValue)
      )
      for (d <- b.dies) d.io.rdi_pl_state_sts.poke(RDIState.active)
      b.waitUntil("FDI bring-up on both dies")(
        b.dies.forall(_.io.fdi_pl_inband_pres.peek().litToBoolean)
      )

      // Only now do the protocol layers request Active.
      for (d <- b.dies) d.io.fdi_lp_state_req.poke(FDIStateReq.active)
      b.waitUntil("both dies Active")(
        b.dies.forall(b.state(_) == FDIState.active.litValue)
      )
      b.step(2)
    }

    it("Completed a mutual bring-up to active over the sideband link") {
      simulate(pair) { c =>
        val b = bench(c)
        bringUpPair(b)
        for (d <- b.dies) {
          d.io.fdi_pl_inband_pres.expect(true.B)
          d.io.fdi_pl_rx_active_req.expect(true.B)
          d.io.rdi_lp_state_req.expect(RDIStateReq.active)
          d.io.param_exch_success.expect(true.B)
          d.io.timeout.valid.expect(false.B)
        }
      }
    }

    it("Propagated a link reset from one die to the other") {
      simulate(pair) { c =>
        val b = bench(c)
        bringUpPair(b)
        val Seq(a, z) = b.dies

        // Only die A's protocol layer requests the reset; die B has to follow
        // through the sideband request it receives.
        a.io.fdi_lp_state_req.poke(FDIStateReq.linkReset)
        b.waitForState(a, FDIState.linkReset)
        a.io.rdi_lp_state_req.expect(RDIStateReq.linkReset)
        z.io.fdi_pl_state_sts.expect(FDIState.active)

        // Die A's RDI request reaches die B through the PHYs as an RDI stall.
        z.io.fdi_lp_state_req.poke(FDIStateReq.nop)
        z.io.rdi_pl_stallreq.poke(true.B)
        b.waitForState(z, FDIState.linkReset)
      }
    }
  }
}

package edu.berkeley.cs.uciedigital.protocol

import chisel3._
import chisel3.simulator.scalatest.ChiselSim
import edu.berkeley.cs.uciedigital.common.{LinkWidth, SpeedMode}
import edu.berkeley.cs.uciedigital.fdi._
import edu.berkeley.cs.uciedigital.protocollayer._
import org.scalatest.funspec.AnyFunSpec

import scala.collection.mutable
import scala.util.Random

/** The Protocol Layer against a testbench Adapter that keeps the FDI rules.
  *
  * The layer has no TX or RX buffer. The chip's Decoupled holds a beat until
  * pl_trdy takes it, and FDI receive has no backpressure, so a received beat
  * goes to the chip in the cycle it arrives. A stall lets the beat already on
  * the wire finish, and acknowledges only once nothing is presented.
  */
class ProtocolLayerTest extends AnyFunSpec with ChiselSim {
  private val seed = 0x5eedL

  // Each handshake answers within a few cycles. This bounds the wait, so a
  // missing answer fails rather than hangs.
  private val handshakeCycles = 8

  private def initDut(dut: ProtocolLayer): Unit = {
    dut.io.ctrl.requestActive.poke(false.B)
    dut.io.ctrl.requestRetrain.poke(false.B)
    dut.io.ctrl.requestLinkReset.poke(false.B)
    dut.io.ctrl.requestDisable.poke(false.B)
    dut.io.ctrl.requestLinkError.poke(false.B)
    dut.io.ctrl.corrProtoReport.poke(true.B)
    dut.io.ctrl.nonFatalProtoReport.poke(true.B)
    dut.io.ctrl.fatalProtoReport.poke(true.B)

    dut.io.clkRst.txDivRst.poke(false.B)
    dut.io.clkRst.rxDivRst.poke(false.B)

    dut.io.fdi.plTrdy.poke(false.B)
    dut.io.fdi.plValid.poke(false.B)
    dut.io.fdi.plData.poke(0.U)
    dut.io.fdi.plStream.poke(StreamId.stack0Streaming)
    dut.io.fdi.plStateSts.poke(FDIState.reset)
    dut.io.fdi.plInbandPres.poke(false.B)
    dut.io.fdi.plRxActiveReq.poke(false.B)
    dut.io.fdi.plError.poke(false.B)
    dut.io.fdi.plCError.poke(false.B)
    dut.io.fdi.plNfError.poke(false.B)
    dut.io.fdi.plTrainError.poke(false.B)
    dut.io.fdi.plPhyInRecenter.poke(false.B)
    dut.io.fdi.plPhyInL1.poke(false.B)
    dut.io.fdi.plPhyInL2.poke(false.B)
    dut.io.fdi.plProtocol.poke(FDIProtocol.streamingNoManagementTransport)
    dut.io.fdi.plProtocolFlitFmt.poke(FDIFlitFormat.rawFormat)
    dut.io.fdi.plProtocolVld.poke(false.B)
    dut.io.fdi.plStallReq.poke(false.B)
    dut.io.fdi.plSpeedmode.poke(SpeedMode.speed16)
    dut.io.fdi.plMaxSpeedmode.poke(false.B)
    dut.io.fdi.plLnkCfg.poke(LinkWidth.x16)
    dut.io.fdi.plClkReq.poke(false.B)
    dut.io.fdi.plWakeAck.poke(false.B)
    dut.io.fdi.plCfg.poke(0.U)
    dut.io.fdi.plCfgVld.poke(false.B)
    dut.io.fdi.plCfgCrd.poke(false.B)

    dut.io.mainbandTx.valid.poke(false.B)
    dut.io.mainbandTx.bits.data.poke(0.U)
  }

  /** Step until `done` holds, then fail naming what never happened. */
  private def waitFor(dut: ProtocolLayer, what: String)(
      done: => Boolean
  ): Unit = {
    var cycles = 0
    while (!done && cycles < handshakeCycles) {
      dut.clock.step()
      cycles += 1
    }
    assert(done, s"$what within $handshakeCycles cycles")
  }

  /** The Adapter's clock request. The acknowledge may not come in the cycle of
    * the request.
    */
  private def clockHandshake(dut: ProtocolLayer): Unit = {
    dut.io.fdi.plClkReq.poke(true.B)
    dut.io.fdi.lpClkAck.expect(false.B, "lp_clk_ack with pl_clk_req")
    dut.clock.step()
    waitFor(dut, "lp_clk_ack")(dut.io.fdi.lpClkAck.peekBoolean())
  }

  /** Step in Reset until lp_state_req shows `target`. sec 10.3.3.1 rule 1: the
    * pin changes to a request only from NOP, so on the way it may show only NOP
    * or the request it started with.
    */
  private def awaitRequest(
      dut: ProtocolLayer,
      target: FDIStateReq.Type
  ): Unit = {
    val nop = FDIStateReq.nop.litValue
    var prev = dut.io.fdi.lpStateReq.peek().litValue
    val allowed = Set(prev, nop, target.litValue)
    waitFor(dut, s"lp_state_req $target") {
      val now = dut.io.fdi.lpStateReq.peek().litValue
      assert(allowed(now), s"lp_state_req showed $now on the way to $target")
      assert(
        now == prev || now == nop || prev == nop,
        s"lp_state_req went from $prev to $now in Reset with no NOP between"
      )
      prev = now
      now == target.litValue
    }
  }

  private def waitForRxActive(dut: ProtocolLayer): Unit =
    waitFor(dut, "lp_rx_active_sts")(dut.io.fdi.lpRxActiveSts.peekBoolean())

  private def negotiateStreamingRaw(dut: ProtocolLayer): Unit = {
    dut.io.fdi.plProtocol.poke(FDIProtocol.streamingNoManagementTransport)
    dut.io.fdi.plProtocolFlitFmt.poke(FDIFlitFormat.rawFormat)
    dut.io.fdi.plInbandPres.poke(true.B)
    dut.io.fdi.plProtocolVld.poke(true.B)
    dut.clock.step()

    dut.io.status.negotiatedProtocolValid.expect(true.B)
    dut.io.status.negotiatedProtocol
      .expect(FDIProtocol.streamingNoManagementTransport)
    dut.io.status.negotiatedFlitFormat.expect(FDIFlitFormat.rawFormat)
    // In Reset, pl_inband_pres is the trigger to request Active
    awaitRequest(dut, FDIStateReq.active)
  }

  /** The FDI bring-up an Adapter runs: clock and wake handshakes, protocol
    * negotiation, Active, and optionally the receiver.
    */
  private def enterStreamingRawActive(
      dut: ProtocolLayer,
      requestRxActive: Boolean = true,
      plTrdy: Boolean = true
  ): Unit = {
    dut.clock.step()

    dut.io.fdi.lpWakeReq.expect(true.B)
    dut.io.fdi.lpClkAck.expect(false.B)
    clockHandshake(dut)

    dut.io.fdi.plWakeAck.poke(true.B)
    dut.io.fdi.plTrdy.poke(plTrdy.B)
    negotiateStreamingRaw(dut)

    dut.io.fdi.plStateSts.poke(FDIState.active)
    dut.io.fdi.plRxActiveReq.poke(requestRxActive.B)
    // sec 10.2.7 rule 2: a clock between the request and the status
    dut.io.fdi.lpRxActiveSts.expect(false.B)
    dut.clock.step()

    if (requestRxActive) {
      waitForRxActive(dut)
    } else {
      dut.io.fdi.lpRxActiveSts.expect(false.B)
    }
    // The layer holds Active while the status says Active
    dut.io.fdi.lpStateReq.expect(FDIStateReq.active)
  }

  private def pokeChipTx(
      dut: ProtocolLayer,
      data: BigInt,
      valid: Boolean
  ): Unit = {
    dut.io.mainbandTx.valid.poke(valid.B)
    dut.io.mainbandTx.bits.data
      .poke(data.U(dut.io.mainbandTx.bits.data.getWidth.W))
  }

  private def pokeFdiRx(
      dut: ProtocolLayer,
      data: BigInt,
      valid: Boolean,
      error: Boolean = false
  ): Unit = {
    dut.io.fdi.plValid.poke(valid.B)
    dut.io.fdi.plError.poke(error.B)
    dut.io.fdi.plData.poke(data.U(dut.io.fdi.plData.getWidth.W))
  }

  private def expectTxBeat(dut: ProtocolLayer, data: BigInt): Unit = {
    dut.io.fdi.lpValid.expect(true.B)
    dut.io.fdi.lpIrdy.expect(true.B)
    dut.io.fdi.lpData.expect(data.U(dut.io.fdi.lpData.getWidth.W))
  }

  describe("ProtocolLayer bringup behavior") {
    // The layer latches whatever the Adapter advertises in Reset, and keeps it
    // until Reset with presence low
    it("latches the advertised protocol and clears it with presence") {
      simulate(new ProtocolLayer()) { dut =>
        initDut(dut)
        dut.clock.step()

        dut.io.status.negotiatedProtocolValid.expect(false.B)
        dut.io.fdi.lpWakeReq.expect(true.B)
        dut.io.fdi.lpClkAck.expect(false.B)
        dut.io.fdi.lpStateReq.expect(FDIStateReq.nop)

        clockHandshake(dut)

        dut.io.fdi.plInbandPres.poke(true.B)
        dut.io.fdi.plProtocolVld.poke(true.B)
        dut.io.fdi.plProtocol.poke(FDIProtocol.pcieNoManagementTransport)
        dut.io.fdi.plProtocolFlitFmt.poke(FDIFlitFormat.rawFormat)
        dut.clock.step()

        dut.io.status.negotiatedProtocolValid.expect(true.B)
        dut.io.status.negotiatedProtocol
          .expect(FDIProtocol.pcieNoManagementTransport)
        dut.io.status.negotiatedFlitFormat.expect(FDIFlitFormat.rawFormat)
        dut.io.fdi.lpStateReq.expect(FDIStateReq.active)
        dut.io.fdi.lpWakeReq.expect(true.B)

        dut.io.fdi.plInbandPres.poke(false.B)
        dut.io.fdi.plProtocolVld.poke(false.B)
        dut.clock.step()
        dut.io.status.negotiatedProtocolValid.expect(false.B)
        dut.io.fdi.lpStateReq.expect(FDIStateReq.nop)

        dut.io.fdi.plWakeAck.poke(true.B)
        negotiateStreamingRaw(dut)
        dut.io.fdi.lpWakeReq.expect(true.B)
      }
    }
  }

  describe("ProtocolLayer runtime behavior") {
    it("forwards TX only in ACTIVE and respects backpressure and stall") {
      simulate(new ProtocolLayer()) { dut =>
        initDut(dut)
        dut.clock.step()

        // Outside Active the beat is neither presented nor taken
        pokeChipTx(dut, BigInt("11", 16), valid = true)
        dut.io.mainbandTx.ready.expect(false.B)
        dut.io.fdi.lpValid.expect(false.B)
        dut.clock.step()
        dut.io.mainbandTx.ready.expect(false.B)
        dut.io.fdi.lpValid.expect(false.B)
        pokeChipTx(dut, 0, valid = false)

        enterStreamingRawActive(dut, requestRxActive = false, plTrdy = false)

        // pl_trdy low holds the beat on the wire, and the chip keeps it
        val txData = BigInt("deadbeef", 16)
        pokeChipTx(dut, txData, valid = true)
        for (_ <- 0 until 3) {
          expectTxBeat(dut, txData)
          dut.io.mainbandTx.ready.expect(false.B)
          dut.clock.step()
        }

        // pl_trdy takes it in the same cycle
        dut.io.fdi.plTrdy.poke(true.B)
        expectTxBeat(dut, txData)
        dut.io.mainbandTx.ready.expect(true.B)
        dut.clock.step()
        pokeChipTx(dut, 0, valid = false)
        dut.io.fdi.lpValid.expect(false.B)

        // A stall arrives with a beat on the wire. sec 10.3.2 lets that beat
        // finish, and the ack waits for it.
        val stalledBeat = BigInt("aa", 16)
        dut.io.fdi.plTrdy.poke(false.B)
        pokeChipTx(dut, stalledBeat, valid = true)
        expectTxBeat(dut, stalledBeat)
        dut.clock.step()

        dut.io.fdi.plStallReq.poke(true.B)
        dut.io.fdi.lpStallAck.expect(false.B)
        for (_ <- 0 until 3) {
          dut.clock.step()
          expectTxBeat(dut, stalledBeat)
          dut.io.fdi.lpStallAck.expect(false.B)
          dut.io.mainbandTx.ready.expect(false.B)
        }
        dut.io.fdi.plTrdy.poke(true.B)
        dut.io.mainbandTx.ready.expect(true.B)
        dut.clock.step()

        // The chip offers the next beat at once. The stall keeps it off the
        // wire, and nothing is lost.
        val heldBeat = BigInt("bb", 16)
        pokeChipTx(dut, heldBeat, valid = true)
        dut.io.fdi.lpValid.expect(false.B)
        dut.io.mainbandTx.ready.expect(false.B)
        waitFor(dut, "lp_stallack")(dut.io.fdi.lpStallAck.peekBoolean())
        dut.io.status.stalled.expect(true.B)
        for (_ <- 0 until 3) {
          dut.io.fdi.lpStallAck.expect(true.B)
          dut.io.fdi.lpValid.expect(false.B)
          dut.io.fdi.lpIrdy.expect(false.B)
          dut.io.mainbandTx.ready.expect(false.B)
          dut.clock.step()
        }

        // The ack falls after the request, and the held beat goes out
        dut.io.fdi.plTrdy.poke(false.B)
        dut.io.fdi.plStallReq.poke(false.B)
        waitFor(dut, "lp_stallack low")(!dut.io.fdi.lpStallAck.peekBoolean())
        dut.io.status.stalled.expect(false.B)
        waitFor(dut, "the held beat")(dut.io.fdi.lpValid.peekBoolean())
        expectTxBeat(dut, heldBeat)
        dut.io.fdi.plTrdy.poke(true.B)
        dut.io.mainbandTx.ready.expect(true.B)
        dut.clock.step()
        pokeChipTx(dut, 0, valid = false)
        dut.io.fdi.lpValid.expect(false.B)
      }
    }

    it("delivers RX beats with rx-active up and closes on a teardown") {
      simulate(new ProtocolLayer()) { dut =>
        initDut(dut)
        enterStreamingRawActive(dut, requestRxActive = false, plTrdy = true)

        dut.io.mainbandRx.valid.expect(false.B)

        dut.io.fdi.plRxActiveReq.poke(true.B)
        dut.io.fdi.lpRxActiveSts.expect(false.B)
        dut.clock.step()
        dut.io.fdi.lpRxActiveSts.expect(false.B)
        dut.io.mainbandRx.valid.expect(false.B)
        waitForRxActive(dut)

        // FDI has no receive backpressure, so a beat reaches the chip in the
        // cycle it arrives, and back-to-back beats each get their cycle
        val rxWidth = dut.io.mainbandRx.bits.data.getWidth
        for (
          data <- Seq(BigInt("1234", 16), BigInt("1", 16), BigInt("2", 16))
        ) {
          pokeFdiRx(dut, data, valid = true)
          dut.io.mainbandRx.valid.expect(true.B)
          dut.io.mainbandRx.bits.data.expect(data.U(rxWidth.W))
          dut.io.status.errUncorrectable.expect(false.B)
          dut.clock.step()
        }
        pokeFdiRx(dut, 0, valid = false)
        dut.io.mainbandRx.valid.expect(false.B)

        // A beat with pl_error is dropped and logged
        pokeFdiRx(dut, BigInt("bad", 16), valid = true, error = true)
        dut.io.mainbandRx.valid.expect(false.B)
        dut.io.status.errUncorrectable.expect(true.B)
        dut.io.status.errCorrectable.expect(true.B)
        dut.clock.step()
        pokeFdiRx(dut, 0, valid = false)
        dut.io.status.errUncorrectable.expect(false.B)

        // LinkError may come with the receiver still active. A teardown closes
        // the receive path, so a beat still in flight is not delivered.
        dut.io.fdi.plStateSts.poke(FDIState.linkError)
        dut.clock.step()
        pokeFdiRx(dut, BigInt("dead", 16), valid = true)
        dut.io.mainbandRx.valid.expect(false.B)
        dut.clock.step()
        pokeFdiRx(dut, 0, valid = false)
        dut.io.fdi.plRxActiveReq.poke(false.B)
        waitFor(dut, "lp_rx_active_sts low")(
          !dut.io.fdi.lpRxActiveSts.peekBoolean()
        )
        dut.io.mainbandRx.valid.expect(false.B)
      }
    }

    it("maps control requests to the expected FDI state requests") {
      simulate(new ProtocolLayer()) { dut =>
        initDut(dut)
        dut.clock.step()

        // Table 10-4 considers Retrain only in Active, so Reset masks it
        dut.io.ctrl.requestRetrain.poke(true.B)
        dut.clock.step()
        dut.io.fdi.lpStateReq.expect(FDIStateReq.nop)

        dut.io.ctrl.requestLinkReset.poke(true.B)
        awaitRequest(dut, FDIStateReq.linkReset)
        dut.io.ctrl.requestLinkReset.poke(false.B)
        awaitRequest(dut, FDIStateReq.nop)

        dut.io.ctrl.requestDisable.poke(true.B)
        awaitRequest(dut, FDIStateReq.disabled)
        dut.io.ctrl.requestDisable.poke(false.B)
        dut.io.ctrl.requestRetrain.poke(false.B)
        awaitRequest(dut, FDIStateReq.nop)

        dut.io.fdi.plClkReq.poke(true.B)
        dut.io.fdi.plWakeAck.poke(true.B)
        dut.clock.step()
        dut.io.fdi.lpStateReq.expect(FDIStateReq.nop)
        negotiateStreamingRaw(dut)

        dut.io.fdi.plStateSts.poke(FDIState.active)
        dut.clock.step()
        dut.io.fdi.lpStateReq.expect(FDIStateReq.active)

        // In Active the requests change directly, by priority
        dut.io.ctrl.requestRetrain.poke(true.B)
        dut.clock.step()
        dut.io.fdi.lpStateReq.expect(FDIStateReq.retrain)

        dut.io.ctrl.requestLinkReset.poke(true.B)
        dut.clock.step()
        dut.io.fdi.lpStateReq.expect(FDIStateReq.linkReset)

        dut.io.ctrl.requestDisable.poke(true.B)
        dut.clock.step()
        dut.io.fdi.lpStateReq.expect(FDIStateReq.disabled)

        // Active holds again once every request is withdrawn
        dut.io.ctrl.requestDisable.poke(false.B)
        dut.io.ctrl.requestLinkReset.poke(false.B)
        dut.io.ctrl.requestRetrain.poke(false.B)
        dut.clock.step()
        dut.io.fdi.lpStateReq.expect(FDIStateReq.active)
      }
    }

    // sec 10.3.3.1 rule 1, which ProtocolStateRequestSM asserts: in Reset,
    // lp_state_req changes to a request only from NOP. Software asking for
    // Disable while LinkReset is on the pin must get a NOP in between.
    it("puts a NOP between two requests in Reset") {
      simulate(new ProtocolLayer()) { dut =>
        initDut(dut)
        dut.clock.step()

        dut.io.ctrl.requestLinkReset.poke(true.B)
        awaitRequest(dut, FDIStateReq.linkReset)
        dut.io.ctrl.requestDisable.poke(true.B)
        awaitRequest(dut, FDIStateReq.disabled)
      }
    }

    it(
      s"runs a seeded constrained-random protocol layer test (seed = 0x${seed.toHexString})"
    ) {
      simulate(new ProtocolLayer()) { dut =>
        val rand = new Random(seed)
        val txWidth = dut.io.mainbandTx.bits.data.getWidth
        val rxWidth = dut.io.fdi.plData.getWidth

        initDut(dut)
        enterStreamingRawActive(dut, requestRxActive = true, plTrdy = true)

        // The chip's beats in order, and the beats FDI took in order
        val offered = mutable.ArrayBuffer[BigInt]()
        val crossed = mutable.ArrayBuffer[BigInt]()
        var txBeat: Option[BigInt] = None

        // The Adapter's stall and clock requests, each a full handshake
        var stallReq = false
        var stallHeld = 0
        var stallWait = 0
        var stalls = 0
        var clkReq = true
        var clkHeld = 0

        val cycles = 400
        for (cycle <- 0 until cycles) {
          val plTrdy = rand.nextBoolean()

          if (txBeat.isEmpty && rand.nextBoolean()) {
            val b = BigInt(txWidth, rand)
            txBeat = Some(b)
            offered += b
          }

          // sec 10.3.2: the request holds until the ack, and a new request
          // waits for the ack to fall
          val stallAck = dut.io.fdi.lpStallAck.peekBoolean()
          if (!stallReq && !stallAck && rand.nextInt(16) == 0) {
            stallReq = true
            stallHeld = 0
            stallWait = 0
            stalls += 1
          } else if (stallReq && stallAck) {
            stallHeld += 1
            if (stallHeld > rand.nextInt(6)) stallReq = false
          } else if (stallReq) {
            stallWait += 1
            assert(stallWait < 64, s"no lp_stallack in 64 cycles at $cycle")
          }

          val clkAck = dut.io.fdi.lpClkAck.peekBoolean()
          if (clkReq && clkAck) {
            clkHeld += 1
            if (clkHeld > rand.nextInt(20)) clkReq = false
          } else if (!clkReq && !clkAck && rand.nextInt(8) == 0) {
            clkReq = true
            clkHeld = 0
          }

          val sendRx = rand.nextInt(3) == 0
          val rxError = sendRx && rand.nextInt(8) == 0
          val rxData = BigInt(rxWidth, rand)

          dut.io.fdi.plStallReq.poke(stallReq.B)
          dut.io.fdi.plTrdy.poke(plTrdy.B)
          dut.io.fdi.plClkReq.poke(clkReq.B)
          pokeChipTx(dut, txBeat.getOrElse(BigInt(0)), txBeat.nonEmpty)
          pokeFdiRx(dut, rxData, sendRx, rxError)

          dut.io.status.negotiatedProtocolValid.expect(true.B)
          dut.io.status.negotiatedProtocol
            .expect(FDIProtocol.streamingNoManagementTransport)
          dut.io.status.negotiatedFlitFormat.expect(FDIFlitFormat.rawFormat)
          dut.io.fdi.lpWakeReq.expect(true.B)
          dut.io.fdi.lpStateReq.expect(FDIStateReq.active)
          dut.io.fdi.lpRxActiveSts.expect(true.B)

          val lpValid = dut.io.fdi.lpValid.peekBoolean()
          if (dut.io.fdi.lpStallAck.peekBoolean()) {
            dut.io.status.stalled.expect(true.B)
            assert(!lpValid, s"a beat went out with lp_stallack at $cycle")
          }
          dut.io.fdi.lpIrdy.expect(lpValid.B)
          if (lpValid) {
            assert(txBeat.nonEmpty, s"lp_valid with no chip beat at $cycle")
            dut.io.fdi.lpData.expect(txBeat.get.U(txWidth.W))
          }
          dut.io.mainbandTx.ready.expect((lpValid && plTrdy).B)
          if (lpValid && plTrdy) {
            crossed += txBeat.get
            txBeat = None
          }

          dut.io.mainbandRx.valid.expect((sendRx && !rxError).B)
          if (sendRx && !rxError) {
            dut.io.mainbandRx.bits.data.expect(rxData.U(rxWidth.W))
          }

          dut.clock.step()
        }

        // Release the stall and drain the beat the chip still holds
        dut.io.fdi.plStallReq.poke(false.B)
        dut.io.fdi.plTrdy.poke(true.B)
        pokeFdiRx(dut, 0, valid = false)
        var drain = 0
        while (txBeat.nonEmpty && drain < 32) {
          pokeChipTx(dut, txBeat.get, valid = true)
          if (dut.io.mainbandTx.ready.peekBoolean()) {
            dut.io.fdi.lpData.expect(txBeat.get.U(txWidth.W))
            crossed += txBeat.get
            txBeat = None
          }
          dut.clock.step()
          drain += 1
        }
        pokeChipTx(dut, 0, valid = false)

        assert(txBeat.isEmpty, "Timed out draining the chip's TX beat")
        assert(
          crossed == offered,
          s"FDI took ${crossed.size} of ${offered.size} beats, or out of order"
        )
        assert(crossed.size > cycles / 8, "too few beats crossed to mean much")
        assert(stalls > 4, "too few stalls to mean much")
      }
    }
  }
}

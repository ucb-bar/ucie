/*
  Description:
    Unit tests for D2DMainbandModule, the adapter's Raw Format mainband path.
    Raw Format passes data through unchanged, so both directions are wires
    behind three controls from the adapter:
      - the transmit gate, which lets FDI beats out on RDI,
      - the transmit sink, which accepts FDI beats and drops them while RDI
        is down and an FDI stall is still open,
      - the receive teardown, which shuts pl_valid and pl_error.
    The stall handshakes that used to drain a one-beat buffer here now live in
    D2DAdapter, which shuts the gate; D2DAdapterTest covers them.
 */
package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.simulator.Exceptions.AssertionFailed
import chisel3.simulator.scalatest.ChiselSim
import edu.berkeley.cs.uciedigital.fdi.FdiParams
import edu.berkeley.cs.uciedigital.rdi.RdiParams
import org.scalatest.funspec.AnyFunSpec

/** The mainband in its separate-divided-clock build, with both divided clocks
  * tied to the control clock. The crossings then run with their real
  * synchroniser depth on one clock, so their latency is deterministic.
  */
class D2DMainbandOneClockHarness(fdiParams: FdiParams, rdiParams: RdiParams)
    extends Module {
  val m = Module(
    new D2DMainbandModule(fdiParams, rdiParams, separateDivClocks = true)
  )
  val io = IO(new Bundle {
    val state = new D2DMainbandStateIO
    val rdi = chiselTypeOf(m.io.rdi)
    val fdi = chiselTypeOf(m.io.fdi)
  })
  m.io.clkRst.txDivClk := clock
  m.io.clkRst.txDivRst := reset.asBool
  m.io.clkRst.rxDivClk := clock
  m.io.clkRst.rxDivRst := reset.asBool
  m.io.state <> io.state
  m.io.rdi <> io.rdi
  m.io.fdi <> io.fdi
}

class D2DMainbandModuleTest extends AnyFunSpec with ChiselSim {
  private val fdiParams = FdiParams(nBytes = 64, ncWidth = 32)
  private val rdiParams = RdiParams(nBytes = 64, ncWidth = 32)

  private def dut = new D2DMainbandModule(fdiParams, rdiParams)

  /** Idle inputs: every gate shut, nothing offered, and the receiver allowed so
    * that the rx_active check stays quiet.
    */
  private def init(state: D2DMainbandStateIO, c: D2DMainbandModule): Unit = {
    state.txGate.poke(false.B)
    state.txSink.poke(false.B)
    state.rxTeardown.poke(false.B)
    state.rxAllowed.poke(true.B)
    c.io.fdi.lpIrdy.poke(false.B)
    c.io.fdi.lpValid.poke(false.B)
    c.io.fdi.lpData.poke(0.U)
    c.io.rdi.plTrdy.poke(false.B)
    c.io.rdi.plValid.poke(false.B)
    c.io.rdi.plData.poke(0.U)
    c.io.rdi.plError.poke(false.B)
  }
  private def init(c: D2DMainbandModule): Unit = init(c.io.state, c)

  private def driveFdiBeat(c: D2DMainbandModule, data: BigInt): Unit = {
    c.io.fdi.lpData.poke(data.U)
    c.io.fdi.lpValid.poke(true.B)
    c.io.fdi.lpIrdy.poke(true.B)
  }

  private def stopFdi(c: D2DMainbandModule): Unit = {
    c.io.fdi.lpValid.poke(false.B)
    c.io.fdi.lpIrdy.poke(false.B)
  }

  describe("D2DMainbandModule TX path") {
    it("Passed a protocol beat to RDI unchanged once the gate opened") {
      simulate(dut) { c =>
        init(c)
        c.clock.step()

        // Gate shut: a beat offered on FDI neither reaches RDI nor is accepted,
        // even though the physical layer is ready.
        val beat = BigInt("a5a5a5a5", 16)
        driveFdiBeat(c, beat)
        c.io.rdi.plTrdy.poke(true.B)
        c.io.rdi.lpValid.expect(false.B)
        c.io.rdi.lpIrdy.expect(false.B)
        c.io.fdi.plTrdy.expect(false.B)
        c.io.state.txGateCmd.expect(false.B)
        c.io.state.txGateSettled.expect(true.B)

        // The gate is a flop, so it opens on the next edge.
        c.io.state.txGate.poke(true.B)
        c.io.rdi.lpValid.expect(false.B)
        c.clock.step()
        c.io.state.txGateCmd.expect(true.B)
        c.io.state.txGateSettled.expect(true.B)

        // Open: the beat goes out in the same cycle, unmodified, and is
        // accepted on FDI exactly when RDI accepts it.
        c.io.rdi.lpValid.expect(true.B)
        c.io.rdi.lpIrdy.expect(true.B)
        c.io.rdi.lpData.expect(beat.U)
        c.io.fdi.plTrdy.expect(true.B)

        // RDI back-pressure reaches FDI in the same cycle: there is no buffer.
        c.io.rdi.plTrdy.poke(false.B)
        c.io.fdi.plTrdy.expect(false.B)
        c.io.rdi.lpValid.expect(true.B)
        c.clock.step()
        c.io.rdi.lpData.expect(beat.U) // still held by the protocol layer
        c.io.rdi.plTrdy.poke(true.B)
        c.io.fdi.plTrdy.expect(true.B)
        c.clock.step()
        stopFdi(c)
        c.io.rdi.lpValid.expect(false.B)
        c.io.rdi.lpIrdy.expect(false.B)
      }
    }

    it("Carried back-to-back beats with no added latency") {
      simulate(dut) { c =>
        init(c)
        c.io.state.txGate.poke(true.B)
        c.clock.step()

        // One beat per cycle, with RDI ready on alternate cycles. Every
        // cycle the RDI side shows the FDI side's beat and ready.
        for (i <- 0 until 8) {
          val ready = i % 2 == 0
          driveFdiBeat(c, BigInt(0x11 * (i + 1)))
          c.io.rdi.plTrdy.poke(ready.B)
          c.io.rdi.lpValid.expect(true.B)
          c.io.rdi.lpData.expect((0x11 * (i + 1)).U)
          c.io.fdi.plTrdy.expect(ready.B)
          c.clock.step()
        }

        // lp_irdy alone is no beat: valid and irdy share the gate.
        c.io.fdi.lpValid.poke(false.B)
        c.io.rdi.lpValid.expect(false.B)
        c.io.rdi.lpIrdy.expect(true.B)
      }
    }

    it("Shut the transmit path on the next edge and reported it shut") {
      simulate(dut) { c =>
        init(c)
        c.io.state.txGate.poke(true.B)
        c.io.rdi.plTrdy.poke(true.B)
        c.clock.step()
        driveFdiBeat(c, 0x33)
        c.io.rdi.lpValid.expect(true.B)

        // The adapter closes the gate for a stall. The path stays open for
        // the rest of this cycle, so the beat in this cycle still completes.
        c.io.state.txGate.poke(false.B)
        c.io.rdi.lpValid.expect(true.B)
        c.io.fdi.plTrdy.expect(true.B)
        c.clock.step()

        // Shut: the protocol layer keeps offering, but nothing leaves and
        // nothing is accepted. cmd low and settled is what the adapter reads
        // as the gate shut, before it acks an RDI stall.
        for (_ <- 0 until 4) {
          c.io.rdi.lpValid.expect(false.B)
          c.io.rdi.lpIrdy.expect(false.B)
          c.io.fdi.plTrdy.expect(false.B)
          c.io.state.txGateCmd.expect(false.B)
          c.io.state.txGateSettled.expect(true.B)
          c.clock.step()
        }

        // Reopening restores the path on the next edge.
        c.io.state.txGate.poke(true.B)
        c.clock.step()
        c.io.rdi.lpValid.expect(true.B)
        c.io.fdi.plTrdy.expect(true.B)
      }
    }

    it("Accepted beats into the sink without sending them on RDI") {
      simulate(dut) { c =>
        init(c)
        c.clock.step()

        // RDI is down while an FDI stall is open. The sink accepts every beat
        // so the protocol layer can reach its stall, and RDI sees none.
        c.io.state.txSink.poke(true.B)
        driveFdiBeat(c, 0x44)
        c.io.fdi.plTrdy.expect(false.B)
        c.clock.step()
        c.io.state.txSinkCmd.expect(true.B)
        c.io.state.txSinkSettled.expect(true.B)
        for (_ <- 0 until 3) {
          c.io.fdi.plTrdy.expect(true.B)
          c.io.rdi.lpValid.expect(false.B)
          c.io.rdi.lpIrdy.expect(false.B)
          c.clock.step()
        }

        // Closing the sink stops the acceptance on the next edge.
        c.io.state.txSink.poke(false.B)
        c.clock.step()
        c.io.state.txSinkCmd.expect(false.B)
        c.io.fdi.plTrdy.expect(false.B)
      }
    }
  }

  describe("D2DMainbandModule with separate divided clocks") {
    it("Opened the gate after the crossing and settled after its echo") {
      simulate(new D2DMainbandOneClockHarness(fdiParams, rdiParams)) { h =>
        h.io.state.txGate.poke(false.B)
        h.io.state.txSink.poke(false.B)
        h.io.state.rxTeardown.poke(false.B)
        h.io.state.rxAllowed.poke(true.B)
        h.io.rdi.plTrdy.poke(true.B)
        h.io.rdi.plValid.poke(false.B)
        h.io.rdi.plData.poke(0.U)
        h.io.rdi.plError.poke(false.B)
        h.io.fdi.lpData.poke(0x55.U)
        h.io.fdi.lpValid.poke(true.B)
        h.io.fdi.lpIrdy.poke(true.B)
        h.clock.step()
        h.io.state.txGateSettled.expect(true.B)

        // The command flop takes the level on the next edge, and the
        // crossing then has one change in flight.
        h.io.state.txGate.poke(true.B)
        h.clock.step()
        h.io.state.txGateCmd.expect(true.B)
        h.io.state.txGateSettled.expect(false.B)

        // A withdrawal while unsettled is held back: cmd keeps the value in
        // flight until the destination echoes it.
        h.io.state.txGate.poke(false.B)

        // Three destination flops: the gate opens on the third edge.
        h.io.rdi.lpValid.expect(false.B)
        h.clock.step(2)
        h.io.rdi.lpValid.expect(false.B)
        h.io.fdi.plTrdy.expect(false.B)
        h.clock.step()
        h.io.rdi.lpValid.expect(true.B)
        h.io.fdi.plTrdy.expect(true.B)
        h.io.state.txGateCmd.expect(true.B)
        h.io.state.txGateSettled.expect(false.B)

        // Three echo flops back: settled, and only then does the held
        // withdrawal reach cmd.
        h.clock.step(2)
        h.io.state.txGateSettled.expect(false.B)
        h.io.state.txGateCmd.expect(true.B)
        h.clock.step()
        h.io.state.txGateSettled.expect(true.B)
        h.clock.step()
        h.io.state.txGateCmd.expect(false.B)
        h.io.state.txGateSettled.expect(false.B)
        h.io.rdi.lpValid.expect(true.B) // the close is now in flight
        h.clock.step(3)
        h.io.rdi.lpValid.expect(false.B)
        h.io.fdi.plTrdy.expect(false.B)
      }
    }
  }

  describe("D2DMainbandModule RX path") {
    it("Passed a physical beat to the protocol layer in the same cycle") {
      simulate(dut) { c =>
        init(c)
        c.clock.step()
        c.io.fdi.plValid.expect(false.B)

        c.io.rdi.plData.poke(BigInt("dead", 16).U)
        c.io.rdi.plValid.poke(true.B)
        c.io.fdi.plValid.expect(true.B)
        c.io.fdi.plData.expect(BigInt("dead", 16).U)
        c.clock.step()

        // pl_valid is a per-beat qualifier, so it drops with RDI's.
        c.io.rdi.plValid.poke(false.B)
        c.io.fdi.plValid.expect(false.B)

        // pl_error comes in the cycle of its data, through the same gate.
        c.io.rdi.plValid.poke(true.B)
        c.io.rdi.plError.poke(true.B)
        c.io.fdi.plError.expect(true.B)
        c.clock.step()
        c.io.rdi.plValid.poke(false.B)
        c.io.rdi.plError.poke(false.B)
        c.io.fdi.plError.expect(false.B)
      }
    }

    it("Shut the receive path from a teardown until it was released") {
      simulate(dut) { c =>
        init(c)
        c.clock.step()

        // Either state machine started a teardown: beats and errors still
        // arriving from the PHY are dropped.
        c.io.state.rxTeardown.poke(true.B)
        c.io.rdi.plData.poke(0x55.U)
        c.io.rdi.plValid.poke(true.B)
        c.io.rdi.plError.poke(true.B)
        for (_ <- 0 until 3) {
          c.io.fdi.plValid.expect(false.B)
          c.io.fdi.plError.expect(false.B)
          c.clock.step()
        }

        // Both state machines are back in Reset: the path opens again.
        c.io.state.rxTeardown.poke(false.B)
        c.io.fdi.plValid.expect(true.B)
        c.io.fdi.plError.expect(true.B)
        c.io.fdi.plData.expect(0x55.U)
      }
    }

    // The rx_active rule is kept by order, not by a gate: the remote sends
    // only after this side's Rsp.Active, which needs the receiver open. A
    // beat outside that window is a bug, and an assertion reports it.
    it("Tolerated beats in the three edges after the receiver closed") {
      simulate(dut) { c =>
        init(c)
        c.clock.step(4)

        // rxAllowed falls. The PHY synchroniser can still deliver for three
        // edges, so beats in those cycles are tolerated.
        c.io.state.rxAllowed.poke(false.B)
        c.io.rdi.plValid.poke(true.B)
        c.clock.step(3)
        c.io.rdi.plValid.poke(false.B)
        c.clock.step(4)
      }
    }

    it("Flagged a beat that arrived while the receiver was not allowed") {
      val e = intercept[AssertionFailed] {
        simulate(dut) { c =>
          init(c)
          c.clock.step(4)
          c.io.state.rxAllowed.poke(false.B)
          c.clock.step(4)

          // Past the window, a beat with the receiver closed is caught.
          c.io.rdi.plValid.poke(true.B)
          c.clock.step()
          c.io.rdi.plValid.poke(false.B)
          c.clock.step(2)
        }
      }
      assert(e.getMessage.contains("receiver closed"), e.getMessage)
    }
  }
}

/*
  Description:
    Unit tests for the D2D adapter's two stall handshakes.
      - StallRequester is the FDI side, the requester towards the protocol
        layer: the link manager asks for a stall, the requester drives
        pl_stallreq and waits for lp_stallack. RDIController uses the same
        module towards the adapter.
      - RdiStallResponder is the RDI side: logphy drives pl_stallreq, and the
        responder acknowledges with lp_stallack only once the mainband has
        drained.
    Each test walks a state machine through IDLE -> WAIT_ACK_ASSERT ->
    STALLED -> WAIT_ACK_DEASSERT -> IDLE and the early-exit paths.
 */
package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.simulator.scalatest.ChiselSim
import edu.berkeley.cs.uciedigital.common.StallRequester
import edu.berkeley.cs.uciedigital.rdi.RdiStallResponder
import org.scalatest.funspec.AnyFunSpec

class FDIStallHandlerTest extends AnyFunSpec with ChiselSim {
  // Long enough that no handshake test below reaches it
  private val timeoutCycles = 64

  /** Idle inputs. The adapter drives releaseStall as the inverse of its
    * request, so the release is high while no stall is wanted.
    */
  private def init(c: StallRequester): Unit = {
    c.io.ctrl.startStall.poke(false.B)
    c.io.ctrl.releaseStall.poke(true.B)
    c.io.ctrl.downstreamQuiesced.poke(false.B)
    c.io.ack.poke(false.B)
  }

  private def request(c: StallRequester, on: Boolean): Unit = {
    c.io.ctrl.startStall.poke(on.B)
    c.io.ctrl.releaseStall.poke((!on).B)
  }

  describe("FDI StallRequester") {
    it("Ran the full 4-phase handshake and returned to idle") {
      simulate(new StallRequester(timeoutCycles)) { c =>
        init(c)
        c.clock.step()
        c.io.req.expect(false.B)
        c.io.ctrl.inIdle.expect(true.B)
        c.io.ctrl.isStalled.expect(false.B)

        // IDLE -> WAIT_ACK_ASSERT: the link manager requests a stall.
        request(c, on = true)
        c.clock.step()
        c.io.req.expect(true.B)
        c.io.ctrl.awaitingAck.expect(true.B)
        c.io.ctrl.isStalled.expect(false.B) // no ack yet

        // The protocol layer acks. The adapter completes the stall in the same
        // cycle the ack is seen, from awaitingAck && ack.
        c.io.ack.poke(true.B)
        c.io.ctrl.awaitingAck.expect(true.B)
        c.clock.step()

        // WAIT_ACK_ASSERT -> STALLED: the request is still held, so the
        // protocol side stays stalled.
        c.io.req.expect(true.B)
        c.io.ctrl.isStalled.expect(true.B)
        c.io.ctrl.awaitingAck.expect(false.B)

        // STALLED -> WAIT_ACK_DEASSERT: the link manager drops the request.
        request(c, on = false)
        c.clock.step()
        c.io.req.expect(false.B)
        c.io.ctrl.isStalled.expect(false.B)
        c.io.ctrl.inIdle.expect(false.B)

        // WAIT_ACK_DEASSERT -> IDLE once the ack drops.
        c.io.ack.poke(false.B)
        c.clock.step()
        c.io.req.expect(false.B)
        c.io.ctrl.inIdle.expect(true.B)

        // Back in IDLE: a new request starts the handshake again.
        request(c, on = true)
        c.clock.step()
        c.io.req.expect(true.B)
        c.io.ctrl.timedOut.expect(false.B)
      }
    }

    it("Held in WAIT_ACK_DEASSERT while the protocol ack stayed asserted") {
      simulate(new StallRequester(timeoutCycles)) { c =>
        init(c)
        request(c, on = true)
        c.clock.step()
        c.io.ack.poke(true.B)
        c.clock.step() // WAIT_ACK_ASSERT -> STALLED
        c.io.ctrl.isStalled.expect(true.B)
        request(c, on = false)
        c.clock.step() // STALLED -> WAIT_ACK_DEASSERT

        // A stuck ack must keep the requester out of IDLE.
        for (_ <- 0 until 4) {
          c.io.req.expect(false.B)
          c.io.ctrl.inIdle.expect(false.B)
          c.clock.step()
        }
        // Releasing the ack completes the handshake.
        c.io.ack.poke(false.B)
        c.clock.step()
        c.io.ctrl.inIdle.expect(true.B)
        request(c, on = true)
        c.clock.step()
        c.io.req.expect(true.B) // proves IDLE was reached
      }
    }

    it("Stayed idle when the protocol ack was already asserted") {
      simulate(new StallRequester(timeoutCycles)) { c =>
        // Rule: a rising edge on pl_stallreq is only legal while lp_stallack
        // is low, so a request raised on top of a stale ack must be ignored.
        init(c)
        c.io.ack.poke(true.B)
        request(c, on = true)
        c.clock.step(3)
        c.io.req.expect(false.B)
        c.io.ctrl.inIdle.expect(true.B)
        c.io.ctrl.awaitingAck.expect(false.B)

        // Once the stale ack drops, the held request goes out.
        c.io.ack.poke(false.B)
        c.clock.step()
        c.io.req.expect(true.B)
      }
    }

    it("Opened no stall while the downstream was already quiesced") {
      simulate(new StallRequester(timeoutCycles)) { c =>
        // The adapter reports quiesced when neither the transmit gate nor
        // the sink is open. A stall then has no data to stop, and a request
        // would wait for an acceptance that cannot come.
        init(c)
        c.io.ctrl.downstreamQuiesced.poke(true.B)
        request(c, on = true)
        c.clock.step(3)
        c.io.req.expect(false.B)
        c.io.ctrl.inIdle.expect(true.B)

        c.io.ctrl.downstreamQuiesced.poke(false.B)
        c.clock.step()
        c.io.req.expect(true.B)
        c.io.ctrl.awaitingAck.expect(true.B)
      }
    }

    it("Kept the stall when the ack dropped before the release") {
      simulate(new StallRequester(timeoutCycles)) { c =>
        init(c)
        request(c, on = true)
        c.clock.step()
        c.io.ack.poke(true.B)
        c.clock.step() // STALLED
        c.io.ctrl.isStalled.expect(true.B)

        // The peer breaks the rules and drops its ack while pl_stallreq is
        // still high. pl_stallreq may fall only while the ack is high, so the
        // requester stays stalled even after the link manager releases.
        c.io.ack.poke(false.B)
        request(c, on = false)
        for (_ <- 0 until 4) {
          c.clock.step()
          c.io.req.expect(true.B)
          c.io.ctrl.isStalled.expect(true.B)
        }

        // With the ack back, the release proceeds.
        c.io.ack.poke(true.B)
        c.clock.step()
        c.io.req.expect(false.B)
        c.io.ctrl.isStalled.expect(false.B)
        c.io.ack.poke(false.B)
        c.clock.step()
        c.io.ctrl.inIdle.expect(true.B)
      }
    }

    it("Timed out only while the peer owed an edge, and kept the request") {
      val t = 8
      simulate(new StallRequester(t)) { c =>
        init(c)
        // The timer runs from the cycle the request is presented in IDLE.
        request(c, on = true)
        c.io.ctrl.timedOut.expect(false.B)
        c.clock.step(t - 2)
        c.io.ctrl.timedOut.expect(false.B)
        c.clock.step()
        c.io.ctrl.timedOut.expect(true.B)
        // The timeout is only reported: pl_stallreq may not fall before the
        // ack, so the request stays up.
        c.io.req.expect(true.B)
        c.io.ctrl.awaitingAck.expect(true.B)

        // In STALLED the requester waits for its own side, so no timer runs.
        c.io.ack.poke(true.B)
        c.clock.step()
        c.io.ctrl.isStalled.expect(true.B)
        for (_ <- 0 until 2 * t) {
          c.io.ctrl.timedOut.expect(false.B)
          c.clock.step()
        }

        // The ack stays up after the release: the peer owes the falling edge
        // and the timer runs again from zero.
        request(c, on = false)
        c.clock.step() // WAIT_ACK_DEASSERT
        c.io.ctrl.timedOut.expect(false.B)
        c.clock.step(t - 2)
        c.io.ctrl.timedOut.expect(false.B)
        c.clock.step()
        c.io.ctrl.timedOut.expect(true.B)
        c.io.req.expect(false.B)

        // The ack finally drops and the requester returns to IDLE.
        c.io.ack.poke(false.B)
        c.clock.step()
        c.io.ctrl.inIdle.expect(true.B)
        c.io.ctrl.timedOut.expect(false.B)
      }
    }
  }
}

class RDIStallHandlerTest extends AnyFunSpec with ChiselSim {
  describe("RdiStallResponder") {
    it("Drained the mainband before acknowledging the physical layer") {
      simulate(new RdiStallResponder()) { c =>
        c.io.plStallReq.poke(false.B)
        c.io.mainbandStallDone.poke(false.B)
        c.clock.step()
        c.io.lpStallAck.expect(false.B)

        // IDLE -> WAIT_ACK_ASSERT: logphy requests the stall. The adapter
        // shuts its transmit gate from the request, so the responder only
        // waits for the gate to report shut.
        c.io.plStallReq.poke(true.B)
        c.clock.step()
        c.io.lpStallAck.expect(false.B)

        // Mainband still open: no ack.
        c.clock.step(2)
        c.io.lpStallAck.expect(false.B)

        // WAIT_ACK_ASSERT -> STALLED once the gate is shut.
        c.io.mainbandStallDone.poke(true.B)
        c.clock.step()
        c.io.lpStallAck.expect(true.B)

        // STALLED -> WAIT_ACK_DEASSERT -> IDLE after the request drops.
        c.io.plStallReq.poke(false.B)
        c.clock.step()
        c.io.lpStallAck.expect(false.B)
        c.clock.step() // WAIT_ACK_DEASSERT -> IDLE (unconditional)

        // Proven back in IDLE: a new request restarts the handshake, and the
        // ack again comes one cycle after WAIT_ACK_ASSERT sees the gate shut.
        c.io.plStallReq.poke(true.B)
        c.clock.step()
        c.io.lpStallAck.expect(false.B)
        c.clock.step()
        c.io.lpStallAck.expect(true.B)
      }
    }

    it("Held the stall while the physical layer kept requesting") {
      simulate(new RdiStallResponder()) { c =>
        c.io.plStallReq.poke(true.B)
        c.io.mainbandStallDone.poke(true.B)
        c.clock.step(2) // IDLE -> WAIT_ACK_ASSERT -> STALLED

        // The ack must stay asserted as long as the request is held.
        for (_ <- 0 until 5) {
          c.io.lpStallAck.expect(true.B)
          c.clock.step()
        }
      }
    }

    it("Sent no ack for a request withdrawn before the mainband drained") {
      simulate(new RdiStallResponder()) { c =>
        c.io.plStallReq.poke(false.B)
        c.io.mainbandStallDone.poke(false.B)
        c.clock.step()

        c.io.plStallReq.poke(true.B)
        c.clock.step() // WAIT_ACK_ASSERT

        // lp_stallack may rise only while pl_stallreq is held, so a request
        // withdrawn early returns to IDLE without an ack, even if the gate
        // then reports shut.
        c.io.plStallReq.poke(false.B)
        c.clock.step()
        c.io.mainbandStallDone.poke(true.B)
        for (_ <- 0 until 3) {
          c.io.lpStallAck.expect(false.B)
          c.clock.step()
        }
      }
    }
  }
}

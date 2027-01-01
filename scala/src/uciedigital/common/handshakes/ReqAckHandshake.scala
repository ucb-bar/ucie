package edu.berkeley.cs.uciedigital.common

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.UcieTiming

/** Control and status for the owner of the request. */
class ReqAckRequesterCtrlIO extends Bundle {
  val startHandshake = Input(Bool())
  val releaseReq = Input(Bool())
  val doneHandshake = Output(Bool())
  val timedOut = Output(Bool())
}

/** Control and status for the owner of the clocks. */
class ReqAckResponderCtrlIO extends Bundle {
  val ungateClocks = Output(Bool())
  val clocksUngatedAndStable = Input(Bool())
}

/** Requests clocks or a wake-up on RDI or FDI, and holds the request until its
  * ack. The next request waits until the ack is low again. A late ack is only
  * reported in `timedOut`, as the request must not be withdrawn. Only a caller
  * that uses `timedOut` needs the timeout.
  */
class ReqAckRequester(hasTimeout: Boolean = false) extends Module {
  val io = IO(new Bundle {
    val ctrl = new ReqAckRequesterCtrlIO
    val req = Output(Bool())
    val ack = Input(Bool())

    // In cycles, 0 for no timeout
    val timeout =
      if (hasTimeout) Some(Input(UInt(UcieTiming.timerWidth.W))) else None
  })

  object State extends ChiselEnum {
    val sIDLE, sWAIT_ACK_ASSERT, sACTIVE_HOLD, sWAIT_ACK_DEASSERT = Value
  }

  // Low after reset. The spec ties it to 1 only without clock gating.
  val currentState = RegInit(State.sIDLE)
  val nextState = WireInit(currentState)
  currentState := nextState

  io.req := false.B
  io.ctrl.doneHandshake := false.B

  val releaseCondition = io.ctrl.releaseReq || !io.ctrl.startHandshake

  switch(currentState) {
    is(State.sIDLE) {
      when(io.ctrl.startHandshake) {
        nextState := State.sWAIT_ACK_ASSERT
      }
    }
    is(State.sWAIT_ACK_ASSERT) {
      // Never withdrawn before its ack, or a late ack would answer the next
      // request
      io.req := true.B
      when(io.ack) {
        nextState := State.sACTIVE_HOLD
      }
    }
    is(State.sACTIVE_HOLD) {
      assert(
        io.ack,
        "the peer dropped its acknowledge while the request was up"
      )
      io.req := true.B
      io.ctrl.doneHandshake := true.B
      when(releaseCondition) {
        nextState := State.sWAIT_ACK_DEASSERT
      }
    }
    is(State.sWAIT_ACK_DEASSERT) {
      io.req := false.B
      when(!io.ack) {
        nextState := State.sIDLE
      }
    }
  }

  // Only a report, as the request may fall only after the ack. pl_cfg waits for
  // this handshake, so a missing ack blocks the sideband.
  val timedOut = WireDefault(false.B)
  io.timeout.foreach { t =>
    val waitingOnPeer = currentState === State.sWAIT_ACK_ASSERT ||
      currentState === State.sWAIT_ACK_DEASSERT
    timedOut := waitingOnPeer &&
      PhyTimers.expired(PhyTimers.cyclesWaited(waitingOnPeer), t)
  }
  io.ctrl.timedOut := timedOut
}

/** Acknowledges once the caller's clocks run, at least one full cycle after the
  * request.
  */
class ReqAckResponder extends Module {
  val io = IO(new Bundle {
    val ctrl = new ReqAckResponderCtrlIO
    val req = Input(Bool())
    val ack = Output(Bool())
  })

  object State extends ChiselEnum {
    val sIDLE, sUNGATE, sACK_ASSERT, sACK_ACTIVE, sACK_DEASSERT = Value
  }

  val currentState = RegInit(State.sIDLE)
  val nextState = WireInit(currentState)
  currentState := nextState

  io.ack := false.B

  // Unused, as lclk is never gated
  io.ctrl.ungateClocks := currentState =/= State.sIDLE

  switch(currentState) {
    is(State.sIDLE) {
      when(io.req) {
        nextState := State.sUNGATE
      }
    }
    is(State.sUNGATE) {
      // Withdrawn request gets no ack. This state also gives the required gap
      // of one cycle.
      when(!io.req) {
        nextState := State.sIDLE
      }.elsewhen(io.ctrl.clocksUngatedAndStable) {
        nextState := State.sACK_ASSERT
      }
    }
    is(State.sACK_ASSERT) {
      // Registered, so the ack may stay high for one cycle after the request
      io.ack := true.B
      nextState := State.sACK_ACTIVE
    }
    is(State.sACK_ACTIVE) {
      io.ack := true.B
      when(!io.req) {
        nextState := State.sACK_DEASSERT
      }
    }
    is(State.sACK_DEASSERT) {
      io.ack := false.B
      nextState := State.sIDLE
    }
  }
}

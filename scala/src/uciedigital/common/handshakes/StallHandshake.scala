package edu.berkeley.cs.uciedigital.common

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.UcieTiming

/** Control and status for the owner of the stall. */
class StallRequesterCtrlIO extends Bundle {
  val startStall = Input(Bool())
  val releaseStall = Input(Bool())
  val downstreamStopped = Input(Bool())
  val awaitingAck = Output(Bool())
  val isStalled = Output(Bool())
  val timedOut = Output(Bool())
}

/** Requests a stall on RDI or FDI. The request rises only while the ack is low
  * and falls only while it is high. A late ack is only reported.
  */
class StallRequester extends Module {
  val io = IO(new Bundle {
    val ctrl = new StallRequesterCtrlIO
    val req = Output(Bool())
    val ack = Input(Bool())

    // In cycles, 0 for no timeout
    val timeout = Input(UInt(UcieTiming.timerWidth.W))
  })

  object State extends ChiselEnum {
    val sIDLE, sWAIT_ACK_ASSERT, sSTALLED, sWAIT_ACK_DEASSERT = Value
  }

  val currentState = RegInit(State.sIDLE)
  val nextState = WireDefault(currentState)
  currentState := nextState

  switch(currentState) {
    is(State.sIDLE) {
      // Rises only while the ack is low and this layer can still accept data
      when(io.ctrl.startStall && !io.ack && !io.ctrl.downstreamStopped) {
        nextState := State.sWAIT_ACK_ASSERT
      }
    }
    is(State.sWAIT_ACK_ASSERT) {
      when(io.ack) {
        nextState := State.sSTALLED
      }
    }
    is(State.sSTALLED) {
      // Waits for the ack, even if it falls too early
      when(io.ctrl.releaseStall && io.ack) {
        nextState := State.sWAIT_ACK_DEASSERT
      }
    }
    is(State.sWAIT_ACK_DEASSERT) {
      when(!io.ack) {
        nextState := State.sIDLE
      }
    }
  }

  // Flop, as pl_stallreq crosses clocks on RDI. Loading it from nextState
  // adds no delay.
  val reqReg = RegInit(false.B)
  reqReg := nextState === State.sWAIT_ACK_ASSERT ||
    nextState === State.sSTALLED
  io.req := reqReg
  io.ctrl.awaitingAck := currentState === State.sWAIT_ACK_ASSERT
  io.ctrl.isStalled := currentState === State.sSTALLED

  // Counts while the other side owes an edge or the request can't rise. In
  // sSTALLED this side does its own work, which RDI limits separately.
  val handshakeOutstanding =
    (currentState === State.sIDLE && io.ctrl.startStall &&
      (io.ack || io.ctrl.downstreamStopped)) ||
      (currentState === State.sWAIT_ACK_ASSERT) ||
      (currentState === State.sWAIT_ACK_DEASSERT)

  io.ctrl.timedOut := handshakeOutstanding &&
    PhyTimers.expired(PhyTimers.cyclesWaited(handshakeOutstanding), io.timeout)
}

package edu.berkeley.cs.uciedigital.rdi

import chisel3._
import chisel3.util._

/** Stall pins, and whether the Adapter has stopped sending. */
class RdiStallResponderIO() extends Bundle {
  val mainbandStallDone = Input(Bool())
  val plStallReq = Input(Bool())
  val lpStallAck = Output(Bool())
}

/** Answers pl_stallreq for the Adapter. lp_stallack rises once
  * `mainbandStallDone` shows that no more words come, and falls with the
  * request.
  */
class RdiStallResponder() extends Module {
  val io = IO(new RdiStallResponderIO())

  object State extends ChiselEnum {
    val sIDLE, sWAIT_ACK_ASSERT, sSTALLED, sWAIT_ACK_DEASSERT = Value
  }

  val currentState = RegInit(State.sIDLE)
  val nextState = WireDefault(currentState)

  io.lpStallAck := currentState === State.sSTALLED

  switch(currentState) {
    is(State.sIDLE) {
      when(io.plStallReq) {
        nextState := State.sWAIT_ACK_ASSERT
      }
    }
    is(State.sWAIT_ACK_ASSERT) {
      // Withdrawn request gets no ack. A correct Physical Layer never
      // withdraws one.
      when(!io.plStallReq) {
        nextState := State.sIDLE
      }.elsewhen(io.mainbandStallDone) {
        nextState := State.sSTALLED
      }
    }
    is(State.sSTALLED) {
      when(!io.plStallReq) {
        nextState := State.sWAIT_ACK_DEASSERT
      }
    }
    is(State.sWAIT_ACK_DEASSERT) {
      nextState := State.sIDLE
    }
  }

  currentState := nextState
}

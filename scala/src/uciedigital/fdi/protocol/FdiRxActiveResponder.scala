package edu.berkeley.cs.uciedigital.fdi

import chisel3._
import chisel3.util._

/** Whether the Protocol Layer can take words, and whether its receiver is open.
  */
class FdiRxActiveResponderCtrlIO extends Bundle {
  val receiverReady = Input(Bool())
  val receiverActive = Output(Bool())
}

/** Protocol Layer's side of the handshake that opens its receiver.
  * lp_rx_active_sts follows pl_rx_active_req at least one clock later, and
  * rises only while `receiverReady` is high.
  */
class FdiRxActiveResponder() extends Module {
  val io = IO(new Bundle {
    val ctrl = new FdiRxActiveResponderCtrlIO()
    val fdi = new Bundle {
      val plRxActiveReq = Input(Bool())
      val lpRxActiveSts = Output(Bool())
    }
  })

  object State extends ChiselEnum {
    val sIDLE, sWAIT_READY, sASSERTED, sTURNAROUND = Value
  }

  val currentState = RegInit(State.sIDLE)
  val nextState = WireInit(currentState)
  currentState := nextState

  io.fdi.lpRxActiveSts := false.B

  switch(currentState) {
    is(State.sIDLE) {
      when(io.fdi.plRxActiveReq) {
        nextState := State.sWAIT_READY
      }
    }
    is(State.sWAIT_READY) {
      // Spec requires a clock between the request and the status
      when(!io.fdi.plRxActiveReq) {
        nextState := State.sIDLE
      }.elsewhen(io.ctrl.receiverReady) {
        nextState := State.sASSERTED
      }
    }
    is(State.sASSERTED) {
      io.fdi.lpRxActiveSts := true.B

      // Completes the exit from Active
      when(!io.fdi.plRxActiveReq) {
        nextState := State.sTURNAROUND
      }
    }
    is(State.sTURNAROUND) {
      when(!io.fdi.plRxActiveReq) {
        nextState := State.sIDLE
      }.elsewhen(io.ctrl.receiverReady) {
        nextState := State.sASSERTED
      }
    }
  }

  io.ctrl.receiverActive := io.fdi.plRxActiveReq && io.fdi.lpRxActiveSts
}

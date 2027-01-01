package edu.berkeley.cs.uciedigital.rdi

import chisel3._
import chisel3.util._

/** Passes an lp_state_req only if the current state allows it, and only after a
  * NOP where the spec requires one. Anything else reads as NOP.
  */
class RDIRequestFilter extends Module {
  val io = IO(new Bundle {
    val plStateSts = Input(RDIState())
    val lpStateReq = Input(RDIStateReq())
    val effectiveStateReq = Output(RDIStateReq())
  })

  // Required for a request in Reset, and for Active in Retrain
  val nopSeen = RegInit(false.B)
  val statePrev = RegNext(io.plStateSts, RDIState.reset)
  val stateChanged = io.plStateSts =/= statePrev

  // Stored, as a short NOP is enough. One in the first cycle of a state counts.
  when(stateChanged) {
    nopSeen := io.lpStateReq === RDIStateReq.nop
  }.elsewhen(io.lpStateReq === RDIStateReq.nop) {
    nopSeen := true.B
  }

  // `nopSeen` clears one cycle late
  val edgeSeen = nopSeen && !stateChanged

  val req = io.lpStateReq
  val considered = WireDefault(false.B)
  val needsNopFirst = WireDefault(false.B)

  switch(io.plStateSts) {
    is(RDIState.reset) {
      when(
        req === RDIStateReq.active || req === RDIStateReq.linkReset ||
          req === RDIStateReq.disabled
      ) {
        considered := true.B
        needsNopFirst := true.B
      }
    }
    is(RDIState.active) {
      // Active counts only in Active.PMNAK
      when(
        req === RDIStateReq.l1 || req === RDIStateReq.l2 ||
          req === RDIStateReq.linkReset || req === RDIStateReq.retrain ||
          req === RDIStateReq.disabled
      ) {
        considered := true.B
      }
    }
    is(RDIState.activePmNak) {
      // L1 and L2 can't be entered from here
      when(
        req === RDIStateReq.active || req === RDIStateReq.linkReset ||
          req === RDIStateReq.retrain || req === RDIStateReq.disabled
      ) {
        considered := true.B
      }
    }
    is(RDIState.retrain) {
      when(req === RDIStateReq.active) {
        considered := true.B
        needsNopFirst := true.B
      }.elsewhen(
        req === RDIStateReq.linkReset || req === RDIStateReq.disabled
      ) {
        // Reached through Active
        considered := true.B
      }
    }
    is(RDIState.linkReset) {
      when(req === RDIStateReq.active || req === RDIStateReq.disabled) {
        considered := true.B
      }
    }
    is(RDIState.disabled) {
      when(req === RDIStateReq.active) {
        considered := true.B
      }
    }
    is(RDIState.linkError) {
      when(req === RDIStateReq.active) {
        considered := true.B
      }
    }
  }

  io.effectiveStateReq := Mux(
    considered && (!needsNopFirst || edgeSeen),
    io.lpStateReq,
    RDIStateReq.nop
  )
}

/*
  The Adapter's lp_state_req on RDI. It follows rdi_pl_state_sts, because the
  spec's request table is indexed by the Lower Layer's status.
 */

package edu.berkeley.cs.uciedigital.rdi

import chisel3._
import edu.berkeley.cs.uciedigital.common._

class RdiStateRequestSM extends Module {
  val io = IO(new Bundle {
    val desired = Input(RDIStateReq())
    val plStateSts = Input(RDIState())
    val lpStateReq = Output(RDIStateReq())
  })

  val inReset = io.plStateSts === RDIState.reset
  val inRetrain = io.plStateSts === RDIState.retrain

  // These Reset requests need a NOP first, because a request held as the status
  // lands in Reset is ignored. Active in Retrain needs one too.
  val needsNopFirst = (inReset && (
    io.desired === RDIStateReq.active ||
      io.desired === RDIStateReq.linkReset ||
      io.desired === RDIStateReq.disabled
  )) || (inRetrain && io.desired === RDIStateReq.active)

  // Set once NOP has held a cycle in this status. The clear lands late, so
  // read it only after the status has held for a cycle.
  val statusPrev = RegNext(io.plStateSts, RDIState.reset)
  val stable = io.plStateSts === statusPrev
  val nopSeen = RegInit(false.B)
  val request = RegInit(RDIStateReq.nop)
  io.lpStateReq := request

  // The rest are ignored by the request table, so they pass unmasked. The PHY's
  // PMNAK rule needs lp_state_req = Active held in Active.
  val next =
    Mux(needsNopFirst && !(nopSeen && stable), RDIStateReq.nop, io.desired)
  request := next

  when(!stable) {
    nopSeen := false.B
  }.elsewhen(next === RDIStateReq.nop) {
    nopSeen := true.B
  }
}

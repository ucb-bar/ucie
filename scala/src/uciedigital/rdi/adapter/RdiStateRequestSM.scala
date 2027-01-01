package edu.berkeley.cs.uciedigital.rdi

import chisel3._

/** Drives the Adapter's lp_state_req. A request in Reset, and Active in
  * Retrain, starts with NOP, as the Physical Layer ignores one still held from
  * the last state.
  */
class RdiStateRequestSM extends Module {
  val io = IO(new Bundle {
    val desired = Input(RDIStateReq())
    val plStateSts = Input(RDIState())
    val lpStateReq = Output(RDIStateReq())
  })

  val inReset = io.plStateSts === RDIState.reset
  val inRetrain = io.plStateSts === RDIState.retrain

  val needsNopFirst = (inReset && (
    io.desired === RDIStateReq.active ||
      io.desired === RDIStateReq.linkReset ||
      io.desired === RDIStateReq.disabled
  )) || (inRetrain && io.desired === RDIStateReq.active)

  // NOP was held for a cycle in this state. It clears one cycle late, so the
  // state has to be stable too.
  val statusPrev = RegNext(io.plStateSts, RDIState.reset)
  val stable = io.plStateSts === statusPrev
  val nopSeen = RegInit(false.B)
  val request = RegInit(RDIStateReq.nop)
  io.lpStateReq := request

  // Each new request needs its own NOP
  val replaces = request =/= RDIStateReq.nop && request =/= io.desired

  // Others need none. Active has to stay on the pin in Active for the PHY's
  // PMNAK rule.
  val next = Mux(
    needsNopFirst && (replaces || !(nopSeen && stable)),
    RDIStateReq.nop,
    io.desired
  )
  request := next

  when(!stable) {
    nopSeen := false.B
  }.elsewhen(next === RDIStateReq.nop) {
    nopSeen := true.B
  }
}

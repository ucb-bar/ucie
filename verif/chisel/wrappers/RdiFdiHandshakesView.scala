/*
  The req/ack handshake modules that RDI and FDI share, each on its own with
  free controls, plus RDIController for the Physical Layer's side of RDI
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.common.{ReqAckRequester, ReqAckResponder}
import edu.berkeley.cs.uciedigital.rdi.RDIController
import edu.berkeley.cs.uciedigital.sideband.SidebandParams

class RdiFdiHandshakesView(timeoutCycles: Int) extends RawModule {
  override def desiredName = "RdiFdiHandshakesView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // A requester with a timeout, as RDIController builds its clock request
  val reqt_start = IO(Input(Bool()))
  val reqt_release = IO(Input(Bool()))
  val reqt_done = IO(Output(Bool()))
  val reqt_idle = IO(Output(Bool()))
  val reqt_timed_out = IO(Output(Bool()))
  val reqt_req = IO(Output(Bool()))
  val reqt_ack = IO(Input(Bool()))

  // A requester without one, as the Adapter and Protocol Layer build theirs
  val reqn_start = IO(Input(Bool()))
  val reqn_release = IO(Input(Bool()))
  val reqn_done = IO(Output(Bool()))
  val reqn_idle = IO(Output(Bool()))
  val reqn_timed_out = IO(Output(Bool()))
  val reqn_req = IO(Output(Bool()))
  val reqn_ack = IO(Input(Bool()))

  val resp_req = IO(Input(Bool()))
  val resp_ack = IO(Output(Bool()))
  val resp_ungate = IO(Output(Bool()))
  val resp_clocks_ok = IO(Input(Bool()))

  // RDIController's RDI handshake pins. Everything else is free.
  val rdi_lp_wake_req = IO(Input(Bool()))
  val rdi_pl_wake_ack = IO(Output(Bool()))
  val rdi_pl_clk_req = IO(Output(Bool()))
  val rdi_lp_clk_ack = IO(Input(Bool()))

  val sbParams = SidebandParams()

  withClockAndReset(clk, rst.asAsyncReset) {
    val reqT = Module(new ReqAckRequester(Some(timeoutCycles)))
    reqT.io.ctrl.startHandshake := reqt_start
    reqT.io.ctrl.releaseReq := reqt_release
    reqt_done := reqT.io.ctrl.doneHandshake
    reqt_idle := reqT.io.ctrl.inIdle
    reqt_timed_out := reqT.io.ctrl.timedOut
    reqt_req := reqT.io.req
    reqT.io.ack := reqt_ack

    val reqN = Module(new ReqAckRequester())
    reqN.io.ctrl.startHandshake := reqn_start
    reqN.io.ctrl.releaseReq := reqn_release
    reqn_done := reqN.io.ctrl.doneHandshake
    reqn_idle := reqN.io.ctrl.inIdle
    reqn_timed_out := reqN.io.ctrl.timedOut
    reqn_req := reqN.io.req
    reqN.io.ack := reqn_ack

    val resp = Module(new ReqAckResponder())
    resp.io.req := resp_req
    resp_ack := resp.io.ack
    resp_ungate := resp.io.ctrl.ungateClocks
    resp.io.ctrl.clocksUngatedAndStable := resp_clocks_ok

    val rdi = Module(new RDIController(sbParams))
    val rdiFree = IO(chiselTypeOf(rdi.io)).suggestName("rdi_free")
    rdi.io <> rdiFree
    rdi.io.rdi.lpWakeReq := rdi_lp_wake_req
    rdi_pl_wake_ack := rdi.io.rdi.plWakeAck
    rdi_pl_clk_req := rdi.io.rdi.plClkReq
    rdi.io.rdi.lpClkAck := rdi_lp_clk_ack
  }
}

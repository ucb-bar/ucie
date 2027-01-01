package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.common.{ReqAckRequester, ReqAckResponder}
import edu.berkeley.cs.uciedigital.config.UcieTiming

/** Req/ack handshake modules that RDI and FDI share, each on its own with free
  * controls.
  */
class RdiFdiHandshakesView extends RawModule {
  override def desiredName = "RdiFdiHandshakesView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // Requester with a timeout, as for the clock request in RDIController
  val reqt_start = IO(Input(Bool()))
  val reqt_release = IO(Input(Bool()))
  val reqt_done = IO(Output(Bool()))
  val reqt_timed_out = IO(Output(Bool()))
  val reqt_req = IO(Output(Bool()))
  val reqt_ack = IO(Input(Bool()))
  val reqt_timeout = IO(Input(UInt(UcieTiming.timerWidth.W)))

  // Requester without one, as in the Adapter and the Protocol Layer
  val reqn_start = IO(Input(Bool()))
  val reqn_release = IO(Input(Bool()))
  val reqn_done = IO(Output(Bool()))
  val reqn_timed_out = IO(Output(Bool()))
  val reqn_req = IO(Output(Bool()))
  val reqn_ack = IO(Input(Bool()))

  val resp_req = IO(Input(Bool()))
  val resp_ack = IO(Output(Bool()))
  val resp_ungate = IO(Output(Bool()))
  val resp_clocks_ok = IO(Input(Bool()))

  withClockAndReset(clk, rst.asAsyncReset) {
    val reqT = Module(new ReqAckRequester(hasTimeout = true))
    reqT.io.ctrl.startHandshake := reqt_start
    reqT.io.ctrl.releaseReq := reqt_release
    reqt_done := reqT.io.ctrl.doneHandshake
    reqt_timed_out := reqT.io.ctrl.timedOut
    reqt_req := reqT.io.req
    reqT.io.ack := reqt_ack
    reqT.io.timeout.foreach(_ := reqt_timeout)

    val reqN = Module(new ReqAckRequester())
    reqN.io.ctrl.startHandshake := reqn_start
    reqN.io.ctrl.releaseReq := reqn_release
    reqn_done := reqN.io.ctrl.doneHandshake
    reqn_timed_out := reqN.io.ctrl.timedOut
    reqn_req := reqN.io.req
    reqN.io.ack := reqn_ack

    val resp = Module(new ReqAckResponder())
    resp.io.req := resp_req
    resp_ack := resp.io.ack
    resp_ungate := resp.io.ctrl.ungateClocks
    resp.io.ctrl.clocksUngatedAndStable := resp_clocks_ok
  }
}

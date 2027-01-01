package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.SidebandParams
import edu.berkeley.cs.uciedigital.logphy.{
  TrainErrorRequester,
  TrainErrorResponder
}

/** Both handshake modules of TRAINERROR, each on its own sideband lane. The
  * LTSM's controls are free.
  */
class TrainErrorView(sb: SidebandParams) extends RawModule {
  override def desiredName = "TrainErrorView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // Controls from the LTSM
  val send_req = IO(Input(Bool()))
  val wake_up = IO(Input(Bool()))
  val send_resp = IO(Input(Bool()))

  // Every client receives each word in the same cycle, as in the LTSM
  val rx_valid = IO(Input(Bool()))
  val rx_data = IO(Input(UInt(128.W)))
  val req_rx_ready = IO(Output(Bool()))
  val resp_rx_ready = IO(Output(Bool()))

  val req_tx_valid = IO(Output(Bool()))
  val req_tx_ready = IO(Input(Bool()))
  val req_tx_data = IO(Output(UInt(128.W)))
  val resp_tx_valid = IO(Output(Bool()))
  val resp_tx_ready = IO(Input(Bool()))
  val resp_tx_data = IO(Output(UInt(128.W)))

  val req_sent = IO(Output(Bool()))
  val req_done = IO(Output(Bool()))
  val remote_requesting = IO(Output(Bool()))
  val resp_done = IO(Output(Bool()))

  withClockAndReset(clk, rst.asAsyncReset) {
    val requester = Module(new TrainErrorRequester(sb))
    val responder = Module(new TrainErrorResponder(sb))

    requester.io.sendReq := send_req
    req_sent := requester.io.sent
    req_done := requester.io.done
    responder.io.wakeUp := wake_up
    responder.io.sendResp := send_resp
    remote_requesting := responder.io.remoteRequestingTrainError
    resp_done := responder.io.done

    for (lane <- Seq(requester.io.sbLaneIo, responder.io.sbLaneIo)) {
      lane.rx.valid := rx_valid
      lane.rx.bits.data := rx_data
    }
    req_rx_ready := requester.io.sbLaneIo.rx.ready
    resp_rx_ready := responder.io.sbLaneIo.rx.ready

    req_tx_valid := requester.io.sbLaneIo.tx.valid
    requester.io.sbLaneIo.tx.ready := req_tx_ready
    req_tx_data := requester.io.sbLaneIo.tx.bits.data
    resp_tx_valid := responder.io.sbLaneIo.tx.valid
    responder.io.sbLaneIo.tx.ready := resp_tx_ready
    resp_tx_data := responder.io.sbLaneIo.tx.bits.data
  }
}

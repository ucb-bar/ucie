/*
  PhyRetrainSidebandHandshake with the LTSM's PHYRETRAIN glue, including the
  retrain encoding resolution. The 8 ms timer is the free `abort` event.
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.logphy.{
  PhyRetrainSidebandHandshake,
  RetrainResolution
}
import edu.berkeley.cs.uciedigital.sideband.SidebandParams

class PhyRetrainView extends RawModule {
  override def desiredName = "PhyRetrainView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // The LTSM enters PHYRETRAIN on `enter`, and leaves on done or `abort`
  val enter = IO(Input(Bool()))
  val abort = IO(Input(Bool()))
  val in_retrain = IO(Output(Bool()))

  // Runtime Link Test Status bits that pick the retrain encoding
  val busy = IO(Input(Bool()))
  val repair_needed = IO(Input(Bool()))
  val repair_available = IO(Input(Bool()))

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

  val done = IO(Output(Bool()))
  val local_encoding = IO(Output(UInt(3.W)))
  val resolved_valid = IO(Output(Bool()))
  val resolved_encoding = IO(Output(UInt(3.W)))
  val remote_req_valid = IO(Output(Bool()))
  val remote_req_encoding = IO(Output(UInt(3.W)))
  val remote_resp_valid = IO(Output(Bool()))
  val remote_resp_encoding = IO(Output(UInt(3.W)))

  withClockAndReset(clk, rst.asAsyncReset) {
    val dut = Module(new PhyRetrainSidebandHandshake(SidebandParams()))

    val inState = RegInit(false.B)
    when(!inState && enter) {
      inState := true.B
    }.elsewhen(inState && (dut.io.done || abort)) {
      inState := false.B
    }
    in_retrain := inState

    val local =
      RetrainResolution.localEncoding(busy, repair_needed, repair_available)
    local_encoding := local

    // As LinkTrainingSM latches it
    val remoteReq = dut.io.responderRemoteRetrainEncoding
    val resolutionDone = RegInit(false.B)
    val resolved = RegInit(0.U(3.W))
    when(remoteReq.valid && inState) {
      resolutionDone := true.B
      resolved := RetrainResolution.resolve(local, remoteReq.bits)
    }
    when(inState && (dut.io.done || abort)) { resolutionDone := false.B }
    resolved_valid := resolutionDone
    resolved_encoding := resolved

    dut.io.startPhyRetrainMsgExch := inState
    dut.io.waitForRemoteRequest := inState
    dut.io.requesterLocalRetrainEncoding.valid := inState
    dut.io.requesterLocalRetrainEncoding.bits := local
    dut.io.responderLocalRetrainEncoding.valid := resolutionDone
    dut.io.responderLocalRetrainEncoding.bits := resolved
    done := dut.io.done

    remote_req_valid := remoteReq.valid
    remote_req_encoding := remoteReq.bits
    remote_resp_valid := dut.io.requesterRemoteRetrainEncoding.valid
    remote_resp_encoding := dut.io.requesterRemoteRetrainEncoding.bits

    // The LTSM routes the lanes only in PHYRETRAIN
    for (lane <- Seq(dut.io.requesterSbLaneIo, dut.io.responderSbLaneIo)) {
      lane.rx.valid := rx_valid && inState
      lane.rx.bits.data := rx_data
    }
    req_rx_ready := dut.io.requesterSbLaneIo.rx.ready && inState
    resp_rx_ready := dut.io.responderSbLaneIo.rx.ready && inState

    val req = dut.io.requesterSbLaneIo.tx
    req_tx_valid := req.valid && inState
    req.ready := req_tx_ready && inState
    req_tx_data := req.bits.data
    val resp = dut.io.responderSbLaneIo.tx
    resp_tx_valid := resp.valid && inState
    resp.ready := resp_tx_ready && inState
    resp_tx_data := resp.bits.data
  }
}

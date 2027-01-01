package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.SidebandParams
import edu.berkeley.cs.uciedigital.logphy.{
  PhyRetrainSidebandHandshake,
  RetrainResolution
}

/** PhyRetrainSidebandHandshake with the LTSM's logic for PHYRETRAIN, including
  * the resolution of the retrain encoding. The 8 ms timer is the free event
  * `abort`.
  */
class PhyRetrainView(sb: SidebandParams) extends RawModule {
  override def desiredName = "PhyRetrainView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // LTSM comes from ACTIVE, where the remote's request can be early, or
  // from LINKSPEED. It enters with `enter` and leaves with done or `abort`, but
  // no longer with done once the training has to end (`ending`).
  val active = IO(Input(Bool()))
  val enter = IO(Input(Bool()))
  val ending = IO(Input(Bool()))
  val abort = IO(Input(Bool()))
  val in_retrain = IO(Output(Bool()))

  // Bits of Runtime Link Test Status that select the retrain encoding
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

  withClockAndReset(clk, rst.asAsyncReset) {
    val dut = Module(new PhyRetrainSidebandHandshake(sb))

    val inState = RegInit(false.B)
    when(!inState && enter) {
      inState := true.B
    }.elsewhen(inState && ((dut.io.done && !ending) || abort)) {
      inState := false.B
    }
    in_retrain := inState
    val hears = active || inState

    val local =
      RetrainResolution.localEncoding(busy, repair_needed, repair_available)
    local_encoding := local

    // Stored as in LinkTrainingSM
    val remoteReq = dut.io.responderRemoteRetrainEncoding
    val resolutionDone = RegInit(false.B)
    val resolved = RegInit(0.U(3.W))
    when(remoteReq.valid && inState) {
      resolutionDone := true.B
      resolved := RetrainResolution.resolve(local, remoteReq.bits)
    }
    when(inState && ((dut.io.done && !ending) || abort)) {
      resolutionDone := false.B
    }
    resolved_valid := resolutionDone
    resolved_encoding := resolved

    dut.io.startPhyRetrainMsgExch := inState
    dut.io.waitForRemoteRequest := hears
    dut.io.requesterLocalRetrainEncoding.valid := inState
    dut.io.requesterLocalRetrainEncoding.bits := local
    dut.io.responderLocalRetrainEncoding.valid := resolutionDone
    dut.io.responderLocalRetrainEncoding.bits := resolved
    done := dut.io.done

    remote_req_valid := remoteReq.valid
    remote_req_encoding := remoteReq.bits

    // LTSM routes the lanes only in PHYRETRAIN, and the responder's also in
    // ACTIVE
    val reqRx = dut.io.requesterSbLaneIo.rx
    val respRx = dut.io.responderSbLaneIo.rx
    reqRx.valid := rx_valid && inState
    respRx.valid := rx_valid && hears
    reqRx.bits.data := rx_data
    respRx.bits.data := rx_data
    req_rx_ready := reqRx.ready && inState
    resp_rx_ready := respRx.ready && hears

    val req = dut.io.requesterSbLaneIo.tx
    req_tx_valid := req.valid && inState
    req.ready := req_tx_ready && inState
    req_tx_data := req.bits.data
    val resp = dut.io.responderSbLaneIo.tx
    resp_tx_valid := resp.valid && hears
    resp.ready := resp_tx_ready && hears
    resp_tx_data := resp.bits.data
  }
}

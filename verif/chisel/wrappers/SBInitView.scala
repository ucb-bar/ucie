/*
  SBInitSM with the LTSM's SBINIT glue around it. The 8 ms residency timer is
  a free `timeout` event, and the lanes carry the 64-bit RAW words.
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.logphy.SBInitSM
import edu.berkeley.cs.uciedigital.sideband.SidebandParams

class SBInitView(oneMsCycles: Int) extends RawModule {
  override def desiredName = "SBInitView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val timeout = IO(Input(Bool()))

  // One word per cycle from the link node. LogicalPhy drops a word that no
  // client takes, so a word is never held.
  val rx_valid = IO(Input(Bool()))
  val rx_data = IO(Input(UInt(64.W)))
  val req_rx_ready = IO(Output(Bool()))
  val resp_rx_ready = IO(Output(Bool()))

  val req_tx_valid = IO(Output(Bool()))
  val req_tx_ready = IO(Input(Bool()))
  val req_tx_data = IO(Output(UInt(64.W)))
  val resp_tx_valid = IO(Output(Bool()))
  val resp_tx_ready = IO(Input(Bool()))
  val resp_tx_data = IO(Output(UInt(64.W)))

  val start = IO(Output(Bool()))
  val in_sbinit = IO(Output(Bool()))
  val done = IO(Output(Bool()))
  val parity_error = IO(Output(Bool()))

  val sbParams = SidebandParams(trainingTimeoutCycles = 8 * oneMsCycles)

  withClockAndReset(clk, rst.asAsyncReset) {
    val dut = Module(new SBInitSM(sbParams, sbParams.trainingTimeoutCycles))

    // The LTSM leaves the cycle after done or its timeout, and only then stops
    // routing the lanes
    val inState = RegInit(true.B)
    when(timeout || dut.io.fsmCtrl.done) { inState := false.B }
    in_sbinit := inState

    dut.io.fsmCtrl.start := inState && !timeout && !dut.io.fsmCtrl.done
    start := dut.io.fsmCtrl.start
    done := dut.io.fsmCtrl.done
    parity_error := dut.io.parityError

    for (lane <- Seq(dut.io.requesterSbLaneIo, dut.io.responderSbLaneIo)) {
      lane.rx.valid := rx_valid && inState
      lane.rx.bits.data := rx_data
    }
    req_rx_ready := dut.io.requesterSbLaneIo.rx.ready && inState
    resp_rx_ready := dut.io.responderSbLaneIo.rx.ready && inState

    val req = dut.io.requesterSbLaneIo.tx
    req_tx_valid := req.valid && inState
    req.ready := req_tx_ready && inState
    req_tx_data := req.bits.data(63, 0)

    val resp = dut.io.responderSbLaneIo.tx
    resp_tx_valid := resp.valid && inState
    resp.ready := resp_tx_ready && inState
    resp_tx_data := resp.bits.data(63, 0)
  }
}

/*
  MBTrainSM with every port the LTSM drives left free. LtsmToMBTrain_props
  limits what the LTSM drives, and link_training_sm proves it does.
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.common.SpeedMode
import edu.berkeley.cs.uciedigital.logphy._
import edu.berkeley.cs.uciedigital.sideband.SidebandParams

class MBTrainView extends RawModule {
  override def desiredName = "MBTrainView"

  val afe = AfeParams()

  val clk = IO(Input(Clock()))
  // por starts the proof. The LTSM resets MBTrainSM again on every pass through
  // RESET, so sub_rst may reset it at any time, and the checker sees both as
  // rst.
  val por = IO(Input(Bool()))
  val sub_rst = IO(Input(Bool()))
  val rst = dontTouch(WireDefault(por || sub_rst))

  // The LTSM in MBTRAIN, the only state that routes the sideband and the
  // test engines here, its start, and PHYRETRAIN sending it back to
  // `retrain_target`
  val in_mbtrain = IO(Input(Bool()))
  val start = IO(Input(Bool()))
  // Whether the LTSM still goes on with training. It may give up for a
  // reason the module cannot see, after which the checker stops.
  val ltsm_live = IO(Input(Bool()))
  val goto_valid = IO(Input(Bool()))
  val retrain_target = IO(Input(UInt(2.W)))

  // MBINIT results, the widths in MainbandWidth, and the registers the LTSM
  // keeps
  val max_rate = IO(Input(UInt(4.W)))
  val by8 = IO(Input(Bool()))
  val local_lanes = IO(Input(UInt(3.W)))
  val remote_lanes = IO(Input(UInt(3.W)))
  val reg_change = IO(Input(Bool()))
  val sw_degrade_valid = IO(Input(Bool()))
  val sw_degrade = IO(Input(UInt(3.W)))
  val phy_in_retrain = IO(Input(Bool()))
  val pll_lock = IO(Input(Bool()))
  // Initialization control 010b, which software may write at any time
  val pause = IO(Input(Bool()))

  // One packet per cycle from the link node, sent to both lanes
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

  val state = IO(Output(UInt(4.W)))
  val done = IO(Output(Bool()))
  val error = IO(Output(Bool()))
  // A Retimer stall, which restarts the LTSM's state timer
  val stall_rcvd = IO(Output(Bool()))
  val step = IO(Output(Bool()))
  val freq_valid = IO(Output(Bool()))
  val freq = IO(Output(UInt(4.W)))
  val idle_tx = IO(Output(Bool()))
  val idle_rx = IO(Output(Bool()))
  val clear_retrain = IO(Output(Bool()))
  val paused = IO(Output(Bool()))
  val pause_resume = IO(Output(Bool()))
  val clear_busy = IO(Output(Bool()))
  val tx_width_changed = IO(Output(Bool()))
  val new_local_lanes = IO(Output(UInt(3.W)))
  val rx_width_changed = IO(Output(Bool()))
  val new_remote_lanes = IO(Output(UInt(3.W)))
  val lane_ctrl = IO(new MainbandLaneCtrlIO(afe))
  val fwclk = IO(Output(Bool()))
  val trk = IO(Output(Bool()))

  // The Data to Clock tests, each a module with its own target
  val tx_pt_req = IO(new TxInitPtTestRequesterInterfaceIO(afe))
  val tx_ew_req = IO(new TxInitEyeWidthSweepRequesterInterfaceIO(afe))
  val rx_pt_req = IO(new RxInitPtTestRequesterInterfaceIO(afe))
  val rx_ew_req = IO(new RxInitEyeWidthSweepRequesterInterfaceIO(afe))
  val tx_pt_resp = IO(new TxInitPtTestResponderInterfaceIO)
  val tx_ew_resp = IO(new TxInitEyeWidthSweepResponderInterfaceIO)
  val rx_pt_resp = IO(new RxInitPtTestResponderInterfaceIO)
  val rx_ew_resp = IO(new RxInitEyeWidthSweepResponderInterfaceIO(afe))
  val training = IO(new MbTrainBridgeIO(afe))

  withClockAndReset(clk, rst.asAsyncReset) {
    val dut = Module(new MBTrainSM(afe, SidebandParams()))

    dut.io.fsmCtrl.start := start
    dut.io.pauseAfterValVrefStart := pause
    dut.io.goToState.valid := goto_valid
    dut.io.goToState.bits := MBTrainGoToState.goToSPEEDIDLE
    when(retrain_target === 1.U) {
      dut.io.goToState.bits := MBTrainGoToState.goToTXSELFCAL
    }.elsewhen(retrain_target === 2.U) {
      dut.io.goToState.bits := MBTrainGoToState.goToREPAIR
    }
    dut.io.phyInRetrain := phy_in_retrain
    dut.io.changeInRuntimeLinkCtrlRegs := reg_change
    dut.io.swDegradeTarget.valid := sw_degrade_valid
    dut.io.swDegradeTarget.bits := sw_degrade
    dut.io.currLocalTxFunctionalLanes := local_lanes
    dut.io.currRemoteTxFunctionalLanes := remote_lanes
    dut.io.negotiatedMaxDataRate := max_rate.asTypeOf(SpeedMode())
    dut.io.pllLock := pll_lock
    dut.io.interpretBy8Lane := by8
    dut.io.maxErrorThresholdPerLane := 0.U
    for (lane <- Seq(dut.io.requesterSbLaneIo, dut.io.responderSbLaneIo)) {
      lane.rx.valid := rx_valid
      lane.rx.bits.data := rx_data
    }
    req_rx_ready := dut.io.requesterSbLaneIo.rx.ready
    resp_rx_ready := dut.io.responderSbLaneIo.rx.ready
    val req = dut.io.requesterSbLaneIo.tx
    req_tx_valid := req.valid
    req.ready := req_tx_ready
    req_tx_data := req.bits.data
    val resp = dut.io.responderSbLaneIo.tx
    resp_tx_valid := resp.valid
    resp.ready := resp_tx_ready
    resp_tx_data := resp.bits.data
    state := dut.io.currentState.asUInt
    done := dut.io.fsmCtrl.done
    error := dut.io.fsmCtrl.error
    stall_rcvd := dut.io.fsmCtrl.stallReceived
    step := dut.io.fsmCtrl.substateTransitioning
    freq_valid := dut.io.freqSel.valid
    freq := dut.io.freqSel.bits.asUInt
    idle_tx := dut.io.doElectricalIdleTx
    idle_rx := dut.io.doElectricalIdleRx
    clear_retrain := dut.io.clearPhyInRetrainFlag
    paused := dut.io.pausedAtValVrefStart
    pause_resume := dut.io.pauseSidebandResume
    clear_busy := dut.io.clearRuntimeLinkCtrlBusyBit
    tx_width_changed := dut.io.txWidthChanged
    new_local_lanes := dut.io.newLocalFunctionalLanes
    rx_width_changed := dut.io.rxWidthChanged
    new_remote_lanes := dut.io.newRemoteFunctionalLanes
    lane_ctrl := dut.io.mbLaneCtrlIo
    fwclk := dut.io.rxClkCalSendFwClkPattern
    trk := dut.io.rxClkCalSendTrkPattern

    tx_pt_req <> dut.io.txPtTestReqIntfIo
    tx_ew_req <> dut.io.txEyeSweepReqIntfIo
    rx_pt_req <> dut.io.rxPtTestReqIntfIo
    rx_ew_req <> dut.io.rxEyeSweepReqIntfIo
    tx_pt_resp <> dut.io.txPtTestRespIntfIo
    tx_ew_resp <> dut.io.txEyeSweepRespIntfIo
    rx_pt_resp <> dut.io.rxPtTestRespIntfIo
    rx_ew_resp <> dut.io.rxEyeSweepRespIntfIo
    training <> dut.io.trainingCtrl
  }
}

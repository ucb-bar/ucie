package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.common.SpeedMode
import edu.berkeley.cs.uciedigital.config.UcieSettings
import edu.berkeley.cs.uciedigital.logphy._

/** MBTrainSM with every port that the LTSM drives left free.
  * `ltsm_to_mbtrain_props` limits what the LTSM can drive, which
  * link_training_sm proves.
  */
class MBTrainView(settings: UcieSettings) extends RawModule {
  override def desiredName = "MBTrainView"

  import settings.{afeParams => afe, sidebandParams => sb}

  val clk = IO(Input(Clock()))

  // `por` starts the proof. The LTSM resets MBTrainSM with every pass through
  // RESET, so `sub_rst` can come at any time. The checker sees both as `rst`.
  val por = IO(Input(Bool()))
  val sub_rst = IO(Input(Bool()))
  val rst = dontTouch(WireDefault(por || sub_rst))

  // Only in MBTRAIN the LTSM connects the sideband and the test engines to this
  // module
  val in_mbtrain = IO(Input(Bool()))
  val start = IO(Input(Bool()))

  // Low once the LTSM has given up the training, for a reason that this module
  // can't see. The checker stops then.
  val ltsm_live = IO(Input(Bool()))

  // PHYRETRAIN sends the training back to `retrain_target`
  val goto_valid = IO(Input(Bool()))
  val retrain_target = IO(Input(UInt(2.W)))

  // Results of MBINIT, the widths from MainbandWidth, and registers of the LTSM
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

  // One packet per cycle from the link node, for both lanes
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

  // Stall from a Retimer, which restarts the LTSM's state timer
  val stall_rcvd = IO(Output(Bool()))
  val step = IO(Output(Bool()))
  val freq_valid = IO(Output(Bool()))
  val freq = IO(Output(UInt(4.W)))
  val idle_tx = IO(Output(Bool()))
  val idle_rx = IO(Output(Bool()))
  val clear_retrain = IO(Output(Bool()))
  val paused = IO(Output(Bool()))
  val pause_resume = IO(Output(Bool()))
  val rx_clk_cal_start = IO(Output(Bool()))
  val clear_busy = IO(Output(Bool()))
  val tx_width_changed = IO(Output(Bool()))
  val new_local_lanes = IO(Output(UInt(3.W)))
  val new_lanes_asked = IO(Output(Bool()))
  val rx_width_changed = IO(Output(Bool()))
  val rx_follows_tx = IO(Output(Bool()))
  val new_remote_lanes = IO(Output(UInt(3.W)))
  val lane_ctrl = IO(new MainbandLaneCtrlIO(afe))
  val fwclk = IO(Output(Bool()))
  val trk = IO(Output(Bool()))

  // Last word that the PHY took has a running clock and Track
  val clock_runs = IO(Input(Bool()))

  // Data to Clock tests, each with its own target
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
    val dut = Module(new MBTrainSM(afe, sb))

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
    rx_clk_cal_start := dut.io.rxClkCalStart
    clear_busy := dut.io.clearRuntimeLinkCtrlBusyBit
    tx_width_changed := dut.io.txWidthChanged
    new_local_lanes := dut.io.newLocalFunctionalLanes
    new_lanes_asked := dut.io.newLanesAreAsked
    rx_width_changed := dut.io.rxWidthChanged
    rx_follows_tx := dut.io.rxFollowsTx
    new_remote_lanes := dut.io.newRemoteFunctionalLanes
    lane_ctrl := dut.io.mbLaneCtrlIo
    fwclk := dut.io.rxClkCalSendFwClkPattern
    trk := dut.io.rxClkCalSendTrkPattern
    dut.io.clockAndTrackRun := clock_runs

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

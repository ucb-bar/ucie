package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.{AfeParams, SidebandParams}
import edu.berkeley.cs.uciedigital.logphy.{
  ComparisonMode,
  MBInitSM,
  MainbandWidth
}

/** MBInitSM with MainbandWidth, connected as in LinkTrainingSM. The pattern
  * engines, the D2C point test and the sideband are ports.
  */
class MBInitView(afe: AfeParams, sb: SidebandParams) extends RawModule {
  override def desiredName = "MBInitView"

  val nLanes = afe.mbLanes
  val msgWidth = sb.sbNodeMsgWidth

  val clk = IO(Input(Clock()))

  // `por` starts the proof. The LTSM resets MBInitSM with every pass through
  // RESET, so `sub_rst` can come at any time. The checker sees both as `rst`.
  val por = IO(Input(Bool()))
  val sub_rst = IO(Input(Bool()))
  val rst = dontTouch(WireDefault(por || sub_rst))

  // LTSM side
  val start = IO(Input(Bool()))
  val pause_after_param = IO(Input(Bool()))
  val cal_done = IO(Input(Bool()))
  val init_width_code = IO(Input(UInt(3.W)))
  val width_reset = IO(Input(Bool()))

  // REPAIRCLK can pass without a check. The other two are the PHY's clock
  // source as requested and the request from the LTSM's register.
  val repair_clk_bypass = IO(Input(Bool()))
  val rx_clk_src_settled = IO(Input(Bool()))
  val rx_clk_from_txq_req = IO(Output(Bool()))

  val loc_valid = IO(Input(Bool()))
  val loc_rate = IO(Input(UInt(4.W)))
  val loc_vswing = IO(Input(UInt(5.W)))
  val loc_mode = IO(Input(Bool()))
  val loc_phase = IO(Input(Bool()))
  val loc_module_id = IO(Input(UInt(2.W)))
  val loc_x8 = IO(Input(Bool()))
  val loc_sfes = IO(Input(Bool()))
  val loc_tarr = IO(Input(Bool()))

  val state = IO(Output(UInt(3.W)))
  val done = IO(Output(Bool()))
  val error = IO(Output(Bool()))
  val interop_fail = IO(Output(Bool()))
  val paused = IO(Output(Bool()))
  val pause_resume = IO(Output(Bool()))
  val cal_start = IO(Output(Bool()))
  val lane_reversal = IO(Output(Bool()))

  // What the LTSM reads, for the shared interface properties
  val step = IO(Output(Bool()))
  val stall = IO(Output(Bool()))
  val width_valid = IO(Output(Bool()))
  val adv_phase = IO(Output(Bool()))

  val neg_valid = IO(Output(Bool()))
  val neg_rate = IO(Output(UInt(4.W)))
  val neg_mode = IO(Output(Bool()))
  val neg_phase = IO(Output(Bool()))
  val neg_x8 = IO(Output(Bool()))
  val neg_tarr = IO(Output(Bool()))
  val neg_sfes = IO(Output(Bool()))
  val neg_vswing = IO(Output(UInt(5.W)))
  val neg_bits = IO(Output(UInt(16.W)))

  // MainbandWidth, written as a degrade is applied
  val tx_code = IO(Output(UInt(3.W)))
  val rx_code = IO(Output(UInt(3.W)))

  // Codes that the LTSM receives with it
  val apply_tx_code = IO(Output(UInt(3.W)))
  val apply_rx_code = IO(Output(UInt(3.W)))

  val tx_data_en = IO(Output(UInt(nLanes.W)))
  val tx_clk_en = IO(Output(Bool()))
  val tx_valid_en = IO(Output(Bool()))
  val tx_track_en = IO(Output(Bool()))
  val tx_track_pattern = IO(Output(Bool()))
  val rx_data_en = IO(Output(UInt(nLanes.W)))
  val rx_clk_en = IO(Output(Bool()))
  val rx_valid_en = IO(Output(Bool()))
  val rx_track_en = IO(Output(Bool()))

  // Sideband. Each received message is offered for only one cycle, as
  // LogicalPhy drops what nobody takes.
  val req_tx_valid = IO(Output(Bool()))
  val req_tx_ready = IO(Input(Bool()))
  val req_tx_data = IO(Output(UInt(msgWidth.W)))
  val rsp_tx_valid = IO(Output(Bool()))
  val rsp_tx_ready = IO(Input(Bool()))
  val rsp_tx_data = IO(Output(UInt(msgWidth.W)))
  val rx_valid = IO(Input(Bool()))
  val rx_data = IO(Input(UInt(msgWidth.W)))
  val rx_ready = IO(Output(Bool()))

  // Claim of each half, which the LTSM sees separately
  val rx_req_ready = IO(Output(Bool()))
  val rx_rsp_ready = IO(Output(Bool()))

  // MBInitSM's claims on the pattern writer and reader, and the writer's
  // crossing. Types are CLKREPAIR 0, VALTRAIN 1, PERLANEID 2 and LFSR 3.
  val pw_using = IO(Output(Bool()))
  val pr_using = IO(Output(Bool()))
  val pw_req_valid = IO(Output(Bool()))
  val pw_req_ready = IO(Input(Bool()))
  val pw_req_type = IO(Output(UInt(2.W)))
  val pw_req_burst = IO(Output(Bool()))
  val pw_req_count = IO(Output(UInt(16.W)))
  val pw_complete = IO(Input(Bool()))
  val pw_sending = IO(Input(Bool()))

  // Pattern reader crossing
  val pr_req_valid = IO(Output(Bool()))
  val pr_req_ready = IO(Input(Bool()))
  val pr_req_type = IO(Output(UInt(2.W)))
  val pr_req_aggregate = IO(Output(Bool()))
  val pr_req_threshold = IO(Output(UInt(16.W)))
  val pr_req_consecutive = IO(Output(Bool()))
  val pr_req_burst = IO(Output(Bool()))
  val pr_req_ui = IO(Output(UInt(16.W)))
  val pr_done = IO(Output(Bool()))
  val pr_resp_valid = IO(Input(Bool()))
  val pr_resp_ready = IO(Output(Bool()))
  val pr_resp_lanes = IO(Input(UInt(nLanes.W)))
  val pr_resp_valid_lane = IO(Input(Bool()))
  val pr_verdict_final = IO(Input(Bool()))

  // Transmitter-initiated D2C point test, both halves
  val d2c_tx_start = IO(Output(Bool()))
  val d2c_tx_type = IO(Output(UInt(2.W)))
  val d2c_tx_done = IO(Input(Bool()))
  val d2c_tx_results_valid = IO(Input(Bool()))
  val d2c_tx_results = IO(Input(UInt(nLanes.W)))
  val d2c_tx_valid_pass = IO(Input(Bool()))
  val d2c_tx_cumulative = IO(Input(UInt(2.W)))
  val d2c_data_pattern = IO(Output(UInt(3.W)))
  val d2c_valid_pattern = IO(Output(UInt(3.W)))
  val d2c_clock_phase = IO(Output(UInt(4.W)))
  val d2c_burst_mode = IO(Output(Bool()))
  val d2c_iterations = IO(Output(UInt(16.W)))
  val d2c_idle_count = IO(Output(UInt(16.W)))
  val d2c_burst_count = IO(Output(UInt(16.W)))
  val d2c_threshold = IO(Output(UInt(16.W)))
  val d2c_aggregate = IO(Output(Bool()))
  val d2c_rx_start = IO(Output(Bool()))
  val d2c_rx_type = IO(Output(UInt(2.W)))
  val d2c_rx_detect = IO(Output(Bool()))
  val d2c_rx_done = IO(Input(Bool()))

  withClockAndReset(clk, rst.asAsyncReset) {
    val mbi = Module(new MBInitSM(afe, sb))
    val width = Module(new MainbandWidth)

    mbi.io.fsmCtrl.start := start
    mbi.io.pauseAfterParam := pause_after_param
    mbi.io.mbInitCalDone := cal_done
    mbi.io.targetWidthCode := init_width_code
    mbi.io.repairClkBypass := repair_clk_bypass
    mbi.io.rxClkSrcSettled := rx_clk_src_settled
    rx_clk_from_txq_req := mbi.io.rxClkFromTxQReq

    val loc = mbi.io.localPhySettings
    loc.valid := loc_valid
    loc.bits.maxDataRate := loc_rate
    loc.bits.voltageSwing := loc_vswing
    loc.bits.clockMode := loc_mode
    loc.bits.clockPhase := loc_phase
    loc.bits.moduleId := loc_module_id
    loc.bits.ucieSx8 := loc_x8
    loc.bits.sbFeatExt := loc_sfes
    loc.bits.txAdjRuntime := loc_tarr

    state := mbi.io.currentState.asUInt
    done := mbi.io.fsmCtrl.done
    error := mbi.io.fsmCtrl.error
    interop_fail := mbi.io.interoperableParamsNotFound
    paused := mbi.io.pausedAtParam
    pause_resume := mbi.io.pauseSidebandResume
    cal_start := mbi.io.mbInitCalStart
    lane_reversal := mbi.io.applyLaneReversal
    step := mbi.io.fsmCtrl.substateTransitioning
    stall := mbi.io.fsmCtrl.stallReceived
    width_valid := mbi.io.widthApply.valid
    adv_phase := mbi.io.remoteAdvertisedClockPhase

    val neg = mbi.io.negotiatedPhySettings
    neg_valid := neg.valid
    neg_rate := neg.bits.maxDataRate
    neg_mode := neg.bits.clockMode.asBool
    neg_phase := neg.bits.clockPhase.asBool
    neg_x8 := neg.bits.ucieSx8.asBool
    neg_tarr := neg.bits.txAdjRuntime.asBool
    neg_sfes := neg.bits.sbFeatExt.asBool
    neg_vswing := neg.bits.voltageSwing
    neg_bits := neg.bits.asUInt

    // LinkTrainingSM writes both directions at the same time
    width.io.resetWidth := width_reset
    width.io.hw.txValid := mbi.io.widthApply.valid
    width.io.hw.txCode := mbi.io.widthApply.txCode
    width.io.hw.rxValid := mbi.io.widthApply.valid
    width.io.hw.rxCode := mbi.io.widthApply.rxCode
    tx_code := width.io.txCode
    rx_code := width.io.rxCode
    apply_tx_code := mbi.io.widthApply.txCode
    apply_rx_code := mbi.io.widthApply.rxCode

    val lanes = mbi.io.mbLaneCtrlIo
    tx_data_en := lanes.txDataEn.asUInt
    tx_clk_en := lanes.txClkEn
    tx_valid_en := lanes.txValidEn
    tx_track_en := lanes.txTrackEn
    tx_track_pattern := lanes.txTrackPattern
    rx_data_en := lanes.rxDataEn.asUInt
    rx_clk_en := lanes.rxClkEn
    rx_valid_en := lanes.rxValidEn
    rx_track_en := lanes.rxTrackEn

    req_tx_valid := mbi.io.requesterSbLaneIo.tx.valid
    req_tx_data := mbi.io.requesterSbLaneIo.tx.bits.data
    mbi.io.requesterSbLaneIo.tx.ready := req_tx_ready
    rsp_tx_valid := mbi.io.responderSbLaneIo.tx.valid
    rsp_tx_data := mbi.io.responderSbLaneIo.tx.bits.data
    mbi.io.responderSbLaneIo.tx.ready := rsp_tx_ready
    for (lane <- Seq(mbi.io.requesterSbLaneIo, mbi.io.responderSbLaneIo)) {
      lane.rx.valid := rx_valid
      lane.rx.bits.data := rx_data
    }
    rx_ready := mbi.io.requesterSbLaneIo.rx.ready ||
      mbi.io.responderSbLaneIo.rx.ready
    rx_req_ready := mbi.io.requesterSbLaneIo.rx.ready
    rx_rsp_ready := mbi.io.responderSbLaneIo.rx.ready

    // LTSM connects the engines only to the client that uses them
    val pw = mbi.io.patternWriterIo
    val pwUsing = mbi.io.usingPatternWriter
    pw_using := pwUsing
    pw_req_valid := pw.req.valid && pwUsing
    pw_req_type := pw.req.bits.patternType.asUInt
    pw_req_burst := pw.req.bits.mode.burstMode
    pw_req_count := pw.req.bits.mode.burstCount
    pw.req.ready := pw_req_ready && pwUsing
    pw.resp.complete := pw_complete
    mbi.io.patternSending := pw_sending

    val pr = mbi.io.patternReaderIo
    val prUsing = mbi.io.usingPatternReader
    pr_using := prUsing
    pr_req_valid := pr.req.valid && prUsing
    pr_req_type := pr.req.bits.patternType.asUInt
    pr_req_aggregate := pr.req.bits.comparisonMode === ComparisonMode.AGGREGATE
    pr_req_threshold := pr.req.bits.errorThreshold
    pr_req_consecutive := pr.req.bits.doConsecutiveCount
    pr_req_burst := pr.req.bits.burstMode
    pr_req_ui := pr.req.bits.patternUi
    pr.req.ready := pr_req_ready && prUsing
    pr_done := pr.done && prUsing
    pr_resp_ready := pr.resp.ready && prUsing
    pr.resp.valid := pr_resp_valid
    pr.resp.bits.perLaneStatusBits := pr_resp_lanes.asBools
    pr.resp.bits.aggregateStatus := false.B
    pr.resp.bits.validStatus := pr_resp_valid_lane
    pr.verdictFinal := pr_verdict_final

    val txPt = mbi.io.txPtTestReqInterfaceIo
    d2c_tx_start := txPt.start
    d2c_tx_type := txPt.patternType.asUInt
    txPt.done := d2c_tx_done
    txPt.ptTestResults.valid := d2c_tx_results_valid
    txPt.ptTestResults.bits.lanes :=
      VecInit(d2c_tx_results.asBools.map(_.asUInt))
    txPt.ptTestResults.bits.validPass := d2c_tx_valid_pass
    txPt.ptTestResults.bits.cumulative.valid := d2c_tx_cumulative(1)
    txPt.ptTestResults.bits.cumulative.bits := d2c_tx_cumulative(0)
    val params = txPt.linkTrainingParameters
    d2c_data_pattern := params.dataPattern
    d2c_valid_pattern := params.validPattern
    d2c_clock_phase := params.clockPhase
    d2c_burst_mode := params.patternMode.asBool
    d2c_iterations := params.iterationCount
    d2c_idle_count := params.idleCount
    d2c_burst_count := params.burstCount
    d2c_threshold := params.maxErrorThreshold
    d2c_aggregate := params.comparisonMode.asBool

    val rxPt = mbi.io.txPtTestRespInterfaceIo
    d2c_rx_start := rxPt.start
    d2c_rx_type := rxPt.patternType.asUInt
    d2c_rx_detect := rxPt.detectIterations
    rxPt.done := d2c_rx_done
  }
}

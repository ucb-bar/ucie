package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import chisel3.util.Cat
import chisel3.util.experimental.BoringUtils
import edu.berkeley.cs.uciedigital.config.{AfeParams, SidebandParams}
import edu.berkeley.cs.uciedigital.logphy.{LinkTrainingSM, MainbandWidth}

/** LinkTrainingSM, and taps on the sub-state machines and handshakes that the
  * top-level rules check.
  */
class LinkTrainingSMView(sb: SidebandParams, afe: AfeParams, retryW: Int)
    extends RawModule {
  override def desiredName = "LinkTrainingSMView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  val ltsm = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new LinkTrainingSM(sb, afe, retryW))
  }

  // MainbandWidth below provides the two widths, so they are no ports
  private val widths =
    Set("currLocalTxFunctionalLanes", "currRemoteTxFunctionalLanes")
  for ((name, port) <- ltsm.io.elements.toSeq.reverse if !widths(name)) {
    IO(chiselTypeOf(port)).suggestName(name) <> port
  }

  // Widths that the LTSM writes return from MainbandWidth, as in
  // LogicalPhy, so MBTrainSM sees the real ones
  val width = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new MainbandWidth)
  }
  width.io.resetWidth := ltsm.io.widthReset
  width.io.hw := ltsm.io.widthWrite
  ltsm.io.currLocalTxFunctionalLanes := width.io.txCode
  ltsm.io.currRemoteTxFunctionalLanes := width.io.rxCode

  private def tap[T <: Data](name: String, x: T): Unit = {
    val o = IO(Output(chiselTypeOf(x))).suggestName(name)
    o := BoringUtils.tapAndRead(x)
  }
  private def tapBits(name: String, x: Data): Unit = {
    val o = IO(Output(UInt(x.getWidth.W))).suggestName(name)
    o := BoringUtils.tapAndRead(x).asUInt
  }

  withClockAndReset(clk, rst.asAsyncReset) {
    val sbi = ltsm.sbInitSM.io.fsmCtrl
    tap("sbinit_start", sbi.start)
    tap("sbinit_done", sbi.done)

    // `blackbox.txt` leaves out MBINIT and MBTRAIN, so they can cause any event
    // here
    val mbi = ltsm.mbInitSM.io
    tap("mbinit_start", mbi.fsmCtrl.start)
    tap("mbinit_done", mbi.fsmCtrl.done)
    tap("mbinit_error", mbi.fsmCtrl.error)
    tap("mbinit_step", mbi.fsmCtrl.substateTransitioning)
    tap("mbinit_stall", mbi.fsmCtrl.stallReceived)
    tap("mbinit_paused", mbi.pausedAtParam)
    tapBits("mbinit_state", mbi.currentState)
    tap("mbinit_interop_fail", mbi.interoperableParamsNotFound)
    tap("mbinit_reversal", mbi.applyLaneReversal)
    tap("mbinit_rx_clk_req", mbi.rxClkFromTxQReq)
    tap("mbinit_rx_clk_settled", mbi.rxClkSrcSettled)
    tap("mbinit_width_valid", mbi.widthApply.valid)
    tapBits("mbinit_apply_tx", mbi.widthApply.txCode)
    tapBits("mbinit_apply_rx", mbi.widthApply.rxCode)
    tap("mbinit_negotiated", mbi.negotiatedPhySettings.valid)
    tapBits("mbinit_negotiated_bits", mbi.negotiatedPhySettings.bits)
    tap("mbinit_adv_phase", mbi.remoteAdvertisedClockPhase)
    tap("mbinit_loc_valid", mbi.localPhySettings.valid)
    tapBits("mbinit_loc_bits", mbi.localPhySettings.bits)
    tapBits("mbinit_width_code", mbi.targetWidthCode)
    tap("mbinit_pause", mbi.pauseAfterParam)
    tap("mbinit_resume", mbi.pauseSidebandResume)

    val mbt = ltsm.mbTrainSM.io
    tap("mbtrain_start", mbt.fsmCtrl.start)
    tap("mbtrain_done", mbt.fsmCtrl.done)
    tap("mbtrain_error", mbt.fsmCtrl.error)
    tap("mbtrain_step", mbt.fsmCtrl.substateTransitioning)
    tap("mbtrain_stall", mbt.fsmCtrl.stallReceived)
    tap("mbtrain_paused", mbt.pausedAtValVrefStart)
    tapBits("mbtrain_state", mbt.currentState)
    tap("mbtrain_goto_valid", mbt.goToState.valid)
    tapBits("mbtrain_goto", mbt.goToState.bits)
    tap("mbtrain_clear_retrain", mbt.clearPhyInRetrainFlag)
    tap("mbtrain_tx_width", mbt.txWidthChanged)
    tap("mbtrain_rx_width", mbt.rxWidthChanged)
    tap("mbtrain_freq_valid", mbt.freqSel.valid)
    tap("mbtrain_pll_lock", mbt.pllLock)
    tapBits("mbtrain_freq", mbt.freqSel.bits)
    tap("mbtrain_pause", mbt.pauseAfterValVrefStart)
    tap("mbtrain_resume", mbt.pauseSidebandResume)
    tapBits("mbtrain_local", mbt.currLocalTxFunctionalLanes)
    tapBits("mbtrain_remote", mbt.currRemoteTxFunctionalLanes)
    tapBits("mbtrain_new_local", mbt.newLocalFunctionalLanes)
    tap("mbtrain_lanes_asked", mbt.newLanesAreAsked)
    tap("mbtrain_rx_follows", mbt.rxFollowsTx)
    tapBits("mbtrain_new_remote", mbt.newRemoteFunctionalLanes)
    tapBits("mbtrain_rate", mbt.negotiatedMaxDataRate)
    tap("mbtrain_by8", mbt.interpretBy8Lane)
    tap("mbtrain_sw_valid", mbt.swDegradeTarget.valid)
    tap("mbtrain_sw_degrade", mbt.swDegradeTarget.bits)

    // Our PHYRETRAIN encoding, the remote's, and the one resolved from both
    val rt = ltsm.retrainSbModule.io
    tapBits("retrain_local_enc", rt.requesterLocalRetrainEncoding.bits)
    tap("retrain_remote_valid", rt.responderRemoteRetrainEncoding.valid)
    tapBits("retrain_remote_enc", rt.responderRemoteRetrainEncoding.bits)
    tapBits("retrain_resolved", ltsm.resolvedEncoding)
    tap("mbtrain_req_rx", mbt.requesterSbLaneIo.rx.valid)
    tap("mbtrain_resp_rx", mbt.responderSbLaneIo.rx.valid)
    tap("mbtrain_req_tx_ready", mbt.requesterSbLaneIo.tx.ready)
    tap("mbtrain_resp_tx_ready", mbt.responderSbLaneIo.tx.ready)

    // D2C engines can also cause any event
    val d2c = Seq(
      ltsm.txPtTestRequester.io.sbLaneIo,
      ltsm.txPtTestResponder.io.sbLaneIo,
      ltsm.txEwSweepRequester.io.sbLaneIo,
      ltsm.txEwSweepResponder.io.sbLaneIo,
      ltsm.rxPtTestRequester.io.sbLaneIo,
      ltsm.rxPtTestResponder.io.sbLaneIo,
      ltsm.rxEwSweepRequester.io.sbLaneIo,
      ltsm.rxEwSweepResponder.io.sbLaneIo
    )
    val d2cTx = IO(Output(UInt(d2c.length.W))).suggestName("d2c_tx_valid")
    d2cTx := VecInit(d2c.map(l => BoringUtils.tapAndRead(l.tx.valid))).asUInt
    val d2cRx = IO(Output(UInt(d2c.length.W))).suggestName("d2c_rx_ready")
    d2cRx := VecInit(d2c.map(l => BoringUtils.tapAndRead(l.rx.ready))).asUInt

    // What each module sends on the shared sideband, first the engines, then
    // both halves of MBInitSM and MBTrainSM, and what leaves the LTSM
    val senders = d2c ++ Seq(
      mbi.requesterSbLaneIo,
      mbi.responderSbLaneIo,
      mbt.requesterSbLaneIo,
      mbt.responderSbLaneIo
    )
    val sndValid = IO(Output(UInt(senders.length.W))).suggestName("snd_valid")
    sndValid := VecInit(
      senders.map(l => BoringUtils.tapAndRead(l.tx.valid))
    ).asUInt
    val sndReady = IO(Output(UInt(senders.length.W))).suggestName("snd_ready")
    sndReady := VecInit(
      senders.map(l => BoringUtils.tapAndRead(l.tx.ready))
    ).asUInt
    for ((l, i) <- senders.zipWithIndex)
      tapBits(s"snd_data_$i", l.tx.bits.data)

    // What the same modules receive
    val rcvValid = IO(Output(UInt(senders.length.W))).suggestName("rcv_valid")
    rcvValid := VecInit(
      senders.map(l => BoringUtils.tapAndRead(l.rx.valid))
    ).asUInt
    for ((l, i) <- senders.zipWithIndex)
      tapBits(s"rcv_data_$i", l.rx.bits.data)

    // The other senders, whose RTL is in this target
    val others = Seq(
      ltsm.sbInitSM.io.requesterSbLaneIo,
      ltsm.sbInitSM.io.responderSbLaneIo,
      ltsm.retrainSbModule.io.requesterSbLaneIo,
      ltsm.retrainSbModule.io.responderSbLaneIo,
      ltsm.trainErrorRequester.io.sbLaneIo,
      ltsm.trainErrorResponder.io.sbLaneIo,
      ltsm.runtimeRecal.io.patternSbLaneIo,
      ltsm.runtimeRecal.io.adjustSbLaneIo,
      ltsm.runtimeRecalRequester.io.patternSbLaneIo,
      ltsm.runtimeRecalRequester.io.adjustSbLaneIo
    )
    val othValid = IO(Output(UInt(others.length.W))).suggestName("oth_valid")
    othValid := VecInit(
      others.map(l => BoringUtils.tapAndRead(l.tx.valid))
    ).asUInt
    val othReady = IO(Output(UInt(others.length.W))).suggestName("oth_ready")
    othReady := VecInit(
      others.map(l => BoringUtils.tapAndRead(l.tx.ready))
    ).asUInt
    for ((l, i) <- others.zipWithIndex)
      tapBits(s"oth_data_$i", l.tx.bits.data)

    // Start of each engine in the same order, and `done` of the responders.
    // That of the requesters comes with their results.
    val d2cStart = IO(Output(UInt(8.W))).suggestName("d2c_start")
    d2cStart := VecInit(
      Seq(
        ltsm.txPtTestRequester.io.start,
        ltsm.txPtTestResponder.io.start,
        ltsm.txEwSweepRequester.io.start,
        ltsm.txEwSweepResponder.io.start,
        ltsm.rxPtTestRequester.io.start,
        ltsm.rxPtTestResponder.io.start,
        ltsm.rxEwSweepRequester.io.start,
        ltsm.rxEwSweepResponder.io.start
      ).map(BoringUtils.tapAndRead(_))
    ).asUInt
    val d2cRspDone = IO(Output(UInt(4.W))).suggestName("d2c_rsp_done")
    d2cRspDone := VecInit(
      Seq(
        ltsm.txPtTestResponder.io.done,
        ltsm.txEwSweepResponder.io.done,
        ltsm.rxPtTestResponder.io.done,
        ltsm.rxEwSweepResponder.io.done
      ).map(BoringUtils.tapAndRead(_))
    ).asUInt

    // Engine handshakes of MBTrainSM and MBInitSM, in the order Tx point
    // test, Tx eye sweep, Rx point test, Rx eye sweep
    val mbtReqStart = IO(Output(UInt(4.W))).suggestName("mbtrain_req_start")
    mbtReqStart := VecInit(
      Seq(
        mbt.txPtTestReqIntfIo.start,
        mbt.txEyeSweepReqIntfIo.start,
        mbt.rxPtTestReqIntfIo.start,
        mbt.rxEyeSweepReqIntfIo.start
      ).map(BoringUtils.tapAndRead(_))
    ).asUInt
    val mbtRsp = Seq(
      mbt.txPtTestRespIntfIo.start,
      mbt.txEyeSweepRespIntfIo.start,
      mbt.rxPtTestRespIntfIo.start,
      mbt.rxEyeSweepRespIntfIo.start
    )
    val mbtRspStart = IO(Output(UInt(4.W))).suggestName("mbtrain_rsp_start")
    mbtRspStart := VecInit(mbtRsp.map(s => BoringUtils.tapAndRead(s))).asUInt

    // Whether each engine claims the pattern writer or reader that it uses, in
    // the same order, and MBInitSM's claims
    val d2cUsing = IO(Output(UInt(8.W))).suggestName("d2c_using")
    d2cUsing := VecInit(
      Seq(
        ltsm.txPtTestRequester.io.usingPatternWriter,
        ltsm.txPtTestResponder.io.usingPatternReader,
        ltsm.txEwSweepRequester.io.usingPatternWriter,
        ltsm.txEwSweepResponder.io.usingPatternReader,
        ltsm.rxPtTestRequester.io.usingPatternReader,
        ltsm.rxPtTestResponder.io.usingPatternWriter,
        ltsm.rxEwSweepRequester.io.usingPatternReader,
        ltsm.rxEwSweepResponder.io.usingPatternWriter
      ).map(BoringUtils.tapAndRead(_))
    ).asUInt

    // Claim of each sideband client in the LTSM's order, and those of both
    // halves of MBInitSM and MBTrainSM, which the LTSM routes in their states
    val sbClaims = IO(Output(UInt(ltsm.sidebandClients.length.W)))
      .suggestName("sb_claims")
    sbClaims := VecInit(
      ltsm.sidebandClients.map(c => BoringUtils.tapAndRead(c.rx.ready))
    ).asUInt
    tap("mbinit_req_rx", mbi.requesterSbLaneIo.rx.valid)
    tap("mbinit_resp_rx", mbi.responderSbLaneIo.rx.valid)
    tap("mbinit_req_rx_ready", mbi.requesterSbLaneIo.rx.ready)
    tap("mbinit_rsp_rx_ready", mbi.responderSbLaneIo.rx.ready)
    tap("mbtrain_req_rx_ready", mbt.requesterSbLaneIo.rx.ready)

    // MBTrainSM's own training port, before the LTSM cuts it outside of MBTRAIN
    tap("mbtrain_act_valid", mbt.trainingCtrl.action.valid)
    tap("mbtrain_act_ready", mbt.trainingCtrl.action.ready)
    tap("mbtrain_res_valid", mbt.trainingCtrl.result.valid)
    tap("mbtrain_res_ready", mbt.trainingCtrl.result.ready)

    // Trainer's decision to the Tx eye sweep
    tap("txew_dec_valid", ltsm.txEwSweepRequester.io.decision.valid)
    tap("txew_dec_ready", ltsm.txEwSweepRequester.io.decision.ready)
    tapBits("txew_dec_bits", ltsm.txEwSweepRequester.io.decision.bits)
    tap("mbtrain_rsp_rx_ready", mbt.responderSbLaneIo.rx.ready)
    tap("mbinit_pw_using", mbi.usingPatternWriter)
    tap("mbinit_pr_using", mbi.usingPatternReader)
    tap("mbinit_d2c_req_start", mbi.txPtTestReqInterfaceIo.start)
    tap("mbinit_d2c_rsp_start", mbi.txPtTestRespInterfaceIo.start)

    // The pattern writer's clients, in the LTSM's order
    val pwClients = Seq(
      ltsm.mbInitSM.io.patternWriterIo,
      ltsm.txPtTestRequester.io.patternWriterIo,
      ltsm.txEwSweepRequester.io.patternWriterIo,
      ltsm.rxPtTestResponder.io.patternWriterIo,
      ltsm.rxEwSweepResponder.io.patternWriterIo
    )
    for ((c, i) <- pwClients.zipWithIndex) {
      tap(s"pw_c${i}_valid", c.req.valid)
      tap(s"pw_c${i}_req_ready", c.req.ready)
    }

    // The pattern reader's clients, in the LTSM's order
    val prClients = Seq(
      ltsm.mbInitSM.io.patternReaderIo,
      ltsm.txPtTestResponder.io.patternReaderIo,
      ltsm.txEwSweepResponder.io.patternReaderIo,
      ltsm.rxPtTestRequester.io.patternReaderIo,
      ltsm.rxEwSweepRequester.io.patternReaderIo
    )
    for ((c, i) <- prClients.zipWithIndex) {
      tap(s"pr_c${i}_valid", c.req.valid)
      tap(s"pr_c${i}_req_ready", c.req.ready)
      tap(s"pr_c${i}_resp_ready", c.resp.ready)
    }

    // What the LTSM passes between its blocks. Both sides of a route are packed
    // in the same way, for the rules that a value arrives as sent.
    def packTap(name: String, xs: Data*): Unit = {
      val o = IO(Output(UInt(xs.map(_.getWidth).sum.W))).suggestName(name)
      o := Cat(xs.map(x => BoringUtils.tapAndRead(x).asUInt))
    }

    // Settings and results of each test requester, in the engines' order
    val (e0, e1) = (ltsm.txPtTestRequester.io, ltsm.txEwSweepRequester.io)
    val (e2, e3) = (ltsm.rxPtTestRequester.io, ltsm.rxEwSweepRequester.io)
    val (m0, m1) = (mbt.txPtTestReqIntfIo, mbt.txEyeSweepReqIntfIo)
    val (m2, m3) = (mbt.rxPtTestReqIntfIo, mbt.rxEyeSweepReqIntfIo)
    val i0 = mbi.txPtTestReqInterfaceIo
    packTap("eng_set_0", e0.patternType, e0.linkTrainingParameters)
    packTap("eng_set_1", e1.patternType, e1.linkTrainingParameters)
    packTap("eng_set_2", e2.patternType, e2.linkTrainingParameters)
    packTap("eng_set_3", e3.patternType, e3.linkTrainingParameters)
    packTap("mbt_set_0", m0.patternType, m0.linkTrainingParameters)
    packTap("mbt_set_1", m1.patternType, m1.linkTrainingParameters)
    packTap("mbt_set_2", m2.patternType, m2.linkTrainingParameters)
    packTap("mbt_set_3", m3.patternType, m3.linkTrainingParameters)
    packTap("mbi_set_0", i0.patternType, i0.linkTrainingParameters)
    packTap("eng_out_0", e0.done, e0.txInitPtTestResults)
    packTap("eng_out_1", e1.done, e1.txInitEyeWidthSweepResults)
    packTap("eng_out_2", e2.done, e2.rxInitPtTestLocalResults)
    packTap("eng_out_3", e3.done, e3.rxInitEyeWidthSweepResults)
    packTap("mbt_in_0", m0.done, m0.ptTestResults)
    packTap("mbt_in_1", m1.done, m1.eyeSweepTestResults)
    packTap("mbt_in_2", m2.done, m2.ptTestResults)
    packTap("mbt_in_3", m3.done, m3.eyeSweepTestResults)
    packTap("mbi_in_0", i0.done, i0.ptTestResults)

    // The same for the responders
    val (r0, r1) = (ltsm.txPtTestResponder.io, ltsm.txEwSweepResponder.io)
    val (r2, r3) = (ltsm.rxPtTestResponder.io, ltsm.rxEwSweepResponder.io)
    val (n0, n1) = (mbt.txPtTestRespIntfIo, mbt.txEyeSweepRespIntfIo)
    val (n2, n3) = (mbt.rxPtTestRespIntfIo, mbt.rxEyeSweepRespIntfIo)
    val k0 = mbi.txPtTestRespInterfaceIo
    packTap("eng_rsp_type_0", r0.patternType)
    packTap("eng_rsp_type_1", r1.patternType)
    packTap("eng_rsp_type_2", r2.patternType)
    packTap("eng_rsp_type_3", r3.patternType)
    packTap("mbt_rsp_type_0", n0.patternType)
    packTap("mbt_rsp_type_1", n1.patternType)
    packTap("mbt_rsp_type_2", n2.patternType)
    packTap("mbt_rsp_type_3", n3.patternType)
    packTap("mbi_rsp_type_0", k0.patternType)

    // Engine that receives a test holds the Trainer's tuning, and one that
    // sends results counts them on the Lanes in use
    packTap("eng_rx_hold", e2.rxHold, e3.rxHold, r0.rxHold, r1.rxHold)
    packTap("rsp0_lane_mask", r0.rxLaneMask)
    packTap("rsp1_lane_mask", r1.rxLaneMask)
    packTap("req3_lane_mask", e3.rxLaneMask)

    // How the Tx point test counts in REPAIRMB
    packTap("rsp0_detect", r0.detectIterations)
    packTap("mbt_rsp_done", n0.done)
    packTap("mbi_rsp_done", k0.done)
    packTap("eng_remote_res", r3.rxEyeWidthSweepRemoteResults)
    packTap("mbt_remote_res", n3.remoteEyeSweepTestResults)

    // Ports of the pattern engines and of each client
    packTap("pw_port_req", ltsm.io.patternWriterIo.req.bits)
    for ((c, i) <- pwClients.zipWithIndex) {
      packTap(s"pw_c${i}_req", c.req.bits)
      packTap(s"pw_c${i}_complete", c.resp.complete)
    }
    packTap("pr_port_req", ltsm.io.patternReaderIo.req.bits)
    packTap(
      "pr_port_rsp",
      ltsm.io.patternReaderIo.resp.valid,
      ltsm.io.patternReaderIo.resp.bits,
      ltsm.io.patternReaderIo.verdictFinal
    )
    for ((c, i) <- prClients.zipWithIndex) {
      packTap(s"pr_c${i}_req", c.req.bits)
      packTap(s"pr_c${i}_rsp", c.resp.valid, c.resp.bits, c.verdictFinal)
      packTap(s"pr_c${i}_done", c.done)
    }

    // Trainer's port, and the sides of MBTrainSM and the engines
    val trn = ltsm.io.phyTrainIo
    packTap("trn_act", trn.action.bits)
    packTap("mbt_act", mbt.trainingCtrl.action.bits)
    packTap("trn_res", trn.result.bits)
    packTap("mbt_res", mbt.trainingCtrl.result.bits)
    packTap("trn_rem", trn.remoteResult.bits)
    packTap("mbt_rem", mbt.trainingCtrl.remoteResult.bits)
    tap("mbt_rem_valid", mbt.trainingCtrl.remoteResult.valid)
    tap("mbt_rem_ready", mbt.trainingCtrl.remoteResult.ready)
    packTap("trn_edges", trn.eyeEdges)
    packTap("rxew_edges", r3.localEyeEdges)
    packTap("port_remote_edges", ltsm.io.remoteEyeEdges)
    packTap("rxew_remote_edges", e3.remoteEyeEdges)
    packTap("trn_phase", trn.txClockPhase.req, trn.txClockPhase.done)
    packTap("rxpt_phase", r2.txClockPhase.req, r2.txClockPhase.done)
    tap("rxew_dec_valid", r3.decision.valid)
    tap("rxew_dec_ready", r3.decision.ready)
    packTap("rxew_dec_bits", r3.decision.bits)
    tap("mbt_link_test_tried", mbt.clearRuntimeLinkCtrlBusyBit)

    // Values that only pass through the LTSM, at its ports and at the blocks
    // that make or take them
    packTap(
      "pass_out_port",
      ltsm.io.rxRecalStatus,
      ltsm.io.phyCtrlIo.doElectricalIdleRx,
      ltsm.io.phyCtrlIo.doElectricalIdleTx
    )
    packTap(
      "pass_out_src",
      ltsm.runtimeRecalRequester.io.status,
      mbt.doElectricalIdleRx,
      mbt.doElectricalIdleTx
    )
    packTap(
      "pass_in_port",
      ltsm.io.maxErrorThresholdPerLane,
      ltsm.io.changeInRuntimeLinkCtrlRegsDetected,
      ltsm.io.phyTrainIo.mbInitCalDone
    )
    packTap(
      "pass_in_dst",
      mbt.maxErrorThresholdPerLane,
      mbt.changeInRuntimeLinkCtrlRegs,
      mbi.mbInitCalDone
    )

    // Lane enables at the pins, and as each training state machine requests
    // them
    val pins = ltsm.io.mbCtrlIo
    for (
      (n, l) <- Seq(
        ("pin", pins),
        ("mbi", mbi.mbLaneCtrlIo),
        ("mbt", mbt.mbLaneCtrlIo)
      )
    ) {
      packTap(s"${n}_tx_data_en", l.txDataEn)
      packTap(s"${n}_rx_data_en", l.rxDataEn)
      packTap(
        s"${n}_lane_ctl",
        l.txClkEn,
        l.txValidEn,
        l.txTrackEn,
        l.txTrackPattern,
        l.rxClkEn,
        l.rxValidEn,
        l.rxTrackEn
      )
    }

    tap("te_send_req", ltsm.trainErrorRequester.io.sendReq)
    tap("te_req_done", ltsm.trainErrorRequester.io.done)
    tap("te_remote", ltsm.trainErrorResponder.io.remoteRequestingTrainError)
    tap("te_wake", ltsm.trainErrorResponder.io.wakeUp)
    tap("sb_raw_parity_error", ltsm.io.sbRawParityError)
    tap("sb_init_parity_error", ltsm.sbInitSM.io.parityError)
    tap("sb_raw_route_error", ltsm.io.sbRawRouteError)
    tap("sb_init_route_error", ltsm.sbInitSM.io.routeError)
    tap("te_send_resp", ltsm.trainErrorResponder.io.sendResp)
    tap("te_resp_done", ltsm.trainErrorResponder.io.done)

    val prt = ltsm.retrainSbModule.io
    tap("prt_start", prt.startPhyRetrainMsgExch)
    tap("prt_done", prt.done)
    tap("prt_req_rx_valid", prt.requesterSbLaneIo.rx.valid)
    tap("prt_rsp_rx_valid", prt.responderSbLaneIo.rx.valid)
    tap("prt_resolved", ltsm.resolvedEncoding)
    tap("phy_in_retrain", ltsm.phyInRetrain)
    tap("sub_reset", ltsm.ltsmInReset)
    tap("mbi_pattern_sending", ltsm.mbInitSM.io.patternSending)

    // Reset of each block that is left out, first the engines
    val leftOut = Seq(
      ltsm.txPtTestRequester,
      ltsm.txPtTestResponder,
      ltsm.txEwSweepRequester,
      ltsm.txEwSweepResponder,
      ltsm.rxPtTestRequester,
      ltsm.rxPtTestResponder,
      ltsm.rxEwSweepRequester,
      ltsm.rxEwSweepResponder,
      ltsm.mbInitSM,
      ltsm.mbTrainSM
    )
    val outReset = IO(Output(UInt(leftOut.length.W)))
      .suggestName("left_out_reset")
    outReset := VecInit(
      leftOut.map(m => BoringUtils.tapAndRead(m.reset).asBool)
    ).asUInt
    tap("recal_in_active", ltsm.runtimeRecal.io.inActive)
    tap("rq_in_active", ltsm.runtimeRecalRequester.io.inActive)
    tap("rq_tarr", ltsm.runtimeRecalRequester.io.tarr)
  }
}

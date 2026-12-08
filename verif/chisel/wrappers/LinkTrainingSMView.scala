/*
  LinkTrainingSM with every port flattened, plus taps on the sub-state
  machines and handshakes that the top-level rules check
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import chisel3.util.experimental.BoringUtils
import edu.berkeley.cs.uciedigital.logphy.{
  AfeParams,
  LinkTrainingSM,
  MainbandWidth
}
import edu.berkeley.cs.uciedigital.sideband.SidebandParams

class LinkTrainingSMView(sb: SidebandParams, afe: AfeParams, retryW: Int)
    extends RawModule {
  override def desiredName = "LinkTrainingSMView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  val ltsm = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new LinkTrainingSM(sb, afe, retryW))
  }
  val p = FlatIO(chiselTypeOf(ltsm.io))
  p <> ltsm.io

  // The widths the LTSM writes are read back from MainbandWidth, as in
  // LogicalPhy, so what MBTrainSM sees of them is the real pair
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

    // MBINIT and MBTRAIN are event sources here, left out by blackbox.txt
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
    tap("mbinit_width_valid", mbi.widthApply.valid)
    tapBits("mbinit_apply_tx", mbi.widthApply.txCode)
    tapBits("mbinit_apply_rx", mbi.widthApply.rxCode)
    tap("mbinit_neg_x8", mbi.negotiatedPhySettings.bits.ucieSx8)
    tap("mbinit_negotiated", mbi.negotiatedPhySettings.valid)
    tapBits("mbinit_negotiated_bits", mbi.negotiatedPhySettings.bits)
    tap("mbinit_adv_phase", mbi.remoteAdvertisedClockPhase)
    tap("mbinit_loc_rate", mbi.localPhySettings.bits.maxDataRate)
    tap("mbinit_loc_sfes", mbi.localPhySettings.bits.sbFeatExt)
    tap("mbinit_neg_rate", mbi.negotiatedPhySettings.bits.maxDataRate)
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
    tap("mbtrain_pause", mbt.pauseAfterValVrefStart)
    tap("mbtrain_resume", mbt.pauseSidebandResume)
    tapBits("mbtrain_local", mbt.currLocalTxFunctionalLanes)
    tapBits("mbtrain_remote", mbt.currRemoteTxFunctionalLanes)
    tapBits("mbtrain_new_local", mbt.newLocalFunctionalLanes)
    tapBits("mbtrain_new_remote", mbt.newRemoteFunctionalLanes)
    tapBits("mbtrain_rate", mbt.negotiatedMaxDataRate)
    tap("mbtrain_by8", mbt.interpretBy8Lane)
    tap("mbtrain_sw_valid", mbt.swDegradeTarget.valid)
    tap("mbtrain_sw_degrade", mbt.swDegradeTarget.bits)

    // The PHYRETRAIN encodings, the one our req carries, the remote's and
    // the one resolved from the two
    val rt = ltsm.retrainSbModule.io
    tapBits("retrain_local_enc", rt.requesterLocalRetrainEncoding.bits)
    tap("retrain_remote_valid", rt.responderRemoteRetrainEncoding.valid)
    tapBits("retrain_remote_enc", rt.responderRemoteRetrainEncoding.bits)
    tapBits("retrain_resolved", ltsm.resolvedEncoding)
    tap("mbtrain_req_rx", mbt.requesterSbLaneIo.rx.valid)
    tap("mbtrain_resp_rx", mbt.responderSbLaneIo.rx.valid)
    tap("mbtrain_req_tx_ready", mbt.requesterSbLaneIo.tx.ready)
    tap("mbtrain_resp_tx_ready", mbt.responderSbLaneIo.tx.ready)

    // The D2C engines are event sources too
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
    // Each engine's start and done, in the same order
    val d2cEng = Seq(
      (ltsm.txPtTestRequester.io.start, ltsm.txPtTestRequester.io.done),
      (ltsm.txPtTestResponder.io.start, ltsm.txPtTestResponder.io.done),
      (ltsm.txEwSweepRequester.io.start, ltsm.txEwSweepRequester.io.done),
      (ltsm.txEwSweepResponder.io.start, ltsm.txEwSweepResponder.io.done),
      (ltsm.rxPtTestRequester.io.start, ltsm.rxPtTestRequester.io.done),
      (ltsm.rxPtTestResponder.io.start, ltsm.rxPtTestResponder.io.done),
      (ltsm.rxEwSweepRequester.io.start, ltsm.rxEwSweepRequester.io.done),
      (ltsm.rxEwSweepResponder.io.start, ltsm.rxEwSweepResponder.io.done)
    )
    val d2cStart = IO(Output(UInt(8.W))).suggestName("d2c_start")
    d2cStart := VecInit(d2cEng.map(e => BoringUtils.tapAndRead(e._1))).asUInt
    val d2cDone = IO(Output(UInt(8.W))).suggestName("d2c_done")
    d2cDone := VecInit(d2cEng.map(e => BoringUtils.tapAndRead(e._2))).asUInt

    // The engine handshakes MBTrainSM and MBInitSM see, in the order Tx point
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
    val mbtReqDone = IO(Output(UInt(4.W))).suggestName("mbtrain_req_done")
    mbtReqDone := VecInit(
      Seq(
        mbt.txPtTestReqIntfIo.done,
        mbt.txEyeSweepReqIntfIo.done,
        mbt.rxPtTestReqIntfIo.done,
        mbt.rxEyeSweepReqIntfIo.done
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
    // Each engine's claim on the pattern writer or reader, whichever it
    // drives, in the same order, and MBInitSM's own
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
    // Each sideband client's claim in the LTSM's order, and the halves of
    // MBInitSM and MBTrainSM, which the LTSM routes in their states
    val sbClaims = IO(Output(UInt(ltsm.sidebandClients.length.W)))
      .suggestName("sb_claims")
    sbClaims := VecInit(
      ltsm.sidebandClients.map(c => BoringUtils.tapAndRead(c.rx.ready))
    ).asUInt
    tap("mbinit_req_rx_ready", mbi.requesterSbLaneIo.rx.ready)
    tap("mbinit_rsp_rx_ready", mbi.responderSbLaneIo.rx.ready)
    tap("mbtrain_req_rx_ready", mbt.requesterSbLaneIo.rx.ready)
    // MBTrainSM's own training port, before the LTSM cuts it outside MBTRAIN
    tap("mbtrain_act_valid", mbt.trainingCtrl.action.valid)
    tap("mbtrain_act_ready", mbt.trainingCtrl.action.ready)
    tapBits("mbtrain_act_kind", mbt.trainingCtrl.action.bits.kind)
    tapBits("mbtrain_act_test", mbt.trainingCtrl.action.bits.testKind)
    tap("mbtrain_res_valid", mbt.trainingCtrl.result.valid)
    tap("mbtrain_res_ready", mbt.trainingCtrl.result.ready)
    // The requesters' results as MBTrainSM sees them and as the engines give
    // them, in the same order, and the Trainer's decision to the Tx eye sweep
    val mbtReqRes = IO(Output(UInt(4.W))).suggestName("mbtrain_req_res")
    mbtReqRes := VecInit(
      Seq(
        mbt.txPtTestReqIntfIo.ptTestResults.valid,
        mbt.txEyeSweepReqIntfIo.eyeSweepTestResults.valid,
        mbt.rxPtTestReqIntfIo.ptTestResults.valid,
        mbt.rxEyeSweepReqIntfIo.eyeSweepTestResults.valid
      ).map(BoringUtils.tapAndRead(_))
    ).asUInt
    val d2cReqRes = IO(Output(UInt(4.W))).suggestName("d2c_req_res")
    d2cReqRes := VecInit(
      Seq(
        ltsm.txPtTestRequester.io.txInitPtTestResults.valid,
        ltsm.txEwSweepRequester.io.txInitEyeWidthSweepResults.valid,
        ltsm.rxPtTestRequester.io.rxInitPtTestLocalResults.valid,
        ltsm.rxEwSweepRequester.io.rxInitEyeWidthSweepResults.valid
      ).map(BoringUtils.tapAndRead(_))
    ).asUInt
    tap("txew_dec_valid", ltsm.txEwSweepRequester.io.decision.valid)
    tap("txew_dec_ready", ltsm.txEwSweepRequester.io.decision.ready)
    tapBits("txew_dec_bits", ltsm.txEwSweepRequester.io.decision.bits)
    tap("mbtrain_rsp_rx_ready", mbt.responderSbLaneIo.rx.ready)
    tap("mbinit_pw_using", mbi.usingPatternWriter)
    tap("mbinit_pr_using", mbi.usingPatternReader)
    tap("mbinit_d2c_req_start", mbi.txPtTestReqInterfaceIo.start)
    tap("mbinit_d2c_req_done", mbi.txPtTestReqInterfaceIo.done)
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
      tapBits(s"pr_c${i}_type", c.req.bits.patternType)
      // ComparisonMode.AGGREGATE is 1
      tapBits(s"pr_c${i}_aggregate", c.req.bits.comparisonMode)
      tap(s"pr_c${i}_consecutive", c.req.bits.doConsecutiveCount)
      tap(s"pr_c${i}_req_ready", c.req.ready)
      tap(s"pr_c${i}_resp_valid", c.resp.valid)
      tap(s"pr_c${i}_resp_ready", c.resp.ready)
    }

    tap("te_send_req", ltsm.trainErrorRequester.io.sendReq)
    tap("te_req_done", ltsm.trainErrorRequester.io.done)
    tap("te_remote", ltsm.trainErrorResponder.io.remoteRequestingTrainError)
    tap("te_wake", ltsm.trainErrorResponder.io.wakeUp)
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
    tap("recal_in_active", ltsm.runtimeRecal.io.inActive)
    tap("rq_in_active", ltsm.runtimeRecalRequester.io.inActive)
    tap("rq_tarr", ltsm.runtimeRecalRequester.io.tarr)
  }
}

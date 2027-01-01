package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import chisel3.util.Cat
import chisel3.util.experimental.BoringUtils
import edu.berkeley.cs.uciedigital.config.{
  AfeParams,
  RdiParams,
  SidebandParams,
  SidebandPriorityQueueDepths
}
import edu.berkeley.cs.uciedigital.logphy.LogicalPhy

/** LogicalPhy as on the chip, with its clocks tied together as in the domain
  * targets, and taps on the ports of its blocks. `blackbox.txt` leaves those
  * blocks out, so only the logic between them is checked.
  */
class LogicalPhyView(
    afe: AfeParams,
    rdiParams: RdiParams,
    sb: SidebandParams,
    retryW: Int,
    queueDepths: SidebandPriorityQueueDepths
) extends RawModule {
  override def desiredName = "LogicalPhyView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // Asynchronous, as the implicit reset of UcieTL
  val lp = withClockAndReset(clk, rst.asAsyncReset) {
    Module(
      new LogicalPhy(
        afeParams = afe,
        sbParams = sb,
        rdiParams = rdiParams,
        retryW = retryW,
        queueDepths = queueDepths,
        separateDivClocks = true
      )
    )
  }
  val rdi = FlatIO(chiselTypeOf(lp.io.rdi))
  rdi <> lp.io.rdi
  val ctrl = FlatIO(chiselTypeOf(lp.io.ctrl))
  ctrl <> lp.io.ctrl
  val status = FlatIO(chiselTypeOf(lp.io.status))
  status <> lp.io.status
  val analog = FlatIO(chiselTypeOf(lp.io.analog))
  analog <> lp.io.analog
  val hwTuner = FlatIO(chiselTypeOf(lp.io.hwTuner))
  hwTuner <> lp.io.hwTuner
  val rxDrop = IO(Output(Bool()))
  rxDrop := lp.io.rxDrop

  lp.io.clkRst.txDivClk := clk
  lp.io.clkRst.rxDivClk := clk
  lp.io.clkRst.txDivRst := rst
  lp.io.clkRst.rxDivRst := rst

  private def tap[T <: Data](name: String, x: T): Unit = {
    val o = IO(Output(chiselTypeOf(x))).suggestName(name)
    o := BoringUtils.tapAndRead(x)
  }
  private def tapBits(name: String, x: Data): Unit = {
    val o = IO(Output(UInt(x.getWidth.W))).suggestName(name)
    o := BoringUtils.tapAndRead(x).asUInt
  }

  // Both ends of a set of wires, each as one word, so the checker can compare
  // them
  private def pair(name: String, a: Seq[Data], b: Seq[Data]): Unit = {
    require(a.length == b.length, name)
    a.zip(b).foreach { case (x, y) =>
      require(x.getWidth == y.getWidth, s"$name ${x} ${y}")
    }
    for ((side, xs) <- Seq("a" -> a, "b" -> b)) {
      val v = Cat(xs.map(x => BoringUtils.tapAndRead(x).asUInt))
      val o = IO(Output(UInt(v.getWidth.W))).suggestName(s"cx_${name}_$side")
      o := v
    }
  }

  // Tap for every field of a bundle
  private def tapAll(prefix: String, r: Record): Unit =
    r.elements.foreach { case (n, d) => tapBits(s"${prefix}_$n", d) }

  withClockAndReset(clk, rst) {
    val lt = lp.ltsm.io
    tapBits("lt_state", lt.ltState)
    tap("lt_recal", lt.recalInProgress)
    tap("lt_sideband_down", lt.sidebandDown)
    tap("lt_given_up", lt.givenUp)
    tap("lt_force_link_error", lt.forceRdiLinkError)
    tap("lt_timed_out", lt.trainingTimedout)
    tapBits("lt_tx_data_en", lt.mbCtrlIo.txDataEn)
    tap("lt_tx_track_en", lt.mbCtrlIo.txTrackEn)
    tap("lt_rx_track_en", lt.mbCtrlIo.rxTrackEn)
    tapBits("lt_local_lanes", lt.localTxFunctionalLanes)
    tapBits("lt_remote_lanes", lt.remoteTxFunctionalLanes)
    tap("lt_by8", lt.negotiatedBy8)

    // Software's control of the recalibration of our Receiver, and its status
    tapBits("lt_rq_ctrl", lt.rxRecalCtrl)
    tapBits("lt_rq_status", lt.rxRecalStatus)

    // Link widths decoded from both Lane maps, and the Active in which they
    // are checked
    tapBits("lp_tx_link_width", lp.txLinkWidth)
    tapBits("lp_rx_link_width", lp.rxLinkWidth)
    tap("lp_mainband_active", lp.mainbandActive)

    val tx = lp.mainbandTx.io.ctrl
    tap("tx_continuous", tx.continuous)

    val rx = lp.mainbandRx.io
    tap("rx_pl_error", rx.rdi.plError)
    tap("rx_pl_valid", rx.rdi.plValid)

    tap("sb_fatal", lp.sidebandFatalEvent)

    val rc = lp.rdiController.io
    tapBits("rc_state_sts", rc.rdi.plStateSts)

    // Sideband packets for the LTSM and for RDI, and which ones each takes
    tap("lt_sb_rx_valid", lt.sbLaneIo.rx.valid)
    tap("lt_sb_rx_ready", lt.sbLaneIo.rx.ready)
    tap("lt_sb_rx_data", lt.sbLaneIo.rx.bits.data)
    tap("rc_sb_rx_valid", rc.sbLaneIo.rx.valid)
    tap("rc_sb_rx_ready", rc.sbLaneIo.rx.ready)
    tap("rc_sb_rx_data", rc.sbLaneIo.rx.bits.data)
    tap("lp_sb_ready_ltsm", lp.sidebandRxReadyLtsm)
    tap("lp_sb_ready_rdi", lp.sidebandRxReadyRdi)

    // ========================================================================
    // Wires between the blocks, each pair the same signals at both ends
    // ========================================================================
    val c = lp.io.ctrl
    val trn = lp.trainer.io
    val sw = trn.sw
    val tc = c.trainerCtrl
    val ts = c.trainerStatus
    val st = lp.io.status
    val an = lp.io.analog.phy
    val lc = lt.mbCtrlIo
    val sbc = lp.logPhySidebandChannel.io

    // Software's controls into the LTSM, and its two answers back
    pair(
      "lt_ctrl",
      Seq(
        c.pwrGood,
        c.retryTrainingAmt,
        c.localPhyParamSettings,
        c.linkTrainingParameters,
        c.swStartLinkTraining,
        c.phyInitControl,
        c.resumeTrainingPending,
        c.linkOpParamOverride,
        c.remoteRxTerminated,
        c.maxErrorThresholdPerLane,
        c.changeInRuntimeLinkCtrlRegsDetected,
        c.runtimeLinkCtrlBusyBit,
        c.runtimeRequestForRepair,
        c.runtimeLaneRepairId,
        c.injectStuckAt,
        c.targetWidthCode,
        tc.timeoutCycles,
        lt.trainingPaused,
        lt.resumeTrainingDone
      ),
      Seq(
        lt.pwrGood,
        lt.retryTrainingAmt,
        lt.localPhyParamSettings,
        lt.linkTrainingParameters,
        lt.swStartLinkTraining,
        lt.phyInitControl,
        lt.resumeTrainingPending,
        lt.linkOpParamOverride,
        lt.remoteRxTerminated,
        lt.maxErrorThresholdPerLane,
        lt.changeInRuntimeLinkCtrlRegsDetected,
        lt.runtimeLinkCtrlBusyBit,
        lt.runtimeRequestForRepair,
        lt.runtimeLaneRepairId,
        lt.injectStuckAt,
        lt.initWidthCode,
        lt.residencyTimeout,
        c.trainingPaused,
        c.resumeTrainingDone
      )
    )

    // Timers from software, each at the block that measures the time
    val tm = c.timers
    pair(
      "timers",
      Seq(
        tm.handshakeTimeout,
        tm.resetMin,
        tm.handshakeTimeout,
        tm.linkErrorMin
      ),
      Seq(
        lt.handshakeTimeout,
        lt.resetMin,
        rc.handshakeTimeout,
        rc.linkErrorMin
      )
    )

    // The LTSM's status as software reads it
    pair(
      "lt_status",
      Seq(
        st.ltState,
        st.currentState,
        st.trainingTimedout,
        st.clearRuntimeLinkCtrlBusyBit,
        st.fatalTrainingError,
        st.fatalIsTimeout,
        st.negotiatedPhyParamSettings,
        st.freqSel,
        st.doLaneReversal,
        st.rxLaneMask,
        st.remoteClockPhase,
        st.remoteLinkErrorRequest
      ),
      Seq(
        lt.ltState,
        lt.currentState,
        lt.trainingTimedout,
        lt.clearRuntimeLinkCtrlBusyBit,
        lt.fatalTrainingError,
        lt.fatalIsTimeout,
        lt.negotiatedPhyParamSettings,
        lt.phyCtrlIo.freqSel,
        lt.doLaneReversal,
        lt.rxLaneMask,
        lt.remoteAdvertisedClockPhase,
        lp.rdiController.io.remoteLinkErrorRequest
      )
    )

    // The PHY's controls as the LTSM and software set them
    pair(
      "phy",
      Seq(
        an.lanes.sbTxDataEn,
        an.lanes.sbTxClkEn,
        an.lanes.sbRxDataEn,
        an.lanes.sbRxClkEn,
        an.freqSel,
        an.freqReq,
        an.txEqEnable,
        lt.phyCtrlIo.pllLock,
        lt.phyCtrlIo.freqAck
      ),
      Seq(
        lt.sbCtrlIo.txEn,
        lt.sbCtrlIo.txEn,
        lt.sbCtrlIo.rxEn,
        lt.sbCtrlIo.rxEn,
        lt.phyCtrlIo.freqSel,
        lt.phyCtrlIo.freqReq,
        c.txEqEnable,
        an.pllLock,
        an.freqAck
      )
    )

    // Those that a flop drives
    pair(
      "phy_flop",
      Seq(
        an.lanes.mbTxDataEn,
        an.lanes.mbTxClkEn,
        an.lanes.mbTxValidEn,
        an.lanes.mbTxTrackEn,
        an.lanes.mbRxDataEn,
        an.lanes.mbRxClkEn,
        an.lanes.mbRxValidEn,
        an.lanes.mbRxTrackEn,
        an.doElectricalIdleTx,
        an.doElectricalIdleRx,
        an.rxTermEnable
      ),
      Seq(
        lc.txDataEn,
        lc.txClkEn,
        lc.txValidEn,
        lc.txTrackEn,
        lc.rxDataEn,
        lc.rxClkEn,
        lc.rxValidEn,
        lc.rxTrackEn,
        lt.phyCtrlIo.doElectricalIdleTx,
        lt.phyCtrlIo.doElectricalIdleRx,
        c.rxTermEnable
      )
    )

    // The trainer, its LTSM side, software's side and the hardware tuner's
    pair("trn_lt", Seq(trn.phyTrainIo), Seq(lt.phyTrainIo))
    pair(
      "trn_sw_in",
      Seq(
        trn.swJobsEn,
        trn.hwFullRate,
        trn.autoFinishEn,
        trn.finishWatermark,
        sw.job.valid,
        sw.job.bits,
        sw.finish,
        sw.abort,
        sw.repeat,
        sw.fail,
        sw.phaseDone,
        sw.calDone,
        sw.ourEdges,
        sw.result.ready
      ),
      Seq(
        tc.swJobsEn,
        tc.hwFullRate,
        tc.autoFinishEn,
        tc.finishWatermark,
        tc.job.valid,
        tc.job.bits,
        tc.finish,
        tc.abort,
        tc.repeat,
        tc.fail,
        tc.phaseDone,
        tc.swCalDone,
        tc.ourEdges,
        tc.fifoPop
      )
    )
    pair(
      "trn_sw_out",
      Seq(
        ts.jobBusy,
        ts.swActive,
        ts.phaseReq,
        ts.txHold,
        ts.rxHold,
        ts.waitingForJob,
        ts.sweepWaiting,
        ts.refused,
        ts.overflow,
        ts.calPending,
        ts.fifoLevel,
        ts.substate,
        ts.residencyLeft,
        ts.remoteEdges,
        ts.remoteSwing,
        ts.result.valid,
        ts.result.bits
      ),
      Seq(
        sw.jobBusy,
        trn.swActive,
        sw.phaseReq,
        sw.txHold,
        sw.rxHold,
        sw.waitingForJob,
        sw.sweepWaiting,
        sw.refused,
        sw.overflow,
        sw.calPending,
        sw.fifoLevel,
        sw.substate,
        sw.residencyLeft,
        sw.remoteEdges,
        sw.remoteSwing,
        sw.result.valid,
        sw.result.bits
      )
    )
    pair("trn_hw", Seq(lp.io.hwTuner), Seq(trn.hw))

    // Trainer takes a job by accepting it
    tap("trn_job_valid", sw.job.valid)
    tap("trn_job_ready", sw.job.ready)
    pair(
      "trn_remote",
      Seq(trn.remote.edges, trn.remote.swing.valid, trn.remote.swing.bits),
      Seq(
        lt.remoteEyeEdges,
        lt.negotiatedPhyParamSettings.valid,
        lt.negotiatedPhyParamSettings.bits.voltageSwing
      )
    )

    // The pattern hosts between the LTSM and the divided domains
    pair(
      "pat",
      Seq(
        lp.patternWriterCross.io.engine,
        lp.patternReaderCross.io.engine,
        lp.mainbandTx.io.patternCross,
        lp.mainbandRx.io.patternCross,
        lt.patternStopping,
        lt.patternSending
      ),
      Seq(
        lt.patternWriterIo,
        lt.patternReaderIo,
        lp.patternWriterCross.io.cross,
        lp.patternReaderCross.io.cross,
        lp.patternWriterCross.io.stopping,
        lp.patternWriterCross.io.sending
      )
    )
    tap("pw_ltsm_in_reset", lp.patternWriterCross.io.ltsmInReset)
    tap("pw_stop", lp.patternWriterCross.io.cross.stop)
    tap("pw_stopped", lp.patternWriterCross.io.cross.stopped)
    tap("pw_stopping", lp.patternWriterCross.io.stopping)
    tap("pw_req_valid", lp.patternWriterCross.io.engine.req.valid)
    tap("pr_ltsm_in_reset", lp.patternReaderCross.io.ltsmInReset)
    tap("pr_words_in_phy", lp.patternReaderCross.io.wordsInPhy)

    // The mainband's RDI pins and its Lanes
    val mtx = lp.mainbandTx.io
    val mrx = lp.mainbandRx.io
    val rdiIo = lp.io.rdi
    pair(
      "mb",
      Seq(
        mtx.rdi.lpIrdy,
        mtx.rdi.lpValid,
        mtx.rdi.lpData,
        rdiIo.plTrdy,
        rdiIo.plData,
        lp.io.analog.mainband.tx,
        mrx.analogRx
      ),
      Seq(
        rdiIo.lpIrdy,
        rdiIo.lpValid,
        rdiIo.lpData,
        mtx.rdi.plTrdy,
        mrx.rdi.plData,
        mtx.analogTx,
        lp.io.analog.mainband.rx
      )
    )

    // The RDI controller's pins and its LTSM side
    val rc2 = lp.rdiController.io
    pair(
      "rdi",
      Seq(
        rc2.rdi.lpStateReq,
        rc2.rdi.lpWakeReq,
        rc2.rdi.lpClkAck,
        rc2.ltsmState,
        rc2.sidebandDown,
        rc2.doRdiBringup,
        rc2.trainingTimeout,
        rc2.linkErrorHold,
        rdiIo.plInbandPres,
        rdiIo.plClkReq,
        rdiIo.plWakeAck,
        lt.rdi.plStateSts,
        lt.rdi.lpStateReq,
        rc2.cfgSidebandActive
      ),
      Seq(
        rdiIo.lpStateReq,
        rdiIo.lpWakeReq,
        rdiIo.lpClkAck,
        lt.ltState,
        lt.sidebandDown,
        lt.rdi.doRdiBringup,
        lt.trainingTimedout,
        rdiIo.lpLinkError,
        rc2.rdi.plInbandPres,
        rc2.rdi.plClkReq,
        rc2.rdi.plWakeAck,
        rc2.rdi.plStateSts,
        rdiIo.lpStateReq,
        sbc.rdi.activity
      )
    )

    // The sideband channel's RDI side, its Link side and the LTSM's control
    pair(
      "sb",
      Seq(
        sbc.rdi.in.valid,
        sbc.rdi.in.bits,
        sbc.rdi.txCreditReturn,
        rdiIo.plCfg,
        rdiIo.plCfgVld,
        rdiIo.plCfgCrd,
        lp.io.analog.sidebandLink.out,
        sbc.link.in,
        sbc.linkReset,
        sbc.link.ctrl.freezeAcceptingPackets,
        lt.sbCtrlIo.allPacketsSent,
        sbc.link.ctrl.txMode
      ),
      Seq(
        rdiIo.lpCfgVld,
        rdiIo.lpCfg,
        rdiIo.lpCfgCrd,
        sbc.rdi.out.bits,
        sbc.rdi.out.valid,
        sbc.rdi.rxCreditReturn,
        sbc.link.out,
        lp.io.analog.sidebandLink.in,
        lt.sbCtrlIo.sbReset,
        lt.sbCtrlIo.freezeAcceptingPackets,
        sbc.link.ctrl.allPacketsSent,
        lt.sbCtrlIo.rxTxMode
      )
    )

    // ========================================================================
    // What LogicalPhy makes of them
    // ========================================================================
    tapBits("lt_current_state", lt.currentState)
    tapBits("lt_freq_sel", lt.phyCtrlIo.freqSel)
    val neg = lt.negotiatedPhyParamSettings
    tap("lt_neg_valid", neg.valid)
    tapBits("lt_neg_rate", neg.bits.maxDataRate)
    tapBits("lt_neg_clock_mode", neg.bits.clockMode)
    tapBits("lt_neg_clock_phase", neg.bits.clockPhase)
    tapBits("lt_init_width_code", lt.linkInitWidthCode)
    tap("lt_width_is_asked", lt.widthIsAsked)
    tap("lt_width_settled", lt.widthSettled)
    tap("lt_fatal", lt.fatalTrainingError)
    tap("lt_sb_raw_parity", lt.sbRawParityError)
    tap("lt_sb_raw_route", lt.sbRawRouteError)
    tap("lt_scrambler_reset", lt.scramblerReset)
    tap("lt_recal_in_progress", lt.recalInProgress)
    tap("lt_tx_track_pattern", lc.txTrackPattern)
    tapBits("lt_stuck_at", lt.stuckAtLaneMask)
    tap("lt_lane_reversal", lt.doLaneReversal)
    tap("lt_clk_send_fw", lt.rxClkCalSendFwClkPattern)
    tap("lt_clk_send_trk", lt.rxClkCalSendTrkPattern)
    tap("lt_clock_runs", lt.clockAndTrackRun)
    tap("tx_word_valid", lp.mainbandTx.io.analogTx.valid)
    tap("tx_word_ready", lp.mainbandTx.io.analogTx.ready)
    tapBits("tx_word_clk", lp.mainbandTx.io.analogTx.bits.clkP)
    tapBits("tx_word_trk", lp.mainbandTx.io.analogTx.bits.trk)
    tap("lt_width_rx_valid", lt.widthWrite.rxValid)
    tap("lt_width_reset", lt.widthReset)
    tapBits("lt_sb_rx_mode", lt.sbCtrlIo.rxTxMode)
    tap("lt_sb_freeze", lt.sbCtrlIo.freezeAcceptingPackets)
    tap("rc_live_timeout", rc.liveLinkTimeout)
    tap("rc_adapter_timeout", rc.adapterTimeout)
    tap("rc_handshake_timeout", rc.handshakeTimedOut)
    tap("rc_stall_drain", rc.stallDrain)
    tap("rc_trdy_enable", rc.trdyEnable)
    tap("rc_trdy_open", rc.trdyOpen)
    tap("rc_rx_hold", rc.rxHold)
    tap("rc_tx_hold", rc.txHold)
    tap("rc_rx_shut", rc.rxShut)
    tap("rc_rx_drop", rc.rxDrop)
    tap("rxg_want", lp.rxGate.io.want)
    tap("rxg_shut", lp.rxGate.io.shut)
    tap("tx_trdy_open", lp.mainbandTx.io.trdyOpen)
    tap("rc_internal_link_error", rc.internalLinkError)
    tap("rc_internal_reset", rc.internalReset)
    tap("rc_link_error_hold", rc.linkErrorHold)
    tap("rc_remote_only_link_error", rc.remoteOnlyLinkError)
    tap("rc_phy_in_recenter", rc.plPhyInRecenter)
    tap("rc_stall_ack", rc.rdi.lpStallAck)
    tap("rc_stall_req", rc.rdi.plStallReq)
    tap("rc_cfg_clock_ready", rc.cfgClockReady)
    tap("rc_internal_retrain", rc.internalRetrainRequest)
    tapBits("sbc_status", sbc.layer.status)
    tap("sbc_ur", sbc.urRegAccess)
    tapBits("sbc_rx_mode", sbc.link.ctrl.rxMode)

    // The sideband packets through LogicalPhy's queues
    val rxq = lp.sidebandRxQueue.io
    tap("sbq_in_valid", rxq.enq.valid)
    tap("sbq_in_ready", rxq.enq.ready)
    tapBits("sbq_in_bits", rxq.enq.bits)
    tap("sbq_valid", rxq.deq.valid)
    tap("sbq_ready", rxq.deq.ready)
    tap("sbq_raw", rxq.deq.bits.isRaw)
    tapBits("sbq_data", rxq.deq.bits.data)
    tap("lt_sb_tx_valid", lt.sbLaneIo.tx.valid)
    tap("lt_sb_tx_ready", lt.sbLaneIo.tx.ready)
    tapBits("lt_sb_tx_data", lt.sbLaneIo.tx.bits.data)
    tap("rc_sb_tx_valid", rc.sbLaneIo.tx.valid)
    tap("rc_sb_tx_ready", rc.sbLaneIo.tx.ready)
    tapBits("rc_sb_tx_data", rc.sbLaneIo.tx.bits.data)
    tap("rc_pm_answer_open", rc.pmAnswerOpen)
    tap("sbc_all_sent", sbc.link.ctrl.allPacketsSent)
    tap("sbc_tx_idle", sbc.link.ctrl.txIdle)
    tap("lt_sb_tx_idle", lt.sbCtrlIo.txIdle)
    tapAll("rc_sb_tx_count", rc.sbTxCount)
    tapAll("lt_sb_tx_count", lt.sbCtrlIo.txCount)
    tap("sbc_tx_left", sbc.layer.txLeft)
    tap("sbc_in_valid", sbc.layer.in.valid)
    tap("sbc_in_ready", sbc.layer.in.ready)
    tapBits("sbc_in_bits", sbc.layer.in.bits)
    tap("sbc_out_valid", sbc.layer.out.valid)
    tap("sbc_out_ready", sbc.layer.out.ready)

    // The divided domains' controls
    tapAll("txc", lp.mainbandTx.io.ctrl)
    tapAll("rxc", lp.mainbandRx.io.ctrl)
    val src = lp.scramblerResetCrossing.io
    tap("src_pulse", src.pulse)
    tap("src_tx_reset_lfsr", src.txResetLfsr)
  }
}

/*
  LogicalPhy as the chip builds it, with its clocks tied together as in the
  domain targets, and taps on the ports of the blocks it joins. blackbox.txt
  leaves those blocks out, so only the glue between them is checked.
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import chisel3.util.Cat
import chisel3.util.experimental.BoringUtils
import edu.berkeley.cs.uciedigital.logphy.{AfeParams, LogicalPhy}

class LogicalPhyView(afe: AfeParams) extends RawModule {
  override def desiredName = "LogicalPhyView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  val lp = withClockAndReset(clk, rst) {
    Module(new LogicalPhy(afeParams = afe, separateDivClocks = true))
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

  // Both ends of a set of wires, each end as one word, so the checker can
  // hold them equal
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
  // Every field of a bundle as its own tap
  private def tapAll(prefix: String, r: Record): Unit =
    r.elements.foreach { case (n, d) => tapBits(s"${prefix}_$n", d) }

  withClockAndReset(clk, rst) {
    val lt = lp.ltsm.io
    tapBits("lt_state", lt.ltState)
    tap("lt_recal", lt.recalInProgress)
    tap("lt_clk_held_low", lt.mbCtrlIo.txClkHeldLow)
    tap("lt_force_link_error", lt.forceRdiLinkError)
    tap("lt_timed_out", lt.trainingTimedout)
    tapBits("lt_tx_data_en", lt.mbCtrlIo.txDataEn)
    tap("lt_tx_track_en", lt.mbCtrlIo.txTrackEn)
    tap("lt_rx_track_en", lt.mbCtrlIo.rxTrackEn)
    tapBits("lt_local_lanes", lt.localTxFunctionalLanes)
    tapBits("lt_remote_lanes", lt.remoteTxFunctionalLanes)
    tap("lt_by8", lt.negotiatedBy8)
    // Software's control of our Receiver's recalibration, and its status
    tapBits("lt_rq_ctrl", lt.rxRecalCtrl)
    tapBits("lt_rq_status", lt.rxRecalStatus)

    // The Link widths LogicalPhy decodes from both Lane maps, and the
    // Active it checks them in
    tapBits("lp_link_width", lp.linkWidth)
    tapBits("lp_rx_link_width", lp.rxLinkWidth)
    tap("lp_mainband_active", lp.mainbandActive)

    val tx = lp.mainbandTx.io.ctrl
    tap("tx_active", tx.mainbandActive)
    tap("tx_is_active", tx.isActive)
    tap("tx_continuous", tx.continuous)
    tap("tx_clk_held_low", tx.txClkHeldLow)

    val rx = lp.mainbandRx.io
    tap("rx_active", rx.ctrl.mainbandActive)
    tap("rx_framing_error", rx.ctrl.validFramingError)
    tap("rx_pl_error", rx.rdi.plError)
    tap("rx_pl_valid", rx.rdi.plValid)

    tap("sb_parity_error", lp.sidebandParityErrorEvent)

    val rc = lp.rdiController.io
    tap("rc_retrain_request", rc.internalRetrainRequest)
    tapBits("rc_state_sts", rc.rdi.plStateSts)

    // The sideband packets LogicalPhy hands the LTSM and the RDI, and what
    // each takes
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
    // The LTSM's status as software reads it
    pair(
      "lt_status",
      Seq(
        st.ltState,
        st.currentState,
        st.trainingTimedout,
        st.clearRuntimeLinkCtrlBusyBit,
        st.fatalTrainingError,
        st.negotiatedPhyParamSettings,
        st.freqSel,
        st.doLaneReversal,
        st.widthDegraded,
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
        lt.negotiatedPhyParamSettings,
        lt.phyCtrlIo.freqSel,
        lt.doLaneReversal,
        lt.widthDegraded,
        lt.rxLaneMask,
        lt.remoteAdvertisedClockPhase,
        lp.rdiController.io.remoteLinkErrorRequest
      )
    )
    // The PHY's controls as the LTSM and software set them
    pair(
      "phy",
      Seq(
        an.lanes.mbTxDataEn,
        an.lanes.mbTxClkEn,
        an.lanes.mbTxValidEn,
        an.lanes.mbTxTrackEn,
        an.lanes.mbRxDataEn,
        an.lanes.mbRxClkEn,
        an.lanes.mbRxValidEn,
        an.lanes.mbRxTrackEn,
        an.lanes.sbTxDataEn,
        an.lanes.sbTxClkEn,
        an.lanes.sbRxDataEn,
        an.lanes.sbRxClkEn,
        an.freqSel,
        an.doElectricalIdleTx,
        an.doElectricalIdleRx,
        an.txEqEnable,
        an.rxTermEnable,
        lt.phyCtrlIo.pllLock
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
        lt.sbCtrlIo.txEn,
        lt.sbCtrlIo.txEn,
        lt.sbCtrlIo.rxEn,
        lt.sbCtrlIo.rxEn,
        lt.phyCtrlIo.freqSel,
        lt.phyCtrlIo.doElectricalIdleTx,
        lt.phyCtrlIo.doElectricalIdleRx,
        c.txEqEnable,
        c.rxTermEnable,
        an.pllLock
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
    // A job is taken when the trainer accepts it
    tap("trn_job_valid", sw.job.valid)
    tap("trn_job_ready", sw.job.ready)
    tap("trn_job_taken", ts.jobTaken)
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
        lp.mainbandRx.io.patternCross
      ),
      Seq(
        lt.patternWriterIo,
        lt.patternReaderIo,
        lp.patternWriterCross.io.cross,
        lp.patternReaderCross.io.cross
      )
    )
    tap("pr_ltsm_in_reset", lp.patternReaderCross.io.ltsmInReset)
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
    tapBits("lt_neg", lt.negotiatedPhyParamSettings)
    tapBits("lt_init_width_code", lt.linkInitWidthCode)
    tap("lt_fatal", lt.fatalTrainingError)
    tap("lt_sb_init_parity", lt.sbInitParityError)
    tap("lt_scrambler_reset", lt.scramblerReset)
    tap("lt_recal_in_progress", lt.recalInProgress)
    tap("lt_tx_track_pattern", lc.txTrackPattern)
    tap("lt_tx_track_level", lc.txTrackLevel)
    tapBits("lt_stuck_at", lt.stuckAtLaneMask)
    tap("lt_lane_reversal", lt.doLaneReversal)
    tap("lt_clk_send_fw", lt.rxClkCalSendFwClkPattern)
    tap("lt_clk_send_trk", lt.rxClkCalSendTrkPattern)
    tap("lt_width_rx_valid", lt.widthWrite.rxValid)
    tap("lt_width_reset", lt.widthReset)
    tapBits("lt_sb_rx_mode", lt.sbCtrlIo.rxTxMode)
    tap("lt_sb_freeze", lt.sbCtrlIo.freezeAcceptingPackets)
    tap("rc_live_timeout", rc.liveLinkTimeout)
    tap("rc_handshake_timeout", rc.handshakeTimedOut)
    tap("rc_stall_drain", rc.stallDrain)
    tap("rc_internal_link_error", rc.internalLinkError)
    tap("rc_internal_reset", rc.internalReset)
    tap("rc_remote_only_link_error", rc.remoteOnlyLinkError)
    tap("rc_phy_in_recenter", rc.plPhyInRecenter)
    tap("rc_stall_ack", rc.rdi.lpStallAck)
    tap("rc_stall_req", rc.rdi.plStallReq)
    tap("rc_cfg_clock_ready", rc.cfgClockReady)
    tap("rc_internal_retrain", rc.internalRetrainRequest)
    tapBits("sbc_status", sbc.layer.status)
    tap("sbc_flush", sbc.flushRegAccess)
    tap("sbc_clear_parity", sbc.clearParityContainment)
    tap("sbc_tx_hold", sbc.rdi.txHold)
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
    tap("sbc_in_valid", sbc.layer.in.valid)
    tap("sbc_in_ready", sbc.layer.in.ready)
    tapBits("sbc_in_bits", sbc.layer.in.bits)
    // The divided domains' controls
    tapAll("txc", lp.mainbandTx.io.ctrl)
    tapAll("rxc", lp.mainbandRx.io.ctrl)
    val src = lp.scramblerResetCrossing.io
    tap("src_pulse", src.pulse)
    tap("src_tx_reset_lfsr", src.txResetLfsr)
  }
}

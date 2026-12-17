/*
  The PHY vendor register block (Block ID 3h) for software training
 */

package edu.berkeley.cs.uciedigital.regs

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.logphy.{
  LogPhyTrainerParams,
  MainbandClockWaveform,
  TxClockPhase,
  TrainingTestType
}
import freechips.rocketchip.regmapper.RegField

class PhyVendorRegBlock(
    f: RegFieldTypes,
    params: UcieRegParams,
    vIn: PhyToVendor,
    vOut: VendorToPhy
) {
  val BlockId = 0x3
  val blockLength: BigInt = UcieRegMap.VendorBlockSize

  def customRegs: Seq[(Int, Seq[RegField])] = Seq.empty

  val headerRows: Seq[(Int, Seq[RegField])] =
    VendorBlockHeader.rows(f, params.vendorId, BlockId, blockLength, "PHY")

  // ===========================================================================
  // Sizing and helpers
  // ===========================================================================
  val slots = params.slots

  // Every built-in row sits below this
  val FirstCustom: Int = 0x80

  // Four bits, because duplicates only have to outnumber an eight-deep queue
  val SeqW = vIn.trainer.result.bits.seq.getWidth

  // The low bits of the high half stay reserved where the code tags were, so no
  // field moved when they went
  val ResultHiFlagLsb = 13

  // seq tops both result halves, so software compares them for a torn read
  val resultLoUsed = slots.count + SeqW
  val resultHiUsed = ResultHiFlagLsb + 4 + SeqW
  require(
    resultLoUsed <= 32,
    s"TRAIN_RESULT_LO needs $resultLoUsed bits for ${slots.count} slots of " +
      s"pass_vec and a ${SeqW}-bit seq"
  )
  require(
    resultHiUsed <= 32,
    s"TRAIN_RESULT_HI needs $resultHiUsed bits for the four flags and a " +
      s"${SeqW}-bit seq"
  )

  // The bus can hold valid, so use the rising edge. It is one cycle late,
  // because the payload registers change a cycle after the write.
  def writePulse(fire: Bool): Bool = {
    val d1 = RegNext(fire, false.B)
    val d2 = RegNext(d1, false.B)
    d1 && !d2
  }

  // A zero-width RegField is illegal, and some widths can be zero
  def rsvdPTail(used: Int, name: String): Seq[RegField] =
    if (used >= 32) Seq.empty else Seq(f.RsvdP(32 - used, name))
  def rsvdZTail(used: Int, name: String): Seq[RegField] =
    if (used >= 32) Seq.empty else Seq(f.RsvdZ(32 - used, name))

  // Set wins over the clear, because a refusal in the clear cycle is new
  val clearFlags = WireDefault(false.B)
  def sticky(set: Bool): Bool = {
    val r = RegInit(false.B)
    when(set)(r := true.B).elsewhen(clearFlags)(r := false.B)
    r
  }

  val tCtrl = vOut.trainer
  val tSts = vIn.trainer

  // ===========================================================================
  // LINK_INTEGRATION (0x38), LINK_TERMINATION (0x3C) and TRAIN_MODE (0x40)
  // ===========================================================================
  val linkRows: Seq[(Int, Seq[RegField])] = {
    val remoteTerm = f.RW(
      1,
      0,
      "remote_rx_terminated",
      "LINK_INTEGRATION Remote partner's Rx termination (0 unterminated, 1 terminated)"
    )

    // The spec leaves this to the implementation, so it is a vendor row
    vOut.remoteRxTerminated := remoteTerm.reg.asBool

    // The spec's postamble is a minimum. A partner Receiver that needs more
    // to hand on a burst's last word gets it here, for strobe mode in
    // Active and in the training that follows the clock mode. Sticky, as
    // policy.
    val postambleWidth = MainbandClockWaveform.postambleWordsWidth
    val remotePostamble = f.RWS(
      postambleWidth,
      0,
      "remote_rx_postamble_words",
      "LINK_INTEGRATION Forwarded clock postamble our Transmitter sends after each burst in strobe mode, in Active and in MBTRAIN from VALTRAINCENTER through LINKSPEED, in whole mainband words (serializer ratio UI each); 0 for the spec's 16 UI (32 UI at quarter rate)"
    )
    vOut.remoteRxPostambleWords := remotePostamble.reg

    // The spec alternates a strobe-mode park between high and low. A
    // fallback in case a high park misbehaves: park low in every gap.
    val parkLow = f.RWS(
      1,
      0,
      "tx_clk_park_low",
      "LINK_INTEGRATION 1: our Transmitter parks the forwarded clock low in every clock-gated gap in Active instead of alternating high and low (not per the spec; a fallback); 0: alternate, per the spec"
    )
    vOut.txClkParkLow := parkLow.reg.asBool

    // This die's Rx termination at each rate, bit i for SpeedMode code i
    // (Table 9-8 order, 4 GT/s in bit 0). The PHY terminates at the
    // operating rate when its bit and PHY Control's Rx Terminated Control
    // are both set, as Rx Termination Status reports. Sec 5.4.3 makes the
    // choice a matter of package, rate and channel reach, so software sets
    // it for its channel; it resets to the integration's `terminatedAtRate`.
    // Sticky, as policy, so a Link reset keeps it.
    val rates = SpeedMode.all.length
    val termAtRate = f.RWS(
      rates,
      UcieRegParams.rxTermAtRateBits(params.phyCapability),
      "rx_term_at_rate",
      "LINK_TERMINATION Rx termination per data rate, bit i for rate code i (1 terminated)"
    )
    vOut.rxTermAtRate := termAtRate.reg

    Seq(
      0x38 -> Seq(
        remoteTerm.field,
        remotePostamble.field,
        parkLow.field,
        f.RsvdP(
          30 - postambleWidth,
          s"link_integration_rsvd_31_${postambleWidth + 2}"
        )
      ),
      0x3c -> Seq(
        termAtRate.field,
        f.RsvdP(32 - rates, s"link_termination_rsvd_31_$rates")
      )
    )
  }

  // Sticky, like TRAIN_TIMING, because they are policy
  val swJobsEn = f.RWS(
    1,
    0,
    "train_sw_jobs_en",
    "TRAIN_MODE Software drives the jobs (0: the hardware side finishes each sub-state at once). Read only in RESET, see train_sts_sw_active"
  )
  val hwFullRate = f.RWS(
    1,
    0,
    "train_hw_full_rate",
    "TRAIN_MODE The hardware side advertises Target Link Speed (0: 4 GT/s, as its reset codes hold only there). For software that has set the PHY up for every rate up to it. Read only in RESET"
  )
  val autoFinishEn = f.RWS(
    1,
    0,
    "train_auto_finish_en",
    "TRAIN_MODE Finish a sub-state in hardware once the sec 4.5 residency falls below the watermark"
  )
  val tsOverride = f.RWS(
    1,
    0,
    "train_ts_override_en",
    "TRAIN_MODE Take a link operation's pattern and counts from Training Setup 1/2 rather than sec 4.5.1's per-state constants"
  )
  val irqEn = f.RWS(
    1,
    0,
    "train_irq_en",
    "TRAIN_MODE Raise the training interrupt while a result is waiting to be read"
  )
  val finishWatermark = f.RWS(
    LogPhyTrainerParams.residencyWidth,
    0,
    "train_finish_watermark",
    "TRAIN_MODE Control-clock cycles of margin to keep in front of sec 4.5's deadline"
  )

  vOut.tsOverrideEnable := tsOverride.reg.asBool
  tCtrl.swJobsEn := swJobsEn.reg.asBool
  tCtrl.hwFullRate := hwFullRate.reg.asBool
  tCtrl.autoFinishEn := autoFinishEn.reg.asBool
  tCtrl.finishWatermark := finishWatermark.reg

  // includeInterruptNode sends this to a diplomatic node or to a raw port
  val trainingIrq: Bool = irqEn.reg.asBool && (tSts.fifoLevel =/= 0.U)

  // ===========================================================================
  // TRAIN_JOB (0x4c)
  // ===========================================================================
  val jobTestKind = f.RW(
    1,
    0,
    "train_job_test_kind",
    "TRAIN_JOB 0: sec 4.5.1.1/4.5.1.3 point test, 1: sec 4.5.1.2/4.5.1.4 eye width sweep"
  )
  val jobPhase = f.RW(
    2,
    0,
    "train_job_clock_phase",
    "TRAIN_JOB Table 4-5 phase: 0 Center, 1 Left, 2 Right"
  )
  val jobSubstate = f.RW(
    LTSMState().getWidth,
    0,
    "train_job_substate",
    "TRAIN_JOB The sec 9.5.3.34 sub-state code this job was built for; a job naming a different one is refused"
  )

  // Held until taken, because the trainer takes jobs only in one window
  val jobGo = f.W1SPending(
    tSts.jobTaken,
    "train_job_go",
    "TRAIN_JOB Submit the job above (W1S, clears when hardware takes it)"
  )

  tCtrl.job.valid := jobGo.pending
  tCtrl.job.bits.testKind := Mux(
    jobTestKind.reg.asBool,
    TrainingTestType.EyeWidthSweep,
    TrainingTestType.PointTest
  )
  tCtrl.job.bits.clockPhase := MuxLookup(
    jobPhase.reg,
    TxClockPhase.Center
  )(
    Seq(
      1.U -> TxClockPhase.LeftEdge,
      2.U -> TxClockPhase.RightEdge
    )
  )

  // An undefined LTSMState encoding matches no state, so it is refused
  tCtrl.job.bits.substate := LTSMState.safe(jobSubstate.reg)._1

  // ===========================================================================
  // TRAIN_CTRL (0x50), TRAIN_STS (0x54) and TRAIN_RESIDENCY (0x58)
  // ===========================================================================
  val ctrlFinish = f.RWautoClear(
    true.B,
    false.B,
    "train_ctrl_finish",
    "TRAIN_CTRL Leave this sub-state now (W1S)"
  )
  val ctrlAbort = f.RWautoClear(
    true.B,
    false.B,
    "train_ctrl_abort",
    "TRAIN_CTRL Drop the job in flight as well, then leave (W1S)"
  )
  val ctrlPop = f.RWautoClear(
    true.B,
    false.B,
    "train_ctrl_fifo_pop",
    "TRAIN_CTRL Discard the result just read (W1S)"
  )
  val ctrlRepeat = f.RWautoClear(
    true.B,
    false.B,
    "train_ctrl_repeat",
    "TRAIN_CTRL Run the remote's Rx eye sweep one more step at the phase now set (W1S)"
  )
  val ctrlFail = f.RWautoClear(
    true.B,
    false.B,
    "train_ctrl_fail",
    "TRAIN_CTRL Give up, so MBINIT or MBTRAIN ends in TRAINERROR (W1S)"
  )
  val ctrlPhaseDone = f.RWautoClear(
    true.B,
    false.B,
    "train_ctrl_phase_done",
    "TRAIN_CTRL The clock phase train_sts_phase asks for is set (W1S)"
  )
  val ctrlClear = f.RWautoClear(
    true.B,
    false.B,
    "train_ctrl_clear_flags",
    "TRAIN_CTRL Clear the sticky refused and overflow flags (W1S)"
  )

  tCtrl.finish := writePulse(ctrlFinish.fire)
  tCtrl.abort := writePulse(ctrlAbort.fire)
  tCtrl.repeat := writePulse(ctrlRepeat.fire)
  tCtrl.fail := writePulse(ctrlFail.fire)
  tCtrl.phaseDone := writePulse(ctrlPhaseDone.fire)
  tCtrl.fifoPop := writePulse(ctrlPop.fire)
  clearFlags := writePulse(ctrlClear.fire)

  val refusedFlag = sticky(tSts.refused)
  val overflowFlag = sticky(tSts.overflow)

  // ===========================================================================
  // TRAIN_EDGES (0x68) and TRAIN_TIMING (0x6c)
  // ===========================================================================
  // Our Transmitter's edges, which the remote's Rx eye sweep is told. The
  // spec gives them no unit, so they are whatever software found.
  val edgesLeft = f.RWS(
    8,
    0,
    "train_edges_left",
    "TRAIN_EDGES Left edge of our Transmitter's eye, sent after the remote's Rx eye sweep"
  )
  val edgesRight = f.RWS(
    8,
    0,
    "train_edges_right",
    "TRAIN_EDGES Right edge of our Transmitter's eye"
  )
  tCtrl.ourEdges.left := edgesLeft.reg
  tCtrl.ourEdges.right := edgesRight.reg

  // Bring up may stretch or drop the 8 ms, though only 8 to 12 ms complies
  val timeoutCycles = f.RWS(
    LogPhyTrainerParams.residencyWidth,
    params.trainTimeoutCycles,
    "train_timeout_cycles",
    "TRAIN_TIMING Residency timeout of each training state in sideband clock cycles, 0 for none"
  )
  tCtrl.timeoutCycles := timeoutCycles.reg

  // ===========================================================================
  // CAL_CTRL (0x70) and CAL_STATUS (0x74)
  // ===========================================================================
  // Software completes the MBINIT.CAL, TXSELFCAL and RXCLKCAL calibrations
  val swCalDone = f.RWautoClear(
    true.B,
    false.B,
    "cal_sw_done",
    "CAL_CTRL Complete the pending calibration (W1S)"
  )
  tCtrl.swCalDone := writePulse(swCalDone.fire)

  val calRows: Seq[(Int, Seq[RegField])] = Seq(
    0x70 -> Seq(
      swCalDone.field,
      f.RsvdP(31, "cal_ctrl_rsvd_31_1")
    ),
    0x74 -> Seq(
      f.RO(
        1,
        tSts.calPending,
        "cal_pending",
        "CAL_STATUS A calibration has been asked for and is waiting to be answered"
      ),

      // No cal_kind, because TRAIN_STS.substate names the calibration.
      // cal_pending exists because the sub-state starts before the request.
      f.RsvdZ(31, "cal_status_rsvd_31_1")
    ),

    // There is no remote Tx Vswing register in the spec, so this is a vendor
    // row
    0x78 -> Seq(
      f.RO(
        5,
        tSts.remoteSwing.bits,
        "param_partner_tx_vswing",
        "PARAM_STATUS The partner's advertised Tx voltage swing from {MBINIT.PARAM configuration req} Data[8:4]"
      ),
      f.RsvdZ(2, "param_status_rsvd_6_5"),
      f.RO(
        1,
        tSts.remoteSwing.valid,
        "param_valid",
        "PARAM_STATUS MBINIT.PARAM has completed, so the field above describes something"
      ),
      f.RsvdZ(24, "param_status_rsvd_31_8")
    ),

    // The remote's eye edge report, so it is read-only
    0x7c -> Seq(
      f.RO(
        8,
        tSts.remoteEdges.bits.left,
        "partner_eye_left",
        "PARTNER_EYE sec 4.5.1.4 step 7 Data[7:0], the partner's reported left edge in its own PI phase code steps"
      ),
      f.RO(
        8,
        tSts.remoteEdges.bits.right,
        "partner_eye_right",
        "PARTNER_EYE sec 4.5.1.4 step 7 Data[15:8]; right minus left is the margin the partner measured"
      ),
      f.RO(
        1,
        tSts.remoteEdges.valid,
        "partner_eye_valid",
        "PARTNER_EYE A sweep has reported since the last teardown, so the edges above describe something"
      ),
      f.RsvdZ(15, "partner_eye_rsvd_31_17")
    )
  )

  // ===========================================================================
  // RECAL_CTRL (0x44) and RECAL_STATUS (0x48)
  // ===========================================================================
  // Our Receiver's runtime recalibration. Software starts it in Active,
  // calibrates while the remote sends Track, may ask the remote to adjust its
  // Transmitter, and finishes it.
  val rCtrl = vOut.rxRecal
  val rSts = vIn.rxRecal
  val recalEnable = f.RW(
    1,
    0,
    "recal_rx_enable",
    "RECAL_CTRL Allow software to start our Receiver's runtime recalibration"
  )
  val recalStart = f.RWautoClear(
    true.B,
    false.B,
    "recal_rx_start",
    "RECAL_CTRL Send {Recal Track Pattern init req}, taken only in Active with recal_rx_enable set and recal_rx_busy clear (W1S)"
  )
  val recalAdjust = f.RWautoClear(
    true.B,
    false.B,
    "recal_rx_adjust",
    "RECAL_CTRL Send {Recal Track Tx Adjust req} with recal_rx_adjust_value, taken only while recal_rx_tracking with nothing pending and the remote's TARR (W1S)"
  )
  val recalFinish = f.RWautoClear(
    true.B,
    false.B,
    "recal_rx_finish",
    "RECAL_CTRL Send {Recal Track Pattern done req} and end the recalibration (W1S)"
  )
  val recalAdjustValue = f.RW(
    9,
    0,
    "recal_rx_adjust_value",
    "RECAL_CTRL Table 7-9 MsgInfo[8:0] of the adjust req, [8] the direction and [7:0] the delay in 1/64 UI"
  )

  rCtrl.enable := recalEnable.reg.asBool
  rCtrl.start := writePulse(recalStart.fire)
  rCtrl.finish := writePulse(recalFinish.fire)
  rCtrl.adjust.valid := writePulse(recalAdjust.fire)
  rCtrl.adjust.bits := recalAdjustValue.reg

  val recalRows: Seq[(Int, Seq[RegField])] = Seq(
    0x44 -> Seq(
      recalEnable.field,
      recalStart.field,
      recalAdjust.field,
      recalFinish.field,
      f.RsvdP(12, "recal_ctrl_rsvd_15_4"),
      recalAdjustValue.field,
      f.RsvdP(7, "recal_ctrl_rsvd_31_25")
    ),
    0x48 -> Seq(
      f.RO(
        1,
        rSts.busy,
        "recal_rx_busy",
        "RECAL_STATUS A recalibration started by software has not ended"
      ),
      f.RO(
        1,
        rSts.tracking,
        "recal_rx_tracking",
        "RECAL_STATUS The remote answered the init req and sends Track, so our Receiver may calibrate"
      ),
      f.RO(
        1,
        rSts.adjustPending,
        "recal_rx_adjust_pending",
        "RECAL_STATUS An adjust req waits for its resp"
      ),
      f.RO(
        2,
        rSts.lastStatus,
        "recal_rx_adjust_status",
        "RECAL_STATUS Table 7-9 MsgInfo[1:0] of the last adjust resp, 01b compensated, 10b not, 11b Stall"
      ),
      f.RO(
        1,
        rSts.timedOut,
        "recal_rx_timed_out",
        "RECAL_STATUS The last adjust req got no resp in time, so the recalibration was finished"
      ),
      f.RsvdZ(26, "recal_status_rsvd_31_6")
    )
  )

  // ===========================================================================
  // The rows themselves
  // ===========================================================================
  val trainerRows: Seq[(Int, Seq[RegField])] = Seq(
    0x40 -> Seq(
      swJobsEn.field,
      autoFinishEn.field,
      irqEn.field,
      hwFullRate.field,
      tsOverride.field,
      f.RsvdP(3, "train_mode_rsvd_7_5"),
      finishWatermark.field
    ),
    0x4c -> (Seq(
      jobTestKind.field,
      jobPhase.field,
      jobSubstate.field
    ) ++ rsvdPTail(3 + LTSMState().getWidth + 1, "train_job_rsvd")
      :+ jobGo.field),
    0x50 -> Seq(
      ctrlFinish.field,
      ctrlAbort.field,
      ctrlPop.field,
      ctrlClear.field,
      ctrlRepeat.field,
      ctrlFail.field,
      ctrlPhaseDone.field,
      f.RsvdP(25, "train_ctrl_rsvd_31_7")
    ),
    0x54 -> Seq(
      f.RO(1, tSts.jobBusy, "train_sts_job_busy", "An operation is in flight"),
      f.RO(
        1,
        tSts.waitingForJob,
        "train_sts_waiting_for_job",
        "Hardware is idle in a sub-state with an operation and it is software's turn"
      ),
      f.RsvdZ(1, "train_sts_rsvd_2"),
      f.RO(
        1,
        refusedFlag,
        "train_sts_refused",
        "Sticky: the last job or command was rejected"
      ),
      f.RO(
        1,
        overflowFlag,
        "train_sts_overflow",
        "Sticky: a partner result was dropped with the queue full"
      ),
      f.RsvdZ(1, "train_sts_rsvd_5"),
      f.RO(
        tSts.fifoLevel.getWidth,
        tSts.fifoLevel,
        "train_sts_fifo_level",
        "Results waiting to be read"
      ),
      f.RO(
        LTSMState().getWidth,
        tSts.substate.asUInt,
        "train_sts_substate",
        "sec 9.5.3.34's code for the sub-state the LTSM is in"
      ),
      f.RO(
        1,
        tSts.swActive,
        "train_sts_sw_active",
        "Software tunes this link, as train_sw_jobs_en read in RESET"
      ),
      f.RO(
        1,
        tSts.txHold,
        "train_sts_tx_hold",
        "A test on our Transmitter runs, so no Tx timing parameter may move"
      ),
      f.RO(
        1,
        tSts.rxHold,
        "train_sts_rx_hold",
        "A test on our Receiver runs, so no Rx timing parameter may move"
      ),
      f.RO(
        1,
        tSts.phaseReq.valid,
        "train_sts_phase_req",
        "The remote's Rx point test waits for the clock phase in train_sts_phase"
      ),
      f.RO(
        2,
        tSts.phaseReq.bits.asUInt,
        "train_sts_phase",
        "Clock phase asked for, 0 Center, 1 Left edge, 2 Right edge"
      ),
      f.RO(
        1,
        tSts.sweepWaiting,
        "train_sts_sweep_waiting",
        "The remote's Rx eye sweep waits for train_ctrl_finish or train_ctrl_repeat"
      ),
      f.RsvdZ(
        32 - (13 + tSts.fifoLevel.getWidth + LTSMState().getWidth),
        "train_sts_rsvd"
      )
    ),
    0x58 -> Seq(
      f.RO(
        LogPhyTrainerParams.residencyWidth,
        tSts.residencyLeft,
        "train_residency_left",
        "sec 4.5's per-sub-state deadline counting down in control-clock cycles"
      ),
      f.RsvdZ(32 - LogPhyTrainerParams.residencyWidth, "train_residency_rsvd")
    ),

    // An aligned pair, with seq in both halves to detect a torn 64-bit read
    0x60 -> (Seq(
      f.RO(
        slots.count,
        tSts.result.bits.passVec,
        "train_result_pass_vec",
        "One bit per slot; at x16 bit 16 is Valid, 17 Track, 18/19 the clock pair"
      )
    ) ++ rsvdZTail(resultLoUsed, "train_result_lo_rsvd") :+ f.RO(
      SeqW,
      tSts.result.bits.seq,
      "train_result_seq_lo",
      "Sequence number, repeated in the high half as the seqlock"
    )),
    0x64 -> (Seq(
      f.RsvdZ(ResultHiFlagLsb, "train_result_hi_rsvd_12_0"),
      f.RO(
        1,
        tSts.result.bits.aggregatePass,
        "train_result_aggregate_pass",
        "Every slot passed"
      ),
      f.RO(
        1,
        tSts.result.bits.isRemote,
        "train_result_is_remote",
        "The partner measured this about our transmitter"
      ),
      f.RsvdZ(1, "train_result_hi_rsvd_15"),
      f.RO(
        1,
        tSts.result.valid,
        "train_result_valid",
        "There is an entry to read at all"
      )
    ) ++ rsvdZTail(resultHiUsed, "train_result_hi_rsvd") :+ f.RO(
      SeqW,
      tSts.result.bits.seq,
      "train_result_seq_hi",
      "Sequence number, repeated from the low half as the seqlock"
    )),
    0x68 -> Seq(
      edgesLeft.field,
      edgesRight.field,
      f.RsvdP(16, "train_edges_rsvd_31_16")
    ),
    0x6c -> Seq(
      f.RsvdP(8, "train_timing_rsvd_7_0"),
      timeoutCycles.field
    )
  )

  def entries(base: BigInt): Seq[RegField.Map] = {
    val builtIn =
      headerRows ++ linkRows ++ trainerRows ++ calRows ++ recalRows
    val occupied = builtIn.map(_._1).toSet
    require(
      builtIn.forall(_._1 < FirstCustom),
      s"PHY vendor built-in registers must fit below " +
        f"0x$FirstCustom%x. Offending: " +
        builtIn
          .filter(_._1 >= FirstCustom)
          .map(r => f"0x${r._1}%x")
          .mkString(", ")
    )
    require(
      builtIn.map(_._1).distinct.size == builtIn.size,
      s"PHY vendor built-in offsets must be distinct, got " +
        s"${builtIn.map(_._1.toHexString).mkString(", ")}"
    )
    VendorBlockHeader.requireCustomRegs(
      "PHY vendor",
      customRegs.map(_._1),
      FirstCustom,
      blockLength,
      occupied
    )

    (builtIn ++ customRegs).map { case (off, fields) =>
      (base + off).toInt -> fields
    }
  }
}

package edu.berkeley.cs.uciedigital.regs

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.{AfeParams, UcieTiming}
import edu.berkeley.cs.uciedigital.logphy.{
  LogPhyTrainerParams,
  MainbandClockWaveform,
  TrainingTestType,
  TxClockPhase
}
import freechips.rocketchip.regmapper.RegField

/** Offsets of the vendor registers that other files use. */
object PhyVendorOffsets {
  val PartCapability = 0x98
  val PhyWords = 0xa0
  val VendorId = 0xb0
}

/** Physical Layer's vendor registers. Through them software trains the Link
  * itself, recalibrates in Active and sets the timers and the capabilities of
  * the part.
  *
  *   - Job is held until the trainer takes it. A command bit acts once and
  *     reads 0 again. Each result stays until software discards it.
  *   - Timers reset to the spec's values for a control clock of 800 MHz.
  *     Another clock needs other values from the build or from software.
  */
class PhyVendorRegBlock(
    f: RegFieldTypes,
    params: UcieRegParams,
    vIn: PhyToVendor,
    vOut: VendorToPhy
) {
  val BlockId = 0x3
  val blockLength: BigInt = UcieRegMap.VendorBlockSize

  def customRegs: Seq[(Int, Seq[RegField])] = Seq.empty

  // Vendor of these blocks. A chip maker with its own ID writes it here,
  // and both vendor blocks show it. The remote can only read it.
  private val vendorIdField = f.RWSLocal(
    16,
    params.vendorId,
    "chip_vendor_id",
    "VENDOR_ID ID in the headers of the vendor register blocks"
  )
  val vendorId: UInt = vendorIdField.reg
  val vendorIdRows: Seq[(Int, Seq[RegField])] = Seq(
    PhyVendorOffsets.VendorId -> Seq(
      vendorIdField.field,
      f.RsvdP(16, "vendor_id_rsvd_31_16")
    )
  )

  val headerRows: Seq[(Int, Seq[RegField])] = VendorBlockHeader.rows(
    f,
    vendorId,
    params.vendorId,
    BlockId,
    blockLength,
    "PHY"
  )

  val slots = params.slots

  // All registers defined here are below this offset
  val FirstCustom: Int = 0x100

  // Four bits, as `seq` only has to outnumber a queue of eight entries
  val SeqW = vIn.trainer.result.bits.seq.getWidth

  // First flag in the high half of the result. The bits below are reserved.
  val ResultHiFlagLsb = 13

  // `seq` is on top of both halves, so software can detect that two reads
  // belong to different results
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

  // Delayed by one cycle, as the payload registers change a cycle after the
  // write. The mapper shows each write for one cycle, so two in a row are two
  // commands.
  def writePulse(fire: Bool): Bool = RegNext(fire, false.B)

  // RegField doesn't allow a width of zero
  def rsvdPTail(used: Int, name: String): Seq[RegField] =
    if (used >= 32) Seq.empty else Seq(f.RsvdP(32 - used, name))
  def rsvdZTail(used: Int, name: String): Seq[RegField] =
    if (used >= 32) Seq.empty else Seq(f.RsvdZ(32 - used, name))

  // Set has priority over the clear, as a refusal in the same cycle is a new
  // one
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
    // Software has to set this, as the sideband doesn't tell how the remote
    // terminates. It can only disable what the table per rate below enables.
    // Sticky, as a setting for the channel.
    val remoteTerm = f.RWS(
      1,
      1,
      "remote_rx_terminated",
      "LINK_INTEGRATION 0 if the remote's Receiver is never terminated, 1 " +
        "if the table of rates counts"
    )
    vOut.remoteRxTerminated := remoteTerm.reg.asBool

    // For a remote Receiver that needs more edges than the spec's minimum to
    // pass on the last word of a burst. Applies in strobe mode, in Active and
    // in training with the negotiated clock mode. Sticky, as a setting for the
    // remote.
    val postambleWidth = MainbandClockWaveform.postambleWordsWidth
    val remotePostamble = f.RWS(
      postambleWidth,
      0,
      "remote_rx_postamble_words",
      "LINK_INTEGRATION Words of clock after each burst, for the remote's " +
        "Receiver. 0 is the 16 UI of the spec, or 32 UI at quarter rate. " +
        "Don't change it while a burst is on its way"
    )
    vOut.remoteRxPostambleWords := remotePostamble.reg

    // In strobe mode the spec parks the clock alternately high and low. This
    // parks it low in every pause, in case a high level causes problems.
    val parkLow = f.RWS(
      1,
      0,
      "tx_clk_park_low",
      "LINK_INTEGRATION Parks a stopped clock low each time. Not per the spec"
    )
    vOut.txClkParkLow := parkLow.reg.asBool

    // Rx termination at each rate, bit i for SpeedMode code i, used only with
    // Rx Terminated Control. Rx Termination Status shows the result. Software
    // sets it, as the spec's choice depends on package, rate and channel reach.
    // Sticky, as a setting for the channel.
    val rates = SpeedMode.all.length
    val termAtRate = f.RWS(
      rates,
      UcieRegParams.rxTermAtRateBits(params.phyCapability),
      "rx_term_at_rate",
      "LINK_TERMINATION Rx termination per data rate, bit i for rate code i (1 terminated)"
    )
    vOut.rxTermAtRate := termAtRate.reg

    // Remote's termination, which decides the idle level of our data Lanes
    // and Track. Resets to our own, as the remote is most often another chip of
    // this build.
    val remoteTermAtRate = f.RWS(
      rates,
      UcieRegParams.rxTermAtRateBits(params.phyCapability),
      "remote_rx_term_at_rate",
      "LINK_TERMINATION Remote partner's Rx termination per data rate, bit i for rate code i (1 terminated)"
    )
    vOut.remoteRxTermAtRate := remoteTermAtRate.reg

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
        remoteTermAtRate.field,
        f.RsvdP(32 - 2 * rates, s"link_termination_rsvd_31_${2 * rates}")
      )
    )
  }

  // Sticky, like TRAIN_TIMING, as these are settings and not commands
  val swJobsEn = f.RWS(
    1,
    0,
    "train_sw_jobs_en",
    "TRAIN_MODE Software tunes in training. Taken over in RESET"
  )
  val hwFullRate = f.RWS(
    1,
    0,
    "train_hw_full_rate",
    "TRAIN_MODE Trains to the target speed with nobody tuning, so set the " +
      "PHY up for every rate up to it first. 0 stays at 4 GT/s. Taken over in " +
      "RESET"
  )
  val autoFinishEn = f.RWS(
    1,
    0,
    "train_auto_finish_en",
    "TRAIN_MODE Hardware finishes a state once its time left is below the " +
      "watermark"
  )
  val tsOverride = f.RWS(
    1,
    0,
    "train_ts_override_en",
    "TRAIN_MODE Tests take pattern and counts from Training Setup 1 and 2"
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
    "TRAIN_MODE Clocks to keep in hand before the state's timeout"
  )

  vOut.tsOverrideEnable := tsOverride.reg.asBool
  tCtrl.swJobsEn := swJobsEn.reg.asBool
  tCtrl.hwFullRate := hwFullRate.reg.asBool
  tCtrl.autoFinishEn := autoFinishEn.reg.asBool
  tCtrl.finishWatermark := finishWatermark.reg

  val trainingIrq: Bool = irqEn.reg.asBool && (tSts.fifoLevel =/= 0.U)

  // ===========================================================================
  // TRAIN_JOB (0x4c) to TRAIN_TIMING (0x6c)
  // ===========================================================================
  val jobTestKind = f.RW(
    1,
    0,
    "train_job_test_kind",
    "TRAIN_JOB 0 is a point test, 1 an eye width sweep"
  )
  val jobPhase = f.RW(
    2,
    0,
    "train_job_clock_phase",
    "TRAIN_JOB 0 center, 1 left, 2 right"
  )
  val jobSubstate = f.RW(
    LTSMState().getWidth,
    0,
    "train_job_substate",
    "TRAIN_JOB State this job is for. A job for another one is refused"
  )

  // Held until taken, as the trainer accepts jobs only at certain times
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

  // Undefined code of LTSMState matches no state, so the job is refused
  tCtrl.job.bits.substate := LTSMState.safe(jobSubstate.reg)._1

  val ctrlFinish = f.RWautoClear(
    true.B,
    false.B,
    "train_ctrl_finish",
    "TRAIN_CTRL Leave this sub-state now, or end the remote's sweep if it " +
      "waits for that, and then the sub-state goes on (W1S)"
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
    "TRAIN_CTRL Clock phase train_sts_phase asks for is set (W1S)"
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

  // Eye edges of our Transmitter, reported to the remote's Rx eye sweep.
  // The spec defines no unit, so software writes its own measurement.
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

  // Software may extend or disable the 8 ms during bring-up, but only 8 to 12
  // ms complies with the spec
  val timeoutCycles = f.RWS(
    LogPhyTrainerParams.residencyWidth,
    params.trainTimeoutCycles,
    "train_timeout_cycles",
    "TRAIN_TIMING Residency timeout of each training state in control clock " +
      "cycles, 0 for none"
  )
  tCtrl.timeoutCycles := timeoutCycles.reg

  // ===========================================================================
  // Timers, HANDSHAKE_TIMING (0x80) to ADAPTER_TIMING (0x8c)
  // ===========================================================================
  // Reset to the spec's times at 800 MHz. Sticky, as they depend on the clock
  // of the part and not on one training.
  val handshakeTimeout = f.RWS(
    UcieTiming.timerWidth,
    params.handshakeTimeoutCycles,
    "handshake_timeout_cycles",
    "HANDSHAKE_TIMING Timeout of each sideband and RDI handshake in control " +
      "clock cycles, 0 for none"
  )
  val resetMin = f.RWS(
    UcieTiming.timerWidth,
    params.resetMinCycles,
    "reset_min_cycles",
    "RESET_TIMING Shortest stay in RESET in control clock cycles"
  )
  val linkErrorMin = f.RWS(
    UcieTiming.timerWidth,
    params.linkErrorMinCycles,
    "link_error_min_cycles",
    "LINKERROR_TIMING Shortest stay of RDI in LinkError in control clock " +
      "cycles. Keep it above the 8 ms that both dies may need to go down."
  )

  // Separate from the Physical Layer's timeout, so that one can be disabled
  // while the other still ends an access that the remote never answers
  val adapterTimeout = f.RWS(
    UcieTiming.timerWidth,
    params.adapterTimeoutCycles,
    "adapter_timeout_cycles",
    "ADAPTER_TIMING Timeout of the parameter exchange, each Adapter " +
      "handshake and each remote register access in control clock cycles, " +
      "0 for none"
  )
  vOut.adapterTimeout := adapterTimeout.reg
  vOut.timers.handshakeTimeout := handshakeTimeout.reg
  vOut.timers.resetMin := resetMin.reg
  vOut.timers.linkErrorMin := linkErrorMin.reg

  val timerRows: Seq[(Int, Seq[RegField])] = Seq(
    0x80 -> Seq(
      handshakeTimeout.field,
      f.RsvdP(32 - UcieTiming.timerWidth, "handshake_timing_rsvd")
    ),
    0x84 -> Seq(
      resetMin.field,
      f.RsvdP(32 - UcieTiming.timerWidth, "reset_timing_rsvd")
    ),
    0x88 -> Seq(
      linkErrorMin.field,
      f.RsvdP(32 - UcieTiming.timerWidth, "linkerror_timing_rsvd")
    ),
    0x8c -> Seq(
      adapterTimeout.field,
      f.RsvdP(32 - UcieTiming.timerWidth, "adapter_timing_rsvd")
    )
  )

  // Only with a flit format. Sticky, as they are set for the round trip of the
  // Link.
  val retryRows: Seq[(Int, Seq[RegField])] = vOut.retry.toSeq.flatMap { retry =>
    val drain = f.RWS(
      UcieTiming.timerWidth,
      params.retryDrainCycles,
      "retry_drain_cycles",
      "RETRY_DRAIN Longest wait for the last Acks before LinkReset and " +
        "Disabled in sideband clock cycles, 0 for none"
    )
    val ignore = f.RWS(
      RetryRegs.ignoreWidth,
      params.retryIgnoreNs,
      "retry_ignore_ns",
      "RETRY_IGNORE Longest time in ns in which a second Nak for a flit " +
        "that was just sent again is ignored. Taken with the next Retrain"
    )
    retry.drainCycles := drain.reg
    retry.ignoreNs := ignore.reg
    Seq(
      0xa4 -> Seq(
        drain.field,
        f.RsvdP(32 - UcieTiming.timerWidth, "retry_drain_rsvd")
      ),
      0xa8 -> Seq(
        ignore.field,
        f.RsvdP(32 - RetryRegs.ignoreWidth, "retry_ignore_rsvd")
      )
    ) ++ retry.fillNops.map { fillNops =>
      val fill = f.RWS(
        RetryRegs.fillWidth,
        params.retryFillNops,
        "flit68_fill_nops",
        "FLIT68_FILL NOPs in a row that fill a gap between 68B flits before " +
          "the stream pauses. Taken with the next Retrain"
      )
      fillNops := fill.reg
      0xac -> Seq(
        fill.field,
        f.RsvdP(32 - RetryRegs.fillWidth, "flit68_fill_rsvd")
      )
    }
  }

  // Each bit stays set from its fault until the next reset
  val faultRows: Seq[(Int, Seq[RegField])] = {
    val faults = Seq(
      (
        vIn.sidebandFaults.routeFromAdapter,
        "sb_fault_route_adapter",
        "Adapter sent a packet with a sender or destination that the " +
          "spec doesn't define"
      ),
      (
        vIn.sidebandFaults.routeFromPhy,
        "sb_fault_route_phy",
        "PHY sent a packet with a sender or destination that the spec " +
          "doesn't define"
      ),
      (
        vIn.sidebandFaults.routeFromRemote,
        "sb_fault_route_remote",
        "Remote sent a packet with a sender or destination that the " +
          "spec doesn't define"
      ),
      (
        vIn.sidebandFaults.unhandledMessage,
        "sb_fault_unhandled",
        "Remote sent the PHY a message that it had no use for"
      ),
      (
        vIn.sidebandFaults.rxQueueFull,
        "sb_fault_rx_queue_full",
        "Received packet found its queue full, and it or a later one may " +
          "be lost"
      ),
      (
        vIn.sidebandFaults.parity,
        "sb_fault_parity",
        "Received packet had a parity error"
      ),
      (
        vIn.sidebandFaults.packetLost,
        "sb_fault_rx_packet_lost",
        "Received packet stopped before its end"
      )
    )
    Seq(
      0x90 -> (faults.map { case (seen, name, desc) =>
        f.RO(1, seen, name, s"SIDEBAND_FAULTS $desc")
      } :+ f.RsvdZ(32 - faults.length, "sideband_faults_rsvd"))
    )
  }

  // ===========================================================================
  // PART_CAPABILITY (0x98) and PHY_WORDS (0xa0)
  // ===========================================================================
  // PHY Capability is read only, so firmware describes the part here, with the
  // same bits. Only local software may write it, or the remote could change
  // what this die offers. Used in RESET, so it has to be set before training.
  val partCapability: PhyCapabilityFields = Wire(new PhyCapabilityFields)
  val partRows: Seq[(Int, Seq[RegField])] = {
    val pc = params.phyCapability
    def flag(x: Boolean): Int = if (x) 1 else 0
    val terminated = f.RWSLocal(
      1,
      flag(pc.terminatedLink),
      "part_terminated_link",
      "PART_CAPABILITY Terminated Link, as PHY Capability shows it"
    )
    val txEq = f.RWSLocal(
      1,
      flag(pc.txEqSupport),
      "part_txeq_support",
      "PART_CAPABILITY TXEQ supported"
    )
    val vswing = f.RWSLocal(
      5,
      pc.txVswingCode,
      "part_tx_vswing",
      "PART_CAPABILITY Supported Tx Vswing encoding"
    )
    val clockMode = f.RWSLocal(
      2,
      pc.rxClockModeSupport,
      "part_rx_clock_mode",
      "PART_CAPABILITY Rx Clock Mode support <=32 GT/s"
    )
    val clockPhase = f.RWSLocal(
      2,
      pc.rxClockPhaseSupport,
      "part_rx_clock_phase",
      "PART_CAPABILITY Rx Clock Phase support <=32 GT/s"
    )
    val tarr = f.RWSLocal(
      1,
      flag(pc.tarrSupport),
      "part_tarr_support",
      "PART_CAPABILITY TARR support"
    )
    partCapability.terminatedLink := terminated.reg.asBool
    partCapability.txEqSupport := txEq.reg.asBool
    partCapability.txVswingCode := vswing.reg
    partCapability.rxClockMode := clockMode.reg
    partCapability.rxClockPhase := clockPhase.reg
    partCapability.tarrSupport := tarr.reg.asBool

    Seq(
      PhyVendorOffsets.PartCapability -> Seq(
        f.RsvdP(3, "part_cap_rsvd_2_0"),
        terminated.field,
        txEq.field,
        vswing.field,
        f.RsvdP(1, "part_cap_rsvd_10"),
        clockMode.field,
        clockPhase.field,
        f.RsvdP(2, "part_cap_rsvd_16_15"),
        tarr.field,
        f.RsvdP(14, "part_cap_rsvd_31_18")
      )
    )
  }

  // Words that our own PHY can hold, as calculated by the build. Software
  // corrects them before training if the chip holds more. Only this die's
  // software may write them, as they decide which of our own tests pass.
  val wordsRows: Seq[(Int, Seq[RegField])] = {
    val width = AfeParams.wordsInPhyWidth
    val txWords = f.RWSLocal(
      width,
      params.txWordsInPhy,
      "tx_words_in_phy",
      "PHY_WORDS Edges our PHY needs at most to send a word it took. Our Lanes " +
        "stay on for as long after a pattern"
    )
    val rxWords = f.RWSLocal(
      width,
      params.rxWordsInPhy,
      "rx_words_in_phy",
      "PHY_WORDS Words our PHY can still hold once the remote's clock has " +
        "stopped. A test may miss as many at its end and still pass"
    )
    vOut.txWordsInPhy := txWords.reg
    vOut.rxWordsInPhy := rxWords.reg

    Seq(
      PhyVendorOffsets.PhyWords -> Seq(
        txWords.field,
        f.RsvdP(8 - width, s"phy_words_rsvd_7_$width"),
        rxWords.field,
        f.RsvdP(24 - width, s"phy_words_rsvd_31_${8 + width}")
      )
    )
  }

  // ===========================================================================
  // Calibration, CAL_CTRL (0x70) and RECAL_CTRL (0x44)
  // ===========================================================================
  // Software completes the calibrations of MBINIT.CAL, TXSELFCAL and RXCLKCAL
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
        "CAL_STATUS Calibration has been asked for and is waiting to be answered"
      ),

      // TRAIN_STS.substate shows which calibration is meant. cal_pending is
      // needed as the state starts before the request.
      f.RsvdZ(31, "cal_status_rsvd_31_1")
    ),

    // Spec has no register for the remote's Tx Vswing
    0x78 -> Seq(
      f.RO(
        5,
        tSts.remoteSwing.bits,
        "param_partner_tx_vswing",
        "PARAM_STATUS Tx voltage swing that the remote advertised"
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

    // Eye edges that the remote reported
    0x7c -> Seq(
      f.RO(
        8,
        tSts.remoteEdges.bits.left,
        "partner_eye_left",
        "PARTNER_EYE Left edge the remote measured, in its own phase steps"
      ),
      f.RO(
        8,
        tSts.remoteEdges.bits.right,
        "partner_eye_right",
        "PARTNER_EYE Right edge the remote measured, in its own phase steps"
      ),
      f.RO(
        1,
        tSts.remoteEdges.valid,
        "partner_eye_valid",
        "PARTNER_EYE Sweep has reported since the last teardown, so the edges above describe something"
      ),
      f.RsvdZ(15, "partner_eye_rsvd_31_17")
    )
  )

  // Runtime recalibration of our Receiver. Software starts it in Active,
  // calibrates while the remote sends Track, can ask the remote to adjust its
  // Transmitter, and ends it.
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
    "RECAL_CTRL Bits 7 to 0 are a delay in 1/64 UI. Bit 8 is 0 for more " +
      "clock delay or less data delay, and 1 for the opposite"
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
        "RECAL_STATUS Recalibration started by software has not ended"
      ),
      f.RO(
        1,
        rSts.tracking,
        "recal_rx_tracking",
        "RECAL_STATUS Remote answered the init req and sends Track, so our Receiver may calibrate"
      ),
      f.RO(
        1,
        rSts.adjustPending,
        "recal_rx_adjust_pending",
        "RECAL_STATUS Adjust req waits for its resp"
      ),
      f.RO(
        2,
        rSts.lastStatus,
        "recal_rx_adjust_status",
        "RECAL_STATUS Remote's answer, 1 compensated, 2 not, 3 Stall"
      ),
      f.RO(
        1,
        rSts.timedOut,
        "recal_rx_timed_out",
        "RECAL_STATUS Last adjust req got no resp in time, so the recalibration was finished"
      ),
      f.RsvdZ(26, "recal_status_rsvd_31_6")
    )
  )

  // ===========================================================================
  // Rows of the training registers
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
      f.RO(1, tSts.jobBusy, "train_sts_job_busy", "Operation is in flight"),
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
        "Job or command was refused since this was last cleared"
      ),
      f.RO(
        1,
        overflowFlag,
        "train_sts_overflow",
        "Result from the remote was lost, as the queue was full"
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
        "Training state now"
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
        "Test on our Transmitter runs, so no Tx timing parameter may move"
      ),
      f.RO(
        1,
        tSts.rxHold,
        "train_sts_rx_hold",
        "Test on our Receiver runs, so no Rx timing parameter may move"
      ),
      f.RO(
        1,
        tSts.phaseReq.valid,
        "train_sts_phase_req",
        "Remote's Rx point test waits for the clock phase in train_sts_phase"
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
        "Remote's Rx eye sweep waits for train_ctrl_finish or train_ctrl_repeat"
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
        "Clocks left until the state's timeout"
      ),
      f.RsvdZ(32 - LogPhyTrainerParams.residencyWidth, "train_residency_rsvd")
    ),

    // Both halves contain `seq`, so that two 32 bit reads can be checked
    0x60 -> (Seq(
      f.RO(
        slots.count,
        tSts.result.bits.passVec,
        "train_result_pass_vec",
        "One bit for each Lane, then Valid, Track and the two clocks. Track " +
          "and the clocks are 1 in every entry"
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
        "Valid and the data Lanes in use passed, each or all together as the test compared them"
      ),
      f.RO(
        1,
        tSts.result.bits.isRemote,
        "train_result_is_remote",
        "Partner measured this about our transmitter"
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
      headerRows ++ linkRows ++ trainerRows ++ calRows ++ recalRows ++
        timerRows ++ faultRows ++ partRows ++ wordsRows ++ retryRows ++
        vendorIdRows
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

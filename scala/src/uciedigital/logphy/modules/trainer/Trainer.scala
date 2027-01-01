package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.AfeParams

/** Connects the trainer to the training state machines. */
class PhyTrainIO(afeParams: AfeParams) extends Bundle {
  val ltsmState = Input(LTSMState())
  val speedMode = Input(SpeedMode())
  val residencyLeft = Input(UInt(LogPhyTrainerParams.residencyWidth.W))

  val action = Decoupled(new PhyTrainAction)
  val result = Flipped(Decoupled(new PhyTrainResult(afeParams)))

  val eyeDecision = Decoupled(new PhyEyeDecision)

  val remoteResult = Flipped(Decoupled(new PhyTrainResult(afeParams)))

  val eyeEdges = Output(new EyeEdges)

  val txClockPhase = Flipped(new TxClockPhaseControlIO)

  val txHold = Input(Bool())
  val rxHold = Input(Bool())

  // Tuner can't train the Link, so MBINIT or MBTRAIN ends in TRAINERROR
  val fail = Output(Bool())

  // Hardware tuner's codes are valid only at 4 GT/s, so MBINIT.PARAM
  // advertises no higher rate
  val cap4GT = Output(Bool())

  val mbInitCalStart = Input(Bool())
  val mbInitCalDone = Output(Bool())
  val txSelfCalStart = Input(Bool())
  val rxClkCalStart = Input(Bool())
}

/** Connects the trainer to a tuner, the same for software and for the hardware
  * tuner.
  */
class TunerIO(afeParams: AfeParams) extends Bundle {
  // This tuner was selected in RESET, so its commands are accepted
  val active = Input(Bool())

  val substate = Input(LTSMState())
  val speed = Input(SpeedMode())
  val residencyLeft = Input(UInt(LogPhyTrainerParams.residencyWidth.W))

  val waitingForJob = Input(Bool())
  val jobBusy = Input(Bool())

  val sweepWaiting = Input(Bool())

  val job = Decoupled(new PhyTrainJob)

  val finish = Output(Bool())
  val abort = Output(Bool())

  // If the remote's Rx eye sweep is waiting, finish and repeat are the answer
  // to it
  val repeat = Output(Bool())

  // Tuner can't train the Link, so MBINIT or MBTRAIN ends in TRAINERROR
  val fail = Output(Bool())

  // Remote's Rx point test requests a clock phase, and the tuner answers
  // once it has set it
  val phaseReq = Input(Valid(TxClockPhase()))
  val phaseDone = Output(Bool())

  // Calibration is waiting, and the sub-state shows which one. The tuner
  // answers once it is complete.
  val calPending = Input(Bool())
  val calDone = Output(Bool())

  // While these are high, the tuner must not change any timing parameter of the
  // Transmitter or of the Receiver
  val txHold = Input(Bool())
  val rxHold = Input(Bool())

  // Edges of our Transmitter, sent after the remote's Rx eye sweep
  val ourEdges = Output(new EyeEdges)

  // Reported by the remote, held from its message to the next RESET
  val remoteEdges = Input(Valid(new EyeEdges))
  val remoteSwing = Input(Valid(UInt(5.W)))

  val result = Flipped(Decoupled(new PhyTrainResultEntry(afeParams.slots)))
  val fifoLevel = Input(UInt(log2Ceil(LogPhyTrainerParams.resultDepth + 1).W))

  val refused = Input(Bool())
  val overflow = Input(Bool())
}

/** Values that the remote reports, each valid for one cycle. */
class TrainerRemoteIO extends Bundle {
  val edges = Valid(new EyeEdges)
  val swing = Valid(UInt(5.W))
}

/** Sizes of the trainer's timer and of its result queue. */
object LogPhyTrainerParams {
  // 8 ms at 800 MHz needs 23 bits, and the 24th covers the margin of +50%
  val residencyWidth: Int = 24

  // Enough for part of a sweep. With more, the results would be old when they
  // are read.
  val resultDepth: Int = 8
}

/** Steps of a calibration. TXSELFCAL and RXCLKCAL end with `FinishState`, which
  * the trainer sends. The request to the tuner is CAL_STATUS.cal_pending, so no
  * state sends it.
  */
object CalState extends ChiselEnum {
  val sIdle, sWaitCalTrigger, sWaitCal, sIssueCalDone = Value
}

/** Steps of a test that the tuner requested. */
object JobState extends ChiselEnum {
  val sIdle, sApply, sRunning, sFinish = Value
}

/** Connects the training state machines with the tuner. It runs the tuner's
  * tests, and passes on the calibrations and the clock phases that the remote
  * requests.
  *
  * Tuner is either software or a hardware block, selected in RESET, and only
  * the tuner knows the codes of the PHY. If it never answers a calibration or a
  * phase, the training waits until the timeout of the state.
  */
class Trainer(afeParams: AfeParams) extends Module {
  val slots = afeParams.slots

  val io = IO(new Bundle {
    val phyTrainIo = new PhyTrainIO(afeParams)
    val remote = Input(new TrainerRemoteIO)

    val swJobsEn = Input(Bool())
    val swActive = Output(Bool())

    // Hardware tuner may train above 4 GT/s. Read only in RESET.
    val hwFullRate = Input(Bool())

    val autoFinishEn = Input(Bool())
    val finishWatermark = Input(UInt(LogPhyTrainerParams.residencyWidth.W))

    val sw = Flipped(new TunerIO(afeParams))
    val hw = Flipped(new TunerIO(afeParams))
  })

  val tr = io.phyTrainIo

  // Without LINKSPEED, as the spec defines its test and MBTrainSM runs it
  val hasOperation = MBTrainOperation.hasOperation(tr.ltsmState) &&
    tr.ltsmState =/= LTSMState.sMBTRAIN_LINKSPEED
  val inStage = hasOperation

  val isCal = tr.ltsmState === LTSMState.sMBINIT_CAL ||
    tr.ltsmState === LTSMState.sMBTRAIN_TXSELFCAL ||
    tr.ltsmState === LTSMState.sMBTRAIN_RXCLKCAL

  val stateChanged = tr.ltsmState =/= RegNext(tr.ltsmState, LTSMState.sRESET)

  // Selected only in RESET, so a write during the training can't divide an
  // exchange between software and the hardware tuner
  val swActive = RegInit(false.B)
  val hwFullRate = RegInit(false.B)
  when(tr.ltsmState === LTSMState.sRESET) {
    swActive := io.swJobsEn
    hwFullRate := io.hwFullRate
  }
  io.swActive := swActive

  val sw = io.sw
  val hw = io.hw
  def pick[T <: Data](s: T, h: T): T = Mux(swActive, s, h)

  val tFinish = pick(sw.finish, hw.finish)
  val tAbort = pick(sw.abort, hw.abort)
  val tRepeat = pick(sw.repeat, hw.repeat)
  val tFail = pick(sw.fail, hw.fail)
  val tPhaseDone = pick(sw.phaseDone, hw.phaseDone)
  val tCalDone = pick(sw.calDone, hw.calDone)
  val tJobValid = pick(sw.job.valid, hw.job.valid)
  val tJob = pick(sw.job.bits, hw.job.bits)
  val jobReady = WireDefault(false.B)
  sw.job.ready := jobReady && swActive
  hw.job.ready := jobReady && !swActive

  // Level, as the edges are sent after the finish
  tr.eyeEdges := pick(sw.ourEdges, hw.ourEdges)

  // Edges are reported for one cycle, and only RESET clears them. The swing
  // holds after the exchange, as the Vref is set from it.
  val remoteEdges = RegInit(0.U.asTypeOf(Valid(new EyeEdges)))
  val remoteSwing = RegInit(0.U.asTypeOf(Valid(UInt(5.W))))
  when(io.remote.edges.valid) {
    remoteEdges.valid := true.B
    remoteEdges.bits := io.remote.edges.bits
  }
  when(tr.ltsmState === LTSMState.sRESET) { remoteEdges.valid := false.B }
  when(io.remote.swing.valid) {
    remoteSwing.valid := true.B
    remoteSwing.bits := io.remote.swing.bits
  }

  // Request stays high until `done` releases the start resp of
  // RxD2CPointTestResponder, so it is taken only once
  val phasePending = RegInit(false.B)
  val phaseDone = RegInit(false.B)
  val phaseTaken = tr.txClockPhase.req.valid && !phasePending && !phaseDone
  val phaseAnswered = phasePending && tPhaseDone
  tr.txClockPhase.done := phaseDone
  phaseDone := false.B

  when(phaseTaken) { phasePending := true.B }
  when(phaseAnswered) {
    phasePending := false.B
    phaseDone := true.B
  }

  // Responder stops waiting when its step is canceled. A request that stays
  // open would block the trainer until the next reset.
  when(!inStage) {
    phasePending := false.B
    phaseDone := false.B
  }

  // No action starts while a request for a phase is open
  val blocked = phasePending

  val calState = RegInit(CalState.sIdle)
  val calKind = RegInit(PhyCalKind.MbInitCal)
  val calDone = RegInit(false.B)

  tr.mbInitCalDone := calDone && calKind === PhyCalKind.MbInitCal

  // State starts before the request, so it can't be used for this
  val calPending = calState === CalState.sWaitCal

  // Hardware tuner uses the reset codes of the PHY, valid only at 4 GT/s,
  // unless software confirms them for every rate that it allows
  tr.cap4GT := !swActive && !hwFullRate

  // Tuner can give up only where a failure ends in TRAINERROR. The request
  // holds until the training is over, so a pause only delays it.
  val inTraining =
    tr.ltsmState.asUInt >= LTSMState.sMBINIT_PARAM.asUInt &&
      tr.ltsmState.asUInt <= LTSMState.sMBTRAIN_REPAIR.asUInt
  val failTaken = tFail && inTraining
  val failHeld = RegInit(false.B)
  failHeld := (failHeld || failTaken) && inTraining
  tr.fail := inTraining && (failHeld || failTaken)

  // ===========================================================================
  // The remote's Rx eye sweep
  // ===========================================================================
  // Steps through the phases of our forwarded clock, so the tuner decides after
  // each step
  val peerPending = RegInit(false.B)
  tr.remoteResult.ready := inStage && !peerPending
  when(tr.remoteResult.fire) { peerPending := true.B }

  // First answer counts. Both at the same time are ambiguous, so they are
  // refused and the sweep continues to wait.
  val peerFinish = RegInit(false.B)
  val peerRepeat = RegInit(false.B)
  val peerBoth = tFinish && tRepeat
  when(peerPending && !peerBoth && !peerFinish && !peerRepeat) {
    when(tFinish) { peerFinish := true.B }
    when(tRepeat) { peerRepeat := true.B }
  }

  // Finishes by itself before the timeout of the state would end in TRAINERROR
  val watermarked =
    io.autoFinishEn && (tr.residencyLeft < io.finishWatermark)
  val peerDecided = peerPending && (peerFinish || peerRepeat || watermarked)

  // Finish that answers the remote's sweep doesn't also end the state
  val cmdFinish = tFinish && !peerPending
  val cmdAbort = tAbort

  val fifo = Module(
    new Queue(
      new PhyTrainResultEntry(afeParams.slots),
      LogPhyTrainerParams.resultDepth
    )
  )
  val seqCounter = RegInit(0.U(4.W))
  val overflowPulse = WireDefault(false.B)
  fifo.io.deq.ready := pick(sw.result.ready, hw.result.ready)

  def pushEntry(r: PhyTrainResult, remote: Bool): Unit = {
    val v = Wire(new PhyTrainResultEntry(afeParams.slots))
    v.passVec := VecInit((0 until slots.count).map { sl =>
      if (sl < afeParams.mbLanes) r.pass(sl)
      else if (sl == slots.valid) r.validPass
      else true.B
    }).asUInt

    // Lane that is off reads as failed, so only the Lanes in use count. A
    // test with the aggregate comparison has one result for all of them, as
    // each may be within the threshold while their sum isn't.
    v.aggregatePass := r.validPass && r.used.orR && Mux(
      r.cumulative.valid,
      r.cumulative.bits,
      (r.pass.asUInt | ~r.used).andR
    )
    v.seq := seqCounter
    v.isRemote := remote
    fifo.io.enq.bits := v
  }

  fifo.io.enq.valid := false.B
  fifo.io.enq.bits := 0.U.asTypeOf(new PhyTrainResultEntry(afeParams.slots))

  // Sideband can't wait and the remote's finish must not stall, so only
  // this entry can overflow the queue
  when(tr.remoteResult.fire) {
    fifo.io.enq.valid := true.B
    pushEntry(tr.remoteResult.bits, true.B)
    when(fifo.io.enq.ready) {
      seqCounter := seqCounter + 1.U
    }.otherwise {
      overflowPulse := true.B
    }
  }

  // ===========================================================================
  // Jobs
  // ===========================================================================
  val jobState = RegInit(JobState.sIdle)

  // One finish for each state, or the hardware tuner would finish the next one
  // before it starts
  val ranThisState = RegInit(false.B)

  val jobTestKind = Reg(TrainingTestType())
  val jobClockPhase = Reg(TxClockPhase())
  val jobValid = RegInit(false.B)

  val opAction = Wire(Decoupled(new PhyTrainAction))
  opAction.valid := false.B
  opAction.bits.kind := PhyTrainActionKind.FinishState
  opAction.bits.testKind := TrainingTestType.PointTest
  opAction.bits.clockPhase := TxClockPhase.Center
  tr.result.ready := false.B

  // Tx sweep needs an answer, or the timeout of the state ends in TRAINERROR
  val eyeFinishPending = RegInit(false.B)
  when(tr.eyeDecision.fire && !peerDecided) { eyeFinishPending := false.B }

  val refusedPulse = WireDefault(false.B)

  val waitingForJob =
    hasOperation && !jobValid && !watermarked && jobState === JobState.sIdle

  // Both are pulses and the trainer can be busy, so they are stored until they
  // are taken. An abort also leaves the state, whether or not a job was
  // running.
  val finishRequested = RegInit(false.B)
  when(cmdFinish || cmdAbort) { finishRequested := true.B }

  // Finish without a job skips the test. The spec allows this if the test
  // isn't needed, which only the tuner knows.
  val wantsFinish =
    hasOperation && !ranThisState && (watermarked || finishRequested)

  when(stateChanged) {
    ranThisState := false.B
    eyeFinishPending := false.B

    finishRequested := false.B
    jobValid := false.B
    jobState := JobState.sIdle
  }

  // Only our own Tx sweep waits for a decision, as the remote decides in an Rx
  // sweep. An abort cancels the job but not the sweep that it started.
  val runIsTxSweep = RegInit(false.B)
  when(opAction.fire && opAction.bits.kind === PhyTrainActionKind.RunTest) {
    runIsTxSweep :=
      opAction.bits.testKind === TrainingTestType.EyeWidthSweep &&
        MBTrainOperation.txInitiated(tr.ltsmState)
  }

  switch(jobState) {
    is(JobState.sIdle) {
      when(cmdAbort) {
        jobValid := false.B
      }.elsewhen(!blocked && wantsFinish) {
        opAction.valid := true.B
        opAction.bits.kind := PhyTrainActionKind.FinishState
        when(opAction.fire) {
          ranThisState := true.B
          finishRequested := false.B
        }
      }.elsewhen(hasOperation && !watermarked && !blocked) {
        // LTSM can continue by itself, so a job has to contain the current
        // state
        val fresh = tJob.substate === tr.ltsmState

        jobReady := true.B
        when(tJobValid) {
          when(fresh) {
            jobTestKind := tJob.testKind
            jobClockPhase := tJob.clockPhase
            jobValid := true.B
            jobState := JobState.sApply
          }.otherwise {
            refusedPulse := true.B
          }
        }
      }
    }

    is(JobState.sApply) {
      when(cmdAbort) {
        jobValid := false.B
        jobState := JobState.sIdle
      }.elsewhen(!blocked) {
        opAction.valid := true.B
        opAction.bits.kind := PhyTrainActionKind.RunTest
        opAction.bits.testKind := jobTestKind
        opAction.bits.clockPhase := jobClockPhase
        when(opAction.fire) { jobState := JobState.sRunning }
      }
    }

    is(JobState.sRunning) {
      // Result of a job waits for space, so a slow reader loses none. All
      // other results are dropped, or a full queue would block MBTrainSM.
      val keep = jobValid && !cmdAbort
      tr.result.ready := !blocked &&
        (!keep || (fifo.io.enq.ready && !tr.remoteResult.fire))

      // Test engines still complete an aborted job, so its result is taken
      // and dropped
      when(cmdAbort) { jobValid := false.B }

      when(tr.result.fire) {
        // Aborted sweep also needs its finish, or it never ends
        when(runIsTxSweep) { eyeFinishPending := true.B }

        when(keep) {
          fifo.io.enq.valid := true.B
          pushEntry(tr.result.bits, false.B)
          seqCounter := seqCounter + 1.U
          jobValid := false.B
          jobState := JobState.sIdle
        }.otherwise {
          jobState := JobState.sFinish
        }
      }
    }

    is(JobState.sFinish) {
      when(!blocked) {
        opAction.valid := true.B
        opAction.bits.kind := PhyTrainActionKind.FinishState
        when(opAction.fire) {
          ranThisState := true.B
          jobState := JobState.sIdle
        }
      }
    }
  }

  val calFinish = calState === CalState.sIssueCalDone
  tr.action.valid := calFinish || opAction.valid
  tr.action.bits.kind := Mux(
    calFinish,
    PhyTrainActionKind.FinishState,
    opAction.bits.kind
  )
  tr.action.bits.testKind := opAction.bits.testKind
  tr.action.bits.clockPhase := opAction.bits.clockPhase
  opAction.ready := tr.action.ready && !calFinish

  // Remote's sweep has priority, and `target` distinguishes the two
  tr.eyeDecision.valid := peerDecided || eyeFinishPending
  tr.eyeDecision.bits.kind := Mux(
    peerDecided && peerRepeat,
    PhyEyeDecisionKind.Repeat,
    PhyEyeDecisionKind.Finish
  )
  tr.eyeDecision.bits.target := Mux(
    peerDecided,
    PhyEyeDecisionTarget.RxResponder,
    PhyEyeDecisionTarget.TxRequester
  )
  when((tr.eyeDecision.fire && peerDecided) || !inStage) {
    peerPending := false.B
    peerFinish := false.B
    peerRepeat := false.B
  }

  val activeRefused = refusedPulse ||
    (tRepeat && (!peerPending || tFinish)) ||
    (tFail && !failTaken) ||
    (tPhaseDone && !phasePending)
  def idleRefused(t: TunerIO): Bool =
    t.finish || t.abort || t.repeat || t.fail || t.phaseDone

  for ((t, active) <- Seq(sw -> swActive, hw -> !swActive)) {
    t.active := active
    t.substate := tr.ltsmState
    t.speed := tr.speedMode
    t.residencyLeft := tr.residencyLeft
    t.waitingForJob := waitingForJob
    t.jobBusy := jobValid
    t.sweepWaiting := peerPending && !peerFinish && !peerRepeat
    t.phaseReq.valid := phasePending
    t.phaseReq.bits := tr.txClockPhase.req.bits
    t.calPending := calPending
    t.txHold := tr.txHold
    t.rxHold := tr.rxHold
    t.remoteEdges := remoteEdges
    t.remoteSwing := remoteSwing

    // Only the selected tuner reads the results, so the other one can't empty
    // the queue
    t.result.valid := fifo.io.deq.valid && active
    t.result.bits := fifo.io.deq.bits
    t.fifoLevel := fifo.io.count
    t.overflow := overflowPulse
    t.refused := Mux(active, activeRefused, idleRefused(t))
  }

  // ===========================================================================
  // Calibration sequencing
  // ===========================================================================
  switch(calState) {
    is(CalState.sIdle) {
      // Starts are levels, so `!calDone` causes one request for each entry
      when(isCal && !calDone) { calState := CalState.sWaitCalTrigger }
    }

    is(CalState.sWaitCalTrigger) {
      when(!isCal) {
        calState := CalState.sIdle
      }.elsewhen(
        (tr.ltsmState === LTSMState.sMBINIT_CAL && tr.mbInitCalStart) ||
          (tr.ltsmState === LTSMState.sMBTRAIN_TXSELFCAL && tr.txSelfCalStart) ||
          (tr.ltsmState === LTSMState.sMBTRAIN_RXCLKCAL && tr.rxClkCalStart)
      ) {
        calKind := Mux(
          tr.ltsmState === LTSMState.sMBINIT_CAL,
          PhyCalKind.MbInitCal,
          Mux(
            tr.ltsmState === LTSMState.sMBTRAIN_TXSELFCAL,
            PhyCalKind.TxSelfCal,
            PhyCalKind.RxClockCal
          )
        )
        calState := CalState.sWaitCal
      }
    }

    is(CalState.sWaitCal) {
      // Spec defines no failure here, so only the tuner ends the
      // calibration
      when(tCalDone) {
        // Calibration returns no eye edges. Software sets them in
        // TRAIN_EDGES.
        calDone := true.B

        // Only the calibrations of MBTRAIN end with a `FinishState`
        calState := Mux(
          tr.ltsmState === LTSMState.sMBINIT_CAL,
          CalState.sIdle,
          CalState.sIssueCalDone
        )
      }
    }

    is(CalState.sIssueCalDone) {
      when(tr.action.fire) { calState := CalState.sIdle }
    }
  }

  // Pending calibration still has to be answered, or the next one would find
  // it open
  when(!inStage && !isCal) {
    when(calState =/= CalState.sWaitCal && !blocked) {
      calState := CalState.sIdle
    }
  }

  // RXCLKCAL directly follows TXSELFCAL, so `isCal` alone can't clear calDone
  val calStateStillMatches = MuxLookup(calKind.asUInt, false.B)(
    Seq(
      PhyCalKind.MbInitCal.asUInt -> (tr.ltsmState === LTSMState.sMBINIT_CAL),
      PhyCalKind.TxSelfCal.asUInt ->
        (tr.ltsmState === LTSMState.sMBTRAIN_TXSELFCAL),
      PhyCalKind.RxClockCal.asUInt ->
        (tr.ltsmState === LTSMState.sMBTRAIN_RXCLKCAL)
    )
  )
  when(!calStateStillMatches) { calDone := false.B }
}

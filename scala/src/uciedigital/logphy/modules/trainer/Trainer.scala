/*
  The trainer between the link training state machines and the tuner. It
  sequences calibration and the phase requests, and runs the tuner's jobs.
  The tuner owns every code. Software tunes through the vendor registers, or
  a hardware tuner does, and one side is picked in RESET.
 */

package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._

// The state machine side of the trainer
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

  // The tuner cannot train the Link, so MBINIT or MBTRAIN ends in TRAINERROR
  val fail = Output(Bool())

  // The tuner trains only at 4 GT/s, so MBINIT.PARAM advertises no more
  val cap4GT = Output(Bool())

  val mbInitCalStart = Input(Bool())
  val mbInitCalDone = Output(Bool())
  val txSelfCalStart = Input(Bool())
  val rxClkCalStart = Input(Bool())
}

// The tuner's side of the trainer, for software and the hardware tuner alike
class TunerIO(afeParams: AfeParams) extends Bundle {
  // This side was picked in RESET, so its commands are taken
  val active = Input(Bool())

  val substate = Input(LTSMState())
  val speed = Input(SpeedMode())
  val residencyLeft = Input(UInt(LogPhyTrainerParams.residencyWidth.W))

  // A sub-state with an operation waits for a job or a finish
  val waitingForJob = Input(Bool())
  val jobBusy = Input(Bool())

  // The remote's Rx eye sweep waits for a finish or a repeat
  val sweepWaiting = Input(Bool())

  val job = Decoupled(new PhyTrainJob)

  val finish = Output(Bool())
  val abort = Output(Bool())

  // With the remote's Rx eye sweep waiting, finish and repeat answer it
  val repeat = Output(Bool())

  // The tuner cannot train the Link, so MBINIT or MBTRAIN ends in TRAINERROR
  val fail = Output(Bool())

  // The remote's Rx point test asks for a clock phase, and the tuner answers
  // once it has set it
  val phaseReq = Input(Valid(TxClockPhase()))
  val phaseDone = Output(Bool())

  // A calibration waits, named by the sub-state, and the tuner answers once
  // it is complete
  val calPending = Input(Bool())
  val calDone = Output(Bool())

  // While high the tuner moves no Tx, or no Rx, timing parameter
  val txHold = Input(Bool())
  val rxHold = Input(Bool())

  // Our Transmitter's edges, sent after the remote's Rx eye sweep
  val ourEdges = Output(new EyeEdges)

  // What the remote reported, held from its message to the next RESET
  val remoteEdges = Input(Valid(new EyeEdges))
  val remoteSwing = Input(Valid(UInt(5.W)))

  val result = Flipped(Decoupled(new PhyTrainResultEntry(afeParams)))
  val fifoLevel = Input(UInt(log2Ceil(LogPhyTrainerParams.resultDepth + 1).W))

  val refused = Input(Bool())
  val overflow = Input(Bool())
}

// The remote's reports, each valid for one cycle
class TrainerRemoteIO extends Bundle {
  val edges = Valid(new EyeEdges)
  val swing = Valid(UInt(5.W))
}

object LogPhyTrainerParams {
  // 8 ms at 800 MHz fits 23 bits, and the 24th covers the +50% margin
  val residencyWidth: Int = 24

  // Eight entries batch a sweep, and more would only let results go stale
  val resultDepth: Int = 8
}

// TXSELFCAL and RXCLKCAL leave through FinishState, so the trainer issues it
object CalState extends ChiselEnum {
  // The request is CAL_STATUS.cal_pending, so no state issues it
  val sIdle, sWaitCalTrigger, sWaitCal, sIssueCalDone = Value
}

object JobState extends ChiselEnum {
  val sIdle, sApply, sRunning, sFinish = Value
}

class Trainer(afeParams: AfeParams) extends Module {
  val slots = afeParams.slots

  val io = IO(new Bundle {
    val phyTrainIo = new PhyTrainIO(afeParams)
    val remote = Input(new TrainerRemoteIO)

    val swJobsEn = Input(Bool())
    val swActive = Output(Bool())

    // The hardware side may train above 4 GT/s. Read only in RESET.
    val hwFullRate = Input(Bool())

    val autoFinishEn = Input(Bool())
    val finishWatermark = Input(UInt(LogPhyTrainerParams.residencyWidth.W))

    val sw = Flipped(new TunerIO(afeParams))
    val hw = Flipped(new TunerIO(afeParams))
  })

  val tr = io.phyTrainIo

  // ===========================================================================
  // Sub-state decode
  // ===========================================================================
  // MBTrainSM alone drives LINKSPEED, because the spec fixes it
  val hasOperation = MBTrainOperation.hasOperation(tr.ltsmState) &&
    tr.ltsmState =/= LTSMState.sMBTRAIN_LINKSPEED
  val inStage = hasOperation

  val isCal = tr.ltsmState === LTSMState.sMBINIT_CAL ||
    tr.ltsmState === LTSMState.sMBTRAIN_TXSELFCAL ||
    tr.ltsmState === LTSMState.sMBTRAIN_RXCLKCAL

  val stateChanged = tr.ltsmState =/= RegNext(tr.ltsmState, LTSMState.sRESET)

  // ===========================================================================
  // Clock phase
  // ===========================================================================
  // The tuner side is read only in RESET, so a write mid link cannot split
  // an exchange between software and the hardware tuner
  val swActive = RegInit(false.B)
  val hwFullRate = RegInit(false.B)
  when(tr.ltsmState === LTSMState.sRESET) {
    swActive := io.swJobsEn
    hwFullRate := io.hwFullRate
  }
  io.swActive := swActive

  // ===========================================================================
  // The picked tuner
  // ===========================================================================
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

  // A level, because the edges go out after the Finish
  tr.eyeEdges := pick(sw.ourEdges, hw.ourEdges)

  // The edges are reported for one cycle, and only RESET clears them. The
  // swing outlives the exchange, since PARAM sets the Vref from it.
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

  // The tuner owns the phase and answers once it has set it. `done` releases
  // RxD2CPointTestResponder's start resp, and the request stays up until
  // then, so it is taken once.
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

  // The responder stops waiting when its step is abandoned. A held apply would
  // block the trainer until reset.
  when(!inStage) {
    phasePending := false.B
    phaseDone := false.B
  }

  // No action issues while a phase request is open
  val blocked = phasePending

  // ===========================================================================
  // Calibration state
  // ===========================================================================
  val calState = RegInit(CalState.sIdle)
  val calKind = RegInit(PhyCalKind.MbInitCal)
  val calDone = RegInit(false.B)

  tr.mbInitCalDone := calDone && calKind === PhyCalKind.MbInitCal

  // The sub-state starts before the request, so it cannot show this.
  val calPending = calState === CalState.sWaitCal

  // The hardware side trains on the PHY's reset codes, which hold only at
  // 4 GT/s, unless software set the codes for every rate it allows and says
  // so with `hwFullRate`
  tr.cap4GT := !swActive && !hwFullRate

  // ===========================================================================
  // Fail
  // ===========================================================================
  // The tuner gives up only where a failure ends in TRAINERROR. The fail is
  // held until training is over, so a pause only delays it.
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
  // The remote's Rx eye sweep steps through our forwarded clock phase, so
  // the tuner decides each step
  val peerPending = RegInit(false.B)
  tr.remoteResult.ready := inStage && !peerPending
  when(tr.remoteResult.fire) { peerPending := true.B }

  // The tuner answers with one command, and the first one stands. Both at
  // once says nothing, so it is refused and the sweep keeps waiting.
  val peerFinish = RegInit(false.B)
  val peerRepeat = RegInit(false.B)
  val peerBoth = tFinish && tRepeat
  when(peerPending && !peerBoth && !peerFinish && !peerRepeat) {
    when(tFinish) { peerFinish := true.B }
    when(tRepeat) { peerRepeat := true.B }
  }

  // Below the watermark the trainer finishes before the residency timeout
  val watermarked =
    io.autoFinishEn && (tr.residencyLeft < io.finishWatermark)
  val peerDecided = peerPending && (peerFinish || peerRepeat || watermarked)

  // A finish that answers the remote's sweep does not also end the sub-state
  val cmdFinish = tFinish && !peerPending
  val cmdAbort = tAbort

  // ===========================================================================
  // Results
  // ===========================================================================
  val fifo = Module(
    new Queue(
      new PhyTrainResultEntry(afeParams),
      LogPhyTrainerParams.resultDepth
    )
  )
  val seqCounter = RegInit(0.U(4.W))
  val overflowPulse = WireDefault(false.B)
  fifo.io.deq.ready := pick(sw.result.ready, hw.result.ready)

  def pushEntry(r: PhyTrainResult, remote: Bool): Unit = {
    val v = Wire(new PhyTrainResultEntry(afeParams))
    v.passVec := VecInit((0 until slots.count).map { sl =>
      if (sl < afeParams.mbLanes) r.pass(sl)
      else if (sl == slots.valid) r.validPass
      else true.B
    }).asUInt
    v.aggregatePass := v.passVec.andR
    v.seq := seqCounter
    v.isRemote := remote
    fifo.io.enq.bits := v
  }

  fifo.io.enq.valid := false.B
  fifo.io.enq.bits := 0.U.asTypeOf(new PhyTrainResultEntry(afeParams))

  // The trainer answers the remote, so this capture cannot stall the Finish.
  // The sideband cannot wait, so only this capture can overflow.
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

  // One finish per entry, or the hardware side finishes the next sub-state
  // before it starts
  val ranThisState = RegInit(false.B)

  val job = Reg(new PhyTrainJob)
  val jobValid = RegInit(false.B)

  // Calibration states run no operation, so the jobs are silent there.
  val opAction = Wire(Decoupled(new PhyTrainAction))
  opAction.valid := false.B
  opAction.bits.kind := PhyTrainActionKind.FinishState
  opAction.bits.testKind := TrainingTestType.PointTest
  opAction.bits.clockPhase := TxClockPhase.Center
  tr.result.ready := false.B

  // A Tx sweep needs an answer, or the residency timeout ends in TRAINERROR
  val eyeFinishPending = RegInit(false.B)
  when(tr.eyeDecision.fire && !peerDecided) { eyeFinishPending := false.B }

  val refusedPulse = WireDefault(false.B)

  val waitingForJob =
    hasOperation && !jobValid && !watermarked && jobState === JobState.sIdle

  // The finish is a pulse and the trainer can be busy, so hold it until taken
  val finishRequested = RegInit(false.B)
  when(cmdFinish) { finishRequested := true.B }

  // A finish with no job skips the operation, which the spec allows
  val wantsFinish =
    hasOperation && !ranThisState && (watermarked || finishRequested)

  when(stateChanged) {
    ranThisState := false.B
    eyeFinishPending := false.B

    // A finish must not carry into the next sub-state
    finishRequested := false.B
    jobValid := false.B
    jobState := JobState.sIdle
  }

  // Only our own Tx sweep waits on a decision, as the remote decides an Rx
  // sweep. An abort drops the job but not the sweep it started.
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
        // The LTSM can move on alone, so a job must name the current sub-state
        val fresh = tJob.substate === tr.ltsmState

        jobReady := true.B
        when(tJobValid) {
          when(fresh) {
            job := tJob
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
        // Only an Rx-initiated point test uses the clock phase
        opAction.valid := true.B
        opAction.bits.kind := PhyTrainActionKind.RunTest
        opAction.bits.testKind := job.testKind
        opAction.bits.clockPhase := job.clockPhase
        when(opAction.fire) { jobState := JobState.sRunning }
      }
    }

    is(JobState.sRunning) {
      // A job's result waits for room, so a slow reader loses none. Anything
      // else is dropped, so a full FIFO must not hold up MBTrainSM.
      val keep = jobValid && !cmdAbort
      tr.result.ready := !blocked &&
        (!keep || (fifo.io.enq.ready && !tr.remoteResult.fire))

      // Abort drops the job. The engines still finish, so collect and drop it.
      when(cmdAbort) { jobValid := false.B }

      when(tr.result.fire) {
        // Answer the sweep with Finish, so a job is one phase. An
        // aborted sweep needs it too, or the sweep never ends.
        when(runIsTxSweep) { eyeFinishPending := true.B }

        when(keep) {
          fifo.io.enq.valid := true.B
          pushEntry(tr.result.bits, false.B)
          seqCounter := seqCounter + 1.U
          jobValid := false.B
          jobState := JobState.sIdle
        }.otherwise {
          // An aborted job leaves the sub-state, and nothing reads its verdict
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

  // ===========================================================================
  // Actions and decisions to the state machines
  // ===========================================================================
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

  // The responder's answer wins, and `target` keeps the two sessions apart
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

  // The side not picked is told no to every command
  val activeRefused = refusedPulse ||
    (tRepeat && (!peerPending || tFinish)) ||
    (tFail && !failTaken) ||
    (tPhaseDone && !phasePending)
  def idleRefused(t: TunerIO): Bool =
    t.finish || t.abort || t.repeat || t.fail || t.phaseDone

  // ===========================================================================
  // What both sides see
  // ===========================================================================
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

    // Only the picked side reads the results, so the other cannot drain them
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
      // The starts are held levels, so `!calDone` asks once per entry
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
      // The tuner completes it. The spec names no failure here.
      when(tCalDone) {
        // This carries no eye. Software sets our edges in TRAIN_EDGES.
        calDone := true.B

        // Only the MBTRAIN calibrations leave through a FinishState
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

  // A pending calibration must still be answered, or the next finds it open
  when(!inStage && !isCal) {
    when(calState =/= CalState.sWaitCal && !blocked) {
      calState := CalState.sIdle
    }
  }

  // TXSELFCAL and RXCLKCAL are adjacent, so isCal cannot clear calDone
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

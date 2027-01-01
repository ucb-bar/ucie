package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.UcieTiming

/** Software's settings and requests. `ts_override_en` of TRAIN_MODE is in
  * another bundle.
  */
class VendorTrainerCtrl extends Bundle {
  val swJobsEn = Bool()

  // DefaultTuner advertises the Target Link Speed instead of 4 GT/s
  val hwFullRate = Bool()
  val autoFinishEn = Bool()
  val finishWatermark = UInt(LogPhyTrainerParams.residencyWidth.W)

  // Timeout of a training state in cycles, 0 for none
  val timeoutCycles = UInt(LogPhyTrainerParams.residencyWidth.W)

  val job = Valid(new PhyTrainJob)

  val finish = Bool()
  val abort = Bool()
  val repeat = Bool()
  val fail = Bool()
  val phaseDone = Bool()
  val fifoPop = Bool()

  val swCalDone = Bool()

  val ourEdges = new EyeEdges
}

/** Status that software reads while it trains the Link. */
class VendorTrainerStatus(laneSlots: PhySlots) extends Bundle {
  val jobTaken = Bool()

  val jobBusy = Bool()
  val swActive = Bool()
  val waitingForJob = Bool()
  val sweepWaiting = Bool()

  val phaseReq = Valid(TxClockPhase())
  val txHold = Bool()
  val rxHold = Bool()

  val refused = Bool()
  val overflow = Bool()

  val calPending = Bool()

  val fifoLevel = UInt(log2Ceil(LogPhyTrainerParams.resultDepth + 1).W)
  val substate = LTSMState()
  val residencyLeft = UInt(LogPhyTrainerParams.residencyWidth.W)

  val remoteEdges = Valid(new EyeEdges)
  val remoteSwing = Valid(UInt(5.W))

  val result = Valid(new PhyTrainResultEntry(laneSlots))
}

/** Inputs for a build without training by software. */
object VendorTrainerCtrl {

  // Hardware tuner trains the Link
  def tieOff(c: VendorTrainerCtrl): Unit = {
    c.swJobsEn := false.B
    c.hwFullRate := false.B
    c.autoFinishEn := false.B
    c.finishWatermark := 0.U

    c.job.valid := false.B
    c.job.bits := 0.U.asTypeOf(chiselTypeOf(c.job.bits))
    c.finish := false.B
    c.abort := false.B
    c.repeat := false.B
    c.fail := false.B
    c.phaseDone := false.B
    c.timeoutCycles := UcieTiming.trainingTimeoutCycles.U
    c.fifoPop := false.B

    // Without a vendor block nothing completes a calibration, so MBINIT.CAL
    // waits
    c.swCalDone := false.B
    c.ourEdges := 0.U.asTypeOf(new EyeEdges)
  }
}

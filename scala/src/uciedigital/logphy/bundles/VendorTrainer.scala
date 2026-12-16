/*
  The software training surface at the register boundary
 */

package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._

// TRAIN_MODE's ts_override_en travels in another bundle
class VendorTrainerCtrl(afeParams: AfeParams) extends Bundle {
  val swJobsEn = Bool()
  // The hardware side advertises Target Link Speed, not 4 GT/s
  val hwFullRate = Bool()
  val autoFinishEn = Bool()
  val finishWatermark = UInt(LogPhyTrainerParams.residencyWidth.W)

  // The residency timeout in cycles, and 0 means none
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

class VendorTrainerStatus(afeParams: AfeParams) extends Bundle {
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

  val result = Valid(new PhyTrainResultEntry(afeParams))
}

object VendorTrainerCtrl {

  // One tie-off for every harness. With it the hardware side tunes.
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

    // With no vendor block nothing answers a calibration, so MBINIT.CAL waits
    c.swCalDone := false.B
    c.ourEdges := 0.U.asTypeOf(new EyeEdges)
  }
}

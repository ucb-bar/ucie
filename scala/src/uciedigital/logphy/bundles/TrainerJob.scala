package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import edu.berkeley.cs.uciedigital.common._

/** Test that software requests. The training state determines its direction.
  */
class PhyTrainJob extends Bundle {
  val testKind = TrainingTestType()
  val clockPhase = TxClockPhase()
  val substate = LTSMState()
}

/** Result of one test for software. `seq` distinguishes the results, and
  * `isRemote` means that the remote measured it.
  */
class PhyTrainResultEntry(laneSlots: PhySlots) extends Bundle {
  val slots = laneSlots

  val passVec = UInt(slots.count.W)
  val aggregatePass = Bool()

  val seq = UInt(4.W)

  val isRemote = Bool()
}

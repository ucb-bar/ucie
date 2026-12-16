/*
  The job and result that software exchanges with the trainer
 */

package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._

// No direction field, because each sub-state fixes it
class PhyTrainJob extends Bundle {
  val testKind = TrainingTestType()
  val clockPhase = TxClockPhase()
  val substate = LTSMState()
}

class PhyTrainResultEntry(afeParams: AfeParams) extends Bundle {
  val slots = afeParams.slots

  val passVec = UInt(slots.count.W)
  val aggregatePass = Bool()

  val seq = UInt(4.W)

  val isRemote = Bool()
}

/*
  The contract between the link training state machines and the Trainer
 */

package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._

object TrainingTestType extends ChiselEnum {
  val PointTest, EyeWidthSweep = Value
}

object PhyTrainActionKind extends ChiselEnum {
  val RunTest, FinishState = Value
}

// The Tx clock phase, in encoding order. The tuner owns the codes behind
// each one.
object TxClockPhase extends ChiselEnum {
  val Center, LeftEdge, RightEdge = Value
}

object PhyEyeDecisionKind extends ChiselEnum {
  val Repeat, Finish = Value
}

// Both sessions can be open at once, so name one
object PhyEyeDecisionTarget extends ChiselEnum {
  val TxRequester, RxResponder = Value
}

class PhyEyeDecision extends Bundle {
  val kind = PhyEyeDecisionKind()
  val target = PhyEyeDecisionTarget()
}

// Qualifies mbInitCalDone, because only MBINIT.CAL reports on that wire
object PhyCalKind extends ChiselEnum {
  val MbInitCal, TxSelfCal, RxClockCal = Value
}

// Only RXDESKEW asks for a clockPhase other than Center
class PhyTrainAction extends Bundle {
  val kind = PhyTrainActionKind()
  val testKind = TrainingTestType()
  val clockPhase = TxClockPhase()
}

class PhyTrainResult(afeParams: AfeParams) extends Bundle {
  val pass = Vec(afeParams.mbLanes, Bool())
  val validPass = Bool()
}

// The controller's side. The tuner owns the phase, so `done` says only that
// the asked phase is applied and settled. With no eye learned at this speed
// the tuner keeps the phase it has and still answers.
class TxClockPhaseControlIO extends Bundle {
  val req = Output(Valid(TxClockPhase()))
  val done = Input(Bool())
}

// remoteResult is the remote's report on our Transmitter
class MbTrainBridgeIO(afeParams: AfeParams) extends Bundle {
  val action = Flipped(Decoupled(new PhyTrainAction))
  val result = Decoupled(new PhyTrainResult(afeParams))

  val remoteResult = Decoupled(new PhyTrainResult(afeParams))
}

class MbTrainRequesterCtrlIO(afeParams: AfeParams) extends Bundle {
  val req = new Bundle {
    val readyForReq = Input(Bool())
    val start = Output(Bool())
    val testKind = Output(TrainingTestType())
    val clockPhase = Output(TxClockPhase())
    val complete = Output(Bool())
  }

  val resp = new Bundle {
    val inProgress = Input(Bool())
    val done = Input(Bool())
    val results = Flipped(Valid(Vec(afeParams.mbLanes, UInt(1.W))))
  }
}

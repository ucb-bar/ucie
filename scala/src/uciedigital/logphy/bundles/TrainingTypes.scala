package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.AfeParams

/** Data to Clock tests, at one point of the eye or as a sweep over it. */
object TrainingTestType extends ChiselEnum {
  val PointTest, EyeWidthSweep = Value
}

/** Tuner's requests in a training state, either another test or the end of the
  * state.
  */
object PhyTrainActionKind extends ChiselEnum {
  val RunTest, FinishState = Value
}

/** Tx clock phases, in the order of the encoding. The tuner has the PHY's code
  * for each one.
  */
object TxClockPhase extends ChiselEnum {
  val Center, LeftEdge, RightEdge = Value
}

/** Tuner's decision after each step of an eye sweep. */
object PhyEyeDecisionKind extends ChiselEnum {
  val Repeat, Finish = Value
}

/** Sweep to which a decision belongs, as both can be open at the same time.
  */
object PhyEyeDecisionTarget extends ChiselEnum {
  val TxRequester, RxResponder = Value
}

/** Tuner's decision with its sweep. */
class PhyEyeDecision extends Bundle {
  val kind = PhyEyeDecisionKind()
  val target = PhyEyeDecisionTarget()
}

/** Calibrations that the tuner runs. `mbInitCalDone` reports only MBINIT.CAL.
  */
object PhyCalKind extends ChiselEnum {
  val MbInitCal, TxSelfCal, RxClockCal = Value
}

/** Tuner's next request. `clockPhase` is the phase that an Rx point test
  * requests from the remote.
  */
class PhyTrainAction extends Bundle {
  val kind = PhyTrainActionKind()
  val testKind = TrainingTestType()
  val clockPhase = TxClockPhase()
}

/** Result of a test for each Lane and in total. */
class PhyTrainResult(afeParams: AfeParams) extends Bundle {
  val pass = Vec(afeParams.mbLanes, Bool())

  // Lanes that were on at both ends during the test. A Lane that is off has no
  // result.
  val used = UInt(afeParams.mbLanes.W)

  // All Lanes together, valid if the test used the aggregate comparison
  val cumulative = Valid(Bool())
  val validPass = Bool()
}

/** Controller's request for a Tx clock phase. `done` means that the phase is
  * set and has settled. A tuner that hasn't measured the eye at this rate keeps
  * its current phase, but still has to answer.
  */
class TxClockPhaseControlIO extends Bundle {
  val req = Output(Valid(TxClockPhase()))
  val done = Input(Bool())
}

/** Connects the training states to the trainer. `remoteResult` is the remote's
  * result for our Transmitter.
  */
class MbTrainBridgeIO(afeParams: AfeParams) extends Bundle {
  val action = Flipped(Decoupled(new PhyTrainAction))
  val result = Decoupled(new PhyTrainResult(afeParams))

  val remoteResult = Decoupled(new PhyTrainResult(afeParams))
}

/** Training state's request for a test, with the result. */
class MbTrainRequesterCtrlIO(afeParams: AfeParams) extends Bundle {
  val req = new Bundle {
    val readyForReq = Input(Bool())
    val start = Output(Bool())
    val testKind = Output(TrainingTestType())
    val clockPhase = Output(TxClockPhase())
    val complete = Output(Bool())
  }

  val resp = new Bundle {
    val done = Input(Bool())
    val results = Flipped(Valid(new D2CTestResults(afeParams.mbLanes)))
  }
}

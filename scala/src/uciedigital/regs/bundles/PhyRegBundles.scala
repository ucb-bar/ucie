package edu.berkeley.cs.uciedigital.regs

import chisel3._
import chisel3.util.Valid

/** Fields of PHY Status. */
class PhyStatusFields extends Bundle {
  val rxTerminationStatus = Bool()
  val txEqStatus = Bool()

  // Remote's values, valid once the Link has exchanged them
  val clockModeStatus = Valid(Bool())
  val clockPhaseStatus = Valid(Bool())

  val laneReversal = Bool()
  val iqCorrectionParam = UInt(6.W)
  val eqPresetSetting = UInt(4.W)
  val tarrStatus = Bool()
}

/** Fields of the two error logs. */
class ErrorLogFields extends Bundle {
  // In the encoding of Error Log 0
  val state = UInt(8.W)
  val laneReversal = Bool()
  val widthDegrade = Bool()

  // The two bits above belong to a Link that trains or is up
  val linkValid = Bool()
}

/** Status and logs of the Physical Layer. */
class PhyToRegs(val numModules: Int) extends Bundle {
  val phyStatus = new PhyStatusFields
  val errorLog = Vec(numModules, new ErrorLogFields)
  val errLog1Set = Vec(numModules, Vec(4, Bool()))
  val currentLaneMap = Vec(numModules, Valid(UInt(64.W)))

  // Progress of the training, for the Runtime Link Test
  val linkTestTried = Bool()
  val retrainBegins = Bool()
  val retrainOver = Bool()

  val trainingPaused = Bool()
  val resumeTrainingDone = Bool()
}

/** Capabilities of this part's PHY, encoded as in PHY Capability. */
class PhyCapabilityFields extends Bundle {
  val terminatedLink = Bool()
  val txEqSupport = Bool()
  val txVswingCode = UInt(5.W)
  val rxClockMode = UInt(2.W)
  val rxClockPhase = UInt(2.W)
  val tarrSupport = Bool()
}

/** Converts the build settings to these fields. */
object PhyCapabilityFields {
  def fromParams(pc: PhyCapabilityRegParams): PhyCapabilityFields = {
    val w = Wire(new PhyCapabilityFields)
    w.terminatedLink := pc.terminatedLink.B
    w.txEqSupport := pc.txEqSupport.B
    w.txVswingCode := pc.txVswingCode.U
    w.rxClockMode := pc.rxClockModeSupport.U
    w.rxClockPhase := pc.rxClockPhaseSupport.U
    w.tarrSupport := pc.tarrSupport.B
    w
  }
}

/** Fields of PHY Control. */
class PhyControlFields extends Bundle {
  val rxTerminationControl = Bool()
  val txEqEnable = Bool()
  val rxClockModeSelect = Bool()
  val rxClockPhaseSelect = Bool()
  val forceX8Width = Bool()
  val forceIqEnable = Bool()
  val forceIqParam = UInt(6.W)
  val forceTxEqPreset = Bool()
  val forceTxEqPresetSetting = UInt(4.W)
  val tarrEnable = Bool()
}

/** Software's settings for the Physical Layer. */
class RegsToPhy(val numModules: Int) extends Bundle {
  val phyControl = new PhyControlFields
  val phyInitControl = UInt(3.W)
  val txVswingCode = UInt(5.W)
  val resumeTrainingPending = Bool()
  val ts1 = Vec(numModules, UInt(32.W))
  val ts2 = Vec(numModules, UInt(32.W))
  val ts3 = Vec(numModules, UInt(64.W))
  val ts4 = Vec(numModules, UInt(32.W))
  val applyLaneRepair = Vec(numModules, Bool())
  val laneRepairId = Vec(numModules, UInt(7.W))
  val injectStuckAt = Bool()
  val linkTestBusy = Bool()
  val remoteLinkErrorLogged = Bool()
}

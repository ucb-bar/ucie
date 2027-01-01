package edu.berkeley.cs.uciedigital.regs

import chisel3._
import chisel3.util.{Cat, Valid}
import freechips.rocketchip.regmapper.{
  RegField,
  RegFieldAccessType,
  RegFieldDesc,
  RegWriteFn
}

/** Offsets of the Physical Layer's registers in their block. */
object PhyOffsets {
  val PhyCapability = 0x1000
  val PhyControl = 0x1004
  val PhyStatus = 0x1008
  val PhyInitDebug = 0x100c
  val TrainingSetup1 = 0x1010
  val TrainingSetup2 = 0x1020
  val TrainingSetup3 = 0x1030
  val TrainingSetup4 = 0x1050
  val CurrentLaneMap = 0x1060
  val ErrorLog0 = 0x1080
  val ErrorLog1 = 0x1090

  // Several modules use 1134h to 1140h in steps of 4 bytes
  val ClockTrackValidSbRepair = 0x1134
  val RuntimeLinkTestControl = 0x1100
  val RuntimeLinkTestStatus = 0x1108
  val NullCapability = 0x1200
}

/** Physical Layer's registers that all modules share. They hold capability,
  * control and status, the training pauses for debugging and the Runtime Link
  * Test.
  *
  *   - Busy of that test ends only with the attempt and stays set through a
  *     reset of the controller.
  *   - Resume counts only while the training is paused.
  *   - Values that the remote advertised hold until the next exchange.
  */
class LogPhyRegsGlobal(
    f: RegFieldTypes,
    params: UcieRegParams,
    phyIn: PhyToRegs,
    phyOut: RegsToPhy,
    capability: PhyCapabilityFields
) {
  import PhyOffsets._
  val n = params.numModules
  val pc = params.phyCapability
  val isStandard = params.packageType == UciePackageType.Standard
  def b(x: Boolean): Int = if (x) 1 else 0

  // Firmware sets these through PART_CAPABILITY in the vendor block
  val phyCapabilityFields: Seq[RegField] = Seq(
    f.RsvdP(3, "phy_cap_rsvd_2_0"),
    f.RO(
      1,
      capability.terminatedLink.asUInt,
      "terminated_link",
      "PHY Capability Terminated Link"
    ),
    f.RO(
      1,
      capability.txEqSupport.asUInt,
      "txeq_support",
      "PHY Capability TXEQ supported"
    ),
    f.RO(
      5,
      capability.txVswingCode,
      "tx_vswing",
      "PHY Capability Supported Tx Vswing encoding"
    ),
    f.RsvdP(1, "phy_cap_rsvd_10"),
    f.RO(
      2,
      capability.rxClockMode,
      "rx_clock_mode",
      "PHY Capability Rx Clock Mode support <=32 GT/s"
    ),
    f.RO(
      2,
      capability.rxClockPhase,
      "rx_clock_phase",
      "PHY Capability Rx Clock Phase support <=32 GT/s"
    ),
    f.HWInit(
      1,
      b(isStandard),
      "package_type",
      "PHY Capability Package type (1b Standard, 0b Advanced)"
    ),
    f.HWInit(
      1,
      b(pc.tcmSupport),
      "tcm_support",
      "PHY Capability Tightly Coupled Mode support"
    ),
    f.RO(
      1,
      capability.tarrSupport.asUInt,
      "tarr_support",
      "PHY Capability TARR support"
    ),
    f.RsvdP(14, "phy_cap_rsvd_31_18")
  )

  // ===========================================================================
  // PHY Control
  // ===========================================================================
  val rxTermCtrl = f.RWFollowing(
    capability.terminatedLink.asUInt,
    b(pc.terminatedLink),
    "rx_term_ctrl",
    "PHY Control Rx Terminated Control"
  )
  val txEqEn = f.RW(1, 0, "tx_eq_en", "PHY Control Tx Eq Enable")

  // Without Strobe Mode (support other than 00b) there is no choice, so bit 5
  // reads 1, which is also what is sent
  val rxClkModeSel = f.RWHeldHigh(
    capability.rxClockMode =/= 0.U,
    b(pc.rxClockModeSupport != 0x0),
    "rx_clk_mode_sel",
    "PHY Control Rx Clock Mode Select"
  )
  val rxClkPhaseSel =
    f.RW(1, 0, "rx_clk_phase_sel", "PHY Control Rx Clock Phase Select")
  val forceX8Applicable = isStandard && params.maxLinkWidth == 16
  val forceX8 =
    if (forceX8Applicable)
      Some(
        f.RW(
          1,
          0,
          "force_x8",
          "PHY Control Force x8 Width Mode in a UCIe-S x16 Module (debug)"
        )
      )
    else None

  // Force fields are only for rates above 32 GT/s, so nothing uses them
  val forceIqEn = f.RW(
    1,
    0,
    "force_iq_en",
    "PHY Control Force I/Q Correction Enable (>32 GT/s only)"
  )
  val forceIqParam =
    f.RW(6, 0, "force_iq_param", "PHY Control Force I/Q Correction Parameter")
  val forceTxEqPreset = f.RW(
    1,
    0,
    "force_txeq_preset",
    "PHY Control Force Tx EQ Preset (>32 GT/s only)"
  )
  val forceTxEqPresetSetting =
    f.RW(
      4,
      0,
      "force_txeq_preset_setting",
      "PHY Control Force Tx EQ Preset Setting"
    )
  val tarrEn =
    f.RW(1, 0, "tarr_en", "PHY Control TARR enabled for negotiation")

  phyOut.phyControl.rxTerminationControl := rxTermCtrl.reg

  // Software can set bit 4 without a Tx equalizer
  phyOut.phyControl.txEqEnable := capability.txEqSupport && txEqEn.reg.asBool

  // Bits 5 and 6 are sent to the remote, so only a mode that the capability
  // allows is requested
  phyOut.phyControl.rxClockModeSelect := rxClkModeSel.reg
  phyOut.phyControl.rxClockPhaseSelect := rxClkPhaseSel.reg.asBool &&
    (capability.rxClockPhase === 1.U || capability.rxClockPhase === 2.U)
  phyOut.phyControl.forceX8Width := forceX8.map(_.reg).getOrElse(0.U)
  phyOut.phyControl.forceIqEnable := forceIqEn.reg
  phyOut.phyControl.forceIqParam := forceIqParam.reg
  phyOut.phyControl.forceTxEqPreset := forceTxEqPreset.reg
  phyOut.phyControl.forceTxEqPresetSetting := forceTxEqPresetSetting.reg
  phyOut.phyControl.tarrEnable := capability.tarrSupport && tarrEn.reg.asBool

  // The only capability that is sent to the remote unchanged
  phyOut.txVswingCode := capability.txVswingCode

  val phyControlFields: Seq[RegField] = Seq(
    f.RsvdP(3, "phy_ctrl_rsvd_2_0"),
    rxTermCtrl.field,
    txEqEn.field,
    rxClkModeSel.field,
    rxClkPhaseSel.field,
    f.RsvdP(1, "force_x32"),
    forceX8.map(_.field).getOrElse(f.RsvdP(1, "force_x8_rsvd")),
    forceIqEn.field,
    forceIqParam.field,
    forceTxEqPreset.field,
    forceTxEqPresetSetting.field,
    tarrEn.field,
    f.RsvdP(10, "phy_ctrl_rsvd_31_22")
  )

  // ===========================================================================
  // PHY Status, Initialization and Debug
  // ===========================================================================
  val st = phyIn.phyStatus

  // Holds until the next exchange, however the Link ends. Only a reset of the
  // registers clears it.
  def advertised(value: Valid[Bool]): UInt = {
    val reg = f.nonStickyReg(1, 0)
    when(value.valid) { reg := value.bits.asUInt }
    reg
  }
  val phyStatusFields: Seq[RegField] = Seq(
    f.RsvdP(3, "phy_status_rsvd_2_0"),
    f.RO(
      1,
      st.rxTerminationStatus.asUInt,
      "rx_term_status",
      "PHY Status Rx Termination Status"
    ),
    f.RO(1, st.txEqStatus.asUInt, "tx_eq_status", "PHY Status Tx Eq Status"),
    f.RO(
      1,
      advertised(st.clockModeStatus),
      "clock_mode_status",
      "PHY Status Clock Mode Status"
    ),
    f.RO(
      1,
      advertised(st.clockPhaseStatus),
      "clock_phase_status",
      "PHY Status Clock Phase Status"
    ),
    f.RO(
      1,
      st.laneReversal.asUInt,
      "lane_reversal",
      "PHY Status Lane Reversal within Module"
    ),
    f.RO(
      6,
      st.iqCorrectionParam,
      "iq_correction_param",
      "PHY Status I/Q Correction Parameter"
    ),
    f.RO(
      4,
      st.eqPresetSetting,
      "eq_preset_setting",
      "PHY Status EQ Preset Setting"
    ),
    f.RO(1, st.tarrStatus.asUInt, "tarr_status", "PHY Status TARR operational"),
    f.RsvdP(13, "phy_status_rsvd_31_19")
  )

  // There is no Test and Compliance block, so only 000b to 010b pause the
  // training
  val initControl = f.RW(
    3,
    0,
    "init_control",
    "0 trains to Active, 1 pauses in MBINIT, 2 pauses at the start of " +
      "MBTRAIN. Others act like 0"
  )

  // Bit 5 is RW, as two paused dies have no timeouts and need a way to
  // continue. It clears when the pause ends for any reason, also by a reset of
  // the controller.
  val resumeTraining = f.RWautoClear(
    hwDone = phyIn.resumeTrainingDone || !phyIn.trainingPaused,
    ignoreWhen = !phyIn.trainingPaused,
    name = "resume_training",
    description = "Change from 0 to 1 ends the pause. Ignored outside of one"
  )
  phyOut.phyInitControl := initControl.reg
  phyOut.resumeTrainingPending := resumeTraining.pending

  val phyInitDebugFields: Seq[RegField] = Seq(
    initControl.field,
    f.RsvdP(2, "phy_init_rsvd_4_3"),
    resumeTraining.field,
    f.RsvdP(26, "phy_init_rsvd_31_6")
  )

  // ===========================================================================
  // Runtime Link Test
  // ===========================================================================
  // One register with a field for each module. Modules that don't exist read as
  // RsvdP.
  def applyRepair(m: Int, bit: Int): RegField =
    if (m < n) {
      val fld = f.RW(
        1,
        0,
        s"apply_module${m}_lane_repair",
        s"Runtime Link Test Control Apply Module $m Lane Repair"
      )
      phyOut.applyLaneRepair(m) := fld.reg
      fld.field
    } else f.RsvdP(1, s"apply_module${m}_lane_repair_rsvd")

  def repairId(m: Int, hi: Int, lo: Int): RegField =
    if (m < n) {
      val fld = f.RW(
        7,
        0,
        s"module${m}_lane_repair_id",
        s"Runtime Link Test Control Module $m Lane repair id"
      )
      phyOut.laneRepairId(m) := fld.reg
      fld.field
    } else f.RsvdP(7, s"module${m}_lane_repair_id_rsvd")

  // Takes effect in the next Retrain, so software clears it
  val injectStuckAt = f.RW(
    1,
    0,
    "inject_stuck_at",
    "Runtime Link Test Control Inject Stuck-at fault"
  )
  phyOut.injectStuckAt := injectStuckAt.reg

  // Stored with the request, so a reset of the controller loses neither
  val linkTestBusy = f.nonStickyReg(1, 0)

  // Write just as Busy ends is a new request, so it sets Busy again
  val startAuto = f.W1SPending(
    hwDone = linkTestBusy.asBool,
    name = "runtime_link_test_start",
    description = "Runtime Link Test Control Start (HW clears when Busy sets)"
  )

  // Retrain takes the request from the clock before it began, as its encoding
  // is from that clock. A later one waits for the next Retrain.
  val requestWaits = f.nonStickyReg(1, 0)
  requestWaits := linkTestBusy.asBool && !startAuto.fire
  val takenByRetrain = f.nonStickyReg(1, 0)
  when(startAuto.fire || phyIn.retrainOver) {
    takenByRetrain := 0.U
  }.elsewhen(phyIn.retrainBegins) {
    takenByRetrain := requestWaits
  }

  // Tried once the Retrain that took it is over, however it ended, or it would
  // act on the next Link. A Link that fails without a Retrain, or in its first
  // training, has tried nothing.
  when(startAuto.fire) {
    linkTestBusy := 1.U
  }.elsewhen(
    phyIn.linkTestTried || takenByRetrain.asBool && phyIn.retrainOver
  ) {
    linkTestBusy := 0.U
  }
  phyOut.linkTestBusy := linkTestBusy.asBool

  val (m3RepairLo, m3RepairHi) =
    if (n >= 4)
      splitRwField(
        3,
        4,
        "module3_lane_repair_id",
        "Runtime Link Test Control Module 3 Lane repair id"
      )
    else
      (
        f.RsvdP(3, "module3_lane_repair_id_rsvd_lo"),
        f.RsvdP(4, "module3_lane_repair_id_rsvd_hi")
      )

  val rltControlWord0: Seq[RegField] = Seq(
    f.RsvdP(2, "rlt_ctrl_1_0"),
    applyRepair(0, 2),
    applyRepair(1, 3),
    applyRepair(2, 4),
    applyRepair(3, 5),
    startAuto.field,
    injectStuckAt.field,
    repairId(0, 14, 8),
    repairId(1, 21, 15),
    repairId(2, 28, 22),
    m3RepairLo
  )
  val rltControlWord1: Seq[RegField] = Seq(
    m3RepairHi,
    f.RsvdP(28, "rlt_ctrl_rsvd_63_36")
  )

  val rltStatusFields: Seq[RegField] = Seq(
    f.RO(
      1,
      linkTestBusy,
      "runtime_link_test_busy",
      "Runtime Link Test Status Busy"
    ),
    f.RsvdZ(31, "rlt_status_rsvd_31_1")
  )

  def splitRwField(
      loWidth: Int,
      hiWidth: Int,
      name: String,
      description: String
  ): (RegField, RegField) = {
    val total = loWidth + hiWidth
    val reg = withReset(f.nonStickyReset)(RegInit(0.U(total.W)))
    phyOut.laneRepairId(3) := reg
    val loValid = WireDefault(false.B)
    val hiValid = WireDefault(false.B)
    val loData = WireDefault(0.U(loWidth.W))
    val hiData = WireDefault(0.U(hiWidth.W))
    val loWrite = RegWriteFn { (valid, data) =>
      loValid := valid
      loData := data(loWidth - 1, 0)
      true.B
    }
    val hiWrite = RegWriteFn { (valid, data) =>
      hiValid := valid
      hiData := data(hiWidth - 1, 0)
      true.B
    }
    when(loValid || hiValid) {
      reg := Cat(
        Mux(hiValid, hiData, reg(total - 1, loWidth)),
        Mux(loValid, loData, reg(loWidth - 1, 0))
      )
    }
    val loDesc = RegFieldDesc(
      s"${name}_lo",
      s"$description (low bits)",
      access = RegFieldAccessType.RW,
      reset = Some(0)
    )
    val hiDesc = RegFieldDesc(
      s"${name}_hi",
      s"$description (high bits)",
      access = RegFieldAccessType.RW,
      reset = Some(0)
    )
    (
      RegField(loWidth, reg(loWidth - 1, 0), loWrite, Some(loDesc)),
      RegField(hiWidth, reg(total - 1, loWidth), hiWrite, Some(hiDesc))
    )
  }

  def entries(base: BigInt): Seq[RegField.Map] = {
    def at(off: Int): Int = (base + off).toInt
    Seq(
      at(PhyCapability) -> phyCapabilityFields,
      at(PhyControl) -> phyControlFields,
      at(PhyStatus) -> phyStatusFields,
      at(PhyInitDebug) -> phyInitDebugFields,
      at(RuntimeLinkTestControl) -> rltControlWord0,
      at(RuntimeLinkTestControl + 4) -> rltControlWord1,
      at(RuntimeLinkTestStatus) -> rltStatusFields,
      at(NullCapability) -> Seq(
        f.HWInit(32, 0, "null_ext_cap", "NULL Extended Capability DWORD")
      )
    )
  }
}

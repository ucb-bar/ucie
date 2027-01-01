package edu.berkeley.cs.uciedigital.regs

import chisel3._
import chisel3.util.Cat
import freechips.rocketchip.regmapper.{
  RegField,
  RegFieldAccessType,
  RegFieldDesc,
  RegWriteFn
}

/** Physical Layer's registers for each module, with the test patterns, the
  * current Lane map and the error logs. If hardware and software write the Lane
  * map in the same clock, hardware's value is stored.
  */
class LogPhyRegsPerModule(
    f: RegFieldTypes,
    params: UcieRegParams,
    phyIn: PhyToRegs,
    phyOut: RegsToPhy
) {
  import PhyOffsets._
  val n = params.numModules

  def laneMapHalf(
      m: Int,
      hwHalf: UInt,
      name: String,
      description: String
  ): RegField = {
    val reg = withReset(f.nonStickyReset)(RegInit(0.U(32.W)))
    when(phyIn.currentLaneMap(m).valid) { reg := hwHalf }
    val writeFn = RegWriteFn { (valid, data) =>
      when(valid && !phyIn.currentLaneMap(m).valid) { reg := data }
      true.B
    }
    val d = RegFieldDesc(
      name,
      description,
      access = RegFieldAccessType.RW,
      reset = Some(0),
      volatile = true
    )
    RegField(32, reg, writeFn, Some(d))
  }

  def moduleEntries(base: BigInt, m: Int): Seq[RegField.Map] = {
    def at(off: Int, stride: Int): Int = (base + off + stride * m).toInt

    val ts1Data = f.RW(
      3,
      0,
      s"ts1_data_pattern_m$m",
      "Training Setup 1 Data pattern (0 LFSR, 1 Per-Lane ID, others not built)"
    )
    val ts1Valid =
      f.RW(3, 0, s"ts1_valid_pattern_m$m", "Training Setup 1 Valid pattern")
    val ts1ClkPhase =
      f.RW(4, 0, s"ts1_clock_phase_m$m", "Training Setup 1 Clock Phase control")
    val ts1Mode = f.RW(
      1,
      0,
      s"ts1_training_mode_m$m",
      "Training Setup 1 Training mode (0 continuous, 1 burst)"
    )
    val ts1Burst = f.RW(
      16,
      0x4,
      s"ts1_burst_count_m$m",
      "Training Setup 1 Burst Count in UI, a multiple of 8, or of 16 for " +
        "Lane IDs. The reset value 4 is neither, so set it before the " +
        "override"
    )
    phyOut.ts1(m) := Cat(
      0.U(5.W),
      ts1Burst.reg,
      ts1Mode.reg,
      ts1ClkPhase.reg,
      ts1Valid.reg,
      ts1Data.reg
    )
    val ts1Fields = Seq(
      ts1Data.field,
      ts1Valid.field,
      ts1ClkPhase.field,
      ts1Mode.field,
      ts1Burst.field,
      f.RsvdP(5, s"ts1_rsvd_31_27_m$m")
    )

    val ts2Idle =
      f.RW(16, 0x4, s"ts2_idle_count_m$m", "Training Setup 2 Idle count in UI")
    val ts2Iters =
      f.RW(16, 0x4, s"ts2_iterations_m$m", "Training Setup 2 Iterations")
    phyOut.ts2(m) := Cat(ts2Iters.reg, ts2Idle.reg)
    val ts2Fields = Seq(ts2Idle.field, ts2Iters.field)

    val ts3Lo =
      f.RW(32, 0, s"ts3_lane_mask_lo_m$m", "Training Setup 3 Lane mask")
    val ts3Hi =
      f.RW(32, 0, s"ts3_lane_mask_hi_m$m", "Training Setup 3 Lane mask")
    phyOut.ts3(m) := Cat(ts3Hi.reg, ts3Lo.reg)

    val ts4Repair = f.RW(
      4,
      0,
      s"ts4_repair_lane_mask_m$m",
      "Training Setup 4 Repair Lane mask"
    )
    val ts4PerLane = f.RW(
      12,
      0,
      s"ts4_max_err_per_lane_m$m",
      "Training Setup 4 Max error threshold per Lane"
    )
    val ts4Aggr = f.RW(
      16,
      0,
      s"ts4_max_err_aggregate_m$m",
      "Training Setup 4 Max error threshold aggregate, only stored, as the " +
        "tests compare per Lane"
    )
    phyOut.ts4(m) := Cat(ts4Aggr.reg, ts4PerLane.reg, ts4Repair.reg)
    val ts4Fields = Seq(ts4Repair.field, ts4PerLane.field, ts4Aggr.field)

    val hw = phyIn.currentLaneMap(m).bits
    val clmLo =
      laneMapHalf(m, hw(31, 0), s"current_lane_map_lo_m$m", "Current Lane Map")
    val clmHi =
      laneMapHalf(m, hw(63, 32), s"current_lane_map_hi_m$m", "Current Lane Map")

    val el0StateN = f.ROS(8, 0, s"err_log0_state_n_m$m", "Error Log 0 State N")
    val el0LaneRev =
      f.ROS(1, 0, s"err_log0_lane_reversal_m$m", "Error Log 0 Lane Reversal")
    val el0WidthDeg = f.ROS(
      1,
      0,
      s"err_log0_width_degrade_m$m",
      "Error Log 0 Width Degrade (Standard package)"
    )
    val el0StateNm1 =
      f.ROS(8, 0, s"err_log0_state_nm1_m$m", "Error Log 0 State N-1")
    val el0StateNm2 =
      f.ROS(8, 0, s"err_log0_state_nm2_m$m", "Error Log 0 State N-2")
    val el1StateNm3 =
      f.ROS(8, 0, s"err_log1_state_nm3_m$m", "Error Log 1 State N-3")
    val el1Flags = f.RW1CS(
      4,
      phyIn.errLog1Set(m).asUInt,
      s"err_log1_flags_m$m",
      "Lowest bit first, state timeout, sideband timeout, remote LinkError, " +
        "internal error"
    )

    // Bit 10 as a level. Clearing it ends a LinkError that the remote
    // requested.
    if (m == 0) phyOut.remoteLinkErrorLogged := el1Flags.reg(2)

    // State N is the LTSM's current state, the others are the ones before it.
    // Sticky, so a Link that goes down only adds one more state. Only a chip
    // reset clears them.
    val elog = phyIn.errorLog(m)
    when(elog.state =/= el0StateN.reg) {
      el0StateN.reg := elog.state
      el0StateNm1.reg := el0StateN.reg
      el0StateNm2.reg := el0StateNm1.reg
      el1StateNm3.reg := el0StateNm2.reg
    }

    // Holds once the Link is down, to describe the Link that failed
    when(elog.linkValid) {
      el0LaneRev.reg := elog.laneReversal
      el0WidthDeg.reg := elog.widthDegrade
    }

    val errorLog0Fields = Seq(
      el0StateN.field,
      el0LaneRev.field,
      el0WidthDeg.field,
      f.RsvdZ(6, s"err_log0_rsvd_15_10_m$m"),
      el0StateNm1.field,
      el0StateNm2.field
    )
    val errorLog1Fields = Seq(
      el1StateNm3.field,
      el1Flags.field,
      f.RsvdZ(20, s"err_log1_rsvd_31_12_m$m")
    )

    // No Lane is redundant, so this reads No Repair. A 0 would mean Repaired.
    val repairFields = Seq(
      // This register also applies to Standard Package, unlike the one for
      // Advanced Package
      f.RO(
        4,
        0xf.U,
        "trdck_p_repair",
        "Repair address of TRDCK_P, Fh for no repair"
      ),
      f.RO(
        4,
        0xf.U,
        "rrdck_p_repair",
        "Repair address of RRDCK_P, Fh for no repair"
      ),
      f.RO(
        2,
        3.U,
        "trdvld_p_repair",
        "Repair address of TRDVLD_P, 3 for no repair"
      ),
      f.RO(
        2,
        3.U,
        "rrdvld_p_repair",
        "Repair address of RRDVLD_P, 3 for no repair"
      ),
      f.RsvdP(4, "ctv_repair_rsvd_15_12"),

      // Sideband encodings don't apply here
      f.RO(
        4,
        0.U,
        "sb_tx_repair",
        "Sideband Transmitter repair. A Standard Package has none"
      ),
      f.RO(
        4,
        0.U,
        "sb_rx_repair",
        "Sideband Receiver repair. A Standard Package has none"
      ),
      f.RsvdP(8, "ctv_repair_rsvd_31_24")
    )

    Seq(
      at(TrainingSetup1, 4) -> ts1Fields,
      at(TrainingSetup2, 4) -> ts2Fields,
      at(TrainingSetup3, 8) -> Seq(ts3Lo.field),
      (at(TrainingSetup3, 8) + 4) -> Seq(ts3Hi.field),
      at(TrainingSetup4, 4) -> ts4Fields,
      at(CurrentLaneMap, 8) -> Seq(clmLo),
      (at(CurrentLaneMap, 8) + 4) -> Seq(clmHi),
      at(ErrorLog0, 4) -> errorLog0Fields,
      at(ErrorLog1, 4) -> errorLog1Fields,
      at(ClockTrackValidSbRepair, 4) -> repairFields
    )
  }

  def entries(base: BigInt): Seq[RegField.Map] =
    (0 until n).flatMap(m => moduleEntries(base, m))
}

package edu.berkeley.cs.uciedigital.config

import edu.berkeley.cs.uciedigital.common.SpeedMode

/** Analog front end. */
case class AfeSettings(
    serRatio: Int = 32, // 8, 16, 32, ... UI per Lane in one word
    lanes: Int = 16, // 8 or 16
    separateDivClocks: Boolean = false // One clock, or one per direction
)

/** Widths of FDI and RDI. */
case class InterfaceSettings(
    bytes: Int = 64, // 64, 128, 256 or 512 bytes in one word
    ncWidth: Int = 32 // 8, 16 or 32 bits of sideband
)

/** Credits and queues of the sideband, in packets. */
case class SidebandSettings(
    sbCredits: Int = 32, // 5 to 32
    msgQueueDepth: Int = 32, // sbCredits or more
    completionQueueDepth: Int = 32, // 32 or more
    regRequestQueueDepth: Int = 32, // sbCredits or more
    otherQueueDepth: Int = 32 // sbCredits or more
)

/** Reset values of registers. Software can change them. */
case class RegisterResets(
    maxLinkSpeedGTs: Int = 24, // 4, 8, 12, 16, 24 or 32
    terminatedAtRate: Set[Int] = Set.empty, // GT/s with Rx termination
    txEqSupport: Boolean = true, // Required above 16 GT/s
    txVswingCode: Int = 1,
    rxClockModeSupport: Int = 0, // 0 strobe or continuous, 2 continuous
    rxClockPhaseSupport: Int = 0,
    txWordsInPhy: Int = 5, // Words that the PHY can hold, by direction
    rxWordsInPhy: Int = 6
)

/** Settings of a build, described in docs/configuration.md. */
case class UcieSettings(
    afe: AfeSettings = AfeSettings(),
    interfaces: InterfaceSettings = InterfaceSettings(),
    sideband: SidebandSettings = SidebandSettings(),
    resetValues: RegisterResets = RegisterResets(),
    formats: Set[Int] = Set.empty, // Flit formats beside Raw, from 2 to 6
    retryBufferRows: Int = 64, // Words in the retry buffer of the formats
    interrupts: Boolean = true
) extends SettingsToParams {
  SettingsCheck(this)
}

/** Presets, each with only what differs from the defaults. */
object UcieSettings {

  /** For the PHY of this repository. */
  def ownPhy: UcieSettings = UcieSettings(
    afe = AfeSettings(separateDivClocks = true),
    resetValues = RegisterResets(
      terminatedAtRate = SpeedMode.gtsPerCode.toSet,
      rxClockModeSupport = 2
    )
  )

  // As in UCIE_SETTINGS="preset=ownPhy"
  def presets: Map[String, UcieSettings] = Map(
    "ownPhy" -> ownPhy
  )
}

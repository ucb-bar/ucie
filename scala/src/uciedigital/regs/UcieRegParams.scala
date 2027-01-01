package edu.berkeley.cs.uciedigital.regs

import chisel3.util.log2Ceil
import edu.berkeley.cs.uciedigital.common.{
  FlitFormatNumber,
  FlitParams,
  PhySlots,
  RetryRegs,
  SpeedMode
}
import edu.berkeley.cs.uciedigital.config.{AfeParams, UcieTiming}

/** Device types of the spec. Only the Root Port is built. */
object UcieDeviceType extends Enumeration {
  val RP, DSP, EP, USP, Retimer = Value
}

/** Package types of the spec. Only the Standard Package is built. */
object UciePackageType extends Enumeration {
  val Standard, Advanced = Value
}

/** Reset values of PHY Capability. */
case class PhyCapabilityRegParams(
    // Reset value of `rx_term_at_rate` in the vendor block, which software can
    // change. A rate that isn't in the map is unterminated.
    terminatedAtRate: Map[Int, Boolean],
    txEqSupport: Boolean,
    txVswingCode: Int,
    rxClockModeSupport: Int,
    rxClockPhaseSupport: Int,
    packageType: UciePackageType.Value = UciePackageType.Standard,
    tcmSupport: Boolean = false,
    tarrSupport: Boolean = false
) {
  // Set if any rate is terminated
  def terminatedLink: Boolean = terminatedAtRate.values.exists(identity)

  require(
    terminatedAtRate.keys.forall(SpeedMode.gtsPerCode.contains),
    "terminatedAtRate keys must be Table 9-8 data rates " +
      s"(${SpeedMode.gtsPerCode.mkString(", ")}), got " +
      s"(${terminatedAtRate.keys.toSeq.sorted.mkString(", ")})"
  )
  require(
    txVswingCode >= 0x1 && txVswingCode <= 0x10,
    s"txVswingCode must be a valid Tx Vswing encoding 0x1..0x10 (Table 9-47), got 0x${txVswingCode.toHexString}"
  )
  require(
    Set(0x0, 0x2).contains(rxClockModeSupport),
    s"rxClockModeSupport must be 0x0 or 0x2 (Table 9-47), got 0x${rxClockModeSupport.toHexString}"
  )
  require(
    Set(0x0, 0x1, 0x2).contains(rxClockPhaseSupport),
    s"rxClockPhaseSupport must be 0x0, 0x1, or 0x2 (Table 9-47), got 0x${rxClockPhaseSupport.toHexString}"
  )
}

/** Settings of the register block, and the address of each of its parts. The
  * map starts with the DVSEC of the Link, followed by the registers of the
  * Adapter and the Physical Layer, and then the vendor blocks. Only a Root Port
  * is supported.
  */
case class UcieRegParams(
    phyCapability: PhyCapabilityRegParams,
    baseAddress: BigInt = 0x0,
    deviceType: UcieDeviceType.Value = UcieDeviceType.RP,
    numModules: Int = 1,
    maxLinkWidth: Int,
    maxLinkSpeedGTs: Int,

    // Reset values of the vendor registers with these names
    txWordsInPhy: Int,
    rxWordsInPhy: Int,
    hasSbMailbox: Boolean = true,
    rawFormatCapable: Boolean = true,

    // Reset value of Raw Format Enable. The spec requires 0 for a Root Port, so
    // software has to set it for a remote that only supports Raw Format.
    rawFormatEnableReset: Boolean = false,

    // Flit formats of the Adapter
    flits: FlitParams = FlitParams(),

    // Shown only by the two vendor blocks. Software can change it in the PHY's
    // block.
    vendorId: Int = 0xd2de,
    hasVendorPhyBlock: Boolean = true,
    hasVendorD2dBlock: Boolean = false,
    includeRegNode: Boolean = true,
    includeInterruptNode: Boolean,

    // Reset value of TRAIN_TIMING.train_timeout_cycles, 8 ms
    trainTimeoutCycles: Int = UcieTiming.trainingTimeoutCycles,

    // Reset values of the PhyTimers registers, 8, 4 and 16 ms
    handshakeTimeoutCycles: Int = UcieTiming.trainingTimeoutCycles,
    resetMinCycles: Int = UcieTiming.resetMinResidencyCycles,
    linkErrorMinCycles: Int = UcieTiming.linkErrorMinResidencyCycles,

    // Reset value of ADAPTER_TIMING, 8 ms
    adapterTimeoutCycles: Int = UcieTiming.trainingTimeoutCycles,

    // Reset values for Retry. A replay timeout at 4 GT/s on x4 takes 48 us, so
    // the drain has time for two.
    retryDrainCycles: Int = UcieTiming.cyclesFor(128e-6),
    retryIgnoreNs: Int = 1000,

    // As long as the pause that it avoids, which costs up to five beats
    retryFillNops: Int = 8
) {
  require(
    retryIgnoreNs >= 0 && retryIgnoreNs < (1 << RetryRegs.ignoreWidth),
    s"retryIgnoreNs must fit ${RetryRegs.ignoreWidth} bits, got $retryIgnoreNs"
  )
  require(
    retryFillNops >= 0 && retryFillNops < (1 << RetryRegs.fillWidth),
    s"retryFillNops must fit ${RetryRegs.fillWidth} bits, got $retryFillNops"
  )
  def packageType: UciePackageType.Value = phyCapability.packageType
  require(
    vendorId >= 0 && vendorId <= 0xffff,
    s"vendorId must be a 16-bit value, got 0x${vendorId.toHexString}"
  )
  require(
    trainTimeoutCycles > 0 && trainTimeoutCycles < (1 << 24),
    s"trainTimeoutCycles must fit TRAIN_TIMING's 24 bits, got $trainTimeoutCycles"
  )
  Seq(
    handshakeTimeoutCycles,
    resetMinCycles,
    linkErrorMinCycles,
    adapterTimeoutCycles,
    retryDrainCycles
  ).foreach(c =>
    require(
      c > 0 && c < (1 << UcieTiming.timerWidth),
      s"A timer's reset value must fit ${UcieTiming.timerWidth} bits, got $c"
    )
  )
  require(
    UcieRegParams.speedEncoding.contains(maxLinkSpeedGTs),
    s"maxLinkSpeedGTs must be a UCIe rate, got $maxLinkSpeedGTs"
  )
  require(
    txWordsInPhy >= 1 && txWordsInPhy < (1 << AfeParams.wordsInPhyWidth),
    s"txWordsInPhy must be 1 to 15, got $txWordsInPhy"
  )
  require(
    rxWordsInPhy >= 0 && rxWordsInPhy < (1 << AfeParams.wordsInPhyWidth),
    s"rxWordsInPhy must be 0 to 15, got $rxWordsInPhy"
  )
  require(
    maxLinkSpeedGTs <= UcieRegParams.HighestSpeedGTs,
    s"${UcieRegParams.HighestSpeedGTs} GT/s is the highest rate, " +
      s"got $maxLinkSpeedGTs"
  )
  require(
    !flits.has68B || maxLinkSpeedGTs <= FlitFormatNumber.HighestSpeed68BGTs,
    s"68B flits run up to ${FlitFormatNumber.HighestSpeed68BGTs} GT/s, so " +
      s"leave Format 2 out for $maxLinkSpeedGTs GT/s"
  )
  require(
    numModules >= 1 && numModules <= 4,
    s"numModules must be in 1..4, got $numModules"
  )

  // Switch DSP needs a UiSRB, a Retimer its own capability bit and credits,
  // and an EP or USP another access type and reset value for Raw Format Enable
  require(
    deviceType == UcieDeviceType.RP,
    s"Only the registers of a Root Port are built, got $deviceType"
  )

  // Every host has the mailbox, and every build supports Raw Format
  require(hasSbMailbox, "a Root Port needs the sideband mailbox")
  require(rawFormatCapable, "without Raw Format no format is left to agree on")
  if (packageType == UciePackageType.Standard) {
    require(
      Seq(8, 16).contains(maxLinkWidth),
      s"Standard package supports only x8/x16, got x$maxLinkWidth"
    )
  } else {
    // APMW (Link Capability bit 20) only allows x32 or x64 for Advanced Package
    require(
      Seq(32, 64).contains(maxLinkWidth),
      s"Advanced package supports only x32/x64 (sec 9.5.1.4 APMW), " +
        s"got x$maxLinkWidth"
    )
  }

  def slots: PhySlots = PhySlots(maxLinkWidth)

  lazy val allocation: UcieRegAllocation = UcieRegMap(this)

  require(
    (baseAddress & (allocation.regionSize - 1)) == 0,
    s"baseAddress 0x${baseAddress.toString(16)} must be aligned to region size " +
      s"0x${allocation.regionSize.toString(16)}"
  )
}

/** Highest rate of the controller, and helpers for the reset values. */
object UcieRegParams {

  /** 48 and 64 GT/s need training steps that aren't built. */
  val HighestSpeedGTs = 32

  /** `terminatedAtRate` as a mask, bit i for SpeedMode code i. */
  def rxTermAtRateBits(pc: PhyCapabilityRegParams): BigInt =
    SpeedMode.gtsPerCode.zipWithIndex.collect {
      case (gts, i) if pc.terminatedAtRate.getOrElse(gts, false) =>
        BigInt(1) << i
    }.sum

  // These headers always contain the Consortium's Vendor ID
  val ConsortiumVendorId = 0xd2de

  val widthEncoding: Map[Int, Int] =
    Map(16 -> 0x0, 32 -> 0x1, 64 -> 0x2, 128 -> 0x3, 256 -> 0x4, 8 -> 0x7)
  val speedEncoding: Map[Int, Int] =
    Map(
      4 -> 0x0,
      8 -> 0x1,
      12 -> 0x2,
      16 -> 0x3,
      24 -> 0x4,
      32 -> 0x5,
      48 -> 0x6,
      64 -> 0x7
    )

  def locatorCountEncoding(numLocators: Int): Int = numLocators match {
    case 1 => 0x7
    case 2 => 0x0
    case 3 => 0x1
    case 4 => 0x2
    case n =>
      throw new IllegalArgumentException(
        s"Register locator count must be 1..4 for UCIe 3.0 (Table 9-7 note), got $n"
      )
  }
}

/** Address of each block, which the locators in the DVSEC point to. */
case class UcieRegAllocation(
    dvsecBase: BigInt,
    d2dPhyBase: BigInt,
    phyVendorBase: Option[BigInt],
    phyVendorSize: BigInt,
    d2dVendorBase: Option[BigInt],
    numLocators: Int,
    capabilityDescriptorLocatorCode: Int,
    usedBytes: BigInt,
    regionSize: BigInt
) {
  def locators: Seq[(Int, BigInt, BigInt)] =
    Seq((0x0, d2dPhyBase, UcieRegMap.D2dPhySize)) ++
      phyVendorBase.map(base => (0x3, base, phyVendorSize)) ++
      d2dVendorBase.map(base => (0x2, base, UcieRegMap.VendorBlockSize))
}

/** Places the blocks one after the other and calculates the size of the map. */
object UcieRegMap {
  val DvsecPageSize: BigInt = 0x1000
  val D2dPhySize: BigInt = 0x2000
  val VendorBlockSize: BigInt = 0x1000

  def nextPow2(n: BigInt): BigInt = BigInt(1) << log2Ceil(n)

  def apply(params: UcieRegParams): UcieRegAllocation = {
    val dvsecBase = BigInt(0x0)
    val d2dPhyBase = dvsecBase + DvsecPageSize
    val vendorBase = d2dPhyBase + D2dPhySize

    val phyVendorBase = if (params.hasVendorPhyBlock) Some(vendorBase) else None

    val phyVendorSize = VendorBlockSize
    val d2dVendorBase =
      if (params.hasVendorD2dBlock) {
        Some(
          if (params.hasVendorPhyBlock) vendorBase + phyVendorSize
          else vendorBase
        )
      } else None

    val numVendorBlocks =
      (if (params.hasVendorPhyBlock) 1 else 0) + (if (params.hasVendorD2dBlock)
                                                    1
                                                  else 0)
    val usedBytes = vendorBase +
      (if (params.hasVendorPhyBlock) phyVendorSize else BigInt(0)) +
      (if (params.hasVendorD2dBlock) VendorBlockSize else BigInt(0))

    val numLocators = 1 + numVendorBlocks

    UcieRegAllocation(
      dvsecBase = dvsecBase,
      d2dPhyBase = d2dPhyBase,
      phyVendorBase = phyVendorBase,
      phyVendorSize = phyVendorSize,
      d2dVendorBase = d2dVendorBase,
      numLocators = numLocators,
      capabilityDescriptorLocatorCode =
        UcieRegParams.locatorCountEncoding(numLocators),
      usedBytes = usedBytes,
      regionSize = nextPow2(usedBytes)
    )
  }
}

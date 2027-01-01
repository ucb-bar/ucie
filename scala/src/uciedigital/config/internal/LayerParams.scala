package edu.berkeley.cs.uciedigital.config

import edu.berkeley.cs.uciedigital.common.{FlitParams, PhySlots}
import edu.berkeley.cs.uciedigital.regs.UcieRegParams

/** Parameters of the analog front end. */
case class AfeParams(
    mbSerializerRatio: Int,
    mbLanes: Int
) {
  require(
    mbLanes > 0 && mbLanes <= 16,
    s"A Standard Package module has up to 16 Lanes, got $mbLanes"
  )

  // Whole Valid frames, so that an all-zero Valid word means idle
  require(
    mbSerializerRatio >= 8 && mbSerializerRatio % 8 == 0,
    s"mbSerializerRatio must be a multiple of 8, got $mbSerializerRatio"
  )

  def slots: PhySlots = PhySlots(mbLanes)
}

/** Sizes of the analog front end. */
object AfeParams {
  // Width of the registers for the words that a PHY can hold
  val wordsInPhyWidth: Int = 4
}

/** Widths of FDI, with the data in bytes and the sideband in bits. `flits` adds
  * the signals of the flit formats.
  */
case class FdiParams(nBytes: Int, ncWidth: Int, flits: Boolean = false)

/** Widths of RDI, with the data in bytes and the sideband in bits. */
case class RdiParams(nBytes: Int, ncWidth: Int)

/** Sizes of the sideband, and the spec's times in control clock cycles. If a
  * time also has a register, the register counts.
  */
case class SidebandParams(
    val sbNodeMsgWidth: Int = 128,
    val maxCrd: Int,
    val sbLinkWidth: Int = 1,
    val linkErrorMinResidencyCycles: Int =
      UcieTiming.linkErrorMinResidencyCycles,
    val pmNakFloorCycles: Int = UcieTiming.pmNakFloorCycles,
    val pmRetryFloorCycles: Int = UcieTiming.pmRetryFloorCycles,
    val trainingTimeoutCycles: Int = UcieTiming.trainingTimeoutCycles,
    val sbInitPhaseCycles: Int = UcieTiming.sbInitPhaseCycles,
    val resetMinResidencyCycles: Int = UcieTiming.resetMinResidencyCycles,

    // Remote's shortest stay in RESET, whatever our own setting is
    val remoteResetCycles: Int = UcieTiming.resetMinResidencyCycles
) {
  require(
    maxCrd >= 1 && maxCrd <= 32,
    s"FDI and RDI allow up to 32 sideband credits, got $maxCrd"
  )
  require(linkErrorMinResidencyCycles > 0)
  require(pmNakFloorCycles > 1)
  require(pmNakFloorCycles < UcieTiming.pmResponseDeadlineCycles)
  require(pmRetryFloorCycles > 1)

  // SBINIT repeats both phases until the timeout of at least 8 ms
  require(sbInitPhaseCycles > 0)
  require(trainingTimeoutCycles >= 8 * sbInitPhaseCycles)
  require(resetMinResidencyCycles > 0)
}

/** Packets of each kind that can wait. */
case class SidebandPriorityQueueDepths(
    messageRequestOrResponse: Int,
    regAccessCompletion: Int,
    regAccessRequest: Int,
    other: Int
)

/** Parameters of the Protocol Layer. */
case class ProtocolTopParams(fdi: FdiParams)

/** Parameters of the Adapter. */
case class AdapterTopParams(
    fdi: FdiParams,
    rdi: RdiParams,
    sideband: SidebandParams,
    flits: FlitParams
)

/** Parameters of the Logical PHY. */
case class LogicalPhyTopParams(
    afe: AfeParams,
    sideband: SidebandParams,
    rdi: RdiParams,
    retryW: Int,

    // For the sideband queues of every layer
    queueDepths: SidebandPriorityQueueDepths,

    // PHY's divided clocks, or the single clock of the spec
    separateDivClocks: Boolean
)

object LogicalPhyTopParams {
  // Width of the register for the number of training retries
  val retryW: Int = 10
}

/** Parameters of the whole controller. `validate` stops a build whose layers
  * don't match.
  */
case class UcieDigitalTopParams(
    protocol: ProtocolTopParams,
    adapter: AdapterTopParams,
    logPhy: LogicalPhyTopParams,
    regs: UcieRegParams
) {
  // Same formats for FDI, the Adapter and the registers
  def withFlits(flits: FlitParams): UcieDigitalTopParams = {
    val fdi = adapter.fdi.copy(flits = flits.built)
    copy(
      protocol = protocol.copy(fdi = fdi),
      adapter = adapter.copy(fdi = fdi, flits = flits),
      regs = regs.copy(flits = flits)
    ).validate()
  }

  def validate(): UcieDigitalTopParams = {
    require(
      protocol.fdi == adapter.fdi,
      s"Protocol FDI params ${protocol.fdi} must match adapter FDI params ${adapter.fdi}"
    )
    require(
      protocol.fdi.flits == adapter.flits.built &&
        regs.flits.formats == adapter.flits.formats,
      "FDI and the registers must be built for the Adapter's flit formats"
    )
    require(
      adapter.rdi == logPhy.rdi,
      s"Adapter RDI params ${adapter.rdi} must match logical PHY RDI params ${logPhy.rdi}"
    )
    require(
      adapter.sideband == logPhy.sideband,
      "Adapter sideband params must match logical PHY sideband params"
    )

    // Remote's four register requests each hold a credit until they are
    // served, and messages need more
    require(
      adapter.sideband.maxCrd > 4,
      s"${adapter.sideband.maxCrd} sideband credits leave none for messages " +
        "while four register requests are open"
    )

    // Remote may use all its credits at once
    require(
      Seq(
        logPhy.queueDepths.messageRequestOrResponse,
        logPhy.queueDepths.regAccessRequest,
        logPhy.queueDepths.other
      ).forall(_ >= adapter.sideband.maxCrd),
      s"The sideband queues must hold ${adapter.sideband.maxCrd} packets each, " +
        "one for each credit"
    )
    require(
      regs.numModules == 1,
      s"The controller has one module, got ${regs.numModules}"
    )
    require(
      regs.maxLinkWidth == logPhy.afe.mbLanes,
      s"Register link width x${regs.maxLinkWidth} must match the logical PHY x${logPhy.afe.mbLanes}"
    )
    require(
      regs.trainTimeoutCycles == logPhy.sideband.trainingTimeoutCycles,
      "The residency timeout register must reset to the logical PHY's 8 ms"
    )
    require(
      regs.resetMinCycles == logPhy.sideband.resetMinResidencyCycles &&
        regs.linkErrorMinCycles == logPhy.sideband.linkErrorMinResidencyCycles,
      "The RESET and LinkError registers must reset to the sideband params' minimums"
    )
    this
  }
}

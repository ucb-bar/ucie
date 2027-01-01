package edu.berkeley.cs.uciedigital.config

import edu.berkeley.cs.uciedigital.regs.{PhyCapabilityRegParams, UcieRegParams}

/** Derives the parameters of each layer from the settings. */
trait SettingsToParams { this: UcieSettings =>

  def withLanes(lanes: Int): UcieSettings = copy(afe = afe.copy(lanes = lanes))

  def afeParams: AfeParams = AfeParams(
    mbSerializerRatio = afe.serRatio,
    mbLanes = afe.lanes
  )

  def fdiParams: FdiParams =
    FdiParams(nBytes = interfaces.bytes, ncWidth = interfaces.ncWidth)

  def rdiParams: RdiParams =
    RdiParams(nBytes = interfaces.bytes, ncWidth = interfaces.ncWidth)

  // Timers keep the spec's times
  def sidebandParams: SidebandParams =
    SidebandParams(maxCrd = sideband.sbCredits)

  def queueDepths: SidebandPriorityQueueDepths = SidebandPriorityQueueDepths(
    messageRequestOrResponse = sideband.msgQueueDepth,
    regAccessCompletion = sideband.completionQueueDepth,
    regAccessRequest = sideband.regRequestQueueDepth,
    other = sideband.otherQueueDepth
  )

  def phyCapability: PhyCapabilityRegParams = PhyCapabilityRegParams(
    terminatedAtRate = resetValues.terminatedAtRate.map(_ -> true).toMap,
    txEqSupport = resetValues.txEqSupport,
    txVswingCode = resetValues.txVswingCode,
    rxClockModeSupport = resetValues.rxClockModeSupport,
    rxClockPhaseSupport = resetValues.rxClockPhaseSupport
  )

  def regParams: UcieRegParams = UcieRegParams(
    phyCapability = phyCapability,
    numModules = 1,
    maxLinkWidth = afe.lanes,
    maxLinkSpeedGTs = resetValues.maxLinkSpeedGTs,
    txWordsInPhy = resetValues.txWordsInPhy,
    rxWordsInPhy = resetValues.rxWordsInPhy,

    // Has the Protocol Layer's link triggers and its pl_error log
    hasVendorD2dBlock = true,
    includeInterruptNode = interrupts
  )

  def protocolParams: ProtocolTopParams = ProtocolTopParams(fdi = fdiParams)

  def adapterParams: AdapterTopParams = AdapterTopParams(
    fdi = fdiParams,
    rdi = rdiParams,
    sideband = sidebandParams
  )

  def logPhyParams: LogicalPhyTopParams = LogicalPhyTopParams(
    afe = afeParams,
    sideband = sidebandParams,
    rdi = rdiParams,
    retryW = LogicalPhyTopParams.retryW,
    queueDepths = queueDepths,
    separateDivClocks = afe.separateDivClocks
  )

  def topParams: UcieDigitalTopParams = UcieDigitalTopParams(
    protocol = protocolParams,
    adapter = adapterParams,
    logPhy = logPhyParams,
    regs = regParams
  ).validate()
}

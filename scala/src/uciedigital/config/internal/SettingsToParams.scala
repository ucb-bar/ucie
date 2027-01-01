package edu.berkeley.cs.uciedigital.config

import edu.berkeley.cs.uciedigital.common.{FlitFormatNumber, FlitParams}
import edu.berkeley.cs.uciedigital.regs.{PhyCapabilityRegParams, UcieRegParams}

/** Derives the parameters of each layer from the settings. */
trait SettingsToParams { this: UcieSettings =>

  def withLanes(lanes: Int): UcieSettings = copy(afe = afe.copy(lanes = lanes))

  def flits: FlitParams = FlitParams(formats, retryBufferRows)

  def afeParams: AfeParams = AfeParams(
    mbSerializerRatio = afe.serRatio,
    mbLanes = afe.lanes
  )

  def fdiParams: FdiParams = FdiParams(
    nBytes = interfaces.bytes,
    ncWidth = interfaces.ncWidth,
    flits = flits.built
  )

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
    includeInterruptNode = interrupts,
    flits = flits
  )

  def protocolParams: ProtocolTopParams = ProtocolTopParams(fdi = fdiParams)

  def adapterParams: AdapterTopParams = AdapterTopParams(
    fdi = fdiParams,
    rdi = rdiParams,
    sideband = sidebandParams,
    flits = flits
  )

  def logPhyParams: LogicalPhyTopParams = LogicalPhyTopParams(
    afe = afeParams,
    sideband = sidebandParams,
    rdi = rdiParams,
    retryW = LogicalPhyTopParams.retryW,
    queueDepths = queueDepths,
    separateDivClocks = afe.separateDivClocks
  )

  // Lazy, so that the line about the flit formats is printed once
  lazy val topParams: UcieDigitalTopParams = {
    if (formats.nonEmpty)
      println(
        s"Not proven with flit formats for bytes=${interfaces.bytes} " +
          s"serRatio=${afe.serRatio}: " +
          SettingsToParams.unprovenTargets(this).mkString(", ")
      )
    UcieDigitalTopParams(
      protocol = protocolParams,
      adapter = adapterParams,
      logPhy = logPhyParams,
      regs = regParams
    ).validate()
  }
}

private object SettingsToParams {
  // Formal targets that haven't passed with these formats. The same list is in
  // docs/flit_formats.md.
  def unprovenTargets(settings: UcieSettings): Seq[String] = {
    val bytes = settings.interfaces.bytes
    val provenFormats = settings.formats == FlitFormatNumber.allFor(bytes)
    val provenWidths = Set(64, 128, 256)(bytes) &&
      settings.interfaces.ncWidth == 32 && settings.afe.serRatio <= 32
    if (!provenFormats || !provenWidths) Seq("every formal target")
    else
      Seq("d2d_adapter", "d2d_adapter_sep", "d2d_adapter_regs") ++
        Option.when(settings.afe.serRatio != 32)("adapter_flit_regs")
  }
}

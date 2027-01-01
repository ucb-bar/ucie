package edu.berkeley.cs.uciedigital.top

import chisel3._
import chisel3.util.{Decoupled, Valid}
import edu.berkeley.cs.uciedigital.common.{
  FlitVerdict,
  MainbandClkRstIO,
  MainbandDivClkIO,
  MainbandResets
}
import edu.berkeley.cs.uciedigital.config.{
  AfeParams,
  ProtocolTopParams,
  SidebandParams,
  UcieDigitalTopParams
}
import edu.berkeley.cs.uciedigital.d2dadapter.D2DAdapter
import edu.berkeley.cs.uciedigital.logphy._
import edu.berkeley.cs.uciedigital.protocollayer._
import edu.berkeley.cs.uciedigital.rdi.RDIState
import edu.berkeley.cs.uciedigital.regs._
import edu.berkeley.cs.uciedigital.sideband._
import freechips.rocketchip.prci.{ClockSourceNode, ClockSourceParameters}
import org.chipsalliance.cde.config.Parameters
import org.chipsalliance.diplomacy.lazymodule._

/** Chip's words, and their clocks. */
class UcieDigitalTopChipIO(protocolParams: ProtocolTopParams) extends Bundle {
  val mainbandTx = Flipped(
    Decoupled(new ProtocolRawBeat(protocolParams.fdi.nBytes))
  )
  val mainbandRx = Valid(new ProtocolRawBeat(protocolParams.fdi.nBytes))
  val mainbandRxFlit =
    if (protocolParams.fdi.flits) Some(new FlitVerdict) else None
  val clkRst = Output(new MainbandClkRstIO)

  val rxOverflow = Input(Bool())

  // For the chip's receive queue, as LinkError can corrupt a word. It takes no
  // words while `rxDrop` is high, which falls in RDI's next Active before the
  // first word. It restarts with `rxClear`, which rises once no more words come
  // and falls before the next training. Both are flops of the control clock.
  val rxDrop = Output(Bool())
  val rxClear = Output(Bool())
}

/** Lanes, sideband and controls of the PHY. */
class UcieDigitalTopPhyIO(
    afeParams: AfeParams,
    sbParams: SidebandParams,
    separateDivClocks: Boolean
) extends Bundle {
  val mainbandLink = new MainbandLaneIO(afeParams)
  val sidebandLink = new SidebandPhyLinkIO(sbParams.sbLinkWidth)
  val phy = new AnalogSignalIO(afeParams)

  // Hardware tuner, selected if train_sw_jobs_en is 0 in RESET
  val tuner = Flipped(new TunerIO(afeParams))
  val clkRst =
    if (separateDivClocks) Some(new MainbandDivClkIO) else None
}

/** Ports of the controller, by the side they face. */
class UcieDigitalTopIO(params: UcieDigitalTopParams) extends Bundle {
  val chipFacingIo = new UcieDigitalTopChipIO(params.protocol)
  val phyFacingIo =
    new UcieDigitalTopPhyIO(
      params.logPhy.afe,
      params.logPhy.sideband,
      params.logPhy.separateDivClocks
    )
  val regBlockIo =
    if (!params.regs.includeRegNode)
      Some(Flipped(new UcieRegBlockIO(params.regs)))
    else None
  val ctrl = new UcieRegBridgeCtrlIO(params.logPhy.retryW)
}

/** Whole controller, with its three layers and its registers. The chip can
  * connect its own register block to `regBlockIo`.
  *
  * With separate clocks, transmit words run on txDivClk, received words on
  * rxDivClk and everything else on the control clock. The chip's word queues
  * take these clocks and their resets from `clkRst`.
  *
  * Received words can't be stalled, so the chip needs enough room. It reports a
  * lost word on `rxOverflow` as a level, as a pulse of a fast word clock can be
  * missed.
  */
class UcieDigitalTop(params: UcieDigitalTopParams)(implicit p: Parameters)
    extends LazyModule {
  val validatedParams = params.validate()
  require(
    validatedParams.regs.includeRegNode ||
      !validatedParams.regs.includeInterruptNode,
    "includeInterruptNode without includeRegNode builds a register map that no bus can reach"
  )
  override lazy val desiredName = "UcieDigitalTop"

  val regs: Option[UcieRegTop] =
    if (
      validatedParams.regs.includeRegNode || validatedParams.regs.includeInterruptNode
    )
      Some(LazyModule(new UcieRegTop(validatedParams.regs)))
    else None
  val regNode = regs.flatMap(_.node)
  val intNode = regs.flatMap(_.intNode)
  val regClockSource = regs.map { r =>
    val src = ClockSourceNode(Seq(ClockSourceParameters()))
    r.clockNode := src
    src
  }

  override lazy val module = new UcieDigitalTopImpl
  class UcieDigitalTopImpl extends LazyModuleImp(this) {
    // Asynchronous like the word clock domains, or the registers could log a
    // mix of old and new states. The release has to be synchronous to the
    // clock.
    override protected def implicitClock = clock
    override protected def implicitReset = reset.asAsyncReset

    val io = IO(new UcieDigitalTopIO(validatedParams))

    regClockSource.foreach { src =>
      val (regClk, _) = src.out(0)
      regClk.clock := clock
      regClk.reset := reset
    }

    val separateDivClocks = validatedParams.logPhy.separateDivClocks
    val protocolLayer = Module(
      new ProtocolLayer(
        fdiParams = validatedParams.protocol.fdi,
        sbParams = validatedParams.adapter.sideband,
        queueDepths = validatedParams.logPhy.queueDepths,
        separateDivClocks = separateDivClocks
      )
    )
    val d2dAdapter = Module(
      new D2DAdapter(
        fdiParams = validatedParams.adapter.fdi,
        rdiParams = validatedParams.adapter.rdi,
        sbParams = validatedParams.adapter.sideband,
        queueDepths = validatedParams.logPhy.queueDepths,
        regLocators = validatedParams.regs.allocation.locators.map {
          case (_, base, size) => (base, size)
        },
        separateDivClocks = separateDivClocks,
        mbSerializerRatio = validatedParams.logPhy.afe.mbSerializerRatio,
        flits = validatedParams.adapter.flits,
        packageType = validatedParams.regs.packageType
      )
    )
    val logicalPhy = Module(
      new LogicalPhy(
        afeParams = validatedParams.logPhy.afe,
        sbParams = validatedParams.logPhy.sideband,
        rdiParams = validatedParams.logPhy.rdi,
        retryW = validatedParams.logPhy.retryW,
        queueDepths = validatedParams.logPhy.queueDepths,
        separateDivClocks = separateDivClocks
      )
    )

    // Also for the chip's word queues
    val mainbandResets = Module(
      new MainbandResets(validatedParams.logPhy.separateDivClocks)
    )
    mainbandResets.io.phy.zip(io.phyFacingIo.clkRst).foreach { case (in, phy) =>
      in := phy
    }
    val clkRst = io.chipFacingIo.clkRst
    clkRst := mainbandResets.io.out
    logicalPhy.io.clkRst.txDivClk := clkRst.txDivClk
    logicalPhy.io.clkRst.txDivRst := clkRst.txDivRst
    logicalPhy.io.clkRst.rxDivClk := clkRst.rxDivClk
    logicalPhy.io.clkRst.rxDivRst := clkRst.rxDivRst
    protocolLayer.io.clkRst := clkRst
    d2dAdapter.io.clkRst := clkRst

    protocolLayer.io.fdi <> d2dAdapter.io.fdi
    d2dAdapter.io.rdi <> logicalPhy.io.rdi

    protocolLayer.io.mainbandTx <> io.chipFacingIo.mainbandTx
    io.chipFacingIo.mainbandRx <> protocolLayer.io.mainbandRx
    io.chipFacingIo.mainbandRxFlit
      .zip(protocolLayer.io.mainbandRxFlit)
      .foreach { case (chip, layer) => chip := layer }
    io.chipFacingIo.rxDrop := logicalPhy.io.rxDrop

    // RDI enters LinkError only once its receive path is shut
    io.chipFacingIo.rxClear := RegNext(
      logicalPhy.io.rdi.plStateSts === RDIState.linkError,
      false.B
    )

    io.phyFacingIo.mainbandLink <> logicalPhy.io.analog.mainband
    io.phyFacingIo.sidebandLink <> logicalPhy.io.analog.sidebandLink
    io.phyFacingIo.phy <> logicalPhy.io.analog.phy
    io.phyFacingIo.tuner <> logicalPhy.io.hwTuner

    val regBridge = Module(
      new UcieRegBridge(
        params = validatedParams.regs,
        afeParams = validatedParams.logPhy.afe,
        retryW = validatedParams.logPhy.retryW
      )
    )
    regBridge.io.ctrl <> io.ctrl

    // FDI has no receive buffer, so the chip reports its own overflow
    regBridge.io.chip.rxOverflow := io.chipFacingIo.rxOverflow
    regBridge.io.phyCtrl <> logicalPhy.io.ctrl
    regBridge.io.phyStatus <> logicalPhy.io.status
    regBridge.io.protoCtrl <> protocolLayer.io.ctrl
    regBridge.io.protoStatus <> protocolLayer.io.status
    regBridge.io.adapter <> d2dAdapter.io.regs

    regs match {
      case Some(r) => UcieRegBridge.attach(r.module.io, regBridge.io.regs)
      case None =>
        io.regBlockIo.foreach(UcieRegBridge.attach(_, regBridge.io.regs))
    }
    regs.foreach { r =>
      r.module.io.linkEventIrq.foreach(dontTouch(_))
      r.module.io.linkErrorIrq.foreach(dontTouch(_))
    }
  }
}

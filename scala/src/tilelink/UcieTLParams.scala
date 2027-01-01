package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.{SidebandParams, UcieSettings}
import edu.berkeley.cs.uciedigital.phy.macros.DccCalImpl
import freechips.rocketchip.diplomacy.BufferParams
import freechips.rocketchip.subsystem.{PBUS, TLBusWrapperLocation}
import freechips.rocketchip.util.AsyncQueueParams
import org.chipsalliance.cde.config.{Field, Parameters}
import org.chipsalliance.diplomacy.lazymodule._
import testchipip.soc.{
  ChipletLinkParams,
  ChipletLinkWrapper,
  ChipletLinkWrapperInstantiationLike,
  OffchipSubsystemParams
}

case class UcieTLParams(
    address: BigInt = 0x200000,
    bufferDepthPerLane: Int = 11,
    numLanes: Int = 16,
    bitCounterWidth: Int = 64,
    creditCounterSize: Int = 128,
    creditRetThreshhold: Int = 31,
    creditRetTimerWidth: Int = 7,
    tlBufferDepth: Int = 63,
    managerWhere: TLBusWrapperLocation = PBUS,
    queueParams: AsyncQueueParams = AsyncQueueParams(depth = 32),
    maxInflight: Int = 1,
    clientIdBits: Int = 8,
    includeDefaultModels: Boolean = false,
    // Shortens the RESET and LinkError hold times, which every bring-up waits
    // out in full. The 8 ms training timeout stays, as it only fires on a hang.
    sim: Boolean = false,
    // Keep Adapter and Logical PHY sideband timing identical. The defaults
    // retain production timing. The credits come from `settings`.
    sidebandParams: SidebandParams = UcieSettings().sidebandParams,
    // Simulation only: `printf`s every TL beat entering or leaving the
    // protocol, with a cycle count since reset (see `UcieTLProtocol`), for
    // measuring the link's latency.
    latencyMonitor: Boolean = false,
    // PHY-less only (`phy = false`): frames the die can queue for the link
    // while the link model holds `txReady` low, like `txAQ` in front of the
    // controller. 0 for none: the protocol then waits on `txReady` directly.
    noPhyTxQueueDepth: Int = 0,
    // PHY-less only: the controller's RX crossing, from the sideband clock
    // into this one, delivers frames only on cycles with a sideband edge. This
    // is that clock's frequency over this one's (0.8 for 800 MHz into 1 GHz);
    // 0 for no crossing (frames delivered the cycle they arrive).
    noPhyRxClockRatio: Double = 0.0,
    ucieRegsBaseAddress: BigInt = 0x40000,
    // Frames the sideband TL receiver can hold before the digital domain has
    // to drain them. Must be a power of two.
    sbRxQueueDepth: Int = 4,
    // Protocols carried over the link as raw streaming frames, built side by
    // side. protocolSel picks one at run time; the first is selected out of reset.
    protocols: Seq[UcieProtocolFactory] = Seq(UcieTLProtocol),
    frameFormat: UcieFrameFormat =
      UcieFrameFormat.default, // Frame fields, MSB first
    wireBundles: Map[String, () => Bundle] =
      Map.empty, // Payload bundle overrides, by channel name
    // UCIe interrupts out of UcieTL, in UcieRegTop's source order. Off by
    // default. An SoC that turns it on connects `UcieTL.intNode`.
    includeInterrupts: Boolean = false,
    // Names the emitted module (see `moduleSuffix`). Instances with the same id
    // share a SystemVerilog module. Give an instance its own id to harden it
    // separately in physical design.
    moduleId: Int = 0,
    // Netlist for the PHY's lane clock distribution network: the behavioral
    // model, or a physical network from physical design (see `ClkDistLayout`).
    // A physical network is laid out for one instance, so give that instance
    // its own `moduleId`.
    clkDistLayout: edu.berkeley.cs.uciedigital.phy.macros.clocking.ClkDistLayout =
      edu.berkeley.cs.uciedigital.phy.macros.clocking.ClkDistLayout.Behavioral,
    // Queues between the manager port and the link logic: A channel in, D
    // channel out. None by default. With them, every manager port signal is a
    // queue register or feeds only one. Then an outside bus whose `ready`
    // depends on `valid` in the same cycle (such as an arbiter in front of
    // several links) cannot form a combinational loop through the link. A link
    // hardened as its own block needs this at its boundary. Costs one cycle
    // each way.
    managerBuffer: BufferParams = BufferParams.none,
    // Whether this link's tester has the TX data debug lane and its `txData`
    // bump, which a chip with several links can keep to one of them. Without
    // it the lane's registers stay in the map but read 0 and drop writes, so
    // every link keeps one register layout.
    hasTxDebugLane: Boolean = true,
    // The RX data lane whose delay line the PHY's PSIJ tracker drives, if it
    // has one. A chip that wants one tracker builds it into a single link.
    // Without it the tracker's registers read 0 and drop writes.
    psijTrackerLane: Option[Int] = None,
    // Whether the PHY has the PSIJ trainer PLL. Without it its registers read
    // 0 and drop writes.
    hasPsijPll: Boolean = false,
    // Source of `dcc_cal`, the controller beside each lane tile: the public
    // model, or the real controller from physical design (see
    // `DccCalImpl`).
    dccCalImpl: DccCalImpl = DccCalImpl.Model,
    // Whether the PHY has the ZQ calibration macro, its controller and the ZQ
    // bump (`UcieBumpsIO.zq_cal_50ohm`) for the external resistor. One macro
    // serves every link on a chip, since software copies its codes into each,
    // so a chip builds it into a single link. Without it its registers read 0
    // and drop writes. The controller runs on the chip clock, which must be
    // 500 MHz or slower (`ZqCal.MaxClockMHz`).
    hasZqCal: Boolean = false,
    // Whether the link has a PHY. Used for the FireSim UCIe bridge
    phy: Boolean = true,

    // Controller's settings. `numLanes` and `includeInterrupts` above
    // replace its `lanes` and `interrupts`.
    settings: UcieSettings = UcieSettings.ownPhy
) extends ChipletLinkParams
    with ChipletLinkWrapperInstantiationLike {
  def managerBusWhere = managerWhere
  // `UcieChipletLink` hands the router no control node to attach; see there.
  def controlManagerBusWhere = None

  /** Suffix appended to the module names of this instance.
    *
    * Instances with the same parameters elaborate to the same hardware, so
    * Chisel puts them in one dedup group (the proposed module name) and firtool
    * emits one SystemVerilog module. That is right when they are hardened
    * together. When physical design needs one module per instance (e.g.
    * different orientations, hardened separately), different `moduleId`s split
    * the groups and keep the hierarchies apart. Id 0 keeps the unsuffixed name.
    */
  def moduleSuffix: String = if (moduleId == 0) "" else s"_$moduleId"

  // The sideband timing the controller is built with. 20 cycles matches the
  // RESET hold main used for `sim`.
  def controllerSidebandParams: SidebandParams = {
    val params = sidebandParams.copy(maxCrd = settings.sideband.sbCredits)
    if (sim)
      params.copy(
        resetMinResidencyCycles = 20,
        linkErrorMinResidencyCycles = 20
      )
    else params
  }

  // Width of the credit fields carried alongside every framed TL packet.
  def creditBits: Int = log2Up(tlBufferDepth + 1)
  def instantiate(params: OffchipSubsystemParams, id: Int)(implicit
      p: Parameters
  ): ChipletLinkWrapper = LazyModule(new UcieChipletLink(this, params, id))
  assert(isPow2(creditCounterSize), s"Credit counter size must be a power of 2")
  assert(
    tlBufferDepth < creditCounterSize / 2,
    s"TL buffer depth must be less than half of max credits"
  )
}

case object UcieTLKey extends Field[Option[Seq[UcieTLParams]]](None)

package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import edu.berkeley.cs.uciedigital.logphy.{DefaultTuner, PatternDefs}
import edu.berkeley.cs.uciedigital.sideband.SidebandParams
import chisel3.util._
import chisel3.experimental.BundleLiterals._
import freechips.rocketchip.prci._
import freechips.rocketchip.subsystem.{
  BaseSubsystem,
  PBUS,
  SBUS,
  TLBusWrapperLocation
}
import org.chipsalliance.cde.config.{Parameters, Field, Config}
import freechips.rocketchip.regmapper.{RegField, RegWriteFn, RegFieldDesc}
import freechips.rocketchip.tilelink._
import edu.berkeley.cs.uciedigital.phy._
import edu.berkeley.cs.uciedigital.phytest._
import edu.berkeley.cs.uciedigital.top.{
  UcieDigitalTop,
  UcieDigitalTopChipIO,
  UcieDigitalTopParams,
  UcieDigitalTopPhyIO
}
import edu.berkeley.cs.uciedigital.regs.{
  UcieIrqs,
  UcieRegBlock,
  SidebandRegTargetResp
}
import freechips.rocketchip.diplomacy.{SimpleDevice, AddressSet}
import freechips.rocketchip.interrupts.{IntSourceNode, IntSourcePortSimple}
import org.chipsalliance.diplomacy._
import org.chipsalliance.diplomacy.lazymodule._
import edu.berkeley.cs.uciedigital.phy.macros.{
  Dcc,
  DccCalParams,
  DccController,
  DccMode,
  DccPinsIO,
  PadDriverCtlIO,
  RxDataLane,
  SbSerialIO,
  TxLaneCtlIO
}
import edu.berkeley.cs.uciedigital.phy.macros.clocking.{
  ClockingTile,
  PllCfgIO,
  RstSync
}
import edu.berkeley.cs.uciedigital.utils.Sync3
import freechips.rocketchip.util.AsyncQueueParams
import freechips.rocketchip.util.AsyncQueue
import freechips.rocketchip.diplomacy.BufferParams
import freechips.rocketchip.diplomacy.RegionType
import freechips.rocketchip.diplomacy.TransferSizes
import freechips.rocketchip.diplomacy.IdRange
import freechips.rocketchip.diplomacy.BundleBridgeSource
import testchipip.soc.{
  ChipletLinkParams,
  ChipletLinkWrapperInstantiationLike,
  ChipletLinkWrapper,
  OffchipSubsystemParams,
  ChipletIO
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
    // retain production timing.
    sidebandParams: SidebandParams = SidebandParams(),
    ucieRegsBaseAddress: BigInt = 0x40000,
    // Frames the sideband TL receiver can hold before the digital domain has
    // to drain them. Must be a power of two.
    sbRxQueueDepth: Int = 4,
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
    hasTxDebugLane: Boolean = true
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
  def controllerSidebandParams: SidebandParams =
    if (sim)
      sidebandParams.copy(
        resetMinResidencyCycles = 20,
        linkErrorMinResidencyCycles = 20
      )
    else sidebandParams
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

class UcieBumpsIO(numLanes: Int = 16, hasTxDebugLane: Boolean = true)
    extends ChipletIO {
  val phy = new PhyBumpsIO(numLanes)
  val debug = new DebugBumpsIO(hasTxDebugLane)

  def tieoff: Unit = {
    phy.rxData := DontCare
    phy.rxValid := false.B
    phy.rxTrack := false.B
    phy.rxClkP := false.B.asClock
    phy.rxClkN := false.B.asClock
    phy.sbRxClk := false.B.asClock
    phy.sbRxData := DontCare
    phy.bypassClk := false.B.asClock
    phy.digitalBypassClk := false.B.asClock
    phy.sidebandBypassClk := false.B.asClock
  }

  // Bypass and reference clocks should be connected at top level
  def connect(io: ChipletIO): Unit = io match {
    case io: UcieBumpsIO => {
      phy.rxData := io.phy.txData
      phy.rxValid := io.phy.txValid
      phy.rxTrack := io.phy.txTrack
      phy.rxClkP := io.phy.txClkP
      phy.rxClkN := io.phy.txClkN
      phy.sbRxClk := io.phy.sbTxClk
      phy.sbRxData := io.phy.sbTxData

      io.phy.rxData := phy.txData
      io.phy.rxValid := phy.txValid
      io.phy.rxTrack := phy.txTrack
      io.phy.rxClkP := phy.txClkP
      io.phy.rxClkN := phy.txClkN
      io.phy.sbRxClk := phy.sbTxClk
      io.phy.sbRxData := phy.sbTxData
    }
    case _ => assert(false, s"IO does not match UcieBumpsIO: ${io.getClass}")
  }

  def loopback: Unit = {
    // Does this require a delayer?
    phy.rxData := phy.txData
    phy.rxValid := phy.txValid
    phy.rxTrack := phy.txTrack
    phy.rxClkP := phy.txClkP
    phy.rxClkN := phy.txClkN
    phy.sbRxClk := phy.sbTxClk
    phy.sbRxData := phy.sbTxData
  }
}

/** Which controller drives the link. */
object ControllerSel extends ChiselEnum {

  /** PhyTest owns both bands. `BandMode` then picks, per band, whether PhyTest
    * drives it itself or TileLink frames do.
    */
  val phytest = Value(0.U(1.W))

  /** The UCIe digital stack (`UcieDigitalTop`) owns both bands. */
  val ucie = Value(1.U(1.W))
}

class UcieTLRegsIO(
    bufferDepthPerLane: Int = 11,
    numLanes: Int = 16,
    bitCounterWidth: Int = 64,
    addrWidth: Int = 64
) extends Bundle {
  val test = Flipped(
    new PhyTestRegsIO(bufferDepthPerLane, numLanes, bitCounterWidth)
  )
  val phy = Flipped(new PhyRegsIO(numLanes))
  val controllerSel = Output(ControllerSel())
  val mainbandMode = Output(BandMode())
  val sidebandMode = Output(BandMode())
  val creditFlowEnable = Output(Bool())
  val lastSeenTLReq = Input(UInt(addrWidth.W))
  val sbTlRxOverflow = Input(Bool())
  // Drives `txClkP`/`txClkN` on the forwarded-clock lanes from the registers
  // instead of the selected controller's TX queue, for either controller.
  // The clock then keeps running through an empty queue or a datapath reset.
  // Overrides any clock gating by the controller.
  val txClkDirect = Output(Bool())
  // Sticky flags for PhyTest's mainband crossings, each in the clock domain of
  // its PHY end. TX: the TX queue ran empty while PhyTest was feeding it. RX:
  // the RX queue got a word it had no room for. Either means the PHY test
  // clock is slower than the packet rate and words were lost. Cleared by the
  // TX or RX datapath reset.
  val txTestFifoUnderflow = Input(Bool())
  val rxTestFifoOverflow = Input(Bool())
  // Sticky, on the RX divided clock: the UCIe controller's RX queue got a
  // word it had no room for while the controller owned the lanes. The cause
  // is a packet clock faster than the sideband clock that drains the queue.
  // Cleared by the RX datapath reset.
  val controllerRxFifoOverflow = Input(Bool())
  // The same for the TL path's RX queue, while `mainbandMode` is `tl`. The
  // cause is a packet clock faster than the chip clock that drains it.
  val tlRxFifoOverflow = Input(Bool())
  // Caps how many words PhyTest keeps in its TX queue; zero leaves it
  // uncapped. See `txQueueLimit` in the register map.
  val txQueueLimit = Output(UInt(UcieTLRegs.txQueueLimitWidth.W))
}

object UcieTLRegs {

  /** Cycles the `txDatapathRst` and `rxDatapathRst` strobes are held for after
    * a register write, counted in the PhyTest clock the register block and
    * PhyTest share.
    */
  val rstStrobeCycles = 8

  /** Bytes this block's registers span, from `UcieTLParams.address` up to the
    * UCIe controller's controls.
    */
  val regionSize = UcieController.ctrlBase

  /** Width of `txQueueLimit`, enough to name any occupancy of the TX queue. */
  val txQueueLimitWidth = 6

  /** `txQueueLimit` reset value: half the TX queue. It works for any PHY test
    * clock down to the packet clock (where 10 is the minimum that works), and
    * keeps a word's wait in the queue to about half that of a full queue.
    */
  val txQueueLimitReset = 16
}

/** Clock source controls, on their own clock.
  *
  * These choose where the PHY's clocks come from, so they cannot run on one of
  * them: at power up nothing would run until they are set. They run on the chip
  * clock, which runs before any PHY clock. This is a separate block, not an
  * extra domain in another, because most registers belong on the clock of the
  * logic they control.
  *
  * The selects need no synchronizer: they settle during bring-up while the
  * clocks they steer are quiet.
  */
class UcieClkRegs(
    params: UcieTLParams,
    beatBytes: Int
)(implicit
    p: Parameters
) extends ClockSinkDomain(ClockSinkParameters()) {
  def toRegFieldRw[T <: Data](r: T, name: String): RegField = {
    RegField(
      r.getWidth,
      r.asUInt,
      RegWriteFn((valid, data) => {
        when(valid) {
          r := data.asTypeOf(r)
        }
        true.B
      }),
      Some(RegFieldDesc(name, ""))
    )
  }
  def toRegFieldR[T <: Data](r: T, name: String): RegField = {
    RegField.r(r.getWidth, r.asUInt, RegFieldDesc(name, ""))
  }
  val regionSize = 0x1000
  val device = new SimpleDevice("ucie_clk_control", Seq("ucbbar,ucie-clk"))
  val node = TLRegisterNode(
    Seq(AddressSet(params.address + UcieClkRegs.offset, regionSize - 1)),
    device,
    "reg/control",
    beatBytes = beatBytes
  )

  override lazy val module = new UcieClkRegsImpl
  class UcieClkRegsImpl extends Impl with ImplicitClock with ImplicitReset {
    // Every register here is on the chip clock with an asynchronous chip
    // reset. Most drive the clocking tile (PLL and X2 enables, gates, muxes,
    // dividers) or the UCIe reset, and must hold reset values as soon as chip
    // reset asserts, even before the chip clock runs. Otherwise a PLL enable
    // that powered up on burns power until the chip clock arrives. Chip reset
    // releases in step with the chip clock, so release is clean. The clock
    // meter counters are the exception; see below.
    override protected def implicitClock = clock
    override protected def implicitReset = reset.asAsyncReset

    val io = IO(new Bundle {
      val mainClkSel = Output(UInt(ClockingTile.mainClkSelWidth.W))
      val pll8En = Output(Bool())
      val pll12En = Output(Bool())
      val x2En = Output(Bool())
      // Each PLL's loop settings and RDAC code, and PLL8's coarse frequency
      // code; see `pll8Cfg`. Each PLL's loop state comes back for reading.
      val pll8Cfg = Output(new PllCfgIO)
      val pll12Cfg = Output(new PllCfgIO)
      val pll8Dcoarse = Output(UInt(ClockingTile.pllDcoarseWidth.W))
      val pll8CodeFull = Input(UInt(20.W))
      val pll8CodeInt = Input(UInt(8.W))
      val pll12CodeFull = Input(UInt(20.W))
      val pll12CodeInt = Input(UInt(8.W))
      val txClkDiv = Output(UInt(ClockingTile.txClkDivWidth.W))
      val txClkPhase = Output(UInt(ClockingTile.txClkPhaseWidth.W))
      val phyTestClkDiv = Output(UInt(ClockingTile.phyTestClkDivWidth.W))
      val phyTestClkSrcSel = Output(UInt(ClockingTile.phyTestClkSrcSelWidth.W))
      val phyTestClkBypassEn = Output(Bool())
      val sbClkDiv = Output(UInt(ClockingTile.sbClkDivWidth.W))
      val sbClkSrcSel = Output(UInt(ClockingTile.sbClkSrcSelWidth.W))
      val sbClkBypassEn = Output(Bool())
      val rxClkFromTxQ = Output(Bool())
      val clkPhaseSel = Output(UInt(ClockingTile.phaseSelWidth.W))
      val clkEn = Output(Bool())
      val clkGateEdgeSel = Output(Bool())
      val rxClkEn = Output(Bool())
      val phyTestClkEn = Output(Bool())
      val sbClkEn = Output(Bool())
      // Divider resets, one per direction. See `txDividerRst`.
      val txDividerRstb = Output(AsyncReset())
      val rxDividerRstb = Output(AsyncReset())
      // The TX clock generator's two dividers alone. See `cfgTxClkGenRst`.
      val txClkGenRstb = Output(AsyncReset())
      // The clocking tile's PHY test and sideband dividers and TX clock gate.
      val clkTileRstb = Output(AsyncReset())
      // The rate link training has negotiated, from the UCIe controller. It is
      // produced on the TX sideband clock, which this block does not run on.
      val freqSel = Input(UInt(4.W))
      // MBINIT.REPAIRCLK's clock-detect request from the UCIe controller, on
      // the TX sideband clock too: the RX on this die's TX clock while high.
      // Answered on `rxClkFromTxQAck` once the switch has settled; see
      // `repairPhase`.
      val rxClkFromTxQReq = Input(Bool())
      val rxClkFromTxQAck = Output(Bool())
      // The controller owns the lanes, from a flop on the PHY test clock. The
      // request counts only then: until the controller's own reset has run,
      // its flops hold anything.
      val rxClkFromTxQAllowed = Input(Bool())
      // Per-PLL lock out of the clocking tile: PLL8 in bit 0, PLL12 in bit 1.
      val pllLock = Input(UInt(2.W))
      // The UCIe reset: holds the rest of the UCIe block in reset. See
      // `ucieRstReq`.
      val ucieRst = Output(Bool())
      // Clock status for the UCIe controller, on the chip clock: clocks up,
      // the rate that status is for, and clocks ungated. See `clksReady`.
      val clksReady = Output(Bool())
      val clksReadyFreqSel = Output(UInt(4.W))
      val clksUngated = Output(Bool())
      // The clocks the meters below count, in `UcieClkRegs.meteredClocks`
      // order.
      val meterClocks =
        Input(Vec(UcieClkRegs.meteredClocks.length, Clock()))
    })

    // Reset values describe a part that has been told nothing:
    // - PHY test and TX sideband clocks on their bypass pins and running.
    // - UCIe main clock on the analog bypass pin.
    // - No PLL or X2 multiplier running, no division, no phase.
    // - Main clock and recovered RX forwarded clock both off.
    // A testbench can run this from its own clocks with two register writes,
    // `clkEn` and `rxClkEn`. Every test here starts that way. The PHY test
    // divider is preset to /8, 1 GHz off PLL8.
    //
    // The clocks reset off, and software releases the UCIe reset before
    // turning either on. So every TX and RX divider leaves reset with no
    // clock present, and they start in a fixed phase with each other without
    // a restart.
    val (
      mainClkSel,
      pll8En,
      pll12En,
      x2En,
      txClkDiv,
      txClkPhase,
      phyTestClkDiv,
      phyTestClkBypassEn,
      clkPhaseSel,
      clkEn,
      rxClkEn
    ) =
      (
        RegInit(3.U(ClockingTile.mainClkSelWidth.W)),
        RegInit(false.B),
        RegInit(false.B),
        RegInit(false.B),
        RegInit(0.U(ClockingTile.txClkDivWidth.W)),
        RegInit(0.U(ClockingTile.txClkPhaseWidth.W)),
        RegInit(4.U(ClockingTile.phyTestClkDivWidth.W)),
        RegInit(true.B),
        RegInit(UcieClkRegs.maxPhaseSel.U(ClockingTile.phaseSelWidth.W)),
        RegInit(false.B),
        RegInit(false.B)
      )

    // Translation table: what to program for each rate the controller can
    // negotiate. Software fills it during bringup. The PHY's clocking is not
    // fixed: a part may use its PLLs or a bypass pin, and which PLL serves
    // which rate depends on the board and bringup, not the RTL.
    val rateCfg = RegInit(
      VecInit(
        Seq.fill(UcieClkRegs.rateCfgs)(0.U.asTypeOf(new ClkRateCfgIO))
      )
    )
    // Low: the direct registers control the clocking, as a testbench or
    // bringup script uses by hand. High: the table controls it, indexed by the
    // rate training settled on. The entry is applied automatically whenever
    // training moves to a new rate; see `autoApply`.
    val freqSelAutoEn = RegInit(false.B)
    // With the table in charge, high has each entry carry the forwarded
    // clock's phase too (`txClkPhase`, `clkPhaseSel`, `clkGateEdgeSel`). Low,
    // out of reset, the table moves only the rate and the phase stays with the
    // direct registers, as PhyTest sets it, so an entry written without a
    // phase changes nothing it did not before.
    val clkPhaseFromTable = RegInit(false.B)
    val phaseFromTable = freqSelAutoEn && clkPhaseFromTable

    // MBINIT.REPAIRCLK's own forwarded clock phase, for the clock-detect
    // switch below. There the RX samples the partner's clock on this die's
    // TX quadrature clock, so this phase places those samples, and the data
    // phase would leave them wherever the two dies' offset puts them. Off
    // out of reset. `repairPhaseLive` is the copy the switch took, so a write
    // mid-switch changes nothing until the next one.
    val repairClkPhase = RegInit(UcieClkRegs.repairClkPhaseReset)
    val repairPhaseLive = RegInit(UcieClkRegs.repairClkPhaseReset)
    // The tile runs `repairPhaseLive`, and the TX gate is held shut to move it
    val repairPhaseOn = RegInit(false.B)
    val repairTxGating = RegInit(false.B)

    // `freqSel` crosses from the sideband clock. It changes only in SPEEDIDLE
    // and is then held, so a word crossing is sound. The bits can skew for a
    // cycle while it settles, and the table is read only after it stops.
    val freqSelSync = withClockAndReset(clock, reset) {
      Sync3.word(io.freqSel)
    }
    val selected = rateCfg(freqSelSync(2, 0))

    // Lock crosses from the tile's own timing rather than any clock here. Each
    // bit is an independent level that settles once per wake-up, so a per-bit
    // synchronizer is the whole crossing.
    val pllLockSync = withClockAndReset(clock, reset) {
      Sync3.word(io.pllLock)
    }

    // CLOCK METERS
    //
    // Cycles each PHY clock ran in the last `UcieClkRegs.meterWindowCycles`
    // chip clock cycles. This block always answers, so software can check
    // here whether a clock runs and at what rate. A nonzero `clkMeterPhyTest`
    // means a PhyTest register access will not hang. `clkMeterRxDiv` shows
    // whether the partner's forwarded clock is arriving.
    //
    // Each clock runs its own counter, and its Gray code crosses into this
    // domain, so every sample is a value the counter held. The counters reset
    // only on the chip reset, so they keep counting through the UCIe and
    // datapath resets. The chip reset reaches each counter through a
    // synchronizer on that counter's clock, like every UCIe domain's reset.
    // It asserts at once (so a stopped counter still clears) and releases on
    // the counter's clock (so all bits leave reset on the same edge).
    def grayToBinary(g: UInt): UInt =
      VecInit((0 until g.getWidth).map(i => g(g.getWidth - 1, i).xorR)).asUInt
    val meterWindow = RegInit(0.U(log2Ceil(UcieClkRegs.meterWindowCycles).W))
    meterWindow := meterWindow + 1.U
    val clkMeters =
      io.meterClocks.zip(UcieClkRegs.meteredClocks).map { case (clk, name) =>
        val counterRstSync = Module(new RstSync()(params.includeDefaultModels))
        counterRstSync.suggestName(s"meterRstSync$name")
        counterRstSync.io.clk := clk
        counterRstSync.io.rstbAsync := !reset.asBool
        val counterRst = (!counterRstSync.io.rstbSync).asAsyncReset
        val gray = withClockAndReset(clk, counterRst) {
          val count = RegInit(0.U(UcieClkRegs.meterWidth.W))
          count := count + 1.U
          val gray = RegInit(0.U(UcieClkRegs.meterWidth.W))
          gray := count ^ (count >> 1)
          gray
        }
        val now = grayToBinary(
          freechips.rocketchip.util.SynchronizerShiftReg(gray, 2)
        )
        val last = RegInit(0.U(UcieClkRegs.meterWidth.W))
        val rate = RegInit(0.U(UcieClkRegs.meterWidth.W))
        when(meterWindow === 0.U) {
          rate := now - last
          last := now
        }
        rate
      }

    // Sticky per PLL, PLL8 in bit 0: the PLL lost lock while enabled, after
    // having locked since it was last enabled. Written to zero to clear.
    val pllLockLost = RegInit(VecInit(Seq.fill(2)(false.B)))
    val pllLockedSinceEn = RegInit(VecInit(Seq.fill(2)(false.B)))
    for ((en, i) <- Seq(io.pll8En, io.pll12En).zipWithIndex) {
      when(!en) {
        pllLockedSinceEn(i) := false.B
      }.elsewhen(pllLockSync(i)) {
        pllLockedSinceEn(i) := true.B
      }
      when(en && pllLockedSinceEn(i) && !pllLockSync(i)) {
        pllLockLost(i) := true.B
      }
    }
    // Two more selects, held like the rest.
    val (sbClkDiv, sbClkBypassEn, rxClkFromTxQ) =
      (
        RegInit(2.U(ClockingTile.sbClkDivWidth.W)),
        RegInit(true.B),
        RegInit(false.B)
      )
    // What the PHY test and TX sideband dividers each divide (0 PLL8, 1
    // PLL12), held like the rest. Both reset to PLL8, which has no effect
    // until a clock leaves its bypass pin.
    val (phyTestClkSrcSel, sbClkSrcSel) =
      (
        RegInit(0.U(ClockingTile.phyTestClkSrcSelWidth.W)),
        RegInit(0.U(ClockingTile.sbClkSrcSelWidth.W))
      )

    // Which tap of the TX clock gate's data clock chain the TX quadrature
    // clock's flops use; see the tile's `ClkGateEdgeSel`. The right tap
    // depends on the lag from the delay code and coarse phase, so every apply
    // (phase-only included) moves it with them, but writing it starts none.
    // Written before the delay code or phase, it moves in the same apply, so
    // the gate never shuts or opens on one tap at a lag meant for the other.
    // Resets low: the tap that changes as the data clock rises.
    val clkGateEdgeSel = RegInit(false.B)

    // Each PLL's digital loop settings and RDAC code, and PLL8's coarse
    // frequency code. Applied, like the PLL enables, so settings and enable
    // can move together. They reset to placeholders until the PLL designer
    // gives nominal values. A change under a running PLL can unlock it while
    // the clocks it feeds keep running, so change them with the PLL off.
    val pll8Cfg = RegInit(ClockingTile.pllCfgReset(ClockingTile.pll8Settings))
    val pll12Cfg =
      RegInit(ClockingTile.pllCfgReset(ClockingTile.pll12Settings))
    val pll8Dcoarse = RegInit(
      ClockingTile.pll8Settings.dcoarse.U(ClockingTile.pllDcoarseWidth.W)
    )

    // Software enables for the PHY test and TX sideband clock gates, after
    // each bypass mux. On at reset: the register blocks behind the UCIe reset
    // run on these clocks, which must run for that reset to release.
    //
    // `gatePhyTestOnApply`/`gateSbOnApply`: when on, an apply shuts that
    // clock's gate during the switch only if it changes what the clock
    // depends on (bypass select, or PLL select or ratio while on the
    // divider). A table rate change changes neither clock, so it does not
    // stop the UCIe controller. When off, the apply leaves the gate to
    // software.
    val (phyTestClkEn, sbClkEn, gatePhyTestOnApply, gateSbOnApply) =
      (RegInit(true.B), RegInit(true.B), RegInit(true.B), RegInit(true.B))

    // Manual mode, for sequencing the clocking by hand (e.g. after tapeout, or
    // to work around an FSM bug).
    //
    // Low (default): FSM mode, as described here. The apply sequencer moves
    // the applied fields under a gate, `freqSelAutoEn` hands control to the
    // rate table, and the sequencer tells the controller when its clocks are
    // ready.
    //
    // High: every output follows its own register only and takes effect when
    // written (applied fields, PLL enables, three gate enables). The table and
    // sequencer are idle, and the `manualClks*` registers drive the
    // controller's clock handshake. Clean sequencing is up to software. The
    // divider resets and the UCIe reset behave the same in both modes.
    //
    // Switching mode moves no output. On entry, each register loads its
    // output's current value (e.g. applied fields from their live copies),
    // which software then reads back. In manual mode the live copies follow
    // the registers. On exit the FSM continues from there, and with
    // `freqSelAutoEn` set the rate table applies.
    //
    // `manual` lags `manualReq` by a cycle. The registers load in that cycle,
    // so the outputs switch to registers already holding their values.
    val manualReq = RegInit(false.B)
    val manual = RegNext(manualReq, false.B)
    val enteringManual = manualReq && !manual
    val (manualClksReady, manualClksReadyFreqSel, manualClksUngated) =
      (RegInit(false.B), RegInit(0.U(4.W)), RegInit(false.B))

    // The copy the tile runs on. The registers above hold what software
    // wrote. Nothing reaches the tile until an apply moves it here, which
    // happens only while the TX clock is gated.
    //
    // Resets to match the shadow registers: analog bypass pin, no PLL. Zero
    // would select PLL8 with that PLL off, a dead UCIe main clock that the
    // PHY test clock domain (on its own bypass pin) would not notice.
    val live = RegInit(
      (new ClkRateCfgIO).Lit(
        _.txClkPhase -> 0.U,
        _.delayTaps -> ClockingTile.phaseSelWidth.U,
        _.clkGateEdgeSel -> false.B,
        _.mainClkSel -> 3.U,
        _.txClkDiv -> 0.U,
        _.pll8En -> false.B,
        _.pll12En -> false.B,
        _.x2En -> false.B
      )
    )
    // The PHY test and TX sideband divisions are not in the rate table, so they
    // have live copies of their own, reset to what the shadow registers say.
    val livePhyTestDiv = RegInit(4.U(ClockingTile.phyTestClkDivWidth.W))
    val liveSbDiv = RegInit(2.U(ClockingTile.sbClkDivWidth.W))
    val liveSbBypass = RegInit(true.B)
    val livePhyTestBypass = RegInit(true.B)
    val liveSbSrc = RegInit(0.U(ClockingTile.sbClkSrcSelWidth.W))
    val livePhyTestSrc = RegInit(0.U(ClockingTile.phyTestClkSrcSelWidth.W))
    // So do the TX quadrature clock's coarse phase and the global delay line,
    // which are training results rather than properties of a rate, and the TX
    // gate's edge select that goes with them.
    val liveTxClkPhase = RegInit(0.U(ClockingTile.txClkPhaseWidth.W))
    val liveClkPhaseSel =
      RegInit(UcieClkRegs.maxPhaseSel.U(ClockingTile.phaseSelWidth.W))
    val liveClkGateEdgeSel = RegInit(false.B)
    // And each PLL's loop settings, applied with its enable.
    val livePll8Cfg =
      RegInit(ClockingTile.pllCfgReset(ClockingTile.pll8Settings))
    val livePll12Cfg =
      RegInit(ClockingTile.pllCfgReset(ClockingTile.pll12Settings))
    val livePll8Dcoarse = RegInit(
      ClockingTile.pll8Settings.dcoarse.U(ClockingTile.pllDcoarseWidth.W)
    )

    // The table entry an apply copies: the one for `freqSel` as the apply
    // started, when it had settled. `freqSel` read at the copy, 32 cycles
    // later, could be mid-change.
    val applyRate = RegInit(0.U(3.W))
    val applyEntry = rateCfg(applyRate)
    val pending = Wire(new ClkRateCfgIO)
    pending.mainClkSel := Mux(freqSelAutoEn, applyEntry.mainClkSel, mainClkSel)
    pending.txClkDiv := Mux(freqSelAutoEn, applyEntry.txClkDiv, txClkDiv)
    pending.pll8En := Mux(freqSelAutoEn, applyEntry.pll8En, pll8En)
    pending.pll12En := Mux(freqSelAutoEn, applyEntry.pll12En, pll12En)
    pending.x2En := Mux(freqSelAutoEn, applyEntry.x2En, x2En)
    // The phase too: the entry's with the table in charge of it, else the
    // direct registers (the delay line as a tap count, as the table keeps it)
    pending.txClkPhase := Mux(phaseFromTable, applyEntry.txClkPhase, txClkPhase)
    pending.delayTaps :=
      Mux(phaseFromTable, applyEntry.delayTaps, PopCount(clkPhaseSel))
    pending.clkGateEdgeSel :=
      Mux(phaseFromTable, applyEntry.clkGateEdgeSel, clkGateEdgeSel)

    // Which lock the gate waits on. The tile reports each PLL's lock raw, so
    // the selection is decoded here, with every selector listed. Then a macro
    // that leaves an unselected PLL's pin undriven (or has none on the bypass
    // path) cannot feed a stale value or an X into the wait. Selector 2 (PLL8
    // X2 clock) has no lock and is ready once PLL8 is. Selector 3 (analog
    // bypass pin) has no lock and counts as ready. Ready is also the default,
    // so a selector added to the tile later fails safe instead of indexing
    // past the lock vector.
    val mainClkLocked = MuxLookup(live.mainClkSel, true.B)(
      Seq(
        0.U -> pllLockSync(0),
        1.U -> pllLockSync(1),
        2.U -> pllLockSync(0)
      )
    )

    // What ends the gate once the new configuration is in, and the delay the
    // `delay` source counts out.
    val ungateSrc = RegInit(ClkUngateSrc.pllLock)
    val ungateDelay = RegInit(
      UcieClkRegs.defaultUngateDelay.U(UcieClkRegs.ungateDelayWidth.W)
    )
    // Chip clock cycles the gates stay shut before the configuration moves,
    // and again after they open.
    val gateDwell = RegInit(
      UcieClkRegs.defaultGateDwell.U(UcieClkRegs.ungateDelayWidth.W)
    )
    // Write to release the gate by hand. Works for any source, so software
    // can recover from a condition that never arrives (a PLL that will not
    // lock, a delay set too long) without a hidden timeout in the sequencer.
    // The sequencer clears it once acted on.
    val ungateReq = RegInit(false.B)

    // The UCIe reset. Resets the UCIe block (PHY, PhyTest, the controller, the
    // queue ends and `UcieTLRegs`) but not this register file, which runs on
    // the chip clock and chip reset. Configure the clocking here, then
    // restart everything else on it. `UcieTLRegs` is reset too, so set that
    // block up after this.
    //
    // It is the only reset the UCIe clock domains take; the chip reset stops
    // here. It resets asserted, so the block stays in reset until software
    // sets up the clocking and releases it. Until then the PhyTest and
    // controller register blocks do not answer.
    //
    // Bringup only. An access in flight to `UcieTLRegs`, or mainband traffic,
    // is in this reset's domain and behind the same crossbar, and a response
    // lost to the reset hangs it. `setup_ucie` asserts this first, with both
    // quiet.
    //
    // Set asynchronously by the chip reset, since the UCIe clocks may run
    // before the chip clock and would otherwise start in their power-up state.
    val ucieRstReq = RegInit(true.B)
    io.ucieRst := ucieRstReq

    // Resets one direction's clock dividers: the global one in the PHY and
    // one in each tile, including PhyTest's lanes. A level, not a strobe:
    // assert and release it while that direction's clock is stopped (`clkEn`
    // low for TX, `rxClkEn` low for RX), then turn the clock back on. Every
    // divider then restarts on a common edge.
    //
    // At /2 and /4 this and `ucieRst` also stop TxClk, through
    // `txClkGenRstb`, which freezes the TX gate's synchronizer. So the TX gate
    // must have shut before either is asserted: `clkEn` low for at least
    // `gateDwell`. The generated `reset_dividers` and `reset_ucie` wait for it.
    //
    // These reach the dividers as asynchronous resets, so release is clean
    // only with the divided clocks stopped. They live here on the chip clock,
    // not with the lane controls, so they stay writable while the UCIe main
    // clock and every PHY clock divided from it are stopped. `ucieRst` holds
    // them too, so restarting the block restarts its dividers. Each comes
    // straight off a flop, so the async reset never sees a glitch from an OR
    // of changing inputs.
    val txDividerRst = RegInit(false.B)
    val rxDividerRst = RegInit(false.B)
    io.txDividerRstb :=
      RegNext(!(ucieRstReq || txDividerRst), false.B).asAsyncReset
    // The clock-detect switch below holds the RX dividers too, with the RX
    // clock gated, so a `repairDivRst` that is not yet declared is referenced
    // through a wire.
    val repairDivRstWire = Wire(Bool())
    io.rxDividerRstb :=
      RegNext(
        !(ucieRstReq || rxDividerRst || repairDivRstWire),
        false.B
      ).asAsyncReset

    // Applying a configuration: gate, switch under the gate, ungate. A mux,
    // divider or delay code changed under a running clock glitches the
    // domains behind it. The TX clock gate follows the global delay line and
    // every TX mux and divider, so it covers the TX data and TX quadrature
    // clocks; every apply shuts it. The PHY test and TX sideband clocks have
    // their own gates after their PLL dividers, shut only when an apply
    // changes something under them; see `gatePhyTestOnApply`.
    //
    // With `phaseAutoApply` set, in FSM mode, writing the TX quadrature coarse
    // phase or the global delay line with a value the tile does not run
    // starts an apply by itself. It shuts only the TX gate, moves only those
    // two and `clkGateEdgeSel`, and skips the ungate wait, since no PLL
    // changed. In manual mode they drive their pins directly, like every
    // other field.
    val applyReq = RegInit(false.B)
    val applyBusy = RegInit(false.B)
    // Whether the apply under way is a whole one, as opposed to a phase alone.
    val applyFull = RegInit(false.B)
    val applyCount = RegInit(0.U(UcieClkRegs.ungateDelayWidth.W))
    // `>=` rather than `===`, so that a dwell shortened mid-wait still ends
    // it. A dwell of zero acts as one.
    val gateDwellDone = applyCount +& 1.U >= gateDwell
    val cfgGate = RegInit(false.B)
    val cfgGatePhyTest = RegInit(false.B)
    val cfgGateSb = RegInit(false.B)

    // Meant to hold the main clock dividers (which make the TX clocks from the
    // main clock) in reset during the switch, so they restart together at the
    // requested phase. `main_clk_sel_core` has no reset, so it reaches
    // nothing: the dividers run whenever the main clock does, and TxClkQ's
    // lead is the requested phase give or take whole main clock periods. The
    // lane dividers, past the gate, are not reset and keep their count across
    // an apply.
    //
    // Also asserted by `txDividerRstb`'s sources (software's divider reset
    // and the UCIe reset), so these two restart with the rest.
    val cfgTxClkGenRst = RegInit(false.B)
    io.txClkGenRstb := RegNext(
      !(ucieRstReq || txDividerRst || cfgTxClkGenRst),
      false.B
    ).asAsyncReset

    // Resets the clocking tile's PHY test and sideband dividers and the TX
    // clock gate: held with the chip reset, released one chip clock after it.
    io.clkTileRstb := RegNext(true.B, false.B).asAsyncReset

    // High: writing the coarse phase or the delay code starts an apply by
    // itself (see above). Low (reset): they are applied fields like the rest
    // and wait for `clkCfgApply`.
    val phaseAutoApply = RegInit(false.B)

    // A coarse phase or delay code written that the tile does not run yet.
    val phaseChanges = txClkPhase =/= liveTxClkPhase ||
      clkPhaseSel =/= liveClkPhaseSel

    // What an apply changes in each PLL: its enable, or a setting it runs on.
    val pllEnables = Seq(live.pll8En, live.pll12En)
    val pllChanges = Seq(
      pending.pll8En =/= live.pll8En ||
        pll8Cfg.asUInt =/= livePll8Cfg.asUInt ||
        pll8Dcoarse =/= livePll8Dcoarse,
      pending.pll12En =/= live.pll12En ||
        pll12Cfg.asUInt =/= livePll12Cfg.asUInt
    )
    // Whether a clock on `bypass` and `src` divides PLL `i`.
    def divides(bypass: Bool, src: UInt, i: Int): Bool =
      !bypass && src === i.U

    // What an apply changes under the PHY test and TX sideband clocks: the
    // bypass select, the PLL select or ratio while the clock stays on its
    // divider, or the PLL it divides. On the bypass pin, the rest are behind
    // the mux and do nothing.
    def pllUnder(bypass: Bool, src: UInt): Bool =
      (0 until 2)
        .map(i => divides(bypass, src, i) && pllChanges(i))
        .reduce(_ || _)
    val phyTestChanges = phyTestClkBypassEn =/= livePhyTestBypass ||
      (!phyTestClkBypassEn && (phyTestClkSrcSel =/= livePhyTestSrc ||
        phyTestClkDiv =/= livePhyTestDiv)) ||
      pllUnder(livePhyTestBypass, livePhyTestSrc)
    val sbChanges = sbClkBypassEn =/= liveSbBypass ||
      (!sbClkBypassEn && (sbClkSrcSel =/= liveSbSrc || sbClkDiv =/= liveSbDiv)) ||
      pllUnder(liveSbBypass, liveSbSrc)
    // Whether an apply may move those fields now: their gate is shut, software
    // runs that gate, or they change nothing.
    val phyTestSafe = cfgGatePhyTest || !gatePhyTestOnApply || !phyTestChanges
    val sbSafe = cfgGateSb || !gateSbOnApply || !sbChanges

    // A PHY test or TX sideband clock reopened onto its divider must also
    // wait for the PLL it divides, which this apply may have just turned on.
    // A PLL that is off counts as ready: its clock's gate stays shut (see
    // `phyTestPllOff`), so nothing waits on it.
    def srcLocked(src: UInt): Bool = Mux(
      src(0),
      !pllEnables(1) || pllLockSync(1),
      !pllEnables(0) || pllLockSync(0)
    )
    val phyTestLocked = !cfgGatePhyTest || livePhyTestBypass ||
      srcLocked(livePhyTestSrc)
    val sbLocked = !cfgGateSb || liveSbBypass || srcLocked(liveSbSrc)
    val applyPhase = RegInit(ClkApplyPhase.idle)

    // `>=` rather than `===` so that a delay shortened mid-wait still ends it,
    // and a delay of zero releases the gate the cycle it is reached.
    val ungateOk = ungateReq || MuxLookup(ungateSrc, false.B)(
      Seq(
        ClkUngateSrc.pllLock -> (mainClkLocked && phyTestLocked && sbLocked),
        ClkUngateSrc.delay -> (applyCount >= ungateDelay)
      )
    )

    // After an apply changes the settings of a PLL that stays on, its lock
    // can take a while to drop, if the change upsets it at all. So the wait
    // doesn't end in its first `gateDwell` cycles, and a lock lost in them
    // holds the gates until it returns.
    val pllSettling = RegInit(false.B)
    val pllHolding = applyPhase === ClkApplyPhase.ungateWait &&
      !gateDwellDone && pllSettling

    // Whether the tile is running the table's entry for the rate training has
    // settled on: its phase too, unless the phase is the direct registers'.
    val liveIsSelected = {
      val rate = Seq[ClkRateCfgIO => Data](
        _.mainClkSel,
        _.txClkDiv,
        _.pll8En,
        _.pll12En,
        _.x2En
      )
      val phase = Seq[ClkRateCfgIO => Data](
        _.txClkPhase,
        _.delayTaps,
        _.clkGateEdgeSel
      )
      def same(fs: Seq[ClkRateCfgIO => Data]): Bool =
        fs.map(f => f(live).asUInt === f(selected).asUInt).reduce(_ && _)
      require(
        (rate ++ phase).map(_(live).getWidth).sum == live.getWidth,
        "every ClkRateCfgIO field must be compared"
      )
      same(rate) && (!phaseFromTable || same(phase))
    }

    // With the table in charge, the sequencer applies a new rate without
    // software. It starts whenever the live configuration differs from the
    // table's entry for the current rate (after a training rate change,
    // turning `freqSelAutoEn` on, or rewriting the entry in use). `freqSel`
    // crosses as a multi-bit level, so it must first hold steady for a few
    // cycles, or a bit arriving a cycle late could apply the wrong entry.
    val freqSelSettled = {
      val last = RegNext(freqSelSync, 0.U)
      val held = RegInit(0.U(log2Ceil(UcieClkRegs.freqSelSettleCycles + 1).W))
      when(freqSelSync =/= last) {
        held := 0.U
      }.elsewhen(held =/= UcieClkRegs.freqSelSettleCycles.U) {
        held := held + 1.U
      }
      held === UcieClkRegs.freqSelSettleCycles.U
    }
    val autoApply = freqSelAutoEn && freqSelSettled && !liveIsSelected

    // Manual mode, from the request on: the sequencer is idle with its gates
    // open and nothing pending, and an apply written meanwhile is dropped.
    when(manualReq || manual) {
      applyPhase := ClkApplyPhase.idle
      applyBusy := false.B
      applyFull := false.B
      applyReq := false.B
      ungateReq := false.B
      cfgGate := false.B
      cfgGatePhyTest := false.B
      cfgGateSb := false.B
      cfgTxClkGenRst := false.B
      applyCount := 0.U
      pllSettling := false.B
    }.otherwise {
      switch(applyPhase) {
        is(ClkApplyPhase.idle) {
          // With the table in charge, a requested apply also waits for
          // `freqSel` to settle, so the entry it latches is a real one.
          when(
            (applyReq && (!freqSelAutoEn || freqSelSettled)) || autoApply
          ) {
            applyBusy := true.B
            applyFull := true.B
            applyRate := freqSelSync(2, 0)
            cfgGate := true.B
            cfgGatePhyTest := gatePhyTestOnApply && phyTestChanges
            cfgGateSb := gateSbOnApply && sbChanges
            // A release written before this apply must not end its wait.
            ungateReq := false.B
            applyCount := 0.U
            applyPhase := ClkApplyPhase.gateIn
          }.elsewhen(phaseAutoApply && phaseChanges) {
            applyBusy := true.B
            applyFull := false.B
            cfgGate := true.B
            applyCount := 0.U
            applyPhase := ClkApplyPhase.gateIn
          }
        }
        is(ClkApplyPhase.gateIn) {
          // Long enough for the gate to have taken on the slowest clock the
          // tile can produce before anything moves.
          applyCount := applyCount + 1.U
          when(gateDwellDone) {
            // The phase goes with the entry when the table is in charge of it
            // and this is a whole apply. The direct registers take it too, so
            // a read shows what runs and `clkPhaseAutoApply` sees no change
            // to chase. The live entry's phase fields follow every apply, so
            // a phase moved by hand under the table reads as not the table's
            // and the entry applies again, unless the phase is left to the
            // direct registers (`clkPhaseFromTable` low).
            val tableFull = applyFull && phaseFromTable
            val newTxClkPhase =
              Mux(tableFull, applyEntry.txClkPhase, txClkPhase)
            val newClkPhaseSel = Mux(
              tableFull,
              UcieClkRegs.thermometer(applyEntry.delayTaps),
              clkPhaseSel
            )
            val newClkGateEdgeSel =
              Mux(tableFull, applyEntry.clkGateEdgeSel, clkGateEdgeSel)
            liveTxClkPhase := newTxClkPhase
            liveClkPhaseSel := newClkPhaseSel
            liveClkGateEdgeSel := newClkGateEdgeSel
            live.txClkPhase := newTxClkPhase
            live.delayTaps := PopCount(newClkPhaseSel)
            live.clkGateEdgeSel := newClkGateEdgeSel
            when(tableFull) {
              txClkPhase := newTxClkPhase
              clkPhaseSel := newClkPhaseSel
              clkGateEdgeSel := newClkGateEdgeSel
            }
            when(applyFull) {
              // Taken now, so a request written from here on runs again
              // after this apply, with the shadows as they are then. So does
              // a PHY test or sideband field written after this apply chose
              // which gates to shut: copied now, it would switch that clock
              // with its gate open.
              applyReq := !(phyTestSafe && sbSafe)
              // A PLL under a PHY test or sideband clock whose gate is open
              // can't move either. Then nothing in the rate or the PLLs
              // moves, so the main clock doesn't land on a PLL left behind,
              // and the apply that follows moves it all.
              val pllSafe = (0 until 2)
                .map(i =>
                  (phyTestSafe ||
                    !divides(livePhyTestBypass, livePhyTestSrc, i)) &&
                    (sbSafe || !divides(liveSbBypass, liveSbSrc, i))
                )
                .reduce(_ && _)
              when(pllSafe) {
                live := pending
                livePll8Cfg := pll8Cfg
                livePll12Cfg := pll12Cfg
                livePll8Dcoarse := pll8Dcoarse
                pllSettling := (live.pll8En && pending.pll8En &&
                  (pll8Cfg.asUInt =/= livePll8Cfg.asUInt ||
                    pll8Dcoarse =/= livePll8Dcoarse)) ||
                  (live.pll12En && pending.pll12En &&
                    pll12Cfg.asUInt =/= livePll12Cfg.asUInt)
              }
              when(phyTestSafe) {
                livePhyTestDiv := phyTestClkDiv
                livePhyTestBypass := phyTestClkBypassEn
                livePhyTestSrc := phyTestClkSrcSel
              }
              when(sbSafe) {
                liveSbDiv := sbClkDiv
                liveSbBypass := sbClkBypassEn
                liveSbSrc := sbClkSrcSel
              }
            }
            // Whenever this apply can have upset the main clock dividers: a new
            // source or ratio, or a new coarse phase. A delay code alone is
            // past them.
            cfgTxClkGenRst := applyFull || txClkPhase =/= liveTxClkPhase
            applyCount := 0.U
            applyPhase := ClkApplyPhase.ungateWait
          }
        }
        is(ClkApplyPhase.ungateWait) {
          // A phase alone has no new source to wait out.
          applyCount := applyCount + 1.U
          when(!applyFull || (ungateOk && !pllHolding)) {
            when(applyFull) {
              ungateReq := false.B
            }
            pllSettling := false.B
            cfgTxClkGenRst := false.B
            applyCount := 0.U
            applyPhase := ClkApplyPhase.rstOut
          }
        }
        is(ClkApplyPhase.rstOut) {
          // The main clock dividers' reset released before the gate opens on
          // them.
          applyCount := applyCount + 1.U
          when(applyCount === (UcieClkRegs.clkGenRstDwell - 1).U) {
            cfgGate := false.B
            cfgGatePhyTest := false.B
            cfgGateSb := false.B
            applyCount := 0.U
            applyPhase := ClkApplyPhase.gateOut
          }
        }
        is(ClkApplyPhase.gateOut) {
          // The same dwell on the way out, so the clocks are back before
          // software is told the apply is done.
          applyCount := applyCount + 1.U
          when(gateDwellDone) {
            applyBusy := false.B
            applyPhase := ClkApplyPhase.idle
          }
        }
      }
    }

    // What `clkCfgBusy` reads: an apply under way, or a request or phase
    // written that one is about to carry, so a read straight after the write
    // already sees it.
    val busyObserved = applyBusy ||
      (!manual && (applyReq || (phaseAutoApply && phaseChanges)))

    // Stands in for a PHY PLL lock to the UCIe controller. An apply sets it
    // when it ungates, by the `clkCfgUngateSrc` condition, and it holds from
    // then on: no apply in progress and, with the PLL source, that PLL still
    // locked. The delay and software sources are for an untrusted or unwired
    // lock, so for those a finished apply is enough.
    //
    // With the rate table in charge, it also waits until the live
    // configuration is the table's entry for the rate training asked for
    // (`autoApply`), so a rate change holds training until its apply ends.
    // The rate goes out with it, so the controller can tell this reply from
    // one about the previous rate.
    //
    // A phase-only apply leaves it set: rate and lock do not change, and the
    // TX gate shuts briefly, as when software drops `clkEn`. Only the ungated
    // flag drops.
    val clksStable = !(applyBusy && applyFull) &&
      (ungateSrc =/= ClkUngateSrc.pllLock || mainClkLocked)
    val rateLive = !freqSelAutoEn || liveIsSelected
    val (fsmClksReady, fsmClksReadyFreqSel, fsmClksUngated) =
      (
        RegNext(clksStable && rateLive, false.B),
        RegNext(freqSelSync, 0.U),
        // Ungated is the same, less the rate, with no apply of any kind under
        // way and with software's `clkEn` on.
        RegNext(clksStable && !applyBusy && clkEn, false.B)
      )

    // Each output's FSM-mode value. The gates are software's enable, shut
    // while an apply holds them. The PLL enables are what was applied, even
    // for a PLL the PHY test or TX sideband divider uses. An apply that turns
    // that PLL off shuts that clock's gate while the clock still runs, and the
    // gate stays shut while the PLL is off. A gate takes its enable on the
    // clock it gates, so one left open on a stopped clock would pass the first
    // edges of the PLL starting up again.
    val phyTestPllOff = (0 until 2)
      .map(i => divides(livePhyTestBypass, livePhyTestSrc, i) && !pllEnables(i))
      .reduce(_ || _)
    val sbPllOff = (0 until 2)
      .map(i => divides(liveSbBypass, liveSbSrc, i) && !pllEnables(i))
      .reduce(_ || _)
    val fsmClkEn = clkEn && !cfgGate
    val fsmPhyTestClkEn = phyTestClkEn && !cfgGatePhyTest && !phyTestPllOff
    val fsmSbClkEn = sbClkEn && !cfgGateSb && !sbPllOff

    // Into manual mode: every register takes what its output is, so the
    // outputs do not move when they switch over to the registers.
    when(enteringManual) {
      mainClkSel := live.mainClkSel
      txClkDiv := live.txClkDiv
      txClkPhase := liveTxClkPhase
      clkPhaseSel := liveClkPhaseSel
      clkGateEdgeSel := liveClkGateEdgeSel
      x2En := live.x2En
      pll8En := live.pll8En
      pll12En := live.pll12En
      pll8Cfg := livePll8Cfg
      pll12Cfg := livePll12Cfg
      pll8Dcoarse := livePll8Dcoarse
      phyTestClkDiv := livePhyTestDiv
      phyTestClkSrcSel := livePhyTestSrc
      phyTestClkBypassEn := livePhyTestBypass
      sbClkDiv := liveSbDiv
      sbClkSrcSel := liveSbSrc
      sbClkBypassEn := liveSbBypass
      clkEn := fsmClkEn
      phyTestClkEn := fsmPhyTestClkEn
      sbClkEn := fsmSbClkEn
      manualClksReady := fsmClksReady
      manualClksReadyFreqSel := fsmClksReadyFreqSel
      manualClksUngated := fsmClksUngated
    }
    // In manual mode: the live copies follow the registers, so the FSM picks
    // up from them when it is handed back the outputs.
    when(manual) {
      live.mainClkSel := mainClkSel
      live.txClkDiv := txClkDiv
      live.txClkPhase := txClkPhase
      live.delayTaps := PopCount(clkPhaseSel)
      live.clkGateEdgeSel := clkGateEdgeSel
      liveTxClkPhase := txClkPhase
      liveClkPhaseSel := clkPhaseSel
      liveClkGateEdgeSel := clkGateEdgeSel
      live.x2En := x2En
      live.pll8En := pll8En
      live.pll12En := pll12En
      livePll8Cfg := pll8Cfg
      livePll12Cfg := pll12Cfg
      livePll8Dcoarse := pll8Dcoarse
      livePhyTestDiv := phyTestClkDiv
      livePhyTestSrc := phyTestClkSrcSel
      livePhyTestBypass := phyTestClkBypassEn
      liveSbDiv := sbClkDiv
      liveSbSrc := sbClkSrcSel
      liveSbBypass := sbClkBypassEn
    }

    // Every output that picks between the registers and the FSM goes out
    // through a flop, so a mode switch or an apply can't glitch a PLL enable,
    // a clock mux select or a gate enable. Each resets to its source's reset
    // value, asynchronously, like the rest.
    def flop[T <: Data](x: T, init: T): T = RegNext(x, init)
    io.mainClkSel := flop(Mux(manual, mainClkSel, live.mainClkSel), 3.U)
    io.pll8En := flop(Mux(manual, pll8En, live.pll8En), false.B)
    io.pll12En := flop(Mux(manual, pll12En, live.pll12En), false.B)
    io.x2En := flop(Mux(manual, x2En, live.x2En), false.B)
    io.pll8Cfg := flop(
      Mux(manual, pll8Cfg, livePll8Cfg),
      ClockingTile.pllCfgReset(ClockingTile.pll8Settings)
    )
    io.pll12Cfg := flop(
      Mux(manual, pll12Cfg, livePll12Cfg),
      ClockingTile.pllCfgReset(ClockingTile.pll12Settings)
    )
    io.pll8Dcoarse := flop(
      Mux(manual, pll8Dcoarse, livePll8Dcoarse),
      ClockingTile.pll8Settings.dcoarse.U(ClockingTile.pllDcoarseWidth.W)
    )
    io.txClkDiv := flop(Mux(manual, txClkDiv, live.txClkDiv), 0.U)
    io.txClkPhase := flop(
      Mux(
        repairPhaseOn,
        repairPhaseLive.txClkPhase,
        Mux(manual, txClkPhase, liveTxClkPhase)
      ),
      0.U
    )
    io.phyTestClkDiv :=
      flop(Mux(manual, phyTestClkDiv, livePhyTestDiv), 4.U)
    io.phyTestClkSrcSel :=
      flop(Mux(manual, phyTestClkSrcSel, livePhyTestSrc), 0.U)
    io.phyTestClkBypassEn :=
      flop(Mux(manual, phyTestClkBypassEn, livePhyTestBypass), true.B)
    io.sbClkDiv := flop(Mux(manual, sbClkDiv, liveSbDiv), 2.U)
    io.sbClkSrcSel := flop(Mux(manual, sbClkSrcSel, liveSbSrc), 0.U)
    io.sbClkBypassEn := flop(Mux(manual, sbClkBypassEn, liveSbBypass), true.B)

    // The UCIe controller's clock-detect switch for MBINIT.REPAIRCLK: the RX
    // onto this die's TX clock while the request holds, so the P clock lane
    // samples the forwarded clock as data, and back afterwards.
    //
    // Onto the TX clock, as the generated `set_rx_clk_src` and
    // `reset_dividers` do it: RX clock gated, mux switched with the RX
    // dividers held in reset, reset released, gate reopened, each step held
    // a gate dwell. The TX clock runs throughout, so the gate takes each
    // enable and the dividers restart on a clean edge; the deserializers'
    // first word after the restart is whatever their flops held, and the TX
    // clock flushes it long before the partner's pattern arrives. A dead
    // forwarded clock, which is what REPAIRCLK looks for, gives the gate no
    // edge to shut on; the mux then switches under an open gate, as it does
    // for software, and the TX clock's first edges shut and reopen it.
    //
    // Back onto the forwarded clock, the mux switches with the gate open and
    // the dividers running, and nothing else. The forwarded clock is parked
    // then, and the partner's next burst starts it: a gate shut for the
    // switch could only reopen on that burst's first three edges and would
    // lose its first six UI, and dividers reset for it would hand the
    // burst's first group over inside their flops' stale word. Either leaves
    // the controller's RX aligner locking a group late. Switched live, the
    // deserializers keep the zeros they sampled on the TX clock and the burst
    // arrives whole in the word after them; the one runt the switch can make
    // moves the word boundary, which the aligner finds again on that burst.
    //
    // Software's own `rxClkFromTxQ` stays in force either way. The
    // acknowledge is the applied level once the switch has settled, which
    // the controller compares with its request. In both FSM and manual mode,
    // since neither sequences these.
    // Each synchronized on its own, then combined
    val repairReqSync =
      Sync3(io.rxClkFromTxQReq) && Sync3(io.rxClkFromTxQAllowed)
    val repairApplied = RegInit(false.B)
    val repairGating = RegInit(false.B)
    val repairDivRst = RegInit(false.B)
    val repairAck = RegInit(false.B)
    val repairPhase = RegInit(0.U(3.W))
    val repairCount = RegInit(0.U(UcieClkRegs.ungateDelayWidth.W))
    val repairDwellDone = repairCount +& 1.U >= gateDwell
    repairCount := Mux(repairPhase === 0.U, 0.U, repairCount + 1.U)
    // With `repairClkPhase` enabled, the TX gate shuts with the RX gate, the
    // tile takes REPAIRCLK's phase with the mux, and both gates reopen
    // together. The RX is on the TX clock by then, so its dividers restart
    // with that clock stopped. On the way back the TX gate alone shuts again
    // to restore the data phase, and the acknowledge drops only after, so
    // REPAIRVAL's patterns go out on the data phase.
    switch(repairPhase) {
      is(0.U) {
        when(repairReqSync && !repairApplied) {
          repairGating := true.B
          repairTxGating := repairClkPhase.en
          repairPhaseLive := repairClkPhase
          repairPhase := 1.U
        }.elsewhen(!repairReqSync && repairApplied) {
          repairApplied := false.B
          repairTxGating := repairPhaseOn
          repairPhase := Mux(repairPhaseOn, 6.U, 5.U)
        }
      }
      is(1.U) {
        when(repairDwellDone) {
          repairApplied := true.B
          repairDivRst := true.B
          repairPhaseOn := repairPhaseLive.en
          repairCount := 0.U
          repairPhase := 2.U
        }
      }
      is(2.U) {
        when(repairDwellDone) {
          repairDivRst := false.B
          repairCount := 0.U
          repairPhase := 3.U
        }
      }
      is(3.U) {
        when(repairDwellDone) {
          repairGating := false.B
          repairTxGating := false.B
          repairCount := 0.U
          repairPhase := 4.U
        }
      }
      is(4.U) {
        when(repairDwellDone) {
          repairAck := true.B
          repairPhase := 0.U
        }
      }
      is(5.U) {
        when(repairDwellDone) {
          repairAck := false.B
          repairPhase := 0.U
        }
      }
      // Back from REPAIRCLK's phase: the TX gate shut, the data phase back
      is(6.U) {
        when(repairDwellDone) {
          repairPhaseOn := false.B
          repairCount := 0.U
          repairPhase := 7.U
        }
      }
      is(7.U) {
        when(repairDwellDone) {
          repairTxGating := false.B
          repairCount := 0.U
          repairPhase := 5.U
        }
      }
    }
    // The UCIe reset idles it, so a reset mid-switch leaves the RX on the
    // forwarded clock with its gate open, and the tile on the data phase
    when(ucieRstReq) {
      repairApplied := false.B
      repairGating := false.B
      repairDivRst := false.B
      repairAck := false.B
      repairPhase := 0.U
      repairPhaseOn := false.B
      repairTxGating := false.B
    }
    io.rxClkFromTxQAck := repairAck
    io.rxClkFromTxQ := rxClkFromTxQ || repairApplied
    repairDivRstWire := repairDivRst
    io.clkPhaseSel := flop(
      Mux(
        repairPhaseOn,
        UcieClkRegs.thermometer(repairPhaseLive.delayTaps),
        Mux(manual, clkPhaseSel, liveClkPhaseSel)
      ),
      UcieClkRegs.maxPhaseSel.U(ClockingTile.phaseSelWidth.W)
    )
    io.clkEn := flop(Mux(manual, clkEn, fsmClkEn) && !repairTxGating, false.B)
    io.clkGateEdgeSel := flop(
      Mux(
        repairPhaseOn,
        repairPhaseLive.clkGateEdgeSel,
        Mux(manual, clkGateEdgeSel, liveClkGateEdgeSel)
      ),
      false.B
    )
    io.rxClkEn := rxClkEn && !repairGating
    io.phyTestClkEn := flop(Mux(manual, phyTestClkEn, fsmPhyTestClkEn), true.B)
    io.sbClkEn := flop(Mux(manual, sbClkEn, fsmSbClkEn), true.B)
    io.clksReady := flop(Mux(manual, manualClksReady, fsmClksReady), false.B)
    io.clksReadyFreqSel := flop(
      Mux(manual, manualClksReadyFreqSel, fsmClksReadyFreqSel),
      0.U
    )
    io.clksUngated := flop(
      Mux(manual, manualClksUngated, fsmClksUngated),
      false.B
    )

    // Each PLL's loop state, through two flops per bit. The codes move while
    // the PLL runs, so a read can mix two consecutive values.
    def sync2(x: UInt): UInt = {
      val (stage0, stage1) =
        (RegInit(0.U(x.getWidth.W)), RegInit(0.U(x.getWidth.W)))
      stage0 := x
      stage1 := stage0
      stage1
    }
    val (pll8CodeFull, pll8CodeInt, pll12CodeFull, pll12CodeInt) = (
      sync2(io.pll8CodeFull),
      sync2(io.pll8CodeInt),
      sync2(io.pll12CodeFull),
      sync2(io.pll12CodeInt)
    )

    val regmap: Seq[(Int, Seq[RegField])] = {
      val scalars = Seq(
        toRegFieldRw(mainClkSel, "mainClkSel"),
        toRegFieldRw(pll8En, "pll8En"),
        toRegFieldRw(pll12En, "pll12En"),
        toRegFieldRw(x2En, "x2En"),
        toRegFieldRw(txClkDiv, "txClkDiv"),
        toRegFieldRw(txClkPhase, "txClkPhase"),
        toRegFieldRw(phyTestClkDiv, "phyTestClkDiv"),
        toRegFieldRw(phyTestClkBypassEn, "phyTestClkBypassEn"),
        toRegFieldRw(clkPhaseSel, "clkPhaseSel"),
        toRegFieldRw(clkEn, "clkEn"),
        toRegFieldRw(rxClkEn, "rxClkEn"),
        toRegFieldRw(freqSelAutoEn, "freqSelAutoEn"),
        toRegFieldR(freqSelSync, "freqSelObserved"),
        toRegFieldRw(sbClkDiv, "sbClkDiv"),
        toRegFieldRw(sbClkBypassEn, "sbClkBypassEn"),
        toRegFieldRw(rxClkFromTxQ, "rxClkFromTxQ"),
        toRegFieldRw(applyReq, "clkCfgApply"),
        toRegFieldR(busyObserved, "clkCfgBusy"),
        toRegFieldRw(ungateSrc, "clkCfgUngateSrc"),
        toRegFieldRw(ungateDelay, "clkCfgUngateDelay"),
        toRegFieldRw(ungateReq, "clkCfgUngateReq"),
        toRegFieldR(pllLockSync, "pllLockObserved"),
        toRegFieldRw(ucieRstReq, "ucieRst"),
        // Later additions, after the rest so that no earlier address moves.
        toRegFieldRw(phyTestClkSrcSel, "phyTestClkSrcSel"),
        toRegFieldRw(sbClkSrcSel, "sbClkSrcSel"),
        toRegFieldRw(txDividerRst, "txDividerRst"),
        toRegFieldRw(rxDividerRst, "rxDividerRst"),
        toRegFieldRw(phyTestClkEn, "phyTestClkEn"),
        toRegFieldRw(sbClkEn, "sbClkEn"),
        toRegFieldRw(gatePhyTestOnApply, "clkCfgGatePhyTest"),
        toRegFieldRw(gateSbOnApply, "clkCfgGateSb"),
        toRegFieldRw(manualReq, "clkManualEn"),
        toRegFieldRw(manualClksReady, "manualClksReady"),
        toRegFieldRw(manualClksReadyFreqSel, "manualClksReadyFreqSel"),
        toRegFieldRw(manualClksUngated, "manualClksUngated")
      ) ++ UcieClkRegs.meteredClocks.zip(clkMeters).map { case (name, rate) =>
        toRegFieldR(rate, s"clkMeter$name")
      } ++ Seq(
        toRegFieldRw(pllLockLost, "pllLockLost"),
        toRegFieldRw(clkGateEdgeSel, "clkGateEdgeSel"),
        toRegFieldRw(phaseAutoApply, "clkPhaseAutoApply")
      ) ++ Seq((pll8Cfg, "pll8"), (pll12Cfg, "pll12")).flatMap {
        case (cfg, pll) =>
          Seq(
            toRegFieldRw(cfg.autoEn, s"${pll}AutoEn"),
            toRegFieldRw(cfg.kp, s"${pll}Kp"),
            toRegFieldRw(cfg.ki, s"${pll}Ki"),
            toRegFieldRw(cfg.codeInit, s"${pll}CodeInit"),
            toRegFieldRw(cfg.codeByp, s"${pll}CodeByp"),
            toRegFieldRw(cfg.dbias, s"${pll}Dbias")
          )
      } ++ Seq(
        toRegFieldRw(pll8Dcoarse, "pll8Dcoarse"),
        toRegFieldR(pll8CodeFull, "pll8CodeFull"),
        toRegFieldR(pll8CodeInt, "pll8CodeInt"),
        toRegFieldR(pll12CodeFull, "pll12CodeFull"),
        toRegFieldR(pll12CodeInt, "pll12CodeInt"),
        toRegFieldRw(gateDwell, "clkCfgGateDwell"),
        // The REPAIRCLK clock-detect switch: bit 0 the controller's request,
        // bit 1 the RX gate shut for it, bit 2 the mux on the TX clock for it,
        // bit 3 the acknowledge, bit 4 the RX dividers held for it, bit 5 the
        // TX gate shut for it, bit 6 the tile on REPAIRCLK's phase.
        toRegFieldR(
          Cat(
            repairPhaseOn,
            repairTxGating,
            repairDivRst,
            repairAck,
            repairApplied,
            repairGating,
            repairReqSync
          ),
          "rxClkDetectStatus"
        ),
        toRegFieldRw(clkPhaseFromTable, "clkPhaseFromTable"),
        toRegFieldRw(repairClkPhase, "repairClkPhase")
      )
      // The table is at a fixed slot so adding a scalar does not move every
      // entry. But one scalar too many then silently overlaps `rateCfg_0`.
      // This has happened before, so fail elaboration instead of producing a
      // map with two registers at one address.
      require(
        scalars.length <= UcieClkRegs.rateCfgBase,
        s"UcieClkRegs has ${scalars.length} scalar registers but the rate " +
          s"table starts at slot ${UcieClkRegs.rateCfgBase}; raise " +
          "`rateCfgBase` (and regenerate collateral) or drop a scalar."
      )
      scalars.zipWithIndex.map { case (f, i) => (i * 8) -> Seq(f) } ++
        (0 until UcieClkRegs.rateCfgs).map { r =>
          ((UcieClkRegs.rateCfgBase + r) * 8) -> Seq(
            toRegFieldRw(rateCfg(r), s"rateCfg_$r")
          )
        }
    }

    node.regmap(regmap: _*)
  }
}

/** Phases of a clock configuration apply: shut the gate, switch under it, wait
  * out the new source's wake-up, release the main clock dividers' reset, then
  * let the clocks back out.
  */
object ClkApplyPhase extends ChiselEnum {
  val idle, gateIn, ungateWait, rstOut, gateOut = Value
}

/** What ends the clock gate at the end of an apply.
  *
  * The gate must stay shut through a newly enabled PLL's wake-up. That is far
  * longer than the few cycles the gate needs, and it depends on the part, so
  * the release is a choice, not a constant.
  */
object ClkUngateSrc extends ChiselEnum {

  /** Lock from whichever PLL `mainClkSel` names. The analog bypass pin has no
    * lock to report and counts as ready the moment it is selected.
    */
  val pllLock = Value(0.U(2.W))

  /** Nothing automatic: the gate stays shut until software writes
    * `clkCfgUngateReq`. For a bringup that wants to look at the clock before
    * the lanes see it.
    */
  val mmio = Value(1.U(2.W))

  /** `clkCfgUngateDelay` cycles of the chip clock, counted from the switch. For
    * a part whose lock is not trustworthy, or not wired.
    */
  val delay = Value(2.U(2.W))
}

/** The forwarded clock's phase for MBINIT.REPAIRCLK's clock check, and whether
  * to use it: the TX quadrature coarse phase, the global delay line as a tap
  * count, and the TX gate's edge select, as a rate table entry holds them.
  * Packed most significant first.
  */
class RepairClkPhaseIO extends Bundle {
  val en = Bool()
  val txClkPhase = UInt(ClockingTile.txClkPhaseWidth.W)
  val delayTaps = UInt(UcieClkRegs.delayTapsWidth.W)
  val clkGateEdgeSel = Bool()
}

/** One rate's analog clocking configuration.
  *
  * Holds everything that sets the lane rate, and the forwarded clock's phase at
  * that rate: the TX quadrature clock's coarse phase, the global delay line as
  * a tap count, and the TX gate's edge select. Training finds the phase per
  * rate (the bring-up guide's table), and a rate change that left the old
  * rate's phase in place would leave the clock off centre. The PHY test and TX
  * sideband clocks have registers of their own, since their rate does not
  * follow the lanes. The PLL enables cover the whole part, so an entry that
  * turns off a PLL one of those clocks divides stops that clock.
  *
  * The phase fields are declared first, so the rate fields keep the low bit
  * positions software had (`Codegen.rateCfg*Lsb`).
  */
class ClkRateCfgIO extends Bundle {
  val txClkPhase = UInt(ClockingTile.txClkPhaseWidth.W)
  val delayTaps = UInt(UcieClkRegs.delayTapsWidth.W)
  val clkGateEdgeSel = Bool()
  val mainClkSel = UInt(ClockingTile.mainClkSelWidth.W)
  val txClkDiv = UInt(ClockingTile.txClkDivWidth.W)
  val pll8En = Bool()
  val pll12En = Bool()
  val x2En = Bool()
}

object UcieClkRegs {

  /** The clocks the clock meters count, in register order. */
  val meteredClocks = Seq("PhyTest", "Sb", "TxDiv", "RxDiv")

  /** Chip clock cycles each meter counts over. At a 500 MHz chip clock that is
    * 2.048 us, so a count of N is N / 2.048 MHz.
    */
  val meterWindowCycles = 1024

  /** Width of each meter's count: a clock up to 64x the chip clock. */
  val meterWidth = 16

  /** Rates the translation table holds, one per `SpeedMode` code. */
  val rateCfgs = 8

  /** Width of a table entry's global delay, a tap count from 0 to 64. */
  val delayTapsWidth = 7

  /** `repairClkPhase` out of reset: off, and the direct phase registers' own
    * reset values (coarse phase 0, every tap, edge select 0).
    */
  def repairClkPhaseReset: RepairClkPhaseIO =
    (new RepairClkPhaseIO).Lit(
      _.en -> false.B,
      _.txClkPhase -> 0.U,
      _.delayTaps -> ClockingTile.phaseSelWidth.U,
      _.clkGateEdgeSel -> false.B
    )

  /** The global delay line's thermometer code for `taps` taps on. */
  def thermometer(taps: UInt): UInt = {
    val all = ((BigInt(1) << ClockingTile.phaseSelWidth) - 1).U
    Mux(
      taps >= ClockingTile.phaseSelWidth.U,
      all,
      ((1.U((ClockingTile.phaseSelWidth + 1).W) << taps) - 1.U)(
        ClockingTile.phaseSelWidth - 1,
        0
      )
    )
  }

  /** Reset value of `clkCfgGateDwell`: cycles the gate is held before the
    * configuration moves, and again after ungating. Covers each gate taking a
    * new enable on the slowest clock it can be on. The PHY test and TX sideband
    * gates take theirs through three flops on the falling edge of the gated
    * clock, so they need up to four of its periods: 7.5 ns at /15 of PLL8. 32
    * cycles of a 500 MHz chip clock (64 ns) covers a gated clock down to about
    * 60 MHz. The TX gate needs up to nine TX clock periods, so a TX clock of
    * 140 MHz or more. Raise it for a slower clock or a faster chip clock.
    * Unrelated to PLL wake-up.
    */
  val defaultGateDwell = 32

  /** Cycles between releasing the main clock dividers' reset and the TX gate
    * opening on them. The cell has no reset, so nothing needs them now.
    */
  val clkGenRstDwell = 4

  /** Cycles `freqSel` must hold still, after its synchronizer, before a change
    * starts an apply. Covers bits of one change arriving a cycle apart.
    */
  val freqSelSettleCycles = 3

  /** Width of `clkCfgUngateDelay`, in cycles of the chip clock. */
  val ungateDelayWidth = 16

  /** Reset value of the global delay line: every tap on, the longest code.
    * Training moves it from there.
    */
  val maxPhaseSel = (BigInt(1) << ClockingTile.phaseSelWidth) - 1

  /** Default count for `ClkUngateSrc.delay`. Sized to clear a PLL wake-up with
    * margin at any plausible chip clock.
    */
  val defaultUngateDelay = 1024

  /** Which 8-byte slot the table starts at, clear of the scalar registers.
    * Fixed, not counted, so adding a scalar does not move every table entry.
    */
  val rateCfgBase = 64

  /** Where this block sits above `UcieTLParams.address`, clear of the PhyTest
    * and controller register blocks below it.
    */
  val offset = 0x10000
}

/** PhyTest's registers, and the lane controls and modes around it, on the
  * PhyTest clock.
  */
class UcieTLRegs(
    params: UcieTLParams,
    beatBytes: Int
)(implicit
    p: Parameters
) extends ClockSinkDomain(ClockSinkParameters()) {
  def toRegFieldRw[T <: Data](r: T, name: String): RegField = {
    RegField(
      r.getWidth,
      r.asUInt,
      RegWriteFn((valid, data) => {
        when(valid) {
          r := data.asTypeOf(r)
        }
        true.B
      }),
      Some(RegFieldDesc(name, ""))
    )
  }
  def toRegFieldR[T <: Data](r: T, name: String): RegField = {
    RegField.r(r.getWidth, r.asUInt, RegFieldDesc(name, ""))
  }
  val device = new SimpleDevice("ucie_control", Seq("ucbbar,ucie"))
  val node = TLRegisterNode(
    AddressSet.misaligned(params.address, UcieTLRegs.regionSize),
    device,
    "reg/control",
    beatBytes = beatBytes
  )

  override lazy val module = new UcieTLRegsImpl
  class UcieTLRegsImpl extends Impl {
    val io = IO(
      new UcieTLRegsIO(
        params.bufferDepthPerLane,
        params.numLanes,
        params.bitCounterWidth
      )
    )

    val regmap = withClockAndReset(clock, reset) {
      // MMIO registers.
      val testTarget = RegInit(TestTarget.mainband)
      val txTestMode = RegInit(TxTestMode.manual)
      val txDataMode = RegInit(DataMode.finite)
      // A different seed per lane out of reset, so that a run started
      // without writing any still has every lane on its own stream.
      val txLfsrSeed = RegInit(
        VecInit(
          (0 until PhyTest.numTestLanes(params.numLanes)).map(lane =>
            PhyTest.defaultLfsrSeed(lane).U(io.test.txLfsrSeed(0).getWidth.W)
          )
        )
      )
      val txDatapathRst = Wire(DecoupledIO(UInt(1.W)))
      val txFsmRst = Wire(DecoupledIO(UInt(1.W)))
      val txExecute = Wire(DecoupledIO(UInt(1.W)))
      val txWriteChunk = Wire(DecoupledIO(UInt(1.W)))
      val txManualRepeatPeriod =
        RegInit(0.U(io.test.txManualRepeatPeriod.getWidth.W))
      val txPacketsToSend =
        RegInit(0.U(io.test.txPacketsToSend.getWidth.W))
      // A running forwarded clock out of reset, so that `TxClkGater` and
      // `txClkDirect` clock the link before anything is written.
      val txClkP = RegInit(Codegen.defaultClkP.U(32.W))
      val txClkN = RegInit(Codegen.defaultClkN.U(32.W))
      val txValid = RegInit(0.U(32.W))
      val txDataLaneGroup =
        RegInit(0.U(io.test.txDataLaneGroup.getWidth.W))
      val txDataOffset = RegInit(0.U(io.test.txDataOffset.getWidth.W))
      val txDataChunkIn0 = RegInit(0.U(64.W))
      val txDataChunkIn1 = RegInit(0.U(64.W))
      val rxDataMode = RegInit(DataMode.infinite)
      val rxLfsrSeed = RegInit(
        VecInit(
          (0 until PhyTest.numTestLanes(params.numLanes)).map(lane =>
            PhyTest.defaultLfsrSeed(lane).U(io.test.rxLfsrSeed(0).getWidth.W)
          )
        )
      )
      val rxValid = RegInit(0.U(32.W))
      val rxDatapathRst = Wire(DecoupledIO(UInt(1.W)))
      val rxFsmRst = Wire(DecoupledIO(UInt(1.W)))
      val rxPacketsToReceive =
        RegInit(0.U(io.test.rxPacketsToReceive.getWidth.W))
      val rxPauseCounters = RegInit(0.U(1.W))
      val rxDataLane = RegInit(0.U(io.test.rxDataLane.getWidth.W))
      val rxDataOffset = RegInit(0.U(io.test.rxDataOffset.getWidth.W))

      // Physical lane carrying the valid signal in each direction. Reset to the
      // dedicated valid lane; see `PhyRegsIO` for the other select codes.
      val txValidLaneSel = RegInit(
        Phy
          .defaultValidLaneSel(params.numLanes)
          .U(Phy.validLaneSelWidth(params.numLanes).W)
      )
      val rxValidLaneSel = RegInit(
        Phy
          .defaultValidLaneSel(params.numLanes)
          .U(Phy.validLaneSelWidth(params.numLanes).W)
      )
      val txctl = RegInit(VecInit(Seq.fill(params.numLanes + 5)({
        val w = Wire(new TxLaneDigitalCtlIO)
        // Every driver segment off out of reset, so a lane stays quiet until
        // software brings it up.
        w.tile := TxLaneCtlIO.off
        // The lane already sends its word bit 0 first, so the identity puts it
        // on the wire in plain bit order. Software can program any other
        // mapping.
        for (i <- 0 until 32) {
          w.shuffler(i) := i.U(5.W)
        }
        w.sample_negedge := false.B
        // Driven by the DCC controller; see `dcc` below.
        w.dcc := DccPinsIO.idle
        w
      })))
      val rxctl = RegInit(VecInit(Seq.fill(params.numLanes + 5)({
        val w = Wire(new RxLaneDigitalCtlIO)
        // Unterminated, the front end's DAC at mid-scale, no added clock
        // delay; software trims from here.
        w.tile.Dctrl := 0.U
        w.tile.RES_ON := 0.U
        w.tile.VREF := RxDataLane.VrefMid.U
        // The lane already hands over its word in arrival order, so the
        // identity reads it in wire order. Software can program any other
        // mapping.
        for (i <- 0 until 32) {
          w.shuffler(i) := i.U(5.W)
        }
        w.sample_negedge := false.B
        // Driven by the DCC controller; see `dcc` below.
        w.dcc := DccPinsIO.idle
        w
      })))
      // DEBUG CIRCUITRY
      // Everything below drives the tester's debug hardware rather than the
      // link: the observation bumps and the TX data debug lane.
      //
      // Pad drivers for the observation bumps, `mux0` then `mux1`.
      val debugDriverctl = RegInit(VecInit(Seq.fill(PhyTest.NumDebugDrivers)({
        val w = Wire(new PadDriverCtlIO)
        w.pu_ctl := 0.U
        w.pd_ctl := 0.U
        w.en := false.B
        w.en_b := true.B
        w
      })))
      // What each observation bump watches, `mux0` then `mux1`: independent
      // indices into `PhyTest.DebugMuxInputs`.
      val debugMuxSel = RegInit(
        VecInit(
          Seq.fill(PhyTest.NumDebugDrivers)(
            0.U(io.test.debugMuxSel.head.getWidth.W)
          )
        )
      )
      val debugTxctl = RegInit({
        val w = Wire(new TxLaneDigitalCtlIO)
        // Every driver segment off out of reset, so a lane stays quiet until
        // software brings it up.
        w.tile := TxLaneCtlIO.off
        // Plain bit order, as on the other TX lanes.
        for (i <- 0 until 32) {
          w.shuffler(i) := i.U(5.W)
        }
        w.sample_negedge := false.B
        w.dcc := DccPinsIO.idle
        w
      })

      // DUTY-CYCLE CORRECTORS
      // Every TX and RX tile has one, the P forwarded-clock RX tile included.
      // One `DccController` drives them all: open loop (each lane's
      // `txDcc`/`rxDcc` register straight to its pins), or calibrating the
      // lanes in the masks, once or continuously. `txDcc`, its results and
      // `dccCalTxMask` are indexed like `txctl`, with the TX debug lane last;
      // `rxDcc`, its results and `dccCalRxMask` like `rxctl` (the N clock
      // bump's entries do nothing: it has no tile).
      val numTxDcc = params.numLanes + 6
      val numRxctl = params.numLanes + 5
      val txDcc = RegInit(VecInit(Seq.fill(numTxDcc)(DccPinsIO.idle)))
      val rxDcc = RegInit(VecInit(Seq.fill(numRxctl)(DccPinsIO.idle)))
      val dccMode = RegInit(DccMode.OpenLoop.U(DccMode.Width.W))
      // Load band for every corrector: 0 16 GHz, 1 12 GHz, 2 8 GHz, matching
      // the main clock. Out of reset, PLL8.
      val dccBand = RegInit(2.U(Dcc.BandWidth.W))
      val dccCalParams = RegInit(DccCalParams.default)
      val dccCalTxMask = RegInit(((BigInt(1) << numTxDcc) - 1).U(numTxDcc.W))
      val dccCalRxMask = RegInit(((BigInt(1) << numRxctl) - 1).U(numRxctl.W))
      val dccCalStart = Wire(DecoupledIO(UInt(1.W)))
      dccCalStart.ready := true.B
      // The controller's lanes: every TX tile in `txDcc` order, then the RX
      // tiles in `rxctl` order. The PHY's RX lanes are clocked by the RX clock
      // (group 1); the TX tiles, and the loopback receiver, which samples with
      // a TX clock, by the TX clock (group 0).
      val rxDccLanes =
        (0 until Phy.numRxLanes(params.numLanes)) :+ (params.numLanes + 4)
      val dcc = Module(
        new DccController(
          Seq.fill(numTxDcc)(0) ++ rxDccLanes.map(l =>
            if (l == params.numLanes + 4) 0 else 1
          )
        )
      )
      dcc.io.mode := dccMode
      dcc.io.start := dccCalStart.valid
      dcc.io.laneMask := Cat(
        VecInit(rxDccLanes.map(dccCalRxMask(_))).asUInt,
        dccCalTxMask
      )
      dcc.io.params := dccCalParams
      dcc.io.band := dccBand
      dcc.io.openLoop := VecInit(txDcc ++ rxDccLanes.map(rxDcc(_)))
      dcc.io.cmpQ := VecInit(
        io.phy.txDccCmpQ ++
          Seq(io.test.loopbackTxDccCmpQ, io.test.txDebugDccCmpQ) ++
          io.phy.rxDccCmpQ :+ io.test.loopbackRxDccCmpQ
      )
      dcc.io.groupToggle := VecInit(io.phy.txDivToggle, io.phy.rxDivToggle)
      def txDccPins(l: Int): DccPinsIO = dcc.io.pins(l)
      def rxDccPins(l: Int): DccPinsIO =
        dcc.io.pins(numTxDcc + rxDccLanes.indexOf(l))
      // Each lane's result: code, RDAC, whether it has a calibration, and its
      // comparator's live decision, synchronized.
      def dccResult(i: Int): UInt = Cat(
        dcc.io.resultCode(i).asUInt,
        dcc.io.resultRdac(i),
        dcc.io.calibrated(i),
        dcc.io.cmpQSync(i)
      )

      val debugTxTestMode = RegInit(TxTestMode.manual)
      val debugTxDataMode = RegInit(DataMode.finite)
      val debugTxLfsrSeed = RegInit(1.U(64.W))
      val debugTxFsmRst = Wire(DecoupledIO(UInt(1.W)))
      val debugTxExecute = Wire(DecoupledIO(UInt(1.W)))
      debugTxFsmRst.ready := true.B
      debugTxExecute.ready := true.B
      val debugTxManualRepeatPeriod = RegInit(0.U(6.W))
      val debugTxPacketsToSend = RegInit(0.U(params.bitCounterWidth.W))
      val debugData = RegInit(VecInit(Seq.fill(16)(0.U(64.W))))

      // Sideband tester: stages one 64-bit packet each way over the
      // single-bit sideband. See `SidebandTestRegsIO`.
      val sbTxPacket = RegInit(0.U(io.test.sb.txPacket.getWidth.W))
      val sbTxSend = Wire(DecoupledIO(UInt(1.W)))
      val sbRxPop = Wire(DecoupledIO(UInt(1.W)))
      val sbRxRst = Wire(DecoupledIO(UInt(1.W)))
      sbTxSend.ready := true.B
      sbRxPop.ready := true.B
      sbRxRst.ready := true.B

      val controllerSel = RegInit(ControllerSel.phytest)
      val mainbandMode = RegInit(BandMode.manual)
      val sidebandMode = RegInit(BandMode.manual)
      io.controllerSel := controllerSel
      io.mainbandMode := mainbandMode
      io.sidebandMode := sidebandMode

      val creditFlowEnable = RegInit(true.B)
      io.creditFlowEnable := creditFlowEnable

      val lastSeenTLReq = RegInit(0.U)
      lastSeenTLReq := io.lastSeenTLReq

      // The flag is sticky and set in the digital clock domain, which is
      // asynchronous to the PhyTest clock of the registers. It goes through the
      // shared helper, so every crossing in the design is greppable.
      val sbTlRxOverflow = Sync3(io.sbTlRxOverflow)

      // Controls added on top of the original test modes. Each resets to the
      // value that leaves those modes unchanged. See `PhyTestRegsIO`.
      val rxStartMode = RegInit(RxStartMode.valid)
      val rxBurstMode = RegInit(false.B)
      val rxValidStartThreshold = RegInit(
        PhyTest.rxValidStartThresholdReset.U(
          log2Ceil(Phy.SerdesRatio + 1).W
        )
      )
      val rxSelfSync = RegInit(false.B)
      val rxAutoSeed = RegInit(false.B)
      val rxManualCheck = RegInit(false.B)
      val rxMonitor = RegInit(false.B)
      val rxCaptureMode = RegInit(CaptureMode.first)
      // Half the SRAM after the trigger, so it is centered in what is kept.
      val rxCapturePostTrigger = RegInit(
        (1 << (params.bufferDepthPerLane - 5 - 1))
          .U(io.test.rxCapturePostTrigger.getWidth.W)
      )
      val rxTriggerLaneMask = RegInit(
        ((BigInt(1) << PhyTest.numTestLanes(params.numLanes)) - 1)
          .U(io.test.rxTriggerLaneMask.getWidth.W)
      )
      val txBurstPackets = RegInit(0.U(io.test.txBurstPackets.getWidth.W))
      val txIdlePackets = RegInit(0.U(io.test.txIdlePackets.getWidth.W))
      val txClkGate = RegInit(false.B)
      // No preamble, as UCIe sends, and a packet of postamble: twice what
      // UCIe asks for, but a whole packet keeps the RX word boundary in place.
      // See `PhyTestRegsIO.txClkGate`.
      val txClkPreamble = RegInit(0.U(io.test.txClkPreamble.getWidth.W))
      val txClkPostamble = RegInit(
        (32 / PhyTest.ClkPostambleUi).U(io.test.txClkPostamble.getWidth.W)
      )
      val txClkParkAlternate = RegInit(true.B)
      val txTrackClk = RegInit(false.B)
      // A clock, as the forwarded-clock lanes carry it.
      val txTrackWord = RegInit(BigInt("55555555", 16).U(32.W))
      val rxCaptureStart = RegInit(0.U(io.test.rxCaptureStart.getWidth.W))
      val txInjectError = Wire(DecoupledIO(UInt(1.W)))
      txInjectError.ready := true.B
      val txInjectLane = RegInit(0.U(io.test.txInjectLane.getWidth.W))
      val trackCntRst = Wire(DecoupledIO(UInt(1.W)))
      trackCntRst.ready := true.B
      val trackCntHold = RegInit(false.B)
      val txClkDirect = RegInit(false.B)
      io.txClkDirect := txClkDirect
      val txClkPFromSram = RegInit(false.B)
      // 2-FF syncs, like `sbTlRxOverflow`: each flag is sticky and set on a
      // packet clock.
      val txTestFifoUnderflow =
        RegNext(RegNext(io.txTestFifoUnderflow, false.B), false.B)
      val rxTestFifoOverflow =
        RegNext(RegNext(io.rxTestFifoOverflow, false.B), false.B)
      val controllerRxFifoOverflow =
        RegNext(RegNext(io.controllerRxFifoOverflow, false.B), false.B)
      val tlRxFifoOverflow =
        RegNext(RegNext(io.tlRxFifoOverflow, false.B), false.B)
      val txLaneFixed = RegInit(0.U(io.test.txLaneFixed.getWidth.W))
      val txLaneInvert = RegInit(0.U(io.test.txLaneInvert.getWidth.W))
      val txFixedWord = RegInit(0.U(io.test.txFixedWord.getWidth.W))
      val rxLaneFixed = RegInit(0.U(io.test.rxLaneFixed.getWidth.W))
      val rxLaneInvert = RegInit(0.U(io.test.rxLaneInvert.getWidth.W))
      val rxFixedWord = RegInit(0.U(io.test.rxFixedWord.getWidth.W))
      val rxErrPosLane = RegInit(0.U(io.test.rxErrPosLane.getWidth.W))
      val rxErrClassLane = RegInit(0.U(io.test.rxErrClassLane.getWidth.W))
      // Caps the words PhyTest keeps in its TX queue, for low latency from its
      // TX to the wire. Zero lets the queue fill, which costs its whole depth.
      // A cap smaller than the queue's synchronizer lag runs it empty, which
      // `txTestFifoUnderflow` reports. The closer the PHY test clock is to the
      // packet clock, the larger the cap must be. At 16 GT/s, 8 works with an
      // 800 MHz PHY test clock and 10 with 500 MHz, the slowest that keeps up.
      // See `UcieTLRegs.txQueueLimitReset`.
      val txQueueLimit =
        RegInit(UcieTLRegs.txQueueLimitReset.U(UcieTLRegs.txQueueLimitWidth.W))
      io.txQueueLimit := txQueueLimit
      // See `PhyRegsIO.txUiDelay` and `rxUiDelay`.
      val txUiDelay = RegInit(
        VecInit(
          Seq.fill(Phy.numTxLanes(params.numLanes))(
            0.U(Phy.uiDelayWidth.W)
          )
        )
      )
      val rxUiDelay = RegInit(
        VecInit(
          Seq.fill(Phy.numRxDataLanes(params.numLanes))(
            0.U(Phy.uiDelayWidth.W)
          )
        )
      )

      txDatapathRst.ready := true.B
      txFsmRst.ready := true.B
      txExecute.ready := true.B
      txWriteChunk.ready := true.B
      rxDatapathRst.ready := true.B
      rxFsmRst.ready := true.B

      // Stretches a one-cycle register write to `UcieTLRegs.rstStrobeCycles`
      // cycles, for the datapath resets. The FSM resets stay one cycle: they
      // clear logic on this clock, and a longer one would swallow a
      // `txExecute` or `txInjectError` written just after.
      def stretched(pulse: Bool): Bool = {
        val remaining =
          RegInit(0.U(log2Ceil(UcieTLRegs.rstStrobeCycles).W))
        when(pulse) {
          remaining := (UcieTLRegs.rstStrobeCycles - 1).U
        }.elsewhen(remaining =/= 0.U) {
          remaining := remaining - 1.U
        }
        pulse || remaining =/= 0.U
      }

      def applyShift[T <: Data](data: T, cycles: Int = 0): T = {
        if (cycles > 0) {
          ShiftRegister(data, cycles, true.B)
        } else {
          data
        }
      }

      io.test.txDataChunkIn.bits := applyShift(
        Cat(txDataChunkIn1, txDataChunkIn0)
      )
      io.test.txDataChunkIn.valid := applyShift(
        txWriteChunk.valid
      )
      io.test.txDataLaneGroup := applyShift(txDataLaneGroup)
      io.test.txDataOffset := applyShift(txDataOffset)

      io.test.testTarget := applyShift(testTarget)
      io.test.mainbandMode := applyShift(mainbandMode)
      io.test.sidebandMode := applyShift(sidebandMode)
      io.test.txTestMode := applyShift(txTestMode)
      io.test.txDataMode := applyShift(txDataMode)
      io.test.txLfsrSeed := applyShift(txLfsrSeed)
      // Registered: each drives an async reset synchronizer's input, where a
      // glitch from the write decode or counter compare would reset the
      // datapath mid-run.
      io.test.txDatapathRst :=
        applyShift(RegNext(stretched(txDatapathRst.valid), false.B))
      io.test.txFsmRst := applyShift(txFsmRst.valid)
      io.test.txExecute := applyShift(txExecute.valid)
      io.test.txManualRepeatPeriod := applyShift(txManualRepeatPeriod)
      io.test.txPacketsToSend := applyShift(txPacketsToSend)
      io.test.txClkP := applyShift(txClkP)
      io.test.txClkN := applyShift(txClkN)
      io.test.txValid := applyShift(txValid)
      io.test.rxDataMode := applyShift(rxDataMode)
      io.test.rxLfsrSeed := applyShift(rxLfsrSeed)
      io.test.rxValid := applyShift(rxValid)
      io.test.rxDatapathRst :=
        applyShift(RegNext(stretched(rxDatapathRst.valid), false.B))
      io.test.rxFsmRst := applyShift(rxFsmRst.valid)
      io.test.rxPacketsToReceive := applyShift(rxPacketsToReceive)
      io.test.rxPauseCounters := applyShift(rxPauseCounters)
      io.test.rxDataLane := applyShift(rxDataLane)
      io.test.rxDataOffset := applyShift(rxDataOffset)
      io.test.sb.txPacket := applyShift(sbTxPacket)
      io.test.sb.txSend := applyShift(sbTxSend.valid)
      io.test.sb.rxPop := applyShift(sbRxPop.valid)
      io.test.sb.rxRst := applyShift(sbRxRst.valid)
      // Moving valid onto another lane is a test function, not a UCIe spec
      // feature, so these go to PhyTest, not the PHY.
      io.test.txValidLaneSel := applyShift(txValidLaneSel)
      io.test.rxValidLaneSel := applyShift(rxValidLaneSel)
      // Each lane's control, with its corrector's pins from the controller.
      def withTxDcc(c: TxLaneDigitalCtlIO, l: Int): TxLaneDigitalCtlIO = {
        val w = WireDefault(c)
        w.dcc := txDccPins(l)
        w
      }
      def withRxDcc(c: RxLaneDigitalCtlIO, l: Int): RxLaneDigitalCtlIO = {
        val w = WireDefault(c)
        w.dcc := (if (rxDccLanes.contains(l)) rxDccPins(l) else DccPinsIO.idle)
        w
      }
      io.phy.txctl := applyShift(
        VecInit((0 until params.numLanes + 4).map(l => withTxDcc(txctl(l), l)))
      )
      io.phy.rxctl := applyShift(
        VecInit((0 until params.numLanes + 4).map(l => withRxDcc(rxctl(l), l)))
      )
      io.phy.txUiDelay := applyShift(txUiDelay)
      io.phy.rxUiDelay := applyShift(rxUiDelay)
      io.test.rxUiDelay := applyShift(rxUiDelay)
      // The last lane control slot belongs to the tester's loopback pair, which
      // lives in PhyTest rather than in the PHY.
      io.test.loopbackTxctl := applyShift(
        withTxDcc(txctl(params.numLanes + 4), params.numLanes + 4)
      )
      io.test.loopbackRxctl := applyShift(
        withRxDcc(rxctl(params.numLanes + 4), params.numLanes + 4)
      )

      // Debug circuitry: the observation bump drivers and the TX data debug
      // lane, all owned by PhyTest.
      io.test.driverctl := applyShift(debugDriverctl)
      io.test.debugMuxSel := applyShift(debugMuxSel)
      io.test.txctl := applyShift(withTxDcc(debugTxctl, params.numLanes + 5))
      io.test.txDebugTestMode := applyShift(debugTxTestMode)
      io.test.txDebugDataMode := applyShift(debugTxDataMode)
      io.test.txDebugLfsrSeed := applyShift(debugTxLfsrSeed)
      io.test.txDebugFsmRst := applyShift(debugTxFsmRst.valid)
      io.test.txDebugExecute := applyShift(debugTxExecute.valid)
      io.test.txDebugManualRepeatPeriod := applyShift(
        debugTxManualRepeatPeriod
      )
      io.test.txDebugPacketsToSend := applyShift(debugTxPacketsToSend)
      io.test.txDebugData := applyShift(debugData)

      io.test.rxStartMode := applyShift(rxStartMode)
      io.test.rxBurstMode := applyShift(rxBurstMode)
      io.test.rxValidStartThreshold := applyShift(rxValidStartThreshold)
      io.test.rxSelfSync := applyShift(rxSelfSync)
      io.test.rxAutoSeed := applyShift(rxAutoSeed)
      io.test.rxManualCheck := applyShift(rxManualCheck)
      io.test.rxMonitor := applyShift(rxMonitor)
      io.test.rxCaptureMode := applyShift(rxCaptureMode)
      io.test.rxCapturePostTrigger := applyShift(rxCapturePostTrigger)
      io.test.rxTriggerLaneMask := applyShift(rxTriggerLaneMask)
      io.test.txBurstPackets := applyShift(txBurstPackets)
      io.test.txIdlePackets := applyShift(txIdlePackets)
      io.test.txClkGate := applyShift(txClkGate)
      io.test.txClkPreamble := applyShift(txClkPreamble)
      io.test.txClkPostamble := applyShift(txClkPostamble)
      io.test.txClkParkAlternate := applyShift(txClkParkAlternate)
      io.test.txTrackClk := applyShift(txTrackClk)
      io.test.txClkPFromSram := applyShift(txClkPFromSram)
      io.test.txTrackWord := applyShift(txTrackWord)
      io.test.rxCaptureStart := applyShift(rxCaptureStart)
      io.test.txInjectError := applyShift(txInjectError.valid)
      io.test.txInjectLane := applyShift(txInjectLane)
      io.test.trackCntRst := applyShift(trackCntRst.valid)
      io.test.trackCntHold := applyShift(trackCntHold)
      io.test.txLaneFixed := applyShift(txLaneFixed)
      io.test.txLaneInvert := applyShift(txLaneInvert)
      io.test.txFixedWord := applyShift(txFixedWord)
      io.test.rxLaneFixed := applyShift(rxLaneFixed)
      io.test.rxLaneInvert := applyShift(rxLaneInvert)
      io.test.rxFixedWord := applyShift(rxFixedWord)
      io.test.rxErrPosLane := applyShift(rxErrPosLane)
      io.test.rxErrClassLane := applyShift(rxErrClassLane)
      // A link without the TX data debug lane keeps that lane's register slots
      // and names, so every link has one register layout, but backs them with
      // nothing: each reads 0 and drops writes.
      def txDebugField(f: RegField): RegField =
        if (params.hasTxDebugLane) f
        else RegField.r(f.width, 0.U(f.width.W), f.desc.orNull)
      if (!params.hasTxDebugLane) {
        Seq(debugTxFsmRst, debugTxExecute).foreach { strobe =>
          strobe.valid := false.B
          strobe.bits := 0.U
        }
      }

      // String name should always be camel case with an underscore to separate indices.
      // Adjacent indices should be contiguous in memory. Increasing index should correspond to increasing memory address.
      val mmioRegs = Seq(
        toRegFieldRw(testTarget, "testTarget"),
        toRegFieldRw(txTestMode, "txTestMode"),
        toRegFieldRw(txDataMode, "txDataMode")
      ) ++ (0 until PhyTest.numTestLanes(params.numLanes)).map((i: Int) => {
        toRegFieldRw(txLfsrSeed(i), s"txLfsrSeed_$i")
      }) ++ Seq(
        RegField.w(1, txDatapathRst, RegFieldDesc("txDatapathRst", "")),
        RegField.w(1, txFsmRst, RegFieldDesc("txFsmRst", "")),
        RegField.w(1, txExecute, RegFieldDesc("txExecute", "")),
        RegField.w(1, txWriteChunk, RegFieldDesc("txWriteChunk", "")),
        toRegFieldR(
          applyShift(io.test.txPacketsSent),
          "txPacketsSent"
        ),
        toRegFieldRw(txManualRepeatPeriod, "txManualRepeatPeriod"),
        toRegFieldRw(txPacketsToSend, "txPacketsToSend"),
        toRegFieldRw(txClkP, "txClkP"),
        toRegFieldRw(txClkN, "txClkN"),
        toRegFieldRw(txDataLaneGroup, "txDataLaneGroup"),
        toRegFieldRw(txDataOffset, "txDataOffset"),
        toRegFieldRw(txDataChunkIn0, "txDataChunkIn0"),
        toRegFieldRw(txDataChunkIn1, "txDataChunkIn1"),
        toRegFieldR(
          applyShift(io.test.txDataChunkOut(63, 0)),
          "txDataChunkOut0"
        ),
        toRegFieldR(
          applyShift(io.test.txDataChunkOut(127, 64)),
          "txDataChunkOut1"
        )
      ) ++ Seq(
        toRegFieldR(
          applyShift(io.test.txTestState),
          "txTestState"
        ),
        toRegFieldRw(rxDataMode, s"rxDataMode")
      ) ++ (0 until PhyTest.numTestLanes(params.numLanes)).map((i: Int) => {
        toRegFieldRw(rxLfsrSeed(i), s"rxLfsrSeed_$i")
      }) ++ (0 until PhyTest.numTestLanes(params.numLanes)).map((i: Int) => {
        toRegFieldR(
          applyShift(io.test.rxBitErrors(i)),
          s"rxBitErrors_$i"
        )
      }) ++ (0 until PhyTest.numTestLanes(params.numLanes)).map((i: Int) => {
        toRegFieldR(
          applyShift(io.test.rxBitErrorsEarly(i)),
          s"rxBitErrorsEarly_$i"
        )
      }) ++ (0 until PhyTest.numTestLanes(params.numLanes)).map((i: Int) => {
        toRegFieldR(
          applyShift(io.test.rxBitErrorsLate(i)),
          s"rxBitErrorsLate_$i"
        )
      }) ++ Seq(
        RegField.w(1, rxDatapathRst, RegFieldDesc("rxDatapathRst", "")),
        RegField.w(1, rxFsmRst, RegFieldDesc("rxFsmRst", "")),
        toRegFieldRw(rxPacketsToReceive, "rxPacketsToReceive"),
        toRegFieldRw(rxPauseCounters, "rxPauseCounters"),
        toRegFieldR(
          applyShift(io.test.rxPacketsReceived),
          "rxPacketsReceived"
        ),
        toRegFieldR(
          applyShift(io.test.rxSignature),
          "rxSignature"
        ),
        toRegFieldR(
          applyShift(io.test.rxIdleWordsObserved),
          "rxIdleWordsObserved"
        ),
        toRegFieldRw(rxDataLane, "rxDataLane"),
        toRegFieldRw(rxDataOffset, "rxDataOffset"),
        toRegFieldR(
          applyShift(io.test.rxDataChunk),
          "rxDataChunk"
        )
      ) ++ (0 until params.numLanes + 5).flatMap((i: Int) => {
        Seq(
          toRegFieldRw(txctl(i).tile, s"txctl_${i}_tile")
        ) ++ (0 until 32).map((j: Int) =>
          toRegFieldRw(txctl(i).shuffler(j), s"txctl_${i}_shuffler_$j")
        ) ++ Seq(
          toRegFieldRw(txctl(i).sample_negedge, s"txctl_${i}_sampleNegedge")
        )
      }) ++ (0 until params.numLanes + 5).flatMap((i: Int) => {
        Seq(
          toRegFieldRw(rxctl(i).tile.RES_ON, s"rxctl_${i}_resOn"),
          toRegFieldRw(rxctl(i).tile.VREF, s"rxctl_${i}_vref")
        ) ++ (0 until 32).map((j: Int) =>
          toRegFieldRw(rxctl(i).shuffler(j), s"rxctl_${i}_shuffler_$j")
        ) ++ Seq(
          toRegFieldRw(rxctl(i).sample_negedge, s"rxctl_${i}_sampleNegedge"),
          // Where `rxDelay` was, a field nothing read, so no RX address
          // moves.
          toRegFieldRw(rxctl(i).tile.Dctrl, s"rxctl_${i}_dctrl")
        )
      }) ++ Seq(
        toRegFieldRw(debugTxTestMode, "debugTxTestMode"),
        toRegFieldRw(debugTxDataMode, "debugTxDataMode"),
        toRegFieldRw(debugTxLfsrSeed, s"debugTxLfsrSeed"),
        RegField.w(1, debugTxFsmRst, RegFieldDesc("debugTxFsmRst", "")),
        RegField.w(1, debugTxExecute, RegFieldDesc("debugTxExecute", "")),
        toRegFieldRw(debugTxManualRepeatPeriod, "debugTxManualRepeatPeriod"),
        toRegFieldRw(debugTxPacketsToSend, "debugTxPacketsToSend")
      ).map(txDebugField) ++ (0 until 16).map((i: Int) => {
        txDebugField(toRegFieldRw(debugData(i), s"debugData_${i}"))
      }) ++ (0 until debugDriverctl.length).map((i: Int) => {
        toRegFieldRw(debugDriverctl(i), s"debugDriverctl_${i}")
      }) ++ (Seq(
        toRegFieldRw(debugTxctl.tile, s"debugTxctlTile")
      ) ++ (0 until 32).map((j: Int) =>
        toRegFieldRw(debugTxctl.shuffler(j), s"debugTxctlShuffler_$j")
      ) ++ Seq(
        toRegFieldR(
          applyShift(io.test.txDebugState),
          "debugTxTestState"
        ),
        toRegFieldR(
          applyShift(io.test.txDebugPacketsEnqueued),
          "debugTxPacketsSent"
        )
      )).map(txDebugField) ++ (0 until debugMuxSel.length).map((i: Int) =>
        toRegFieldRw(debugMuxSel(i), s"debugMuxSel_${i}")
      ) ++ Seq(
        toRegFieldRw(txValid, "txValid"),
        toRegFieldRw(rxValid, "rxValid"),
        toRegFieldRw(controllerSel, "controllerSel"),
        toRegFieldRw(mainbandMode, "mainbandMode"),
        toRegFieldRw(sidebandMode, "sidebandMode"),
        toRegFieldRw(creditFlowEnable, "creditFlowEnable"),
        toRegFieldRw(txValidLaneSel, "txValidLaneSel"),
        toRegFieldRw(rxValidLaneSel, "rxValidLaneSel"),
        RegField.r(64, lastSeenTLReq, RegFieldDesc("lastSeenTLReq", "")),
        toRegFieldRw(sbTxPacket, "sbTxPacket"),
        RegField.w(1, sbTxSend, RegFieldDesc("sbTxSend", "")),
        toRegFieldR(applyShift(io.test.sb.txBusy), "sbTxBusy"),
        toRegFieldR(applyShift(io.test.sb.rxPacket), "sbRxPacket"),
        toRegFieldR(applyShift(io.test.sb.rxValid), "sbRxValid"),
        RegField.w(1, sbRxPop, RegFieldDesc("sbRxPop", "")),
        toRegFieldR(applyShift(io.test.sb.rxOverflow), "sbRxOverflow"),
        RegField.w(1, sbRxRst, RegFieldDesc("sbRxRst", "")),
        toRegFieldR(sbTlRxOverflow, "sbTlRxOverflow")
      ) ++ Seq(
        // Everything from here on was added after the original test modes, and
        // goes at the end so that no earlier address moves.
        toRegFieldRw(rxStartMode, "rxStartMode"),
        toRegFieldRw(rxBurstMode, "rxBurstMode"),
        toRegFieldRw(rxSelfSync, "rxSelfSync"),
        toRegFieldRw(rxMonitor, "rxMonitor"),
        toRegFieldRw(rxCaptureMode, "rxCaptureMode"),
        toRegFieldRw(rxCapturePostTrigger, "rxCapturePostTrigger"),
        toRegFieldRw(rxTriggerLaneMask, "rxTriggerLaneMask"),
        toRegFieldR(
          applyShift(io.test.rxCaptureTriggered),
          "rxCaptureTriggered"
        ),
        toRegFieldR(
          applyShift(io.test.rxCaptureTriggerPacket),
          "rxCaptureTriggerPacket"
        ),
        toRegFieldRw(txBurstPackets, "txBurstPackets"),
        toRegFieldRw(txIdlePackets, "txIdlePackets"),
        toRegFieldRw(txClkGate, "txClkGate"),
        toRegFieldRw(txClkPreamble, "txClkPreamble"),
        toRegFieldRw(txClkPostamble, "txClkPostamble"),
        toRegFieldRw(txTrackClk, "txTrackClk"),
        RegField.w(1, txInjectError, RegFieldDesc("txInjectError", "")),
        toRegFieldRw(txInjectLane, "txInjectLane"),
        toRegFieldR(applyShift(io.test.trackOnes), "trackOnes"),
        toRegFieldR(applyShift(io.test.trackZeros), "trackZeros"),
        RegField.w(1, trackCntRst, RegFieldDesc("trackCntRst", "")),
        toRegFieldRw(trackCntHold, "trackCntHold"),
        toRegFieldRw(txClkDirect, "txClkDirect"),
        toRegFieldR(txTestFifoUnderflow, "txTestFifoUnderflow"),
        toRegFieldR(rxTestFifoOverflow, "rxTestFifoOverflow"),
        toRegFieldR(
          applyShift(io.test.loopbackRxOverflow),
          "loopbackRxFifoOverflow"
        ),
        toRegFieldRw(txTrackWord, "txTrackWord"),
        toRegFieldRw(rxCaptureStart, "rxCaptureStart"),
        toRegFieldR(
          applyShift(io.test.loopbackTxUnderflow),
          "loopbackTxFifoUnderflow"
        ),
        toRegFieldR(
          applyShift(io.test.txDebugUnderflow),
          "txDebugFifoUnderflow"
        ),
        toRegFieldR(applyShift(io.test.trackOnesEven), "trackOnesEven"),
        toRegFieldRw(rxManualCheck, "rxManualCheck"),
        toRegFieldRw(txLaneFixed, "txLaneFixed"),
        toRegFieldRw(txLaneInvert, "txLaneInvert"),
        toRegFieldRw(txFixedWord, "txFixedWord"),
        toRegFieldRw(rxLaneFixed, "rxLaneFixed"),
        toRegFieldRw(rxLaneInvert, "rxLaneInvert"),
        toRegFieldRw(rxFixedWord, "rxFixedWord"),
        toRegFieldR(applyShift(io.test.rxLaneErrored), "rxLaneErrored"),
        toRegFieldRw(rxErrPosLane, "rxErrPosLane"),
        toRegFieldR(applyShift(io.test.rxErrPosMask), "rxErrPosMask"),
        toRegFieldRw(rxErrClassLane, "rxErrClassLane"),
        toRegFieldR(applyShift(io.test.rxErrRiseOne), "rxErrRiseOne"),
        toRegFieldR(applyShift(io.test.rxErrRiseZero), "rxErrRiseZero"),
        toRegFieldR(applyShift(io.test.rxErrFallOne), "rxErrFallOne"),
        toRegFieldR(applyShift(io.test.rxErrFallZero), "rxErrFallZero"),
        toRegFieldR(controllerRxFifoOverflow, "controllerRxFifoOverflow"),
        toRegFieldRw(txQueueLimit, "txQueueLimit"),
        // At the end, out of place, so that no register before them moves.
        toRegFieldRw(txClkParkAlternate, "txClkParkAlternate"),
        toRegFieldR(applyShift(io.test.rxFrameOffset), "rxFrameOffset")
      ) ++ txUiDelay.zipWithIndex.map { case (d, i) =>
        toRegFieldRw(d, s"txUiDelay_$i")
      } ++ rxUiDelay.zipWithIndex.map { case (d, i) =>
        toRegFieldRw(d, s"rxUiDelay_$i")
      } ++ Seq(
        toRegFieldRw(rxValidStartThreshold, "rxValidStartThreshold"),
        txDebugField(
          toRegFieldRw(debugTxctl.sample_negedge, "debugTxctlSampleNegedge")
        ),
        toRegFieldRw(rxAutoSeed, "rxAutoSeed"),
        toRegFieldR(tlRxFifoOverflow, "tlRxFifoOverflow"),
        // The duty-cycle correctors.
        toRegFieldRw(dccMode, "dccMode"),
        toRegFieldRw(dccBand, "dccBand"),
        toRegFieldRw(dccCalParams.search, "dccCalSearch"),
        toRegFieldRw(dccCalParams.timing, "dccCalTiming"),
        toRegFieldRw(dccCalTxMask, "dccCalTxMask"),
        toRegFieldRw(dccCalRxMask, "dccCalRxMask"),
        RegField.w(1, dccCalStart, RegFieldDesc("dccCalStart", "")),
        toRegFieldR(dcc.io.busy, "dccCalBusy"),
        toRegFieldR(dcc.io.lane, "dccCalLane"),
        toRegFieldR(dcc.io.groupActive.asUInt, "dccClkActive")
      ) ++ txDcc.zipWithIndex.map { case (d, i) =>
        toRegFieldRw(d, s"txDcc_$i")
      } ++ rxDcc.zipWithIndex.map { case (d, i) =>
        toRegFieldRw(d, s"rxDcc_$i")
      } ++ (0 until numTxDcc).map(i =>
        toRegFieldR(dccResult(i), s"txDccResult_$i")
      ) ++ (0 until numRxctl).map(i =>
        toRegFieldR(
          if (rxDccLanes.contains(i))
            dccResult(numTxDcc + rxDccLanes.indexOf(i))
          else 0.U(dccResult(0).getWidth.W),
          s"rxDccResult_$i"
        )
      ) ++ Seq(
        // The P clock lane's last two words and its pattern SRAM select;
        // see `PhyTestRegsIO`. At the end, so that no register before them
        // moves.
        toRegFieldR(applyShift(io.test.rxClkPWords), "rxClkPWords"),
        toRegFieldRw(txClkPFromSram, "txClkPFromSram")
      )

      require(
        mmioRegs.size * 8 <= UcieTLRegs.regionSize,
        "PhyTest's registers have grown into the UCIe controller's"
      )
      mmioRegs.zipWithIndex.map({
        case (f, i) => {
          i * 8 -> Seq(f)
        }
      })
    }
    node.regmap(regmap: _*)
  }
}

/** The UCIe controller and its registers (the spec-defined register block and
  * the controls this wrapper adds), on the sideband clock.
  *
  * Its own clock domain, because diplomacy builds every lazy child of
  * [[UcieTL]] on UcieTL's clock, whatever clock the parent asks for.
  */
class UcieController(
    params: UcieTLParams,
    beatBytes: Int,
    digitalParams: UcieDigitalTopParams
)(implicit p: Parameters)
    extends ClockSinkDomain(ClockSinkParameters()) {
  override lazy val desiredName = "UcieController"
  private val regParams = digitalParams.regs
  private val retryW = digitalParams.logPhy.retryW
  val ucieDigital = LazyModule(new UcieDigitalTop(digitalParams))

  // The controller's controls, then the spec registers, at offsets from
  // `UcieTLParams.address`. With the D2D vendor block the spec registers take
  // 32 KB but specBase is 16 KB aligned, so one AddressSet cannot hold them.
  import UcieController.{ctrlBase, specBase}
  val device = new SimpleDevice("ucie_controller", Seq("ucbbar,ucie"))
  val node = TLRegisterNode(
    AddressSet.misaligned(params.address + ctrlBase, specBase - ctrlBase) ++
      AddressSet.misaligned(
        params.address + specBase,
        regParams.allocation.regionSize
      ),
    device,
    "reg/control",
    beatBytes = beatBytes
  )

  // UCIe interrupts, in UcieRegTop's source order. Off by default. They are
  // raised on the sideband clock, so an SoC that connects them crosses them.
  val intNode: Option[IntSourceNode] =
    if (params.includeInterrupts)
      Some(
        IntSourceNode(IntSourcePortSimple(num = 1, sources = UcieIrqs.count))
      )
    else None

  override lazy val module = new UcieControllerImpl
  class UcieControllerImpl extends Impl {
    val io = IO(new Bundle {
      val chipFacingIo = new UcieDigitalTopChipIO(digitalParams.protocol)
      // With separateDivClocks set, `clkRst` exists here as it does on
      // UcieDigitalTop. Without it the `<>` below fails on a missing field.
      val phyFacingIo = new UcieDigitalTopPhyIO(
        digitalParams.logPhy.afe,
        digitalParams.logPhy.sideband,
        digitalParams.logPhy.separateDivClocks
      )
      // Tile settings PhyTest keeps under the controller; see
      // `PhySignalTranslation`
      val txEqFromPhyTest = Output(Bool())
      val rxTermFromPhyTest = Output(Bool())
    })
    private val top = ucieDigital.module
    io.chipFacingIo <> top.io.chipFacingIo
    io.phyFacingIo <> top.io.phyFacingIo

    val regmap: Seq[RegField.Map] = withClockAndReset(clock, reset) {
      // pwrGood defaults set so the link can train without sw intervention.
      // linkReset only clears the non-sticky register state.
      val linkReset = RegInit(false.B)
      val pwrGood = RegInit(true.B)
      val retryTrainingAmt = RegInit(0.U(retryW.W))
      top.io.ctrl.linkReset := linkReset
      top.io.ctrl.pwrGood := pwrGood
      top.io.ctrl.retryTrainingAmt := retryTrainingAmt
      // Holds the controller (logical PHY, adapter, protocol layer) in reset,
      // but not these registers or the crossing into them. The controller
      // sees the RX words and the partner's sideband whichever controller
      // owns the lanes. Out of reset while PhyTest or the TL path owns them,
      // it would train against their traffic in the background. Set by the
      // UCIe reset; `setup_ucie_digital` clears it once the controller owns
      // the lanes.
      val controllerRst = RegInit(true.B)
      top.reset := reset.asBool || controllerRst

      // MBINIT.REPAIRCLK reports every clock lane as passing without looking,
      // and asks the clock register block for no clock-detect switch, so the
      // RX stays on whatever clock source software set. For a link whose RX
      // software has already moved onto this die's TX clock (`rxClkFromTxQ`,
      // the repair this PHY offers), or a bring-up that wants the switch out
      // of the way. Static: write it with the controller in reset.
      val repairClkBypass = RegInit(false.B)
      top.io.ctrl.repairClkBypass := repairClkBypass

      // Tile settings PhyTest can keep while the controller owns the lanes,
      // each off out of reset, leaving it to the controller. They reach the
      // tiles only, so a write takes effect at once.
      // - Rx termination: PhyTest's `RES_ON` at every rate, in place of the
      //   controller's per-rate table (`rx_term_at_rate`), which sets every
      //   leg on or off.
      // - Tx EQ: PhyTest's EQ segments on every enabled lane, whatever PHY
      //   Control's Tx Eq Enable says.
      // RX word alignment stays the controller's: its training bursts do not
      // keep one word boundary from state to state, so its aligner finds
      // the boundary again on each, which no framing set once can do.
      val rxTermFromPhyTest = RegInit(false.B)
      val txEqFromPhyTest = RegInit(false.B)
      io.rxTermFromPhyTest := rxTermFromPhyTest
      io.txEqFromPhyTest := txEqFromPhyTest

      val regBlockIo = top.io.regBlockIo.get
      val (spec, irqs) =
        UcieRegBlock.build(regBlockIo, reset, regParams, specBase)
      intNode.foreach { n =>
        val (ints, _) = n.out(0)
        ints.zip(irqs.toSeq).foreach { case (i, s) => i := s }
      }
      // node.regmap, unlike UcieSharedRegMapper.attach, does not serve partner
      // Register Access, so the target is tied off as in UcieRegTop. The
      // partner times out, which sec 7.1 makes the completer's job to prevent.
      regBlockIo.sidebandRegTarget.req.ready := false.B
      regBlockIo.sidebandRegTarget.resp.valid := false.B
      regBlockIo.sidebandRegTarget.resp.bits := 0.U.asTypeOf(
        new SidebandRegTargetResp
      )
      spec ++ Seq(
        ctrlBase -> Seq(
          RegField(1, linkReset, RegFieldDesc("ucieLinkReset", ""))
        ),
        (ctrlBase + 8) -> Seq(
          RegField(1, pwrGood, RegFieldDesc("uciePwrGood", ""))
        ),
        (ctrlBase + 16) -> Seq(
          RegField(
            retryW,
            retryTrainingAmt,
            RegFieldDesc("ucieRetryTrainingAmt", "")
          )
        ),
        (ctrlBase + 24) -> Seq(
          RegField(1, controllerRst, RegFieldDesc("ucieControllerRst", ""))
        ),
        (ctrlBase + 32) -> Seq(
          RegField(
            1,
            repairClkBypass,
            RegFieldDesc("ucieRepairClkBypass", "")
          )
        ),
        (ctrlBase + 40) -> Seq(
          RegField(
            1,
            rxTermFromPhyTest,
            RegFieldDesc("ucieRxTermFromPhyTest", "")
          )
        ),
        (ctrlBase + 48) -> Seq(
          RegField(1, txEqFromPhyTest, RegFieldDesc("ucieTxEqFromPhyTest", ""))
        )
      )
    }
    node.regmap(regmap: _*)
  }
}

object UcieController {

  /** Where the controller's own controls sit above `UcieTLParams.address`, just
    * above PhyTest's registers.
    */
  val ctrlBase = 0x3c00

  /** Where the spec-defined registers sit above `UcieTLParams.address`. */
  val specBase = 0x4000
}

object UcieTL {
  val dataBits = 256

  /** Width of the register port and every register block behind it, except the
    * mainband's. The registers are 64 bits apart, and a narrower port keeps the
    * async queues into the PHY test and TX sideband clocks small.
    */
  val regBeatBytes = 8

  /** Register port requests in flight at once: the source IDs its shrinker
    * hands out, and so the flight bits its FIFO fixer keeps.
    *
    * The clock registers answer in the same cycle and the shrinker can reuse an
    * ID the next cycle, so one in flight gives a request per cycle. The PhyTest
    * and controller blocks are behind one-entry async queues (`regXing`) that
    * pass a request every ~7 chip cycles against a ~8 cycle round trip, so two
    * keep them full. The fixer allows only one block in flight at a time, so
    * two would do; four adds margin on those estimates. More than one in flight
    * happens only when several masters access the registers at once.
    */
  val regsInFlight = 4

  /** Bits in a framed TL packet: the wider of the two channel payloads plus the
    * one-bit tag that says which channel it is. The mainband pads this out to
    * `numLanes * Phy.SerdesRatio` bits; the sideband shifts exactly this many.
    */
  def frameBits(creditBits: Int): Int =
    math.max(
      new UcieTXA(creditBits).getWidth,
      new UcieTXD(creditBits).getWidth
    ) + 1
}

class UcieTLBundleA extends Bundle {
  val opcode = UInt(3.W)
  val param = UInt(3.W)
  val size = UInt(4.W)
  val address = UInt(64.W) // to
  val mask = UInt((UcieTL.dataBits / 8).W)
  val data = UInt(UcieTL.dataBits.W)
  val source = UInt(8.W) // to
  val corrupt = Bool()
}

class UcieTLBundleD extends Bundle {
  // fixed fields during multibeat:
  val opcode = UInt(3.W)
  val param = UInt(2.W)
  val size = UInt(4.W)
  val data = UInt(UcieTL.dataBits.W)
  val source = UInt(8.W) // to
  val sink = UInt(1.W) // from
  val denied = Bool() // implies corrupt iff *Data
  val corrupt = Bool()
}

class UcieTXA(creditBits: Int = 5) extends Bundle {
  val tl_valid = Bool()
  val credit_valid = Bool()
  val credit_a = UInt(creditBits.W)
  val credit_d = UInt(creditBits.W)
  val tl = new UcieTLBundleA
}

class UcieTXD(creditBits: Int = 5) extends Bundle {
  val tl_valid = Bool()
  val credit_valid = Bool()
  val credit_a = UInt(creditBits.W)
  val credit_d = UInt(creditBits.W)
  val tl = new UcieTLBundleD
}

class UcieTL(
    params: UcieTLParams,
    managerRegion: Seq[AddressSet],
    beatBytes: Int,
    blockBytes: Int
)(implicit
    p: Parameters
) extends LazyModule {
  override lazy val desiredName = s"UcieTL${params.moduleSuffix}"

  // Clocks. The chip clock comes in on `digitalClockNode`. The TL ports,
  // register port and clock register block run on it, and it is the default
  // clock of this module's children. The PHY makes the other two: the PHY test
  // clock (PhyTest and its register block) and the TX sideband clock (the UCIe
  // controller and its register block).
  val digitalClockNode = ClockIdentityNode()
  val phyTestClockNode = ClockSourceNode(Seq(ClockSourceParameters()))
  val sidebandClockNode = ClockSourceNode(Seq(ClockSourceParameters()))

  val defaultUcieDigitalParams = UcieDigitalTopParams.default()
  // The digital stack is built to this instance's Lane count, not the default.
  // Otherwise a narrower build fails on a Vec length mismatch at the mainband
  // handover. maxLinkWidth follows (UcieDigitalTopParams.validate)
  val ucieAfeParams =
    defaultUcieDigitalParams.logPhy.afe.copy(mbLanes = params.numLanes)
  // Rx termination per rate is the controller's to set (every leg on or off,
  // `PhySignalTranslation`), from the vendor block's `rx_term_at_rate`, which
  // resets to `terminatedAtRate` and software can rewrite for its channel
  // (sec 5.4.3: package, rate and reach decide). Out of reset every rate is
  // terminated, as `setup_ucie` terminates every lane for PhyTest: the
  // partner tri-states lanes between training patterns, which is exactly
  // where the RX aligner looks for a burst start, and an unterminated bump
  // reads x there in simulation (noise, on silicon).
  // `ucieRxTermFromPhyTest` hands termination back to PhyTest's `RES_ON`.
  val ucieRegParams = defaultUcieDigitalParams.regs
    .copy(
      baseAddress = params.ucieRegsBaseAddress,
      numModules = 1,
      maxLinkWidth = params.numLanes,
      includeRegNode = false,
      includeInterruptNode = false,
      phyCapability = defaultUcieDigitalParams.regs.phyCapability.copy(
        terminatedAtRate =
          edu.berkeley.cs.uciedigital.common.SpeedMode.gtsPerCode
            .map(_ -> true)
            .toMap,
        // This receiver asks its partner for a free-running forwarded clock
        // in ACTIVE (MBINIT.PARAM clock mode). In strobe mode the
        // controller's TX parks the clock 16 UI after each burst, the
        // spec's minimum, but the RX tile hands a word over only 31 UI after
        // it ends, and everything after it, the aligner through the
        // adapter, runs on the same divided clock. A parked clock would
        // leave each burst's tail in that pipeline until the next burst,
        // so a TileLink request waiting for its own response never gets it.
        rxClockModeSupport = 0x2
      )
    )
  // `Phy` derives txDivClk from the main clock and rxDivClk from the received
  // forwarded clock, so the two mainband domains are separate here and the
  // synchronisers are required. UcieDigitalTop keeps the single-lclk setup.
  val ucieDigitalParams = defaultUcieDigitalParams.copy(
    adapter = defaultUcieDigitalParams.adapter
      .copy(sideband = params.controllerSidebandParams),
    logPhy = defaultUcieDigitalParams.logPhy
      .copy(
        afe = ucieAfeParams,
        separateDivClocks = true,
        sideband = params.controllerSidebandParams
      ),
    regs = ucieRegParams
  )
  val regs = LazyModule(new UcieTLRegs(params, UcieTL.regBeatBytes))
  val controller = LazyModule(
    new UcieController(params, UcieTL.regBeatBytes, ucieDigitalParams)
  )
  // The interrupts come from the controller, which holds the UCIe register
  // block.
  val intNode = controller.intNode

  val device = new SimpleDevice("ucie", Seq("ucbbar,ucie"))
  // Manager node to send and acquire traffic to partner die
  val managerNode = TLManagerNode(
    Seq(
      TLSlavePortParameters.v1(
        managers = managerRegion.map { as =>
          TLSlaveParameters.v1(
            address = AddressSet.misaligned(as.base, as.mask + 1),
            resources = device.reg,
            regionType =
              RegionType.UNCACHED, // Should be changed to CACHED eventually
            executable = true,
            supportsGet = TransferSizes(1, blockBytes),
            supportsPutFull = TransferSizes(1, blockBytes),
            supportsPutPartial = TransferSizes(1, blockBytes),
            fifoId = Some(0)
          )
        },
        beatBytes = beatBytes
      )
    )
  )
  // Client node to reply to send and acquire traffic from partner die
  val clientNode = TLClientNode(
    Seq(
      TLMasterPortParameters.v1(
        Seq(
          TLMasterParameters.v1(
            name = "ucie-client",
            sourceId = IdRange(0, 1 << params.clientIdBits)
          )
        )
      )
    )
  )
  val clkRegs = LazyModule(new UcieClkRegs(params, UcieTL.regBeatBytes))
  regs.clockNode := phyTestClockNode
  controller.clockNode := sidebandClockNode
  clkRegs.clockNode := digitalClockNode

  // The register port, synchronous to the chip clock, fanned out to all
  // three blocks. The PhyTest and controller blocks are each behind a
  // one-entry async queue, like the debug module's register port. The FIFO
  // fixer makes the port one FIFO domain, which a fragmenter in front of it
  // needs. The name node keeps it named `regs`.
  //
  // The source shrinker keeps the fixer small. The fixer keeps a flight bit
  // per source ID it sees. A fragmenter in front of the port presents every
  // bus source ID times its fragments as one in-order client. Behind Iris's
  // control bus fragmenter that was 20112 flight bits, 11% of the cells of
  // its two links. Behind the shrinker the fixer tracks `UcieTL.regsInFlight`
  // IDs. It still sends requests to one block back to back, and holds a
  // request to another block until every response is in.
  private val regXbar = TLXbar()
  private val regXing = AsynchronousCrossing(depth = 1)
  regs.crossIn(regs.node)(ValName("phytest_regs"))(regXing) := regXbar
  controller.crossIn(controller.node)(ValName("controller_regs"))(regXing) :=
    regXbar
  clkRegs.node := regXbar
  val regNode: TLInwardNode =
    regXbar :=* TLFIFOFixer(TLFIFOFixer.all) :=*
      TLSourceShrinker(UcieTL.regsInFlight) :=* TLNameNode("regs")

  override lazy val module = new UcieTLImpl
  class UcieTLImpl extends LazyRawModuleImp(this) {
    childClock := digitalClockNode.in(0)._1.clock
    childReset := digitalClockNode.in(0)._1.reset
    override def provideImplicitClockToLazyChildren = true

    // Every block, at its own base, so generated collateral sees one map.
    val regmap = regs.module.regmap ++ controller.module.regmap ++
      clkRegs.module.regmap.map { case (off, fields) =>
        (off + UcieClkRegs.offset) -> fields
      }
    val io = IO(new UcieBumpsIO(params.numLanes, params.hasTxDebugLane))

    // PHY
    val phy = Module(
      new Phy(params.numLanes, params.clkDistLayout)(
        params.includeDefaultModels
      )
    )
    io.phy <> phy.io.top
    // The UCIe reset, and only it: every UCIe clock domain resets on this,
    // not on the chip reset, which stops at the clock register block. That
    // block holds it asserted after chip reset, so the domains still start in
    // reset. Assertion is asynchronous to every domain behind it; release is
    // synchronized per domain in the PHY.
    phy.io.clkRst.reset := clkRegs.module.io.ucieRst
    phyTestClockNode.out(0)._1.clock := phy.io.clkRst.phyTestClk
    phyTestClockNode.out(0)._1.reset := phy.io.clkRst.phyTestRst.asAsyncReset
    sidebandClockNode.out(0)._1.clock := phy.io.clkRst.sbClk
    sidebandClockNode.out(0)._1.reset := phy.io.clkRst.sbRst
    phy.io.regs <> regs.module.io.phy

    // TEST HARNESS
    val test = withClockAndReset(
      phy.io.clkRst.phyTestClk,
      phy.io.clkRst.phyTestRst.asAsyncReset
    ) {
      Module(
        new PhyTest(
          params.bufferDepthPerLane,
          params.numLanes,
          params.bitCounterWidth,
          queueParams = params.queueParams,
          hasTxDebugLane = params.hasTxDebugLane
        )(params.includeDefaultModels)
      )
    }
    io.debug <> test.io.bumps
    test.io.debug <> phy.io.debug
    // The divider resets come from the clock register block, on the chip
    // clock, to the PHY's dividers and PhyTest's lanes alike.
    phy.io.clkRst.txDividerRstb := clkRegs.module.io.txDividerRstb
    phy.io.clkRst.txClkGenRstb := clkRegs.module.io.txClkGenRstb
    phy.io.clkRst.clkTileRstb := clkRegs.module.io.clkTileRstb
    phy.io.clkRst.rxDividerRstb := clkRegs.module.io.rxDividerRstb
    test.io.txDividerRstb := clkRegs.module.io.txDividerRstb
    test.io.rxDividerRstb := clkRegs.module.io.rxDividerRstb
    phy.io.clkRst.mainClkSel := clkRegs.module.io.mainClkSel
    phy.io.clkRst.pll8En := clkRegs.module.io.pll8En
    clkRegs.module.io.meterClocks := VecInit(
      phy.io.clkRst.phyTestClk,
      phy.io.clkRst.sbClk,
      phy.io.clkRst.txDivClk,
      phy.io.clkRst.rxDivClk
    )
    phy.io.clkRst.pll12En := clkRegs.module.io.pll12En
    phy.io.clkRst.x2En := clkRegs.module.io.x2En
    phy.io.clkRst.pll8Cfg := clkRegs.module.io.pll8Cfg
    phy.io.clkRst.pll12Cfg := clkRegs.module.io.pll12Cfg
    phy.io.clkRst.pll8Dcoarse := clkRegs.module.io.pll8Dcoarse
    clkRegs.module.io.pll8CodeFull := phy.io.clkRst.pll8CodeFull
    clkRegs.module.io.pll8CodeInt := phy.io.clkRst.pll8CodeInt
    clkRegs.module.io.pll12CodeFull := phy.io.clkRst.pll12CodeFull
    clkRegs.module.io.pll12CodeInt := phy.io.clkRst.pll12CodeInt
    phy.io.clkRst.txClkDiv := clkRegs.module.io.txClkDiv
    phy.io.clkRst.txClkPhase := clkRegs.module.io.txClkPhase
    phy.io.clkRst.phyTestClkDiv := clkRegs.module.io.phyTestClkDiv
    phy.io.clkRst.phyTestClkSrcSel := clkRegs.module.io.phyTestClkSrcSel
    phy.io.clkRst.phyTestClkBypassEn := clkRegs.module.io.phyTestClkBypassEn
    phy.io.clkRst.sbClkDiv := clkRegs.module.io.sbClkDiv
    phy.io.clkRst.sbClkSrcSel := clkRegs.module.io.sbClkSrcSel
    phy.io.clkRst.sbClkBypassEn := clkRegs.module.io.sbClkBypassEn
    phy.io.clkRst.rxClkFromTxQ := clkRegs.module.io.rxClkFromTxQ
    phy.io.clkRst.clkPhaseSel := clkRegs.module.io.clkPhaseSel
    phy.io.clkRst.clkEn := clkRegs.module.io.clkEn
    phy.io.clkRst.clkGateEdgeSel := clkRegs.module.io.clkGateEdgeSel
    phy.io.clkRst.rxClkEn := clkRegs.module.io.rxClkEn
    phy.io.clkRst.phyTestClkEn := clkRegs.module.io.phyTestClkEn
    phy.io.clkRst.sbClkEn := clkRegs.module.io.sbClkEn
    phy.io.clkRst.txDatapathRst := test.io.txDatapathRst
    phy.io.clkRst.rxDatapathRst := test.io.rxDatapathRst
    test.io.regs <> regs.module.io.test

    // One controller select, plus a per-band mode that matters only while
    // PhyTest is the controller. Only one band may carry TileLink at a time
    // (they share the credit counters and A/D buffers). If both modes say
    // `tl`, the mainband wins and the sideband stays idle.
    val selUcie = regs.module.io.controllerSel === ControllerSel.ucie
    val selMbTl = !selUcie && regs.module.io.mainbandMode === BandMode.tl
    val selSbTl =
      !selUcie && !selMbTl && regs.module.io.sidebandMode === BandMode.tl

    // PhyTest and the TL path reach the packet clocks through async queues.
    // The UCIe controller already runs on txDivClk and rxDivClk, so it goes to
    // the pins directly; a FIFO there would cost a divided-clock cycle.

    // The Tx word to the pins and the Rx word from them, named once so the
    // pin drive and the fan-out read the same
    val phyTxClean = Wire(new TxIO(params.numLanes))
    val phyTxForAnalog = Wire(new TxIO(params.numLanes))
    phyTxForAnalog := phyTxClean
    phy.io.tx := phyTxForAnalog

    val phyRxForDigital = Wire(new RxIO(params.numLanes))
    phyRxForDigital := phy.io.rx

    val txTestFifo = Module(
      new AsyncQueue(new TxQueueWord(params.numLanes), params.queueParams)
    )
    txTestFifo.io.enq_clock := phy.io.clkRst.phyTestClk
    txTestFifo.io.enq_reset := phy.io.clkRst.phyTestRst
    txTestFifo.io.deq_clock := phy.io.clkRst.txDivClk
    txTestFifo.io.deq_reset := phy.io.clkRst.txDatapathRstSync

    // PhyTest offers a word every cycle on a clock faster than the packet
    // clock, so unchecked it keeps this queue full: `queueParams.depth` words
    // of latency, about 30 of PhyTest's 33 words TX to RX at 16 GT/s. A
    // nonzero `txQueueLimit` (the reset value) holds PhyTest off once that
    // many words are queued. The count, kept at this end, is enqueues minus
    // the dequeues the PHY end reports back in Gray code. It lags, so it can
    // only read high: the queue never exceeds the cap, and a cap too small for
    // the lag shows up as `txTestFifoUnderflow`.
    val txQueueCountWidth = log2Ceil(params.queueParams.depth) + 1
    val txTestDequeuedGray = withClockAndReset(
      phy.io.clkRst.txDivClk,
      phy.io.clkRst.txDatapathRstSync.asAsyncReset
    ) {
      val count = RegInit(0.U(txQueueCountWidth.W))
      when(txTestFifo.io.deq.fire) { count := count + 1.U }
      val gray = RegInit(0.U(txQueueCountWidth.W))
      gray := count ^ (count >> 1)
      gray
    }
    val txTestQueued = withClockAndReset(
      phy.io.clkRst.phyTestClk,
      phy.io.clkRst.phyTestRst.asAsyncReset
    ) {
      val enqueued = RegInit(0.U(txQueueCountWidth.W))
      when(txTestFifo.io.enq.fire) { enqueued := enqueued + 1.U }
      // The datapath reset empties the queue, both ends.
      when(regs.module.io.test.txDatapathRst) { enqueued := 0.U }
      val gray =
        freechips.rocketchip.util.SynchronizerShiftReg(txTestDequeuedGray, 3)
      val dequeued = VecInit(
        (0 until txQueueCountWidth).map(i =>
          gray(txQueueCountWidth - 1, i).xorR
        )
      ).asUInt
      enqueued - dequeued
    }
    val txQueueRoom = regs.module.io.txQueueLimit === 0.U ||
      txTestQueued < regs.module.io.txQueueLimit
    txTestFifo.io.enq.valid := test.io.tx.valid && txQueueRoom
    txTestFifo.io.enq.bits.word := test.io.tx.bits
    txTestFifo.io.enq.bits.gapAfter := test.io.txGapAfter
    txTestFifo.io.enq.bits.continues := test.io.txContinues
    txTestFifo.io.enq.bits.first := test.io.txFirst
    test.io.tx.ready := txTestFifo.io.enq.ready && txQueueRoom

    val rxTestFifo =
      Module(new AsyncQueue(new RxIO(params.numLanes), params.queueParams))
    rxTestFifo.io.enq.bits := phyRxForDigital
    rxTestFifo.io.enq_clock := phy.io.clkRst.rxDivClk
    rxTestFifo.io.enq_reset := phy.io.clkRst.rxDatapathRstSync
    rxTestFifo.io.deq_clock := phy.io.clkRst.phyTestClk
    rxTestFifo.io.deq_reset := phy.io.clkRst.phyTestRst
    test.io.rx <> rxTestFifo.io.deq

    // Each select starts at a PhyTest clock flop, as a glitch of the selMbTl
    // decode could reach a divided clock. Both take one, so they stay in step.
    def regClockFlop(sel: Bool): Bool =
      withClockAndReset(phy.io.clkRst.phyTestClk, phy.io.clkRst.phyTestRst) {
        RegNext(sel, false.B)
      }
    val selUcieFlop = regClockFlop(selUcie)
    val selMbTlFlop = regClockFlop(selMbTl)
    // The controller select and mainband mode change only during configuration
    // but qualify words in the divided-clock domains. A level synchroniser is
    // the whole crossing, and it is required, as a select decides a 32 UI word.
    val txSelUcie =
      withClockAndReset(
        phy.io.clkRst.txDivClk,
        phy.io.clkRst.txDatapathRstSync
      ) {
        Sync3(selUcieFlop)
      }
    val txSelMbTl =
      withClockAndReset(
        phy.io.clkRst.txDivClk,
        phy.io.clkRst.txDatapathRstSync
      ) {
        Sync3(selMbTlFlop)
      }
    val rxSelUcie =
      withClockAndReset(
        phy.io.clkRst.rxDivClk,
        phy.io.clkRst.rxDatapathRstSync
      ) {
        Sync3(selUcieFlop)
      }
    val rxSelMbTl =
      withClockAndReset(
        phy.io.clkRst.rxDivClk,
        phy.io.clkRst.rxDatapathRstSync
      ) {
        Sync3(selMbTlFlop)
      }

    // A slow PHY test clock drops words, which looks like bit errors, so flag
    // it. The RX queue is always fed; TX underflow is flagged by `TxClkGater`.
    rxTestFifo.io.enq.valid := true.B
    regs.module.io.rxTestFifoOverflow := withClockAndReset(
      phy.io.clkRst.rxDivClk,
      phy.io.clkRst.rxDatapathRstSync.asAsyncReset
    ) {
      PhyTest.overflowFlag(rxTestFifo.io.enq.ready)
    }

    // The controller has no RX queue on rxDivClk, so this flag always reads 0.
    regs.module.io.controllerRxFifoOverflow := false.B

    // The UCIe controller, on the TX sideband clock with its register block.
    val ucieDigital = controller.module

    // The Chisel PHY's codes come from the PhyTest registers, so the
    // hardware side trains on them as they are
    val defaultTuner = Module(new DefaultTuner(ucieAfeParams))
    ucieDigital.io.phyFacingIo.tuner <> defaultTuner.io

    // The controller's PHY controls and mainband words, mapped onto the
    // Chisel PHY. The tile settings stay PhyTest's, gated by the controller
    // only while it is selected.
    val signals = Module(
      new PhySignalTranslation(params.numLanes, ucieAfeParams)
    )
    signals.io.ctlSel := selUcie
    signals.io.txEqFromPhyTest := ucieDigital.io.txEqFromPhyTest
    signals.io.rxTermFromPhyTest := ucieDigital.io.rxTermFromPhyTest
    signals.io.analog <> ucieDigital.io.phyFacingIo.phy
    signals.io.txctlIn := regs.module.io.phy.txctl
    signals.io.rxctlIn := regs.module.io.phy.rxctl
    // Overrides the tile controls of the bulk connect above
    phy.io.regs.txctl := signals.io.txctlOut
    phy.io.regs.rxctl := signals.io.rxctlOut

    // The rate that link training settled on, from the LTSM. The clock
    // register block maps it to analog controls. Which entry means what is
    // software's choice, so a bringup clocking change needs no RTL change.
    clkRegs.module.io.freqSel := ucieDigital.io.phyFacingIo.phy.freqSel.asUInt
    clkRegs.module.io.pllLock := Cat(
      phy.io.clkRst.pll12Lock,
      phy.io.clkRst.pll8Lock
    )
    // MBINIT.REPAIRCLK's clock-detect switch: the LTSM's request to the
    // clock register block, which sequences the RX clock mux, and the
    // acknowledge back, each a level through a synchronizer.
    clkRegs.module.io.rxClkFromTxQReq := signals.io.rxClkFromTxQReq
    clkRegs.module.io.rxClkFromTxQAllowed := selUcieFlop
    signals.io.rxClkFromTxQAck :=
      withClockAndReset(phy.io.clkRst.sbClk, phy.io.clkRst.sbRst) {
        Sync3(clkRegs.module.io.rxClkFromTxQAck)
      }
    // The clock register block reports lock and ungated status in place of a
    // PHY. Lock drops the cycle the requested rate changes, as the old rate's
    // answer is still crossing, and counts only after `lockHoldCycles` held.
    withClockAndReset(phy.io.clkRst.sbClk, phy.io.clkRst.sbRst) {
      val lockHoldCycles = 4
      val ready = Sync3(clkRegs.module.io.clksReady)
      // From a flop; ready, the rate match and the hold keep a torn word out.
      val readyFreqSel = Sync3.word(clkRegs.module.io.clksReadyFreqSel)
      val lockNow = ready &&
        readyFreqSel === ucieDigital.io.phyFacingIo.phy.freqSel.asUInt
      val lockHeld = RegInit(0.U(log2Ceil(lockHoldCycles + 1).W))
      when(!lockNow) {
        lockHeld := 0.U
      }.elsewhen(lockHeld =/= lockHoldCycles.U) {
        lockHeld := lockHeld + 1.U
      }
      signals.io.pllLock := lockNow && lockHeld === lockHoldCycles.U
    }

    // The chip-facing receive buffer is in an SoC that is not present here, and
    // the TileLink nodes carry their own backpressure, so nothing can overflow.
    // It reaches Error Log uncorrectable bit 1, so the tie-off is explicit.
    ucieDigital.io.chipFacingIo.rxOverflow := false.B

    // The digital's mainband clocks are the PHY's own. They go to RDI as txLclk
    // and rxLclk, so this is the one place that binds them to a source. The
    // digital makes their resets, so a PhyTest datapath reset stays here.
    ucieDigital.io.phyFacingIo.clkRst.foreach { divClk =>
      divClk.txDivClk := phy.io.clkRst.txDivClk
      divClk.rxDivClk := phy.io.clkRst.rxDivClk
    }

    // phyFacing TX is on txDivClk already, so it reaches the PHY pins without a
    // crossing. PhyTest words still use txTestFifo. The PHY takes a word every
    // txDivClk edge and has no ready, so the accept is unconditional here.
    val digiToPhyTx = ucieDigital.io.phyFacingIo.mainbandLink.tx
    val digiToPhyRx = ucieDigital.io.phyFacingIo.mainbandLink.rx
    signals.io.mbTx := digiToPhyTx.bits
    val digiTxAsTxIo = signals.io.phyTx
    digiToPhyTx.ready := txSelUcie
    // phyFacing RX is taken off the PHY pins in the rxDivClk domain. PhyTest
    // reads a crossed copy through rxTestFifo. sec 10.1.2 forbids back pressure
    // on the receive main data path, so nothing here can stall or needs a FIFO.
    signals.io.phyRx := phyRxForDigital
    digiToPhyRx.bits := signals.io.mbRx
    signals.io.rxClock := phy.io.clkRst.rxDivClk
    signals.io.rxReset := phy.io.clkRst.rxDatapathRstSync
    // One word per rxDivClk edge, as the PHY delivers. It has no valid of its
    // own, and a parked clock produces no edges.
    digiToPhyRx.valid := rxSelUcie
    // sec 10.1.2 allows no back pressure from the Adapter to the Physical Layer
    // on the main data path. Nothing downstream can hold a word, so a low ready
    // is a dropped word, not a stall.
    withClockAndReset(
      phy.io.clkRst.rxDivClk,
      phy.io.clkRst.rxDatapathRstSync
    ) {
      assert(
        !digiToPhyRx.valid || digiToPhyRx.ready,
        "the mainband receive path must never back pressure the PHY"
      )
    }

    // Sideband TL link: in `tl` sideband mode, the framed TL packets that a
    // `tl` mainband spreads across its lanes are shifted out of the sideband
    // instead, one frame at a time. The link is in the chip clock domain with
    // the rest of the TL path. Its serializer runs on the TX sideband clock and
    // its deserializer on the RX sideband clock, each behind a queue.
    val sbTlFrameBits = UcieTL.frameBits(params.creditBits)
    val sbTl = withClockAndReset(childClock, childReset) {
      Module(new SidebandSerial(sbTlFrameBits, params.sbRxQueueDepth))
    }
    sbTl.io.txClock := phy.io.clkRst.sbClk
    sbTl.io.txReset := phy.io.clkRst.sbRst
    // Held in reset otherwise. The receiver has no framing beyond its bit
    // counter, so it must start counting at the partner's first bit after
    // both dies enter the mode. The link needs its resets from a flop. This
    // one is on the PHY test clock, with the selects it decodes.
    val sbTlRst = withClockAndReset(
      phy.io.clkRst.phyTestClk,
      phy.io.clkRst.phyTestRst.asAsyncReset
    ) { RegNext(!selSbTl, true.B) }
    sbTl.io.txRst := sbTlRst
    sbTl.io.rxRst := sbTlRst

    // Sideband bumps: ucie uses ucieDigital, a `tl` sideband uses the TL link,
    // and otherwise PhyTest's tester drives. Rx goes to all of them; PhyTest
    // holds its own tester in reset when its sideband is not in `manual`. All
    // three serialize on the TX sideband clock.
    val digiSb = ucieDigital.io.phyFacingIo.sidebandLink
    test.io.sbTxClock := phy.io.clkRst.sbClk
    test.io.sbTxReset := phy.io.clkRst.sbRst
    // Each producer serializes in its own clock domain, so the clock travels
    // with the half rate bits and is muxed alongside them.
    val digiSbTxClk = Wire(new SbSerialIO)
    digiSbTxClk.clk := digiSb.out.clk
    digiSbTxClk.d0 := digiSb.out.fwClockD0.asBool
    digiSbTxClk.d1 := digiSb.out.fwClockD1.asBool
    val digiSbTxData = Wire(new SbSerialIO)
    digiSbTxData.clk := digiSb.out.clk
    digiSbTxData.d0 := digiSb.out.d0.asBool
    digiSbTxData.d1 := digiSb.out.d1.asBool
    phy.io.sb.txClk := Mux(
      selUcie,
      digiSbTxClk,
      Mux(selSbTl, sbTl.io.sb.txClk, test.io.sb.txClk)
    )
    phy.io.sb.txData := Mux(
      selUcie,
      digiSbTxData,
      Mux(selSbTl, sbTl.io.sb.txData, test.io.sb.txData)
    )
    test.io.sb.rxClk := phy.io.sb.rxClk
    test.io.sb.rxData := phy.io.sb.rxData
    sbTl.io.sb.rxClk := phy.io.sb.rxClk
    sbTl.io.sb.rxData := phy.io.sb.rxData
    digiSb.in.bits := phy.io.sb.rxData.asUInt
    digiSb.in.fwClock := phy.io.sb.rxClk.asUInt

    withClockAndReset(childClock, childReset) {
      val clientTl = clientNode.out(0)._1
      // The manager port's A channel, through `params.managerBuffer`; its D
      // channel goes out through the same below (`managerD`).
      val managerPort = managerNode.in(0)._1
      val managerA = params.managerBuffer(managerPort.a)

      val ucieClientTlD = Wire(new UcieTLBundleD)
      val ucieManagerTlA = Wire(new UcieTLBundleA)

      require(ucieClientTlD.opcode.getWidth >= clientTl.d.bits.opcode.getWidth)
      require(ucieClientTlD.param.getWidth >= clientTl.d.bits.param.getWidth)
      require(ucieClientTlD.size.getWidth >= clientTl.d.bits.size.getWidth)
      require(ucieClientTlD.data.getWidth >= clientTl.d.bits.data.getWidth)
      require(ucieClientTlD.source.getWidth >= clientTl.d.bits.source.getWidth)
      require(ucieClientTlD.denied.getWidth >= clientTl.d.bits.denied.getWidth)
      require(
        ucieClientTlD.corrupt.getWidth >= clientTl.d.bits.corrupt.getWidth
      )
      ucieClientTlD.opcode := clientTl.d.bits.opcode
      ucieClientTlD.param := clientTl.d.bits.param
      ucieClientTlD.size := clientTl.d.bits.size
      ucieClientTlD.data := clientTl.d.bits.data
      ucieClientTlD.source := clientTl.d.bits.source
      ucieClientTlD.sink := clientTl.d.bits.sink(
        ucieClientTlD.sink.getWidth - 1,
        0
      ) // Truncate since sink will always be 0
      ucieClientTlD.denied := clientTl.d.bits.denied
      ucieClientTlD.corrupt := clientTl.d.bits.corrupt

      require(
        ucieManagerTlA.opcode.getWidth >= managerA.bits.opcode.getWidth
      )
      require(ucieManagerTlA.param.getWidth >= managerA.bits.param.getWidth)
      require(ucieManagerTlA.size.getWidth >= managerA.bits.size.getWidth)
      require(
        ucieManagerTlA.address.getWidth >= managerA.bits.address.getWidth
      )
      require(ucieManagerTlA.mask.getWidth >= managerA.bits.mask.getWidth)
      require(ucieManagerTlA.data.getWidth >= managerA.bits.data.getWidth)
      require(
        ucieManagerTlA.source.getWidth >= managerA.bits.source.getWidth
      )
      require(
        ucieManagerTlA.corrupt.getWidth >= managerA.bits.corrupt.getWidth
      )
      ucieManagerTlA.opcode := managerA.bits.opcode
      ucieManagerTlA.param := managerA.bits.param
      ucieManagerTlA.size := managerA.bits.size
      ucieManagerTlA.address := managerA.bits.address
      ucieManagerTlA.mask := managerA.bits.mask
      ucieManagerTlA.data := managerA.bits.data
      ucieManagerTlA.source := managerA.bits.source
      ucieManagerTlA.corrupt := managerA.bits.corrupt

      val creditBits = params.creditBits

      // Credits to return to the partner: first half = A channel, second half = D channel.
      val aCreditsToReturn = RegInit(0.U(creditBits.W))
      val dCreditsToReturn = RegInit(0.U(creditBits.W))
      val creditRetValid = Wire(Bool())
      val creditRetTimer =
        RegInit(0.U(params.creditRetTimerWidth.W)) // Arbitrary width for now
      val creditsFull = Wire(Bool())
      val aAvail = Wire(Bool())
      val dAvail = Wire(Bool())
      // Whether the selected TL path can take a frame this cycle.
      val txPathReady = Wire(Bool())

      creditRetTimer := creditRetTimer + 1.U
      creditsFull := aCreditsToReturn === 0.U && dCreditsToReturn === 0.U
      creditRetValid := ((clientTl.d.fire ||
        managerA.fire ||
        creditRetTimer === (1 << params.creditRetTimerWidth - 1).U ||
        aCreditsToReturn > params.creditRetThreshhold.U ||
        dCreditsToReturn > params.creditRetThreshhold.U) &&
        !creditsFull &&
        (selUcie || selMbTl || selSbTl) &&
        // Returning credits clears the counters whether or not the frame goes
        // out, so hold the return off until the selected path can take it.
        txPathReady)

      val ucieClientTxD = Wire(new UcieTXD(creditBits))
      ucieClientTxD.tl_valid := clientTl.d.fire
      ucieClientTxD.credit_valid := creditRetValid
      ucieClientTxD.credit_a := aCreditsToReturn
      ucieClientTxD.credit_d := dCreditsToReturn
      dontTouch(ucieClientTxD.tl_valid)
      dontTouch(ucieClientTxD.credit_valid)
      dontTouch(ucieClientTxD.credit_a)
      dontTouch(ucieClientTxD.credit_d)
      ucieClientTxD.tl := ucieClientTlD

      val ucieManagerTxA = Wire(new UcieTXA(creditBits))
      ucieManagerTxA.tl_valid := managerA.fire
      ucieManagerTxA.credit_valid := creditRetValid
      ucieManagerTxA.credit_a := aCreditsToReturn
      ucieManagerTxA.credit_d := dCreditsToReturn
      dontTouch(ucieManagerTxA.tl_valid)
      dontTouch(ucieManagerTxA.credit_valid)
      dontTouch(ucieManagerTxA.credit_a)
      dontTouch(ucieManagerTxA.credit_d)
      ucieManagerTxA.tl := ucieManagerTlA

      val lastSeenAddr = RegInit(0.U(64.W))
      when(managerA.valid) {
        lastSeenAddr := managerA.bits.address
      }
      regs.module.io.lastSeenTLReq := lastSeenAddr
      regs.module.io.sbTlRxOverflow := sbTl.io.rxOverflow

      val rxABuffer =
        Module(new Queue(new UcieTLBundleA, params.tlBufferDepth))
      val rxDBuffer =
        Module(new Queue(new UcieTLBundleD, params.tlBufferDepth))
      val txTlFifo =
        Module(new AsyncQueue(new TxIO(params.numLanes), params.queueParams))
      // Only frames that carry something go in. The PHY end sends an idle
      // frame whenever the queue is empty (see `tlTxWord`), so a frame never
      // waits behind idle ones. Queuing idle frames would keep the queue full
      // whenever the bus clock is faster than the packet clock, and every
      // frame would wait through all of it.
      val txValid = clientTl.d.fire || managerA.fire || creditRetValid
      txTlFifo.io.enq.valid := selMbTl && txValid
      txTlFifo.io.enq.bits.valid := "h0000ffff".U
      // Overwritten at the PHY end; see `tlTxWord`.
      txTlFifo.io.enq.bits.track := "h55555555".U
      txTlFifo.io.enq.bits.clkp := "h55555555".U
      txTlFifo.io.enq.bits.clkn := "haaaaaaaa".U
      val txFramedData = Mux(
        clientTl.d.valid,
        Cat(ucieClientTxD.asUInt, 1.U),
        Cat(ucieManagerTxA.asUInt, 0.U)
      )
      txTlFifo.io.enq.bits.data := txFramedData.asTypeOf(
        txTlFifo.io.enq.bits.data
      )

      // chipFacing TX: route the same framed data into ucieDigital (ucie
      // mode), crossing childClock -> txDivClk, the clock of mainbandTx.
      // Only the protocol data crosses (no track/clkp/clkn/valid lanes).
      val digitalClkRst = ucieDigital.io.chipFacingIo.clkRst
      val txAQ = Module(
        new AsyncQueue(
          chiselTypeOf(ucieDigital.io.chipFacingIo.mainbandTx.bits),
          params.queueParams
        )
      )

      val ucieTxBeat = (clientTl.d.valid && dAvail) ||
        (managerA.valid && aAvail && !clientTl.d.valid) ||
        creditRetValid
      txAQ.io.enq.valid := selUcie && ucieTxBeat
      txAQ.io.enq.bits.data := txFramedData.asTypeOf(txAQ.io.enq.bits.data)
      txAQ.io.enq_clock := childClock
      txAQ.io.enq_reset := childReset
      txAQ.io.deq_clock := digitalClkRst.txDivClk
      txAQ.io.deq_reset := digitalClkRst.txDivRst
      ucieDigital.io.chipFacingIo.mainbandTx.valid := txAQ.io.deq.valid
      ucieDigital.io.chipFacingIo.mainbandTx.bits := txAQ.io.deq.bits
      txAQ.io.deq.ready := ucieDigital.io.chipFacingIo.mainbandTx.ready

      // Sideband TX: the same framed data, offered only when there is
      // something to send, since the sideband has no idle frame to hide a beat
      // in. `sbTl.io.tx.ready` is a plain register, so its feedback into the
      // offer through `creditRetValid` cannot form a combinational loop.
      sbTl.io.tx.valid := selSbTl && ((clientTl.d.valid && dAvail) ||
        (managerA.valid && aAvail && !clientTl.d.valid) ||
        creditRetValid)
      sbTl.io.tx.bits := txFramedData

      // With no TL path selected there is nowhere for a beat to go, so hold
      // the channels off rather than accepting beats that would be dropped.
      val txEnqReady = Mux(
        selUcie,
        txAQ.io.enq.ready,
        Mux(
          selMbTl,
          txTlFifo.io.enq.ready,
          Mux(selSbTl, sbTl.io.tx.ready, false.B)
        )
      )

      txPathReady := txEnqReady

      clientTl.d.ready := txEnqReady && dAvail
      managerA.ready := txEnqReady && aAvail && !clientTl.d.valid

      when(rxABuffer.io.deq.fire) {
        aCreditsToReturn := aCreditsToReturn + 1.U
      }
      when(creditRetValid) {
        aCreditsToReturn := Mux(rxABuffer.io.deq.fire, 1.U, 0.U)
      }
      when(rxDBuffer.io.deq.fire) {
        dCreditsToReturn := dCreditsToReturn + 1.U
      }
      when(creditRetValid) {
        dCreditsToReturn := Mux(rxDBuffer.io.deq.fire, 1.U, 0.U)
      }

      txTlFifo.io.enq_clock := childClock
      txTlFifo.io.enq_reset := childReset
      txTlFifo.io.deq_clock := phy.io.clkRst.txDivClk
      txTlFifo.io.deq_reset := phy.io.clkRst.txDatapathRstSync
      // Drained by `TxClkGater` below.

      val rxTlFifo =
        Module(new AsyncQueue(new RxIO(params.numLanes), params.queueParams))
      val validFramer = Module(new ValidFramer(params.numLanes))
      rxTlFifo.io.enq.bits := phyRxForDigital
      rxTlFifo.io.enq.bits.clkp := 0.U
      // Fed only in `tl` mode, since its words become TL requests on the bus
      // and another controller's words must never reach it.
      rxTlFifo.io.enq.valid := rxSelMbTl
      rxTlFifo.io.enq_clock := phy.io.clkRst.rxDivClk
      rxTlFifo.io.enq_reset := phy.io.clkRst.rxDatapathRstSync
      rxTlFifo.io.deq <> validFramer.io.phy
      rxTlFifo.io.deq_clock := childClock
      rxTlFifo.io.deq_reset := childReset
      // The PHY can't be held off, so a full queue loses a word. That
      // happens when the RX divided clock outruns the chip clock (above
      // 16 GT/s at 500 MHz). Armed as the controller's flag is: by a datapath
      // reset with `tl` selected, and once the queue is first ready.
      regs.module.io.tlRxFifoOverflow := withClockAndReset(
        phy.io.clkRst.rxDivClk,
        phy.io.clkRst.rxDatapathRstSync.asAsyncReset
      ) {
        val selectedSinceReset = RegInit(true.B)
        when(!rxSelMbTl) { selectedSinceReset := false.B }
        val primed = RegInit(false.B)
        when(rxTlFifo.io.enq.ready) { primed := true.B }
        val flag = RegInit(false.B)
        when(
          rxSelMbTl && selectedSinceReset && primed && !rxTlFifo.io.enq.ready
        ) {
          flag := true.B
        }
        flag
      }
      // Replace decoupled IOs that need ready to be true with validIO
      validFramer.io.digital.ready := true.B
      rxABuffer.io.enq.valid := false.B
      rxDBuffer.io.enq.valid := false.B

      // chipFacing RX: ucieDigital's 512b (ucie mode) feeds the credit path,
      // crossing rxDivClk -> childClock. Muxed with the tl-path ValidFramer
      // output by mode. The select is the copy synchronised into rxDivClk.
      val rxAQ = Module(
        new AsyncQueue(
          chiselTypeOf(ucieDigital.io.chipFacingIo.mainbandRx.bits),
          params.queueParams
        )
      )
      rxAQ.io.enq.valid :=
        ucieDigital.io.chipFacingIo.mainbandRx.valid && rxSelUcie
      rxAQ.io.enq.bits := ucieDigital.io.chipFacingIo.mainbandRx.bits
      // sec 10.1.2 allows no back pressure in the receive direction, so
      // mainbandRx is Valid with no ready. The queue must absorb every beat, or
      // the beat is lost. Checked on the enqueue clock, rxDivClk.
      withClockAndReset(digitalClkRst.rxDivClk, digitalClkRst.rxDivRst) {
        assert(
          !rxAQ.io.enq.valid || rxAQ.io.enq.ready,
          "chipFacing RX queue overflowed: sec 10.1.2 forbids back pressure, so this beat is lost"
        )
      }
      rxAQ.io.enq_clock := digitalClkRst.rxDivClk
      rxAQ.io.enq_reset := digitalClkRst.rxDivRst
      rxAQ.io.deq_clock := childClock
      rxAQ.io.deq_reset := childReset
      rxAQ.io.deq.ready := selUcie

      // Sideband RX: like the mainband's ValidFramer, frames are taken as they
      // arrive. Credit flow keeps room in the A/D buffers for every frame the
      // partner is allowed to send.
      sbTl.io.rx.ready := true.B

      val framedBits = Mux(
        selSbTl,
        sbTl.io.rx.bits,
        Mux(
          selUcie,
          rxAQ.io.deq.bits.data,
          validFramer.io.digital.bits.asUInt
        )
      )
      val framedValid = Mux(
        selSbTl,
        sbTl.io.rx.valid,
        Mux(selUcie, rxAQ.io.deq.valid, validFramer.io.digital.valid)
      )

      val tlBits = framedBits(framedBits.getWidth - 1, 1)
      val rxIsD = framedBits.asUInt(0)
      val rxFrameA = tlBits.asTypeOf(new UcieTXA(creditBits))
      val rxFrameD = tlBits.asTypeOf(new UcieTXD(creditBits))
      val rxTlValid = Mux(rxIsD, rxFrameD.tl_valid, rxFrameA.tl_valid)
      rxABuffer.io.enq.bits := rxFrameA.tl
      rxDBuffer.io.enq.bits := rxFrameD.tl
      when(framedValid && rxTlValid) {
        when(rxIsD) {
          rxDBuffer.io.enq.valid := true.B
        }.otherwise {
          rxABuffer.io.enq.valid := true.B
        }
      }

      clientTl.a <> rxABuffer.io.deq.map(bits => {
        val tlBundleA = Wire(chiselTypeOf(clientTl.a.bits))
        tlBundleA.opcode := bits.opcode
        tlBundleA.param := bits.param
        tlBundleA.size := bits.size
        tlBundleA.address := bits.address
        tlBundleA.mask := bits.mask
        tlBundleA.data := bits.data
        tlBundleA.source := bits.source
        tlBundleA.corrupt := bits.corrupt
        tlBundleA
      })
      val rxD = rxDBuffer.io.deq.map(bits => {
        val tlBundleD = Wire(chiselTypeOf(managerPort.d.bits))
        tlBundleD.opcode := bits.opcode
        tlBundleD.param := bits.param
        tlBundleD.size := bits.size
        tlBundleD.data := bits.data
        tlBundleD.source := bits.source
        tlBundleD.sink := bits.sink
        tlBundleD.denied := bits.denied
        tlBundleD.corrupt := bits.corrupt
        tlBundleD
      })
      val managerD = params.managerBuffer(rxD)
      managerPort.d <> managerD
      dontTouch(managerPort.d.bits.opcode)

      // A TL frame as it goes on the lanes: data and valid from the queue,
      // the clock and track lanes running.
      val tlTxWord = Wire(new TxIO(params.numLanes))
      tlTxWord := txTlFifo.io.deq.bits
      tlTxWord.track := "h55555555".U
      tlTxWord.clkp := regs.module.io.test.txClkP
      tlTxWord.clkn := regs.module.io.test.txClkN

      // PhyTest and the TL path go through `TxClkGater`, which fills the gaps
      // between their queued words. An unselected queue is drained and dropped.
      val txGater = withClockAndReset(
        phy.io.clkRst.txDivClk,
        phy.io.clkRst.txDatapathRstSync.asAsyncReset
      ) { Module(new TxClkGater(params.numLanes)) }
      def queued(w: TxIO): TxQueueWord = {
        val q = Wire(new TxQueueWord(params.numLanes))
        q.word := w
        q.gapAfter := false.B
        q.continues := false.B
        q.first := false.B
        q
      }
      val txSelTestMb = !txSelMbTl && !txSelUcie
      txGater.io.in.valid :=
        Mux(txSelMbTl, txTlFifo.io.deq.valid, txTestFifo.io.deq.valid)
      txGater.io.in.bits :=
        Mux(txSelMbTl, queued(tlTxWord), txTestFifo.io.deq.bits)
      txTlFifo.io.deq.ready := !txSelMbTl || txGater.io.in.ready
      txTestFifo.io.deq.ready := !txSelTestMb || txGater.io.in.ready
      // `txClkGate` can change at any time, so it gets a synchronizer. The
      // rest are quasi-static registers.
      //
      // The synchronizer resets with its source, on the PHY test reset, so the
      // clock lanes are known when the TX clock first starts and a datapath
      // reset leaves the gate as set. That reset releases on the PHY test
      // clock, not `txDivClk`. This is safe, as `txClkGate` resets with it, so
      // every flop is 0 as it releases and none changes. Static timing needs
      // an exception for its recovery and removal checks.
      val testRegs = regs.module.io.test
      txGater.io.gate := withClockAndReset(
        phy.io.clkRst.txDivClk,
        phy.io.clkRst.phyTestRst.asAsyncReset
      ) {
        freechips.rocketchip.util.AsyncResetSynchronizerShiftReg(
          testRegs.txClkGate,
          2,
          0
        )
      }
      txGater.io.preamble := testRegs.txClkPreamble
      txGater.io.postamble := testRegs.txClkPostamble
      txGater.io.idlePackets := testRegs.txIdlePackets
      txGater.io.parkAlternate := testRegs.txClkParkAlternate
      txGater.io.clkP := testRegs.txClkP
      txGater.io.clkN := testRegs.txClkN
      // Between words: valid low, data lanes at zero, track as the path runs it.
      txGater.io.fill := 0.U.asTypeOf(txGater.io.fill)
      txGater.io.fill.track := Mux(
        txSelMbTl,
        "h55555555".U,
        Mux(
          testRegs.txTrackClk &&
            testRegs.txValidLaneSel =/= Phy
              .trackValidLaneSel(params.numLanes)
              .U,
          testRegs.txTrackWord,
          0.U
        )
      )
      regs.module.io.txTestFifoUnderflow := txGater.io.underflow

      // The UCIe controller skips the gater, since it makes its own clock and
      // idle words on txDivClk (`MainbandClockWaveform`).
      phyTxClean := Mux(
        txSelUcie,
        Mux(digiToPhyTx.valid, digiTxAsTxIo, 0.U.asTypeOf(phyTxClean)),
        txGater.io.out
      )
      // Or the clock lanes skip the queues and the gating altogether. The
      // words are held registers, so like the selects above they need no
      // synchronizer.
      when(regs.module.io.txClkDirect) {
        phyTxClean.clkp := regs.module.io.test.txClkP
        phyTxClean.clkn := regs.module.io.test.txClkN
      }

      val rxCreditValid =
        framedValid && Mux(rxIsD, rxFrameD.credit_valid, rxFrameA.credit_valid)

      val aCreditCounter = Module(
        new CreditCounter(params.creditCounterSize, params.tlBufferDepth)
      )
      aCreditCounter.io.used := managerA.fire
      aCreditCounter.io.ret.valid := rxCreditValid
      aCreditCounter.io.ret.bits :=
        Mux(rxIsD, rxFrameD.credit_a, rxFrameA.credit_a)
      aCreditCounter.io.mode := regs.module.io.creditFlowEnable
      aAvail := aCreditCounter.io.avail

      val dCreditCounter = Module(
        new CreditCounter(params.creditCounterSize, params.tlBufferDepth)
      )
      dCreditCounter.io.used := clientTl.d.fire
      dCreditCounter.io.ret.valid := rxCreditValid
      dCreditCounter.io.ret.bits :=
        Mux(rxIsD, rxFrameD.credit_d, rxFrameA.credit_d)
      dCreditCounter.io.mode := regs.module.io.creditFlowEnable
      dAvail := dCreditCounter.io.avail
    }
  }
}

trait CanHavePeripheryUcieTL { this: BaseSubsystem =>
  private val pbus = locateTLBusWrapper(PBUS)
  private val sbus = locateTLBusWrapper(SBUS)

  val uciephy = p(UcieTLKey) match {
    case Some(params) => {
      val uciephy =
        params.map(x =>
          LazyModule(
            new UcieTL(
              x,
              Seq(AddressSet(0x0, 0xffffL)),
              pbus.beatBytes,
              pbus.blockBytes
            )(p)
          )
        )

      lazy val uciephy_tlbus =
        params.map(x => locateTLBusWrapper(x.managerWhere))

      for (
        (((ucie, ucie_params), tlbus), n) <- uciephy
          .zip(params)
          .zip(uciephy_tlbus)
          .zipWithIndex
      ) {
        ucie.digitalClockNode := sbus.fixedClockNode
        pbus.coupleTo(s"uciephytest{$n}") {
          ucie.regNode := TLWidthWidget(pbus.beatBytes) := TLBuffer() :=
            TLFragmenter(pbus.beatBytes, pbus.blockBytes) := TLBuffer() := _
        }
      }
      Some(uciephy)
    }
    case None => None
  }
}

class UcieChipletLink(
    val params: UcieTLParams,
    val sys_params: OffchipSubsystemParams,
    val id: Int
)(implicit p: Parameters)
    extends ChipletLinkWrapper {
  // Follows the UcieTL naming: the wrapper wraps exactly one UcieTL, so it has
  // to split along with it.
  override lazy val desiredName = s"UcieChipletLink${params.moduleSuffix}"

  val ucie = LazyModule(
    new UcieTL(
      params,
      sys_params.managerRegion,
      sys_params.managerBeatBytes,
      sys_params.managerBlockBytes
    )(p)
  )
  val client_node = ucie.clientNode
  val manager_node = ucie.managerNode
  // The router attaches a bare `TLRegisterNode`, but UcieTL's register port
  // is a crossbar in front of three. Attach `regNode` to a control bus
  // yourself.
  val control_manager_node: Option[TLRegisterNode] = None
  val clock_node = Some(ucie.digitalClockNode)
  val top_IO = BundleBridgeSource(() =>
    new UcieBumpsIO(params.numLanes, params.hasTxDebugLane)
  )

  /** UcieTL's register port, synchronous to this link's clock. */
  def regNode: TLInwardNode = ucie.regNode

  override lazy val module = new UcieChipletLinkImpl(this)
}

class UcieChipletLinkImpl(outer: UcieChipletLink) extends LazyModuleImp(outer) {
  val io = outer.top_IO.out(0)._1
  outer.ucie.module.io <> io
}

class WithUcieTL(params: Seq[UcieTLParams])
    extends Config((site, here, up) => { case UcieTLKey =>
      Some(params)
    })

class WithUcieTLDefaultModels
    extends Config((site, here, up) => { case UcieTLKey =>
      up(UcieTLKey, site).map(u => u.map(_.copy(includeDefaultModels = true)))
    })

class RTLHarness(ucie: => UcieTL)(implicit p: Parameters) extends LazyModule {
  val clockNode = ClockSourceNode(Seq(ClockSourceParameters()))
  val node = TLClientNode(
    Seq(
      TLMasterPortParameters.v1(
        clients = Seq(
          TLMasterParameters.v1(
            name = "dummy-node"
          )
        )
      )
    )
  )
  val ucieTL = LazyModule(ucie)
  // Counterparts for the mainband ports. Reusing the UcieTL node parameters keeps the negotiated
  // edges identical to a direct `managerNode := clientNode` loopback.
  val mbClientNode = TLClientNode(ucieTL.clientNode.portParams)
  val mbManagerNode = TLManagerNode(ucieTL.managerNode.portParams)

  ucieTL.digitalClockNode := clockNode
  ucieTL.regNode := node
  ucieTL.managerNode := mbClientNode
  mbManagerNode := ucieTL.clientNode

  // Bring every diplomatic port out to the top level so that the logic behind them is not
  // optimized out of UcieTL.
  val io_reg = InModuleBody { node.makeIOs() }
  val io_mb_in = InModuleBody { mbClientNode.makeIOs() }
  val io_mb_out = InModuleBody { mbManagerNode.makeIOs() }

  lazy val module = new Impl
  class Impl extends LazyModuleImp(this) {
    ucieTL.module.io := DontCare
    dontTouch(ucieTL.module.io)
    for (o <- clockNode.out) {
      o._1.clock := clock
      o._1.reset := reset
    }
    val regmap = ucieTL.module.regmap
  }
}

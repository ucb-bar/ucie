package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import edu.berkeley.cs.uciedigital.logphy.DefaultTuner
import chisel3.util._
import freechips.rocketchip.prci._
import org.chipsalliance.cde.config.Parameters
import freechips.rocketchip.tilelink._
import edu.berkeley.cs.uciedigital.phy._
import edu.berkeley.cs.uciedigital.phytest._
import edu.berkeley.cs.uciedigital.top.{UcieDigitalTopParams}
import freechips.rocketchip.diplomacy.{SimpleDevice, AddressSet}
import org.chipsalliance.diplomacy._
import org.chipsalliance.diplomacy.lazymodule._
import edu.berkeley.cs.uciedigital.phy.macros.SbSerialIO
import edu.berkeley.cs.uciedigital.utils.Sync3
import freechips.rocketchip.util.AsyncQueue
import freechips.rocketchip.diplomacy.RegionType
import freechips.rocketchip.diplomacy.TransferSizes
import freechips.rocketchip.diplomacy.IdRange
import testchipip.soc.ChipletIO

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
  // The chip clock again, for the analog override registers: the identity
  // node above has one sink, the clock registers
  val analogRegsClockNode = ClockSourceNode(Seq(ClockSourceParameters()))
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
        // Out of reset this receiver asks its partner for a free-running
        // forwarded clock in ACTIVE (MBINIT.PARAM clock mode). In strobe mode
        // a TX parks the clock 16 UI after each burst, the spec's minimum,
        // but the RX tile hands a word over only 31 UI after it ends, and
        // everything after it, the aligner through the adapter, runs on the
        // same divided clock. A parked clock would leave each burst's tail
        // in that pipeline until the next burst, so a TileLink request
        // waiting for its own response never gets it. The spec's high park
        // also adds two edges, which move this RX's words 2 UI. Software
        // that knows its partner sends a longer postamble, which keeps the
        // edges (`remote_rx_postamble_words`), rewrites this field to allow
        // strobe (`set_strobe_in_active`).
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
  // Raw overrides of the analog macros' pins, on the chip clock like the
  // clock registers; see `UcieAnalogRegs`.
  val analogRegs =
    LazyModule(new UcieAnalogRegs(params, UcieTL.regBeatBytes))
  regs.clockNode := phyTestClockNode
  controller.clockNode := sidebandClockNode
  clkRegs.clockNode := digitalClockNode
  analogRegs.clockNode := analogRegsClockNode

  // The register port, synchronous to the chip clock, fanned out to all
  // four blocks. The PhyTest and controller blocks are each behind a
  // one-entry async queue, like the debug module's register port. The FIFO
  // fixer makes the port one FIFO domain, which a fragmenter in front of it
  // needs. The name node keeps it named `regs`.
  //
  // The source shrinker keeps the fixer small. The fixer keeps a flight bit
  // per source ID it sees. A fragmenter in front of the port presents every
  // bus source ID times its fragments as one in-order client. Behind a
  // control bus fragmenter that can be tens of thousands of flight bits.
  // Behind the shrinker the fixer tracks `UcieTL.regsInFlight`
  // IDs. It still sends requests to one block back to back, and holds a
  // request to another block until every response is in.
  private val regXbar = TLXbar()
  private val regXing = AsynchronousCrossing(depth = 1)
  regs.crossIn(regs.node)(ValName("phytest_regs"))(regXing) := regXbar
  controller.crossIn(controller.node)(ValName("controller_regs"))(regXing) :=
    regXbar
  clkRegs.node := regXbar
  analogRegs.node := regXbar
  val regNode: TLInwardNode =
    regXbar :=* TLFIFOFixer(TLFIFOFixer.all) :=*
      TLSourceShrinker(UcieTL.regsInFlight) :=* TLNameNode("regs")

  override lazy val module = new UcieTLImpl
  class UcieTLImpl extends LazyRawModuleImp(this) {
    childClock := digitalClockNode.in(0)._1.clock
    childReset := digitalClockNode.in(0)._1.reset
    analogRegsClockNode.out(0)._1.clock := digitalClockNode.in(0)._1.clock
    analogRegsClockNode.out(0)._1.reset := digitalClockNode.in(0)._1.reset
    override def provideImplicitClockToLazyChildren = true

    // Every block, at its own base, so generated collateral sees one map.
    val regmap = regs.module.regmap ++ controller.module.regmap ++
      clkRegs.module.regmap.map { case (off, fields) =>
        (off + UcieClkRegs.offset) -> fields
      } ++
      analogRegs.module.regmap.map { case (off, fields) =>
        (off + UcieAnalogRegs.offset) -> fields
      }
    val io = IO(new UcieBumpsIO(params.numLanes, params.hasTxDebugLane))

    // PHY
    val phy = Module(
      new Phy(
        params.numLanes,
        params.clkDistLayout,
        params.psijTrackerLane,
        params.hasPsijPll,
        params.dccCalImpl
      )(params.includeDefaultModels)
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
          hasTxDebugLane = params.hasTxDebugLane,
          dccCalImpl = params.dccCalImpl
        )(params.includeDefaultModels)
      )
    }
    io.debug <> test.io.bumps
    test.io.debug <> phy.io.debug
    phy.io.raw := analogRegs.module.io.phy
    test.io.raw := analogRegs.module.io.test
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
    phy.io.clkRst.pll8Cfg := clkRegs.module.io.pll8Cfg
    phy.io.clkRst.pll12Cfg := clkRegs.module.io.pll12Cfg
    phy.io.clkRst.pll8Dcoarse := clkRegs.module.io.pll8Dcoarse
    phy.io.clkRst.psij <> clkRegs.module.io.psij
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
      // Valid is on track only in LFSR mode (`txValidLaneSel`).
      txGater.io.fill := 0.U.asTypeOf(txGater.io.fill)
      txGater.io.fill.track := Mux(
        txSelMbTl,
        "h55555555".U,
        Mux(
          testRegs.txTrackClk &&
            !(testRegs.txTestMode === TxTestMode.lfsr &&
              testRegs.txValidLaneSel === Phy
                .trackValidLaneSel(params.numLanes)
                .U),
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

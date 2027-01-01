package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._

import org.scalatest.funspec.AnyFunSpec
import org.chipsalliance.diplomacy.lazymodule._
import org.chipsalliance.cde.config.Parameters
import freechips.rocketchip.prci._
import freechips.rocketchip.tilelink._
import freechips.rocketchip.diplomacy.AddressSet
import edu.berkeley.cs.chippy.{TLTester, TLTesterIO}
import edu.berkeley.cs.uciedigital.Utils
import edu.berkeley.cs.uciedigital.phy.{Phy, PhyBumpsIO}
import edu.berkeley.cs.uciedigital.phytest.PhyTest
import edu.berkeley.cs.uciedigital.config.{SidebandParams, UcieSettings}

/** One direction of the package between two dies: every TX bump of one die to
  * the same RX bump of the other, through a transport delay. An undriven bump
  * arrives as z, which the RX tile reads as its termination says. `clkPBroken`
  * holds the P clock lane low at the far end, as an open trace would.
  * `faultData` and `faultValid` invert bumps for as long as they are held, for
  * a glitch on the package.
  *
  * A stimulus can also set, by hierarchical reference, run-time variables that
  * are 0 unless set: `data_rj_ps` and `clk_rj_ps`, the rms of Gaussian random
  * jitter added to each edge of every data, valid and track bump and of the P
  * clock bump, drawn independently per lane and per edge; `clk_extra_ps`, extra
  * delay on the P clock bump alone, for a slow drift of the clock path against
  * the data paths; and `data_extra_ps` and `valid_extra_ps`, extra delay on the
  * data bumps and on the valid bump, for valid skewed against the data either
  * way.
  */
class DieToDieChannel(numLanes: Int, delayPs: Double)
    extends BlackBox
    with HasBlackBoxInline {
  val io = IO(new Bundle {
    val txData = Input(UInt(numLanes.W))
    val txValid = Input(Bool())
    val txTrack = Input(Bool())
    val txClkP = Input(Clock())
    val txClkN = Input(Clock())
    val sbTxClk = Input(Clock())
    val sbTxData = Input(Bool())
    val clkPBroken = Input(Bool())
    val faultData = Input(UInt(numLanes.W))
    val faultValid = Input(Bool())
    val rxData = Output(UInt(numLanes.W))
    val rxValid = Output(Bool())
    val rxTrack = Output(Bool())
    val rxClkP = Output(Clock())
    val rxClkN = Output(Clock())
    val sbRxClk = Output(Clock())
    val sbRxData = Output(Bool())
  })

  setInline(
    "DieToDieChannel.v",
    s"""`timescale 1ps/100fs
       |// One direction of the die-to-die package: a ${delayPs} ps transport
       |// delay on every bump, an optional open P clock trace, and bumps
       |// inverted while a fault is held.
       |module DieToDieChannel (
       |  input [${numLanes - 1}:0] txData,
       |  input txValid,
       |  input txTrack,
       |  input txClkP,
       |  input txClkN,
       |  input sbTxClk,
       |  input sbTxData,
       |  input clkPBroken,
       |  input [${numLanes - 1}:0] faultData,
       |  input faultValid,
       |  output reg [${numLanes - 1}:0] rxData,
       |  output reg rxValid,
       |  output reg rxTrack,
       |  output reg rxClkP,
       |  output reg rxClkN,
       |  output reg sbRxClk,
       |  output reg sbRxData
       |);
       |  initial begin
       |    rxData = 0;
       |    rxValid = 0;
       |    rxTrack = 0;
       |    rxClkP = 0;
       |    rxClkN = 0;
       |    sbRxClk = 0;
       |    sbRxData = 0;
       |  end
       |  // Run-time jitter and drift (see the Scala doc), 0 until a stimulus
       |  // sets them. Each lane draws its jitter from its own seed, so lanes
       |  // are independent; lane ${numLanes} is valid, ${numLanes + 1} track.
       |  real data_rj_ps = 0.0;
       |  real clk_rj_ps = 0.0;
       |  real clk_extra_ps = 0.0;
       |  real data_extra_ps = 0.0;
       |  real valid_extra_ps = 0.0;
       |  integer seed [${numLanes + 3}];
       |  initial for (int i = 0; i < ${numLanes + 3}; i++) seed[i] = 7919 * (i + 1);
       |  function automatic real jittered(input integer lane, input real rj_ps);
       |    real d;
       |    d = ${delayPs};
       |    if (rj_ps > 0.0) d = d + rj_ps * $$dist_normal(seed[lane], 0, 1000000) / 1.0e6;
       |    return d < 0.0 ? 0.0 : d;
       |  endfunction
       |  // A fault inverts its bump; a bump without one passes through as it
       |  // is, z included (z ^ 0 is x, and the RX tile reads z as the
       |  // termination says but x as x). One process per lane, so a lane is
       |  // rescheduled only by its own edges.
       |  for (genvar i = 0; i < ${numLanes}; i++) begin : lane
       |    always @(txData[i] or faultData[i])
       |      rxData[i] <= #(jittered(i, data_rj_ps) + data_extra_ps) faultData[i] ? ~txData[i] : txData[i];
       |  end
       |  always @(txValid or faultValid)
       |    rxValid <= #(jittered(${numLanes}, data_rj_ps) + valid_extra_ps) faultValid ? ~txValid : txValid;
       |  always @(txTrack) rxTrack <= #(jittered(${numLanes + 1}, data_rj_ps)) txTrack;
       |  // The P clock bump likewise passes z, unless its trace is open.
       |  always @(txClkP or clkPBroken)
       |    rxClkP <= #(jittered(${numLanes + 2}, clk_rj_ps) + clk_extra_ps) clkPBroken ? 1'b0 : txClkP;
       |  always @(txClkN) rxClkN <= #(${delayPs}) txClkN;
       |  always @(sbTxClk) sbRxClk <= #(${delayPs}) sbTxClk;
       |  always @(sbTxData) sbRxData <= #(${delayPs}) sbTxData;
       |endmodule
       |""".stripMargin
  )

  def connect(from: PhyBumpsIO, to: PhyBumpsIO): Unit = {
    io.txData := from.txData.asUInt
    io.txValid := from.txValid
    io.txTrack := from.txTrack
    io.txClkP := from.txClkP
    io.txClkN := from.txClkN
    io.sbTxClk := from.sbTxClk
    io.sbTxData := from.sbTxData
    to.rxData := io.rxData.asTypeOf(to.rxData)
    to.rxValid := io.rxValid
    to.rxTrack := io.rxTrack
    to.rxClkP := io.rxClkP
    to.rxClkN := io.rxClkN
    to.sbRxClk := io.sbRxClk
    to.sbRxData := io.sbRxData
  }
}

/** Two dies, each a `UcieTL` with its own register and mainband testers, facing
  * each other across two [[DieToDieChannel]]s. Each die has its own PHY clock
  * inputs (bypass, digital bypass, sideband bypass, reference), so a stimulus
  * can give die B a different phase or rate, as two chiplets with their own
  * references have; die B also has its own chip reset. The chip clock is shared
  * unless `splitChipClocks` gives die B its own (`clockB`), as two chips with
  * their own clock pins have: then all of die B's chip domain, its testers and
  * RAM included, runs on it. No crossing joins the two dies' chip clocks, only
  * each die's PHY clocks to the partner's. `sidebandParams` builds both
  * controllers with that sideband timing in place of `UcieTLParams.sim`'s.
  * `writeBurst` puts a stream of writes beside die A's manager tester (see
  * [[TwoDieWriteBurst]]).
  */
class TwoDieTestHarness(
    channelDelayPs: Double,
    psij: Boolean = false,
    sidebandParams: Option[SidebandParams] = None,
    splitChipClocks: Boolean = false,
    writeBurst: Option[TwoDieWriteBurst] = None,
    queueDepth: Option[Int] = None
)(implicit
    p: Parameters,
    includeDefaultModels: Boolean = true
) extends LazyModule {

  class Die(
      name: String,
      ownClock: Boolean = false,
      writeBurst: Option[TwoDieWriteBurst] = None
  ) {
    val clockNode = ClockSourceNode(Seq(ClockSourceParameters()))
    val tltReg = LazyModule(
      new TLTester(TestHarness.tltParams, TestHarness.beatBytes)
    ).suggestName(s"${name}_tltReg")
    val tltMb = LazyModule(
      new TLTester(TestHarness.tltParams, TestHarness.beatBytes)
    ).suggestName(s"${name}_tltMb")
    val tlRam = LazyModule(
      new TLRAM(
        AddressSet(0x0, 0xffffL),
        beatBytes = TestHarness.beatBytes,
        cacheable = false
      )
    ).suggestName(s"${name}_tlRam")
    val ucieTL = LazyModule(
      new UcieTL(
        UcieTLParams(
          includeDefaultModels = includeDefaultModels,
          sim = sidebandParams.isEmpty,
          sidebandParams =
            sidebandParams.getOrElse(UcieSettings().sidebandParams),
          maxInflight = 1,
          psijTrackerLane = Option.when(psij)(4),
          queueParams = queueDepth.fold(UcieTLParams().queueParams)(d =>
            UcieTLParams().queueParams.copy(depth = d)
          )
        ),
        Seq(AddressSet(0x0, 0xffffL)),
        TestHarness.beatBytes,
        TestHarness.beatBytes
      )
    ).suggestName(s"${name}_ucieTL")
    val burst = writeBurst.map { b =>
      LazyModule(
        new UcieTLTrafficDriver(
          s"${name}_burst",
          b.requests(TestHarness.beatBytes),
          b.sources,
          TestHarness.beatBytes,
          pausable = true
        )
      ).suggestName(s"${name}_burst")
    }

    // The harness's TileLink monitors run on its own clock, die A's, so a die
    // on its own clock binds its ports without them. `UcieTL` still monitors
    // its own nodes.
    private def bind(body: Parameters => Unit): Unit =
      if (ownClock) org.chipsalliance.diplomacy.DisableMonitors(body)
      else body(p)

    ucieTL.digitalClockNode := clockNode
    bind { implicit p =>
      ucieTL.regNode := tltReg.node
      tlRam.node := ucieTL.clientNode
      burst match {
        case None => ucieTL.managerNode := tltMb.node
        case Some(b) =>
          val xbar = TLXbar()
          xbar := tltMb.node
          xbar := b.node
          ucieTL.managerNode := xbar
      }
    }
  }

  val dieA = new Die("dieA", writeBurst = writeBurst)
  val dieB = new Die("dieB", ownClock = splitChipClocks)

  lazy val module = new Impl
  class Impl extends LazyModuleImp(this) {
    val io = IO(new Bundle {
      val ucieBypassClock = Input(Clock())
      val ucieDigitalBypassClock = Input(Clock())
      val ucieSidebandBypassClock = Input(Clock())
      val ucieRefClock = Input(Clock())
      // Die B's PHY clocks and its chip reset.
      val ucieBypassClockB = Input(Clock())
      val ucieDigitalBypassClockB = Input(Clock())
      val ucieSidebandBypassClockB = Input(Clock())
      val ucieRefClockB = Input(Clock())
      val resetB = Input(Bool())
      val regA = new TLTesterIO(TestHarness.tltParams)
      val mbA = new TLTesterIO(TestHarness.tltParams)
      val regB = new TLTesterIO(TestHarness.tltParams)
      val mbB = new TLTesterIO(TestHarness.tltParams)
      // Opens die A's P clock lane to die B.
      val clkPBrokenAtoB = Input(Bool())
      // Inverts die A's data or valid bumps at die B while held.
      val faultDataAtoB = Input(UInt(dieA.ucieTL.module.io.phy.txData.length.W))
      val faultValidAtoB = Input(Bool())
      // Each forwarded clock as it reaches the far die's bump.
      val fwdClkAtoB = Output(Clock())
      val fwdClkBtoA = Output(Clock())
      // Die B's chip clock, with `splitChipClocks`.
      val clockB = Input(Clock())
      // Die A's write stream, with `writeBurst`: run (it starts on the first
      // rise and pauses while low), every response in, responses so far,
      // whether one was wrong, and the first that was.
      val burstStartA = Input(Bool())
      val burstDoneA = Output(Bool())
      val burstResponsesA = Output(UInt(32.W))
      val burstErrorA = Output(Bool())
      val burstErrorReqA = Output(UInt(32.W))
    })

    for (o <- dieA.clockNode.out) {
      o._1.clock := clock
      o._1.reset := reset
    }
    val clockB = if (splitChipClocks) io.clockB else clock
    for (o <- dieB.clockNode.out) {
      o._1.clock := clockB
      o._1.reset := io.resetB
    }
    // Die B's testers and RAM sit in its chip domain, reset with it.
    if (splitChipClocks)
      for (m <- Seq(dieB.tltReg.module, dieB.tltMb.module, dieB.tlRam.module)) {
        m.clock := io.clockB
        m.reset := io.resetB
      }
    dieA.burst match {
      case Some(b) =>
        b.module.io.start := io.burstStartA
        b.module.io.pause.get := !io.burstStartA
        b.module.io.dReady := true.B
        io.burstDoneA := b.module.io.finished
        io.burstResponsesA := b.module.io.responses
        io.burstErrorA := b.module.io.error
        io.burstErrorReqA := b.module.io.errorReq
      case None =>
        io.burstDoneA := false.B
        io.burstResponsesA := 0.U
        io.burstErrorA := false.B
        io.burstErrorReqA := 0.U
    }
    io.regA <> dieA.tltReg.module.io
    io.mbA <> dieA.tltMb.module.io
    io.regB <> dieB.tltReg.module.io
    io.mbB <> dieB.tltMb.module.io

    val phyA = dieA.ucieTL.module.io.phy
    val phyB = dieB.ucieTL.module.io.phy
    phyA.bypassClk := io.ucieBypassClock
    phyA.digitalBypassClk := io.ucieDigitalBypassClock
    phyA.sidebandBypassClk := io.ucieSidebandBypassClock
    phyA.refClk := io.ucieRefClock
    phyB.bypassClk := io.ucieBypassClockB
    phyB.digitalBypassClk := io.ucieDigitalBypassClockB
    phyB.sidebandBypassClk := io.ucieSidebandBypassClockB
    phyB.refClk := io.ucieRefClockB

    val numLanes = phyA.txData.length
    val aToB = Module(new DieToDieChannel(numLanes, channelDelayPs))
    aToB.suggestName("channelAtoB")
    aToB.connect(phyA, phyB)
    aToB.io.clkPBroken := io.clkPBrokenAtoB
    aToB.io.faultData := io.faultDataAtoB
    aToB.io.faultValid := io.faultValidAtoB
    val bToA = Module(new DieToDieChannel(numLanes, channelDelayPs))
    bToA.suggestName("channelBtoA")
    bToA.connect(phyB, phyA)
    bToA.io.clkPBroken := false.B
    bToA.io.faultData := 0.U
    bToA.io.faultValid := false.B

    io.fwdClkAtoB := phyB.rxClkP
    io.fwdClkBtoA := phyA.rxClkP
  }
}

/** `writes` one-beat writes from die A into die B's RAM with up to `sources`
  * outstanding, then the same words read back, as a DMA engine or several cores
  * storing to the partner would load the link. Word i sits at byte 8i and holds
  * `tag` plus i.
  */
case class TwoDieWriteBurst(
    writes: Int = 512,
    sources: Int = 128,
    tag: BigInt = BigInt("5a5a000000000000", 16)
) {
  def requests(beatBytes: Int): Seq[UcieTLRequest] =
    Seq.tabulate(writes)(i =>
      UcieTLRequest(i * beatBytes, isWrite = true, data = tag + i)
    ) ++ Seq.tabulate(writes)(i =>
      UcieTLRequest(i * beatBytes, isWrite = false, data = tag + i)
    )
}

/** A stimulus for [[TwoDieTestHarness]], in SystemVerilog. Each die gets a
  * module of its own holding its register drivers (`regDrv`, `mbDrv`) and every
  * `Codegen` sequence, so the stimulus calls `dieA.setup_ucie()` or
  * `dieB.run_lfsr(n)` exactly as single-die drivers call them.
  */
abstract class TwoDieTestDriver extends TestDriver {
  def timeoutCycles: Int = 1000000

  /** Half period of the analog bypass clock, in ps: 62.5 is 8 GHz, 16 GT/s
    * undivided.
    */
  def bypassHalfPeriodPs: Double = 62.5

  /** Half period of the PLL reference, in ps: 5000 is 100 MHz. Both dies share
    * the reference (UCIe sec 5.1.1).
    */
  def refHalfPeriodPs: Double = 5000.0

  /** Half period of the PHY test clock's bypass pin, in ps: 625 is 800 MHz. */
  def digitalBypassHalfPeriodPs: Double = 625.0

  /** How long after die A's clocks die B's start, in ps: a phase offset. The
    * two dies share a reference clock (UCIe sec 5.1.1), so the offset holds.
    */
  def dieBPhasePs: Double = 0.0

  /** The closest, in ps, a sample may come to a change on its pad, in either
    * half of the divide-by-4 uncertainty: REPAIRCLK's on this die's own TX
    * clock, and the data lanes' on the forwarded clock (see [[SampleCheck]]). A
    * sample near the partner's edges resolves either way on silicon, so each
    * test must place its sampling point away from them.
    */
  def sampleFloorPs: Double = 20.0

  /** Half period of die B's own chip clock, in ps, or none for die A's (1000,
    * 500 MHz). Two chips each take their chip clock from a pin, so a board can
    * run them at different rates.
    */
  def chipBHalfPeriodPs: Option[Double] = None

  /** A stream of writes from die A into die B's RAM, which runs while
    * `burstStartA` is high.
    */
  def writeBurstA: Option[TwoDieWriteBurst] = None

  /** Whether the PLL reference runs. Without it the pin is held low on both
    * dies, as on a board whose reference is missing or with both PLLs dead:
    * only the bypass pins clock the chips.
    */
  def refClockRunning: Boolean = true

  /** Whether the board drives the three bypass clock pins (the main clock's,
    * the PHY test clock's and the sideband clock's). Without them each pin is
    * held low on both dies, and the PLLs are the only clocks.
    */
  def bypassClocksDriven: Boolean = true

  /** Whether the sideband bypass pin runs on both dies. Held low, there is no
    * sideband clock (the PLLs' sideband dividers aside), so the UCIe controller
    * never leaves reset and nothing may touch its window.
    */
  def sidebandBypassRunning: Boolean = true

  /** Half period of die B's PHY test clock bypass pin, in ps: die A's unless a
    * board gives each chip its own generator.
    */
  def digitalBypassHalfPeriodPsB: Double = digitalBypassHalfPeriodPs

  /** Every mainband queue's depth on both dies, or `UcieTLParams`' default. */
  def queueDepth: Option[Int] = None

  /** When each pin starts toggling on both dies, in ps from time zero, by pin:
    * "bypass", "digital", "sideband" or "ref". Until then the pin is held low,
    * as on a board whose generator starts late, so the domains it clocks keep
    * their power-up state through the chip reset. Unlisted pins start at zero.
    */
  def clockStartPs: Map[String, Double] = Map.empty

  val tltRegA = IO(Flipped(new TLTesterIO(TestHarness.tltParams)))
  val tltMbA = IO(Flipped(new TLTesterIO(TestHarness.tltParams)))
  val tltRegB = IO(Flipped(new TLTesterIO(TestHarness.tltParams)))
  val tltMbB = IO(Flipped(new TLTesterIO(TestHarness.tltParams)))
  val ucieBypassClockB = IO(Output(Clock()))
  val ucieDigitalBypassClockB = IO(Output(Clock()))
  val ucieSidebandBypassClockB = IO(Output(Clock()))
  val ucieRefClockB = IO(Output(Clock()))
  val resetB = IO(Output(Bool()))
  val clkPBrokenAtoB = IO(Output(Bool()))
  val faultDataAtoB = IO(Output(UInt(UcieTLParams().numLanes.W)))
  val faultValidAtoB = IO(Output(Bool()))
  val fwdClkAtoB = IO(Input(Clock()))
  val fwdClkBtoA = IO(Input(Clock()))
  val digitalClockB = IO(Output(Clock()))
  val burstStartA = IO(Output(Bool()))
  val burstDoneA = IO(Input(Bool()))
  val burstResponsesA = IO(Input(UInt(32.W)))
  val burstErrorA = IO(Input(Bool()))
  val burstErrorReqA = IO(Input(UInt(32.W)))

  val codegen = new Codegen(new SystemVerilogFormatter)

  /** Die B's version of a clock with half period `halfPs`: die A's, started
    * `dieBPhasePs` later.
    */
  private def dieBClock(
      name: String,
      halfPs: String,
      held: Boolean = false,
      startPs: Double = 0.0
  ): String =
    if (held) s"  initial $name = 1'b0;"
    else
      s"""  initial begin
       |    $name = 1'b0;
       |    #(${dieBPhasePs + startPs});
       |    forever #($halfPs) $name = ~$name;
       |  end""".stripMargin

  /** Die A's clock: toggles every `halfPs`, from `startPs`, unless `held` low.
    */
  private def dieAClock(
      name: String,
      halfPs: String,
      held: Boolean,
      startPs: Double = 0.0
  ): String =
    if (held) s"// $name held low"
    else if (startPs == 0.0) s"always #($halfPs) $name = ~$name;"
    else s"initial begin #($startPs); forever #($halfPs) $name = ~$name; end"

  private def startPs(pin: String): Double = clockStartPs.getOrElse(pin, 0.0)

  /** Whether the sideband bypass pins run. */
  private def sbClockRunning: Boolean =
    bypassClocksDriven && sidebandBypassRunning

  private def busPorts(bus: String): String =
    s"""  output reg [63:0] ${bus}_req_bits_addr,
       |  output reg [63:0] ${bus}_req_bits_data,
       |  output reg ${bus}_req_bits_is_write,
       |  output reg ${bus}_req_valid,
       |  input ${bus}_req_ready,
       |  input [63:0] ${bus}_resp_bits_data,
       |  input ${bus}_resp_valid,
       |  output reg ${bus}_resp_ready""".stripMargin

  private def busIntf(bus: String): String =
    s"""  tltBus ${bus}(
       |    .req_bits_addr(${bus}_req_bits_addr),
       |    .req_bits_data(${bus}_req_bits_data),
       |    .req_bits_is_write(${bus}_req_bits_is_write),
       |    .req_valid(${bus}_req_valid),
       |    .req_ready(${bus}_req_ready),
       |    .resp_bits_data(${bus}_resp_bits_data),
       |    .resp_valid(${bus}_resp_valid),
       |    .resp_ready(${bus}_resp_ready)
       |  );""".stripMargin

  /** Emits this driver. `dieItems` goes into each die's module, next to the
    * `Codegen` sequences, so its tasks run on that die. `topItems` goes at the
    * top module's scope, for tasks that drive both dies. `body` runs once after
    * reset, in the top module.
    */
  def setStimulus(
      name: String,
      body: String,
      dieItems: String = "",
      topItems: String = ""
  ) =
    setInline(
      s"${name}.sv",
      s"""
${SVTestbench.header(codegen)}

${SVTestbench.macros}

// One die's register drivers and sequences. The clock keeps the top
// module's name, which the sequences wait on.
module ${name}_die(input digitalClock, tltBus regIntf, tltBus mbIntf);
  TLTDriver regDrv(.clock(digitalClock), .intf(regIntf));
  TLTDriver mbDrv(.clock(digitalClock), .intf(mbIntf));
${Codegen.indent(codegen.formatFns())}
${Codegen.indent(dieItems)}
endmodule

module ${name}(
  output reg digitalClock,
  output reg ucieBypassClock,
  output reg ucieDigitalBypassClock,
  output reg ucieSidebandBypassClock,
  output reg ucieRefClock,
  output reg ucieBypassClockB,
  output reg ucieDigitalBypassClockB,
  output reg ucieSidebandBypassClockB,
  output reg ucieRefClockB,
  output reg reset,
  output reg resetB,
  output reg clkPBrokenAtoB,
  output reg [${UcieTLParams().numLanes - 1}:0] faultDataAtoB,
  output reg faultValidAtoB,
  input fwdClkAtoB,
  input fwdClkBtoA,
  output reg digitalClockB,
  output reg burstStartA,
  input burstDoneA,
  input [31:0] burstResponsesA,
  input burstErrorA,
  input [31:0] burstErrorReqA,
${busPorts("tltRegA")},
${busPorts("tltMbA")},
${busPorts("tltRegB")},
${busPorts("tltMbB")}
);
${busIntf("tltRegA")}
${busIntf("tltMbA")}
${busIntf("tltRegB")}
${busIntf("tltMbB")}
  ${name}_die dieA(.digitalClock(digitalClock), .regIntf(tltRegA), .mbIntf(tltMbA));
  ${name}_die dieB(.digitalClock(${
          if (chipBHalfPeriodPs.isDefined) "digitalClockB" else "digitalClock"
        }), .regIntf(tltRegB), .mbIntf(tltMbB));
  // The sampling checks first, since a stimulus may hold them.
${Codegen.indent(
          RepairSampleCheck.items(
            Seq("A", "B").flatMap { die =>
              val phy = s"TwoDieSimTop.harness.die${die}_ucieTL.phy"
              Seq(
                (s"$die P clock", phy, RepairSampleCheck.clkPTile),
                (s"$die track", phy, RepairSampleCheck.trackTile)
              )
            },
            sampleFloorPs
          )
        )}
${Codegen.indent(
          DataSampleCheck.items(
            Seq("A", "B").flatMap { die =>
              val phy = s"TwoDieSimTop.harness.die${die}_ucieTL.phy"
              Seq(
                (s"$die valid", phy, DataSampleCheck.validTile),
                (s"$die data 0", phy, DataSampleCheck.data0Tile)
              )
            },
            sampleFloorPs
          )
        )}
${Codegen.indent(topItems)}

  initial digitalClock = 1'b0;
  initial ucieBypassClock = 1'b0;
  initial ucieDigitalBypassClock = 1'b0;
  initial ucieSidebandBypassClock = 1'b0;
  initial ucieRefClock = 1'b0;
  initial clkPBrokenAtoB = 1'b0;
  initial faultDataAtoB = '0;
  initial faultValidAtoB = 1'b0;
  initial burstStartA = 1'b0;
  always #1000 digitalClock = ~digitalClock;
  // Die B's chip clock, ${chipBHalfPeriodPs.fold(
          "unused: die B runs on die A's"
        )(h => s"${1e6 / (2 * h)} MHz")}.
  initial digitalClockB = 1'b0;
  always #${chipBHalfPeriodPs.getOrElse(1000.0)} digitalClockB = ~digitalClockB;
${
          if (bypassClocksDriven)
            s"""  // Die A's analog bypass: the main clock it divides. 8 GHz unless the driver
  // says otherwise.
  ${dieAClock(
                "ucieBypassClock",
                bypassHalfPeriodPs.toString,
                false,
                startPs("bypass")
              )}"""
          else "  // No bypass clocks: the three pins stay low on both dies."
        }
  // Each die's PHY test clock bypass pin, whose half period a stimulus may
  // change while it runs, as the lab turns a generator's frequency.
  real dig_half_ps_a = ${digitalBypassHalfPeriodPs};
  real dig_half_ps_b = ${digitalBypassHalfPeriodPsB};
  ${dieAClock(
          "ucieDigitalBypassClock",
          "dig_half_ps_a",
          !bypassClocksDriven,
          startPs("digital")
        )}
  ${dieAClock(
          "ucieSidebandBypassClock",
          "625.0",
          !sbClockRunning,
          startPs("sideband")
        )}
  ${dieAClock(
          "ucieRefClock",
          refHalfPeriodPs.toString,
          !refClockRunning,
          startPs("ref")
        )}
  // Die B's clocks: the same, ${
          if (dieBPhasePs == 0.0) "in step with die A's"
          else s"$dieBPhasePs ps behind die A's"
        }.
${dieBClock(
          "ucieBypassClockB",
          bypassHalfPeriodPs.toString,
          !bypassClocksDriven,
          startPs("bypass")
        )}
${dieBClock(
          "ucieDigitalBypassClockB",
          "dig_half_ps_b",
          !bypassClocksDriven,
          startPs("digital")
        )}
${dieBClock(
          "ucieSidebandBypassClockB",
          "625.0",
          !sbClockRunning,
          startPs("sideband")
        )}
${dieBClock(
          "ucieRefClockB",
          refHalfPeriodPs.toString,
          !refClockRunning,
          startPs("ref")
        )}


  initial begin
    repeat(${timeoutCycles}) @(posedge digitalClock);
    $$fatal(1, "Timeout");
  end

  initial begin
`ifdef FSDB
    begin
      string fsdbfile;
      if (!$$value$$plusargs("fsdbfile=%s", fsdbfile)) fsdbfile = "waveform.fsdb";
      $$fsdbDumpfile(fsdbfile);
      $$fsdbDumpvars(0, TwoDieSimTop, "+all");
    end
`endif
    reset = 1'b1;
    resetB = 1'b1;
    repeat(5) @(posedge digitalClock);
    reset = 1'b0;${
          if (chipBHalfPeriodPs.isDefined)
            """
    // Off an edge of die B's own clock
    @(negedge digitalClockB);"""
          else ""
        }
    resetB = 1'b0;
    repeat(5) @(posedge digitalClock);
${Codegen.indent(body, n = 2)}
    check_repair_sampling();
    check_data_sampling();
    $$display("TEST PASSED");
    $$finish;
  end
endmodule
          """.trim
    )
}

/** Where a receiver's samples land in the UI, over the windows a condition
  * picks, for [[RepairSampleCheck]] and [[DataSampleCheck]].
  *
  * Per lane (`label`, the die's `Phy` instance, its tile under that): the
  * closest any comparator clock edge comes after a change on its pad and before
  * one. A change counts only between driven levels: a serializer makes those on
  * its UI grid, and a lane its owner turns off goes to z whenever its state
  * machine says. The UI is half this die's TX clock period, its shortest in the
  * window, so a gated clock's gaps do not count.
  *
  * The main clock dividers have no reset, so a TX clock and its quadrature
  * clock are related only to within a whole main clock period. Divided by 4 (4
  * GT/s off 8 GHz) that is half a UI, and the next power-up or rate change can
  * put every sample half a UI from where this one did. So at a division of 4 a
  * window also counts what its samples would see moved by half a UI, and its
  * margin is the worse of the two (divided by 1 or 2 the period is a whole
  * number of UI and moves nothing). A window ends when the condition drops or
  * the division changes. Each is reported as it ends, and `check_<prefix>()`
  * fails if any window's margin is under `floorPs` (an absolute time, since the
  * aperture, jitter and drift it covers are) or, in a short UI, a quarter of
  * the period the samples are sure of (a UI, or half a UI divided by 4),
  * whichever is less. A test that injects a fault on a pad sets `<prefix>_hold`
  * around it: the fault's edges are off the partner's UI grid, so they say
  * nothing about where the samples sit.
  */
object SampleCheck {
  def items(
      prefix: String,
      title: String,
      lanes: Seq[(String, String, String)],
      floorPs: Double,
      window: String => String
  ): String = {
    val n = lanes.length
    val p = prefix
    val monitors = lanes.zipWithIndex.map { case ((label, phy, tile), i) =>
      val win = window(phy)
      val tile0 = s"$phy.clkTile"
      s"""realtime ${p}_clk_$i = -1.0e9, ${p}_chg_$i = -1.0e9, ${p}_tx_$i = -1.0e9;
         |realtime ${p}_wa_$i = 1.0e9, ${p}_wb_$i = 1.0e9, ${p}_wt_$i = 1.0e9;
         |int ${p}_wn_$i = 0;
         |bit ${p}_div4_$i = 1'b0;
         |logic ${p}_pad_$i = 1'bz;
         |// Folds the window just ended into the totals, and reports it.
         |task automatic ${p}_fold_$i();
         |  if (${p}_wa_$i < 1.0e9 && ${p}_wb_$i < 1.0e9 && ${p}_wt_$i < 1.0e9) begin
         |    realtime m, ui, lim;
         |    ui = ${p}_wt_$i / 2.0;
         |    ${p}_margin(${p}_wa_$i, ${p}_wb_$i, ui, ${p}_div4_$i, m);
         |    lim = (${p}_div4_$i ? ui / 2.0 : ui) / 4.0;
         |    if (lim > $floorPs) lim = $floorPs;
         |    $$display("  %0.3f us: $title window %0d, $label lane: %0.1f ps after a pad edge, %0.1f ps before one, UI %0.1f ps%s; margin %0.1f ps of %0.1f%s",
         |              $$realtime / 1e6, ${p}_wn_$i, ${p}_wa_$i, ${p}_wb_$i, ui,
         |              ${p}_div4_$i ? " (divided by 4)" : "", m, lim, m < lim ? " TOO CLOSE" : "");
         |    if (m < lim) ${p}_fails[$i]++;
         |    if (m < ${p}_margin_ps[$i]) ${p}_margin_ps[$i] = m;
         |    ${p}_wn_$i++;
         |  end
         |  ${p}_wa_$i = 1.0e9;
         |  ${p}_wb_$i = 1.0e9;
         |  ${p}_wt_$i = 1.0e9;
         |endtask
         |task automatic ${p}_start_$i();
         |  ${p}_clk_$i = -1.0e9;
         |  ${p}_chg_$i = -1.0e9;
         |  ${p}_tx_$i = -1.0e9;
         |  ${p}_div4_$i = $tile0.TxClkDiv == 2'd2;
         |endtask
         |always @(posedge $win) ${p}_start_$i();
         |always @(negedge $win) ${p}_fold_$i();
         |always @($tile0.TxClkDiv) if ($win) begin
         |  ${p}_fold_$i();
         |  ${p}_start_$i();
         |end
         |always @(posedge $tile0.TxClk) if ($win) begin
         |  if ($$realtime - ${p}_tx_$i < ${p}_wt_$i) ${p}_wt_$i = $$realtime - ${p}_tx_$i;
         |  ${p}_tx_$i = $$realtime;
         |end
         |always @(negedge ${p}_hold) ${p}_chg_$i = -1.0e9;
         |always @($phy.$tile.clk) if ($win && !${p}_hold) begin
         |  if ($$realtime - ${p}_chg_$i < ${p}_wa_$i) ${p}_wa_$i = $$realtime - ${p}_chg_$i;
         |  ${p}_clk_$i = $$realtime;
         |end
         |always @($phy.$tile.D2D_RX) begin
         |  if ($win && !${p}_hold && !$$isunknown(${p}_pad_$i) && !$$isunknown($phy.$tile.D2D_RX)) begin
         |    if ($$realtime - ${p}_clk_$i < ${p}_wb_$i) ${p}_wb_$i = $$realtime - ${p}_clk_$i;
         |    ${p}_chg_$i = $$realtime;
         |  end
         |  ${p}_pad_$i = $phy.$tile.D2D_RX;
         |end""".stripMargin
    }
    val labels = lanes.map(l => "\"" + l._1 + "\"").mkString(", ")
    val folds = (0 until n).map(i => s"  ${p}_fold_$i();").mkString("\n")
    s"""// $title sampling: see `SampleCheck`.
       |realtime ${p}_margin_ps[$n] = '{default: 1.0e9};
       |int ${p}_fails[$n] = '{default: 0};
       |// Set around an injected fault; see `SampleCheck`.
       |bit ${p}_hold = 1'b0;
       |// The margin of samples that land `a` after an edge at the earliest and
       |// `b` before one at the latest, in UI `ui`: their distance to the
       |// nearest edge, and divided by 4 the same for the samples moved half a
       |// UI, whichever is less.
       |task automatic ${p}_margin(input realtime a, b, ui, input bit div4, output realtime m);
       |  m = a < b ? a : b;
       |  if (div4) begin
       |    realtime lo, hi;
       |    lo = a + ui / 2.0;
       |    hi = ui - b + ui / 2.0;
       |    if (lo >= ui) lo = lo - ui;
       |    if (hi >= ui) hi = hi - ui;
       |    // Samples that all land at one point give lo = hi, give or take rounding
       |    if (lo > hi + 0.5) m = 0.0;
       |    else begin
       |      if (lo < m) m = lo;
       |      if (ui - hi < m) m = ui - hi;
       |    end
       |  end
       |endtask
       |${monitors.mkString("\n")}
       |task automatic check_$p();
       |  string lane[$n] = '{$labels};
       |  int bad = 0;
       |$folds
       |  for (int i = 0; i < $n; i++)
       |    if (${p}_margin_ps[i] < 1.0e9) begin
       |      $$display("$title sampling, %s lane: worst margin %0.1f ps, %0d windows too close",
       |                lane[i], ${p}_margin_ps[i], ${p}_fails[i]);
       |      if (${p}_fails[i] != 0) bad++;
       |    end
       |  if (bad != 0)
       |    $$fatal(1, "$title sampled %0d lanes too close to an edge", bad);
       |endtask""".stripMargin
  }
}

/** MBINIT.REPAIRCLK's samples. While a die's RX runs on its own TX clock
  * (`rxClkFromTxQ`, gate open), the P clock and track lanes sample the
  * partner's patterns on that clock, so the dies' clock offset and the channel
  * place the samples in each UI. A sample near the partner's edges resolves
  * either way on silicon. See [[SampleCheck]]; the check is
  * `check_repair_sampling()`.
  */
object RepairSampleCheck {

  /** The P clock lane's samplers: the data tile inside `RX_CKP`. */
  val clkPTile = "rxClkP.verilogBlackBox.lane"

  /** The track lane's tile. */
  val trackTile = "rxtrack.verilogBlackBox"

  def items(lanes: Seq[(String, String, String)], floorPs: Double): String =
    SampleCheck.items(
      "repair_sampling",
      "REPAIRCLK",
      lanes,
      floorPs,
      phy =>
        s"($phy.io_clkRst_rxClkFromTxQ === 1'b1 && $phy.io_clkRst_rxClkEn === 1'b1)"
    )
}

/** The data lanes' samples on the partner's forwarded clock, at every rate: one
  * window per division the RX runs at. See [[SampleCheck]]; the check is
  * `check_data_sampling()`.
  */
object DataSampleCheck {
  val validTile = "rxvalid.verilogBlackBox"
  val data0Tile = "rxdata0.verilogBlackBox"

  def items(lanes: Seq[(String, String, String)], floorPs: Double): String =
    SampleCheck.items(
      "data_sampling",
      "Data",
      lanes,
      floorPs,
      phy =>
        s"($phy.io_clkRst_rxClkFromTxQ === 1'b0 && $phy.io_clkRst_rxClkEn === 1'b1)"
    )
}

/** `driver` on a [[TwoDieTestHarness]]; `psij` puts the PSIJ tracker on RX data
  * lane 4 of both dies, and `sidebandParams` sets both controllers' sideband
  * timing.
  */
class TwoDieSimTop[T <: TwoDieTestDriver](
    driver: => T,
    channelDelayPs: Double,
    psij: Boolean = false,
    sidebandParams: Option[SidebandParams] = None
)(implicit
    p: Parameters,
    includeDefaultModels: Boolean = true
) extends RawModule {
  val drv = Module(driver)

  withClockAndReset(drv.digitalClock, drv.reset) {
    val harness = Module(
      LazyModule(
        new TwoDieTestHarness(
          channelDelayPs,
          psij,
          sidebandParams,
          splitChipClocks = drv.chipBHalfPeriodPs.isDefined,
          writeBurst = drv.writeBurstA,
          queueDepth = drv.queueDepth
        )
      ).module
    )
    harness.io.ucieBypassClock := drv.ucieBypassClock
    harness.io.ucieDigitalBypassClock := drv.ucieDigitalBypassClock
    harness.io.ucieSidebandBypassClock := drv.ucieSidebandBypassClock
    harness.io.ucieRefClock := drv.ucieRefClock
    harness.io.ucieBypassClockB := drv.ucieBypassClockB
    harness.io.ucieDigitalBypassClockB := drv.ucieDigitalBypassClockB
    harness.io.ucieSidebandBypassClockB := drv.ucieSidebandBypassClockB
    harness.io.ucieRefClockB := drv.ucieRefClockB
    harness.io.resetB := drv.resetB
    harness.io.regA <> drv.tltRegA
    harness.io.mbA <> drv.tltMbA
    harness.io.regB <> drv.tltRegB
    harness.io.mbB <> drv.tltMbB
    harness.io.clkPBrokenAtoB := drv.clkPBrokenAtoB
    harness.io.faultDataAtoB := drv.faultDataAtoB
    harness.io.faultValidAtoB := drv.faultValidAtoB
    drv.fwdClkAtoB := harness.io.fwdClkAtoB
    drv.fwdClkBtoA := harness.io.fwdClkBtoA
    harness.io.clockB := drv.digitalClockB
    harness.io.burstStartA := drv.burstStartA
    drv.burstDoneA := harness.io.burstDoneA
    drv.burstResponsesA := harness.io.burstResponsesA
    drv.burstErrorA := harness.io.burstErrorA
    drv.burstErrorReqA := harness.io.burstErrorReqA
  }
}

/** UCIe's MBINIT.REPAIRCLK between two dies: detecting which clock lanes work.
  * This PHY has no N clock receiver and no redundant clock lane, so a failed
  * lane is reported, not repaired; under the controller it ends in TRAINERROR,
  * as UCIe asks of a Standard Package.
  *
  * Both dies run at 4 GT/s, the rate UCIe trains MBINIT at: the 8 GHz main
  * clock divided by 4, a 2 GHz forwarded clock. Each step runs on both dies at
  * once, as in UCIe both partners train together:
  *
  *   1. Each RX moves onto its own die's TX clock (`rxClkFromTxQ`), since the
  *      forwarded clock is what is on trial and cannot sample itself, and arms
  *      its capture to start on the first word with a one on track or the P
  *      clock lane (`RxStartMode.clkRepair`). 2. Each TX sends 128 iterations
  *      of the clock repair pattern (16 clock cycles, then 8 cycles low: 48 UI)
  *      on its P clock lane and track, from its pattern SRAM
  *      (`txClkPFromSram`). Everything else stays low. 3. Software reads each
  *      RX's capture of the P clock lane and track and looks for 16 iterations
  *      in a row, at any alignment, as UCIe asks.
  *
  * Run twice. With both links whole, every lane must pass; each RX then goes
  * back onto the forwarded clock, and LFSR traffic both ways, scored by each
  * RX, shows it did. With die A's P clock trace to die B open, only die B's
  * RCKP must fail. The channel delays every bump, so no die samples its partner
  * in the phase a loopback would give.
  */
class RepairClkTestDriver extends TwoDieTestDriver {
  setStimulus(
    "RepairClkTestDriver",
    """
begin : repair_clk
  bit a_p, a_t, b_p, b_t;

  fork
    dieA.setup_mbinit_rate();
    dieB.setup_mbinit_rate();
  join
  fork
    dieA.seed_lfsrs();
    dieB.seed_lfsrs();
  join
  check_fwd_clk_rates();

  $display("== Both links whole ==");
  repairclk(a_p, a_t, b_p, b_t);
  assert(a_p && a_t && b_p && b_t)
    else $fatal(1, "a whole link failed clock repair: A RCKP %0d RTRK %0d, B RCKP %0d RTRK %0d",
                a_p, a_t, b_p, b_t);
  back_on_fwd_clk();
  traffic();

  $display("== Die A's P clock trace to die B open ==");
  clkPBrokenAtoB = 1'b1;
  repairclk(a_p, a_t, b_p, b_t);
  assert(a_p && a_t && !b_p && b_t)
    else $fatal(1, "expected only B's RCKP to fail: A RCKP %0d RTRK %0d, B RCKP %0d RTRK %0d",
                a_p, a_t, b_p, b_t);
  // Reported, not repaired: with no redundant clock lane the link is down
end
    """.trim,
    dieItems = RepairClkTestDriver.dieItems,
    topItems = RepairClkTestDriver.topItems
  )
}

object RepairClkTestDriver {

  /** Per die: the rate, the RX clock source, and both halves of REPAIRCLK. */
  val dieItems: String = """
// Clock repair pattern iterations UCIe sends, and how many in a row pass.
localparam int REPAIR_ITERATIONS = 128;
localparam int REPAIR_DETECT = 16;
localparam int REPAIR_UI = 48;
// Three words hold two iterations; the TX repeats them.
localparam int REPAIR_WORDS = 3;
// The capture SRAM's depth, in words.
localparam int CAPTURE_WORDS = 64;
localparam int CAPTURE_BITS = 32 * CAPTURE_WORDS;
// Words the RX hands over before it counts as running.
localparam int SETTLE_WORDS = 8;

// UI `ui` of the clock repair pattern: 16 clock cycles, high in each cycle's
// first UI as `DEFAULT_CLK_P` is, then 8 cycles low.
function automatic bit repair_ui(input int ui);
  return (ui % REPAIR_UI) < 32 && (ui % 2) == 0;
endfunction

// 4 GT/s, the rate UCIe trains MBINIT at: the analog bypass's 8 GHz main
// clock divided by 4, so a 2 GHz TX clock and forwarded clock. Divided by 4
// the TX clock and its quadrature clock are related only to within half a UI,
// so the global delay puts the data samples and both lanes' REPAIRCLK samples
// clear of the edges in either half (25 taps: see `SampleCheck`).
task automatic setup_mbinit_rate();
  setup_ucie();
  set_main_clk(3, 2);
  set_global_delay(25);
endtask

// Every RX lane on this die's own TX clock (1) or on the forwarded clock
// (0). Switched with both clocks stopped, so no lane sees a runt.
task automatic set_rx_clk_src(input bit from_tx);
  set_clk_en(0);
  set_rx_clk_en(0);
  `WRITE_UCIE(regDrv, `RX_CLK_FROM_TX_Q, from_tx);
  set_rx_clk_en(1);
  set_clk_en(1);
endtask

// Until the RX hands over words.
task automatic wait_rx_running();
  reg [63:0] w;
  for (int i = 0; i < 100; i++) begin
    `READ_UCIE(regDrv, `RX_IDLE_WORDS_OBSERVED, w);
    if (w >= SETTLE_WORDS) break;
  end
  assert(w >= SETTLE_WORDS) else $fatal(1, "the RX hands over no words");
endtask

// The TX half of REPAIRCLK, up to the start: the pattern on the P clock lane
// and track, from the pattern SRAM. Valid and the data lanes send zeros, and
// between data words the clock lanes and track are flat (`txClkP` 0, no
// `txTrackClk`).
task automatic arm_repairclk_tx();
  reg [31:0] w;
  reg [31:0] d[4];
  for (int ofs = 0; ofs < REPAIR_WORDS; ofs++) begin
    for (int i = 0; i < 32; i++) w[i] = repair_ui(32 * ofs + i);
    for (int g = 0; g <= `CLK_P_SRAM_LANE / 4; g++) begin
      for (int k = 0; k < 4; k++)
        d[k] = (4 * g + k == `TRACK_LANE || 4 * g + k == `CLK_P_SRAM_LANE) ? w : 32'h0;
      write_tx_data_chunk(g, ofs, d[0], d[1], d[2], d[3]);
    end
  end
  `WRITE_UCIE(regDrv, `TX_CLK_P, 64'h0);
  `WRITE_UCIE(regDrv, `TX_CLK_N, 64'h0);
  `WRITE_UCIE(regDrv, `TX_TRACK_CLK, 64'h0);
  `WRITE_UCIE(regDrv, `TX_CLK_P_FROM_SRAM, 64'h1);
  `WRITE_UCIE(regDrv, `TEST_TARGET, `TEST_TARGET_MAINBAND);
  `WRITE_UCIE(regDrv, `TX_TEST_MODE, `TX_TEST_MODE_MANUAL);
  `WRITE_UCIE(regDrv, `TX_DATA_MODE, `DATA_MODE_FINITE);
  `WRITE_UCIE(regDrv, `TX_MANUAL_REPEAT_PERIOD, REPAIR_WORDS);
  `WRITE_UCIE(regDrv, `TX_PACKETS_TO_SEND, REPAIR_ITERATIONS * REPAIR_UI / 32);
endtask

// The RX half, up to the start: this die's RX on its own TX clock, since the
// forwarded clock is on trial, capturing from the first word with a one on
// track or the P clock lane, unshifted.
task automatic arm_repairclk_rx();
  set_rx_clk_src(1);
  `WRITE_UCIE(regDrv, `RX_START_MODE, `RX_START_MODE_CLK_REPAIR);
  `WRITE_UCIE(regDrv, `RX_DATA_MODE, `DATA_MODE_FINITE);
  `WRITE_UCIE(regDrv, `RX_PACKETS_TO_RECEIVE, CAPTURE_WORDS);
  `WRITE_UCIE(regDrv, `RX_CAPTURE_START, 64'h0);
endtask

task automatic tx_go();
  `WRITE_UCIE(regDrv, `TX_EXECUTE, 64'h1);
endtask

// Until `n` words are counted, or reads stop finding more.
task automatic wait_received(input longint n, output reg [63:0] got);
  reg [63:0] prev;
  prev = 0;
  for (int i = 0; i < 400; i++) begin
    `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, got);
    if (got >= n) break;
    if (i >= 100 && got == prev) break;
    prev = got;
  end
endtask

// One lane's capture, UI 0 first.
task automatic read_capture(input int lane, output reg [CAPTURE_BITS-1:0] bits);
  reg [63:0] w;
  `WRITE_UCIE(regDrv, `RX_DATA_LANE, lane);
  for (int ofs = 0; ofs < CAPTURE_WORDS; ofs++) begin
    `WRITE_UCIE(regDrv, `RX_DATA_OFFSET, ofs);
    `READ_UCIE(regDrv, `RX_DATA_CHUNK, w);
    bits[32 * ofs +: 32] = w[31:0];
  end
endtask

// Software's check: the longest run of whole clock repair iterations in a
// row, at whichever of the 48 alignments gives the most. An x sample fails
// its iteration.
function automatic int repair_run(input reg [CAPTURE_BITS-1:0] bits);
  int best;
  int run;
  bit ok;
  best = 0;
  for (int s = 0; s < REPAIR_UI; s++) begin
    run = 0;
    for (int it = 0; s + REPAIR_UI * (it + 1) <= CAPTURE_BITS; it++) begin
      ok = 1;
      for (int u = 0; u < REPAIR_UI; u++)
        if (bits[s + REPAIR_UI * it + u] !== repair_ui(u)) ok = 0;
      run = ok ? run + 1 : 0;
      if (run > best) best = run;
    end
  end
  return best;
endfunction

// The last RCKP capture.
reg [CAPTURE_BITS-1:0] rckp;

// The RX half after the start: waits for the capture, reads RCKP and RTRK
// and scores them.
task automatic check_repairclk(input string die, output bit clkp_ok, output bit track_ok);
  reg [CAPTURE_BITS-1:0] p, t;
  reg [63:0] got;
  int rp, rt;
  wait_received(CAPTURE_WORDS, got);
  read_capture(`CLK_P_SRAM_LANE, p);
  rckp = p;
  read_capture(`TRACK_LANE, t);
  rp = repair_run(p);
  rt = repair_run(t);
  $display("  die %s RX: %0d words captured", die, got);
  $display("    RCKP %h %h %h ...: %0d iterations in a row", p[31:0], p[63:32], p[95:64], rp);
  $display("    RTRK %h %h %h ...: %0d iterations in a row", t[31:0], t[63:32], t[95:64], rt);
  clkp_ok = rp >= REPAIR_DETECT;
  track_ok = rt >= REPAIR_DETECT;
endtask

// Back to the clock patterns and start mode every other test uses.
task automatic end_repairclk();
  `WRITE_UCIE(regDrv, `TX_CLK_P_FROM_SRAM, 64'h0);
  `WRITE_UCIE(regDrv, `TX_CLK_P, `DEFAULT_CLK_P);
  `WRITE_UCIE(regDrv, `TX_CLK_N, `DEFAULT_CLK_N);
  `WRITE_UCIE(regDrv, `RX_START_MODE, `RX_START_MODE_VALID);
endtask

// An LFSR run up to the start, as `run_lfsr` does it, so both dies can start
// together.
task automatic arm_lfsr(input longint packets);
  `WRITE_UCIE(regDrv, `TEST_TARGET, `TEST_TARGET_MAINBAND);
  `WRITE_UCIE(regDrv, `TX_TEST_MODE, `TX_TEST_MODE_LFSR);
  `WRITE_UCIE(regDrv, `TX_DATA_MODE, `DATA_MODE_FINITE);
  `WRITE_UCIE(regDrv, `RX_DATA_MODE, `DATA_MODE_FINITE);
  `WRITE_UCIE(regDrv, `RX_PACKETS_TO_RECEIVE, packets);
  `WRITE_UCIE(regDrv, `TX_PACKETS_TO_SEND, packets);
  reset_fsms();
  wait_rx_running();
endtask

// Scores the far TX's LFSR run on this die's RX.
task automatic check_lfsr(input string die, input longint packets);
  reg [63:0] got, errored, bits0;
  wait_received(packets, got);
  `READ_UCIE(regDrv, `RX_LANE_ERRORED, errored);
  `READ_UCIE(regDrv, `RX_BIT_ERRORS, bits0);
  $display("  die %s RX: %0d of %0d packets, lanes errored 0x%0x, lane 0 bit errors %0d",
           die, got, packets, errored, bits0);
  assert(got == packets && errored == 0)
    else $fatal(1, "die %s: traffic not clean", die);
endtask
"""

  /** The top module's sequences, which run both dies together. */
  val topItems: String = """
localparam longint TRAFFIC_PACKETS = 64;

// Both dies' forwarded clocks at 2 GHz at the far bump.
task automatic check_fwd_clk_rates();
  realtime t0, t1, period;
  @(posedge fwdClkAtoB) t0 = $realtime;
  repeat (16) @(posedge fwdClkAtoB);
  t1 = $realtime;
  period = (t1 - t0) / 16;
  $display("A's forwarded clock at B: %0.1f ps period", period);
  assert(period > 499.0 && period < 501.0) else $fatal(1, "A's forwarded clock is not 2 GHz");
  @(posedge fwdClkBtoA) t0 = $realtime;
  repeat (16) @(posedge fwdClkBtoA);
  t1 = $realtime;
  period = (t1 - t0) / 16;
  $display("B's forwarded clock at A: %0.1f ps period", period);
  assert(period > 499.0 && period < 501.0) else $fatal(1, "B's forwarded clock is not 2 GHz");
endtask

// MBINIT.REPAIRCLK both ways at once. Each `*_p`/`*_t` is whether that die's
// RX passed RCKP/RTRK.
task automatic repairclk(output bit a_p, output bit a_t, output bit b_p, output bit b_t);
  fork
    begin dieA.arm_repairclk_tx(); dieA.arm_repairclk_rx(); dieA.reset_fsms(); dieA.wait_rx_running(); end
    begin dieB.arm_repairclk_tx(); dieB.arm_repairclk_rx(); dieB.reset_fsms(); dieB.wait_rx_running(); end
  join
  fork
    dieA.tx_go();
    dieB.tx_go();
  join
  fork
    dieA.check_repairclk("A", a_p, a_t);
    dieB.check_repairclk("B", b_p, b_t);
  join
  fork
    dieA.end_repairclk();
    dieB.end_repairclk();
  join
endtask

// Each RX back onto the forwarded clock after REPAIRCLK.
task automatic back_on_fwd_clk();
  fork
    dieA.set_rx_clk_src(0);
    dieB.set_rx_clk_src(0);
  join
endtask

// LFSR traffic both ways at once, scored by each RX.
task automatic traffic();
  fork
    dieA.arm_lfsr(TRAFFIC_PACKETS);
    dieB.arm_lfsr(TRAFFIC_PACKETS);
  join
  fork
    dieA.tx_go();
    dieB.tx_go();
  join
  fork
    dieA.check_lfsr("A", TRAFFIC_PACKETS);
    dieB.check_lfsr("B", TRAFFIC_PACKETS);
  join
endtask
"""
}

/** MBINIT.REPAIRCLK with a fault the lab can make: die B turns its own P clock
  * lane's TX driver off with register writes alone. Its `txctl` tile word gets
  * every driver and EQ segment off, `Dctrl` kept, so the bump is undriven and
  * die A's terminated receiver reads it low, as with an open trace. The
  * channel's fault inputs stay off.
  *
  * Not a raw override: in the tile model, a tile held in reset still clocks its
  * last 2:1 stage, so it sends what that stage holds (a clock, if a clock word
  * is in it), and the corrector passes its clock whatever its switches. The
  * driver enables give an undriven bump whatever the lane holds.
  *
  * Run three times. With the link whole every lane passes. With B's driver off
  * only A's RCKP fails: B's bump stays z with no edge, and A captures all
  * zeros. With the tile word written back every lane passes; each RX then goes
  * back onto the forwarded clock, and LFSR traffic both ways is clean.
  * `ControllerTwoDieSpec` makes the same fault under the controller.
  */
class RepairClkDriverOffTestDriver extends TwoDieTestDriver {
  private val chBtoA = "TwoDieSimTop.harness.channelBtoA"

  setStimulus(
    "RepairClkDriverOffTestDriver",
    s"""
begin : repair_clk_driver_off
  bit a_p, a_t, b_p, b_t;

  fork
    dieA.setup_mbinit_rate();
    dieB.setup_mbinit_rate();
  join
  fork
    dieA.seed_lfsrs();
    dieB.seed_lfsrs();
  join
  check_fwd_clk_rates();

  $$display("== Both links whole ==");
  repairclk(a_p, a_t, b_p, b_t);
  assert(a_p && a_t && b_p && b_t)
    else $$fatal(1, "a whole link failed clock repair: A RCKP %0d RTRK %0d, B RCKP %0d RTRK %0d",
                a_p, a_t, b_p, b_t);

  // Each RX is still on its own TX clock, so A's RX clock does not stop with
  // B's forwarded clock.
  $$display("== Die B's P clock driver off, by its registers ==");
  dieB.clk_p_driver_off();
  repeat (8) @(posedge digitalClock);
  $$display("  die B's P clock bump %b, at die A %b", $chBtoA.txClkP, $chBtoA.rxClkP);
  assert($chBtoA.txClkP === 1'bz && $chBtoA.rxClkP === 1'bz)
    else $$fatal(1, "die B's P clock bump is driven with its driver off");
  b_clk_p_watch = 1'b1;
  repairclk(a_p, a_t, b_p, b_t);
  b_clk_p_watch = 1'b0;
  $$display("  die B's P clock bump: %0d edges while off", b_clk_p_edges);
  assert(b_clk_p_edges == 0 && $chBtoA.txClkP === 1'bz)
    else $$fatal(1, "die B's P clock bump moved with its driver off");
  assert(!a_p && a_t && b_p && b_t)
    else $$fatal(1, "expected only A's RCKP to fail: A RCKP %0d RTRK %0d, B RCKP %0d RTRK %0d",
                a_p, a_t, b_p, b_t);
  // Low, as A's termination holds the undriven bump: not x
  assert(dieA.rckp === '0) else $$fatal(1, "die A's RCKP capture is not all zeros");

  $$display("== Die B's P clock driver restored ==");
  dieB.clk_p_driver_restore();
  repairclk(a_p, a_t, b_p, b_t);
  assert(a_p && a_t && b_p && b_t)
    else $$fatal(1, "the restored link failed clock repair: A RCKP %0d RTRK %0d, B RCKP %0d RTRK %0d",
                a_p, a_t, b_p, b_t);
  back_on_fwd_clk();
  traffic();
end
    """.trim,
    dieItems =
      RepairClkTestDriver.dieItems + RepairClkDriverOffTestDriver.dieItems,
    topItems = RepairClkTestDriver.topItems + s"""
// Edges on die B's P clock bump while watched.
int b_clk_p_edges = 0;
bit b_clk_p_watch = 1'b0;
always @($chBtoA.txClkP) if (b_clk_p_watch) b_clk_p_edges++;
"""
  )
}

object RepairClkDriverOffTestDriver {
  private val clkPLane = Phy.clkPLane(UcieTLParams().numLanes)

  /** Per die: its P clock lane's TX driver off and back on, by register writes
    * alone.
    */
  val dieItems: String = s"""
// The P clock lane's TX tile word, saved when its driver goes off.
reg [63:0] clk_p_tile;

// The P clock lane's driver off: every driver and EQ segment off, so its bump
// is undriven, and `Dctrl` as it was, so its clock path stays put.
task automatic clk_p_driver_off();
  `READ_UCIE(regDrv, `TXCTL + $clkPLane * `TXCTL_WIDTH + `TXCTL_TILE_OFS, clk_p_tile);
  write_txctl($clkPLane, `TXCTL_TILE_OFS,
              (clk_p_tile & `TX_CTL_DELAY_MASK) | (`DISABLE_TX_CTL & ~`TX_CTL_DELAY_MASK));
endtask

// The P clock lane's tile word back as it was.
task automatic clk_p_driver_restore();
  write_txctl($clkPLane, `TXCTL_TILE_OFS, clk_p_tile);
endtask
"""
}

/** The clock-lane check as lab software runs it from a host, through the
  * generated `repairclk_*` helpers, with die B's clocks `offsetPs` behind die
  * A's: every clock input of die B starts that much later, as two dies whose
  * shared reference reaches them at different times. (A channel delay is no
  * substitute: it delays a die's pattern and forwarded clock alike.) The host
  * procedure of the bring-up guide, section 8.5:
  *
  *   1. Both dies at 4 GT/s on the data phase, then `repairclk_setup`. 2. Die A
  *      steps its TX quadrature clock over a whole UI (`repairclk_phase`:
  *      coarse phases 0 and 2, then 1 and 3, the global delay through a coarse
  *      step at each, finer than a sampler's aperture), die B on the data
  *      phase, both channels under random jitter (`RepairClkSweep.jitterPs`),
  *      since silicon has some. At each point both dies capture:
  *      `repairclk_arm`, then `repairclk_send`, then `repairclk_report`. Then
  *      die B steps, die A on the data phase. 3. A lane is clean with 16 whole
  *      iterations in a row. Its failing points mark its partner's edges.
  *      Divided by 4 a sample's place is known only to half a UI, so each
  *      point's delay is taken modulo half a UI. 4. Each die's track samples
  *      move with its own phase, and both dies' P clock samples with the
  *      difference between the two phases. The pair of swept points furthest
  *      from all four edges is chosen. 5. Half the sum of the two P clock edges
  *      seen in A's sweep, less B's phase, is B's clock offset behind A, modulo
  *      half a UI when both edges were seen at coarse phases of one parity (a
  *      quarter UI otherwise).
  *
  * The bench checks: every lane's edge found in each sweep that moves it, with
  * clean points around it; both sweeps agree on the P clock edges; at the
  * chosen phases every lane passes, and the bench's sampling check (both halves
  * of the divide-by-4 uncertainty) finds every sample at least `sampleFloorPs`
  * from an edge and within a few ps of what the sweep predicted; the offset
  * read matches `offsetPs`; and after `repairclk_restore`, LFSR traffic both
  * ways is clean on the data phase. Before the restore, a capture with die A's
  * P clock trace to B open must fail B's P clock lane alone. [[RepairClkSpec]]
  * then checks every printed `repairclk_lane` line against the bench's own
  * scoring of the same capture.
  */
class RepairClkSweepTestDriver(val offsetPs: Double) extends TwoDieTestDriver {
  override def desiredName: String = s"RepairClkSweep_${offsetPs.round}ps"
  override def dieBPhasePs: Double = offsetPs
  override def timeoutCycles: Int = RepairClkSweep.timeoutCycles

  setStimulus(
    desiredName,
    RepairClkSweep.body(offsetPs, sampleFloorPs),
    dieItems = RepairClkTestDriver.dieItems + RepairClkSweep.dieItems,
    topItems = RepairClkTestDriver.topItems + RepairClkSweep.topItems
  )
}

object RepairClkSweep {
  val timeoutCycles: Int = 1500000

  /** 4 GT/s off the 8 GHz bypass clock: the UI, the half UI a sample's place is
    * known to, and the coarse phase step (half a main clock period).
    */
  val uiPs: Double = 250.0
  val halfPs: Double = uiPs / 2
  val coarsePs: Double = 62.5

  /** The data phase both dies start and end on: coarse phase, taps, edge select
    * (the 4 GT/s entry's).
    */
  val ref: (Int, Int) = (0, 25)
  val edge: Int = 1

  /** The sweep: coarse phases of one parity, then the other, so a slip of the
    * quadrature divider (a change of the low bit) can come only between the
    * two; the global delay through a coarse step at each, 3 taps (4.8 ps)
    * apart, finer than the 6 ps aperture.
    */
  val points: Seq[(Int, Int)] = {
    val lastTap = math.ceil(coarsePs / BringupRate.tapPs).toInt - 1
    for (c <- Seq(0, 2, 1, 3); t <- 0 to lastTap by 3) yield (c, t)
  }
  def foldedPs(c: Int, t: Int): Double =
    ((c % 2) * coarsePs + t * BringupRate.tapPs) % halfPs
  def unfoldedPs(c: Int, t: Int): Double =
    (c * coarsePs + t * BringupRate.tapPs) % uiPs

  /** Random jitter on every lane of both channels during the sweeps, rms in ps:
    * the bathtubs' figure at 4 GT/s (`BringupRate.sweepJitterPs`), a test
    * stimulus rather than a prediction for silicon. Without it each edge fails
    * over the model's 6 ps aperture alone, one or two points of the sweep
    * (three or four at 1-tap steps); with it, three or four, and a point near
    * an edge passes or fails by chance, as on silicon. The bench's sampling
    * check at the chosen phases runs without it.
    */
  val jitterPs: Double = 1.8

  /** The most a lane's failing points may lie from their middle: half the 6 ps
    * aperture, a sweep step, and three standard deviations of the two dies'
    * relative jitter.
    */
  val spreadMaxPs: Double =
    3.0 + 3 * BringupRate.tapPs + 3 * math.sqrt(2) * jitterPs

  /** How closely the two sweeps must agree on each P clock edge, the sampling
    * check's margins match the ones predicted, and the offset read match the
    * one injected.
    */
  val agreePs: Double = 5.0
  val offsetTolPs: Double = 5.0

  private def arr(xs: Seq[String]): String = xs.mkString("'{", ", ", "}")

  /** Per die: the bench's own scoring of the capture the generated report just
    * printed, for the host's decisions.
    */
  val dieItems: String = """
// The longest runs of whole iterations in the last capture, on the P clock
// lane and track; 0 for a capture short of the SRAM's depth.
task automatic rc_runs(output int clkp, output int trk);
  reg [CAPTURE_BITS-1:0] p, t;
  reg [63:0] got;
  clkp = 0;
  trk = 0;
  `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, got);
  if (got < CAPTURE_WORDS) return;
  read_capture(`CLK_P_SRAM_LANE, p);
  read_capture(`TRACK_LANE, t);
  clkp = repair_run(p);
  trk = repair_run(t);
endtask
"""

  /** The host's side, in the top module: one capture on both dies, the two
    * sweeps, and the analysis. Lanes are numbered as the sampling check's: A's
    * P clock, A's track, B's P clock, B's track.
    */
  def topItems: String = {
    val np = points.length
    s"""
localparam int NP = $np;
localparam int DETECT = `REPAIR_CLK_DETECT;
localparam real HALF = $halfPs;
localparam real UI = $uiPs;
localparam real PI = 3.141592653589793;
localparam int REF_C = ${ref._1};
localparam int REF_T = ${ref._2};
localparam int EDGE = $edge;
int pc[NP] = ${arr(points.map(_._1.toString))};
int pt[NP] = ${arr(points.map(_._2.toString))};
real pf[NP] = ${arr(points.map { case (c, t) => f"${foldedPs(c, t)}%.2f" })};
real pu[NP] = ${arr(points.map { case (c, t) => f"${unfoldedPs(c, t)}%.2f" })};
real pf_ref = ${f"${foldedPs(ref._1, ref._2)}%.2f"};
real pu_ref = ${f"${unfoldedPs(ref._1, ref._2)}%.2f"};
string lane_name[4] = '{"A's P clock", "A's track", "B's P clock", "B's track"};
// Each sweep's runs: [die stepping][lane][point]
int runs[2][4][NP];

// Whether lane `l` moves when die `ps` (0 A, 1 B) steps: its own track and
// both P clock lanes.
function automatic bit moves(input int ps, input int l);
  return l == 0 || l == 2 || l == 1 + 2 * ps;
endfunction

// `x` modulo `per`, and its distance to the nearest multiple of `per`.
function automatic real cmod(input real x, input real per);
  return x - per * $$floor(x / per);
endfunction
function automatic real cdist(input real x, input real per);
  real m;
  m = cmod(x, per);
  return m < per - m ? m : per - m;
endfunction

// One capture on both dies, as the host runs it: both RXs armed before
// either TX sends. Prints the bench's own scoring next to the helpers' lines.
task automatic rc_point(input int tag, output int ap, output int at, output int bp, output int bt);
  fork
    dieA.repairclk_arm();
    dieB.repairclk_arm();
  join
  fork
    dieA.repairclk_send();
    dieB.repairclk_send();
  join
  fork
    dieA.repairclk_report(10000 + tag);
    dieB.repairclk_report(20000 + tag);
  join
  fork
    dieA.rc_runs(ap, at);
    dieB.rc_runs(bp, bt);
  join
  $$display("rc_point %0d A %0d %0d B %0d %0d", tag, ap, at, bp, bt);
endtask

// Die `ps` steps through every point, the other on the data phase.
task automatic sweep(input int ps);
  string row[4];
  for (int l = 0; l < 4; l++) row[l] = "";
  for (int k = 0; k < NP; k++) begin
    if (ps == 0) dieA.repairclk_phase(pc[k], pt[k], EDGE);
    else dieB.repairclk_phase(pc[k], pt[k], EDGE);
    rc_point(1000 * (ps + 1) + k, runs[ps][0][k], runs[ps][1][k], runs[ps][2][k], runs[ps][3][k]);
    for (int l = 0; l < 4; l++) row[l] = {row[l], runs[ps][l][k] >= DETECT ? "#" : "."};
  end
  if (ps == 0) dieA.repairclk_phase(REF_C, REF_T, EDGE);
  else dieB.repairclk_phase(REF_C, REF_T, EDGE);
  for (int l = 0; l < 4; l++)
    $$display("  %s steps, %s: %s", ps == 0 ? "A" : "B", lane_name[l], row[l]);
endtask

// Lane `l`'s edge in die `ps`'s sweep: the circular mean of its failing
// points' delays, modulo half a UI (`unf` 0), or modulo a UI over the points
// of one coarse parity `par` (`unf` 1). `spread`: the furthest failing point.
task automatic lane_edge(input int ps, input int l, input bit unf, input int par,
                         output real e, output int nfail, output real spread);
  real per, sx, sy, p;
  per = unf ? UI : HALF;
  sx = 0.0;
  sy = 0.0;
  nfail = 0;
  e = 0.0;
  spread = 0.0;
  for (int k = 0; k < NP; k++)
    if (runs[ps][l][k] < DETECT && (!unf || pc[k] % 2 == par)) begin
      p = unf ? pu[k] : pf[k];
      sx += $$cos(2.0 * PI * p / per);
      sy += $$sin(2.0 * PI * p / per);
      nfail++;
    end
  if (nfail == 0) return;
  e = cmod($$atan2(sy, sx) * per / (2.0 * PI), per);
  for (int k = 0; k < NP; k++)
    if (runs[ps][l][k] < DETECT && (!unf || pc[k] % 2 == par)) begin
      p = unf ? pu[k] : pf[k];
      if (cdist(p - e, per) > spread) spread = cdist(p - e, per);
    end
endtask

// The host's reading of both sweeps: every lane's edge, the phases to use
// (`ka`, `kb`: points for A and B) with the margins they leave (`pm`, by
// lane), and B's clock offset behind A.
real pm[4];
real offset_read;
real offset_period;
task automatic analyse(output int ka, output int kb);
  real e[2][4], sp, dap, dbp, dap2, dbp2, eat, ebt, best, m, x, y, ua, ub;
  int nf, nc, bad;
  bad = 0;
  for (int ps = 0; ps < 2; ps++)
    for (int l = 0; l < 4; l++) begin
      nc = 0;
      for (int k = 0; k < NP; k++) if (runs[ps][l][k] >= DETECT) nc++;
      if (!moves(ps, l)) begin
        $$display("  %s steps: %s does not move, clean at %0d of %0d points", ps == 0 ? "A" : "B", lane_name[l], nc, NP);
        continue;
      end
      lane_edge(ps, l, 0, 0, e[ps][l], nf, sp);
      $$display("  %s steps: %s edge at %0.1f ps modulo half a UI (%0d points failing, %0d clean, furthest %0.1f ps off)",
                ps == 0 ? "A" : "B", lane_name[l], e[ps][l], nf, nc, sp);
      if (nf == 0 || nc == 0 || sp > $spreadMaxPs) begin
        $$display("  %s steps: no clean window found for %s", ps == 0 ? "A" : "B", lane_name[l]);
        bad++;
      end
    end
  if (bad != 0) $$fatal(1, "%0d lanes have no clean window", bad);

  // The P clock edges as differences of the two dies' phases (A's less B's),
  // from each sweep, then their mean.
  dap = cmod(e[0][0] - pf_ref, HALF);
  dbp = cmod(e[0][2] - pf_ref, HALF);
  dap2 = cmod(pf_ref - e[1][0], HALF);
  dbp2 = cmod(pf_ref - e[1][2], HALF);
  $$display("  P clock edges at phase A - B = %0.1f (A's) and %0.1f ps (B's) from A's sweep, %0.1f and %0.1f from B's",
            dap, dbp, dap2, dbp2);
  if (cdist(dap - dap2, HALF) > $agreePs || cdist(dbp - dbp2, HALF) > $agreePs)
    $$fatal(1, "the two sweeps disagree on the P clock edges");
  dap = cmod(dap + (cmod(dap2 - dap + HALF / 2.0, HALF) - HALF / 2.0) / 2.0, HALF);
  dbp = cmod(dbp + (cmod(dbp2 - dbp + HALF / 2.0, HALF) - HALF / 2.0) / 2.0, HALF);
  eat = e[0][1];
  ebt = e[1][3];

  // The pair of points furthest from every edge
  best = -1.0;
  ka = 0;
  kb = 0;
  for (int a = 0; a < NP; a++)
    for (int b = 0; b < NP; b++) begin
      x = pf[a];
      y = pf[b];
      m = cdist(x - eat, HALF);
      if (cdist(y - ebt, HALF) < m) m = cdist(y - ebt, HALF);
      if (cdist(x - y - dap, HALF) < m) m = cdist(x - y - dap, HALF);
      if (cdist(x - y - dbp, HALF) < m) m = cdist(x - y - dbp, HALF);
      if (m > best + 1.0e-6) begin
        best = m;
        ka = a;
        kb = b;
      end
    end
  x = pf[ka];
  y = pf[kb];
  pm[0] = cdist(x - y - dap, HALF);
  pm[1] = cdist(x - eat, HALF);
  pm[2] = cdist(x - y - dbp, HALF);
  pm[3] = cdist(y - ebt, HALF);
  $$display("  phases: A coarse %0d taps %0d, B coarse %0d taps %0d; margins A's P clock %0.1f, A's track %0.1f, B's P clock %0.1f, B's track %0.1f ps",
            pc[ka], pt[ka], pc[kb], pt[kb], pm[0], pm[1], pm[2], pm[3]);

  // B's offset behind A: half the sum of the P clock edges in A's sweep, less
  // B's phase. From one parity's points, modulo half a UI; else a quarter.
  // B's sweep gives it too, as A's phase less half the sum.
  offset_period = HALF / 2.0;
  offset_read = cmod(e[0][0] + e[0][2] - 2.0 * pf_ref, HALF) / 2.0;
  m = cmod(2.0 * pf_ref - e[1][0] - e[1][2], HALF) / 2.0;
  $$display("  offset modulo a quarter UI: %0.1f ps from A's sweep, %0.1f from B's", offset_read, m);
  if (cdist(offset_read - m, HALF / 2.0) > $agreePs) $$fatal(1, "the two sweeps disagree on the offset");
  for (int par = 0; par < 2 && offset_period < HALF; par++) begin
    int na, nb;
    lane_edge(0, 0, 1, par, ua, na, sp);
    lane_edge(0, 2, 1, par, ub, nb, sp);
    if (na > 0 && nb > 0) begin
      offset_period = HALF;
      offset_read = cmod(ua + ub - 2.0 * pu_ref, UI) / 2.0;
      $$display("  both P clock edges seen at coarse phases of parity %0d", par);
    end
  end
  $$display("  die B's clocks read %0.1f ps behind die A's, modulo %0.1f ps", offset_read, offset_period);
endtask
"""
  }

  def body(offsetPs: Double, floorPs: Double): String = s"""
begin : repairclk_sweep
  int ka, kb, ap, at, bp, bt, bad;
  real err;

  $$display("== Die B's clocks $offsetPs ps behind die A's");
  fork
    dieA.setup_mbinit_rate();
    dieB.setup_mbinit_rate();
  join
  fork
    dieA.seed_lfsrs();
    dieB.seed_lfsrs();
  join
  fork
    dieA.repairclk_phase(REF_C, REF_T, EDGE);
    dieB.repairclk_phase(REF_C, REF_T, EDGE);
  join
  check_fwd_clk_rates();

  // The sweeps sample on edges on purpose: the bench judges only the phases
  // chosen.
  repair_sampling_hold = 1'b1;
  fork
    dieA.repairclk_setup();
    dieB.repairclk_setup();
  join
  TwoDieSimTop.harness.channelAtoB.data_rj_ps = $jitterPs;
  TwoDieSimTop.harness.channelAtoB.clk_rj_ps = $jitterPs;
  TwoDieSimTop.harness.channelBtoA.data_rj_ps = $jitterPs;
  TwoDieSimTop.harness.channelBtoA.clk_rj_ps = $jitterPs;
  $$display("== Die A steps its phase");
  sweep(0);
  $$display("== Die B steps its phase");
  sweep(1);
  TwoDieSimTop.harness.channelAtoB.data_rj_ps = 0.0;
  TwoDieSimTop.harness.channelAtoB.clk_rj_ps = 0.0;
  TwoDieSimTop.harness.channelBtoA.data_rj_ps = 0.0;
  TwoDieSimTop.harness.channelBtoA.clk_rj_ps = 0.0;
  analyse(ka, kb);
  err = cdist(offset_read - $offsetPs, offset_period);
  if (err > $offsetTolPs)
    $$fatal(1, "die B's offset read %0.1f ps modulo %0.1f, injected $offsetPs", offset_read, offset_period);
  if (offset_period < HALF)
    $$display("  (only modulo a quarter UI: the two P clock edges were seen at coarse phases of different parity)");
  for (int l = 0; l < 4; l++)
    if (pm[l] < $floorPs) $$fatal(1, "the phases chosen leave %s %0.1f ps from an edge", lane_name[l], pm[l]);

  $$display("== The phases chosen, judged by the bench");
  fork
    dieA.repairclk_phase(pc[ka], pt[ka], EDGE);
    dieB.repairclk_phase(pc[kb], pt[kb], EDGE);
  join
  repair_sampling_hold = 1'b0;
  rc_point(3000, ap, at, bp, bt);
  repair_sampling_hold = 1'b1;
  if (ap < DETECT || at < DETECT || bp < DETECT || bt < DETECT)
    $$fatal(1, "a lane fails at the phases chosen");
  // A dead lane at the same phases: die A's P clock trace to B open, so only
  // B's P clock lane fails, with no run at all.
  clkPBrokenAtoB = 1'b1;
  rc_point(3001, ap, at, bp, bt);
  clkPBrokenAtoB = 1'b0;
  if (ap < DETECT || at < DETECT || bp != 0 || bt < DETECT)
    $$fatal(1, "with A's P clock trace open, expected B's P clock lane alone to fail");
  fork
    dieA.repairclk_restore(REF_C, REF_T, EDGE);
    dieB.repairclk_restore(REF_C, REF_T, EDGE);
  join
  // The restore ended the sampling window: each lane's margin over both
  // halves of the divide-by-4 uncertainty, against the sweep's prediction.
  bad = 0;
  for (int l = 0; l < 4; l++) begin
    $$display("  %s: margin %0.1f ps, predicted %0.1f", lane_name[l], repair_sampling_margin_ps[l], pm[l]);
    if (repair_sampling_margin_ps[l] < $floorPs ||
        repair_sampling_margin_ps[l] - pm[l] > $agreePs || pm[l] - repair_sampling_margin_ps[l] > $agreePs)
      bad++;
  end
  if (bad != 0) $$fatal(1, "%0d lanes' margins are short or not as predicted", bad);

  $$display("== Back on the data phase: traffic both ways");
  traffic();
end
"""
}

class RepairClkSpec extends AnyFunSpec {
  describe("Two dies") {
    it(
      "should run MBINIT.REPAIRCLK at 4 GT/s and detect an open P clock lane using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new TwoDieSimTop(new RepairClkTestDriver, channelDelayPs = 40.0),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "TwoDie_should_run_MBINIT_REPAIRCLK_and_detect_an_open_P_clock_lane_using_Xcelium"
      )
    }

    it(
      "should report die B's P clock lane with its driver turned off by register writes, and pass once restored, using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new TwoDieSimTop(
          new RepairClkDriverOffTestDriver,
          channelDelayPs = 40.0
        ),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "TwoDie_should_report_P_clock_lane_with_driver_off_by_registers_and_pass_once_restored_using_Xcelium"
      )
    }

    // The host's sweep through the generated helpers, at no offset and with
    // die B's clocks 50 ps behind, where the controller's REPAIRCLK on the
    // data phase samples within a few ps of the partner's edges.
    for (offsetPs <- Seq(0.0, 50.0))
      it(
        s"should find every clock lane's window from the host with die B's clocks ${offsetPs.round} ps behind using Xcelium"
      ) {
        implicit val p = Parameters.empty
        val workDir =
          Utils.buildRoot / s"TwoDie_RepairClkSweep_${offsetPs.round}ps"
        val probe = workDir / "probe.tcl"
        os.makeDir.all(workDir)
        // No waveforms, and past the driver's own timeout
        os.write.over(
          probe,
          s"run ${RepairClkSweep.timeoutCycles.toLong * 2000 + 1000000}\n"
        )
        Utils.simulate(
          new TwoDieSimTop(
            new RepairClkSweepTestDriver(offsetPs),
            channelDelayPs = 40.0
          ),
          Utils.writeXrunSimScriptWith(probe),
          workDir
        )
        RepairClkSpec.checkSweepLog(workDir / "sim" / "xrun.log")
      }
  }
}

object RepairClkSpec {

  /** The generated report's lines against the bench's own scoring of the same
    * captures: for every capture, `repairclk_lane <tag> <lane> <run>` on each
    * die must give the run the bench found (`rc_point <tag> A <P clock> <track>
    * B <P clock> <track>`), die A's tags 10000 up and B's 20000 up. The sweeps
    * must include captures on an edge as well as clean ones, and the run must
    * have finished.
    */
  def checkSweepLog(log: os.Path): Unit = {
    val lines = os.read.lines(log).map(_.trim)
    assert(lines.contains("TEST PASSED"), s"no TEST PASSED in $log")
    val numLanes = UcieTLParams().numLanes
    val track = PhyTest.trackLane(numLanes)
    val clkP = PhyTest.clkPSramLane(numLanes)
    val laneLine = "repairclk_lane (\\d+) (\\d+) (\\d+)".r
    val pointLine =
      "rc_point (\\d+) A (\\d+) (\\d+) B (\\d+) (\\d+)".r
    val printed = lines.collect { case laneLine(t, l, r) =>
      (t.toInt, l.toInt) -> r.toInt
    }.toMap
    val points = lines.collect { case pointLine(t, ap, at, bp, bt) =>
      (t.toInt, ap.toInt, at.toInt, bp.toInt, bt.toInt)
    }
    assert(points.length == 2 * RepairClkSweep.points.length + 2)
    // The capture with A's P clock trace open
    assert(printed.get((23001, clkP)).contains(0))
    for (
      (t, ap, at, bp, bt) <- points;
      (die, p, tr) <- Seq((10000, ap, at), (20000, bp, bt))
    ) {
      assert(
        printed.get((die + t, clkP)).contains(p),
        s"capture $t, die ${die / 10000}: P clock run ${printed
            .get((die + t, clkP))} printed, $p scored"
      )
      assert(
        printed.get((die + t, track)).contains(tr),
        s"capture $t, die ${die / 10000}: track run ${printed
            .get((die + t, track))} printed, $tr scored"
      )
    }
    val runs = printed.values.toSeq
    assert(runs.exists(_ < Codegen.repairClkDetect), "no capture on an edge")
    assert(runs.exists(_ >= Codegen.repairClkDetect), "no clean capture")
    println(
      s"repairclk: ${printed.size} printed lane results match the bench's scoring; ${runs
          .count(_ < Codegen.repairClkDetect)} on an edge"
    )
  }
}

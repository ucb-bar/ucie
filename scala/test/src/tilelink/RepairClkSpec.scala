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
import edu.berkeley.cs.uciedigital.phy.PhyBumpsIO

/** One direction of the package between two dies: every TX bump of one die to
  * the same RX bump of the other, through a transport delay. `clkPBroken` holds
  * the P clock lane low at the far end, as an open trace would. `faultData` and
  * `faultValid` invert bumps for as long as they are held, for a glitch on the
  * package.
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
       |  always @(txClkP or clkPBroken)
       |    rxClkP <= #(jittered(${numLanes + 2}, clk_rj_ps) + clk_extra_ps) txClkP & !clkPBroken;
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
  * references have; die B also has its own chip reset. The chip clock is
  * shared: no crossing joins the two dies' chip clocks, only each die's PHY
  * clocks to the partner's.
  */
class TwoDieTestHarness(channelDelayPs: Double, psij: Boolean = false)(implicit
    p: Parameters,
    includeDefaultModels: Boolean = true
) extends LazyModule {

  class Die(name: String) {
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
          sim = true,
          maxInflight = 1,
          psijTrackerLane = Option.when(psij)(4)
        ),
        Seq(AddressSet(0x0, 0xffffL)),
        TestHarness.beatBytes,
        TestHarness.beatBytes
      )
    ).suggestName(s"${name}_ucieTL")

    ucieTL.digitalClockNode := clockNode
    ucieTL.regNode := tltReg.node
    tlRam.node := ucieTL.clientNode
    ucieTL.managerNode := tltMb.node
  }

  val dieA = new Die("dieA")
  val dieB = new Die("dieB")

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
    })

    for (o <- dieA.clockNode.out) {
      o._1.clock := clock
      o._1.reset := reset
    }
    for (o <- dieB.clockNode.out) {
      o._1.clock := clock
      o._1.reset := io.resetB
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

  val codegen = new Codegen(new SystemVerilogFormatter)

  /** Die B's version of a clock with half period `halfPs`: die A's, started
    * `dieBPhasePs` later.
    */
  private def dieBClock(name: String, halfPs: Double): String =
    s"""  initial begin
       |    $name = 1'b0;
       |    #($dieBPhasePs);
       |    forever #($halfPs) $name = ~$name;
       |  end""".stripMargin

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
  ${name}_die dieB(.digitalClock(digitalClock), .regIntf(tltRegB), .mbIntf(tltMbB));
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
  always #1000 digitalClock = ~digitalClock;
  // Die A's analog bypass: the main clock it divides. 8 GHz unless the driver
  // says otherwise.
  always #${bypassHalfPeriodPs} ucieBypassClock = ~ucieBypassClock;
  always #${digitalBypassHalfPeriodPs} ucieDigitalBypassClock = ~ucieDigitalBypassClock;
  always #625 ucieSidebandBypassClock = ~ucieSidebandBypassClock;
  always #${refHalfPeriodPs} ucieRefClock = ~ucieRefClock;
  // Die B's clocks: the same, ${
          if (dieBPhasePs == 0.0) "in step with die A's"
          else s"$dieBPhasePs ps behind die A's"
        }.
${dieBClock("ucieBypassClockB", bypassHalfPeriodPs)}
${dieBClock("ucieDigitalBypassClockB", digitalBypassHalfPeriodPs)}
${dieBClock("ucieSidebandBypassClockB", 625.0)}
${dieBClock("ucieRefClockB", refHalfPeriodPs)}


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
    reset = 1'b0;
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
  * lane 4 of both dies.
  */
class TwoDieSimTop[T <: TwoDieTestDriver](
    driver: => T,
    channelDelayPs: Double,
    psij: Boolean = false
)(implicit
    p: Parameters,
    includeDefaultModels: Boolean = true
) extends RawModule {
  val drv = Module(driver)

  withClockAndReset(drv.digitalClock, drv.reset) {
    val harness = Module(
      LazyModule(new TwoDieTestHarness(channelDelayPs, psij)).module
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

// The RX half after the start: waits for the capture, reads RCKP and RTRK
// and scores them.
task automatic check_repairclk(input string die, output bit clkp_ok, output bit track_ok);
  reg [CAPTURE_BITS-1:0] p, t;
  reg [63:0] got;
  int rp, rt;
  wait_received(CAPTURE_WORDS, got);
  read_capture(`CLK_P_SRAM_LANE, p);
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
  }
}

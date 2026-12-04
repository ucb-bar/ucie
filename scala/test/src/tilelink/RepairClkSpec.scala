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
  * the P clock lane low at the far end, as an open trace would.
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
       |// delay on every bump, and an optional open P clock trace.
       |module DieToDieChannel (
       |  input [${numLanes - 1}:0] txData,
       |  input txValid,
       |  input txTrack,
       |  input txClkP,
       |  input txClkN,
       |  input sbTxClk,
       |  input sbTxData,
       |  input clkPBroken,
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
       |  always @(txData) rxData <= #(${delayPs}) txData;
       |  always @(txValid) rxValid <= #(${delayPs}) txValid;
       |  always @(txTrack) rxTrack <= #(${delayPs}) txTrack;
       |  always @(txClkP or clkPBroken) rxClkP <= #(${delayPs}) txClkP & !clkPBroken;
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
  * each other across two [[DieToDieChannel]]s. Both run off the same bypass and
  * reference clocks, as two chiplets sharing a package reference.
  */
class TwoDieTestHarness(channelDelayPs: Double)(implicit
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
          maxInflight = 1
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
      val regA = new TLTesterIO(TestHarness.tltParams)
      val mbA = new TLTesterIO(TestHarness.tltParams)
      val regB = new TLTesterIO(TestHarness.tltParams)
      val mbB = new TLTesterIO(TestHarness.tltParams)
      // Opens die A's P clock lane to die B.
      val clkPBrokenAtoB = Input(Bool())
      // Each forwarded clock as it reaches the far die's bump.
      val fwdClkAtoB = Output(Clock())
      val fwdClkBtoA = Output(Clock())
    })

    for (die <- Seq(dieA, dieB); o <- die.clockNode.out) {
      o._1.clock := clock
      o._1.reset := reset
    }
    io.regA <> dieA.tltReg.module.io
    io.mbA <> dieA.tltMb.module.io
    io.regB <> dieB.tltReg.module.io
    io.mbB <> dieB.tltMb.module.io

    val phyA = dieA.ucieTL.module.io.phy
    val phyB = dieB.ucieTL.module.io.phy
    for (phy <- Seq(phyA, phyB)) {
      phy.bypassClk := io.ucieBypassClock
      phy.digitalBypassClk := io.ucieDigitalBypassClock
      phy.sidebandBypassClk := io.ucieSidebandBypassClock
      phy.refClk := io.ucieRefClock
    }

    val numLanes = phyA.txData.length
    val aToB = Module(new DieToDieChannel(numLanes, channelDelayPs))
    aToB.suggestName("channelAtoB")
    aToB.connect(phyA, phyB)
    aToB.io.clkPBroken := io.clkPBrokenAtoB
    val bToA = Module(new DieToDieChannel(numLanes, channelDelayPs))
    bToA.suggestName("channelBtoA")
    bToA.connect(phyB, phyA)
    bToA.io.clkPBroken := false.B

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

  val tltRegA = IO(Flipped(new TLTesterIO(TestHarness.tltParams)))
  val tltMbA = IO(Flipped(new TLTesterIO(TestHarness.tltParams)))
  val tltRegB = IO(Flipped(new TLTesterIO(TestHarness.tltParams)))
  val tltMbB = IO(Flipped(new TLTesterIO(TestHarness.tltParams)))
  val clkPBrokenAtoB = IO(Output(Bool()))
  val fwdClkAtoB = IO(Input(Clock()))
  val fwdClkBtoA = IO(Input(Clock()))

  val codegen = new Codegen(new SystemVerilogFormatter)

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
  output reg reset,
  output reg clkPBrokenAtoB,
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
${Codegen.indent(topItems)}

  initial digitalClock = 1'b0;
  initial ucieBypassClock = 1'b0;
  initial ucieDigitalBypassClock = 1'b0;
  initial ucieSidebandBypassClock = 1'b0;
  initial ucieRefClock = 1'b0;
  initial clkPBrokenAtoB = 1'b0;
  always #1000 digitalClock = ~digitalClock;
  // 8 GHz analog bypass: the main clock each die divides.
  always #62.5 ucieBypassClock = ~ucieBypassClock;
  always #625 ucieDigitalBypassClock = ~ucieDigitalBypassClock;
  always #625 ucieSidebandBypassClock = ~ucieSidebandBypassClock;
  always #5000 ucieRefClock = ~ucieRefClock;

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
    repeat(5) @(posedge digitalClock);
    reset = 1'b0;
    repeat(5) @(posedge digitalClock);
${Codegen.indent(body, n = 2)}
    $$display("TEST PASSED");
    $$finish;
  end
endmodule
          """.trim
    )
}

class TwoDieSimTop[T <: TwoDieTestDriver](
    driver: => T,
    channelDelayPs: Double
)(implicit
    p: Parameters,
    includeDefaultModels: Boolean = true
) extends RawModule {
  val drv = Module(driver)

  withClockAndReset(drv.digitalClock, drv.reset) {
    val harness = Module(
      LazyModule(new TwoDieTestHarness(channelDelayPs)).module
    )
    harness.io.ucieBypassClock := drv.ucieBypassClock
    harness.io.ucieDigitalBypassClock := drv.ucieDigitalBypassClock
    harness.io.ucieSidebandBypassClock := drv.ucieSidebandBypassClock
    harness.io.ucieRefClock := drv.ucieRefClock
    harness.io.regA <> drv.tltRegA
    harness.io.mbA <> drv.tltMbA
    harness.io.regB <> drv.tltRegB
    harness.io.mbB <> drv.tltMbB
    harness.io.clkPBrokenAtoB := drv.clkPBrokenAtoB
    drv.fwdClkAtoB := harness.io.fwdClkAtoB
    drv.fwdClkBtoA := harness.io.fwdClkBtoA
  }
}

/** UCIe's MBINIT.REPAIRCLK between two dies, with the repair this PHY offers:
  * an RX whose forwarded clock fails runs on its own die's TX clock instead.
  *
  * Both dies run at 4 GT/s, the rate UCIe trains MBINIT at: the 8 GHz main
  * clock divided by 4, a 2 GHz forwarded clock. Each step runs on both dies at
  * once, as in UCIe both partners train together:
  *
  *   1. Each RX moves onto its own die's TX clock (`rxClkFromTxQ`), since the
  *      forwarded clock is what is on trial, and arms its capture to start on
  *      the first word with a one on track or the P clock lane
  *      (`RxStartMode.clkRepair`). 2. Each TX sends 128 iterations of the clock
  *      repair pattern (16 clock cycles, then 8 cycles low: 48 UI) on its P
  *      clock lane and track, from its pattern SRAM (`txClkPFromSram`).
  *      Everything else stays low. 3. Software reads each RX's capture of the P
  *      clock lane and track and looks for 16 iterations in a row, at any
  *      alignment, as UCIe asks. 4. The repair: an RX whose P clock lane passed
  *      goes back onto the forwarded clock; one whose lane failed stays on its
  *      own TX clock. 5. LFSR traffic both ways, scored by each RX, shows both
  *      links work.
  *
  * Run twice: with both links whole, then with die A's P clock trace to die B
  * open. The second time die B must fail RCKP, pass RTRK, stay on its own TX
  * clock and still receive clean traffic. The channel delays every bump, so no
  * die samples its partner in the phase a loopback would give.
  *
  * The PHY has no N clock receiver and no redundant clock lane, so only RCKP
  * and RTRK are checked, and a failed track lane is reported, not repaired.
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
  apply_repair(a_p, b_p);
  traffic(0, 0);

  $display("== Die A's P clock trace to die B open ==");
  clkPBrokenAtoB = 1'b1;
  repairclk(a_p, a_t, b_p, b_t);
  assert(a_p && a_t && !b_p && b_t)
    else $fatal(1, "expected only B's RCKP to fail: A RCKP %0d RTRK %0d, B RCKP %0d RTRK %0d",
                a_p, a_t, b_p, b_t);
  apply_repair(a_p, b_p);
  traffic(0, 1);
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
// clock divided by 4, so a 2 GHz TX clock and forwarded clock.
task automatic setup_mbinit_rate();
  setup_ucie();
  set_main_clk(3, 2);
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
task automatic check_lfsr(input string die, input longint packets, input bit on_tx_clk);
  reg [63:0] got, errored, bits0;
  wait_received(packets, got);
  `READ_UCIE(regDrv, `RX_LANE_ERRORED, errored);
  `READ_UCIE(regDrv, `RX_BIT_ERRORS, bits0);
  $display("  die %s RX on %s: %0d of %0d packets, lanes errored 0x%0x, lane 0 bit errors %0d",
           die, on_tx_clk ? "its own TX clock" : "the forwarded clock",
           got, packets, errored, bits0);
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

// The repair: each RX back onto the forwarded clock if its RCKP passed,
// otherwise left on its own TX clock.
task automatic apply_repair(input bit a_p, input bit b_p);
  $display("  repair: die A RX on %s, die B RX on %s",
           a_p ? "the forwarded clock" : "its own TX clock",
           b_p ? "the forwarded clock" : "its own TX clock");
  fork
    dieA.set_rx_clk_src(!a_p);
    dieB.set_rx_clk_src(!b_p);
  join
endtask

// LFSR traffic both ways at once, scored by each RX. `a_tx`/`b_tx` say which
// RX runs on its own TX clock, for the report.
task automatic traffic(input bit a_tx, input bit b_tx);
  fork
    dieA.arm_lfsr(TRAFFIC_PACKETS);
    dieB.arm_lfsr(TRAFFIC_PACKETS);
  join
  fork
    dieA.tx_go();
    dieB.tx_go();
  join
  fork
    dieA.check_lfsr("A", TRAFFIC_PACKETS, a_tx);
    dieB.check_lfsr("B", TRAFFIC_PACKETS, b_tx);
  join
endtask
"""
}

class RepairClkSpec extends AnyFunSpec {
  describe("Two dies") {
    it(
      "should run MBINIT.REPAIRCLK at 4 GT/s and repair an open P clock lane using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new TwoDieSimTop(new RepairClkTestDriver, channelDelayPs = 40.0),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "TwoDie_should_run_MBINIT_REPAIRCLK_and_repair_an_open_P_clock_lane_using_Xcelium"
      )
    }
  }
}

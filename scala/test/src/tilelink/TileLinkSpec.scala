package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._
import chisel3.experimental.BundleLiterals._

import org.scalatest.funspec.AnyFunSpec
import org.chipsalliance.diplomacy.lazymodule._
import org.chipsalliance.diplomacy._
import org.chipsalliance.cde.config.Parameters
import freechips.rocketchip.prci._
import edu.berkeley.cs.uciedigital.tilelink._
import edu.berkeley.cs.uciedigital.phytest.DebugBumpsIO
import edu.berkeley.cs.chippy.{
  TLTesterParams,
  TLTester,
  TLTesterIO,
  TLTesterReq,
  TLTesterResp,
  TLDriver,
  TLRequestDescriptor,
  TLBackpressureTestWidget
}
import chisel3.simulator.ChiselSim
import chisel3.simulator.HasSimulator
import chisel3.simulator.HasSimulator.simulators.verilator
import svsim.CommonCompilationSettings
import svsim.verilator.Backend.CompilationSettings
import _root_.circt.stage.ChiselStage
import edu.berkeley.cs.uciedigital.{AmsLevel, Utils}
import chisel3.testing.HasTestingDirectory
import java.nio.file.Paths
import freechips.rocketchip.tilelink._
import freechips.rocketchip.diplomacy.IdRange
import freechips.rocketchip.diplomacy.AddressSet
import chisel3.stage.DesignAnnotation

abstract class TestDriver extends ExtModule {
  val digitalClock = IO(Output(Clock()))
  val ucieBypassClock = IO(Output(Clock()))
  val ucieDigitalBypassClock = IO(Output(Clock()))
  val ucieSidebandBypassClock = IO(Output(Clock()))
  // 100 MHz reference for the clocking tile's PLL. Unused while the tile is
  // bypassed (its reset default); present so the PLL path can be tested
  // without rewiring the harness.
  val ucieRefClock = IO(Output(Clock()))
  val reset = IO(Output(Reset()))

  def regReqs: Seq[TLRequestDescriptor] = Seq.empty
  def mbReqs: Seq[TLRequestDescriptor] = Seq.empty
  def mbMaxInflight: Int = 1
  def stallCycles: Int = 0

  /** Whether the harness fits the external resistor on the ZQ bump. */
  def zqResistorFitted: Boolean = true
}

/** SystemVerilog every `SVTestDriver`-style stimulus starts with: the register
  * map, the TileLink tester bus and its driver module, and the register access
  * macros. Shared so that a driver with more than one die builds on the same
  * tasks.
  */
object SVTestbench {
  def header(codegen: Codegen): String =
    s"""
`timescale 1ps/100fs

function string basename(string path);
  int idx;
  idx = path.len() - 1;
  while (idx >= 0 && path[idx] != "/" && path[idx] != "\\\\")
    idx--;

  if (idx >= 0)
    return path.substr(idx+1, path.len()-1);
  else
    return path;
endfunction

`define UCIE_Q1_BASE 64'h200000
${codegen.formatDefines()}

interface tltBus (
  output reg [63:0] req_bits_addr,
  output reg [63:0] req_bits_data,
  output reg req_bits_is_write,
  output reg req_valid,
  input req_ready,
  input [63:0] resp_bits_data,
  input resp_valid,
  output reg resp_ready
);
endinterface

module TLTDriver(
  input clock,
  tltBus intf
);
  // Extra time before each access, for a bench that models slower software
  // (a core reaching the registers through its own buses). 0: none.
  realtime access_delay = 0;
  task op(input [63:0] addr, input [63:0] data, input is_write, input string ctx, output [63:0] resp_data);
    begin
      // Declared and cleared separately. Task variables are static, so an
      // initializer would run only once, at time zero, leaving the flag set
      // from the previous call.
      bit got_resp;
      got_resp = 1'b0;
      if (access_delay > 0) #(access_delay);
      // Drive on the falling edge, and sample only after a settling delay.
      // Driving on the rising edge races the DUT: the next request could
      // appear in the cycle that answered the last one, reusing a source ID
      // the TileLink monitor still counts as in flight.
      @(negedge clock);
      intf.resp_ready = 1'b1;
      intf.req_valid = 1'b1;
      intf.req_bits_addr = addr;
      intf.req_bits_data = data;
      intf.req_bits_is_write = is_write;
      // Bounded well above a TileLink round trip over the sideband, which
      // shifts a whole frame out one bit per cycle in each direction.
      for (int i = 0; i < 10000; i++) begin
        #10;
        if (intf.req_ready) begin
          // Check for same-cycle resp (possible with regnode)
          if (intf.resp_valid) begin
            got_resp = 1'b1;
            resp_data = intf.resp_bits_data;
          end
          break;
        end
        @(negedge clock);
      end
      assert(intf.req_ready) else $$fatal(1, "Timeout waiting for TLT request to be ready: %s", ctx);
      // The request transfers on the coming posedge; drop req_valid after it.
      @(negedge clock);
      intf.req_valid = 1'b0;
      if (!got_resp) begin
        for (int i = 0; i < 10000; i++) begin
          #10;
          if (intf.resp_valid) begin
            got_resp = 1'b1;
            resp_data = intf.resp_bits_data;
            break;
          end
          @(negedge clock);
        end
      end
      assert(got_resp) else $$fatal(1, "Timeout waiting for TLT response to be valid: %s", ctx);
    end
  endtask
  task write(input [63:0] addr, input [63:0] data, input string ctx);
    begin
      reg [63:0] discard;
      op(addr, data, 1'b1, ctx, discard);
      // @(negedge clock);
    end
  endtask
  task read(input [63:0] addr, output [63:0] result, input string ctx);
    begin
      op(addr, 64'b0, 1'b0, ctx, result);
      // @(negedge clock);
    end
  endtask
  task expect_data(input [63:0] addr, input [63:0] data, input string ctx);
    begin
      reg [63:0] result;
      read(addr, result, ctx);
      assert(result === data) else begin
        $$fatal(1, "Expected 0x%X, got 0x%X: %s", data, result, ctx);
      end
    end
  endtask
  task write_ucie(input [63:0] addr, input [63:0] data, input string ctx);
    begin
      write(`UCIE_Q1_BASE + addr, data, ctx);
    end
  endtask
  task read_ucie(input [63:0] addr, output [63:0] result, input string ctx);
    begin
      read(`UCIE_Q1_BASE + addr, result, ctx);
    end
  endtask
  task expect_ucie(input [63:0] addr, input [63:0] data, input string ctx);
    begin
      expect_data(`UCIE_Q1_BASE + addr, data, ctx);
    end
  endtask
  initial begin
    intf.req_bits_addr = 64'b0;
    intf.req_bits_data = 64'b0;
    intf.req_bits_is_write = 64'b0;
    intf.req_valid = 1'b0;
    intf.resp_ready = 1'b0;
  end
endmodule
""".trim

  val macros: String =
    s"""
  `define WRITE(drv, addr, data) drv.write(addr, data, $$sformatf("%s:%0d", basename(`__FILE__), `__LINE__))
  `define READ(drv, addr, result) drv.read(addr, result, $$sformatf("%s:%0d", basename(`__FILE__), `__LINE__))
  `define EXPECT(drv, addr, data) drv.expect_data(addr, data, $$sformatf("%s:%0d", basename(`__FILE__), `__LINE__))
  `define WRITE_MSG(drv, addr, data, msg) drv.write(addr, data, $$sformatf("%s (%s:%0d)", msg, basename(`__FILE__), `__LINE__))
  `define READ_MSG(drv, addr, result, msg) drv.read(addr, result, $$sformatf("%s (%s:%0d)", msg, basename(`__FILE__), `__LINE__))
  `define EXPECT_MSG(drv, addr, data, msg) drv.expect_data(addr, data, $$sformatf("%s (%s:%0d)", msg, basename(`__FILE__), `__LINE__))
  `define WRITE_UCIE(drv, addr, data) drv.write_ucie(addr, data, $$sformatf("%s:%0d", basename(`__FILE__), `__LINE__))
  `define READ_UCIE(drv, addr, result) drv.read_ucie(addr, result, $$sformatf("%s:%0d", basename(`__FILE__), `__LINE__))
  `define EXPECT_UCIE(drv, addr, data) drv.expect_ucie(addr, data, $$sformatf("%s:%0d", basename(`__FILE__), `__LINE__))
  `define WRITE_UCIE_MSG(drv, addr, data, msg) drv.write_ucie(addr, data, $$sformatf("%s (%s:%0d)", msg, basename(`__FILE__), `__LINE__))
  `define READ_UCIE_MSG(drv, addr, result, msg) drv.read_ucie(addr, result, $$sformatf("%s (%s:%0d)", msg, basename(`__FILE__), `__LINE__))
  `define EXPECT_UCIE_MSG(drv, addr, data, msg) drv.expect_ucie(addr, data, $$sformatf("%s (%s:%0d)", msg, basename(`__FILE__), `__LINE__))
""".stripPrefix("\n").stripSuffix("\n")
}

abstract class SVTestDriver extends TestDriver {

  /** Half period of the analog bypass clock, in ps. 62.5 is 8 GHz, or 16 GT/s
    * undivided. A driver overrides it to run at another rate without changing
    * the design's reset defaults.
    */
  def bypassHalfPeriodPs: Double = 62.5

  /** Half period of the digital bypass clock, the PHY test clock out of reset,
    * in ps: 800 MHz unless a driver says otherwise.
    */
  def digitalBypassHalfPeriodPs: Double = 625.0

  /** Chip clock cycles before the run is called hung. */
  def timeoutCycles: Int = 100000

  /** Whether to dump waveforms outside FSDB builds. A full dump of a long run
    * at 8 GHz is too large to be useful.
    */
  def dumpWaves: Boolean = true

  /** Whether the PLLs' 100 MHz reference runs. Without it the pin is held low,
    * as on a board whose reference is missing.
    */
  def refClockRunning: Boolean = true

  /** Whether the stimulus can stop and restart the three bypass clocks, as a
    * board's generators are switched off and on: `bypass_run`, `dig_bypass_run`
    * and `sb_bypass_run`, each 1 out of reset. A stopped pin holds the level it
    * stopped at.
    */
  def stoppableBypassClocks: Boolean = false

  val tltReg = IO(Flipped(new TLTesterIO(TestHarness.tltParams)))
  val tltMb = IO(Flipped(new TLTesterIO(TestHarness.tltParams)))

  val codegen = new Codegen(new SystemVerilogFormatter)

  /** Emits this driver as a SystemVerilog module.
    *
    * `body` is the stimulus, inlined into an `initial` block after reset, so it
    * cannot declare subroutines. `moduleItems` goes at module scope next to the
    * sequences `Codegen` emits; put a driver's own tasks there.
    */
  def setStimulus(name: String, body: String, moduleItems: String = "") =
    setInline(
      s"${name}.sv",
      s"""
${SVTestbench.header(codegen)}

module ${name}(
  output reg digitalClock,
  output reg ucieBypassClock,
  output reg ucieDigitalBypassClock,
  output reg ucieSidebandBypassClock,
  output reg ucieRefClock,
  output reg reset,

  output reg [63:0] tltReg_req_bits_addr,
  output reg [63:0] tltReg_req_bits_data,
  output reg tltReg_req_bits_is_write,
  output reg tltReg_req_valid,
  input tltReg_req_ready,
  input [63:0] tltReg_resp_bits_data,
  input tltReg_resp_valid,
  output reg tltReg_resp_ready,

  output reg [63:0] tltMb_req_bits_addr,
  output reg [63:0] tltMb_req_bits_data,
  output reg tltMb_req_bits_is_write,
  output reg tltMb_req_valid,
  input tltMb_req_ready,
  input [63:0] tltMb_resp_bits_data,
  input tltMb_resp_valid,
  output reg tltMb_resp_ready
);
  tltBus tltReg(
    .req_bits_addr(tltReg_req_bits_addr),
    .req_bits_data(tltReg_req_bits_data),
    .req_bits_is_write(tltReg_req_bits_is_write),
    .req_valid(tltReg_req_valid),
    .req_ready(tltReg_req_ready),
    .resp_bits_data(tltReg_resp_bits_data),
    .resp_valid(tltReg_resp_valid),
    .resp_ready(tltReg_resp_ready)
  );
  tltBus tltMb(
    .req_bits_addr(tltMb_req_bits_addr),
    .req_bits_data(tltMb_req_bits_data),
    .req_bits_is_write(tltMb_req_bits_is_write),
    .req_valid(tltMb_req_valid),
    .req_ready(tltMb_req_ready),
    .resp_bits_data(tltMb_resp_bits_data),
    .resp_valid(tltMb_resp_valid),
    .resp_ready(tltMb_resp_ready)
  );
  TLTDriver regDrv (.clock(digitalClock), .intf(tltReg));
  TLTDriver mbDrv(.clock(digitalClock), .intf(tltMb));
${SVTestbench.macros}
${Codegen.indent(codegen.formatFns())}
${Codegen.indent(moduleItems)}
  initial digitalClock = 1'b0;
  initial ucieBypassClock = 1'b0;
  initial ucieDigitalBypassClock = 1'b0;
  initial ucieSidebandBypassClock = 1'b0;
  initial ucieRefClock = 1'b0;
  always #1000 digitalClock = ~digitalClock;
${
          if (stoppableBypassClocks)
            s"""  bit bypass_run = 1'b1, dig_bypass_run = 1'b1, sb_bypass_run = 1'b1;
  always #${bypassHalfPeriodPs} if (bypass_run) ucieBypassClock = ~ucieBypassClock;
  always #${digitalBypassHalfPeriodPs} if (dig_bypass_run) ucieDigitalBypassClock = ~ucieDigitalBypassClock;
  // 800 MHz sideband bypass.
  always #625 if (sb_bypass_run) ucieSidebandBypassClock = ~ucieSidebandBypassClock;"""
          else
            s"""  always #${bypassHalfPeriodPs} ucieBypassClock = ~ucieBypassClock;
  always #${digitalBypassHalfPeriodPs} ucieDigitalBypassClock = ~ucieDigitalBypassClock;
  // 800 MHz sideband bypass.
  always #625 ucieSidebandBypassClock = ~ucieSidebandBypassClock;"""
        }
${
          if (refClockRunning)
            "  // 100 MHz: the PLL multiplies this by 80 to reach 8 GHz.\n  always #5000 ucieRefClock = ~ucieRefClock;"
          else "  // No reference clock: the pin stays low."
        }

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
      $$fsdbDumpvars(0, SimTop, "+all");
    end
`else${
          if (dumpWaves) "\n    $dumpfile(\"trace.vcd\");\n    $dumpvars(0);"
          else ""
        }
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

/** `driver` on a [[TestHarness]]; `psij` gives its link the PSIJ tracker (RX
  * data lane 4) and trainer PLL.
  */
class SimTop[T <: SVTestDriver](
    driver: => T,
    psij: Boolean = false
)(implicit
    p: Parameters,
    includeDefaultModels: Boolean = true
) extends RawModule {
  val drv = Module(driver)

  withClockAndReset(drv.digitalClock, drv.reset) {
    val harness = Module(
      LazyModule(
        new TestHarness(psij, zqResistorFitted = drv.zqResistorFitted)
      ).module
    )
    harness.io.ucieBypassClock := drv.ucieBypassClock
    harness.io.ucieDigitalBypassClock := drv.ucieDigitalBypassClock
    harness.io.ucieSidebandBypassClock := drv.ucieSidebandBypassClock
    harness.io.ucieRefClock := drv.ucieRefClock
    harness.io.reg <> drv.tltReg
    harness.io.mb <> drv.tltMb
  }
}

object TestHarness {
  val tltParams = TLTesterParams(addrWidth = 64, dataWidth = 64)
  val beatBytes = 8
}

/** One die with its PHY looped back, and the ZQ calibration, with the external
  * resistor on the ZQ bump if `zqResistorFitted`. `psij` gives its link the
  * PSIJ tracker (RX data lane 4) and trainer PLL.
  */
class TestHarness(psij: Boolean = false, zqResistorFitted: Boolean = true)(
    implicit
    p: Parameters,
    includeDefaultModels: Boolean = true
) extends LazyModule {

  val clockNode = ClockSourceNode(Seq(ClockSourceParameters()))
  val tltReg = LazyModule(
    new TLTester(TestHarness.tltParams, TestHarness.beatBytes)
  )
  val tltMb = LazyModule(
    new TLTester(TestHarness.tltParams, TestHarness.beatBytes)
  )
  val tlRam =
    LazyModule(
      new TLRAM(
        AddressSet(0x0, 0xffffL),
        beatBytes = UcieTLFrame.beatBytes,
        cacheable = false
      )
    )
  val ucieTL = LazyModule(
    new UcieTL(
      UcieTLParams(
        includeDefaultModels = includeDefaultModels,
        sim = true,
        maxInflight = 1,
        psijTrackerLane = Option.when(psij)(4),
        hasPsijPll = psij,
        hasZqCal = true
      ),
      Seq(AddressSet(0x0, 0xffffL)),
      UcieTLFrame.beatBytes,
      UcieTLFrame.beatBytes
    )
  )

  ucieTL.digitalClockNode := clockNode
  ucieTL.regNode := tltReg.node
  tlRam.node := ucieTL.clientNode
  ucieTL.managerNode := TLWidthWidget(TestHarness.beatBytes) := tltMb.node

  lazy val module = new Impl
  class Impl extends LazyModuleImp(this) {
    val io = IO(new Bundle {
      val ucieBypassClock = Input(Clock())
      val ucieDigitalBypassClock = Input(Clock())
      val ucieSidebandBypassClock = Input(Clock())
      val ucieRefClock = Input(Clock())
      val reg = new TLTesterIO(TestHarness.tltParams)
      val mb = new TLTesterIO(TestHarness.tltParams)
      // Brought out so the observation bumps show up in a waveform rather than
      // dangling. Nothing in the harness reads them.
      val debug = new DebugBumpsIO
    })

    for (o <- clockNode.out) {
      o._1.clock := clock
      o._1.reset := reset
    }

    io.reg <> tltReg.module.io
    io.mb <> tltMb.module.io
    io.debug := ucieTL.module.io.debug

    // Loopback
    ucieTL.module.io.phy.rxData := ucieTL.module.io.phy.txData
    ucieTL.module.io.phy.rxValid := ucieTL.module.io.phy.txValid
    ucieTL.module.io.phy.rxTrack := ucieTL.module.io.phy.txTrack
    ucieTL.module.io.phy.rxClkP := ucieTL.module.io.phy.txClkP
    ucieTL.module.io.phy.rxClkN := ucieTL.module.io.phy.txClkN
    ucieTL.module.io.phy.sbRxClk := ucieTL.module.io.phy.sbTxClk
    ucieTL.module.io.phy.sbRxData := ucieTL.module.io.phy.sbTxData
    ucieTL.module.io.phy.bypassClk := io.ucieBypassClock
    ucieTL.module.io.phy.digitalBypassClk := io.ucieDigitalBypassClock
    // The sideband runs at its own rate; these tests drive it from the same
    // 800 MHz source the digital bypass used to be.
    ucieTL.module.io.phy.sidebandBypassClk := io.ucieSidebandBypassClock
    ucieTL.module.io.phy.refClk := io.ucieRefClock
    // A board's resistor, or none
    ucieTL.module.io.zq_cal_50ohm.get := zqResistorFitted.B
  }
}

class ScalaTestDriver extends TestDriver {
  override def desiredName = "ScalaTestDriver"
  setInline(
    "ScalaTestDriver.sv",
    s"""
`timescale 1ps/100fs

module ScalaTestDriver(
  output reg digitalClock,
  output reg ucieBypassClock,
  output reg ucieDigitalBypassClock,
  output reg ucieSidebandBypassClock,
  output reg ucieRefClock,
  output reg reset
);
  initial digitalClock = 1'b0;
  initial ucieBypassClock = 1'b0;
  initial ucieDigitalBypassClock = 1'b0;
  initial ucieSidebandBypassClock = 1'b0;
  initial ucieRefClock = 1'b0;
  always #1000 digitalClock = ~digitalClock;
  always #62.5 ucieBypassClock = ~ucieBypassClock;
  always #625 ucieDigitalBypassClock = ~ucieDigitalBypassClock;
  // 800 MHz sideband bypass.
  always #625 ucieSidebandBypassClock = ~ucieSidebandBypassClock;
  // 100 MHz: the PLL multiplies this by 80 to reach 8 GHz.
  always #5000 ucieRefClock = ~ucieRefClock;

  initial begin
    repeat(100000) @(posedge digitalClock);
    $$fatal(1, "Timeout");
  end

  initial begin
`ifdef FSDB
    begin
      string fsdbfile;
      if (!$$value$$plusargs("fsdbfile=%s", fsdbfile)) fsdbfile = "waveform.fsdb";
      $$fsdbDumpfile(fsdbfile);
      $$fsdbDumpvars(0, ScalaSimTop, "+all");
    end
`else
    $$dumpfile("trace.vcd");
    $$dumpvars(0);
`endif
    reset = 1'b1;
    repeat(5) @(posedge digitalClock);
    reset = 1'b0;
  end
endmodule
""".trim
  )
}

class ScalaTestHarness(
    regReqs: Seq[TLRequestDescriptor],
    mbReqs: Seq[TLRequestDescriptor],
    delayCycles: Int = 32,
    startupDelayCycles: Int = 8,
    mbMaxInflight: Int = 1,
    stallCycles: Int = 0,
    protocols: Seq[UcieProtocolFactory] = Seq(UcieTLProtocol)
)(implicit p: Parameters, includeDefaultModels: Boolean = true)
    extends LazyModule {

  val clockNode = ClockSourceNode(Seq(ClockSourceParameters()))
  val regDriver = LazyModule(new TLDriver(regReqs))
  val mbDriver = LazyModule(new TLDriver(mbReqs, mbMaxInflight))
  val tlRam =
    LazyModule(
      new TLRAM(
        AddressSet(0x0, 0xffffL),
        beatBytes = UcieTLFrame.beatBytes,
        cacheable = false
      )
    )
  val ucieTL = LazyModule(
    new UcieTL(
      UcieTLParams(
        includeDefaultModels = includeDefaultModels,
        sim = true,
        maxInflight = mbMaxInflight,
        protocols = protocols
      ),
      Seq(AddressSet(0x0, 0xffffL)),
      UcieTLFrame.beatBytes,
      UcieTLFrame.beatBytes
    )
  )
  val backpressure = LazyModule(new TLBackpressureTestWidget(stallCycles))

  ucieTL.digitalClockNode := clockNode
  ucieTL.regNode := regDriver.node
  backpressure.node := ucieTL.clientNode
  // Block-sized transfers, as a system bus takes; DMA moves 64-byte packets
  tlRam.node := TLFragmenter(UcieTLFrame.beatBytes, 64) := backpressure.node
  ucieTL.managerNode := TLWidthWidget(TestHarness.beatBytes) := mbDriver.node

  lazy val module = new Impl
  class Impl extends LazyModuleImp(this) {
    val io = IO(new Bundle {
      val ucieBypassClock = Input(Clock())
      val ucieDigitalBypassClock = Input(Clock())
      val ucieSidebandBypassClock = Input(Clock())
      val ucieRefClock = Input(Clock())
      val finished = Output(Bool())
    })

    for (o <- clockNode.out) {
      o._1.clock := clock
      o._1.reset := reset
    }

    // Wait a few cycles before starting regDriver, so the PHY's digital reset
    // synchronizer has time to deassert ucieRst (which clocks the regs module).
    val startupCounter = RegInit(0.U(log2Up(startupDelayCycles + 1).W))
    when(startupCounter < startupDelayCycles.U) {
      startupCounter := startupCounter + 1.U
    }
    val startupReady = startupCounter === startupDelayCycles.U

    val delayCounter = RegInit(0.U(log2Up(delayCycles + 1).W))
    when(regDriver.module.io.finished && delayCounter < delayCycles.U) {
      delayCounter := delayCounter + 1.U
    }

    regDriver.module.io.start := startupReady
    mbDriver.module.io.start := delayCounter === delayCycles.U
    io.finished := mbDriver.module.io.finished

    when(io.finished) {
      printf("TEST PASSED\n")
      chisel3.stop()
    }

    ucieTL.module.io.phy.rxData := ucieTL.module.io.phy.txData
    ucieTL.module.io.phy.rxValid := ucieTL.module.io.phy.txValid
    ucieTL.module.io.phy.rxTrack := ucieTL.module.io.phy.txTrack
    ucieTL.module.io.phy.rxClkP := ucieTL.module.io.phy.txClkP
    ucieTL.module.io.phy.rxClkN := ucieTL.module.io.phy.txClkN
    ucieTL.module.io.phy.sbRxClk := ucieTL.module.io.phy.sbTxClk
    ucieTL.module.io.phy.sbRxData := ucieTL.module.io.phy.sbTxData
    ucieTL.module.io.phy.bypassClk := io.ucieBypassClock
    ucieTL.module.io.phy.digitalBypassClk := io.ucieDigitalBypassClock
    // The sideband runs at its own rate; these tests drive it from the same
    // 800 MHz source the digital bypass used to be.
    ucieTL.module.io.phy.sidebandBypassClk := io.ucieSidebandBypassClock
    ucieTL.module.io.phy.refClk := io.ucieRefClock
  }
}

class ScalaSimTop[T <: ScalaTestDriver](
    driver: => T,
    protocols: Seq[UcieProtocolFactory] = Seq(UcieTLProtocol)
)(implicit
    p: Parameters,
    includeDefaultModels: Boolean = true
) extends RawModule {
  val drv = Module(driver)

  withClockAndReset(drv.digitalClock, drv.reset) {
    val ucie_harness = Module(
      LazyModule(
        new ScalaTestHarness(
          regReqs = drv.regReqs,
          mbReqs = drv.mbReqs,
          mbMaxInflight = drv.mbMaxInflight,
          stallCycles = drv.stallCycles,
          protocols = protocols
        )
      ).module
    )
    ucie_harness.io.ucieBypassClock := drv.ucieBypassClock
    ucie_harness.io.ucieDigitalBypassClock := drv.ucieDigitalBypassClock
    ucie_harness.io.ucieSidebandBypassClock := drv.ucieSidebandBypassClock
    ucie_harness.io.ucieRefClock := drv.ucieRefClock
  }
}

class ScalaTlSimpleTestDriver extends ScalaTestDriver {
  override def regReqs = Codegen.tlSimpleRegReqs
  override def mbReqs = Codegen.tlSimpleMbReqs
}

// Selects protocols(1) before bringing the link up
class ScalaTlSelectTestDriver extends ScalaTlSimpleTestDriver {
  override def regReqs =
    ScalaTlSelectTestDriver.select +: Codegen.tlSimpleRegReqs
}

class ScalaTlSelectSidebandTestDriver extends ScalaTlSidebandTestDriver {
  override def regReqs =
    ScalaTlSelectTestDriver.select +: Codegen.tlSidebandRegReqs
}

object ScalaTlSelectTestDriver {
  val select = TLRequestDescriptor(
    UcieTLParams().address + UcieProtocolRegs.offset,
    isWrite = true,
    data = 1
  )
}

// Selects the DMA protocol (protocols(1)), loops 4 packets through the
// mainband and reads back the counts, then switches back to TL for the
// mainband requests
class ScalaDmaTestDriver extends ScalaTestDriver {
  override def regReqs =
    ScalaTlSelectTestDriver.select +: (Codegen.tlSimpleRegReqs ++ ScalaDmaTestDriver.reqs)
  override def mbReqs = Codegen.tlSimpleMbReqs
}

object ScalaDmaTestDriver {
  def reg(name: String): BigInt =
    UcieTLParams().address + UcieProtocolRegs.protocolOffset(1) + UcieDma
      .offset(name)
  def write(name: String, value: BigInt) =
    TLRequestDescriptor(reg(name), isWrite = true, data = value)
  def read(name: String, value: BigInt) =
    TLRequestDescriptor(reg(name), isWrite = false, data = value)
  val reqs = Seq(
    write("dmaRxBase", 0x8000),
    write("dmaRxSize", 0x1000),
    write("dmaRxEnable", 1),
    write("dmaTxBase", 0),
    write("dmaTxCount", 4),
    write("dmaTxGo", 1)
  ) ++ Seq.fill(300)(
    write("dmaTxGap", 0)
  ) ++ Seq( // Time for the packets to land
    read("dmaTxSent", 4),
    read("dmaRxCount", 4),
    read("dmaRxDropped", 0),
    read("dmaRxBusError", 0),
    ScalaTlSelectTestDriver.select.copy(data = 0)
  )
}

class ScalaTlSidebandTestDriver extends ScalaTestDriver {
  override def regReqs = Codegen.tlSidebandRegReqs
  override def mbReqs = Codegen.tlSimpleMbReqs
}

class ScalaTlLongTestDriver extends ScalaTestDriver {
  override def regReqs = Codegen.tlSimpleRegReqs
  override def mbReqs = Codegen.tlLongMbReqs
  override def mbMaxInflight = 32
}

class ScalaTlLongSidebandTestDriver extends ScalaTlLongTestDriver {
  override def regReqs = Codegen.tlSidebandRegReqs
}

class ScalaTlLongStallTestDriver extends ScalaTlLongTestDriver {
  override def stallCycles = 1024
}

class MmioSimpleTestDriver extends SVTestDriver {
  setStimulus(
    "MmioSimpleTestDriver",
    """
`WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
`EXPECT_UCIE(regDrv, `TEST_TARGET, 64'h0);
`WRITE_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'hdeadbeef);
`EXPECT_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'hdeadbeef);
          """.trim
  )
}

/** Quickly checks two things training depends on that the Verilator tests and a
  * single `run_lfsr` miss: every packet of a run is counted, and a lane reads
  * clean after its delay moves across the eye and back.
  *
  * Takes about three minutes against `models/eye`; the full sweep takes fifty.
  */
/** A burst sent with the RX clock gated is not received, and once the clock is
  * back, every packet is counted again.
  *
  * Everything on the RX divided clock stops with the clock, including the RX
  * datapath reset's synchronizer and the queue's PHY end, so recovery is the
  * main check. Bring-up gates the RX clock around every RX divider realign.
  */
class RxClkGateTestDriver extends SVTestDriver {
  // A run with the RX clock gated polls `run_lfsr`'s settle and packet waits
  // to their ends.
  override def timeoutCycles: Int = 400000
  setStimulus(
    "RxClkGateTestDriver",
    """
begin : rx_clk_gate
  reg [63:0] sent;
  reg [63:0] got;
  reg [63:0] errored;

  setup_ucie();
  seed_lfsrs();

  run_lfsr(`TRAIN_PACKETS);
  `READ_UCIE(regDrv, `TX_PACKETS_SENT, sent);
  `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, got);
  $display("RX clock running: tx sent %0d, rx received %0d", sent, got);
  assert(sent == `TRAIN_PACKETS && got == sent)
    else $fatal(1, "%0d of %0d packets received with the RX clock running", got, sent);

  set_rx_clk_en(0);
  run_lfsr(`TRAIN_PACKETS);
  `READ_UCIE(regDrv, `TX_PACKETS_SENT, sent);
  `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, got);
  $display("RX clock gated: tx sent %0d, rx received %0d", sent, got);
  assert(sent == `TRAIN_PACKETS && got == 0)
    else $fatal(1, "%0d packets received with the RX clock gated", got);

  // The first run after the clock returns must already be whole: `run_lfsr`'s
  // settle wait covers the RX datapath reset's release.
  set_rx_clk_en(1);
  run_lfsr(`TRAIN_PACKETS);
  `READ_UCIE(regDrv, `TX_PACKETS_SENT, sent);
  `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, got);
  `READ_UCIE(regDrv, `RX_LANE_ERRORED, errored);
  $display("RX clock ungated: tx sent %0d, rx received %0d, lanes errored 0x%0x",
           sent, got, errored);
  assert(sent == `TRAIN_PACKETS && got == sent && errored == 0)
    else $fatal(1, "after ungating the RX clock: %0d of %0d packets, lanes errored 0x%0x",
                got, sent, errored);

  $display("TEST PASSED");
end
    """.trim
  )
}

/** With the RX on this die's TX clock (`rxClkFromTxQ`), the RX P clock lane
  * deserializes the forwarded clock as data, and `PhyTest` shows its last two
  * words. A running clock reads as alternating bits; a clock lane whose bump
  * stops toggling reads flat.
  *
  * The harness loops each TX bump onto its RX bump, so the forwarded clock is
  * this die's own P clock lane sending `txClkP`.
  */
class RxClkLaneWordsTestDriver extends SVTestDriver {
  setStimulus(
    "RxClkLaneWordsTestDriver",
    """
begin : rx_clk_lane_words
  reg [63:0] p;

  setup_ucie();

  // Onto TxClkQ with both clocks stopped, so no tree sees a runt.
  set_clk_en(0);
  set_rx_clk_en(0);
  `WRITE_UCIE(regDrv, `RX_CLK_FROM_TX_Q, 64'h1);
  set_rx_clk_en(1);
  set_clk_en(1);

  wait_clk_words(1, p);
  $display("Clock running: rxClkPWords %h", p);
  assert(is_clock(p)) else $fatal(1, "a running clock read %h", p);

  // The P lane stops toggling: the TX clock lane sends its pattern as zeros.
  `WRITE_UCIE(regDrv, `TX_CLK_P, 64'h0);
  wait_clk_words(0, p);
  $display("Clock flat: rxClkPWords %h", p);
  assert(p === 64'h0) else $fatal(1, "with the clock flat, read %h", p);

  $display("TEST PASSED");
end
    """.trim,
    moduleItems = """
// Alternating bits, either phase: a clock sampled once a UI.
function automatic bit is_clock(input [63:0] w);
  return w === 64'h5555555555555555 || w === 64'haaaaaaaaaaaaaaaa;
endfunction

// Reads until the lane looks as expected (a clock, or flat at zero) or twenty
// reads pass, for the words to come through the RX queue.
task automatic wait_clk_words(input bit clock, output [63:0] p);
  for (int i = 0; i < 20; i++) begin
    `READ_UCIE(regDrv, `RX_CLK_P_WORDS, p);
    if (clock ? is_clock(p) : p === 64'h0) break;
  end
endtask
    """.trim
  )
}

/** SystemVerilog shared by every driver that scores a sweep: the per-lane
  * framing result, the task that reads it out of `PhyTest`, and the run length
  * helper the eye reports use. One copy keeps the sweeps comparable.
  */
object TestDriverItems {

  /** Counts each TX divider reset, and how often the TX gate was not shut then.
    * Needs [[clocking]].
    */
  val txClkResets: String = """
// Each TX divider reset (`txClkGenRstb` asserts with it), and how often the TX
// gate's synchronizer, on either TX clock, still held an open.
reg tx_rst_mon_en = 1'b0;
integer tx_rsts = 0, tx_rsts_gate_open = 0;
always @(negedge `CLOCKING_TILE.TxClkGenRstb) if (tx_rst_mon_en) begin
  tx_rsts = tx_rsts + 1;
  if (`CLOCKING_TILE.txClkGate.en_sync !== 6'b0 ||
      `CLOCKING_TILE.txClkGate.en_data !== 1'b0 ||
      `CLOCKING_TILE.txClkGate.q_sync !== 3'b0 ||
      `CLOCKING_TILE.txClkGate.en_q !== 1'b0)
    tx_rsts_gate_open = tx_rsts_gate_open + 1;
end
"""

  /** The order a coarse phase sweep visits the codes in. */
  val txPhaseSweep: String = """
// The `c`-th of `n` coarse phase codes in the order a sweep visits them: the
// even codes, then the odd. A code's low bit picks the main clock edge the
// TxClkQ divider counts on, and the divider has no reset, so changing that
// bit can slip it a main clock period. This order changes it once.
function automatic integer tx_phase_sweep_code(input integer c, input integer n);
  return c < n / 2 ? 2 * c : 2 * (c - n / 2) + 1;
endfunction
"""

  val scoring: String = txPhaseSweep + """
// Which framing, if any, read clean for each scored lane at the last
// measurement: 0 nominal, 1 a UI early, 2 a UI late, 3 real bit errors,
// 4 the lane received nothing.
integer lane_framing[`TRAIN_SCORE_LANES];

// Waits for a burst to finish arriving.
//
// `run_lfsr` polls the packet count a fixed number of times, sized for the
// top rate. At a divided rate the burst is longer and every point reads
// short: at /2 the count was still rising six reads after `run_lfsr`
// returned.
task automatic wait_for_packets();
  reg [63:0] p, prev;
  int stalls;
  begin
    prev = 64'hffffffffffffffff;
    stalls = 0;
    // Wait while packets are still arriving, not for a fixed number of reads.
    // Any fixed bound is short at some division: at /4 a 64-read bound
    // returned with 7 of 16 packets, and `score_lanes` marks a short receive
    // as framing 4, the same as a dead lane.
    for (int w = 0; w < 1024; w++) begin
      `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, p);
      if (p >= `TRAIN_PACKETS) break;
      // Only a stall after packets start counts. At a divided rate the burst
      // can take many reads to arrive, so `p` at zero is not a stall.
      if (p == prev && p > 0) stalls = stalls + 1;
      else stalls = 0;
      prev = p;
      if (stalls >= 32) break;
    end
  end
endtask

// Reads every scored lane's three bit error counters under one counter pause.
// They differ only in the assumed pattern start. The RX frames on valid's
// edge, so a mis-sampled valid bit shifts the capture a UI and puts the
// nominal count near half the bits. The framing that reads zero is right.
task automatic score_lanes();
  begin
    reg [63:0] packets;
    reg [63:0] nominal;
    reg [63:0] early;
    reg [63:0] late;
    reg [63:0] sent;
    `WRITE_UCIE(regDrv, `RX_PAUSE_COUNTERS, 64'h1);
    `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, packets);
    for (int l = 0; l < `TRAIN_SCORE_LANES; l++) begin
      `READ_UCIE(regDrv, `RX_BIT_ERRORS + l * `RX_BIT_ERRORS_WIDTH, nominal);
      `READ_UCIE(regDrv, `RX_BIT_ERRORS_EARLY + l * `RX_BIT_ERRORS_EARLY_WIDTH, early);
      `READ_UCIE(regDrv, `RX_BIT_ERRORS_LATE + l * `RX_BIT_ERRORS_LATE_WIDTH, late);
      // A slipped lane shows as an early or late count far below nominal, not
      // as zero: it is usually sampling near the edge it slipped across, so
      // some bits are corrupt too. One tap either side of the boundary, the
      // right framing reads about a tenth of nominal. A test for zero would
      // call that a total failure.
      if (packets < `TRAIN_PACKETS) lane_framing[l] = 4;
      else if (nominal == 64'h0) lane_framing[l] = 0;
      else if (early * `TRAIN_SLIP_RATIO < nominal) lane_framing[l] = 1;
      else if (late * `TRAIN_SLIP_RATIO < nominal) lane_framing[l] = 2;
      else lane_framing[l] = 3;
      // Raw counts for one witness lane. A clean/not-clean result hides a
      // framing that is nonzero but far below nominal, which is what a one UI
      // slip looks like.
      if (l == 0) begin
        // `TX_PACKETS_SENT` next to the RX count: a shortfall on both means
        // the TX did not send; one only here means the RX did not count.
        `READ_UCIE(regDrv, `TX_PACKETS_SENT, sent);
        $display("          lane 0: %0d packets (tx sent %0d), nominal %0d, early %0d, late %0d",
                 packets, sent, nominal, early, late);
      end
    end
    `WRITE_UCIE(regDrv, `RX_PAUSE_COUNTERS, 64'h0);
  end
endtask

// One character per scored lane: the data lanes, then valid, so the string
// is one longer than the lane counts the sweeps print. Shown only when a
// point was not clean on the nominal framing. `.` nominal, `e` a UI early,
// `l` a UI late, `x` real errors, `-` nothing received.
task automatic report_framing();
  begin
    string marks;
    bit interesting;
    marks = "";
    interesting = 1'b0;
    for (int l = 0; l < `TRAIN_SCORE_LANES; l++) begin
      case (lane_framing[l])
        0: marks = {marks, "."};
        1: begin marks = {marks, "e"}; interesting = 1'b1; end
        2: begin marks = {marks, "l"}; interesting = 1'b1; end
        3: begin marks = {marks, "x"}; interesting = 1'b1; end
        default: begin marks = {marks, "-"}; interesting = 1'b1; end
      endcase
    end
    if (interesting) $display("          framing: %s", marks);
  end
endtask

// Longest run of consecutive clean codes in `score`, as a start index and a
// length. That run is the eye, and its middle is the code to train to.
task automatic longest_run(
  input integer score[],
  input integer n,
  output integer start,
  output integer len
);
  begin
    integer run_start;
    integer run_len;
    start = 0;
    len = 0;
    run_start = 0;
    run_len = 0;
    for (int i = 0; i < n; i++) begin
      if (score[i] == 1) begin
        if (run_len == 0) run_start = i;
        run_len = run_len + 1;
      end else begin
        run_len = 0;
      end
      if (run_len > len) begin
        len = run_len;
        start = run_start;
      end
    end
  end
endtask
          """.trim

  /** Probes on the clocking tile's outputs, for the clocking tests. These
    * clocks never leave the PHY, so the probes use hierarchical names.
    */
  val clocking: String = """
`define CLOCKING_TILE SimTop.harness.ucieTL.phy.clkTile
`define UCIE_CLK_REGS SimTop.harness.ucieTL.clkRegs

// Shortest high and low phase of the PHY test and TX sideband clocks while
// `pulse_mon_en` is set. A glitch at a mux shows up as a phase far shorter than
// either clock's half period.
real pt_min_hi = 1.0e9, pt_min_lo = 1.0e9, sb_min_hi = 1.0e9, sb_min_lo = 1.0e9;
real pt_last = 0.0, sb_last = 0.0;
reg pulse_mon_en = 1'b0;

always @(`CLOCKING_TILE.PhyTestClk) begin
  if (pulse_mon_en && pt_last > 0.0) begin
    if (`CLOCKING_TILE.PhyTestClk === 1'b0) begin
      if ($realtime - pt_last < pt_min_hi) pt_min_hi = $realtime - pt_last;
    end else begin
      if ($realtime - pt_last < pt_min_lo) pt_min_lo = $realtime - pt_last;
    end
  end
  pt_last = $realtime;
end

always @(`CLOCKING_TILE.SbClk) begin
  if (pulse_mon_en && sb_last > 0.0) begin
    if (`CLOCKING_TILE.SbClk === 1'b0) begin
      if ($realtime - sb_last < sb_min_hi) sb_min_hi = $realtime - sb_last;
    end else begin
      if ($realtime - sb_last < sb_min_lo) sb_min_lo = $realtime - sb_last;
    end
  end
  sb_last = $realtime;
end

// Fails unless every phase seen was at least `floor` long.
task automatic check_pulses(input real floor, inout integer fails);
  $display("Shortest phases: PHY test high %0.1f low %0.1f, TX sideband high %0.1f low %0.1f ps",
           pt_min_hi, pt_min_lo, sb_min_hi, sb_min_lo);
  if (pt_min_hi < floor || pt_min_lo < floor ||
      sb_min_hi < floor || sb_min_lo < floor) begin
    $display("FAIL: a phase shorter than %0.1f ps", floor);
    fails = fails + 1;
  end
endtask

// Rising edges of each clock, and how often its gate has been shut.
integer pt_edges = 0, sb_edges = 0;
integer main_gate_shuts = 0, pt_gate_shuts = 0, sb_gate_shuts = 0;
always @(posedge `CLOCKING_TILE.PhyTestClk) pt_edges = pt_edges + 1;
always @(posedge `CLOCKING_TILE.SbClk) sb_edges = sb_edges + 1;
always @(negedge `CLOCKING_TILE.ClkGateEn) main_gate_shuts = main_gate_shuts + 1;
always @(negedge `CLOCKING_TILE.PhyTestClkEn) pt_gate_shuts = pt_gate_shuts + 1;
always @(negedge `CLOCKING_TILE.SbClkEn) sb_gate_shuts = sb_gate_shuts + 1;

// How many times each of the PHY test and TX sideband gates has been shut
// since the last `mark_gate_shuts` or `check_gate_shuts`, against what `what`
// should have done.
integer pt_gate_seen = 0, sb_gate_seen = 0;
task automatic mark_gate_shuts();
  pt_gate_seen = pt_gate_shuts;
  sb_gate_seen = sb_gate_shuts;
endtask
task automatic check_gate_shuts(
  input string what, input integer pt_want, input integer sb_want,
  inout integer fails
);
  $display("%s: PHY test gate shut %0d times, TX sideband gate %0d",
           what, pt_gate_shuts - pt_gate_seen, sb_gate_shuts - sb_gate_seen);
  if (pt_gate_shuts - pt_gate_seen != pt_want ||
      sb_gate_shuts - sb_gate_seen != sb_want) begin
    $display("FAIL: %s should shut the PHY test gate %0d times and the TX sideband gate %0d",
             what, pt_want, sb_want);
    fails = fails + 1;
  end
  mark_gate_shuts();
endtask

task automatic phytest_period(output real p);
  real a;
  @(posedge `CLOCKING_TILE.PhyTestClk) a = $realtime;
  @(posedge `CLOCKING_TILE.PhyTestClk) p = $realtime - a;
endtask

task automatic sb_period(output real p);
  real a;
  @(posedge `CLOCKING_TILE.SbClk) a = $realtime;
  @(posedge `CLOCKING_TILE.SbClk) p = $realtime - a;
endtask

// High and low time of one whole period of each clock.
task automatic phytest_duty(output real hi, output real lo);
  real r, f;
  @(posedge `CLOCKING_TILE.PhyTestClk) r = $realtime;
  @(negedge `CLOCKING_TILE.PhyTestClk) f = $realtime;
  hi = f - r;
  @(posedge `CLOCKING_TILE.PhyTestClk) lo = $realtime - f;
endtask

task automatic sb_duty(output real hi, output real lo);
  real r, f;
  @(posedge `CLOCKING_TILE.SbClk) r = $realtime;
  @(negedge `CLOCKING_TILE.SbClk) f = $realtime;
  hi = f - r;
  @(posedge `CLOCKING_TILE.SbClk) lo = $realtime - f;
endtask

// Fails unless a clock is high for `hi_frac` of `period` and low for the
// rest.
task automatic check_duty(
  input string what, input real hi, input real lo, input real period,
  input real hi_frac, inout integer fails
);
  $display("%s: high %0.1f ps, low %0.1f ps", what, hi, lo);
  if (hi < period * hi_frac - 1.0 || hi > period * hi_frac + 1.0 ||
      lo < period * (1.0 - hi_frac) - 1.0 ||
      lo > period * (1.0 - hi_frac) + 1.0) begin
    $display("FAIL: %s should be %0.1f ps high and %0.1f ps low", what,
             period * hi_frac, period * (1.0 - hi_frac));
    fails = fails + 1;
  end
endtask

task automatic check_period(
  input string what, input real got, input real want, inout integer fails
);
  $display("%s: %0.1f ps", what, got);
  if (got < want - 1.0 || got > want + 1.0) begin
    $display("FAIL: %s should be %0.1f ps", what, want);
    fails = fails + 1;
  end
endtask
          """.trim + "\n" + pllRates

  /** Clocks off the PLLs, checked against the PLLs themselves.
    *
    * The PLL models are bang-bang loops: each takes microseconds to settle once
    * enabled (PLL12 up to about 55 us, swinging with a period of about 8 us)
    * and dithers around lock (see `PllSpec`). The tile ties both lock outputs
    * high, so nothing in the design says when a loop has settled. So
    * `wait_pll_settle` waits for the loops, and a clock off a PLL is checked
    * against that PLL's edges counted over the same window, which is exact
    * whatever rate the PLL settles at.
    */
  lazy val pllRates: String = """
`ifndef CLOCKING_TILE
`define CLOCKING_TILE SimTop.harness.ucieTL.phy.clkTile
`endif

integer rate_n_pt = 0, rate_n_sb = 0, rate_n_tx = 0, rate_n_pll8 = 0, rate_n_pll12 = 0;
always @(posedge `CLOCKING_TILE.PhyTestClk) rate_n_pt = rate_n_pt + 1;
always @(posedge `CLOCKING_TILE.SbClk) rate_n_sb = rate_n_sb + 1;
always @(posedge `CLOCKING_TILE.TxClk) rate_n_tx = rate_n_tx + 1;
always @(posedge `CLOCKING_TILE.pll8.clk_out) rate_n_pll8 = rate_n_pll8 + 1;
always @(posedge `CLOCKING_TILE.pll12.clk_out) rate_n_pll12 = rate_n_pll12 + 1;

// Edges of each clock in the last `count_rates` window.
localparam real RATE_WINDOW_PS = 2.0e6;
integer rate_pt = 0, rate_sb = 0, rate_tx = 0, rate_pll8 = 0, rate_pll12 = 0;
task automatic count_rates();
  rate_n_pt = 0;
  rate_n_sb = 0;
  rate_n_tx = 0;
  rate_n_pll8 = 0;
  rate_n_pll12 = 0;
  #(RATE_WINDOW_PS);
  rate_pt = rate_n_pt;
  rate_sb = rate_n_sb;
  rate_tx = rate_n_tx;
  rate_pll8 = rate_n_pll8;
  rate_pll12 = rate_n_pll12;
endtask

// Waits until each PLL's rate holds within 2 MHz over ten 1 us windows in a
// row. Two windows are not enough: settling, PLL12 swings with a period of
// about 8 us, and two windows near a turn agree. An off PLL counts as
// settled.
task automatic wait_pll_settle();
  integer p8, p12, lo8, hi8, lo12, hi12, run;
  run = 0;
  for (int w = 1; w <= 150; w++) begin
    rate_n_pll8 = 0;
    rate_n_pll12 = 0;
    #(1.0e6);
    p8 = rate_n_pll8;
    p12 = rate_n_pll12;
    if (run > 0) begin
      if (p8 < lo8) lo8 = p8;
      if (p8 > hi8) hi8 = p8;
      if (p12 < lo12) lo12 = p12;
      if (p12 > hi12) hi12 = p12;
    end
    if (run == 0 || hi8 - lo8 > 2 || hi12 - lo12 > 2) begin
      // A new run starts at this window
      run = 1;
      lo8 = p8;
      hi8 = p8;
      lo12 = p12;
      hi12 = p12;
    end else
      run = run + 1;
    if (run >= 10) begin
      $display("PLLs settled within %0d us: PLL8 %0d MHz, PLL12 %0d MHz", w, p8, p12);
      return;
    end
  end
  $fatal(1, "the PLLs were still moving after 150 us: PLL8 %0d MHz, PLL12 %0d MHz", p8, p12);
endtask

// One PLL's mean period over 2000 of its cycles: 0 PLL8, 1 PLL12.
task automatic pll_period(input integer src, output real p);
  real a;
  if (src == 0) begin
    @(posedge `CLOCKING_TILE.pll8.clk_out) a = $realtime;
    repeat (2000) @(posedge `CLOCKING_TILE.pll8.clk_out);
  end else begin
    @(posedge `CLOCKING_TILE.pll12.clk_out) a = $realtime;
    repeat (2000) @(posedge `CLOCKING_TILE.pll12.clk_out);
  end
  p = ($realtime - a) / 2000.0;
endtask

// A source's edges in the window: 0 PLL8, 1 PLL12, 2 an 800 MHz bypass pin.
function automatic integer rate_of(input integer src);
  rate_of = (src == 0) ? rate_pll8 : (src == 1) ? rate_pll12 : $rtoi(RATE_WINDOW_PS / 1250.0);
endfunction

// Fails unless a clock's `n` edges in the window are its source's times
// `mult` over `div`, to within one edge on each count.
task automatic check_rate(
  input string what, input integer n, input integer src, input integer mult,
  input integer div, inout integer fails
);
  integer s;
  string name;
  s = rate_of(src) * mult;
  name = (src == 0) ? "PLL8" : (src == 1) ? "PLL12" : "its bypass pin";
  $display("%s: %0.1f ps, off %s at %0.1f MHz x%0d / %0d", what,
           (n > 0) ? RATE_WINDOW_PS / n : 0.0, name,
           rate_of(src) * 1.0e6 / RATE_WINDOW_PS, mult, div);
  if (n * div - s > div + mult || s - n * div > div + mult) begin
    $display("FAIL: %s should run at %s x%0d / %0d", what, name, mult, div);
    fails = fails + 1;
  end
endtask
          """.trim
}

/** The link carries clean traffic at every clock division.
  *
  * Bursts, datapath reset releases and queue drains take longer at each
  * division, so a fixed-count wait sized for the top rate is too short below
  * it. This broke the RX datapath settle (released on the divided clock) and
  * `wait_for_packets`, making a working link look broken: a short receive
  * scored like a dead lane, or an RX that missed the idle-to-valid transition
  * and aligned mid-pattern. The eye sweeps take twenty minutes a rate and
  * cannot tell a mis-sampled link from a silent one; this checks every division
  * in minutes.
  */
class RateSweepTestDriver extends SVTestDriver {
  setStimulus(
    "RateSweepTestDriver",
    """
begin : rate_sweep
  setup_ucie();
  seed_lfsrs();

  $display("Traffic at each clock division");
  check_rate("/1", 0);
  check_rate("/2", 1);
  check_rate("/4", 2);

  $display("TEST PASSED");
end
    """.trim,
    moduleItems = TestDriverItems.scoring + """

// One division: find a sampling point where the whole burst arrives clean.
//
// The point is not fixed, because the eye moves with the delay line's step
// and offset. A test fixed at one code would report that as a broken link.
// At every division, some point must work.
task automatic check_rate(input string label, input integer div);
  reg [63:0] got, idlew;
  integer clean_lanes;
  integer clean_at;
  begin
    set_main_clk(3, div);
    set_tx_phase(0);
    clean_at = -1;

    for (int t = 0; t < 4; t++) begin
      set_clk_en(0);
      set_global_delay(t * 16);
      set_clk_en(1);
      run_lfsr(`TRAIN_PACKETS);
      wait_for_packets();
      run_lfsr(`TRAIN_PACKETS);
      wait_for_packets();
      score_lanes();
      `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, got);
      // Zero idle words means the settle was too short for this division: the
      // RX was not presenting words when the TX started. Independent of phase.
      `READ_UCIE(regDrv, `RX_IDLE_WORDS_OBSERVED, idlew);

      clean_lanes = 0;
      for (int l = 0; l < `TRAIN_DATA_LANES; l++)
        if (lane_framing[l] == 0) clean_lanes = clean_lanes + 1;
      $display("  %s tap %0d: %0d/%0d packets, %0d/%0d lanes clean, idleWords=%0d",
               label, t * 16, got[31:0], `TRAIN_PACKETS,
               clean_lanes, `TRAIN_DATA_LANES, idlew[31:0]);

      // A short receive scores as framing 4, like a dead lane, so check the
      // count separately. Otherwise a wait that gave up early reads as a
      // broken link.
      assert(got >= `TRAIN_PACKETS)
        else $fatal(1, "%s: %0d of %0d packets arrived at tap %0d -- a wait sized at the top rate is short here",
                    label, got[31:0], `TRAIN_PACKETS, t * 16);

      if (clean_lanes == `TRAIN_DATA_LANES && clean_at < 0) clean_at = t * 16;
    end

    assert(clean_at >= 0)
      else $fatal(1, "%s: no sampling point in the global delay line's range carries a clean burst",
                  label);
    $display("  %s: clean at tap %0d", label, clean_at);
  end
endtask
"""
  )
}

/** Coarse eye at each rate the clocking tile can produce, showing why the
  * coarse phase shifter is needed.
  *
  * The global delay line covers at least a UI at 16 GT/s but less than one at
  * 8, so below the top rate it cannot cross an eye alone. Its tap differs
  * between the models: `global_delayline_gate.v`, which these runs use, and
  * `GLOBAL_DL_DELAY_STEP` in `verilog/constants.vams`. The phase shifter moves
  * TXCLKQ in main clock half cycles (62.5 ps at 8 GHz), within the line's
  * range, so together they reach any point in a UI. The shifter sets the coarse
  * position and the line sweeps within it.
  *
  * A point is open when every data lane is clean on at least one of its three
  * framings, since at an arbitrary phase the RX may frame a UI early or late.
  *
  * Every data lane slices two grid steps above `RX_VREF_TERMINATED` (a higher
  * code is a lower threshold), a third of the swing below the middle of the
  * terminated eye, here and on the tile. The models have no noise, so at the
  * swing's middle rising and falling edges cross the threshold at the same
  * instant: a sample near a transition reads the bit a UI early or late,
  * consistently, which the framing check accepts, and no phase reads as an
  * error. Off the middle the two edges cross apart, and samples between them
  * disagree. The test is about the phase shifter, not the threshold.
  */
class EyeDiagramTestDriver extends SVTestDriver {
  setStimulus(
    "EyeDiagramTestDriver",
    """
begin : eye
  integer open_points, total_points;
  integer clean_any;
  integer coarse_positions;
  string row;

  setup_ucie();
  seed_lfsrs();
  for (int l = 0; l < `TRAIN_DATA_LANES; l++)
    set_rx_vref(l, `RX_VREF_TERMINATED + 2 * `TRAIN_VREF_STEP);

  $display("Coarse eye at each rate, main clock on the analog bypass pin");

  for (int d = 0; d < `TRAIN_EYE_DIVS; d++) begin
    // Division `d` is /1, /2, /4. The shifter spans 2*div half cycles, which
    // is one period of the divided clock however far it has been divided.
    coarse_positions = 2 << d;
    set_main_clk(3, d);

    row = "";
    open_points = 0;
    total_points = 0;
    for (int c = 0; c < coarse_positions; c++) begin
      set_tx_phase(tx_phase_sweep_code(c, coarse_positions));
      for (int fi = 0; fi < `TRAIN_EYE_FINE_POINTS; fi++) begin
        set_clk_en(0);
        set_global_delay(fi * `TRAIN_EYE_FINE_STEP);
        set_clk_en(1);
        run_lfsr(`TRAIN_PACKETS);
        run_lfsr(`TRAIN_PACKETS);
        wait_for_packets();
        score_lanes();
        clean_any = 0;
        for (int l = 0; l < `TRAIN_DATA_LANES; l++)
          if (lane_framing[l] <= 2) clean_any = clean_any + 1;
        row = {row, clean_any == `TRAIN_DATA_LANES ? "#" : "."};
        if (clean_any == `TRAIN_DATA_LANES) open_points = open_points + 1;
        total_points = total_points + 1;
      end
    end

    $display("  /%0d (%0d coarse x %0d fine, %0d taps a step): %s  %0d/%0d open",
             1 << d, coarse_positions, `TRAIN_EYE_FINE_POINTS,
             `TRAIN_EYE_FINE_STEP, row, open_points, total_points);

    // Open everywhere or shut everywhere means the sweep is not resolving
    // the phase, and the diagram says nothing.
    assert(open_points > 0)
      else $fatal(1, "Rate /%0d: no phase samples cleanly, so the sweep never found the eye",
                  1 << d);
    assert(open_points < total_points)
      else $fatal(1, "Rate /%0d: every phase samples cleanly, so the eye is not being resolved",
                  1 << d);
  end

  $display("TEST PASSED");
end
    """.trim,
    moduleItems = TestDriverItems.txPhaseSweep + """
integer lane_framing[`TRAIN_SCORE_LANES];

// Waits for a burst to finish arriving.
//
// `run_lfsr` polls the packet count a fixed number of times, sized for the
// top rate. At a divided rate the burst is longer and every point reads
// short: at /2 the count was still rising six reads after `run_lfsr`
// returned. Waiting here leaves the training sweep's bound alone, since that
// sweep runs at one rate.
task automatic wait_for_packets();
  reg [63:0] p, prev;
  int stalls;
  begin
    prev = 64'hffffffffffffffff;
    stalls = 0;
    // Wait while packets are still arriving, not for a fixed number of reads.
    // Any fixed bound is short at some division: at /4 a 64-read bound
    // returned with 7 of 16 packets, and `score_lanes` marks a short receive
    // as framing 4, the same as a dead lane.
    for (int w = 0; w < 1024; w++) begin
      `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, p);
      if (p >= `TRAIN_PACKETS) break;
      // Only a stall after packets start counts. At a divided rate the burst
      // can take many reads to arrive, so `p` at zero is not a stall.
      if (p == prev && p > 0) stalls = stalls + 1;
      else stalls = 0;
      prev = p;
      if (stalls >= 32) break;
    end
  end
endtask

task automatic score_lanes();
  begin
    reg [63:0] packets;
    reg [63:0] nominal;
    reg [63:0] early;
    reg [63:0] late;
    `WRITE_UCIE(regDrv, `RX_PAUSE_COUNTERS, 64'h1);
    `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, packets);
    for (int l = 0; l < `TRAIN_SCORE_LANES; l++) begin
      `READ_UCIE(regDrv, `RX_BIT_ERRORS + l * `RX_BIT_ERRORS_WIDTH, nominal);
      `READ_UCIE(regDrv, `RX_BIT_ERRORS_EARLY + l * `RX_BIT_ERRORS_EARLY_WIDTH, early);
      `READ_UCIE(regDrv, `RX_BIT_ERRORS_LATE + l * `RX_BIT_ERRORS_LATE_WIDTH, late);
      if (packets < `TRAIN_PACKETS) lane_framing[l] = 4;
      else if (nominal == 64'h0) lane_framing[l] = 0;
      else if (early * `TRAIN_SLIP_RATIO < nominal) lane_framing[l] = 1;
      else if (late * `TRAIN_SLIP_RATIO < nominal) lane_framing[l] = 2;
      else lane_framing[l] = 3;
    end
    `WRITE_UCIE(regDrv, `RX_PAUSE_COUNTERS, 64'h0);
  end
endtask
    """
  )
}

class ManualSimpleTestDriver extends SVTestDriver {
  setStimulus(
    "ManualSimpleTestDriver",
    """
manual_simple();
          """.trim
  )
}

/** The PhyTest and sideband clocks off either PLL, and the rate table, which
  * leaves out the PhyTest division.
  *
  * Both clocks move from their bypass pins onto divided PLLs, then one change
  * is made at a time. Checks:
  *   - each clock runs at its own registers' rate, whatever TX does;
  *   - the clock gate stops TX and nothing else;
  *   - a PLL either clock divides follows its enable, so turning it off stops
  *     that clock;
  *   - each domain still answers over MMIO, as software needs.
  * Rates and pauses (gaps far longer than any period) are read by hierarchical
  * name off the clocking tile, since the register map shows neither. Each rate
  * is checked against the PLL it divides, after the loops settle; see
  * `TestDriverItems.pllRates`.
  */
class ClkSrcSelTestDriver extends SVTestDriver {
  setStimulus(
    "ClkSrcSelTestDriver",
    """
begin : clk_src_sel
  reg [63:0] rate;
  watch = 1;

  // 1. Off the bypass pins in one apply: PhyTest onto PLL12 /15, the sideband
  // onto PLL8 /10, 800 MHz each. `use_internal_clk` starts PLL12 for the PHY
  // test clock; PLL8, for the sideband, takes its own write. The PLL models
  // run as soon as they are enabled, so no reset is needed; the block is reset
  // anyway, as bring-up does.
  `WRITE_UCIE(regDrv, `PLL8_EN, 64'h1);
  `WRITE_UCIE(regDrv, `SB_CLK_SRC_SEL, 64'h0);
  `WRITE_UCIE(regDrv, `SB_CLK_DIV, 64'h2);
  `WRITE_UCIE(regDrv, `SB_CLK_BYPASS_EN, 64'h0);
  clear_gaps();
  use_internal_clk(64'h1, 64'h6);
  `EXPECT_UCIE_MSG(regDrv, `CLK_CFG_BUSY, 64'h0, "apply onto the PLLs did not finish");
  expect_clks(-1, -1, 1, "PhyTest and sideband onto the PLLs");
  wait_pll_lock();
  expect_rates(1, 15, 0, 10, "PhyTest PLL12 /15, sideband PLL8 /10");
  reset_ucie();
  expect_domains_answer(64'h1);

  // 2. The main clock onto PLL12 /2. The apply gates TX, and nothing else:
  // the PhyTest and sideband clocks neither pause nor change rate.
  clear_gaps();
  set_clk_en(64'h1);
  set_main_clk(64'h1, 64'h1);
  expect_clks(0, 0, 1, "main clock onto PLL12 /2");
  expect_rates(1, 15, 0, 10, "PhyTest and sideband with the main clock moved");
  expect_tx_rate(1, 1, 2, "TX PLL12 /2");

  // 3. PhyTest onto PLL8 /8, 1 GHz, and the sideband onto PLL12 /15, 800 MHz.
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_SRC_SEL, 64'h0);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_DIV, 64'h4);
  `WRITE_UCIE(regDrv, `SB_CLK_SRC_SEL, 64'h1);
  `WRITE_UCIE(regDrv, `SB_CLK_DIV, 64'h3);
  clear_gaps();
  apply_clk_cfg();
  expect_clks(-1, -1, 1, "PhyTest onto PLL8 /8, sideband onto PLL12 /15");
  expect_rates(0, 8, 1, 15, "PhyTest PLL8 /8, sideband PLL12 /15");
  reset_ucie();
  expect_domains_answer(64'h2);

  // 4. The clock gate by hand stops TX and nothing else.
  clear_gaps();
  set_clk_en(64'h0);
  #50000;
  expect_clks(0, 0, 1, "clock gate shut");
  set_clk_en(64'h1);

  // 5. The rate table takes over the TX side: the doubler /4, everything on.
  // Neither field is zero, so a field packed one bit off gives a wrong rate.
  // The table has no PhyTest division, so PhyTest stays at PLL8 /8.
  `READ_UCIE(regDrv, `FREQ_SEL_OBSERVED, rate);
  rate = rate & 64'h7;
  set_rate_cfg(rate, 64'h2, 64'h2, 64'h3);
  set_freq_sel_auto(64'h1);
  clear_gaps();
  apply_clk_cfg();
  expect_clks(0, 0, 1, "rate table entry, doubler /4");
  expect_rates(0, 8, 1, 15, "PhyTest and sideband under the rate table");
  expect_tx_rate(0, 2, 4, "TX doubler /4 from the rate table");

  // 6. An entry that switches off PLL12, under the sideband. The apply
  // finishes and PLL12 turns off, as the entry says, so the sideband stops.
  // Nothing touches the controller window meanwhile.
  set_rate_cfg(rate, 64'h2, 64'h2, 64'h2);
  clear_gaps();
  apply_clk_cfg();
  `EXPECT_UCIE_MSG(regDrv, `CLK_CFG_BUSY, 64'h0, "apply that switched off the sideband's PLL did not finish");
  #50000;
  expect_clks(0, 1, 1, "PLL12 off in the entry, under the sideband");
  if (`CLK_TILE.Pll12En !== 1'b0)
    $fatal(1, "PLL12 stayed on against the rate table");

  // 7. PLL12 back on in the entry, which restarts the sideband.
  set_rate_cfg(rate, 64'h2, 64'h2, 64'h3);
  clear_gaps();
  apply_clk_cfg();
  wait_pll_lock();
  expect_rates(0, 8, 1, 15, "sideband back on PLL12 /15");
  set_freq_sel_auto(64'h0);
  reset_ucie();
  expect_domains_answer(64'h3);

  // 8. Back onto the bypass pins.
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_BYPASS_EN, 64'h1);
  `WRITE_UCIE(regDrv, `SB_CLK_BYPASS_EN, 64'h1);
  apply_clk_cfg();
  expect_rates(2, 1, 2, 1, "both bypass pins");
  reset_ucie();
  expect_domains_answer(64'h4);
end
          """.trim,
    moduleItems = TestDriverItems.pllRates + """
`define CLK_TILE SimTop.harness.ucieTL.phy.clkTile

// The longest gap between rising edges on each of the clocking tile's three
// outputs since `clear_gaps`.
realtime pt_last = 0, sb_last = 0, tx_last = 0;
realtime pt_gap = 0, sb_gap = 0, tx_gap = 0;
always @(posedge `CLK_TILE.PhyTestClk) begin
  if ($realtime - pt_last > pt_gap) pt_gap = $realtime - pt_last;
  pt_last = $realtime;
end
always @(posedge `CLK_TILE.SbClk) begin
  if ($realtime - sb_last > sb_gap) sb_gap = $realtime - sb_last;
  sb_last = $realtime;
end
always @(posedge `CLK_TILE.TxClk) begin
  if ($realtime - tx_last > tx_gap) tx_gap = $realtime - tx_last;
  tx_last = $realtime;
end

// Throughout: while the clock gate is open, the main clock select, the TX
// division and the PLL under the main clock must not change. Each is checked
// 1 ps after the change, so signals that change with it have settled.
bit watch = 0;
bit pll8_was = 0, pll12_was = 0;
always @(`CLK_TILE.MainClkSel or `CLK_TILE.TxClkDiv) begin
  #1;
  if (watch && `CLK_TILE.ClkGateEn)
    $fatal(1, "the main clock select or TX division moved with the clock gate open");
end
always @(`CLK_TILE.Pll8En or `CLK_TILE.Pll12En) begin
  #1;
  if (watch && `CLK_TILE.ClkGateEn &&
      (`CLK_TILE.MainClkSel == 2'd0 && pll8_was != `CLK_TILE.Pll8En ||
       `CLK_TILE.MainClkSel == 2'd1 && pll12_was != `CLK_TILE.Pll12En ||
       `CLK_TILE.MainClkSel == 2'd2 && pll8_was != `CLK_TILE.Pll8En))
    $fatal(1, "the PLL under the main clock moved with the clock gate open");
  pll8_was = `CLK_TILE.Pll8En;
  pll12_was = `CLK_TILE.Pll12En;
end

task clear_gaps;
  begin
    pt_gap = 0;
    sb_gap = 0;
    tx_gap = 0;
    pt_last = $realtime;
    sb_last = $realtime;
    tx_last = $realtime;
  end
endtask

// An apply holds the gate for at least its 32-cycle dwell of the 2 ns
// register clock (64 ns). A running clock's gap is under 2.5 periods of the
// slowest clock here. 5 ns separates the two with margin.
task check_clk(input string clk, input int paused, input realtime gap, input string what);
  begin
    if (paused == 1 && gap < 5000.0)
      $fatal(1, "%s: the %s clock was expected to pause but its longest gap was %0.2f ns", what, clk, gap / 1000.0);
    if (paused == 0 && gap > 3000.0)
      $fatal(1, "%s: the %s clock paused for %0.2f ns, though nothing it runs on changed", what, clk, gap / 1000.0);
  end
endtask

// 1 for a clock expected to pause, 0 for one expected to keep running, -1 for
// one that switches with no gate and may do either.
task expect_clks(input int pt_paused, input int sb_paused, input int tx_paused, input string what);
  begin
    // Count a clock that is still stopped.
    if ($realtime - pt_last > pt_gap) pt_gap = $realtime - pt_last;
    if ($realtime - sb_last > sb_gap) sb_gap = $realtime - sb_last;
    if ($realtime - tx_last > tx_gap) tx_gap = $realtime - tx_last;
    $display("%s: longest gap PhyTest %0.2f ns, sideband %0.2f ns, TX %0.2f ns",
             what, pt_gap / 1000.0, sb_gap / 1000.0, tx_gap / 1000.0);
    check_clk("PhyTest", pt_paused, pt_gap, what);
    check_clk("sideband", sb_paused, sb_gap, what);
    check_clk("TX", tx_paused, tx_gap, what);
  end
endtask

// PhyTest and the sideband against their sources (0 PLL8, 1 PLL12, 2 the
// bypass pin) and divisions.
task expect_rates(input int pt_src, input int pt_div, input int sb_src, input int sb_div,
                  input string what);
  integer fails;
  begin
    fails = 0;
    count_rates();
    check_rate({what, ": PhyTest"}, rate_pt, pt_src, 1, pt_div, fails);
    check_rate({what, ": sideband"}, rate_sb, sb_src, 1, sb_div, fails);
    if (fails != 0) $fatal(1, "%s: a clock ran at the wrong rate", what);
  end
endtask

// TX against a PLL, times `mult` (2 through the doubler) over `div`.
task expect_tx_rate(input int src, input int mult, input int div, input string what);
  integer fails;
  begin
    fails = 0;
    count_rates();
    check_rate(what, rate_tx, src, mult, div, fails);
    if (fails != 0) $fatal(1, "%s: TX ran at the wrong rate", what);
  end
endtask

// Both PLLs settled. The PLL cells have no lock output, so this waits out
// the loops instead.
task wait_pll_lock;
  begin
    wait_pll_settle();
  end
endtask

// A register on the PhyTest clock and one on the sideband clock, each
// written and read back across its crossing.
task expect_domains_answer(input [63:0] v);
  begin
    `WRITE_UCIE(regDrv, `TX_DATA_CHUNK_IN0, v);
    `EXPECT_UCIE_MSG(regDrv, `TX_DATA_CHUNK_IN0, v, "PhyTest domain");
    `WRITE_UCIE(regDrv, `UCIE_RETRY_TRAINING_AMT, v);
    `EXPECT_UCIE_MSG(regDrv, `UCIE_RETRY_TRAINING_AMT, v, "sideband domain");
  end
endtask
          """.trim
  )
}

class ManualLoopbackTestDriver extends SVTestDriver {
  setStimulus(
    "ManualLoopbackTestDriver",
    """
manual_loopback();
          """.trim
  )
}

/** Times a PhyTest word's stages from the TX FSM to the RX FSM, finds the
  * forwarded clock the receiver needs after the last data UI, and reads the
  * clock meters. `PhyTestQueueCapTestDriver` covers the TX queue cap, which
  * needs much longer runs.
  *
  * Stages are timestamped by hierarchical name on a run's first data word
  * (nonzero valid word): at each queue's ports, and at the TX valid bump, which
  * the harness loops back to the RX valid bump. A port is sampled on its
  * clock's edge, so a word shows at the edge that takes it.
  *
  * The postamble a gated burst needs depends on where its last data UI falls in
  * the RX word, which every partial postamble moves. So each point realigns the
  * dividers, shifts the RX word boundary `offset` UI with a run whose postamble
  * is `offset` UI, then measures. Done at every even offset, on the RX lanes'
  * default and backup (`sample_negedge`) handoff edges, and in manual mode at
  * the worst offset. Each offset's postamble search starts from the last
  * offset's answer, so it takes a few runs rather than one per postamble.
  */
class PhyTestLatencyTestDriver extends SVTestDriver {
  override def timeoutCycles = 4000000
  override def dumpWaves = false

  setStimulus(
    "PhyTestLatencyTestDriver",
    """
begin : phytest_latency
  reg [63:0] received, bad, flag;
  int worst [2], best [2], worst_offset, min_units;
  realtime first, last, lat_lo, lat_hi;
  setup_ucie();
  seed_lfsrs();
  // Centre the forwarded clock on the data, as training does, and realign the
  // dividers. Gated bursts below have no preamble (the UCIe way), so the
  // clock's first edge must sample the first data UI. At the reset delay (64
  // taps, edge select 0) it samples the second.
  set_clk_en(64'h0);
  set_rx_clk_en(64'h0);
  `WRITE_UCIE(regDrv, `CLK_GATE_EDGE_SEL, CENTRED_EDGE_SEL);
  set_global_delay(CENTRED_TAPS);
  reset_dividers();
  set_clk_en(64'h1);
  set_rx_clk_en(64'h1);
  // The manual pattern, one row per packet of a run.
  for (int row = 0; row < N_PKTS; row++) begin
    for (int g = 0; g < 4; g++)
      write_tx_data_chunk(g, row, pattern_word(row, 4 * g), pattern_word(row, 4 * g + 1),
                          pattern_word(row, 4 * g + 2), pattern_word(row, 4 * g + 3));
    write_tx_data_chunk(4, row, `DEFAULT_VALID, pattern_word(row, `TRACK_LANE), 0, 0);
  end
  `WRITE_UCIE(regDrv, `TX_MANUAL_REPEAT_PERIOD, N_PKTS);

  // 1. Latency from TX queue dequeue to RX queue enqueue at every RX word
  // alignment, with: every lane on its default handoff edge; the TX lanes on
  // their backup edge; the RX lanes on theirs.
  for (int handoff = 0; handoff < 3; handoff++) begin
    set_handoff(handoff == 1, handoff == 2);
    lat_lo = 1e9; lat_hi = 0;
    for (int offset = 0; offset < 32; offset += `CLK_POSTAMBLE_UI) begin
      // Move the RX word boundary `offset` UI against the TX's, then time an
      // ungated run that leaves it there.
      run_once(1'b0, 1'b1, offset / `CLK_POSTAMBLE_UI, 1'b0, 1'b1, received);
      run_once(1'b0, 1'b0, 0, 1'b1, 1'b0, received);
      if (received != N_PKTS) $fatal(1, "a timed run lost packets");
      report_latency(handoff, offset, first, last);
      if (first < lat_lo) lat_lo = first;
      if (last > lat_hi) lat_hi = last;
    end
    $display("== %s: TX queue dequeue to RX queue enqueue, %0.1f UI (first UI, best alignment) to %0.1f UI (last UI, worst)",
      HANDOFFS[handoff], lat_lo, lat_hi);
  end
  set_handoff(1'b0, 1'b0);

  // 2. The postamble at every RX word alignment.
  for (int negedge_rx = 0; negedge_rx < 2; negedge_rx++) begin
    for (int lane = 0; lane < `TRAIN_DATA_LANES + 2; lane++)
      write_rxctl(lane, `RXCTL_SAMPLE_NEGEDGE_OFS, negedge_rx);
    worst[negedge_rx] = -1;
    best[negedge_rx] = MAX_UNITS + 1;
    for (int offset = 0; offset < 32; offset += `CLK_POSTAMBLE_UI) begin
      // The boundary 2 UI later usually ends the burst 2 UI later in its RX
      // word, which then needs 2 UI less.
      min_postamble_task(1'b0, offset, offset == 0 ? 0 : min_units - 1, min_units);
      $display("RX %s handoff, RX word boundary moved %2d UI: minimum postamble %0d UI",
        negedge_rx ? "backup " : "default", offset, min_units * `CLK_POSTAMBLE_UI);
      if (min_units > worst[negedge_rx]) begin
        worst[negedge_rx] = min_units;
        if (!negedge_rx) worst_offset = offset;
      end
      if (min_units < best[negedge_rx]) best[negedge_rx] = min_units;
    end
    $display("== RX %s handoff: minimum postamble %0d to %0d UI over every alignment",
      negedge_rx ? "backup" : "default", best[negedge_rx] * `CLK_POSTAMBLE_UI,
      worst[negedge_rx] * `CLK_POSTAMBLE_UI);
  end
  for (int lane = 0; lane < `TRAIN_DATA_LANES + 2; lane++)
    write_rxctl(lane, `RXCTL_SAMPLE_NEGEDGE_OFS, 0);
  min_postamble_task(1'b1, worst_offset, worst[0], min_units);
  $display("== manual mode at the worst alignment: minimum postamble %0d UI",
    min_units * `CLK_POSTAMBLE_UI);
  if (min_units != worst[0])
    $fatal(1, "manual mode needs a different postamble from LFSR mode");
  // What the docs recommend: three whole packets on the default RX handoff.
  // The tile models show the backup handoff needing no more, though in
  // silicon it takes each word a word later. Whole packets keep the RX word
  // boundary where it was.
  if (worst[0] * `CLK_POSTAMBLE_UI > 3 * 32)
    $fatal(1, "three packets of postamble no longer cover every alignment");
  if (worst[1] * `CLK_POSTAMBLE_UI > 3 * 32)
    $fatal(1, "three packets of postamble no longer cover every alignment on the backup RX handoff");

  // The forwarded clock running again, which the last gated run parked.
  `WRITE_UCIE(regDrv, `TX_CLK_GATE, 64'h0);

  // 3. The clock meters against the harness's clocks: the PHY test and
  // sideband bypass pins at 800 MHz, and 16 GT/s packet clocks at 500 MHz,
  // over 1024 cycles of the 500 MHz chip clock.
  check_meter("PHY test", `CLK_METER_PHY_TEST, 1638);
  check_meter("sideband", `CLK_METER_SB, 1638);
  check_meter("TX divided", `CLK_METER_TX_DIV, 1024);
  check_meter("RX divided", `CLK_METER_RX_DIV, 1024);
end
""".trim,
    """
`define LAT_UCIE SimTop.harness.ucieTL
localparam int N_PKTS = 4;
localparam int MAX_UNITS = 64;
// The global delay and gate edge select that centre the forwarded clock on the
// data at 16 GT/s (`Codegen.digitalGlobalDelayTaps`, `digitalClkGateEdgeSel`).
localparam int CENTRED_TAPS = 34;
localparam int CENTRED_EDGE_SEL = 1;
localparam string HANDOFFS [3] = '{"default handoff", "TX backup handoff", "RX backup handoff"};

// Every TX lane, the clock lanes included, and every RX lane on its default
// or its backup (`sample_negedge`) handoff edge.
task automatic set_handoff(input bit tx_backup, input bit rx_backup);
  for (int lane = 0; lane < `TRAIN_DATA_LANES + 4; lane++)
    write_txctl(lane, `TXCTL_SAMPLE_NEGEDGE_OFS, tx_backup);
  for (int lane = 0; lane < `TRAIN_DATA_LANES + 2; lane++)
    write_rxctl(lane, `RXCTL_SAMPLE_NEGEDGE_OFS, rx_backup);
endtask
// One UI at the 8 GHz bypass clock, undivided.
localparam realtime UI_PS = 62.5;

function automatic [31:0] pattern_word(input int row, input int lane);
  return 32'h9e3779b9 * (row + 1) + 7 * lane;
endfunction

// When each stage first handled a data word since `lat_arm`.
bit lat_armed = 1'b0;
realtime t_tx_enq, t_tx_deq, t_tx_bump, t_rx_enq, t_rx_deq;

task automatic lat_arm();
  t_tx_enq = 0; t_tx_deq = 0; t_tx_bump = 0; t_rx_enq = 0; t_rx_deq = 0;
  lat_armed = 1'b1;
endtask

always @(posedge `LAT_UCIE.txTestFifo.io_enq_clock)
  if (lat_armed && t_tx_enq == 0 && `LAT_UCIE.txTestFifo.io_enq_valid &&
      `LAT_UCIE.txTestFifo.io_enq_ready && `LAT_UCIE.txTestFifo.io_enq_bits_word_valid != 0)
    t_tx_enq = $realtime;
// The dequeue that hands the word to `TxClkGater`, which may hold it for a
// precondition or a preamble first.
always @(posedge `LAT_UCIE.txTestFifo.io_deq_clock)
  if (lat_armed && t_tx_deq == 0 && `LAT_UCIE.txTestFifo.io_deq_valid &&
      `LAT_UCIE.txTestFifo.io_deq_ready && `LAT_UCIE.txTestFifo.io_deq_bits_word_valid != 0)
    t_tx_deq = $realtime;
always @(posedge `LAT_UCIE.io_phy_txValid)
  if (lat_armed && t_tx_bump == 0) t_tx_bump = $realtime;
reg [31:0] rx_first_valid;
always @(posedge `LAT_UCIE.rxTestFifo.io_enq_clock)
  if (lat_armed && t_rx_enq == 0 && `LAT_UCIE.rxTestFifo.io_enq_bits_valid != 0) begin
    t_rx_enq = $realtime;
    rx_first_valid = `LAT_UCIE.rxTestFifo.io_enq_bits_valid;
  end
always @(posedge `LAT_UCIE.rxTestFifo.io_deq_clock)
  if (lat_armed && t_rx_deq == 0 && `LAT_UCIE.rxTestFifo.io_deq_valid &&
      `LAT_UCIE.rxTestFifo.io_deq_bits_valid != 0)
    t_rx_deq = $realtime;

// Latency of the first data word, from the edge the TX queue dequeues it to
// the edges the RX queue enqueues the RX words holding its first and last UI.
// The first UI is at bit `k` of the RX word, its lowest set valid bit (only
// idle comes before it). The packet ends in the same RX word if `k` is 0,
// and in the next word otherwise.
task automatic report_latency(input int handoff, input int offset,
                              output realtime first, output realtime last);
  int k;
  if (t_tx_deq == 0 || t_tx_bump == 0 || t_rx_enq == 0)
    $fatal(1, "a stage never saw the first data word");
  k = 0;
  while (!rx_first_valid[k]) k++;
  first = (t_rx_enq - t_tx_deq) / UI_PS;
  last = first + (k == 0 ? 0 : 32);
  $display("%s, RX word boundary moved %2d UI: dequeue -> first UI out %5.1f UI, -> RX enqueue %5.1f UI (first UI), %5.1f UI (last UI)",
    HANDOFFS[handoff], offset, (t_tx_bump - t_tx_deq) / UI_PS, first, last);
endtask

// One run of `N_PKTS` packets from reset FSMs. `gate` gates the forwarded
// clock around it. `realign` realigns the dividers first; otherwise the RX
// word boundary stays where the last run left it.
task automatic run_once(input bit manual, input bit gate, input int post_units,
                        input bit time_it, input bit realign, output reg [63:0] received);
  reg [63:0] st, w0, w;
  begin
    `WRITE_UCIE(regDrv, `TX_CLK_GATE, 64'h0);
    if (realign) begin
      set_clk_en(64'h0);
      set_rx_clk_en(64'h0);
      reset_dividers();
      set_clk_en(64'h1);
      set_rx_clk_en(64'h1);
    end
    `WRITE_UCIE(regDrv, `TX_TEST_MODE, manual ? `TX_TEST_MODE_MANUAL : `TX_TEST_MODE_LFSR);
    `WRITE_UCIE(regDrv, `TX_DATA_MODE, `DATA_MODE_FINITE);
    `WRITE_UCIE(regDrv, `RX_DATA_MODE, `DATA_MODE_FINITE);
    `WRITE_UCIE(regDrv, `TX_PACKETS_TO_SEND, N_PKTS);
    `WRITE_UCIE(regDrv, `RX_PACKETS_TO_RECEIVE, N_PKTS);
    // On a running clock: the RX datapath reset needs edges to release.
    reset_fsms();
    `READ_UCIE(regDrv, `RX_IDLE_WORDS_OBSERVED, w0);
    for (int i = 0; i < 1024; i++) begin
      `READ_UCIE(regDrv, `RX_IDLE_WORDS_OBSERVED, w);
      if (w - w0 >= 4) break;
    end
    `WRITE_UCIE(regDrv, `TX_CLK_PREAMBLE, 64'h0);
    `WRITE_UCIE(regDrv, `TX_CLK_POSTAMBLE, post_units);
    `WRITE_UCIE(regDrv, `TX_CLK_GATE, gate);
    repeat (64) @(posedge digitalClock);
    if (time_it) lat_arm();
    `WRITE_UCIE(regDrv, `TX_EXECUTE, 64'h1);
    for (int i = 0; i < 1024; i++) begin
      `READ_UCIE(regDrv, `TX_TEST_STATE, st);
      if (st == `TX_TEST_STATE_DONE) break;
    end
    // Far longer than the TX queue and the RX pipeline take to drain.
    repeat (500) @(posedge digitalClock);
    lat_armed = 1'b0;
    `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, received);
  end
endtask

// LFSR: the nominal bit errors on every mainband lane. Manual: capture SRAM
// entries on lane 0 that do not match the pattern.
task automatic score(input bit manual, output reg [63:0] bad);
  reg [63:0] e;
  begin
    bad = 0;
    if (!manual) begin
      for (int lane = 0; lane <= `TRACK_LANE; lane++) begin
        `READ_UCIE(regDrv, `RX_BIT_ERRORS + lane * `RX_BIT_ERRORS_WIDTH, e);
        bad = bad + e;
      end
    end else begin
      for (int p = 0; p < N_PKTS; p++) begin
        `WRITE_UCIE(regDrv, `RX_DATA_LANE, 64'h0);
        `WRITE_UCIE(regDrv, `RX_DATA_OFFSET, p);
        `READ_UCIE(regDrv, `RX_DATA_CHUNK, e);
        if (e[31:0] != pattern_word(p, 0)) bad = bad + 1;
      end
    end
  end
endtask

// Whether a single gated burst with `units` of postamble arrives whole, with
// the RX word boundary `offset` UI along from where realigned dividers put it.
task automatic postamble_trial(input bit manual, input int offset, input int units,
                               output bit whole);
  reg [63:0] received, bad;
  begin
    // The shifting run: its own postamble moves the RX divider `offset` UI
    // against the TX one, whatever it delivers.
    run_once(1'b0, 1'b1, offset / `CLK_POSTAMBLE_UI, 1'b0, 1'b1, received);
    run_once(manual, 1'b1, units, 1'b0, 1'b0, received);
    score(manual, bad);
    whole = received == N_PKTS && bad == 0;
  end
endtask

// The fewest postamble units with which a single gated burst arrives whole at
// `offset`. More postamble only adds clock edges after the burst, so a burst
// whole at some postamble is whole at any more. From `guess`: down while the
// burst arrives whole, or bisecting up to `MAX_UNITS` if it doesn't.
task automatic min_postamble_task(input bit manual, input int offset, input int guess,
                                  output int min_units);
  int lo, hi, mid;
  bit whole;
  begin
    if (guess < 0) guess = 0;
    if (guess > MAX_UNITS) guess = MAX_UNITS;
    postamble_trial(manual, offset, guess, whole);
    if (whole) begin
      min_units = guess;
      while (min_units > 0) begin
        postamble_trial(manual, offset, min_units - 1, whole);
        if (!whole) break;
        min_units--;
      end
    end else begin
      // `lo` loses packets; `hi` is the least known to deliver them, or one
      // past `MAX_UNITS`.
      lo = guess;
      hi = MAX_UNITS + 1;
      while (hi - lo > 1) begin
        mid = (lo + hi) / 2;
        postamble_trial(manual, offset, mid, whole);
        if (whole) hi = mid;
        else lo = mid;
      end
      if (hi > MAX_UNITS)
        $fatal(1, "no postamble up to %0d UI delivered every packet", MAX_UNITS * `CLK_POSTAMBLE_UI);
      min_units = hi;
    end
  end
endtask

task automatic check_meter(input string what, input [63:0] addr, input int expected);
  reg [63:0] count;
  begin
    // Two windows, so the reading covers one whole one.
    repeat (2 * `CLK_METER_WINDOW_CYCLES) @(posedge digitalClock);
    `READ_UCIE(regDrv, addr, count);
    $display("clock meter, %s: %0d per %0d chip cycles (expected %0d)",
      what, count, `CLK_METER_WINDOW_CYCLES, expected);
    if (count < expected - 4 || count > expected + 4)
      $fatal(1, "the %s clock meter is off", what);
  end
endtask
""".trim
  )
}

/** PhyTest's TX queue cap over long runs. A cap too small for the queue's
  * synchronizer lag runs it dry. `holds` is the smallest cap that must hold,
  * and `failsAt` a cap that must run dry, so the test measures the lag.
  */
object PhyTestQueueCapTestDriver {
  val stimulus = """
begin : queue_cap
  reg [63:0] st, received, bad, e, flag;
  setup_ucie();
  seed_lfsrs();
  set_clk_en(64'h0);
  set_rx_clk_en(64'h0);
  set_global_delay(CENTRED_TAPS);
  reset_dividers();
  set_clk_en(64'h1);
  set_rx_clk_en(64'h1);
  foreach (CAPS[i]) begin
    `WRITE_UCIE(regDrv, `TX_QUEUE_LIMIT, CAPS[i]);
    `WRITE_UCIE(regDrv, `TX_TEST_MODE, `TX_TEST_MODE_LFSR);
    `WRITE_UCIE(regDrv, `TX_DATA_MODE, `DATA_MODE_FINITE);
    `WRITE_UCIE(regDrv, `RX_DATA_MODE, `DATA_MODE_FINITE);
    `WRITE_UCIE(regDrv, `TX_PACKETS_TO_SEND, N_PKTS);
    `WRITE_UCIE(regDrv, `RX_PACKETS_TO_RECEIVE, N_PKTS);
    // Also clears the underflow flag and empties the queue.
    reset_fsms();
    repeat (64) @(posedge digitalClock);
    `WRITE_UCIE(regDrv, `TX_EXECUTE, 64'h1);
    for (int j = 0; j < 4096; j++) begin
      `READ_UCIE(regDrv, `TX_TEST_STATE, st);
      if (st == `TX_TEST_STATE_DONE) break;
    end
    repeat (500) @(posedge digitalClock);
    `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, received);
    bad = 0;
    for (int lane = 0; lane <= `TRACK_LANE; lane++) begin
      `READ_UCIE(regDrv, `RX_BIT_ERRORS + lane * `RX_BIT_ERRORS_WIDTH, e);
      bad = bad + e;
    end
    `READ_UCIE(regDrv, `TX_TEST_FIFO_UNDERFLOW, flag);
    $display("== %s, txQueueLimit %0d%s: %0d of %0d packets, %0d bit errors, underflow %0d",
      CLOCKS, CAPS[i], CAPS[i] == 16 ? " (the reset value)" : CAPS[i] == 0 ? " (uncapped)" : "",
      received, N_PKTS, bad, flag);
    if ((CAPS[i] == 0 || CAPS[i] >= HOLDS) && (received != N_PKTS || bad != 0 || flag != 0))
      $fatal(1, "the TX queue ran dry with a cap that should hold");
    if (CAPS[i] == FAILS_AT && flag == 0)
      $fatal(1, "a cap that should run the queue dry held, so this is not measuring the lag");
  end
  `WRITE_UCIE(regDrv, `TX_QUEUE_LIMIT, 16);
end
""".trim

  def moduleItems(clocks: String, holds: Int, failsAt: Int) = s"""
localparam string CLOCKS = "$clocks";
localparam int HOLDS = $holds;
localparam int FAILS_AT = $failsAt;
localparam int N_PKTS = 4096;
// Global delay taps that centre the forwarded clock on the data at 16 GT/s,
// modulo a UI: enough for a clock that never stops.
localparam int CENTRED_TAPS = 51;
localparam int CAPS [9] = '{0, 24, 16, 14, 12, 10, 8, 6, 4};
""".trim
}

/** At this harness's clocks: an 800 MHz PHY test clock against 500 MHz packets.
  */
class PhyTestQueueCapTestDriver extends SVTestDriver {
  override def timeoutCycles = 2000000
  override def dumpWaves = false
  setStimulus(
    "PhyTestQueueCapTestDriver",
    PhyTestQueueCapTestDriver.stimulus,
    PhyTestQueueCapTestDriver.moduleItems("800 MHz PHY test clock", 8, 4)
  )
}

/** With the PHY test clock at the packet clock, 500 MHz each at 16 GT/s, as on
  * silicon with a 1 GHz PHY test clock at 32 GT/s. PhyTest then cannot run
  * ahead to make up a cycle the cap cost it, so a cap needs the most room here:
  * 10 is the least that holds over a long run, 8 runs the queue dry, and the
  * reset value of 16 must hold with margin.
  */
class PhyTestQueueCapEqualRateTestDriver extends SVTestDriver {
  override def digitalBypassHalfPeriodPs: Double = 1000.0
  override def timeoutCycles = 2000000
  override def dumpWaves = false
  setStimulus(
    "PhyTestQueueCapEqualRateTestDriver",
    PhyTestQueueCapTestDriver.stimulus,
    PhyTestQueueCapTestDriver.moduleItems("equal rates", 12, 8)
  )
}

/** Gated bursts at UCIe's settings, no preamble, parked low and parking high
  * and low in turn: two packets of postamble lose the run's last packet, and
  * three deliver every burst whole and clean.
  *
  * The RX tile hands a word to its handoff registers 31 UI after the UI that
  * ends it, and they pass it to the RX queue a word later, so a burst needs its
  * last RX word finished plus 63 UI of postamble. Dividers realigned behind a
  * parked clock start every burst 30 UI into an RX word, so it ends 30 UI into
  * one and needs 65 UI: with two packets, each burst's last word reaches the RX
  * queue only when the next burst's clock arrives, and the run's last never
  * does. A gap a multiple of 8 UI long, as UCIe asks, moves the boundary to
  * where the burst needs more, so no training with such gaps gets two packets
  * to work. Three packets cover every alignment.
  */
object PhyTestGatedPostambleTestDriver {
  val stimulus = """
begin : phytest_gated_postamble
  reg [63:0] received, bad;
  setup_ucie();
  seed_lfsrs();
  // The forwarded clock centred on the data, as training leaves it: with no
  // preamble the clock's first edge has to sample the first data UI.
  set_clk_en(64'h0);
  set_rx_clk_en(64'h0);
  `WRITE_UCIE(regDrv, `CLK_GATE_EDGE_SEL, CENTRED_EDGE_SEL);
  set_global_delay(CENTRED_TAPS);
  reset_dividers();
  set_clk_en(64'h1);
  set_rx_clk_en(64'h1);
  for (int alternate = 0; alternate < 2; alternate++) begin
    `WRITE_UCIE(regDrv, `TX_CLK_PARK_ALTERNATE, alternate);
    for (int packets = 2; packets <= 3; packets++) begin
      gated_bursts(packets, received, bad);
      $display("%s, %0d packet%s of postamble: %0d of %0d packets, %0d bit errors",
        alternate ? "parking high and low in turn" : "parked low",
        packets, packets == 1 ? "" : "s", received, N_PKTS, bad);
      if (packets == 3 && (received != N_PKTS || bad != 0))
        $fatal(1, "three packets of postamble did not deliver every burst");
      if (packets == 2 && (received != N_PKTS - 1 || bad != 0))
        $fatal(1, "two packets of postamble did not lose just the run's last packet");
    end
  end
  `WRITE_UCIE(regDrv, `TX_CLK_POSTAMBLE, 96 / `CLK_POSTAMBLE_UI);
end
""".trim

  val moduleItems = """
localparam int N_PKTS = 8;
// The global delay and gate edge select that centre the forwarded clock on the
// data at 16 GT/s (`Codegen.digitalGlobalDelayTaps`, `digitalClkGateEdgeSel`).
localparam int CENTRED_TAPS = 34;
localparam int CENTRED_EDGE_SEL = 1;

task automatic wait_idle_words();
  reg [63:0] w0, w;
  begin
    `READ_UCIE(regDrv, `RX_IDLE_WORDS_OBSERVED, w0);
    for (int i = 0; i < 1024; i++) begin
      `READ_UCIE(regDrv, `RX_IDLE_WORDS_OBSERVED, w);
      if (w - w0 >= 4) break;
    end
  end
endtask

task automatic run_and_drain(input int packets);
  reg [63:0] st;
  begin
    `WRITE_UCIE(regDrv, `TX_PACKETS_TO_SEND, packets);
    `WRITE_UCIE(regDrv, `RX_PACKETS_TO_RECEIVE, packets);
    `WRITE_UCIE(regDrv, `TX_EXECUTE, 64'h1);
    for (int i = 0; i < 1024; i++) begin
      `READ_UCIE(regDrv, `TX_TEST_STATE, st);
      if (st == `TX_TEST_STATE_DONE) break;
    end
    // Far longer than the TX queue and the RX pipeline take to drain.
    repeat (500) @(posedge digitalClock);
  end
endtask

// Resets the FSMs on a running clock, which the RX datapath reset needs to
// release. A clock that runs or parks for whole packets does not move the
// RX word boundary.
task automatic restart_fsms();
  `WRITE_UCIE(regDrv, `TX_CLK_GATE, 64'h0);
  reset_fsms();
  wait_idle_words();
  `WRITE_UCIE(regDrv, `TX_CLK_GATE, 64'h1);
  repeat (64) @(posedge digitalClock);
endtask

task automatic gated_bursts(input int postamble_packets, output reg [63:0] received, output reg [63:0] bad);
  reg [63:0] e;
  begin
    `WRITE_UCIE(regDrv, `TX_TEST_MODE, `TX_TEST_MODE_LFSR);
    `WRITE_UCIE(regDrv, `TX_DATA_MODE, `DATA_MODE_FINITE);
    `WRITE_UCIE(regDrv, `RX_DATA_MODE, `DATA_MODE_FINITE);
    `WRITE_UCIE(regDrv, `RX_BURST_MODE, 64'h1);
    `WRITE_UCIE(regDrv, `TX_CLK_PREAMBLE, 64'h0);
    restart_fsms();
    // Realigned behind the parked clock: the next burst's first edge samples
    // its first data UI, 30 UI into an RX word.
    set_clk_en(64'h0);
    set_rx_clk_en(64'h0);
    reset_dividers();
    set_clk_en(64'h1);
    set_rx_clk_en(64'h1);
    `WRITE_UCIE(regDrv, `TX_CLK_POSTAMBLE, postamble_packets * 32 / `CLK_POSTAMBLE_UI);
    `WRITE_UCIE(regDrv, `TX_BURST_PACKETS, 64'd2);
    `WRITE_UCIE(regDrv, `TX_IDLE_PACKETS, 64'd4);
    run_and_drain(N_PKTS);
    `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, received);
    bad = 0;
    for (int lane = 0; lane <= `TRACK_LANE; lane++) begin
      `READ_UCIE(regDrv, `RX_BIT_ERRORS + lane * `RX_BIT_ERRORS_WIDTH, e);
      bad = bad + e;
    end
    `WRITE_UCIE(regDrv, `TX_BURST_PACKETS, 64'h0);
    `WRITE_UCIE(regDrv, `TX_IDLE_PACKETS, 64'h0);
  end
endtask
""".trim
}

class PhyTestGatedPostambleTestDriver extends SVTestDriver {
  override def timeoutCycles = 2000000
  override def dumpWaves = false

  setStimulus(
    "PhyTestGatedPostambleTestDriver",
    PhyTestGatedPostambleTestDriver.stimulus,
    PhyTestGatedPostambleTestDriver.moduleItems
  )
}

/** The same with the PHY test clock at the packet clock, 500 MHz each. */
class PhyTestGatedPostambleEqualRateTestDriver extends SVTestDriver {
  override def digitalBypassHalfPeriodPs: Double = 1000.0
  override def timeoutCycles = 2000000
  override def dumpWaves = false

  setStimulus(
    "PhyTestGatedPostambleEqualRateTestDriver",
    PhyTestGatedPostambleTestDriver.stimulus,
    PhyTestGatedPostambleTestDriver.moduleItems
  )
}

/** Gated bursts with no preamble and two packets (64 UI) of postamble,
  * delivered whole once the RX deserializers start a frame where each burst
  * starts.
  *
  * The RX tile hands a frame to its handoff registers 31 UI after its last UI
  * and they pass it on a word later, so two packets cover a burst only if the
  * burst ends where a frame ends. After an RX divider reset behind the parked
  * clock, every burst starts 30 UI into a frame, so the run's last packet is
  * lost. A 34 UI clock burst with valid low (a packet plus 2 UI) right after
  * the reset moves the frames onto the bursts. Then every burst arrives whole,
  * parked low or parking high and low in turn.
  *
  * `txUiDelay` only lines the data lanes up with the frames. Used instead of
  * the clock burst, it lines them up but moves the data later inside a clock
  * window fixed to the TX packets. That takes away as much postamble as it
  * saves, so the run's last packet is still lost.
  */
object PhyTestTwoPacketPostambleTestDriver {
  val stimulus = """
begin : phytest_two_packet_postamble
  reg [63:0] offset, received, bad;
  int shift;
  setup_ucie();
  seed_lfsrs();
  // The forwarded clock centred on the data, as in the gated-postamble test.
  set_clk_en(64'h0);
  set_rx_clk_en(64'h0);
  `WRITE_UCIE(regDrv, `CLK_GATE_EDGE_SEL, CENTRED_EDGE_SEL);
  set_global_delay(CENTRED_TAPS);
  reset_dividers();
  set_clk_en(64'h1);
  set_rx_clk_en(64'h1);
  shift = CLOCK_BURST_UI - 32;
  for (int how = 0; how < 4; how++) begin
    `WRITE_UCIE(regDrv, `TX_CLK_PARK_ALTERNATE, how == 2);
    realign_behind_parked_clock();
    if (how == 1 || how == 2) clock_burst(CLOCK_BURST_UI);
    if (how == 3) set_tx_ui_delays(shift);
    bursts_here(received, bad, offset);
    $display("%s: first UI %0d UI into an RX frame; 0 preamble, 64 UI postamble: %0d of %0d packets, %0d bit errors",
      CASES[how], offset, received, N_PKTS, bad);
    if (bad != 0) $fatal(1, "%s: bit errors", CASES[how]);
    if (how == 0 && offset != 32 - shift)
      $fatal(1, "after an RX divider reset, bursts started %0d UI into a frame, not %0d", offset, 32 - shift);
    if (how != 0 && offset != 0)
      $fatal(1, "%s: the bursts did not start where the frames do", CASES[how]);
    if ((how == 0 || how == 3) && received != N_PKTS - 1)
      $fatal(1, "%s: expected just the run's last packet lost", CASES[how]);
    if ((how == 1 || how == 2) && received != N_PKTS)
      $fatal(1, "%s: two packets of postamble did not deliver every burst", CASES[how]);
    set_tx_ui_delays(0);
  end
  `WRITE_UCIE(regDrv, `TX_CLK_PARK_ALTERNATE, 64'h0);
  `WRITE_UCIE(regDrv, `TX_BURST_PACKETS, 64'h0);
  `WRITE_UCIE(regDrv, `TX_IDLE_PACKETS, 64'h0);
end
""".trim

  val moduleItems = PhyTestGatedPostambleTestDriver.moduleItems + "\n" + """
// A packet plus the 2 UI that move the frames from 30 UI into each burst to
// its start.
localparam int CLOCK_BURST_UI = 34;
localparam string CASES [4] = '{"no clock burst", "34 UI clock burst, parked low",
  "34 UI clock burst, parking high and low in turn", "txUiDelay 2 instead of the clock burst"};

// Data, valid and track, the lanes PhyTest scores.
task automatic set_tx_ui_delays(input int ui);
  for (int lane = 0; lane <= `TRACK_LANE; lane++)
    `WRITE_UCIE(regDrv, `TX_UI_DELAY + lane * `TX_UI_DELAY_WIDTH, ui);
endtask

// FSMs reset on a running clock, then every divider reset behind the parked
// clock, as in `gated_bursts`.
task automatic realign_behind_parked_clock();
  `WRITE_UCIE(regDrv, `TX_DATA_MODE, `DATA_MODE_FINITE);
  `WRITE_UCIE(regDrv, `RX_DATA_MODE, `DATA_MODE_FINITE);
  `WRITE_UCIE(regDrv, `RX_BURST_MODE, 64'h1);
  `WRITE_UCIE(regDrv, `TX_CLK_PREAMBLE, 64'h0);
  restart_fsms();
  set_clk_en(64'h0);
  set_rx_clk_en(64'h0);
  reset_dividers();
  set_clk_en(64'h1);
  set_rx_clk_en(64'h1);
endtask

// `ui` UI of forwarded clock with valid and track low: one manual packet of
// zeros, then `ui` - 32 UI of postamble.
task automatic clock_burst(input int ui);
  for (int g = 0; g <= 4; g++) write_tx_data_chunk(g, 0, 0, 0, 0, 0);
  `WRITE_UCIE(regDrv, `TX_TEST_MODE, `TX_TEST_MODE_MANUAL);
  `WRITE_UCIE(regDrv, `TX_MANUAL_REPEAT_PERIOD, 64'h1);
  `WRITE_UCIE(regDrv, `TX_BURST_PACKETS, 64'h0);
  `WRITE_UCIE(regDrv, `TX_IDLE_PACKETS, 64'h0);
  `WRITE_UCIE(regDrv, `TX_CLK_POSTAMBLE, (ui - 32) / `CLK_POSTAMBLE_UI);
  run_and_drain(1);
endtask

// `N_PKTS` packets of LFSR data in gated bursts with no preamble and two
// packets of postamble, from the frames the dividers and any clock burst left:
// FSMs reset on a running clock, which moves nothing. Returns where in its
// frame the run's first UI landed.
task automatic bursts_here(output reg [63:0] received, output reg [63:0] bad,
                           output reg [63:0] offset);
  reg [63:0] e;
  begin
    `WRITE_UCIE(regDrv, `TX_TEST_MODE, `TX_TEST_MODE_LFSR);
    `WRITE_UCIE(regDrv, `TX_BURST_PACKETS, 64'd2);
    `WRITE_UCIE(regDrv, `TX_IDLE_PACKETS, 64'd4);
    `WRITE_UCIE(regDrv, `TX_CLK_POSTAMBLE, 64 / `CLK_POSTAMBLE_UI);
    restart_fsms();
    run_and_drain(N_PKTS);
    `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, received);
    `READ_UCIE(regDrv, `RX_FRAME_OFFSET, offset);
    bad = 0;
    for (int lane = 0; lane <= `TRACK_LANE; lane++) begin
      `READ_UCIE(regDrv, `RX_BIT_ERRORS + lane * `RX_BIT_ERRORS_WIDTH, e);
      bad = bad + e;
    end
  end
endtask
""".trim
}

class PhyTestTwoPacketPostambleTestDriver extends SVTestDriver {
  override def timeoutCycles = 4000000
  override def dumpWaves = false

  setStimulus(
    "PhyTestTwoPacketPostambleTestDriver",
    PhyTestTwoPacketPostambleTestDriver.stimulus,
    PhyTestTwoPacketPostambleTestDriver.moduleItems
  )
}

/** A software gated-burst test, as a C program on the chip would run it: the
  * burst shape, order of writes and waits a program uses, from the forwarded
  * clock delay `setup_ucie` leaves, which is uncentred. It centres the clock,
  * then sends bursts with three packets of postamble, which cover every RX word
  * alignment (see `PhyTestGatedPostambleTestDriver`).
  */
object PhyTestGatedBurstsProgramTestDriver {
  def stimulus = """
begin : gated_bursts_program
  reg [63:0] w0, w, e, bad, flag, received, phase, edge_sel;
  setup_ucie();
  seed_lfsrs();
  `READ_UCIE(regDrv, `CLK_PHASE_SEL, phase);
  `READ_UCIE(regDrv, `CLK_GATE_EDGE_SEL, edge_sel);
  `WRITE_UCIE(regDrv, `RX_BURST_MODE, 64'h1);
  set_clk_en(64'h0);
  set_rx_clk_en(64'h0);
  `WRITE_UCIE(regDrv, `CLK_GATE_EDGE_SEL, CENTRED_EDGE_SEL);
  set_global_delay(CENTRED_TAPS);
  reset_dividers();
  set_clk_en(64'h1);
  set_rx_clk_en(64'h1);
  `WRITE_UCIE(regDrv, `TX_CLK_POSTAMBLE, 96 / `CLK_POSTAMBLE_UI);
  for (int alternate = 1; alternate >= 0; alternate--) begin
    `WRITE_UCIE(regDrv, `TX_CLK_PARK_ALTERNATE, alternate);
    `WRITE_UCIE(regDrv, `TX_BURST_PACKETS, 64'd6);
    `WRITE_UCIE(regDrv, `TX_IDLE_PACKETS, 64'd10);
    arm(N_PKTS);
    `WRITE_UCIE(regDrv, `TX_CLK_GATE, 64'h1);
    repeat (256) @(posedge digitalClock);
    `READ_UCIE(regDrv, `RX_IDLE_WORDS_OBSERVED, w0);
    repeat (1024) @(posedge digitalClock);
    `READ_UCIE(regDrv, `RX_IDLE_WORDS_OBSERVED, w);
    go(N_PKTS, received);
    bad = 0;
    for (int lane = 0; lane <= `TRACK_LANE; lane++) begin
      `READ_UCIE(regDrv, `RX_BIT_ERRORS + lane * `RX_BIT_ERRORS_WIDTH, e);
      bad = bad + e;
    end
    `READ_UCIE(regDrv, `TX_TEST_FIFO_UNDERFLOW, flag);
    $display("== program's gated bursts, %s: %0d of %0d packets, %0d bit errors, underflow %0d, idle words while parked %0d",
      alternate ? "parking high and low" : "parked low", received, N_PKTS, bad, flag, w - w0);
    if (received != N_PKTS || bad != 0 || flag != 0 || w != w0)
      $fatal(1, "the bring-up program's gated bursts did not come through clean");
    `WRITE_UCIE(regDrv, `TX_CLK_GATE, 64'h0);
    `WRITE_UCIE(regDrv, `TX_BURST_PACKETS, 64'h0);
    `WRITE_UCIE(regDrv, `TX_IDLE_PACKETS, 64'h0);
  end
  set_clk_en(64'h0);
  set_rx_clk_en(64'h0);
  `WRITE_UCIE(regDrv, `CLK_GATE_EDGE_SEL, edge_sel);
  `WRITE_UCIE(regDrv, `CLK_PHASE_SEL, phase);
  apply_clk_cfg();
  reset_dividers();
  set_clk_en(64'h1);
  set_rx_clk_en(64'h1);
end
""".trim

  def moduleItems = """
localparam int N_PKTS = 24;
// The global delay and gate edge select that centre the forwarded clock on the
// data at 16 GT/s.
localparam int CENTRED_TAPS = 34;
localparam int CENTRED_EDGE_SEL = 1;

task automatic arm(input int n);
  reg [63:0] w0, w;
  begin
    `WRITE_UCIE(regDrv, `TEST_TARGET, `TEST_TARGET_MAINBAND);
    `WRITE_UCIE(regDrv, `TX_TEST_MODE, `TX_TEST_MODE_LFSR);
    `WRITE_UCIE(regDrv, `TX_DATA_MODE, `DATA_MODE_FINITE);
    `WRITE_UCIE(regDrv, `RX_DATA_MODE, `DATA_MODE_FINITE);
    `WRITE_UCIE(regDrv, `TX_PACKETS_TO_SEND, n);
    `WRITE_UCIE(regDrv, `RX_PACKETS_TO_RECEIVE, n);
    reset_fsms();
    `READ_UCIE(regDrv, `RX_IDLE_WORDS_OBSERVED, w0);
    for (int i = 0; i < 1024; i++) begin
      `READ_UCIE(regDrv, `RX_IDLE_WORDS_OBSERVED, w);
      if (w - w0 >= 4) break;
    end
  end
endtask

task automatic go(input int n, output reg [63:0] received);
  reg [63:0] st;
  begin
    `WRITE_UCIE(regDrv, `TX_EXECUTE, 64'h1);
    for (int i = 0; i < 4096; i++) begin
      `READ_UCIE(regDrv, `TX_TEST_STATE, st);
      if (st == `TX_TEST_STATE_DONE) break;
    end
    for (int i = 0; i < 4096; i++) begin
      `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, received);
      if (received >= n) break;
    end
  end
endtask
""".trim
}

/** With the PHY test clock at the packet clock. */
class PhyTestGatedBurstsProgramEqualRateTestDriver extends SVTestDriver {
  override def digitalBypassHalfPeriodPs: Double = 1000.0
  override def timeoutCycles = 4000000
  override def dumpWaves = false
  setStimulus(
    "PhyTestGatedBurstsProgramEqualRateTestDriver",
    PhyTestGatedBurstsProgramTestDriver.stimulus,
    PhyTestGatedBurstsProgramTestDriver.moduleItems
  )
}

object TlSimpleTestDriver {

  /** `gate` parks the forwarded clock between frames once the link is up, with
    * three packets of postamble so a frame's last word reaches the far RX at
    * any alignment. The clock is centred first, as training leaves it: with no
    * preamble, the first edge after a park must sample a frame's first UI, and
    * at the global delay's reset value it does not.
    */
  def stimulus(gate: Boolean) = s"""
tl_simple();
${if (gate) s"""set_clk_en(64'h0);
set_rx_clk_en(64'h0);
`WRITE_UCIE(regDrv, `CLK_GATE_EDGE_SEL, ${Codegen.digitalClkGateEdgeSel});
set_global_delay(${Codegen.digitalGlobalDelayTaps});
reset_dividers();
set_clk_en(64'h1);
set_rx_clk_en(64'h1);
`WRITE_UCIE(regDrv, `TX_CLK_POSTAMBLE, 96 / `CLK_POSTAMBLE_UI);
`WRITE_UCIE(regDrv, `TX_CLK_GATE, 64'h1);
repeat (64) @(posedge digitalClock);""" else ""}
begin : round_trip
  reg [63:0] result;
  realtime start;
  // A read's round trip over the mainband loopback with nothing else in
  // flight, in bus clock cycles (`digitalClock`, 2 ns).
  for (int i = 0; i < 4; i++) begin
    `WRITE(mbDrv, 64'h8 * i, 64'h1234_5678_0000_0000 + i);
    start = $$realtime;
    `READ(mbDrv, 64'h8 * i, result);
    $$display("== TL read round trip over the mainband: %0.1f bus clock cycles",
      ($$realtime - start) / 2000.0);
    if (result != 64'h1234_5678_0000_0000 + i)
      $$fatal(1, "read back %x from %0d", result, i);
  end
end
""".trim
}

class TlSimpleTestDriver extends SVTestDriver {
  setStimulus("TlSimpleTestDriver", TlSimpleTestDriver.stimulus(gate = false))
}

/** The same with the forwarded clock gated between frames. */
class TlSimpleGatedTestDriver extends SVTestDriver {
  setStimulus(
    "TlSimpleGatedTestDriver",
    TlSimpleTestDriver.stimulus(gate = true)
  )
}

/** The same at 8 GT/s, where the bus clock outruns the packet clock two to one,
  * as it does on silicon at any rate below 16 GT/s.
  */
class TlSimpleSlowLinkTestDriver extends SVTestDriver {
  override def bypassHalfPeriodPs: Double = 125.0
  setStimulus(
    "TlSimpleSlowLinkTestDriver",
    TlSimpleTestDriver.stimulus(gate = false)
  )
}

/** `align_rx_words` puts the RX words on the TX boundary, so a run frames at UI
  * 0. Then data lane 0 is delayed `d` UI at the RX and every other lane (valid
  * and track included) `d` UI at the TX. Every lane must arrive together, read
  * clean, and frame `d` UI into the word. The largest `d` is odd and over a
  * word, so every stage of both shifters moves.
  */
class UiDelayTestDriver extends SVTestDriver {
  val rxLanes =
    edu.berkeley.cs.uciedigital.phy.Phy.numRxDataLanes(UcieTLParams().numLanes)
  setStimulus(
    "UiDelayTestDriver",
    s"""
begin : ui_delay
  reg [63:0] base, offset, received, errored;
  int d;
  setup_ucie();
  align_rx_words();
  `READ_UCIE(regDrv, `RX_UI_DELAY, base);
  $$display("align_rx_words set every rxUiDelay to %0d", base);
  for (int k = 0; k < 3; k++) begin
    d = k == 0 ? 0 : k == 1 ? 1 : 33;
    for (int l = 0; l < $rxLanes; l++) begin
      `WRITE_UCIE(regDrv, `TX_UI_DELAY + l * `TX_UI_DELAY_WIDTH, l == 0 ? 0 : d);
      `WRITE_UCIE(regDrv, `RX_UI_DELAY + l * `RX_UI_DELAY_WIDTH, l == 0 ? base + d : base);
    end
    run_lfsr(16);
    `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, received);
    `READ_UCIE(regDrv, `RX_FRAME_OFFSET, offset);
    `READ_UCIE(regDrv, `RX_LANE_ERRORED, errored);
    $$display("lanes %0d UI late: %0d packets, framed at UI %0d, lanes errored %0h",
      d, received, offset, errored);
    if (received != 16 || offset != d % 32 || errored != 0)
      $$fatal(1, "the lanes did not arrive together, framed %0d UI in", d % 32);
  end
end
""".trim
  )
}

class SbManualTestDriver extends SVTestDriver {
  setStimulus(
    "SbManualTestDriver",
    """
sb_manual();
          """.trim
  )
}

class TlSidebandTestDriver extends SVTestDriver {
  setStimulus(
    "TlSidebandTestDriver",
    """
tl_sideband();
          """.trim
  )
}

/** Trains every mainband lane over MMIO, the way software would.
  *
  * Nothing here reaches past the register block. `setup_ucie`, `set_tx_delay`,
  * `set_rx_vref` and `run_lfsr` are sequences `Codegen` emits, and the swept
  * codes (`txctl_<lane>_tile`'s delay taps and `rxctl_<lane>_vref`) are pins on
  * the analog tiles. So this measures what a driver on silicon would, through
  * the same registers.
  *
  * Three sweeps, each on every data lane at once: (1) the global delay line,
  * which moves where in the UI the far receiver samples; (2) each lane's own
  * delay trim, at the edge of that eye; (3) the reference ladder, which moves
  * where between the rails the receiver slices. Each lane is scored from its
  * own counters, so one pass trains them all.
  *
  * FRAMING: valid is not swept with the data lanes. The receiver frames every
  * lane on valid's edge, so moving valid with the lanes measures nothing, and a
  * bad pair never aligns, which reads as every lane receiving nothing. With
  * valid held still, a lane that slips a UI has slipped relative to valid.
  * `PhyTest` also scores each capture framed a UI early and late, so the three
  * counters separate wrong data from a one UI slip. Only the nominal counter
  * defines the eye; counting a slipped UI would merge two adjacent UI into one
  * opening. The sweep reports where the other two mattered. Valid itself is not
  * trained, since it cannot be scored against its own framing.
  *
  * Both sweeps must find a bounded run. The test fails if every code works,
  * because a model with no wrong answer does not model what is being trained.
  * `models/eye` provides that; the behavioral models in `scala/resources/vsrc`
  * cannot. See `verilog/README.md`.
  *
  * The pattern and scoring come from `PhyTest`, which `setup_ucie` selects as
  * the controller, since it has the per-lane bit error counters. The LTSM does
  * not yet program either code: `PhyLaneTrainer` reports every calibration
  * state complete without running one. Moving this sweep behind the LTSM means
  * giving that module the registers to drive.
  */
class TrainMainbandTestDriver extends SVTestDriver {
  setStimulus(
    "TrainMainbandTestDriver",
    """
begin : train
  integer global_score[`TRAIN_GLOBAL_CODES];
  integer local_score[`TRAIN_DATA_LANES][`TRAIN_LOCAL_CODES];
  integer vref_score[`TRAIN_DATA_LANES][`TRAIN_VREF_CODES];
  integer trained_local[`TRAIN_DATA_LANES];
  integer trained_vref[`TRAIN_DATA_LANES];
  integer trained_global, edge_global;
  integer run_start, run_len;
  integer clean_nom, clean_any;
  integer global_slipped, vref_slipped;
  integer bounded_global, bounded_vrefs, distinct_local;
  integer unresolved_trims;
  real lag0, ps_per_code, ui_ps, eye_ui;
  string row;

  // `integer` comes up X, and X plus one stays X.
  bounded_global = 0;
  bounded_vrefs = 0;
  distinct_local = 0;
  unresolved_trims = 0;
  global_slipped = 0;
  vref_slipped = 0;

  setup_ucie();
  seed_lfsrs();
  // The phase sweeps slice two grid steps off the terminated code, a third of
  // the swing off the terminated eye's middle and inside it, on the tile as
  // here: in
  // these noise-free models a threshold at the middle makes every phase read
  // as some framing of the pattern (see `EyeDiagramTestDriver`). Sweep 3
  // trains the threshold afterwards.
  for (int l = 0; l < `TRAIN_DATA_LANES; l++)
    set_rx_vref(l, `RX_VREF_TERMINATED + 2 * `TRAIN_VREF_STEP);

  $display("Training %0d data lanes over MMIO, framing on valid (lane %0d)",
           `TRAIN_DATA_LANES, `TRAIN_VALID_LANE);

  // SWEEP 1: where in the UI the far side samples, for every lane at once.
  //
  // The global line delays the quadrature clock, which the forwarded clock
  // lanes carry, so this moves the sampling point across the data. Its range
  // is a little over a UI, so the eye should open and close once: a run of
  // clean codes with dirty ones either side. Codes outside the run are near
  // an edge, where `rxBitErrorsEarly` and `rxBitErrorsLate` detect a lane
  // that slipped into the next UI.
  for (int g = 0; g < `TRAIN_GLOBAL_CODES; g++) begin
    set_clk_en(0);
    set_global_delay(g * `TRAIN_GLOBAL_STEP);
    set_clk_en(1);
    run_lfsr(`TRAIN_PACKETS);
    run_lfsr(`TRAIN_PACKETS);
    score_lanes();
    clean_nom = 0;
    clean_any = 0;
    for (int l = 0; l < `TRAIN_DATA_LANES; l++) begin
      if (lane_framing[l] == 0) clean_nom = clean_nom + 1;
      if (lane_framing[l] <= 2) clean_any = clean_any + 1;
    end
    global_score[g] = (clean_nom == `TRAIN_DATA_LANES) ? 1 : 0;
    if (clean_any > clean_nom) global_slipped = global_slipped + 1;
    $display("  global %3d: %0d/%0d clean, %0d/%0d if a slipped UI is allowed%s",
             g * `TRAIN_GLOBAL_STEP, clean_nom, `TRAIN_DATA_LANES,
             clean_any, `TRAIN_DATA_LANES,
             clean_any > clean_nom ? "   <- slip resolved by early/late" : "");
    report_framing();
  end

  longest_run(global_score, `TRAIN_GLOBAL_CODES, run_start, run_len);
  trained_global = (run_start + run_len / 2) * `TRAIN_GLOBAL_STEP;
  if (run_len > 0 && run_len < `TRAIN_GLOBAL_CODES) bounded_global = 1;
  // One end of the run, where a lane is marginal. There a per-lane trim
  // decides whether it reads clean, so sweep 2 parks there.
  edge_global = run_start * `TRAIN_GLOBAL_STEP;
  row = "";
  for (int g = 0; g < `TRAIN_GLOBAL_CODES; g++)
    row = {row, global_score[g] == 1 ? "#" : "."};
  $display("  global eye: %s  (%0d codes, code %0d)",
           row, run_len, trained_global);

  // How much of a UI the eye spans. The step and the UI both come from the
  // clocks rather than a model's constants, since the delay line models
  // differ in tap size: the UI is half a TX clock period, and the step is how
  // far one sweep step moves the quadrature clock against the TX clock. The
  // run's clean codes span at least one step fewer than their count.
  tx_q_lag(0, ui_ps, lag0);
  tx_q_lag(`TRAIN_GLOBAL_STEP, ui_ps, ps_per_code);
  ps_per_code = ps_per_code - lag0;
  if (ps_per_code < 0.0) ps_per_code = ps_per_code + 2.0 * ui_ps;
  eye_ui = (run_len - 1) * ps_per_code / ui_ps;
  $display("  global eye: at least %0.1f ps of a %0.1f ps UI (%0.2f UI), %0.2f ps a code",
           (run_len - 1) * ps_per_code, ui_ps, eye_ui, ps_per_code);

  // SWEEP 2: each lane's own trim, at the edge of the global eye.
  //
  // A lane's line spans a fraction of the eye, so at the eye's middle every
  // code reads clean. At the edge the trim decides, and lanes with a long or
  // short clock tree arm pick different codes. With the skew model off every
  // arm is identical and every lane picks the same code; that is correct for
  // that model, not a failure.
  //
  // A trim only delays its lane's data. At the run's early end the sample
  // sits less than one global step after the data's edge, so each lane reads
  // clean up to the trim that brings its edge onto the sample, and dirty
  // after. A run that ends at code 0 means the edge was within one trim step
  // of the sample there. It says nothing about how wide the eye is.
  //
  // This runs before the reference is trained, at the reference sweep 1 was
  // clean with. At the eye's edge the vertical margin is as thin as the
  // horizontal one, so one ladder step can read dirty, which says nothing
  // about the trim.
  set_clk_en(0);
  set_global_delay(edge_global);
  set_clk_en(1);

  for (int c = 0; c < `TRAIN_LOCAL_CODES; c++) begin
    set_clk_en(0);
    for (int l = 0; l < `TRAIN_DATA_LANES; l++)
      set_tx_delay(l, c * `TRAIN_LOCAL_STEP);
    set_clk_en(1);
    run_lfsr(`TRAIN_PACKETS);
    run_lfsr(`TRAIN_PACKETS);
    score_lanes();
    clean_nom = 0;
    for (int l = 0; l < `TRAIN_DATA_LANES; l++) begin
      local_score[l][c] = (lane_framing[l] == 0) ? 1 : 0;
      if (lane_framing[l] == 0) clean_nom = clean_nom + 1;
    end
    $display("  local %3d: %0d/%0d clean",
             c * `TRAIN_LOCAL_STEP, clean_nom, `TRAIN_DATA_LANES);
    report_framing();
  end

  for (int l = 0; l < `TRAIN_DATA_LANES; l++) begin
    longest_run(local_score[l], `TRAIN_LOCAL_CODES, run_start, run_len);
    trained_local[l] = (run_start + run_len / 2) * `TRAIN_LOCAL_STEP;
    if (l > 0 && trained_local[l] != trained_local[0])
      distinct_local = distinct_local + 1;
    row = "";
    for (int c = 0; c < `TRAIN_LOCAL_CODES; c++)
      row = {row, local_score[l][c] == 1 ? "#" : "."};
    $display("  lane %2d trim: %s  (%0d codes, code %0d)",
             l, row, run_len, trained_local[l]);
    if (run_start != 0 || run_len == `TRAIN_LOCAL_CODES)
      unresolved_trims = unresolved_trims + 1;
  end

  set_clk_en(0);
  set_global_delay(trained_global);
  for (int l = 0; l < `TRAIN_DATA_LANES; l++) set_tx_delay(l, trained_local[l]);
  set_clk_en(1);

  // SWEEP 3: what level each data lane slices against, at the sampling point
  // and the trims the first two sweeps settled on. Down the ladder from its
  // top code: a higher code is a lower threshold, so the first step, the top
  // code, slices just under VSS and each later one a step higher.
  for (int i = 0; i < `TRAIN_VREF_CODES; i++) begin
    for (int l = 0; l < `TRAIN_DATA_LANES; l++)
      set_rx_vref(l, `TRAIN_VREF_TOP - i * `TRAIN_VREF_STEP);
    run_lfsr(`TRAIN_PACKETS);
    run_lfsr(`TRAIN_PACKETS);
    score_lanes();
    clean_nom = 0;
    clean_any = 0;
    for (int l = 0; l < `TRAIN_DATA_LANES; l++) begin
      vref_score[l][i] = (lane_framing[l] == 0) ? 1 : 0;
      if (lane_framing[l] == 0) clean_nom = clean_nom + 1;
      if (lane_framing[l] <= 2) clean_any = clean_any + 1;
    end
    if (clean_any > clean_nom) vref_slipped = vref_slipped + 1;
    $display("  vref_sel %3d: %0d/%0d clean, %0d/%0d if a slipped UI is allowed%s",
             `TRAIN_VREF_TOP - i * `TRAIN_VREF_STEP, clean_nom, `TRAIN_DATA_LANES,
             clean_any, `TRAIN_DATA_LANES,
             clean_any > clean_nom ? "   <- slip resolved by early/late" : "");
    report_framing();
  end

  for (int l = 0; l < `TRAIN_DATA_LANES; l++) begin
    longest_run(vref_score[l], `TRAIN_VREF_CODES, run_start, run_len);
    trained_vref[l] = `TRAIN_VREF_TOP - (run_start + run_len / 2) * `TRAIN_VREF_STEP;
    // Bounded at both ends: a run that reaches the end of the ladder has its
    // middle there, not at the eye's.
    if (run_len > 0 && run_start > 0 && run_start + run_len < `TRAIN_VREF_CODES)
      bounded_vrefs = bounded_vrefs + 1;
    row = "";
    for (int i = 0; i < `TRAIN_VREF_CODES; i++)
      row = {row, vref_score[l][i] == 1 ? "#" : "."};
    $display("  lane %2d vref: %s  (%0d codes, code %0d)",
             l, row, run_len, trained_vref[l]);
  end

  for (int l = 0; l < `TRAIN_DATA_LANES; l++) set_rx_vref(l, trained_vref[l]);

  // The link at the codes every lane picked for itself.
  $display("Trained:");
  set_clk_en(0);
  set_global_delay(trained_global);
  for (int l = 0; l < `TRAIN_DATA_LANES; l++) set_tx_delay(l, trained_local[l]);
  set_clk_en(1);
  for (int l = 0; l < `TRAIN_DATA_LANES; l++) begin
    set_rx_vref(l, trained_vref[l]);
    $display("  lane %2d: trim %0d, vref_sel %0d",
             l, trained_local[l], trained_vref[l]);
  end
  $display("  global : code %0d", trained_global);
  $display("  lanes on a trim of their own: %0d", distinct_local);

  run_lfsr(`TRAIN_PACKETS);
  run_lfsr(`TRAIN_PACKETS);
  score_lanes();
  for (int l = 0; l < `TRAIN_DATA_LANES; l++) begin
    assert(lane_framing[l] == 0)
      else $fatal(1, "Lane %0d is not clean at its trained codes (framing code %0d)",
                  l, lane_framing[l]);
  end

  // A sweep that never finds a wrong answer is not measuring anything. The
  // global line covers just over a UI, so its eye has to be bounded; the
  // reference ladder covers the DAC's whole range, past the swing at both
  // rails, so every lane's reference eye has to be bounded at both ends.
  assert(bounded_global == 1)
    else $fatal(1, "The global delay eye is not bounded: every code works, so the sampling point is not being resolved");
  assert(bounded_vrefs == `TRAIN_DATA_LANES)
    else $fatal(1, "%0d of %0d lanes have a reference eye bounded at both ends: the slicer is not comparing against VREF, or the ladder does not reach past the swing",
                bounded_vrefs, `TRAIN_DATA_LANES);
  // The models open about two thirds of a UI at 16 GT/s. Half a UI catches
  // anything that closes the eye by a sixth of one, which the bounded check
  // above lets through until a single code is left.
  assert(eye_ui >= 0.5)
    else $fatal(1, "The global delay eye is %0.2f UI, expected at least 0.5", eye_ui);
  // Each lane starts clean at the eye's early end, and its trim range is
  // longer than a global step, so its trim must walk it out of the eye.
  assert(unresolved_trims == 0)
    else $fatal(1, "%0d lanes' trims did not move them out of the eye from its early end: the trim is not reaching the lane, or its range is shorter than a global step",
                unresolved_trims);

  $display("TEST PASSED");
end
          """.trim,
    moduleItems = TestDriverItems.scoring + """

// Sets the global delay line to `taps` and measures the TX clock's half
// period and how long after a TX clock rising edge the quadrature clock rises.
// Both clocks are the clocking tile's outputs, past the TX gate.
task automatic tx_q_lag(input integer taps, output real half, output real lag);
  real t0, t1;
  begin
    set_clk_en(0);
    set_global_delay(taps);
    set_clk_en(1);
    repeat (16) @(posedge SimTop.harness.ucieTL.phy.clkTile.TxClk);
    @(posedge SimTop.harness.ucieTL.phy.clkTile.TxClk) t0 = $realtime;
    @(posedge SimTop.harness.ucieTL.phy.clkTile.TxClkQ) t1 = $realtime;
    lag = t1 - t0;
    @(posedge SimTop.harness.ucieTL.phy.clkTile.TxClk) half = ($realtime - t0) / 2.0;
  end
endtask
"""
  )
}

class TlLongTestDriver extends SVTestDriver {
  setStimulus(
    "TlLongTestDriver",
    """
tl_long();
          """.trim
  )
}

/** Moves the PHY test and TX sideband clocks from their bypass pins onto the
  * PLL dividers, between PLLs, and back, the way bring-up does.
  *
  * Covers: the gate each apply shuts across a switch; each PLL following its
  * enable, even under a divider that uses it; and each register block keeping
  * its contents.
  *
  * Each apply must shut exactly the gates of the clocks it changes. Shuts are
  * counted, since a missing gate makes a runt pulse only if the switch falls
  * inside a pulse, and these do not. As a backstop, neither clock may show a
  * phase shorter than its half period.
  */
class PllClockingTestDriver extends SVTestDriver {
  setStimulus(
    "PllClockingTestDriver",
    """
begin : pll_clocking
  reg [63:0] cap;
  reg [63:0] kp8, dbias12, dcoarse8;
  real p;
  integer fails;
  fails = 0;

  // Out of chip reset the block is held in the UCIe reset, with the UCIe main
  // and RX forwarded clocks off, and the PHY test and TX sideband clocks on
  // their bypass pins and running.
  `EXPECT_UCIE(regDrv, `UCIE_RST, 64'h1);
  `EXPECT_UCIE(regDrv, `CLK_EN, 64'h0);
  `EXPECT_UCIE(regDrv, `RX_CLK_EN, 64'h0);
  `EXPECT_UCIE(regDrv, `PHY_TEST_CLK_EN, 64'h1);
  `EXPECT_UCIE(regDrv, `SB_CLK_EN, 64'h1);
  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);

  // The PLL settings are applied fields: a write reaches the cells only at
  // an apply. Both PLLs are off here; the models run on these settings, so
  // the nominal ones go back before either starts.
  `READ_UCIE(regDrv, `PLL8_KP, kp8);
  `READ_UCIE(regDrv, `PLL12_DBIAS, dbias12);
  `READ_UCIE(regDrv, `PLL8_DCOARSE, dcoarse8);
  `WRITE_UCIE(regDrv, `PLL8_KP, 64'h1234);
  `WRITE_UCIE(regDrv, `PLL12_DBIAS, 64'h0ab);
  `WRITE_UCIE(regDrv, `PLL8_DCOARSE, 64'h15);
  #20000;
  if (`CLOCKING_TILE.Pll8Cfg_kp !== kp8[15:0] || `CLOCKING_TILE.Pll8Dcoarse !== dcoarse8[5:0]) begin
    $display("FAIL: a PLL setting reached the tile without an apply");
    fails = fails + 1;
  end
  apply_clk_cfg();
  if (`CLOCKING_TILE.Pll8Cfg_kp !== 16'h1234 || `CLOCKING_TILE.Pll12Cfg_dbias !== 9'h0ab ||
      `CLOCKING_TILE.Pll8Dcoarse !== 6'h15) begin
    $display("FAIL: the apply did not carry the PLL settings to the tile");
    fails = fails + 1;
  end
  `EXPECT_UCIE(regDrv, `PLL8_KP, 64'h1234);
  `WRITE_UCIE(regDrv, `PLL8_KP, kp8);
  `WRITE_UCIE(regDrv, `PLL12_DBIAS, dbias12);
  `WRITE_UCIE(regDrv, `PLL8_DCOARSE, dcoarse8);
  apply_clk_cfg();

  // Something to read back from each clock's register block.
  `WRITE_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'hdeadbeef);
  `READ_UCIE(regDrv, `PCIE_EXT_CAP_ID, cap);
  phytest_period(p);
  check_period("PHY test clock on its bypass pin", p, 1250.0, fails);
  sb_period(p);
  check_period("TX sideband clock on its bypass pin", p, 1250.0, fails);
  pulse_mon_en = 1;
  mark_gate_shuts();

  // PHY test clock onto PLL8 / 8, starting PLL8.
  use_internal_clk(0, 4);
  `EXPECT_UCIE(regDrv, `CLK_CFG_BUSY, 64'h0);
  check_gate_shuts("Moving the PHY test clock onto PLL8", 1, 0, fails);
  `EXPECT_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'hdeadbeef);
  wait_pll_settle();
  count_rates();
  check_rate("PHY test clock on PLL8 / 8", rate_pt, 0, 1, 8, fails);

  // TX sideband clock onto PLL12 / 15, starting PLL12 in the same apply.
  `WRITE_UCIE(regDrv, `PLL12_EN, 64'h1);
  `WRITE_UCIE(regDrv, `SB_CLK_SRC_SEL, 64'h1);
  `WRITE_UCIE(regDrv, `SB_CLK_DIV, 64'h3);
  `WRITE_UCIE(regDrv, `SB_CLK_BYPASS_EN, 64'h0);
  apply_clk_cfg();
  `EXPECT_UCIE(regDrv, `CLK_CFG_BUSY, 64'h0);
  check_gate_shuts("Moving the TX sideband clock onto PLL12", 0, 1, fails);
  `EXPECT_UCIE(regDrv, `PCIE_EXT_CAP_ID, cap);
  wait_pll_settle();
  count_rates();
  check_rate("TX sideband clock on PLL12 / 15", rate_sb, 1, 1, 15, fails);

  // Both PLL enables off, under both dividers. The enables pass through, so
  // both PLLs stop, and both clocks with them. The apply shuts each clock's
  // gate before its PLL stops, so no pulse is cut, and the gates stay shut
  // while the PLLs are off. Nothing touches either window meanwhile.
  `WRITE_UCIE(regDrv, `PLL8_EN, 64'h0);
  `WRITE_UCIE(regDrv, `PLL12_EN, 64'h0);
  apply_clk_cfg();
  `EXPECT_UCIE(regDrv, `CLK_CFG_BUSY, 64'h0);
  check_gate_shuts("Turning both PLL enables off", 1, 1, fails);
  if (`CLOCKING_TILE.Pll8En !== 1'b0 || `CLOCKING_TILE.Pll12En !== 1'b0) begin
    $display("FAIL: a PLL stayed on against its enable");
    fails = fails + 1;
  end
  if (`CLOCKING_TILE.PhyTestClkEn !== 1'b0 || `CLOCKING_TILE.SbClkEn !== 1'b0) begin
    $display("FAIL: a gate opened onto a PLL that is off");
    fails = fails + 1;
  end
  // And back on. The gates are still shut, and the apply holds them until
  // each PLL locks, so both windows answer as soon as it finishes.
  `WRITE_UCIE(regDrv, `PLL8_EN, 64'h1);
  `WRITE_UCIE(regDrv, `PLL12_EN, 64'h1);
  apply_clk_cfg();
  check_gate_shuts("Turning both PLL enables back on", 0, 0, fails);
  `READ_UCIE(regDrv, `PCIE_EXT_CAP_ID, cap);
  `EXPECT_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'hdeadbeef);
  wait_pll_settle();
  count_rates();
  check_rate("PHY test clock on PLL8 / 8 again", rate_pt, 0, 1, 8, fails);

  // A new setting for a running PLL moves behind the gate of the clock it
  // feeds. The PLL keeps running, and the gate stays shut a dwell after the
  // change too, so a lock the change upsets would hold it. PLL12, under the
  // sideband, doesn't change, so its gate stays open.
  pll8_restarts = 0;
  `WRITE_UCIE(regDrv, `PLL8_KP, 64'h4321);
  apply_clk_cfg();
  check_gate_shuts("Retuning PLL8 under the PHY test clock", 1, 0, fails);
  if (pll8_restarts != 0) begin
    $display("FAIL: retuning PLL8 turned it off %0d times", pll8_restarts);
    fails = fails + 1;
  end
  $display("PHY test gate shut for %0.0f ps over the retune", pt_shut_len);
  if (pt_shut_len < 2.0 * 32 * 2000.0) begin
    $display("FAIL: the PHY test gate opened less than a dwell after the retune");
    fails = fails + 1;
  end
  `EXPECT_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'hdeadbeef);

  // TX sideband clock onto PLL8 / 10. Changing the PLL is a change under the
  // clock. PLL12, which nothing takes now, goes off in the same apply.
  `WRITE_UCIE(regDrv, `SB_CLK_SRC_SEL, 64'h0);
  `WRITE_UCIE(regDrv, `SB_CLK_DIV, 64'h2);
  `WRITE_UCIE(regDrv, `PLL12_EN, 64'h0);
  apply_clk_cfg();
  check_gate_shuts("Moving the TX sideband clock onto PLL8", 0, 1, fails);
  if (`CLOCKING_TILE.Pll12En !== 1'b0) begin
    $display("FAIL: PLL12 stayed on against its enable");
    fails = fails + 1;
  end
  `EXPECT_UCIE(regDrv, `PCIE_EXT_CAP_ID, cap);
  count_rates();
  check_rate("TX sideband clock on PLL8 / 10", rate_sb, 0, 1, 10, fails);

  // The PHY test clock onto PLL12 at the same /8: a change of PLL alone, with
  // PLL12 enabled in the same apply. The gate has to shut for it. (The TX
  // sideband divider allows only its two 800 MHz settings, PLL8 / 10 and
  // PLL12 / 15, so it cannot change PLL alone.)
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_SRC_SEL, 64'h1);
  `WRITE_UCIE(regDrv, `PLL12_EN, 64'h1);
  apply_clk_cfg();
  check_gate_shuts("Moving the PHY test clock onto PLL12", 1, 0, fails);
  if (`CLOCKING_TILE.Pll12En !== 1'b1) begin
    $display("FAIL: PLL12 was not turned on for the PHY test clock");
    fails = fails + 1;
  end
  `EXPECT_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'hdeadbeef);
  wait_pll_settle();
  count_rates();
  check_rate("PHY test clock on PLL12 / 8", rate_pt, 1, 1, 8, fails);

  // Both back onto their bypass pins, with both PLLs off in the same apply.
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_BYPASS_EN, 64'h1);
  `WRITE_UCIE(regDrv, `SB_CLK_BYPASS_EN, 64'h1);
  `WRITE_UCIE(regDrv, `PLL8_EN, 64'h0);
  `WRITE_UCIE(regDrv, `PLL12_EN, 64'h0);
  apply_clk_cfg();
  check_gate_shuts("Moving both back", 1, 1, fails);
  `EXPECT_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'hdeadbeef);
  `EXPECT_UCIE(regDrv, `PCIE_EXT_CAP_ID, cap);
  phytest_period(p);
  check_period("PHY test clock back on its bypass pin", p, 1250.0, fails);
  sb_period(p);
  check_period("TX sideband clock back on its bypass pin", p, 1250.0, fails);
  if (`CLOCKING_TILE.Pll8En !== 1'b0 || `CLOCKING_TILE.Pll12En !== 1'b0) begin
    $display("FAIL: a PLL stayed on against its enable");
    fails = fails + 1;
  end

  pulse_mon_en = 0;
  // Under the shortest half period either clock has, 320 ps at PLL12 / 8
  // (PLL12 starts at 12.5 GHz), and far over a runt.
  check_pulses(300.0, fails);
  if (fails != 0) $fatal(1, "%0d PLL clocking checks failed", fails);
end
          """.trim,
    moduleItems = TestDriverItems.clocking + """

// Times PLL8 was switched off.
integer pll8_restarts = 0;
always @(negedge `CLOCKING_TILE.Pll8En) pll8_restarts = pll8_restarts + 1;

// How long the PHY test gate was last shut.
real pt_shut_at = 0.0, pt_shut_len = 0.0;
always @(negedge `CLOCKING_TILE.PhyTestClkEn) pt_shut_at = $realtime;
always @(posedge `CLOCKING_TILE.PhyTestClkEn) pt_shut_len = $realtime - pt_shut_at;
"""
  )
}

/** Stops the PHY test and TX sideband clocks with software's own enables, and
  * releases an apply's gates by each ungate source.
  *
  * A shut gate holds its clock high (the gated clock is inverted on its way
  * out) and passes no edges, and the register block behind it resumes when it
  * opens. Each clock's meter reads 0 while it is stopped and its rate while it
  * runs: bring-up reads the meters before touching a register window. Then,
  * with `clkCfgGatePhyTest` and `clkCfgGateSb` off, software shuts a gate
  * itself for a switch; the apply must leave it shut so software can wait for
  * the PLL to lock before letting the new clock out.
  *
  * Last, the ungate sources: `mmio`, `delay`, and `pllLock`, which ends at once
  * because the PLLs have no lock pin and the tile ties lock high.
  */
class ClkEnTestDriver extends SVTestDriver {
  setStimulus(
    "ClkEnTestDriver",
    """
begin : clk_en
  reg [63:0] cap;
  real p;
  real t;
  integer e0;
  integer fails;
  fails = 0;

  // Out of reset, nothing runs the TX and RX divided clocks.
  wait_meter_windows();
  expect_meter("TX divided clock out of reset", `CLK_METER_TX_DIV, 0, fails);
  expect_meter("RX divided clock out of reset", `CLK_METER_RX_DIV, 0, fails);
  expect_meter("PHY test clock on its bypass pin", `CLK_METER_PHY_TEST, 1638, fails);
  expect_meter("TX sideband clock on its bypass pin", `CLK_METER_SB, 1638, fails);

  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  `WRITE_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'hdeadbeef);
  `READ_UCIE(regDrv, `PCIE_EXT_CAP_ID, cap);
  pulse_mon_en = 1;

  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_EN, 64'h0);
  #20000;
  e0 = pt_edges;
  #50000;
  if (pt_edges != e0 || `CLOCKING_TILE.PhyTestClk !== 1'b1) begin
    $display("FAIL: PHY test clock ran with its gate shut");
    fails = fails + 1;
  end
  wait_meter_windows();
  expect_meter("PHY test clock, gated", `CLK_METER_PHY_TEST, 0, fails);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_EN, 64'h1);
  `EXPECT_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'hdeadbeef);

  `WRITE_UCIE(regDrv, `SB_CLK_EN, 64'h0);
  #20000;
  e0 = sb_edges;
  #50000;
  if (sb_edges != e0 || `CLOCKING_TILE.SbClk !== 1'b1) begin
    $display("FAIL: TX sideband clock ran with its gate shut");
    fails = fails + 1;
  end
  wait_meter_windows();
  expect_meter("TX sideband clock, gated", `CLK_METER_SB, 0, fails);
  expect_meter("PHY test clock, ungated again", `CLK_METER_PHY_TEST, 1638, fails);
  `WRITE_UCIE(regDrv, `SB_CLK_EN, 64'h1);
  `EXPECT_UCIE(regDrv, `PCIE_EXT_CAP_ID, cap);

  // Software gating the switch onto PLL8 / 8 itself.
  `WRITE_UCIE(regDrv, `CLK_CFG_GATE_PHY_TEST, 64'h0);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_EN, 64'h0);
  `WRITE_UCIE(regDrv, `PLL8_EN, 64'h1);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_DIV, 64'h4);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_BYPASS_EN, 64'h0);
  apply_clk_cfg();
  if (`CLOCKING_TILE.PhyTestClkEn !== 1'b0) begin
    $display("FAIL: the apply opened a gate software had shut");
    fails = fails + 1;
  end
  // Lock is tied high, so software waits out the loop itself.
  wait_pll_settle();
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_EN, 64'h1);
  `EXPECT_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'hdeadbeef);
  count_rates();
  check_rate("PHY test clock on PLL8 / 8", rate_pt, 0, 1, 8, fails);
  wait_meter_windows();
  expect_meter("PHY test clock on PLL8 / 8", `CLK_METER_PHY_TEST, 2048, fails);

  // The same for the TX sideband clock, onto PLL8 / 10, which is locked.
  `WRITE_UCIE(regDrv, `CLK_CFG_GATE_SB, 64'h0);
  `WRITE_UCIE(regDrv, `SB_CLK_EN, 64'h0);
  `WRITE_UCIE(regDrv, `SB_CLK_SRC_SEL, 64'h0);
  `WRITE_UCIE(regDrv, `SB_CLK_DIV, 64'h2);
  `WRITE_UCIE(regDrv, `SB_CLK_BYPASS_EN, 64'h0);
  apply_clk_cfg();
  `EXPECT_UCIE(regDrv, `CLK_CFG_BUSY, 64'h0);
  if (`CLOCKING_TILE.SbClkEn !== 1'b0) begin
    $display("FAIL: the apply opened the sideband gate software had shut");
    fails = fails + 1;
  end
  `WRITE_UCIE(regDrv, `SB_CLK_EN, 64'h1);
  `EXPECT_UCIE(regDrv, `PCIE_EXT_CAP_ID, cap);
  count_rates();
  check_rate("TX sideband clock on PLL8 / 10", rate_sb, 0, 1, 10, fails);

  // From here each apply moves the PHY test clock and shuts its gate itself.
  `WRITE_UCIE(regDrv, `CLK_CFG_GATE_PHY_TEST, 64'h1);

  // `mmio`: the gate stays shut until software releases it. A release
  // written before the apply doesn't count.
  `WRITE_UCIE(regDrv, `CLK_CFG_UNGATE_SRC, 64'h1);
  `WRITE_UCIE(regDrv, `CLK_CFG_UNGATE_REQ, 64'h1);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_DIV, 64'h5);
  `WRITE_UCIE(regDrv, `CLK_CFG_APPLY, 64'h1);
  wait_meter_windows();
  `EXPECT_UCIE(regDrv, `CLK_CFG_BUSY, 64'h1);
  expect_meter("PHY test clock waiting for a release", `CLK_METER_PHY_TEST, 0, fails);
  `WRITE_UCIE(regDrv, `CLK_CFG_UNGATE_REQ, 64'h1);
  wait_not_busy("an apply released by software", fails);
  `EXPECT_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'hdeadbeef);
  count_rates();
  check_rate("PHY test clock on PLL8 / 12", rate_pt, 0, 1, 12, fails);

  // `delay`: the gate opens `CLK_CFG_UNGATE_DELAY` chip cycles into the
  // wait, after the dwell, and before the dwell out. 2000 cycles is 4 us.
  `WRITE_UCIE(regDrv, `CLK_CFG_UNGATE_SRC, 64'h2);
  `WRITE_UCIE(regDrv, `CLK_CFG_UNGATE_DELAY, 64'd2000);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_DIV, 64'h4);
  `WRITE_UCIE(regDrv, `CLK_CFG_APPLY, 64'h1);
  wait (`CLOCKING_TILE.PhyTestClkEn === 1'b0);
  t = $realtime;
  wait (`CLOCKING_TILE.PhyTestClkEn === 1'b1);
  t = ($realtime - t) / 2000.0;
  $display("PHY test gate shut for %0.1f chip cycles under a 2000-cycle delay", t);
  if (t < 2000.0 || t > 2100.0) begin
    $display("FAIL: the delay source should shut the gate for 2000 cycles plus the dwell");
    fails = fails + 1;
  end
  wait_not_busy("an apply released by the delay", fails);
  count_rates();
  check_rate("PHY test clock back on PLL8 / 8", rate_pt, 0, 1, 8, fails);

  // `pllLock`: lock is tied high, so the apply ends without a release.
  `WRITE_UCIE(regDrv, `CLK_CFG_UNGATE_SRC, 64'h0);
  `WRITE_UCIE(regDrv, `PLL12_EN, 64'h1);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_SRC_SEL, 64'h1);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_DIV, 64'h5);
  `WRITE_UCIE(regDrv, `CLK_CFG_APPLY, 64'h1);
  wait_not_busy("an apply waiting on the tied-high lock", fails);
  `EXPECT_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'hdeadbeef);
  wait_pll_settle();
  count_rates();
  check_rate("PHY test clock on PLL12 / 12", rate_pt, 1, 1, 12, fails);

  pulse_mon_en = 0;
  check_pulses(400.0, fails);
  if (fails != 0) $fatal(1, "%0d clock enable checks failed", fails);
end
          """.trim,
    moduleItems = TestDriverItems.clocking + """

// Two whole meter windows and a few cycles: long enough for a meter to read a
// clock that stopped or started before the call.
task automatic wait_meter_windows();
  repeat (2 * `CLK_METER_WINDOW_CYCLES + 16) @(posedge digitalClock);
endtask

// Fails unless a clock meter reads within 4 counts of `want`.
task automatic expect_meter(
  input string what, input [63:0] addr, input integer want,
  inout integer fails
);
  reg [63:0] got;
  begin
    `READ_UCIE(regDrv, addr, got);
    $display("%s: meter %0d, want %0d", what, got, want);
    if (got + 4 < want || got > want + 4) begin
      $display("FAIL: %s: meter %0d, want %0d", what, got, want);
      fails = fails + 1;
    end
  end
endtask

// Polls `clkCfgBusy`, failing if the apply doesn't finish.
task automatic wait_not_busy(input string what, inout integer fails);
  reg [63:0] busy;
  begin
    busy = 1;
    for (int i = 0; i < 1024 && busy != 0; i++)
      `READ_UCIE(regDrv, `CLK_CFG_BUSY, busy);
    if (busy != 0) begin
      $display("FAIL: %s never finished", what);
      fails = fails + 1;
    end
  end
endtask
"""
  )
}

/** The TX divider resets must find the TX gate shut.
  *
  * `ucieRst` and `txDividerRst` reset the TX dividers. A shut still on its way
  * through the TX gate's synchronizer leaves the gate open, so TxClk reaches
  * the lane dividers as they leave reset. At /4 of a 100 MHz bypass clock,
  * TxClk is 25 MHz, so the shut takes 240 ns or more. Two writes in a row beat
  * it, which the last step shows. The generated `reset_ucie` and
  * `reset_dividers` wait for the gate, so every reset they make finds it shut.
  */
class TxGateResetTestDriver extends SVTestDriver {
  override def bypassHalfPeriodPs: Double = 5000.0
  setStimulus(
    "TxGateResetTestDriver",
    """
begin : tx_gate_reset
  integer fails;
  fails = 0;
  // Nine 40 ns TxClk periods are 180 cycles of the 500 MHz chip clock.
  `WRITE_UCIE(regDrv, `CLK_CFG_GATE_DWELL, 64'd256);
  set_main_clk(64'h3, 64'h2);
  tx_rst_mon_en = 1;
  reset_ucie();
  set_clk_en(64'h1);
  #2000000;
  reset_dividers();
  set_clk_en(64'h1);
  #2000000;
  reset_ucie();
  $display("TX divider resets: %0d, with the TX gate not shut: %0d",
           tx_rsts, tx_rsts_gate_open);
  if (tx_rsts != 4 || tx_rsts_gate_open != 0) begin
    $display("FAIL: the helpers should make 4 resets, all with the gate shut");
    fails = fails + 1;
  end

  // By hand, with no wait: the reset beats the shut.
  set_clk_en(64'h1);
  #2000000;
  `WRITE_UCIE(regDrv, `CLK_EN, 64'h0);
  `WRITE_UCIE(regDrv, `TX_DIVIDER_RST, 64'h1);
  `WRITE_UCIE(regDrv, `TX_DIVIDER_RST, 64'h0);
  if (tx_rsts != 5 || tx_rsts_gate_open != 1) begin
    $display("FAIL: a reset right after clkEn = 0 should find the gate open");
    fails = fails + 1;
  end
  if (fails != 0) $fatal(1, "%0d TX gate reset checks failed", fails);
end
          """.trim,
    moduleItems = TestDriverItems.clocking + TestDriverItems.txClkResets
  )
}

/** A chip reset in the middle of a run, then the bring-up again.
  *
  * The block's chip reset is typically the uncore reset: the pad reset,
  * stretched, then synchronized to the chip clock. It asserts at once and
  * releases on a chip clock edge, as here. It lands at TX /2 with an LFSR run
  * going and the TX gate open. It resets the TX dividers and the TX gate
  * together, so the gate must be shut after it. Then the bring-up procedure
  * (the clocks, then `setup_ucie`) must give a clean link at the same tap, and
  * each TX divider reset it makes must find the gate shut.
  */
class WarmResetTestDriver extends SVTestDriver {
  override def timeoutCycles: Int = 400000
  setStimulus(
    "WarmResetTestDriver",
    """
begin : warm_reset
  integer tap, clean, open_at_reset;
  set_main_clk(64'h3, 64'h1);
  setup_ucie();
  seed_lfsrs();
  tap = -1;
  for (int t = 0; t < 4 && tap < 0; t++) begin
    try_tap(t * 16, clean);
    if (clean) tap = t * 16;
  end
  if (tap < 0) $fatal(1, "no tap carries a clean run at /2 before the reset");
  $display("Clean at tap %0d before the reset", tap);

  // An endless run, so traffic is moving when the reset lands.
  `WRITE_UCIE(regDrv, `TX_DATA_MODE, `DATA_MODE_INFINITE);
  `WRITE_UCIE(regDrv, `RX_DATA_MODE, `DATA_MODE_INFINITE);
  reset_fsms();
  `WRITE_UCIE(regDrv, `TX_EXECUTE, 64'h1);
  repeat (200) @(posedge digitalClock);
  if (`CLOCKING_TILE.txClkGate.en_sync !== 6'h3f)
    $fatal(1, "the TX gate should be open before the reset");

  tx_rst_mon_en = 1;
  #333;
  reset = 1'b1;
  repeat (20) @(posedge digitalClock);
  reset = 1'b0;
  repeat (5) @(posedge digitalClock);
  // The gate's reset and the dividers' assert together, so the monitor may
  // see the gate either way at this one.
  open_at_reset = tx_rsts_gate_open;
  $display("The chip reset made %0d TX divider resets", tx_rsts);
  if (tx_rsts != 1)
    $fatal(1, "the chip reset should make one TX divider reset");
  if (`CLOCKING_TILE.txClkGate.en_sync !== 6'b0 ||
      `CLOCKING_TILE.txClkGate.q_sync !== 3'b0)
    $fatal(1, "the TX gate should be shut after the chip reset");
  `EXPECT_UCIE(regDrv, `UCIE_RST, 64'h1);
  `EXPECT_UCIE(regDrv, `CLK_EN, 64'h0);

  set_main_clk(64'h3, 64'h1);
  setup_ucie();
  seed_lfsrs();
  try_tap(tap, clean);
  if (!clean) $fatal(1, "tap %0d is not clean after the reset", tap);
  $display("Clean at tap %0d after the reset. %0d more TX divider resets, %0d with the gate open",
           tap, tx_rsts - 1, tx_rsts_gate_open - open_at_reset);
  if (tx_rsts_gate_open != open_at_reset)
    $fatal(1, "the bring-up reset the TX dividers with the TX gate open");
end
          """.trim,
    moduleItems = TestDriverItems.clocking + TestDriverItems.txClkResets +
      TestDriverItems.scoring + """

// Two LFSR runs at global delay `taps`, then whether every data lane read
// clean. Every divider is realigned behind the new delay with both clocks
// gated, as the bring-up guide asks (section 2.5).
task automatic try_tap(input integer taps, output integer clean);
  begin
    set_clk_en(0);
    set_rx_clk_en(0);
    set_global_delay(taps);
    reset_dividers();
    set_clk_en(1);
    set_rx_clk_en(1);
    run_lfsr(`TRAIN_PACKETS);
    wait_for_packets();
    run_lfsr(`TRAIN_PACKETS);
    wait_for_packets();
    score_lanes();
    clean = 1;
    for (int l = 0; l < `TRAIN_DATA_LANES; l++)
      if (lane_framing[l] != 0) clean = 0;
  end
endtask
"""
  )
}

/** With the rate table in charge, a new negotiated rate is applied with no
  * software involved.
  *
  * Training moves `freqSel`; forcing it at the clock register block stands in
  * for a negotiated rate. The two entries differ only in TX division. So each
  * apply must shut the UCIe main clock's gate, leave the PHY test and TX
  * sideband clocks running, and only then tell the controller its clocks are
  * ready at the new rate. Last, the rate moves again mid-apply: the apply
  * copies the entry it started with, and another applies the new one.
  */
class RateAutoApplyTestDriver extends SVTestDriver {
  setStimulus(
    "RateAutoApplyTestDriver",
    """
begin : rate_auto_apply
  reg [63:0] busy;
  // What `freqSel` is forced to. A force cannot take a loop variable, which
  // is automatic, so it follows this instead.
  reg [3:0] freq_sel;
  // The TX division select's values, in the order the tile took them.
  integer div_changes;
  integer divs[0:3];
  integer fails;
  fails = 0;

  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  `WRITE_UCIE(regDrv, `CLK_EN, 64'h1);
  // The analog bypass pin, /1 and /2, and no PLL, each entry with its own
  // phase, which the table applies with `clkPhaseFromTable`.
  set_rate_cfg_with_phase(0, 3, 0, 0, 0, 46, 1);
  set_rate_cfg_with_phase(1, 3, 1, 0, 0, 30, 0);
  `WRITE_UCIE(regDrv, `CLK_PHASE_FROM_TABLE, 64'h1);
  freq_sel = 4'd0;
  force `UCIE_CLK_REGS.io_freqSel = freq_sel;
  #20000;
  main_gate_shuts = 0;
  pt_gate_shuts = 0;
  sb_gate_shuts = 0;
  `WRITE_UCIE(regDrv, `FREQ_SEL_AUTO_EN, 64'h1);

  // The tile runs the reset phase, not rate 0's entry, so turning the table
  // on applies that entry at once.
  #1000000;
  busy = 1;
  for (int i = 0; i < 256 && busy != 0; i++)
    `READ_UCIE(regDrv, `CLK_CFG_BUSY, busy);
  $display("Table on at rate 0: %0d UCIe main gate shuts, %0d taps, edge select %0d",
           main_gate_shuts, $countones(`CLOCKING_TILE.PhaseSel), `CLOCKING_TILE.ClkGateEdgeSel);
  if (main_gate_shuts != 1 || $countones(`CLOCKING_TILE.PhaseSel) !== 46 ||
      `CLOCKING_TILE.ClkGateEdgeSel !== 1'b1) begin
    $display("FAIL: turning the table on should apply rate 0's entry once");
    fails = fails + 1;
  end
  main_gate_shuts = 0;

  for (int r = 1; r >= 0; r--) begin
    freq_sel = r;
    #1000000;
    busy = 1;
    for (int i = 0; i < 256 && busy != 0; i++)
      `READ_UCIE(regDrv, `CLK_CFG_BUSY, busy);
    `EXPECT_UCIE(regDrv, `FREQ_SEL_OBSERVED, r);
    $display("Rate %0d: TX division select %0d, clocks ready %0d for rate %0d, phase %0d, %0d taps, edge select %0d",
             r, `CLOCKING_TILE.TxClkDiv, `UCIE_CLK_REGS.io_clksReady,
             `UCIE_CLK_REGS.io_clksReadyFreqSel, `CLOCKING_TILE.TxClkPhase,
             $countones(`CLOCKING_TILE.PhaseSel), `CLOCKING_TILE.ClkGateEdgeSel);
    if (`CLOCKING_TILE.TxClkDiv !== r) begin
      $display("FAIL: rate %0d's entry was not applied", r);
      fails = fails + 1;
    end
    // The entry's phase moved with its rate: 46 taps with edge select 1 at
    // /1, 30 taps at /2.
    if (`CLOCKING_TILE.TxClkPhase !== 3'd0 ||
        $countones(`CLOCKING_TILE.PhaseSel) !== (r == 0 ? 46 : 30) ||
        `CLOCKING_TILE.ClkGateEdgeSel !== (r == 0)) begin
      $display("FAIL: rate %0d's phase was not applied with its entry", r);
      fails = fails + 1;
    end
    // And the direct registers read what the table applied.
    `EXPECT_UCIE(regDrv, `TX_CLK_PHASE, 64'h0);
    `EXPECT_UCIE(regDrv, `CLK_PHASE_SEL, r == 0 ? 64'h3fff_ffff_ffff : 64'h3fff_ffff);
    `EXPECT_UCIE(regDrv, `CLK_GATE_EDGE_SEL, r == 0 ? 64'h1 : 64'h0);
    if (`UCIE_CLK_REGS.io_clksReady !== 1'b1 ||
        `UCIE_CLK_REGS.io_clksReadyFreqSel !== r) begin
      $display("FAIL: clocks not reported ready at rate %0d", r);
      fails = fails + 1;
    end
  end

  // Software never asked for either apply.
  `EXPECT_UCIE(regDrv, `CLK_CFG_APPLY, 64'h0);
  $display("Gate shuts: UCIe main %0d, PHY test %0d, TX sideband %0d",
           main_gate_shuts, pt_gate_shuts, sb_gate_shuts);
  if (main_gate_shuts != 2) begin
    $display("FAIL: expected the UCIe main clock gated once per apply");
    fails = fails + 1;
  end
  if (pt_gate_shuts != 0 || sb_gate_shuts != 0) begin
    $display("FAIL: an apply stopped a clock it changed nothing under");
    fails = fails + 1;
  end

  // The rate moves again while an apply waits out its gate dwell. That
  // apply copies the entry for the rate it started on; another follows for
  // the new one.
  set_rate_cfg_with_phase(2, 3, 2, 0, 1, 30, 0);
  div_changes = 0;
  fork : div_watch
    forever @(`CLOCKING_TILE.TxClkDiv) begin
      if (div_changes < 4) divs[div_changes] = `CLOCKING_TILE.TxClkDiv;
      div_changes = div_changes + 1;
    end
  join_none
  freq_sel = 4'd2;
  // The apply starts about 10 ns later and copies 64 ns after that.
  #30000;
  freq_sel = 4'd1;
  #1000000;
  busy = 1;
  for (int i = 0; i < 256 && busy != 0; i++)
    `READ_UCIE(regDrv, `CLK_CFG_BUSY, busy);
  disable div_watch;
  $display("Rate 2 then 1 mid-apply: %0d TX division changes, %0d then %0d; coarse phase now %0d",
           div_changes, divs[0], divs[1], `CLOCKING_TILE.TxClkPhase);
  if (div_changes != 2 || divs[0] != 2 || divs[1] != 1) begin
    $display("FAIL: expected rate 2's entry, then rate 1's");
    fails = fails + 1;
  end
  // Rate 2's entry carried coarse phase 1, rate 1's phase 0: the last apply's
  // phase stands.
  if (`CLOCKING_TILE.TxClkPhase !== 3'd0) begin
    $display("FAIL: rate 1's phase did not replace rate 2's");
    fails = fails + 1;
  end

  `WRITE_UCIE(regDrv, `FREQ_SEL_AUTO_EN, 64'h0);
  release `UCIE_CLK_REGS.io_freqSel;
  if (fails != 0) $fatal(1, "%0d rate auto-apply checks failed", fails);
end
          """.trim,
    moduleItems = TestDriverItems.clocking
  )
}

/** The rate table's auto-apply when `freqSel`'s bits arrive a cycle apart: the
  * sequencer must apply only the rate `freqSel` settles on, never the value it
  * reads for one cycle on the way, and start no apply before the rate has held
  * still for `freqSelSettleCycles` cycles. Also an apply software writes with
  * the table in charge, landing in the first cycle of a change, must wait for
  * the rate to settle too.
  *
  * Rates 2, 5 and 7 run the analog bypass pin at /1, /2 and /4, so an apply of
  * rate 7's entry shows as the TX division select moving to 2. For the software
  * apply, rate 7's entry is rewritten to rate 2's clocking, so the table alone
  * starts nothing for it, and the rate the apply latches shows which entry it
  * took.
  */
class RateSkewApplyTestDriver extends SVTestDriver {
  setStimulus(
    "RateSkewApplyTestDriver",
    s"""
begin : rate_skew_apply
  integer fails, lat, seen;
  fails = 0;

  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  `WRITE_UCIE(regDrv, `CLK_EN, 64'h1);
  set_rate_cfg_with_phase(2, 3, 0, 0, 0, 46, 1);
  set_rate_cfg_with_phase(5, 3, 1, 0, 0, 46, 1);
  set_rate_cfg_with_phase(7, 3, 2, 0, 0, 46, 1);
  freq_sel = 4'd2;
  force `UCIE_CLK_REGS.io_freqSel = freq_sel;
  #20000;
  `WRITE_UCIE(regDrv, `FREQ_SEL_AUTO_EN, 64'h1);
  wait_idle();
  $$display("At rate 2: TX division select %0d", `CLOCKING_TILE.TxClkDiv);

  // 2 to 5 with the bits a cycle apart: the rate reads 7 for one cycle
  starts = 0;
  main_gate_shuts = 0;
  watch = 1;
  @(negedge `REGS_CLK);
  change_at = $$time;
  freq_sel = 4'd7;
  @(negedge `REGS_CLK);
  freq_sel = 4'd5;
  wait_idle();
  watch = 0;
  $$display("Skewed 2 to 5 via 7: %0d applies, %0d main gate shuts, TX division select %0d",
            starts, main_gate_shuts, `CLOCKING_TILE.TxClkDiv);
  for (int i = 0; i < starts && i < 8; i++)
    if (start_rate[i] == 7) begin
      $$display("FAIL: the sequencer applied rate 7's entry, which the rate read for one cycle");
      fails = fails + 1;
    end
  if (`CLOCKING_TILE.TxClkDiv !== 2'd1) begin
    $$display("FAIL: rate 5's entry is not what the tile runs");
    fails = fails + 1;
  end

  // A clean change, 5 to 2: no apply before the rate has held still
  starts = 0;
  watch = 1;
  @(negedge `REGS_CLK);
  change_at = $$time;
  freq_sel = 4'd2;
  wait_idle();
  watch = 0;
  $$display("Clean 5 to 2: %0d applies, the first at edge %0d after the pins", starts, start_edge[0]);
  if (starts != 1 || start_rate[0] != 2 || start_edge[0] < 3 + ${UcieClkRegs.freqSelSettleCycles}) begin
    $$display("FAIL: expected one apply of rate 2, no earlier than edge %0d", 3 + ${UcieClkRegs.freqSelSettleCycles});
    fails = fails + 1;
  end

  // Software's apply with the table in charge, landing in the first cycle of
  // a change. First the register write's latency, from a negedge to the
  // request reading 1 (an apply of rate 2's entry, which changes nothing).
  set_rate_cfg_with_phase(7, 3, 0, 0, 0, 46, 1);
  @(negedge `REGS_CLK);
  fork
    `WRITE_UCIE(regDrv, `CLK_CFG_APPLY, 64'h1);
    begin
      lat = 0;
      while (`UCIE_CLK_REGS.applyReq !== 1'b1) begin
        @(negedge `REGS_CLK);
        lat = lat + 1;
      end
    end
  join
  wait_idle();
  $$display("A write of clkCfgApply reaches the request %0d cycles after it starts", lat);
  // The synchronized rate moves on the third edge after the pins, so the pins
  // change `lat - 3` cycles after the write starts
  starts = 0;
  main_gate_shuts = 0;
  watch = 1;
  seen = -1;
  fork
    begin
      @(negedge `REGS_CLK);
      if (lat < 3) repeat (3 - lat) @(negedge `REGS_CLK);
      `WRITE_UCIE(regDrv, `CLK_CFG_APPLY, 64'h1);
    end
    begin
      @(negedge `REGS_CLK);
      if (lat > 3) repeat (lat - 3) @(negedge `REGS_CLK);
      change_at = $$time;
      freq_sel = 4'd7;
      @(negedge `REGS_CLK);
      freq_sel = 4'd5;
      for (int e = 2; e <= 4 && seen < 0; e++) begin
        @(negedge `REGS_CLK);
        if (`UCIE_CLK_REGS.applyReq === 1'b1) seen = e;
      end
    end
  join
  wait_idle();
  watch = 0;
  $$display("Software apply in the change: the request first read 1 at edge %0d; %0d applies, %0d main gate shuts, TX division select %0d",
            seen, starts, main_gate_shuts, `CLOCKING_TILE.TxClkDiv);
  if (seen != 3) begin
    $$display("FAIL: the write did not land in the first cycle of the change (edge 3)");
    fails = fails + 1;
  end
  for (int i = 0; i < starts && i < 8; i++)
    if (start_rate[i] == 7) begin
      $$display("FAIL: software's apply took rate 7's entry, which the rate read for one cycle");
      fails = fails + 1;
    end

  `WRITE_UCIE(regDrv, `FREQ_SEL_AUTO_EN, 64'h0);
  release `UCIE_CLK_REGS.io_freqSel;
  if (fails != 0) $$fatal(1, "%0d skewed-rate apply checks failed", fails);
end
          """.trim,
    moduleItems = TestDriverItems.clocking + s"""
`define REGS_CLK `UCIE_CLK_REGS.auto_clock_in_clock

reg [3:0] freq_sel;

// Each apply the sequencer starts while `watch` is set: the rate it latched
// and the clock edge after the last pin change it started on
bit watch = 0;
integer starts = 0;
integer start_rate[0:7], start_edge[0:7];
time change_at = 0;
reg prev_idle = 1'b1;
always @(negedge `REGS_CLK) begin
  if (watch && prev_idle && `UCIE_CLK_REGS.applyState != 0) begin
    $$display("%0t: apply %0d starts, rate %0d, edge %0d after the pins", $$time, starts,
              `UCIE_CLK_REGS.applyRate, ($$time - change_at) / 2000);
    if (starts < 8) begin
      start_rate[starts] = `UCIE_CLK_REGS.applyRate;
      start_edge[starts] = ($$time - change_at) / 2000;
    end
    starts = starts + 1;
  end
  prev_idle = `UCIE_CLK_REGS.applyState == 0;
end
always @(`CLOCKING_TILE.TxClkDiv)
  if (watch) $$display("%0t: TX division select %0d", $$time, `CLOCKING_TILE.TxClkDiv);
always @(`CLOCKING_TILE.ClkGateEn)
  if (watch) $$display("%0t: UCIe main clock gate %s", $$time, `CLOCKING_TILE.ClkGateEn ? "open" : "shut");

// Until the sequencer is idle again
task automatic wait_idle();
  reg [63:0] busy;
  #1000000;
  busy = 1;
  for (int i = 0; i < 256 && busy != 0; i++)
    `READ_UCIE(regDrv, `CLK_CFG_BUSY, busy);
endtask
"""
  )
}

/** Sweeps the TX quadrature clock's coarse phase at /2 off an 8 GHz main clock,
  * as bring-up software does: the even codes, then the odd.
  *
  * The span is four half cycles of 62.5 ps in the 250 ps TX period. The divider
  * has no reset, and a code's low bit picks the main clock edge it counts on,
  * so changing that bit can slip it a main clock period. So the check is what a
  * sweep relies on: within each half the step is a whole main clock period, and
  * the two halves sit half a period apart, so the four codes reach all four
  * half cycles.
  *
  * `clkGateEdgeSel` is written first. It starts no apply; the first phase's
  * apply must take it to the tile.
  *
  * Then `clkPhaseAutoApply`: off (reset), a phase write waits for an apply; on,
  * the write starts one by itself. Last, a longer `clkCfgGateDwell` holds the
  * phase back until it ends.
  */
class TxPhaseTestDriver extends SVTestDriver {
  setStimulus(
    "TxPhaseTestDriver",
    """
begin : tx_phase
  real a, step;
  real lead[4];
  integer fails;
  integer c;
  integer order[4] = '{0, 2, 1, 3};
  fails = 0;

  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  set_clk_en(64'h1);
  set_main_clk(3, 1);
  `WRITE_UCIE(regDrv, `CLK_GATE_EDGE_SEL, 64'h1);
  #20000;
  `EXPECT_UCIE(regDrv, `CLK_CFG_BUSY, 64'h0);
  if (`CLOCKING_TILE.ClkGateEdgeSel !== 1'b0) begin
    $display("FAIL: clkGateEdgeSel reached the tile without an apply");
    fails = fails + 1;
  end
  for (int k = 0; k < 4; k++) begin
    c = order[k];
    set_tx_phase(c);
    #20000;
    @(posedge `CLOCKING_TILE.TxClk) a = $realtime;
    @(posedge `CLOCKING_TILE.TxClkQ) lead[c] = $realtime - a;
    $display("Phase %0d: TXCLKQ rises %0.1f ps after TXCLK", c, lead[c]);
  end
  // Within each half, the next rotate: a whole main clock period, which is
  // half the TX period, so either way round.
  for (int h = 0; h < 2; h++) begin
    step = lead[h] - lead[h + 2];
    if (step < 0.0) step = step + 250.0;
    if (step < 124.0 || step > 126.0) begin
      $display("FAIL: phases %0d and %0d are %0.1f ps apart, not 125",
               h, h + 2, step);
      fails = fails + 1;
    end
  end
  // Across the halves: half a main clock period, give or take whole ones.
  step = lead[0] - lead[1];
  while (step < 0.0) step = step + 125.0;
  while (step >= 125.0) step = step - 125.0;
  if (step < 61.5 || step > 63.5) begin
    $display("FAIL: the odd phases are %0.1f ps off the even ones, not 62.5",
             step);
    fails = fails + 1;
  end
  if (`CLOCKING_TILE.ClkGateEdgeSel !== 1'b1) begin
    $display("FAIL: the phase's apply did not carry clkGateEdgeSel");
    fails = fails + 1;
  end
  // Auto-apply off: the write alone reaches nothing.
  `WRITE_UCIE(regDrv, `TX_CLK_PHASE, 64'h1);
  #20000;
  `EXPECT_UCIE(regDrv, `CLK_CFG_BUSY, 64'h0);
  if (`CLOCKING_TILE.TxClkPhase !== 3'd3) begin
    $display("FAIL: a phase write reached the tile with auto-apply off");
    fails = fails + 1;
  end
  // Auto-apply on: the pending phase applies, and so does the next write.
  `WRITE_UCIE(regDrv, `CLK_PHASE_AUTO_APPLY, 64'h1);
  #1000000;
  `EXPECT_UCIE(regDrv, `CLK_CFG_BUSY, 64'h0);
  if (`CLOCKING_TILE.TxClkPhase !== 3'd1) begin
    $display("FAIL: turning auto-apply on did not apply the pending phase");
    fails = fails + 1;
  end
  `WRITE_UCIE(regDrv, `TX_CLK_PHASE, 64'h2);
  #1000000;
  `EXPECT_UCIE(regDrv, `CLK_CFG_BUSY, 64'h0);
  if (`CLOCKING_TILE.TxClkPhase !== 3'd2) begin
    $display("FAIL: a phase write did not apply itself with auto-apply on");
    fails = fails + 1;
  end
  // A longer gate dwell holds the phase back: 1000 chip cycles is 2 us
  // before it moves and 2 us after.
  `WRITE_UCIE(regDrv, `CLK_CFG_GATE_DWELL, 64'd1000);
  `WRITE_UCIE(regDrv, `TX_CLK_PHASE, 64'h3);
  #1000000;
  `EXPECT_UCIE_MSG(regDrv, `CLK_CFG_BUSY, 64'h1, "apply ended before the gate dwell");
  if (`CLOCKING_TILE.TxClkPhase !== 3'd2) begin
    $display("FAIL: the phase moved before the gate dwell ended");
    fails = fails + 1;
  end
  #4000000;
  `EXPECT_UCIE_MSG(regDrv, `CLK_CFG_BUSY, 64'h0, "apply did not end after both dwells");
  if (`CLOCKING_TILE.TxClkPhase !== 3'd3) begin
    $display("FAIL: the phase did not move after the gate dwell");
    fails = fails + 1;
  end
  `WRITE_UCIE(regDrv, `CLK_CFG_GATE_DWELL, 64'd32);
  `WRITE_UCIE(regDrv, `CLK_PHASE_AUTO_APPLY, 64'h0);
  if (fails != 0) $fatal(1, "%0d TX phase checks failed", fails);
end
          """.trim,
    moduleItems = TestDriverItems.clocking
  )
}

/** Manual mode on the clock register block: every output its own register.
  *
  * All the block's outputs are read off its ports, and each step names the one
  * output that should change. Entering and leaving manual mode must change
  * nothing. In manual mode each control takes effect when written, with no
  * apply and none of the FSM's rules: a PLL a divider uses can be turned off,
  * the UCIe reset no longer reaches the dividers, and software drives the
  * controller's clock handshake.
  */
class ClkManualTestDriver extends SVTestDriver {
  setStimulus(
    "ClkManualTestDriver",
    """
begin : clk_manual
  clk_outs_t prev, want;
  integer moved;
  integer fails;
  fails = 0;

  // FSM mode: the PHY test clock onto PLL8 / 8, then PLL8's enable off. The
  // FSM passes the enable through, even with the divider on PLL8, and then
  // back on. PLL12 on too, so the steps below have something to turn off.
  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  `WRITE_UCIE(regDrv, `PLL12_EN, 64'h1);
  use_internal_clk(0, 4);
  `WRITE_UCIE(regDrv, `PLL8_EN, 64'h0);
  apply_clk_cfg();
  #10000;
  if (`UCIE_CLK_REGS.io_pll8En !== 1'b0) begin
    $display("FAIL: FSM mode kept PLL8 on against its enable");
    fails = fails + 1;
  end
  `WRITE_UCIE(regDrv, `PLL8_EN, 64'h1);
  apply_clk_cfg();
  `WRITE_UCIE(regDrv, `CLK_EN, 64'h1);
  #10000;
  if (`UCIE_CLK_REGS.io_pll8En !== 1'b1) begin
    $display("FAIL: FSM mode did not turn PLL8 back on");
    fails = fails + 1;
  end

  // Into manual mode, watching every output through the switch.
  prev = clk_outs();
  moved = 0;
  fork
    set_clk_manual(1);
    repeat (400) begin
      #250;
      if (clk_outs() !== prev) moved = moved + 1;
    end
  join
  if (moved != 0) begin
    $display("FAIL: entering manual mode moved an output");
    fails = fails + 1;
  end
  check_outs(prev, "entering manual mode", fails);
  // The registers read back what was driven.
  `EXPECT_UCIE(regDrv, `PLL8_EN, 64'h1);
  `EXPECT_UCIE(regDrv, `PHY_TEST_CLK_BYPASS_EN, 64'h0);

  // Every control on its own.
  want = clk_outs(); want.clkEn = 1'b0; step(`CLK_EN, 0, want, "clkEn", fails);
  want = clk_outs(); want.mainClkSel = 2'd1; step(`MAIN_CLK_SEL, 1, want, "mainClkSel", fails);
  want = clk_outs(); want.txClkDiv = 2'd2; step(`TX_CLK_DIV, 2, want, "txClkDiv", fails);
  want = clk_outs(); want.txClkPhase = 3'd3; step(`TX_CLK_PHASE, 3, want, "txClkPhase", fails);
  want = clk_outs(); want.pll12En = 1'b0; step(`PLL12_EN, 0, want, "pll12En", fails);
  want = clk_outs(); want.phyTestClkEn = 1'b0;
  step(`PHY_TEST_CLK_EN, 0, want, "phyTestClkEn", fails);
  // PLL8 off, with the PHY test divider still taking it.
  want = clk_outs(); want.pll8En = 1'b0; step(`PLL8_EN, 0, want, "pll8En", fails);
  want = clk_outs(); want.phyTestClkDiv = 3'd1;
  step(`PHY_TEST_CLK_DIV, 1, want, "phyTestClkDiv", fails);
  want = clk_outs(); want.phyTestClkSrcSel = 1'b1;
  step(`PHY_TEST_CLK_SRC_SEL, 1, want, "phyTestClkSrcSel", fails);
  want = clk_outs(); want.phyTestClkBypassEn = 1'b1;
  step(`PHY_TEST_CLK_BYPASS_EN, 1, want, "phyTestClkBypassEn", fails);
  want = clk_outs(); want.sbClkEn = 1'b0; step(`SB_CLK_EN, 0, want, "sbClkEn", fails);
  want = clk_outs(); want.sbClkDiv = 2'd3; step(`SB_CLK_DIV, 3, want, "sbClkDiv", fails);
  want = clk_outs(); want.sbClkSrcSel = 1'b1; step(`SB_CLK_SRC_SEL, 1, want, "sbClkSrcSel", fails);
  want = clk_outs(); want.sbClkBypassEn = 1'b0;
  step(`SB_CLK_BYPASS_EN, 0, want, "sbClkBypassEn", fails);
  want = clk_outs(); want.rxClkEn = 1'b1; step(`RX_CLK_EN, 1, want, "rxClkEn", fails);
  want = clk_outs(); want.rxClkFromTxQ = 1'b1;
  step(`RX_CLK_FROM_TX_Q, 1, want, "rxClkFromTxQ", fails);
  want = clk_outs(); want.clkPhaseSel = 64'h0; step(`CLK_PHASE_SEL, 0, want, "clkPhaseSel", fails);
  want = clk_outs(); want.clkGateEdgeSel = 1'b1;
  step(`CLK_GATE_EDGE_SEL, 1, want, "clkGateEdgeSel", fails);
  // The UCIe reset holds both divider resets, as in FSM mode; then each
  // divider reset alone.
  want = clk_outs(); want.ucieRst = 1'b1;
  want.txDividerRstb = 1'b0; want.rxDividerRstb = 1'b0;
  step(`UCIE_RST, 1, want, "ucieRst", fails);
  want = clk_outs(); want.ucieRst = 1'b0;
  want.txDividerRstb = 1'b1; want.rxDividerRstb = 1'b1;
  step(`UCIE_RST, 0, want, "ucieRst release", fails);
  want = clk_outs(); want.txDividerRstb = 1'b0;
  step(`TX_DIVIDER_RST, 1, want, "txDividerRst", fails);
  want = clk_outs(); want.rxDividerRstb = 1'b0;
  step(`RX_DIVIDER_RST, 1, want, "rxDividerRst", fails);
  want = clk_outs(); want.txDividerRstb = 1'b1;
  step(`TX_DIVIDER_RST, 0, want, "txDividerRst release", fails);
  want = clk_outs(); want.rxDividerRstb = 1'b1;
  step(`RX_DIVIDER_RST, 0, want, "rxDividerRst release", fails);
  // The controller's clock handshake.
  want = clk_outs(); want.clksReady = ~want.clksReady;
  step(`MANUAL_CLKS_READY, want.clksReady, want, "manualClksReady", fails);
  want = clk_outs(); want.clksReadyFreqSel = 4'd5;
  step(`MANUAL_CLKS_READY_FREQ_SEL, 5, want, "manualClksReadyFreqSel", fails);
  // Neither an apply nor the rate table does anything.
  want = clk_outs(); step(`CLK_CFG_APPLY, 1, want, "clkCfgApply", fails);
  `EXPECT_UCIE(regDrv, `CLK_CFG_BUSY, 64'h0);
  want = clk_outs(); step(`FREQ_SEL_AUTO_EN, 1, want, "freqSelAutoEn", fails);
  `WRITE_UCIE(regDrv, `FREQ_SEL_AUTO_EN, 64'h0);

  // Somewhere the FSM can take over from: both clocks back on their bypass
  // pins, and the UCIe main clock on its bypass pin, gated.
  `WRITE_UCIE(regDrv, `SB_CLK_BYPASS_EN, 64'h1);
  `WRITE_UCIE(regDrv, `MAIN_CLK_SEL, 64'h3);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_EN, 64'h1);
  `WRITE_UCIE(regDrv, `SB_CLK_EN, 64'h1);
  #10000;

  // Out of manual mode. Nothing moves but the clock handshake, which is the
  // FSM's again.
  prev = clk_outs();
  moved = 0;
  fork
    set_clk_manual(0);
    repeat (400) begin
      #250;
      want = clk_outs();
      want.clksReady = prev.clksReady;
      want.clksReadyFreqSel = prev.clksReadyFreqSel;
      if (want !== prev) moved = moved + 1;
    end
  join
  if (moved != 0) begin
    $display("FAIL: leaving manual mode moved an output");
    fails = fails + 1;
  end

  // And the FSM runs again: an apply moves the TX division under the gate.
  set_clk_en(64'h1);
  #10000;
  main_gate_shuts = 0;
  set_main_clk(3, 0);
  `EXPECT_UCIE(regDrv, `CLK_CFG_BUSY, 64'h0);
  if (`UCIE_CLK_REGS.io_txClkDiv !== 2'd0 || `UCIE_CLK_REGS.io_clkEn !== 1'b1 ||
      main_gate_shuts != 1) begin
    $display("FAIL: the FSM did not apply after manual mode (div %0d, clkEn %0d, %0d gate shuts)",
             `UCIE_CLK_REGS.io_txClkDiv, `UCIE_CLK_REGS.io_clkEn, main_gate_shuts);
    fails = fails + 1;
  end

  if (fails != 0) $fatal(1, "%0d manual mode checks failed", fails);
end
          """.trim,
    moduleItems = TestDriverItems.clocking + "\n" + """
// Every output of the clock register block, read off its port.
typedef struct packed {
  logic [1:0] mainClkSel;
  logic pll8En;
  logic pll12En;
  logic [1:0] txClkDiv;
  logic [2:0] txClkPhase;
  logic [2:0] phyTestClkDiv;
  logic phyTestClkSrcSel;
  logic phyTestClkBypassEn;
  logic [1:0] sbClkDiv;
  logic sbClkSrcSel;
  logic sbClkBypassEn;
  logic rxClkFromTxQ;
  logic [63:0] clkPhaseSel;
  logic clkEn;
  logic clkGateEdgeSel;
  logic rxClkEn;
  logic phyTestClkEn;
  logic sbClkEn;
  logic txDividerRstb;
  logic rxDividerRstb;
  logic ucieRst;
  logic clksReady;
  logic [3:0] clksReadyFreqSel;
} clk_outs_t;

function automatic clk_outs_t clk_outs();
  clk_outs_t o;
  o.mainClkSel = `UCIE_CLK_REGS.io_mainClkSel;
  o.pll8En = `UCIE_CLK_REGS.io_pll8En;
  o.pll12En = `UCIE_CLK_REGS.io_pll12En;
  o.txClkDiv = `UCIE_CLK_REGS.io_txClkDiv;
  o.txClkPhase = `UCIE_CLK_REGS.io_txClkPhase;
  o.phyTestClkDiv = `UCIE_CLK_REGS.io_phyTestClkDiv;
  o.phyTestClkSrcSel = `UCIE_CLK_REGS.io_phyTestClkSrcSel;
  o.phyTestClkBypassEn = `UCIE_CLK_REGS.io_phyTestClkBypassEn;
  o.sbClkDiv = `UCIE_CLK_REGS.io_sbClkDiv;
  o.sbClkSrcSel = `UCIE_CLK_REGS.io_sbClkSrcSel;
  o.sbClkBypassEn = `UCIE_CLK_REGS.io_sbClkBypassEn;
  o.rxClkFromTxQ = `UCIE_CLK_REGS.io_rxClkFromTxQ;
  o.clkPhaseSel = `UCIE_CLK_REGS.io_clkPhaseSel;
  o.clkEn = `UCIE_CLK_REGS.io_clkEn;
  o.clkGateEdgeSel = `UCIE_CLK_REGS.io_clkGateEdgeSel;
  o.rxClkEn = `UCIE_CLK_REGS.io_rxClkEn;
  o.phyTestClkEn = `UCIE_CLK_REGS.io_phyTestClkEn;
  o.sbClkEn = `UCIE_CLK_REGS.io_sbClkEn;
  o.txDividerRstb = `UCIE_CLK_REGS.io_txDividerRstb;
  o.rxDividerRstb = `UCIE_CLK_REGS.io_rxDividerRstb;
  o.ucieRst = `UCIE_CLK_REGS.io_ucieRst;
  o.clksReady = `UCIE_CLK_REGS.io_clksReady;
  o.clksReadyFreqSel = `UCIE_CLK_REGS.io_clksReadyFreqSel;
  return o;
endfunction

// Fails unless the outputs are now exactly `want`.
task automatic check_outs(input clk_outs_t want, input string what, inout integer fails);
  clk_outs_t got;
  got = clk_outs();
  if (got !== want) begin
    $display("FAIL: %s: outputs %h, expected %h (differing bits %h)",
             what, got, want, got ^ want);
    fails = fails + 1;
  end
endtask

// Writes one register and checks the outputs are then exactly `want`, with
// no apply in between.
task automatic step(
  input [63:0] addr, input [63:0] val, input clk_outs_t want, input string what,
  inout integer fails
);
  `WRITE_UCIE(regDrv, addr, val);
  #10000;
  check_outs(want, what, fails);
endtask
"""
  )
}

/** The PHY test and TX sideband dividers at every ratio they allow, off both
  * PLLs.
  *
  * Neither divider has a duty cycle corrector. Odd ratios come from the cells'
  * fast dividers (a /5 is high 2 source cycles of 5, a /3 high 1 of 3), and
  * both cells invert their output. So `PhyTestClk` at /15 is high 9 of 15, and
  * `SbClk` is high 10 of 15 at /15. Even ratios end in a /2 and are 50%. The TX
  * sideband divider allows only its two 800 MHz settings, PLL8 / 10 and PLL12 /
  * 15 (`sb_div_core` stops the run on any other), so its /5 is not checked.
  * Periods are whole PLL periods, measured once each loop settles.
  */
class DividerDutyTestDriver extends SVTestDriver {
  setStimulus(
    "DividerDutyTestDriver",
    """
begin : divider_duty
  real hi, lo, t8, t12;
  integer fails;
  fails = 0;

  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);

  // Off PLL8: the PHY test clock's /15, and the sideband's /10.
  use_internal_clk(0, 6);
  `EXPECT_UCIE(regDrv, `CLK_CFG_BUSY, 64'h0);
  wait_pll_settle();
  pll_period(0, t8);
  phytest_duty(hi, lo);
  check_duty("PHY test clock, PLL8 / 15", hi, lo, 15.0 * t8, 0.6, fails);
  `WRITE_UCIE(regDrv, `SB_CLK_SRC_SEL, 64'h0);
  `WRITE_UCIE(regDrv, `SB_CLK_DIV, 64'h2);
  `WRITE_UCIE(regDrv, `SB_CLK_BYPASS_EN, 64'h0);
  apply_clk_cfg();
  `EXPECT_UCIE(regDrv, `CLK_CFG_BUSY, 64'h0);
  sb_duty(hi, lo);
  check_duty("TX sideband clock, PLL8 / 10", hi, lo, 10.0 * t8, 0.5, fails);

  // Off PLL12: the sideband's /15, and the PHY test clock's /8, /6, /12 and
  // /15.
  `WRITE_UCIE(regDrv, `PLL12_EN, 64'h1);
  `WRITE_UCIE(regDrv, `SB_CLK_SRC_SEL, 64'h1);
  `WRITE_UCIE(regDrv, `SB_CLK_DIV, 64'h3);
  apply_clk_cfg();
  wait_pll_settle();
  pll_period(1, t12);
  sb_duty(hi, lo);
  check_duty("TX sideband clock, PLL12 / 15", hi, lo, 15.0 * t12, 2.0 / 3.0, fails);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_SRC_SEL, 64'h1);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_DIV, 64'h4);
  apply_clk_cfg();
  `EXPECT_UCIE(regDrv, `CLK_CFG_BUSY, 64'h0);
  phytest_duty(hi, lo);
  check_duty("PHY test clock, PLL12 / 8", hi, lo, 8.0 * t12, 0.5, fails);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_DIV, 64'h3);
  apply_clk_cfg();
  phytest_duty(hi, lo);
  check_duty("PHY test clock, PLL12 / 6", hi, lo, 6.0 * t12, 0.5, fails);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_DIV, 64'h5);
  apply_clk_cfg();
  phytest_duty(hi, lo);
  check_duty("PHY test clock, PLL12 / 12", hi, lo, 12.0 * t12, 0.5, fails);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_DIV, 64'h6);
  apply_clk_cfg();
  phytest_duty(hi, lo);
  check_duty("PHY test clock, PLL12 / 15", hi, lo, 15.0 * t12, 0.6, fails);

  if (fails != 0) $fatal(1, "%0d divider duty checks failed", fails);
end
          """.trim,
    moduleItems = TestDriverItems.clocking
  )
}

/** Each RX lane's sampling-delay trim, `rxctl_<lane>_dctrl`, from its own
  * register to its own lane.
  *
  * This checks the wiring: each lane's thermometer code reaches only that
  * lane's tile pins, reads back, and resets to zero. Each lane gets a different
  * tap count, so a code on the wrong lane shows. The P clock lane is an RX tile
  * like the rest, delay line included; the N clock bump has none, and its trim
  * reads 0.
  */
class RxDelayTestDriver extends SVTestDriver {
  setStimulus(
    "RxDelayTestDriver",
    """
begin : rx_delay
  reg [63:0] v;
  integer fails;
  fails = 0;

  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  for (int l = 0; l < `RX_LANES; l++)
    if (has_delay_line(l) && rx_dctrl(l) !== 32'h0) begin
      $display("FAIL: lane %0d's trim is %h out of reset", l, rx_dctrl(l));
      fails = fails + 1;
    end

  for (int l = 0; l < `RX_LANES; l++) set_rx_delay(l, lane_taps(l));
  #10000;
  for (int l = 0; l < `RX_LANES; l++) begin
    `READ_UCIE(regDrv, `RXCTL + l * `RXCTL_WIDTH + `RXCTL_DCTRL_OFS, v);
    if (v !== (has_delay_line(l) ? (64'h1 << lane_taps(l)) - 64'h1 : 64'h0)) begin
      $display("FAIL: lane %0d's trim reads back %h", l, v);
      fails = fails + 1;
    end
    if (has_delay_line(l) && rx_dctrl(l) !== (64'h1 << lane_taps(l)) - 64'h1) begin
      $display("FAIL: lane %0d's pins are %h, not %0d taps", l, rx_dctrl(l), lane_taps(l));
      fails = fails + 1;
    end
  end

  // Both ends of the line on one lane.
  set_rx_delay(3, 32);
  #10000;
  if (rx_dctrl(3) !== 32'hffffffff) begin
    $display("FAIL: all 32 taps gave %h", rx_dctrl(3));
    fails = fails + 1;
  end
  set_rx_delay(3, 0);
  #10000;
  if (rx_dctrl(3) !== 32'h0) begin
    $display("FAIL: no taps gave %h", rx_dctrl(3));
    fails = fails + 1;
  end

  if (fails != 0) $fatal(1, "%0d RX delay checks failed", fails);
end
          """.trim,
    moduleItems = RxDelayTestDriver.items
  )
}

object RxDelayTestDriver {
  private val numLanes = UcieTLParams().numLanes

  /** Every `rxctl` entry with a delay line, and the lane wrapper whose tile it
    * drives: every RX tile of the PHY, the P clock lane included, then
    * PhyTest's loopback receiver.
    */
  val lanes: Seq[(Int, String)] =
    (0 until numLanes).map(i => i -> s"SimTop.harness.ucieTL.phy.rxdata$i") ++
      Seq(
        edu.berkeley.cs.uciedigital.phy.Phy.validLane(numLanes) ->
          "SimTop.harness.ucieTL.phy.rxvalid",
        edu.berkeley.cs.uciedigital.phy.Phy.trackLane(numLanes) ->
          "SimTop.harness.ucieTL.phy.rxtrack",
        edu.berkeley.cs.uciedigital.phy.Phy.clkPLane(numLanes) ->
          "SimTop.harness.ucieTL.phy.rxClkP",
        (numLanes + 4) -> "SimTop.harness.ucieTL.test.rxloopback"
      )

  def items: String = {
    val cases = lanes
      .map { case (i, path) =>
        s"    $i: rx_dctrl = $path.verilogBlackBox.Dctrl;"
      }
      .mkString("\n")
    val withLine = lanes.map(_._1).mkString(", ")
    s"""
`define RX_LANES ${numLanes + 5}

// The thermometer code on one lane's tile `Dctrl` pins.
function automatic [31:0] rx_dctrl(input integer lane);
  case (lane)
$cases
    default: rx_dctrl = 32'hx;
  endcase
endfunction

function automatic bit has_delay_line(input integer lane);
  case (lane)
    $withLine: has_delay_line = 1;
    default: has_delay_line = 0;
  endcase
endfunction

// A different trim for every lane.
function automatic integer lane_taps(input integer lane);
  lane_taps = lane % 31 + 1;
endfunction
"""
  }
}

/** The duty-cycle correctors through the register block and the real lanes.
  *
  * `DccSpec` checks the controller model against `dcc.v`; this checks the
  * wiring. Every lane's settings reset to bypass at code 0 with the target at
  * mid-scale. Each lane's `txDcc_N`/`rxDcc_N` reaches the controller beside the
  * tile it names, whose enables then spell the code. Each controller's status
  * reads back from it. A calibration in mode 1 ends. The TX and RX `vin_gated`
  * flags follow `clkEn` and `rxClkEn`. In mode 4 the RDAC code, swap and sense
  * enable reach the tile, one write to `txDccCmpPulse`/`rxDccCmpPulse` pulses
  * the comparator clock of the lanes it selects and no other, and each status
  * reads the decision with `cmpBusy` low; so does a pulse of the `ovrCmpClk`
  * bit. Every tile's model has a 50% input, so a calibrated code is near 0, and
  * at code 0 a decision says which side of RDAC code 63 the RDAC is on.
  *
  * It uses the lanes at the ends of each register array: the PHY's last TX
  * lane, PhyTest's loopback and debug TX lanes, the PHY's last RX data lane,
  * its P clock lane and the loopback receiver. Every other lane must stay in
  * bypass at code 0.
  */
class DccRegsTestDriver extends SVTestDriver {
  import DccRegsTestDriver._
  setStimulus(
    "DccRegsTestDriver",
    s"""
begin : dcc
  reg [63:0] v;
  reg busy;
  integer fails;
  longint t0;
  integer pulses0 [${lanes.size}];
  fails = 0;

  setup_ucie();
  #20000;

  // 0. Every lane's settings out of reset.
$checkReset

  // 1. Mode 0: each code reaches its own tile and reads back.
$writeBypass
  #20000;
$checkBypass

  // 2. Mode 1, from the same codes: each calibration ends.
$writeHold
  #20000;
  t0 = $$time;
  do begin
    #5000;
    busy = 0;
$pollCalibrating
  end while (busy && $$time - t0 < 20_000_000);
  if (busy) begin
    $$display("FAIL: lanes still calibrating after %0d ps", $$time - t0);
    fails = fails + 1;
  end
$checkHold

  // 3. The flags follow the clock enables.
  check_flags(0, 0, fails);
  set_clk_en(0);
  #20000;
  check_flags(1, 0, fails);
  set_clk_en(1);
  #20000;
  check_flags(0, 0, fails);
  set_rx_clk_en(0);
  #20000;
  check_flags(0, 1, fails);
  set_rx_clk_en(1);
  #20000;
  check_flags(0, 0, fails);

  // 4. Mode 4: decisions from the pulse registers, either side of the
  // target, straight and swapped.
${decide(40, false)}
${decide(90, false)}
${decide(40, true)}
${decide(90, true)}

  // 5. A pulse reaches only the lanes it selects.
$pulseOne

  // 6. A decision from the `ovrCmpClk` bit.
$decideLevel

  if (fails != 0) $$fatal(1, "%0d DCC checks failed", fails);
end
          """.trim,
    moduleItems = DccRegsTestDriver.items
  )
}

object DccRegsTestDriver {
  import edu.berkeley.cs.uciedigital.phy.Phy
  import edu.berkeley.cs.uciedigital.phy.macros.{Dcc, DccCtlIO, DccMode}
  import chisel3._
  import chisel3.experimental.BundleLiterals._

  private val numLanes = UcieTLParams().numLanes
  private val phy = "SimTop.harness.ucieTL.phy"
  private val test = "SimTop.harness.ucieTL.test"

  /** A lane under test: TX or RX, its index in `txDcc`/`rxDcc`, its tile's
    * path, and the code it is given.
    */
  case class Lane(tx: Boolean, index: Int, tile: String, code: Int) {
    def name: String = s"${if (tx) "tx" else "rx"} $index"
    def ctl: String = if (tx) "`TX_DCC" else "`RX_DCC"
    def addr(reg: String): String =
      s"$ctl$reg + $index * $ctl${reg}_WIDTH"
    def write(
        mode: Int,
        codeIn: Int = code,
        rdac: Int = Dcc.RdacMid,
        sense: Boolean = false,
        swap: Boolean = false,
        cmpClk: Boolean = false
    ): String = {
      val word = (new DccCtlIO)
        .Lit(
          _.ovrCmpClk -> cmpClk.B,
          _.ovrCmpSwap -> swap.B,
          _.ovrSenseEn -> sense.B,
          _.rdacCodeIn -> rdac.U,
          _.mode -> mode.U,
          _.band -> 2.U,
          _.codeIn -> codeIn.S(8.W)
        )
        .litValue
      s"  `WRITE_UCIE(regDrv, ${addr("")}, 64'h${word.toString(16)});"
    }
    def readCtl: String = s"  `READ_UCIE(regDrv, ${addr("")}, v);"
    def readStatus: String = s"  `READ_UCIE(regDrv, ${addr("_STATUS")}, v);"
    def pins: String = s"$tile.verilogBlackBox"
  }

  val lanes: Seq[Lane] = Seq(
    Lane(
      true,
      numLanes + 3,
      s"$phy.${Phy.laneName("tx", numLanes + 3, numLanes)}",
      7
    ),
    Lane(true, numLanes + 4, s"$test.txloopback", -5),
    Lane(true, numLanes + 5, s"$test.txdebug", 12),
    Lane(
      false,
      numLanes + 1,
      s"$phy.${Phy.laneName("rx", numLanes + 1, numLanes)}",
      -9
    ),
    Lane(false, Phy.clkPLane(numLanes), s"$phy.rxClkP", 4),
    Lane(false, numLanes + 4, s"$test.rxloopback", 10)
  )

  // Lanes left alone, which must stay at code 0.
  val untouched: Seq[(String, String)] = Seq(
    ("tx 0", s"$phy.${Phy.laneName("tx", 0, numLanes)}"),
    ("rx 0", s"$phy.${Phy.laneName("rx", 0, numLanes)}")
  )

  def checkReset: String = {
    val want = s"64'h${DccCtlIO.bypass.litValue.toString(16)}"
    lanes
      .map(l => s"""${l.readCtl}
  if (v !== $want) begin
    $$display("FAIL: ${l.name} settings %h out of reset, expected %h", v, $want);
    fails = fails + 1;
  end""")
      .mkString("\n")
  }

  // The pulse register writes that select `ls`.
  def writePulse(ls: Seq[Lane]): String =
    Seq(true -> "`TX_DCC_CMP_PULSE", false -> "`RX_DCC_CMP_PULSE")
      .map { case (tx, reg) =>
        val mask = ls.filter(_.tx == tx).map(l => BigInt(1) << l.index).sum
        s"  `WRITE_UCIE(regDrv, $reg, 64'h${mask.toString(16)});"
      }
      .mkString("\n")
  def snapshotPulses: String =
    s"  for (int k = 0; k < ${lanes.size}; k++) pulses0[k] = cmp_pulses[k];"
  // Each lane's comparator clock rose once since the snapshot if in `ls`,
  // else not at all.
  def checkPulses(ls: Seq[Lane]): String = lanes.zipWithIndex
    .map { case (l, k) =>
      val n = if (ls.contains(l)) 1 else 0
      s"""  if (cmp_pulses[$k] != pulses0[$k] + $n) begin
    $$display("FAIL: ${l.name} cmp_clk rose %0d times, expected $n", cmp_pulses[$k] - pulses0[$k]);
    fails = fails + 1;
  end"""
    }
    .mkString("\n")
  def checkDecisions(want: Boolean): String = lanes
    .map(l => s"""${l.readStatus}
  check_decision("${l.name}", v, ${if (want) 1 else 0}, fails);""")
    .mkString("\n")
  def writeOverride(rdac: Int, swap: Boolean, cmpClk: Boolean = false) =
    lanes
      .map(
        _.write(
          DccMode.Override,
          codeIn = 0,
          rdac = rdac,
          sense = true,
          swap = swap,
          cmpClk = cmpClk
        )
      )
      .mkString("\n")

  // At code 0 the filter is at half the supply: with the inputs straight, the
  // decision is high for an RDAC code above 63, whose reference is lower.
  def decide(rdac: Int, swap: Boolean): String = {
    val s = if (swap) 1 else 0
    s"""${writeOverride(rdac, swap)}
  #20000;
${lanes
        .map(l =>
          s"""  check_sensing("${l.name}", ${l.pins}.sense_en, ${l.pins}.rdac_code, ${l.pins}.cmp_swap, $rdac, $s, fails);"""
        )
        .mkString("\n")}
$snapshotPulses
${writePulse(lanes)}
${checkDecisions((rdac > Dcc.RdacMid) != swap)}
${checkPulses(lanes)}"""
  }

  def pulseOne: String = {
    val one = lanes.filter(l => l.tx && l.index == numLanes + 4)
    s"""$snapshotPulses
${writePulse(one)}
  #20000;
${checkPulses(one)}"""
  }

  // The RDAC and the swap settle before the comparator's clock rises.
  def decideLevel: String = s"""${writeOverride(90, false)}
  #20000;
${writeOverride(90, false, cmpClk = true)}
  #20000;
${lanes
      .map(l => s"""  if (${l.pins}.cmp_clk !== 1'b1) begin
    $$display("FAIL: ${l.name} cmp_clk low with ovrCmpClk set");
    fails = fails + 1;
  end""")
      .mkString("\n")}
${writeOverride(90, false)}
${checkDecisions(true)}"""

  def writeBypass: String =
    lanes.map(_.write(DccMode.Bypass)).mkString("\n")
  def writeHold: String = lanes.map(_.write(DccMode.Hold)).mkString("\n")

  def checkBypass: String = (lanes.map { l =>
    s"""  check_tile("${l.name}", ${l.tile}.verilogBlackBox.en_n, ${l.tile}.verilogBlackBox.en_p_b, ${l.code}, fails);
${l.readStatus}
  check_status("${l.name}", v, 1, ${l.code}, fails);"""
  } ++ untouched.map { case (name, tile) =>
    s"""  check_tile("$name", $tile.verilogBlackBox.en_n, $tile.verilogBlackBox.en_p_b, 0, fails);"""
  }).mkString("\n")

  def pollCalibrating: String = lanes
    .map(l => s"""  ${l.readStatus.trim}
    busy = busy | v[`DCC_STATUS_CALIBRATING_LSB];""")
    .map("  " + _)
    .mkString("\n")

  def checkHold: String = lanes
    .map(l => s"""${l.readStatus}
  check_status("${l.name}", v, 0, 0, fails);""")
    .mkString("\n")

  def items: String = {
    val txFlags = lanes
      .filter(l => l.tx || l.tile.endsWith("rxloopback"))
      .map(l => s"${l.tile}.dccCal.vin_gated")
    val rxFlags = lanes
      .filter(l => !l.tx && !l.tile.endsWith("rxloopback"))
      .map(l => s"${l.tile}.dccCal.vin_gated")
    def flagChecks(flags: Seq[String], want: String, what: String) =
      flags
        .map(f => s"""  if ($f !== $want) begin
    $$display("FAIL: $f is %b, expected %b ($what)", $f, $want);
    fails = fails + 1;
  end""")
        .mkString("\n")
    s"""
// Rising edges of each lane's comparator clock, in `lanes` order.
integer cmp_pulses [${lanes.size}];
initial for (int k = 0; k < ${lanes.size}; k++) cmp_pulses[k] = 0;
${lanes.zipWithIndex
        .map { case (l, k) =>
          s"always @(posedge ${l.tile}.dccCal.cmp_clk) cmp_pulses[$k] = cmp_pulses[$k] + 1;"
        }
        .mkString("\n")}

// Mode 4: a tile's sensing pins.
task automatic check_sensing(input string name, input sense_en, input [6:0] rdac_code, input cmp_swap,
                             input integer rdac, input bit swap, inout integer fails);
  if (sense_en !== 1'b1 || rdac_code !== 7'(rdac) || cmp_swap !== swap) begin
    $$display("FAIL: %s sense_en %b rdac_code %0d cmp_swap %b, expected 1 %0d %b", name, sense_en,
              rdac_code, cmp_swap, rdac, swap);
    fails = fails + 1;
  end
endtask

// Mode 4: a status word holds the expected decision, with no pulse in flight.
task automatic check_decision(input string name, input [63:0] v, input bit want, inout integer fails);
  $$display("DCC %s: cmpDec %0d, cmpBusy %0d", name, v[`DCC_STATUS_CMP_DEC_LSB], v[`DCC_STATUS_CMP_BUSY_LSB]);
  if (v[`DCC_STATUS_CMP_BUSY_LSB] || v[`DCC_STATUS_CMP_DEC_LSB] !== want) begin
    $$display("FAIL: %s decision %b busy %b, expected %b", name, v[`DCC_STATUS_CMP_DEC_LSB],
              v[`DCC_STATUS_CMP_BUSY_LSB], want);
    fails = fails + 1;
  end
endtask

// The enables a tile takes for `code`: +k turns off pull-down switches 0 to
// k-1, -k pull-up switches 0 to k-1.
task automatic check_tile(input string name, input [82:0] en_n, input [78:0] en_p_b, input integer code, inout integer fails);
  reg [82:0] want_n;
  reg [78:0] want_p;
  for (int k = 0; k < 83; k++) want_n[k] = !(code > k);
  for (int k = 0; k < 79; k++) want_p[k] = -code > k;
  if (en_n !== want_n || en_p_b !== want_p) begin
    $$display("FAIL: %s enables %h %h, expected code %0d", name, en_n, en_p_b, code);
    fails = fails + 1;
  end
endtask

// A status word, in bypass (`code` exact) or after a calibration (near 0).
task automatic check_status(input string name, input [63:0] v, input bit bypass, input integer code, inout integer fails);
  automatic integer got = $$signed(v[`DCC_STATUS_CODE_LSB +: 8]);
  $$display("DCC %s: code %0d, calibrating %0d, tracking %0d", name, got,
            v[`DCC_STATUS_CALIBRATING_LSB], v[`DCC_STATUS_TRACKING_LSB]);
  if (v[`DCC_STATUS_CALIBRATING_LSB] || v[`DCC_STATUS_TRACKING_LSB]) begin
    $$display("FAIL: %s still running", name);
    fails = fails + 1;
  end
  if (bypass ? got != code : (got > 3 || got < -3)) begin
    $$display("FAIL: %s code %0d, expected %s%0d", name, got, bypass ? "" : "near ", code);
    fails = fails + 1;
  end
endtask

// Every controller's `vin_gated`: the TX clock's lanes, the loopback
// receiver among them, and the RX clock's.
task automatic check_flags(input bit tx, input bit rx, inout integer fails);
${flagChecks(txFlags, "tx", "TX")}
${flagChecks(rxFlags, "rx", "RX")}
endtask
"""
  }
}

/** Paths and checks shared by the ZQ calibration drivers. */
object ZqCalTestDriver {
  import edu.berkeley.cs.uciedigital.phy.Phy

  private val numLanes = UcieTLParams().numLanes
  private val phy = "SimTop.harness.ucieTL.phy"
  private val test = "SimTop.harness.ucieTL.test"

  /** Every TX tile, by name and path: the PHY's lanes in `txctl` order, then
    * PhyTest's loopback lane (the last `txctl` slot) and its TX data debug lane
    * (`debugTxctlTile`).
    */
  val txTiles: Seq[(String, String)] =
    (0 until Phy.numTxLanes(numLanes)).map { l =>
      val name = Phy.laneName("tx", l, numLanes)
      name -> s"$phy.$name.verilogBlackBox"
    } ++ Seq(
      "txloopback" -> s"$test.txloopback.verilogBlackBox",
      "txdebug" -> s"$test.txdebug.verilogBlackBox"
    )

  /** Every RX termination, in `rxctl` order: the data, valid and track lanes,
    * the P clock lane's `RX_CKP`, the N clock bump's `RX_CKN`, and PhyTest's
    * loopback lane. Only the last is not under the UCIe controller.
    */
  val rxTerms: Seq[(String, String)] =
    (0 until Phy.numRxDataLanes(numLanes)).map { l =>
      val name = Phy.laneName("rx", l, numLanes)
      name -> s"$phy.$name.verilogBlackBox.RES_ON"
    } ++ Seq(
      "rxClkP" -> s"$phy.rxClkP.verilogBlackBox.RES_ON",
      "rxClkN" -> s"$phy.rxClkN.RES_ON",
      "rxloopback" -> s"$test.rxloopback.verilogBlackBox.RES_ON"
    )

  /** Each TX tile's `Dctrl` before `zq_apply`, which must keep it. */
  def txDelay(i: Int): Int = 0x101 * (i + 1)

  val items: String = {
    // The debug lane's driver is left off, and `zq_apply` must keep it off.
    val txChecks = txTiles.zipWithIndex
      .map { case ((name, bb), i) =>
        val (enp, enn) =
          if (i == txTiles.length - 1) ("64'd0", "64'd0") else ("enp", "enn")
        s"""  check_tx("$name", $bb.ENP, $bb.ENN, $bb.Dctrl, $bb.ENP_EQ, $bb.ENN_EQ, $enp, $enn, ${txDelay(
            i
          )}, fails);"""
      }
      .mkString("\n")
    val rxChecks = rxTerms
      .map { case (name, pin) =>
        s"""  check_res_on("$name", $pin, res_on, fails);"""
      }
      .mkString("\n")
    val txSetup = (0 until txTiles.length - 1)
      .map { i =>
        val addr =
          if (i < txTiles.length - 2)
            s"`TXCTL + $i * `TXCTL_WIDTH + `TXCTL_TILE_OFS"
          else "`TXCTL + " + i + " * `TXCTL_WIDTH + `TXCTL_TILE_OFS"
        s"  `WRITE_UCIE(regDrv, $addr, `ENABLE_TX_CTL | (64'd${txDelay(i)} << `TX_CTL_DELAY_LSB));"
      }
      .mkString("\n")
    s"""
`define ZQM SimTop.harness.ucieTL.phy.zqCal.verilogBlackBox

// The rate table as it stood before `zq_apply`
reg [63:0] rate_before[8];

// Every TX tile word a `Dctrl` of its own, which `zq_apply` must leave as it
// is, the debug lane's driver off, which it must leave off, and each rate
// table entry a clocking of its own
task automatic zq_setup_lanes();
$txSetup
  `WRITE_UCIE(regDrv, `DEBUG_TXCTL_TILE, (`ENABLE_TX_CTL & ~(`TX_CTL_ENP_MASK | `TX_CTL_ENN_MASK)) | (64'd${txDelay(
        txTiles.length - 1
      )} << `TX_CTL_DELAY_LSB));
  for (int r = 0; r < 8; r++) begin
    set_rate_cfg_with_phase(r, 3, r % 3, r % 4, r % 8, 10 + r, r % 2);
    `READ_UCIE(regDrv, `RATE_CFG + r * `RATE_CFG_WIDTH, rate_before[r]);
  end
endtask

${ZqMacroReference.legsSv}
${ZqMacroReference.ohmsSv}

// The resistances the codes give, from the macro as `ZqMacroReference`
// writes it out (not the model's own constants), and the windows they must
// land in: R_term 45 to 55 ohm, R_pu and R_pd at 0 V 27 to 33 ohm. The codes
// are one bit per segment, the low segments first.
task automatic check_zq_codes(input string what, input [63:0] res_on, input [63:0] enp, input [63:0] enn, inout integer fails);
  integer legs, nu, nd;
  real r_term, r_pu, r_pd;
  legs = zq_legs(res_on[5:0]);
  nu = $$countones(enp);
  nd = $$countones(enn);
  r_term = zq_term_ohm(res_on[5:0], 1.0);
  r_pu = zq_pu_ohm(nu, 1.0);
  r_pd = zq_pd_ohm(nd, 1.0);
  $$display("ZQ %s: RES_ON %0d (%0d legs, %0.1f ohm), ENP %0d segments (%0.1f ohm), ENN %0d segments (%0.1f ohm at 0 V)",
            what, res_on, legs, r_term, nu, r_pu, nd, r_pd);
  if (res_on > 63 || enp != (64'd1 << nu) - 1 || enn != (64'd1 << nd) - 1) begin
    $$display("FAIL: %s codes are not a termination code and two thermometer codes", what);
    fails = fails + 1;
  end
  if (r_term < 45.0 || r_term > 55.0) begin
    $$display("FAIL: %s termination %0.1f ohm, outside 45 to 55", what, r_term);
    fails = fails + 1;
  end
  if (r_pu < 27.0 || r_pu > 33.0 || r_pd < 27.0 || r_pd > 33.0) begin
    $$display("FAIL: %s driver %0.1f ohm up, %0.1f ohm down, outside 27 to 33", what, r_pu, r_pd);
    fails = fails + 1;
  end
endtask

// The macro at rest, as the controller leaves it when idle or done: every
// replica off, no strobe, no swap. And no decision taken before its node
// settled.
task automatic check_zq_rest(input string what, inout integer fails);
  if (`ZQM.RES_ON_PAD !== 6'd0 || `ZQM.RES_ON_INT !== 6'd0 ||
      `ZQM.ENP !== 9'd0 || `ZQM.ENN !== 9'd0 || `ZQM.CLK !== 1'b0 ||
      `ZQM.SWAP !== 1'b0) begin
    $$display("FAIL: macro not at rest %s: RES_ON_PAD %h RES_ON_INT %h ENP %h ENN %h CLK %b SWAP %b",
              what, `ZQM.RES_ON_PAD, `ZQM.RES_ON_INT, `ZQM.ENP, `ZQM.ENN, `ZQM.CLK, `ZQM.SWAP);
    fails = fails + 1;
  end
  if (`ZQM.settle_errors != 0) begin
    $$display("FAIL: the macro decided %0d times before its node settled", `ZQM.settle_errors);
    fails = fails + 1;
  end
endtask

task automatic check_tx(input string name, input [8:0] enp_pin, input [8:0] enn_pin, input [31:0] dctrl, input [3:0] enp_eq, input [3:0] enn_eq, input [63:0] enp, input [63:0] enn, input integer delay, inout integer fails);
  if (enp_pin !== enp[8:0] || enn_pin !== enn[8:0] || dctrl !== delay ||
      enp_eq !== 4'hf || enn_eq !== 4'h0) begin
    $$display("FAIL: %s ENP %b ENN %b Dctrl %h EQ %h/%h, expected ENP %b ENN %b Dctrl %h EQ f/0",
              name, enp_pin, enn_pin, dctrl, enp_eq, enn_eq, enp[8:0], enn[8:0], delay);
    fails = fails + 1;
  end
endtask

task automatic check_res_on(input string name, input [5:0] pin, input [63:0] res_on, inout integer fails);
  if (pin !== res_on[5:0]) begin
    $$display("FAIL: %s RES_ON %0d, expected %0d", name, pin, res_on);
    fails = fails + 1;
  end
endtask

// Every lane runs on the codes, and every rate table entry holds the
// termination code with its clocking as it was
task automatic check_zq_lanes(input [63:0] res_on, input [63:0] enp, input [63:0] enn, inout integer fails);
  reg [63:0] v;
$txChecks
$rxChecks
  for (int r = 0; r < 8; r++) begin
    `READ_UCIE(regDrv, `RATE_CFG + r * `RATE_CFG_WIDTH, v);
    if (v !== (rate_before[r] | (res_on << `RATE_CFG_RX_TERM_CODE_LSB))) begin
      $$display("FAIL: rate %0d entry %h, expected %h with code %0d", r, v, rate_before[r], res_on);
      fails = fails + 1;
    end
  end
endtask
"""
  }
}

/** ZQ calibration of every lane through the registers, as software runs it: the
  * controller's search, or with `manual` the same search in software through
  * the manual registers, then the controller once more. The codes must give
  * resistances in their windows by the macro as [[ZqMacroReference]] writes it
  * out, and then reach every lane and rate table entry with `zq_apply`, which
  * must also hand the UCIe controller the table's codes
  * (`rxTermFromRateTable`). A clocking write to the table afterwards must keep
  * them. The macro's other operating points are [[ZqCalCornerSpec]]'s.
  */
class ZqCalTestDriver(manual: Boolean = false) extends SVTestDriver {
  override def desiredName =
    if (manual) "ZqCalManualTestDriver" else "ZqCalTestDriver"

  // The manual search makes ~100 register reads per decision
  override def timeoutCycles: Int = 150000

  private val manualRun = s"""
  // The same search in software, which must find the controller's codes
  t0 = $$realtime;
  zq_calibrate_manual(m_sat, m_res_on, m_enp, m_enn);
  $$display("Manual search: %0.1f us, sat %b", ($$realtime - t0) / 1e6, m_sat[2:0]);
  check_zq_codes("manual", m_res_on, m_enp, m_enn, fails);
  if (m_sat != sat || m_res_on != res_on || m_enp != enp || m_enn != enn) begin
    $$display("FAIL: manual search found %0d/%h/%h sat %b, the controller %0d/%h/%h sat %b",
              m_res_on, m_enp, m_enn, m_sat, res_on, enp, enn, sat);
    fails = fails + 1;
  end
  `EXPECT_UCIE(regDrv, `ZQ_MANUAL_EN, 64'h0);
  check_zq_rest("after the manual search", fails);

  // Out of manual mode the controller runs again, a whole calibration
  t0 = $$realtime;
  zq_calibrate(done, sat, res_on, enp, enn);
  t = $$realtime - t0;
  $$display("Controller again: %0.1f us, done %0d, sat %b", t / 1e6, done, sat[2:0]);
  if (done != 1 || t < 5e6 || m_res_on != res_on || m_enp != enp || m_enn != enn) begin
    $$display("FAIL: the controller did not calibrate again after manual mode");
    fails = fails + 1;
  end
  res_on = m_res_on;
  enp = m_enp;
  enn = m_enn;
"""

  setStimulus(
    desiredName,
    s"""
begin : zq
  reg [63:0] done, sat, res_on, enp, enn, v;
  reg [63:0] m_sat, m_res_on, m_enp, m_enn;
  integer fails;
  realtime t0, t;
  fails = 0;

  // The lanes' registers answer once the UCIe reset is released; the clock
  // block, which runs the calibration, always does
  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  #20000;
  zq_setup_lanes();
  check_zq_rest("out of reset", fails);

  t0 = $$realtime;
  zq_calibrate(done, sat, res_on, enp, enn);
  t = $$realtime - t0;
  $$display("Controller: %0.1f us, done %0d, sat %b", t / 1e6, done, sat[2:0]);
  if (done != 1 || t > 30e6) begin
    $$display("FAIL: the calibration did not finish within 30 us");
    fails = fails + 1;
  end
  if (sat != 0) begin
    $$display("FAIL: a step saturated (sat %b) with the resistor fitted", sat[2:0]);
    fails = fails + 1;
  end
  if (zq_bad_steps(sat, res_on, enp, enn) != 0) begin
    $$display("FAIL: software rejects the codes (steps %b) with the resistor fitted",
              zq_bad_steps(sat, res_on, enp, enn));
    fails = fails + 1;
  end
  check_zq_codes("controller", res_on, enp, enn, fails);
  check_zq_rest("after done", fails);
${if (manual) manualRun else ""}
  `EXPECT_UCIE(regDrv, `RX_TERM_FROM_RATE_TABLE, 64'h0);
  zq_apply(res_on, enp, enn);
  #20000;
  check_zq_lanes(res_on, enp, enn, fails);
  check_zq_rest("at the end", fails);
  // The UCIe controller now terminates with the codes just written
  `READ_UCIE(regDrv, `RX_TERM_FROM_RATE_TABLE, v);
  if (v != 1) begin
    $$display("FAIL: zq_apply left rxTermFromRateTable at %0d", v);
    fails = fails + 1;
  end
  // Clocking writes to the table afterwards keep each entry's code
  set_rate_cfg(1, 3, 2, 0);
  set_rate_cfg_with_phase(2, 3, 1, 0, 5, 20, 1);
  for (int r = 1; r <= 2; r++) begin
    `READ_UCIE(regDrv, `RATE_CFG + r * `RATE_CFG_WIDTH, v);
    if (((v & `RATE_CFG_RX_TERM_CODE_MASK) >> `RATE_CFG_RX_TERM_CODE_LSB) != res_on) begin
      $$display("FAIL: rate %0d entry %h after a clocking write, expected code %0d", r, v, res_on);
      fails = fails + 1;
    end
  end
  if (fails == 0) $$display("ZQ: zq_apply selected the table's codes, and the clocking writes kept them");

  if (fails != 0) $$fatal(1, "%0d ZQ calibration checks failed", fails);
end
          """.trim,
    moduleItems = ZqCalTestDriver.items
  )
}

/** No resistor on the ZQ bump, and software must reject every step's result
  * (`zq_bad_steps`), from the controller and from the search in software.
  *
  * With `float` the bare pad, and the pull-up's node with nothing on it, sit at
  * that fraction of VDDQ (the model's `+ZQ_FLOAT`, which the run takes from
  * `ZqCalOpenTestDriver.plusargs`). Without it the model holds them at VSS and
  * VDDQ, and every step saturates. Floating high, every search ends one code
  * above 0 with no step saturated, so only the codes show the resistor is
  * missing.
  */
class ZqCalOpenTestDriver(float: Option[String] = None) extends SVTestDriver {
  override def zqResistorFitted: Boolean = false
  override def desiredName = float match {
    case None    => "ZqCalOpenTestDriver"
    case Some(v) => s"ZqCalOpenFloat${v.replace(".", "p")}TestDriver"
  }

  private val satChecks = if (float.isEmpty) s"""
  if (done != 1 || sat != 3'b111) begin
    $$display("FAIL: with no resistor every step should saturate");
    fails = fails + 1;
  end""" else s"""
  if (done != 1) begin
    $$display("FAIL: the calibration never finished");
    fails = fails + 1;
  end"""

  setStimulus(
    desiredName,
    s"""
begin : zq_open
  reg [63:0] done, sat, res_on, enp, enn, bad;
  integer fails;
  fails = 0;

  zq_calibrate(done, sat, res_on, enp, enn);
  bad = zq_bad_steps(sat, res_on, enp, enn);
  $$display("Open: done %0d, sat %b, codes %0d/%h/%h, rejected steps %b", done, sat[2:0],
            res_on, enp[8:0], enn[8:0], bad[2:0]);$satChecks
  if (bad != 3'b111) begin
    $$display("FAIL: with no resistor software should reject every step");
    fails = fails + 1;
  end
  zq_calibrate_manual(sat, res_on, enp, enn);
  bad = zq_bad_steps(sat, res_on, enp, enn);
  $$display("Open, manual: sat %b, codes %0d/%h/%h, rejected steps %b", sat[2:0], res_on,
            enp[8:0], enn[8:0], bad[2:0]);${
        if (float.isEmpty) s"""
  if (sat != 3'b111) begin
    $$display("FAIL: with no resistor every step of the manual search should saturate");
    fails = fails + 1;
  end"""
        else ""
      }
  if (bad != 3'b111) begin
    $$display("FAIL: with no resistor software should reject every step of the manual search");
    fails = fails + 1;
  end
  check_zq_rest("at the end", fails);

  if (fails != 0) $$fatal(1, "%0d open ZQ checks failed", fails);
end
          """.trim,
    moduleItems = ZqCalTestDriver.items
  )
}

object ZqCalOpenTestDriver {

  /** What the model needs on the run's command line for `float`. */
  def plusargs(float: Option[String]): Seq[String] =
    float.map(v => s"+ZQ_FLOAT=$v").toSeq
}

/** The UCIe controller's RX termination with `rxTermFromRateTable`: a lane it
  * terminates takes the rate table's code for the rate training settled on, not
  * every leg, and an unterminated lane none.
  *
  * The controller stays in its reset and nothing trains. The termination only
  * needs the controller selected and its Rx Termination Status, which follows
  * its registers (`rx_term_at_rate`, all rates out of reset) at its reset rate,
  * so a training run would only lengthen the simulation and test nothing more
  * here. The rate the clock register block sees is forced instead, as
  * `RateAutoApplyTestDriver` moves it.
  */
class RxTermRateTableTestDriver extends SVTestDriver {
  import ZqCalTestDriver.rxTerms

  private def check(want: String, what: String): String =
    rxTerms
      .map { case (name, pin) =>
        // PhyTest's loopback lane is never the controller's
        val w = if (name == "rxloopback") "phytest_code" else want
        s"""  if ($pin !== 6'($w)) begin
    $$display("FAIL: %s: $name RES_ON %0d, expected %0d", $what, $pin, 6'($w));
    fails = fails + 1;
  end"""
      }
      .mkString("\n")

  private def checkTask(name: String, want: String): String =
    s"""task automatic $name(input string what, input integer code, inout integer fails);
${check(want, "what")}
endtask"""

  setStimulus(
    "RxTermRateTableTestDriver",
    s"""
begin : rx_term_rate_table
  reg [63:0] v, rate, busy;
  integer fails;
  fails = 0;

  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  #20000;
  // PhyTest's termination, which the controller overrides
  for (int i = 0; i < `NUM_RXCTL; i++)
    write_rxctl(i, `RXCTL_RES_ON_OFS, phytest_code);
  // A code per rate, with the reset clocking, so the table matches what the
  // tile runs and turning it on applies nothing
  for (int r = 0; r < 8; r++)
    `WRITE_UCIE(regDrv, `RATE_CFG + r * `RATE_CFG_WIDTH,
                (3 << `RATE_CFG_MAIN_CLK_SEL_LSB) | (rate_code(r) << `RATE_CFG_RX_TERM_CODE_LSB));

  `WRITE_UCIE(regDrv, `CONTROLLER_SEL, `CONTROLLER_SEL_UCIE);
  #50000;
  $$display("Controller selected: Rx Termination Status %b", `SIGNALS.io_analog_rxTermEnable);
  check_all_legs("every leg with the table off", 0, fails);

  `WRITE_UCIE(regDrv, `RX_TERM_FROM_RATE_TABLE, 64'h1);
  #50000;
  `READ_UCIE(regDrv, `FREQ_SEL_OBSERVED, rate);
  $$display("Rate %0d: RES_ON %0d", rate, `SIGNALS.io_rxctlOut_0_tile_RES_ON);
  check_code("the current rate's code", rate_code(rate), fails);

  // Training settles on another rate, and back
  freq_sel = 4'd5;
  force `UCIE_CLK_REGS.io_freqSel = freq_sel;
  #50000;
  check_code("rate 5's code", rate_code(5), fails);
  // Mid-change the flop holds the old rate's code: no rate's mux output
  // reaches the legs until the rate holds still. A clean change, then one
  // whose bits arrive a cycle apart (2 to 5 through 7)
  change_rate(4'd5, 4'd2, 4'd2, fails);
  check_code("rate 2's code", rate_code(2), fails);
  change_rate(4'd2, 4'd7, 4'd5, fails);
  check_code("rate 5's code again", rate_code(5), fails);
  release `UCIE_CLK_REGS.io_freqSel;
  #50000;
  check_code("the current rate's code again", rate_code(rate), fails);

  // With the table in charge of the clocking, a new code takes effect at once
  // and starts no apply
  `WRITE_UCIE(regDrv, `FREQ_SEL_AUTO_EN, 64'h1);
  #200000;
  `EXPECT_UCIE(regDrv, `CLK_CFG_BUSY, 64'h0);
  `WRITE_UCIE(regDrv, `RATE_CFG + rate * `RATE_CFG_WIDTH,
              (3 << `RATE_CFG_MAIN_CLK_SEL_LSB) | (64'd17 << `RATE_CFG_RX_TERM_CODE_LSB));
  busy = 0;
  for (int i = 0; i < 64; i++) begin
    `READ_UCIE(regDrv, `CLK_CFG_BUSY, v);
    busy = busy | v;
  end
  if (busy != 0) begin
    $$display("FAIL: writing a termination code started a clock apply");
    fails = fails + 1;
  end
  check_code("the rewritten code", 17, fails);
  `WRITE_UCIE(regDrv, `FREQ_SEL_AUTO_EN, 64'h0);

  // Unterminated at every rate: no leg, table or not. `rx_term_at_rate` is
  // the upper half of its 8-byte pair.
  `READ_UCIE(regDrv, `REMOTE_RX_TERMINATED, v);
  `WRITE_UCIE(regDrv, `REMOTE_RX_TERMINATED, v & 64'hffff_ffff);
  #50000;
  check_code("unterminated", 0, fails);
  `WRITE_UCIE(regDrv, `REMOTE_RX_TERMINATED, v);
  #50000;
  check_code("terminated again", 17, fails);

  // PhyTest's legs stand with `ucieRxTermFromPhyTest`, and without the
  // controller
  `WRITE_UCIE(regDrv, `UCIE_RX_TERM_FROM_PHY_TEST, 64'h1);
  #50000;
  check_code("PhyTest's code", phytest_code, fails);
  `WRITE_UCIE(regDrv, `UCIE_RX_TERM_FROM_PHY_TEST, 64'h0);
  `WRITE_UCIE(regDrv, `RX_TERM_FROM_RATE_TABLE, 64'h0);
  #50000;
  check_all_legs("every leg with the table off again", 0, fails);
  `WRITE_UCIE(regDrv, `CONTROLLER_SEL, `CONTROLLER_SEL_PHYTEST);
  #50000;
  check_code("PhyTest in charge", phytest_code, fails);

  if (fails != 0) $$fatal(1, "%0d per-rate termination checks failed", fails);
end
          """.trim,
    moduleItems = s"""
`define UCIE_CLK_REGS SimTop.harness.ucieTL.clkRegs
`define SIGNALS SimTop.harness.ucieTL.signals
`define NUM_RXCTL ${rxTerms.length}
localparam [63:0] phytest_code = 64'd21;
// Each rate's code: distinct, and neither every leg nor none
function automatic [63:0] rate_code(input [63:0] r);
  return 64'd40 + r;
endfunction

reg [3:0] freq_sel;

// While a rate change is watched, any code on lane 0's legs other than the
// two rates'
bit watch_legs = 0;
reg [5:0] legs_from, legs_to;
integer foreign_legs = 0;
always @(`SIGNALS.io_rxctlOut_0_tile_RES_ON)
  if (watch_legs && `SIGNALS.io_rxctlOut_0_tile_RES_ON !== legs_from &&
      `SIGNALS.io_rxctlOut_0_tile_RES_ON !== legs_to) begin
    $$display("FAIL: lane 0's legs at code %0d mid-change, neither rate's (%0d, %0d)",
              `SIGNALS.io_rxctlOut_0_tile_RES_ON, legs_from, legs_to);
    foreign_legs = foreign_legs + 1;
  end

// The rate moves from `from` to `to`, reading `via` at the pins for one cycle
// on the way (`via` = `to`: a clean change), as the bits of a word crossing
// clocks can arrive a cycle apart. The pins change between clock edges. The
// synchronized rate takes the pins three edges later, and the termination
// flop must keep `from`'s code until it has held still for
// `freqSelSettleCycles` (${UcieClkRegs.freqSelSettleCycles}) cycles, then take `to`'s, and never another.
task automatic change_rate(input [3:0] from, input [3:0] via, input [3:0] to, inout integer fails);
  integer settle;
  reg [5:0] c;
  integer moved;
  settle = ${UcieClkRegs.freqSelSettleCycles};
  moved = -1;
  legs_from = rate_code(from);
  legs_to = rate_code(to);
  foreign_legs = 0;
  watch_legs = 1;
  @(negedge `UCIE_CLK_REGS.auto_clock_in_clock);
  freq_sel = via;
  if (via != to) begin
    @(negedge `UCIE_CLK_REGS.auto_clock_in_clock);
    freq_sel = to;
  end
  // Edge e after `to` reached the pins, sampled half a cycle after it
  for (int e = 1; e <= 3 + settle + 6; e++) begin
    @(negedge `UCIE_CLK_REGS.auto_clock_in_clock);
    c = `UCIE_CLK_REGS.io_rxTermCode;
    if (c !== rate_code(from) && c !== rate_code(to)) begin
      $$display("FAIL: rate %0d to %0d via %0d: edge %0d, the flop holds code %0d, neither rate's",
                from, to, via, e, c);
      fails = fails + 1;
    end else if (e < 3 + settle && c !== rate_code(from)) begin
      $$display("FAIL: rate %0d to %0d via %0d: rate %0d's code at edge %0d, before the synchronized rate held still for %0d cycles",
                from, to, via, to, e, settle);
      fails = fails + 1;
    end else if (moved >= 0 && c !== rate_code(to)) begin
      $$display("FAIL: rate %0d to %0d via %0d: back to rate %0d's code at edge %0d", from, to, via, from, e);
      fails = fails + 1;
    end
    if (moved < 0 && c === rate_code(to)) moved = e;
  end
  if (moved < 0) begin
    $$display("FAIL: rate %0d to %0d via %0d: the flop never took rate %0d's code", from, to, via, to);
    fails = fails + 1;
  end
  $$display("Rate %0d to %0d via %0d: rate %0d's code from edge %0d", from, to, via, to, moved);
  #50000;
  watch_legs = 0;
  fails = fails + foreign_legs;
endtask
${checkTask("check_code", "code")}
${checkTask("check_all_legs", "63")}
"""
  )
}

/** Register accesses through a harness's tester, with the harness clock and the
  * register blocks' PHY clocks all running.
  *
  * The tester, the bus side of the register crossings and the clock register
  * block run on the harness clock. The PhyTest and controller blocks run on the
  * PhyTest and sideband clocks, which the clocking tile takes from
  * `digitalBypassClk` and `sidebandBypassClk` out of reset. Each step advances
  * all clocks, eight PHY edges per five harness edges (800 vs. 500 MHz).
  *
  * `TLTesterIO.op` steps one clock and leaves `req.valid` asserted, so this
  * drives the tester directly: each access holds `req.valid` for exactly one
  * accepted beat, then waits for its one response.
  */
object MultiClockRegAccess {

  /** Verilator for a `MultiClockRegAccess` harness. Its clocks step in turn,
    * not at real periods, so the models' checks that time real periods are off
    * (`UCIE_UNTIMED_CLOCKS`).
    */
  def simulator: HasSimulator = verilator(
    CommonCompilationSettings(verilogPreprocessorDefines =
      Seq(
        CommonCompilationSettings.VerilogPreprocessorDefine(
          "UCIE_UNTIMED_CLOCKS"
        )
      )
    ),
    Utils.verilatorSettings
  )
}

class MultiClockRegAccess(
    io: TLTesterIO,
    harnessClock: Clock,
    phyClocks: Clock*
) {
  import chisel3.simulator.PeekPokeAPI._

  private var steps = 0

  def step(cycles: Int = 1): Unit = for (_ <- 0 until cycles) {
    harnessClock.step()
    phyClocks.foreach(_.step())
    if (steps % 5 < 3) phyClocks.foreach(_.step())
    steps += 1
  }

  // A response can arrive in the cycle its request is accepted (the clock
  // register block answers combinationally), so both handshakes are sampled
  // before each step and complete on that step's edge.
  private def op(
      addr: BigInt,
      data: BigInt,
      write: Boolean,
      timeout: Int
  ): BigInt = {
    io.resp.ready.poke(true.B)
    io.req.bits.addr.poke(addr.U)
    io.req.bits.data.poke(data.U)
    io.req.bits.is_write.poke(write.B)
    io.req.valid.poke(true.B)
    var accepted = false
    var response: Option[BigInt] = None
    var n = 0
    while (response.isEmpty) {
      val acceptNow = !accepted && io.req.ready.peek().litToBoolean
      if (io.resp.valid.peek().litToBoolean) {
        response = Some(io.resp.bits.data.peek().litValue)
      }
      step()
      if (acceptNow) {
        accepted = true
        io.req.valid.poke(false.B)
      }
      n += 1
      assert(n < timeout, f"request to 0x$addr%x never completed")
    }
    response.get
  }

  def write(addr: BigInt, data: BigInt, timeout: Int = 1000): Unit =
    op(addr, data, true, timeout)

  def read(addr: BigInt, timeout: Int = 1000): BigInt =
    op(addr, 0, false, timeout)
}

class TileLinkSpec extends AnyFunSpec with ChiselSim {
  describe("UcieTL") {
    it("should generate valid SystemVerilog") {
      implicit val p: Parameters =
        new freechips.rocketchip.subsystem.WithoutTLMonitors
      ChiselStage.emitSystemVerilogFile(
        LazyModule(
          new RTLHarness(
            new UcieTL(UcieTLParams(), Seq(AddressSet(0x0, 0xffffL)), 32, 32)
          )
        ).module,
        args = Array(
          "--target-dir",
          (Utils.buildRoot / "UcieTL_should_generate_valid_SystemVerilog").toString
        )
      )
    }

    it("should generate valid SystemVerilog with the ZQ calibration") {
      implicit val p: Parameters =
        new freechips.rocketchip.subsystem.WithoutTLMonitors
      val sv = ChiselStage.emitSystemVerilog(
        LazyModule(
          new RTLHarness(
            new UcieTL(
              UcieTLParams(hasZqCal = true),
              Seq(AddressSet(0x0, 0xffffL)),
              32,
              32
            )
          )
        ).module
      )
      // The bump is a port of its own, outside `phy`, and reaches the macro
      assert(
        """\.io_zqCal50ohm\s+\(io_zq_cal_50ohm\)""".r.findFirstIn(sv).nonEmpty
      )
      for (
        inst <- Seq(
          "ZqCal zqCal (",
          "ZQ_CAL verilogBlackBox (",
          "zq_cal_ctrl ctrl ("
        )
      )
        assert(sv.contains(inst), s"no `$inst` in UcieTL")
    }

    it("should be able to read/write MMIO registers using ChiselSim") {
      implicit val p = Parameters.empty
      implicit val simulator =
        MultiClockRegAccess.simulator
      implicit val testingDirectory = new HasTestingDirectory {
        override def getDirectory =
          (Utils.buildRoot / "UcieTL_should_be_able_to_read_write_MMIO_registers_using_ChiselSim").toNIO
      }
      // The LazyModule constructor pushes LazyModule.scope and only
      // LazyModule.apply pops it, so apply it here, not inside simulate's
      // by-name argument. If simulate throws first (e.g. no verilator on
      // PATH), the TestHarness leaks into the global scope and every later
      // elaboration in this JVM fails with
      // "<x>.module was constructed before LazyModule() was run on TestHarness".
      val dut = LazyModule(new TestHarness())
      simulate(dut.module) { c =>
        enableWaves()
        // The PhyTest and controller register blocks also need the digital
        // and sideband bypass clocks; see `MultiClockRegAccess`.
        val regs = new MultiClockRegAccess(
          c.io.reg,
          c.clock,
          c.io.ucieDigitalBypassClock,
          c.io.ucieSidebandBypassClock
        )
        // ChiselSim's reset only steps the harness clock. Hold reset across
        // edges of every clock so the PHY domains and their ends of the
        // crossings reset too.
        c.reset.poke(true.B)
        regs.step(5)
        c.reset.poke(false.B)
        regs.step(5)
        // Look up addresses by name, as the SystemVerilog drivers do.
        // Hardcoded offsets would point at another register when the map grows.
        def addr(name: String): BigInt =
          BigInt(0x200000L) +
            (Codegen.regAddrMap(name) - Codegen.ucieParams.address)
        // The block comes out of chip reset held in the UCIe reset; release it
        // before reaching past the clock register block.
        regs.write(addr("ucieRst"), 0)
        regs.step(20)
        assert(regs.read(addr("testTarget")) == 0, "testTarget reset value")
        regs.write(addr("txDataChunkIn0"), BigInt("deadbeef", 16))
        assert(
          regs.read(addr("txDataChunkIn0")) == BigInt("deadbeef", 16),
          "txDataChunkIn0 readback"
        )
        // The controller's block, across its own crossing.
        regs.write(addr("ucieRetryTrainingAmt"), 5)
        assert(
          regs.read(addr("ucieRetryTrainingAmt")) == 5,
          "ucieRetryTrainingAmt readback"
        )
        println("[TEST] Success")
      }
    }

    // Checks what `ucieRst` reaches and what it does not.
    //
    // At chip reset the clocking follows the reset defaults, which may not
    // match how the part is wired, so the block may come up on the wrong
    // clock. Software configures the clocking first, then restarts the rest.
    // That works only because `ucieRst` does not reach the clocking
    // registers; otherwise it would wipe the configuration it is meant to use.
    it(
      "should reset the UCIe block without losing the clocking configuration"
    ) {
      implicit val p = Parameters.empty
      implicit val simulator =
        MultiClockRegAccess.simulator
      implicit val testingDirectory = new HasTestingDirectory {
        override def getDirectory =
          (Utils.buildRoot / "UcieTL_should_reset_ucie_keeping_clock_cfg").toNIO
      }
      val dut = LazyModule(new TestHarness())
      simulate(dut.module) { c =>
        // Two domains: the PhyTest registers run on the digital bypass clock,
        // the clocking registers on the link's digital clock, which here is
        // the harness clock. Both run throughout.
        val regs = new MultiClockRegAccess(
          c.io.reg,
          c.clock,
          c.io.ucieDigitalBypassClock
        )
        c.reset.poke(true.B)
        regs.step(5)
        c.reset.poke(false.B)
        regs.step(5)

        def addr(name: String): BigInt =
          BigInt(0x200000L) +
            (Codegen.regAddrMap(name) - Codegen.ucieParams.address)
        def wr(name: String, v: BigInt): Unit = regs.write(addr(name), v)
        def rd(name: String): BigInt = regs.read(addr(name))

        // Held in the UCIe reset out of chip reset; release it first.
        wr("ucieRst", 0)
        regs.step(20)

        // One register either side of the boundary, each holding a value that
        // is not its reset value.
        wr("txDataChunkIn0", BigInt("deadbeef", 16))
        wr("txClkPhase", 3)
        assert(
          rd("txDataChunkIn0") == BigInt("deadbeef", 16),
          "the block register did not take its value before the reset"
        )
        assert(
          rd("txClkPhase") == 3,
          "the clocking register did not take its value before the reset"
        )

        // Assert and release. Both writes go to the clocking block: the reset
        // register must be outside the reset, or nothing could release it.
        wr("ucieRst", 1)
        regs.step(5)
        wr("ucieRst", 0)
        regs.step(20)

        // The block restarted: its register file is back at reset values.
        val blockReg = rd("txDataChunkIn0")
        assert(
          blockReg == 0,
          s"ucieRst left the block's register file alone (txDataChunkIn0 = 0x${blockReg
              .toString(16)}), " +
            "so it is not reaching the block it is supposed to restart"
        )
        // The clocking configuration did not, so the block comes back up on
        // the clocking software set rather than on the reset defaults.
        val clkReg = rd("txClkPhase")
        assert(
          clkReg == 3,
          s"ucieRst cleared the clocking configuration (txClkPhase 3 -> $clkReg), " +
            "so configuring the clocks and then restarting the block is impossible"
        )
        println("[TEST] Success")
      }
    }

    it("should be able to read/write MMIO registers using Verilator") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new MmioSimpleTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_be_able_to_read_write_MMIO_registers_using_Verilator"
      )
    }

    it("should support simple manual test using Verilator") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new ManualSimpleTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_support_simple_manual_test_using_Verilator"
      )
    }

    it("should support loopback lane test using Verilator") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new ManualLoopbackTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_support_loopback_lane_test_using_Verilator"
      )
    }

    it("should time PhyTest's path and its minimum postamble using Verilator") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new PhyTestLatencyTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_time_PhyTest_path_and_minimum_postamble_using_Verilator"
      )
    }

    it("should hold a capped TX queue over a long run using Verilator") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new PhyTestQueueCapTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_hold_a_capped_TX_queue_over_a_long_run_using_Verilator"
      )
    }

    it(
      "should hold a capped TX queue with the PHY test clock at the packet clock using Verilator"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new PhyTestQueueCapEqualRateTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_hold_a_capped_TX_queue_at_equal_rates_using_Verilator"
      )
    }

    it(
      "should keep gated bursts whole with three packets of postamble using Verilator"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new PhyTestGatedPostambleTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_keep_gated_bursts_whole_with_three_packets_of_postamble_using_Verilator"
      )
    }

    it(
      "should keep gated bursts whole with two packets of postamble after a 34 UI clock burst using Verilator"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new PhyTestTwoPacketPostambleTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_keep_gated_bursts_whole_with_two_packets_of_postamble_after_a_clock_burst_using_Verilator"
      )
    }

    it(
      "should run the bring-up program's gated bursts at equal rates using Verilator"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new PhyTestGatedBurstsProgramEqualRateTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_run_the_bring_up_programs_gated_bursts_at_equal_rates_using_Verilator"
      )
    }

    it(
      "should keep gated bursts whole with the PHY test clock at the packet clock using Verilator"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new PhyTestGatedPostambleEqualRateTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_keep_gated_bursts_whole_at_equal_rates_using_Verilator"
      )
    }

    it("should support simple TL test using Verilator") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new TlSimpleTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_support_simple_TL_test_using_Verilator"
      )
    }

    it("should support simple TL test with the clock gated using Verilator") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new TlSimpleGatedTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_support_simple_TL_test_with_the_clock_gated_using_Verilator"
      )
    }

    it(
      "should support simple TL test with the link slower than the bus using Verilator"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new TlSimpleSlowLinkTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_support_simple_TL_test_with_the_link_slower_than_the_bus_using_Verilator"
      )
    }

    it(
      "should drop a burst sent with the RX clock gated and recover using Verilator"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new RxClkGateTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_drop_a_burst_sent_with_the_RX_clock_gated_and_recover_using_Verilator"
      )
    }

    it("should align RX words and move whole lanes by UI using Verilator") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new UiDelayTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_align_RX_words_and_move_whole_lanes_by_UI_using_Verilator"
      )
    }

    it("should support manual sideband test using Xcelium") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new SbManualTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_support_manual_sideband_test_using_Xcelium"
      )
    }

    it(
      "should run the PhyTest and sideband clocks off either PLL using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new ClkSrcSelTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_run_phytest_and_sideband_clocks_off_either_pll"
      )
    }

    it("should support simple TL sideband test using Verilator") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new TlSidebandTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_support_simple_TL_sideband_test_using_Verilator"
      )
    }

    it("should support simple Scala TL test using Verilator") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(new ScalaTlSimpleTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_support_simple_Scala_TL_test_using_Verilator"
      )
    }

    it("should support simple Scala TL test using VCS") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(new ScalaTlSimpleTestDriver),
        Utils.writeVcsSimScript,
        Utils.buildRoot / "UcieTL_should_support_simple_Scala_TL_test_using_VCS"
      )
    }

    it("should support simple Scala TL test using Xcelium") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(new ScalaTlSimpleTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_support_simple_Scala_TL_test_using_Xcelium"
      )
    }

    it("should support simple Scala TL sideband test using Verilator") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(new ScalaTlSidebandTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_support_simple_Scala_TL_sideband_test_using_Verilator"
      )
    }

    it("should support simple Scala TL sideband test using Xcelium") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(new ScalaTlSidebandTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_support_simple_Scala_TL_sideband_test_using_Xcelium"
      )
    }

    it("should support long Scala TL sideband test using Xcelium") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(new ScalaTlLongSidebandTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_support_long_Scala_TL_sideband_test_using_Xcelium"
      )
    }

    it("should support long Scala TL test using Verilator") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(new ScalaTlLongTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_support_long_Scala_TL_test_using_Verilator"
      )
    }

    it("should support simple Scala TL test over AXI4 using VCS") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(new ScalaTlSimpleTestDriver, Seq(UcieAXI4Protocol)),
        Utils.writeVcsSimScript,
        Utils.buildRoot / "UcieTL_should_support_simple_Scala_TL_test_over_AXI4_using_VCS"
      )
    }

    it("should support long Scala TL test over AXI4 using VCS") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(new ScalaTlLongTestDriver, Seq(UcieAXI4Protocol)),
        Utils.writeVcsSimScript,
        Utils.buildRoot / "UcieTL_should_support_long_Scala_TL_test_over_AXI4_using_VCS"
      )
    }

    it("should support simple Scala TL sideband test over AXI4 using VCS") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(new ScalaTlSidebandTestDriver, Seq(UcieAXI4Protocol)),
        Utils.writeVcsSimScript,
        Utils.buildRoot / "UcieTL_should_support_simple_Scala_TL_sideband_test_over_AXI4_using_VCS"
      )
    }

    it(
      "should support simple Scala TL test with TL and AXI4 built, TL selected, using VCS"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(
          new ScalaTlSimpleTestDriver,
          Seq(UcieTLProtocol, UcieAXI4Protocol)
        ),
        Utils.writeVcsSimScript,
        Utils.buildRoot / "UcieTL_should_support_simple_Scala_TL_test_with_TL_and_AXI4_TL_selected_using_VCS"
      )
    }

    it(
      "should support simple Scala TL test with TL and AXI4 built, AXI4 selected, using VCS"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(
          new ScalaTlSelectTestDriver,
          Seq(UcieTLProtocol, UcieAXI4Protocol)
        ),
        Utils.writeVcsSimScript,
        Utils.buildRoot / "UcieTL_should_support_simple_Scala_TL_test_with_TL_and_AXI4_AXI4_selected_using_VCS"
      )
    }

    it(
      "should support simple Scala TL sideband test with TL and AXI4 built, AXI4 selected, using VCS"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(
          new ScalaTlSelectSidebandTestDriver,
          Seq(UcieTLProtocol, UcieAXI4Protocol)
        ),
        Utils.writeVcsSimScript,
        Utils.buildRoot / "UcieTL_should_support_simple_Scala_TL_sideband_test_with_TL_and_AXI4_AXI4_selected_using_VCS"
      )
    }

    // AXI4 first sizes the sideband to its 306 bits; selecting TL (386 bits)
    // must then hold the sideband off, so the run times out. If protocolSel
    // were ignored, AXI4 would carry the traffic and the run would pass.
    it("should hold a protocol too wide for the sideband off it, using VCS") {
      implicit val p = Parameters.empty
      val dir =
        Utils.buildRoot / "UcieTL_should_hold_a_protocol_too_wide_for_the_sideband_off_it_using_VCS"
      intercept[os.SubprocessException] {
        Utils.simulate(
          new ScalaSimTop(
            new ScalaTlSelectSidebandTestDriver,
            Seq(UcieAXI4Protocol, UcieTLProtocol)
          ),
          Utils.writeVcsSimScript,
          dir
        )
      }
      assert(os.read(dir / "sim" / "simulation.out").contains("Timeout"))
    }

    it(
      "should move DMA packets through the mainband, then switch back to TL, using VCS"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(
          new ScalaDmaTestDriver,
          Seq(UcieTLProtocol, UcieDmaProtocol())
        ),
        Utils.writeVcsSimScript,
        Utils.buildRoot / "UcieTL_should_move_DMA_packets_through_the_mainband_using_VCS"
      )
    }

    it("should support long Scala TL test using VCS") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(new ScalaTlLongTestDriver),
        Utils.writeVcsSimScript,
        Utils.buildRoot / "UcieTL_should_support_long_Scala_TL_test_using_VCS"
      )
    }

    it("should support long Scala TL test using Xcelium") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(new ScalaTlLongTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_support_long_Scala_TL_test_using_Xcelium"
      )
    }

    it(
      "should support long Scala TL test with RAM-side backpressure stall using Verilator"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(new ScalaTlLongStallTestDriver),
        Utils.writeVerilatorSimScript,
        Utils.buildRoot / "UcieTL_should_support_long_Scala_TL_test_with_stall_using_Verilator"
      )
    }

    it(
      "should support long Scala TL test with RAM-side backpressure stall using VCS"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new ScalaSimTop(new ScalaTlLongStallTestDriver),
        Utils.writeVcsSimScript,
        Utils.buildRoot / "UcieTL_should_support_long_Scala_TL_test_with_stall_using_VCS"
      )
    }

    it("should be able to read/write MMIO registers using VCS") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new MmioSimpleTestDriver),
        Utils.writeVcsSimScript,
        Utils.buildRoot / "UcieTL_should_be_able_to_read_write_MMIO_registers_using_VCS"
      )
    }

    it("should support simple manual test using VCS") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new ManualSimpleTestDriver),
        Utils.writeVcsSimScript,
        Utils.buildRoot / "UcieTL_should_support_simple_manual_test_using_VCS"
      )
    }

    it("should be able to read/write MMIO registers using Xcelium") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new MmioSimpleTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_be_able_to_read_write_MMIO_registers_using_Xcelium"
      )
    }

    it("should support simple manual test using Xcelium") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new ManualSimpleTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_support_simple_manual_test_using_Xcelium"
      )
    }

    it(
      "should move the PHY test and sideband clocks onto PLL8 and back using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new PllClockingTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_move_the_PHY_test_and_sideband_clocks_onto_PLL8_and_back_using_Xcelium"
      )
    }

    it(
      "should stop, meter and ungate the PHY test and sideband clocks using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new ClkEnTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_stop_meter_and_ungate_the_PHY_test_and_sideband_clocks_using_Xcelium"
      )
    }

    it(
      "should find the TX gate shut whenever the reset helpers reset the TX dividers using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new TxGateResetTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_find_the_TX_gate_shut_whenever_the_reset_helpers_reset_the_TX_dividers_using_Xcelium"
      )
    }

    it("should come back clean from a chip reset mid-run using Xcelium") {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new WarmResetTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_come_back_clean_from_a_chip_reset_mid_run_using_Xcelium"
      )
    }

    it(
      "should come back clean from a chip reset mid-run with registers starting at X using VCS"
    ) {
      // Unreset flops start at X, and X-propagation carries them into
      // conditions instead of picking a branch, so bring-up must not depend on
      // a register without a reset.
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new WarmResetTestDriver),
        Utils.writeVcsXInitSimScript,
        Utils.buildRoot / "UcieTL_should_come_back_clean_from_a_chip_reset_mid_run_with_X_init_using_VCS"
      )
    }

    it(
      "should apply only the rate the table settles on when its bits arrive a cycle apart using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new RateSkewApplyTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_apply_only_the_settled_rate_when_its_bits_arrive_apart_using_Xcelium"
      )
    }

    it(
      "should apply the rate table when the negotiated rate changes using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new RateAutoApplyTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_apply_the_rate_table_when_the_negotiated_rate_changes_using_Xcelium"
      )
    }

    it(
      "should reach every TX quadrature half cycle in a sweep using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new TxPhaseTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_reach_every_TX_quadrature_half_cycle_in_a_sweep_using_Xcelium"
      )
    }

    it(
      "should drive every clock control from its own register in manual mode using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new ClkManualTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_drive_every_clock_control_from_its_own_register_in_manual_mode_using_Xcelium"
      )
    }

    it(
      "should run the PHY test and sideband dividers at their duty cycles, off both PLLs, using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new DividerDutyTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_run_the_PHY_test_and_sideband_dividers_at_50_duty_using_Xcelium"
      )
    }

    it(
      "should trim each RX lane's sampling delay from its own register using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new RxDelayTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_trim_each_RX_lanes_sampling_delay_from_its_own_register_using_Xcelium"
      )
    }
    it(
      "should read the forwarded clock in the RX clock lanes' words using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new RxClkLaneWordsTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_read_the_forwarded_clock_in_the_RX_clock_lanes_words_using_Xcelium"
      )
    }

    it(
      "should calibrate the duty-cycle correctors through the registers using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new DccRegsTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_calibrate_the_duty_cycle_correctors_using_Xcelium"
      )
    }

    it(
      "should calibrate the lanes' impedance against the ZQ resistor through the registers using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new ZqCalTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_calibrate_the_lanes_impedance_against_the_ZQ_resistor_using_Xcelium"
      )
    }

    it(
      "should find the controller's ZQ codes with the search in software through the manual registers using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new ZqCalTestDriver(manual = true)),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_find_the_ZQ_codes_through_the_manual_registers_using_Xcelium"
      )
    }

    it(
      "should report every ZQ step saturated with no resistor on the ZQ bump using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new ZqCalOpenTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_report_every_ZQ_step_saturated_with_no_resistor_using_Xcelium"
      )
    }

    // A bare pad floats, and which way is not known: try both
    for ((float, how) <- Seq("1.0" -> "high", "0.0" -> "low"))
      it(
        s"should reject every ZQ step with no resistor and the pad floating $how using Xcelium"
      ) {
        implicit val p = Parameters.empty
        Utils.simulate(
          new SimTop(new ZqCalOpenTestDriver(Some(float))),
          Utils.writeXrunSimScriptWith(
            Utils.probeFile,
            plusargs = ZqCalOpenTestDriver.plusargs(Some(float))
          ),
          Utils.buildRoot / s"UcieTL_should_reject_every_ZQ_step_with_the_pad_floating_${how}_using_Xcelium"
        )
      }

    it(
      "should terminate the controller's lanes at the rate table's code using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new RxTermRateTableTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_terminate_the_controllers_lanes_at_the_rate_tables_code_using_Xcelium"
      )
    }

    it(
      "should measure a coarse eye at each rate using Xcelium with PHY analog models"
    ) {
      implicit val p = Parameters.empty
      implicit val includeDefaultModels = false
      Utils.simulate(
        new SimTop(new EyeDiagramTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_measure_a_coarse_eye_at_each_rate",
        amsLevel = Some(AmsLevel.Eye)
      )
    }

    it(
      "should carry clean traffic at every clock division using Xcelium with PHY analog models"
    ) {
      implicit val p = Parameters.empty
      implicit val includeDefaultModels = false
      Utils.simulate(
        new SimTop(new RateSweepTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_carry_traffic_at_each_division",
        amsLevel = Some(AmsLevel.Eye)
      )
    }

    it(
      "should train the mainband over MMIO using Xcelium with PHY analog models"
    ) {
      implicit val p = Parameters.empty
      implicit val includeDefaultModels = false
      Utils.simulate(
        new SimTop(new TrainMainbandTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_train_the_mainband_over_MMIO_using_Xcelium_with_PHY_analog_models",
        amsLevel = Some(AmsLevel.Eye)
      )
    }

  }
}

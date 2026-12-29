package edu.berkeley.cs.uciedigital.tilelink

import org.scalatest.funspec.AnyFunSpec
import org.chipsalliance.cde.config.Parameters
import edu.berkeley.cs.uciedigital.Utils

/** Clock sources that stop on their own, as a board generator switched off or a
  * PLL that dies does, on one die with its PHY looped back.
  *
  * Every clock gate takes its enable through flops on the clock it gates, so a
  * gate cannot shut, or open, while its source is stopped, and the clock muxes
  * before the gates are plain muxes. What that means for software, step by
  * step:
  *   - The PHY test clock's pin stops with its gate open, the domain out of
  *     reset. Software moves the clock onto PLL8 / 8 with the domain in the
  *     UCIe reset: the gate, still open, passes the PLL's first edges until the
  *     shut reaches it, into a domain held in reset. Then the domain answers
  *     again, at its reset values.
  *   - The same clock moved onto its pin while the pin is stopped, and back:
  *     the gate shut while PLL8 ran and nothing opened it, so no edge reaches
  *     the domain either way, and its registers keep their values with no
  *     reset.
  *   - Both of those for the sideband clock, onto PLL8 / 10.
  *   - The UCIe reset released while the PHY test clock is stopped, the pin
  *     started later: the domain leaves reset on that clock's third edge.
  *   - The same for the sideband domain, whose controller registers reset only
  *     on sideband clock edges: its clock stopped by turning off the PLL under
  *     it, the UCIe reset cycled, the PLL turned back on.
  *   - A read sent to the PHY test domain while its pin is stopped is never
  *     answered; it completes once the pin runs again.
  *   - The main clock's pin stops with the TX gate open, and an apply moves it
  *     onto PLL8 / 4: the TX gate passes TX clock edges while the apply holds
  *     it shut, which a switch from a running clock does not do; the divider
  *     reset then restarts the lanes.
  *
  * Each clock is read off its meter, as software sees it. Every pin stops high.
  */
class ClkSrcStopTestDriver extends SVTestDriver {
  override def timeoutCycles: Int = 400000
  override def dumpWaves: Boolean = false
  override def stoppableBypassClocks: Boolean = true

  setStimulus(
    "ClkSrcStopTestDriver",
    """
begin : clk_src_stop
  reg [63:0] v, busy;
  integer fails, e0, n;
  bit ok;
  fails = 0;

  // A fixed delay opens each apply's gates, as for a PLL whose lock software
  // cannot see: 40 us, past PLL8's settling in the model.
  set_ungate_src(`CLK_UNGATE_SRC_DELAY, 64'd20000);
  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  `WRITE_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'h1111);
  `WRITE_UCIE(regDrv, `UCIE_RETRY_TRAINING_AMT, 64'h5);
  expect_meter("PHY test clock on its pin", `CLK_METER_PHY_TEST, 1638, fails);
  expect_meter("sideband clock on its pin", `CLK_METER_SB, 1638, fails);

  $display("== 1. The PHY test pin stops high, the domain out of reset");
  @(posedge ucieDigitalBypassClock) dig_bypass_run = 1'b0;
  expect_meter("PHY test clock, pin stopped", `CLK_METER_PHY_TEST, 0, fails);
  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h1);
  clear_pulses();
  e0 = pt_edges;
  pulse_mon_en = 1'b1;
  use_internal_clk(64'd0, 64'd4);
  wait_busy(busy);
  pulse_mon_en = 1'b0;
  n = pt_edges_gate_held;
  $display("Moved onto PLL8 / 8: %0d PHY test clock edges while the apply held the gate shut, %0d in all; shortest phases high %0.1f low %0.1f ps",
           n, pt_edges - e0, pt_min_hi, pt_min_lo);
  if (busy != 0) begin $display("FAIL: the apply off the stopped pin never finished"); fails++; end
  if (n == 0) begin $display("FAIL: expected the gate, frozen open, to pass the first PLL edges"); fails++; end
  expect_meter("PHY test clock on PLL8 / 8", `CLK_METER_PHY_TEST, 2048, fails);
  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  `READ_UCIE(regDrv, `TX_DATA_CHUNK_IN0, v);
  $display("PHY test domain answers after the UCIe reset: TX_DATA_CHUNK_IN0 %h", v);
  if (v != 0) begin $display("FAIL: the PHY test domain did not come back at its reset values"); fails++; end

  $display("== 2. The PHY test clock onto its stopped pin and back, the domain running");
  `WRITE_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'h2222);
  clear_pulses();
  pulse_mon_en = 1'b1;
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_BYPASS_EN, 64'h1);
  apply_clk_cfg();
  wait_busy(busy);
  if (busy != 0) begin $display("FAIL: the apply onto the stopped pin never finished"); fails++; end
  expect_meter("PHY test clock on its stopped pin", `CLK_METER_PHY_TEST, 0, fails);
  if (`CLOCKING_TILE.PhyTestClk !== 1'b1) begin $display("FAIL: the PHY test clock is not parked high"); fails++; end
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_BYPASS_EN, 64'h0);
  apply_clk_cfg();
  wait_busy(busy);
  pulse_mon_en = 1'b0;
  expect_meter("PHY test clock back on PLL8 / 8", `CLK_METER_PHY_TEST, 2048, fails);
  $display("Round trip: %0d PHY test clock edges while an apply held the gate shut; shortest phases high %0.1f low %0.1f ps",
           pt_edges_gate_held, pt_min_hi, pt_min_lo);
  if (pt_edges_gate_held != 0 || pt_min_hi < 450.0 || pt_min_lo < 450.0) begin
    $display("FAIL: an edge or a short phase reached the PHY test domain"); fails++;
  end
  `READ_UCIE(regDrv, `TX_DATA_CHUNK_IN0, v);
  if (v != 64'h2222) begin $display("FAIL: the PHY test domain lost a register (%h)", v); fails++; end

  $display("== 3. The sideband pin stops high; rescue onto PLL8 / 10; then onto the stopped pin and back");
  `WRITE_UCIE(regDrv, `UCIE_RETRY_TRAINING_AMT, 64'h5);
  @(posedge ucieSidebandBypassClock) sb_bypass_run = 1'b0;
  expect_meter("sideband clock, pin stopped", `CLK_METER_SB, 0, fails);
  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h1);
  clear_pulses();
  pulse_mon_en = 1'b1;
  `WRITE_UCIE(regDrv, `SB_CLK_SRC_SEL, 64'h0);
  `WRITE_UCIE(regDrv, `SB_CLK_DIV, 64'h2);
  `WRITE_UCIE(regDrv, `SB_CLK_BYPASS_EN, 64'h0);
  apply_clk_cfg();
  wait_busy(busy);
  pulse_mon_en = 1'b0;
  $display("Moved onto PLL8 / 10: %0d sideband clock edges while the apply held the gate shut; shortest phases high %0.1f low %0.1f ps",
           sb_edges_gate_held, sb_min_hi, sb_min_lo);
  if (sb_edges_gate_held == 0) begin $display("FAIL: expected the gate, frozen open, to pass the first PLL edges"); fails++; end
  expect_meter("sideband clock on PLL8 / 10", `CLK_METER_SB, 1638, fails);
  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  `READ_UCIE(regDrv, `UCIE_RETRY_TRAINING_AMT, v);
  if (v != 0) begin $display("FAIL: the controller's registers did not come back at reset (%h)", v); fails++; end
  `WRITE_UCIE(regDrv, `UCIE_RETRY_TRAINING_AMT, 64'h7);
  clear_pulses();
  pulse_mon_en = 1'b1;
  `WRITE_UCIE(regDrv, `SB_CLK_BYPASS_EN, 64'h1);
  apply_clk_cfg();
  wait_busy(busy);
  expect_meter("sideband clock on its stopped pin", `CLK_METER_SB, 0, fails);
  `WRITE_UCIE(regDrv, `SB_CLK_BYPASS_EN, 64'h0);
  apply_clk_cfg();
  wait_busy(busy);
  pulse_mon_en = 1'b0;
  expect_meter("sideband clock back on PLL8 / 10", `CLK_METER_SB, 1638, fails);
  $display("Round trip: %0d sideband clock edges while an apply held the gate shut; shortest phases high %0.1f low %0.1f ps",
           sb_edges_gate_held, sb_min_hi, sb_min_lo);
  if (sb_edges_gate_held != 0 || sb_min_hi < 550.0 || sb_min_lo < 550.0) begin
    $display("FAIL: an edge or a short phase reached the sideband domain"); fails++;
  end
  `READ_UCIE(regDrv, `UCIE_RETRY_TRAINING_AMT, v);
  if (v != 64'h7) begin $display("FAIL: the controller lost a register (%h)", v); fails++; end

  $display("== 4. The UCIe reset released with the PHY test clock stopped, its pin started later");
  `WRITE_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'h3333);
  `WRITE_UCIE(regDrv, `PHY_TEST_CLK_BYPASS_EN, 64'h1);
  apply_clk_cfg();
  wait_busy(busy);
  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h1);
  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  #(200000);
  if (`CLOCKING_TILE.PhyTestClk !== 1'b1) begin $display("FAIL: the PHY test clock moved with its pin stopped"); fails++; end
  dig_bypass_run = 1'b1;
  expect_meter("PHY test clock, pin restarted", `CLK_METER_PHY_TEST, 1638, fails);
  `READ_UCIE(regDrv, `TX_DATA_CHUNK_IN0, v);
  $display("PHY test domain after its clock started: TX_DATA_CHUNK_IN0 %h", v);
  if (v != 0) begin $display("FAIL: the PHY test domain kept a value through the UCIe reset"); fails++; end

  $display("== 5. The UCIe reset cycled with the sideband clock stopped (PLL8 off under it), then PLL8 back on");
  `WRITE_UCIE(regDrv, `UCIE_RETRY_TRAINING_AMT, 64'h9);
  `WRITE_UCIE(regDrv, `PLL8_EN, 64'h0);
  apply_clk_cfg();
  wait_busy(busy);
  expect_meter("sideband clock, PLL8 off", `CLK_METER_SB, 0, fails);
  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h1);
  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  `WRITE_UCIE(regDrv, `PLL8_EN, 64'h1);
  apply_clk_cfg();
  wait_busy(busy);
  expect_meter("sideband clock, PLL8 back on", `CLK_METER_SB, 1638, fails);
  `READ_UCIE(regDrv, `UCIE_RETRY_TRAINING_AMT, v);
  $display("Controller register after its clock started: %h", v);
  if (v != 0) begin $display("FAIL: the controller's registers missed their reset"); fails++; end

  $display("== 6. A read into the PHY test domain with its pin stopped");
  `WRITE_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'h4444);
  @(posedge ucieDigitalBypassClock) dig_bypass_run = 1'b0;
  raw_read_send(`TX_DATA_CHUNK_IN0);
  raw_read_wait(20.0e6, ok, v);
  $display("Answered within 20 us of the pin stopping: %0d", ok);
  if (ok) begin $display("FAIL: a read into a stopped domain was answered"); fails++; end
  dig_bypass_run = 1'b1;
  raw_read_wait(20.0e6, ok, v);
  $display("Answered once the pin ran again: %0d, %h", ok, v);
  if (!ok || v != 64'h4444) begin $display("FAIL: the stuck read did not complete when the clock came back"); fails++; end
  `EXPECT_UCIE(regDrv, `TX_DATA_CHUNK_IN0, 64'h4444);

  $display("== 7. The main clock's pin stops with the TX gate open; onto PLL8 / 4");
  `WRITE_UCIE(regDrv, `CLK_EN, 64'h1);
  expect_meter("TX divided clock, 8 GHz pin / 1 / 16", `CLK_METER_TX_DIV, 1024, fails);
  // From a running pin first, for the comparison: onto PLL8 / 4, and back.
  tx_edges_gate_held = 0;
  set_main_clk(64'd0, 64'd2);
  wait_busy(busy);
  $display("PLL8 / 4 from a running pin: %0d TX clock edges while the apply held the gate shut", tx_edges_gate_held);
  if (tx_edges_gate_held != 0) begin $display("FAIL: the TX gate leaked edges with both clocks running"); fails++; end
  set_main_clk(64'd3, 64'd0);
  wait_busy(busy);
  @(posedge ucieBypassClock) bypass_run = 1'b0;
  expect_meter("TX divided clock, pin stopped", `CLK_METER_TX_DIV, 0, fails);
  tx_edges_gate_held = 0;
  set_main_clk(64'd0, 64'd2);
  wait_busy(busy);
  $display("PLL8 / 4 from the stopped pin: %0d TX clock edges while the apply held the gate shut", tx_edges_gate_held);
  if (tx_edges_gate_held == 0) begin $display("FAIL: expected the TX gate, frozen open, to pass the first edges"); fails++; end
  reset_dividers();
  expect_meter("TX divided clock on PLL8 / 4", `CLK_METER_TX_DIV, 256, fails);
  bypass_run = 1'b1;

  if (fails != 0) $fatal(1, "%0d clock source checks failed", fails);
end
          """.trim,
    moduleItems = TestDriverItems.clocking + """

// Edges each clock gave its domain while an apply held that clock's gate
// shut (the register block's own hold, on the chip clock).
integer pt_edges_gate_held = 0, sb_edges_gate_held = 0, tx_edges_gate_held = 0;
integer pt_hold_age = 0, sb_hold_age = 0, tx_hold_age = 0;

// Polls the apply's busy flag, bounded.
task automatic wait_busy(output reg [63:0] busy);
  busy = 1;
  for (int i = 0; i < 100000 && busy != 0; i++) `READ_UCIE(regDrv, `CLK_CFG_BUSY, busy);
endtask

// Two meter windows, then the meter, within 2% (or 0).
task automatic expect_meter(input string what, input [63:0] addr, input integer want, inout integer fails);
  reg [63:0] m;
  repeat (2 * `CLK_METER_WINDOW_CYCLES + 16) @(posedge digitalClock);
  `READ_UCIE(regDrv, addr, m);
  $display("%s: meter %0d (want %0d)", what, m, want);
  if (want == 0 ? m != 0 : (m * 50 < want * 49 || m * 50 > want * 51)) begin
    $display("FAIL: %s", what);
    fails = fails + 1;
  end
endtask

task automatic clear_pulses();
  pt_min_hi = 1.0e9;
  pt_min_lo = 1.0e9;
  sb_min_hi = 1.0e9;
  sb_min_lo = 1.0e9;
  pt_edges_gate_held = 0;
  sb_edges_gate_held = 0;
endtask

// Each counted from 8 chip cycles into the hold, past the time its gate
// takes to shut on a running clock (3 to 4 PHY test or sideband periods, 6
// to 7 TX clock periods).
always @(posedge `CLOCKING_TILE.PhyTestClk)
  if (`UCIE_CLK_REGS.cfgGatePhyTest && pt_hold_age > 8) pt_edges_gate_held = pt_edges_gate_held + 1;
always @(posedge `CLOCKING_TILE.SbClk)
  if (`UCIE_CLK_REGS.cfgGateSb && sb_hold_age > 8) sb_edges_gate_held = sb_edges_gate_held + 1;
always @(posedge `CLOCKING_TILE.TxClk)
  if (`UCIE_CLK_REGS.cfgGate && tx_hold_age > 8) tx_edges_gate_held = tx_edges_gate_held + 1;
always @(posedge digitalClock) begin
  pt_hold_age = `UCIE_CLK_REGS.cfgGatePhyTest ? pt_hold_age + 1 : 0;
  sb_hold_age = `UCIE_CLK_REGS.cfgGateSb ? sb_hold_age + 1 : 0;
  tx_hold_age = `UCIE_CLK_REGS.cfgGate ? tx_hold_age + 1 : 0;
end

// A register read sent by hand, so that one never answered can be left
// outstanding: `raw_read_send` hands it to the port, `raw_read_wait` waits up
// to `limit_ps` for the answer.
task automatic raw_read_send(input [63:0] addr);
  @(negedge digitalClock);
  tltReg.resp_ready = 1'b1;
  tltReg.req_valid = 1'b1;
  tltReg.req_bits_addr = `UCIE_Q1_BASE + addr;
  tltReg.req_bits_data = 64'h0;
  tltReg.req_bits_is_write = 1'b0;
  for (int i = 0; i < 10000; i++) begin
    #10;
    if (tltReg.req_ready) break;
    @(negedge digitalClock);
  end
  if (!tltReg.req_ready) $fatal(1, "the register port never took the read");
  @(negedge digitalClock);
  tltReg.req_valid = 1'b0;
endtask
task automatic raw_read_wait(input real limit_ps, output bit ok, output reg [63:0] v);
  realtime t0;
  t0 = $realtime;
  ok = 1'b0;
  while ($realtime - t0 < limit_ps) begin
    #10;
    if (tltReg.resp_valid) begin
      ok = 1'b1;
      v = tltReg.resp_bits_data;
      @(negedge digitalClock);
      break;
    end
    @(negedge digitalClock);
  end
endtask
"""
  )
}

class ClockSourceFaultSpec extends AnyFunSpec {
  describe("Clock sources that stop") {
    it(
      "should rescue each domain from a stopped clock, and switch onto and off a stopped one, using Xcelium"
    ) {
      implicit val p = Parameters.empty
      val workDir = Utils.buildRoot / "ClockSourceFault_stop_and_rescue"
      val tcl = workDir / "run.tcl"
      os.makeDir.all(workDir)
      os.write.over(tcl, s"run ${400000L * 2000 + 1000000}\n")
      Utils.simulate(
        new SimTop(new ClkSrcStopTestDriver),
        Utils.writeXrunSimScriptWith(tcl),
        workDir
      )
      val log = os.read(workDir / "sim" / "xrun.log")
      assert(log.contains("TEST PASSED"), "the bench did not finish")
    }
  }
}

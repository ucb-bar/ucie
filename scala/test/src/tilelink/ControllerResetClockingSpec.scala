package edu.berkeley.cs.uciedigital.tilelink

import org.scalatest.funspec.AnyFunSpec
import org.chipsalliance.cde.config.Parameters
import edu.berkeley.cs.uciedigital.Utils

/** One bring-up in [[ControllerResetClockingSpec]]: the PSIJ tracker on RX data
  * lane 4 or not, the global delay and edge select written before it, whether
  * the link should come up, and whether MBINIT.REPAIRCLK runs (`repairClk`: the
  * generated bring-up with `UCIE_REPAIR_CLK_BYPASS` written 0 where it writes
  * 1, as software that keeps the controller's check runs it).
  */
case class ResetClockingRun(
    name: String,
    psij: Boolean = false,
    taps: Int = Codegen.digitalGlobalDelayTaps,
    edgeSel: Int = Codegen.digitalClkGateEdgeSel,
    expectUp: Boolean = true,
    repairClk: Boolean = false
)

/** Plain `setup_ucie_digital` on a self-looped link at the reset clocking
  * (bypass pin, divided by 1: 16 GT/s), as the bring-up guide's step 12 has it:
  * edge select and global delay written first, the rate table and the hardware
  * tuner left at reset. So MBINIT runs at 16 GT/s, where the other controller
  * tests run it at 4 GT/s from the rate table.
  *
  * Besides each RX lane's sample position, it checks each MBINIT burst's start:
  * the controller parks the forwarded clock between bursts, so its first edge
  * must sample the burst's first UI. A clock that trails by more than that
  * loses the burst's first UIs, which REPAIRMB's point test fails on every lane
  * at most RX word boundaries while the samples sit well inside each UI.
  */
class ControllerResetClockingTestDriver(run: ResetClockingRun)
    extends SVTestDriver {
  override def desiredName = "ControllerResetClockingTestDriver"
  override def timeoutCycles: Int = 200000
  override def dumpWaves: Boolean = false

  private val phy = "SimTop.harness.ucieTL.phy"
  private val lane4 =
    if (run.psij) "rxdata4.verilogBlackBox.lane" else "rxdata4.verilogBlackBox"

  setStimulus(
    "ControllerResetClockingTestDriver",
    ControllerResetClockingTestDriver.body(run),
    moduleItems = ControllerResetClockingTestDriver.items(run) + "\n" +
      ControllerResetClockingTestDriver.withRepairClk(run) + "\n" +
      DataSampleCheck.items(
        Seq(
          ("valid", phy, DataSampleCheck.validTile),
          ("data 0", phy, DataSampleCheck.data0Tile),
          ("data 4", phy, lane4),
          ("data 15", phy, "rxdata15.verilogBlackBox")
        ),
        10.0
      )
  )
}

object ControllerResetClockingTestDriver {
  def items(run: ResetClockingRun): String = {
    val req =
      "SimTop.harness.ucieTL.controller.ucieDigital_logicalPhy.ltsm.mbInitSM.requester"
    val bits = (0 until 16)
      .map(i => s"$req.io_txPtTestReqInterfaceIo_ptTestResults_bits_$i")
      .reverse
      .mkString(", ")
    // A link that should come up fails at TRAINERROR. One that shouldn't
    // passes there only if bursts lost their first UI, the failure it is for.
    val onError =
      if (run.expectUp)
        """    report_burst_starts();
    $fatal(1, "TRAINERROR");"""
      else
        """    report_burst_starts();
    if (burst_late == 0) $fatal(1, "TRAINERROR, but every MBINIT burst's first UI was sampled");
    $display("TEST PASSED");
    $finish;"""
    s"""
`define LTSM SimTop.harness.ucieTL.controller.ucieDigital_logicalPhy.ltsm
`define CLK_TILE SimTop.harness.ucieTL.phy.clkTile
`define RXV SimTop.harness.ucieTL.phy.rxvalid.verilogBlackBox
// MBINIT's bursts on the Valid Lane's pad, from REPAIRVAL to REPAIRMB. A
// rise after more than 8 UI without a sampling edge starts a burst, and the
// tile's next sampling edge must fall within its first UI (half the TX clock
// period).
realtime burst_t0 = -1.0e9, burst_clk = -1.0e9, burst_tx = -1.0e9, burst_ui = 1.0e9;
int burst_n = 0, burst_late = 0;
bit burst_open = 1'b0;
always @(posedge `CLK_TILE.TxClk) begin
  if ($$realtime - burst_tx < 2.0 * burst_ui) burst_ui = ($$realtime - burst_tx) / 2.0;
  burst_tx = $$realtime;
end
always @(`RXV.D2D_RX)
  if (`RXV.D2D_RX === 1'b1 && `LTSM.io_currentState >= 5'h5 && `LTSM.io_currentState <= 5'h7 &&
      $$realtime - burst_clk > 8.0 * burst_ui) begin
    burst_t0 = $$realtime;
    burst_open = 1'b1;
  end
always @(`RXV.clk) begin
  if (burst_open) begin
    realtime d;
    burst_open = 1'b0;
    d = $$realtime - burst_t0;
    if (burst_n < 4 || d >= burst_ui)
      $$display("  %0.3f us: MBINIT burst %0d in LTSM 0x%0h: first sample %0.1f ps into it, UI %0.1f ps%s",
                $$realtime / 1e6, burst_n, `LTSM.io_currentState, d, burst_ui, d >= burst_ui ? ", after its first UI" : "");
    if (d >= burst_ui) burst_late++;
    burst_n++;
  end
  burst_clk = $$realtime;
end
task automatic report_burst_starts();
  $$display("MBINIT bursts: %0d, %0d sampled first after their first UI", burst_n, burst_late);
endtask
task automatic check_burst_starts();
  report_burst_starts();
  if (burst_n == 0) $$fatal(1, "no MBINIT burst seen");
  if (burst_late != 0) $$fatal(1, "%0d MBINIT bursts lost their first UI", burst_late);
endtask
always @(`LTSM.io_currentState) begin
  $$display("  %0.3f us: LTSM 0x%0h (tile /%0d, %0d taps, edge select %0d)", $$realtime / 1e6, `LTSM.io_currentState,
            1 << `CLK_TILE.TxClkDiv, $$countones(`CLK_TILE.PhaseSel), `CLK_TILE.ClkGateEdgeSel);
  if (`LTSM.io_currentState == 5'h18) begin
$onError
  end
end
// REPAIRMB's point test, as the requester gets it: 1 passes
always @(posedge `LTSM.clock)
  if ($req.io_txPtTestReqInterfaceIo_ptTestResults_valid)
    $$display("  %0.3f us: point test results, lanes 15..0: %b", $$realtime / 1e6, {$bits});
"""
  }

  /** `setup_ucie_digital_repairclk`: the generated `setup_ucie_digital` with
    * MBINIT.REPAIRCLK not bypassed, for `repairClk`.
    */
  def withRepairClk(run: ResetClockingRun): String =
    if (!run.repairClk) ""
    else {
      val bypass = "`WRITE_UCIE(regDrv, `UCIE_REPAIR_CLK_BYPASS, 64'h1);"
      val gen =
        new Codegen(new SystemVerilogFormatter).formatSetupUcieDigitalFn()
      require(gen.contains(bypass))
      gen
        .replace(bypass, "`WRITE_UCIE(regDrv, `UCIE_REPAIR_CLK_BYPASS, 64'h0);")
        .replace(
          "task setup_ucie_digital(",
          "task setup_ucie_digital_repairclk("
        )
    }

  def body(run: ResetClockingRun): String = {
    val setup =
      if (run.repairClk) "setup_ucie_digital_repairclk();"
      else "setup_ucie_digital();"
    val after =
      if (run.expectUp)
        """  check_data_sampling();
  check_burst_starts();"""
      else "  $fatal(1, \"the link came up\");"
    s"""
begin : reset_clocking
  reg [63:0] v;
  longint t0;
  // Edge select before the delay, as the guide's section 1.4 has it
  `WRITE_UCIE(regDrv, `CLK_GATE_EDGE_SEL, 64'd${run.edgeSel});
  set_global_delay(64'd${run.taps});
  t0 = $$time;
  $setup
  $$display("== link up %0d ns after setup_ucie_digital started", ($$time - t0) / 1000);
  for (int i = 0; i < 8; i++) `WRITE(mbDrv, 64'h8 * i, 64'h1234_0000_0000_0000 + i);
  for (int i = 0; i < 8; i++) begin
    `READ(mbDrv, 64'h8 * i, v);
    if (v !== 64'h1234_0000_0000_0000 + i) $$fatal(1, "read back %h from word %0d", v, i);
  end
$after
end
""".trim
  }
}

/** The bring-up guide's step 12 on one die, its TX looped to its own RX: plain
  * `setup_ucie_digital` at the reset clocking, with and without the PSIJ
  * tracker on RX data lane 4. Then the same with the global delay 4 taps under
  * the centred one, where edge select 1 no longer makes the forwarded clock
  * lead (step 5): every MBINIT burst loses its first two UI and REPAIRMB fails.
  * That one runs MBINIT.REPAIRCLK, which the generated bring-up bypasses.
  * Whether REPAIRMB's point test sees the lost UIs depends on the RX word
  * boundary: bypassed, at the one `align_rx_words` measures (or a UI before it)
  * the link trained with every burst still two UI short, and at each other one
  * tried (`rxUiDelay` moved 1 to 30 UI) REPAIRMB failed. With REPAIRCLK run it
  * fails, presumably because its clock switch leaves the boundary elsewhere.
  */
class ControllerResetClockingSpec extends AnyFunSpec {
  private def simulate(run: ResetClockingRun): Unit = {
    implicit val p = Parameters.empty
    val workDir = Utils.buildRoot / s"ControllerResetClocking_${run.name}"
    val probe = workDir / "probe.tcl"
    os.makeDir.all(workDir)
    os.write.over(probe, "run 1000e6\n")
    Utils.simulate(
      new SimTop(new ControllerResetClockingTestDriver(run), psij = run.psij),
      Utils.writeXrunSimScriptWith(probe),
      workDir
    )
  }

  describe("Plain setup_ucie_digital at the reset clocking") {
    it("should train a loopback link using Xcelium") {
      simulate(ResetClockingRun("loopback"))
    }
    it("should train a loopback link with the PSIJ tracker using Xcelium") {
      simulate(ResetClockingRun("psij", psij = true))
    }
    it(
      "should fail REPAIRMB with the forwarded clock trailing each MBINIT burst, REPAIRCLK run, using Xcelium"
    ) {
      simulate(
        ResetClockingRun(
          "trailing",
          taps = 30,
          expectUp = false,
          repairClk = true
        )
      )
    }
  }
}

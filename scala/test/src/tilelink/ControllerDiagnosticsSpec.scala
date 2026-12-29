package edu.berkeley.cs.uciedigital.tilelink

import org.scalatest.funspec.AnyFunSpec
import org.chipsalliance.cde.config.Parameters
import edu.berkeley.cs.uciedigital.Utils
import edu.berkeley.cs.uciedigital.phy.macros.DccMode

/** PhyTest's diagnostics on a link the UCIe controller owns, in loopback: the
  * RX monitor's capture of the controller's words, the track counters, the RX
  * delay and vref trims moved under traffic, continuous DCC calibration while
  * traffic flows, and a UCIe reset from a second agent followed by a second
  * bring-up. These are what the lab reaches for first on a link that trained
  * but errors, and none had run with the controller selected.
  */
class ControllerDiagnosticsTestDriver extends SVTestDriver {
  override def timeoutCycles: Int = 1500000
  override def dumpWaves: Boolean = false

  setStimulus(
    "ControllerDiagnosticsTestDriver",
    ControllerDiagnosticsTestDriver.body,
    moduleItems = ControllerDiagnosticsTestDriver.items + "\n" +
      RepairSampleCheck.items(
        Seq(
          ("P clock", "SimTop.harness.ucieTL.phy", RepairSampleCheck.clkPTile),
          ("track", "SimTop.harness.ucieTL.phy", RepairSampleCheck.trackTile)
        ),
        20.0
      ) + "\n" +
      DataSampleCheck.items(
        Seq(
          ("valid", "SimTop.harness.ucieTL.phy", DataSampleCheck.validTile),
          ("data 0", "SimTop.harness.ucieTL.phy", DataSampleCheck.data0Tile)
        ),
        20.0
      )
  )
}

object ControllerDiagnosticsTestDriver {

  /** TX tiles that calibrate and track while the link carries traffic: data
    * lanes 0 and 1 and the P forwarded-clock lane, each with its own
    * controller, from code 0.
    */
  val dccTxLanes: Seq[DccRegsTestDriver.Lane] = {
    import edu.berkeley.cs.uciedigital.phy.Phy
    val numLanes = UcieTLParams().numLanes
    Seq(0, 1, Phy.clkPLane(numLanes)).map(i =>
      DccRegsTestDriver.Lane(
        true,
        i,
        s"SimTop.harness.ucieTL.phy.${Phy.laneName("tx", i, numLanes)}",
        0
      )
    )
  }

  /** Rising edges of each `dccTxLanes` controller's comparator clock while it
    * tracks: a tracking round has run.
    */
  val dccRoundItems: String =
    s"integer dcc_round_edges [${dccTxLanes.size}];\n" +
      s"initial for (int k = 0; k < ${dccTxLanes.size}; k++) dcc_round_edges[k] = 0;\n" +
      dccTxLanes.zipWithIndex
        .map { case (l, k) =>
          s"always @(posedge ${l.tile}.dccCal.cmp_clk) if (${l.tile}.dccCal.tracking) " +
            s"dcc_round_edges[$k] = dcc_round_edges[$k] + 1;"
        }
        .mkString("", "\n", "\n")

  val items: String = dccRoundItems + """
`define LTSM SimTop.harness.ucieTL.controller.ucieDigital_logicalPhy.ltsm
// link_status's bit in LinkStatus: `Codegen.linkStatusLinkUpBit`.
localparam int LINK_UP_BIT = 15;

// DVSEC LinkStatus, the upper half of the 8-byte pair that starts at
// LinkControl; a 64-bit access at its own address is misaligned.
task automatic link_status(output reg [31:0] s);
  reg [63:0] lc;
  `READ_UCIE(regDrv, `RAW_FORMAT_ENABLE, lc);
  s = lc[63:32];
endtask

// The controller's rate, from the clock register block, and the tile on
// the 16 GT/s entry: undivided, with its phase.
`define CLK_TILE SimTop.harness.ucieTL.phy.clkTile
task automatic expect_16gts(input string when);
  reg [63:0] code;
  `READ_UCIE(regDrv, `FREQ_SEL_OBSERVED, code);
  $display("  rate code %0d, tile /%0d phase %0d %0d taps edge %0d %s", code, 1 << `CLK_TILE.TxClkDiv,
           `CLK_TILE.TxClkPhase, $countones(`CLK_TILE.PhaseSel), `CLK_TILE.ClkGateEdgeSel, when);
  if (code != 3 || `CLK_TILE.TxClkDiv != 0 || $countones(`CLK_TILE.PhaseSel) != """ + Codegen.digitalGlobalDelayTaps + """)
    $fatal(1, "not at 16 GT/s %s", when);
endtask

task automatic expect_up(input string when);
  reg [31:0] s;
  link_status(s);
  if (!s[LINK_UP_BIT])
    $fatal(1, "link not up %s: LinkStatus %h, LTSM 0x%0h", when, s, `LTSM.io_currentState);
endtask

// TileLink traffic over the loopback link: `n` words written through the
// link into this die's own RAM and read back.
task automatic traffic(input int n, input [63:0] tag);
  reg [63:0] r;
  realtime t0;
  for (int i = 0; i < n; i++) `WRITE(mbDrv, 64'h8 * i, tag + i);
  for (int i = 0; i < n; i++) begin
    t0 = $realtime;
    `READ(mbDrv, 64'h8 * i, r);
    if (i == 0) $display("  read round trip %0.1f ns", ($realtime - t0) / 1000.0);
    if (r !== tag + i) $fatal(1, "read back %h from word %0d, wanted %h", r, i, tag + i);
  end
endtask
"""

  val body: String = s"""
begin : controller_diagnostics
  reg [63:0] v, w, ones, zeros, even;
  integer fails;
  longint t0;
  fails = 0;

  // The clocking as software sets it on silicon: the 8 GHz bypass clock
  // into the rate table, divided by 4 for 4 GT/s (where MBINIT runs) and
  // undivided for 16 GT/s, each entry with the guide's phase for its rate,
  // and the table in charge. The 4 GT/s phase puts the samples a quarter UI
  // from the data edges, clear in either half of the divide-by-4
  // uncertainty (see `SampleCheck`). Then the bring-up asks for 16 GT/s with the
  // hardware tuner allowed there, so MBINIT runs at 4 GT/s and the rest at
  // 16 GT/s. The clock register block keeps all of it across the UCIe reset
  // below.
  `WRITE_UCIE(regDrv, `CLK_PHASE_FROM_TABLE, 64'h1);
  set_rate_cfg_with_phase(64'd0, 64'd3, 64'd2, 64'd0, 64'd0, 64'd25, 64'd1);
  set_rate_cfg_with_phase(64'd3, 64'd3, 64'd0, 64'd0, 64'd0,
                          64'd${Codegen.digitalGlobalDelayTaps}, 64'd${Codegen.digitalClkGateEdgeSel});
  set_freq_sel_auto(64'd1);
  t0 = $$time;
  setup_ucie_digital_at_rate(64'd3);
  $$display("== link up %0d ns after setup_ucie_digital_at_rate started", ($$time - t0) / 1000);
  expect_up("after setup_ucie_digital_at_rate");
  expect_16gts("after setup_ucie_digital_at_rate");
  traffic(8, 64'h1111_0000_0000_0000);

  // 1. The RX monitor: PhyTest's RX FSM runs on the controller's words and
  // captures them, framed on the Valid Lane.
  $$display("== RX monitor");
  `WRITE_UCIE(regDrv, `RX_MONITOR, 64'h1);
  `WRITE_UCIE(regDrv, `RX_DATA_MODE, `DATA_MODE_FINITE);
  `WRITE_UCIE(regDrv, `RX_PACKETS_TO_RECEIVE, 64'd64);
  `WRITE_UCIE(regDrv, `RX_CAPTURE_START, 64'h0);
  `WRITE_UCIE(regDrv, `RX_FSM_RST, 64'h1);
  traffic(8, 64'h2222_0000_0000_0000);
  `READ_UCIE(regDrv, `RX_PACKETS_RECEIVED, v);
  $$display("  the monitor captured %0d packets of the controller's traffic", v);
  if (v == 0) begin
    $$display("FAIL: the monitor saw no packets");
    fails = fails + 1;
  end
  `WRITE_UCIE(regDrv, `RX_DATA_LANE, `TRAIN_VALID_LANE);
  w = 64'h0;
  for (int ofs = 0; ofs < 4; ofs++) begin
    `WRITE_UCIE(regDrv, `RX_DATA_OFFSET, ofs);
    `READ_UCIE(regDrv, `RX_DATA_CHUNK, v);
    $$display("  captured Valid Lane word %0d: %h", ofs, v[31:0]);
    w = w | v[31:0];
  end
  if (w == 64'h0) begin
    $$display("FAIL: the captured Valid Lane words are all zero");
    fails = fails + 1;
  end
  `WRITE_UCIE(regDrv, `RX_MONITOR, 64'h0);
  `WRITE_UCIE(regDrv, `RX_FSM_RST, 64'h1);
  expect_up("after the monitor run");

  // 2. The track counters, on the raw words whatever owns the mainband.
  $$display("== track counters");
  `WRITE_UCIE(regDrv, `TRACK_CNT_RST, 64'h1);
  traffic(8, 64'h3333_0000_0000_0000);
  `WRITE_UCIE(regDrv, `TRACK_CNT_HOLD, 64'h1);
  `READ_UCIE(regDrv, `TRACK_ONES, ones);
  `READ_UCIE(regDrv, `TRACK_ZEROS, zeros);
  `READ_UCIE(regDrv, `TRACK_ONES_EVEN, even);
  `WRITE_UCIE(regDrv, `TRACK_CNT_HOLD, 64'h0);
  $$display("  track ones %0d (even UIs %0d), zeros %0d", ones, even, zeros);
  if (ones + zeros == 0) begin
    $$display("FAIL: the track counters counted nothing");
    fails = fails + 1;
  end

  // 3. The RX trims moved on the live link: a few taps of lane delay, then
  // the vref code nudged and put back.
  $$display("== RX trims on the live link");
  for (int l = 0; l < `TRAIN_DATA_LANES; l++) set_rx_delay(l, 64'd8);
  traffic(8, 64'h4444_0000_0000_0000);
  expect_up("after moving every data lane's delay trim 8 taps");
  for (int l = 0; l < `TRAIN_DATA_LANES; l++) begin
    `READ_UCIE(regDrv, `RXCTL + l * `RXCTL_WIDTH + `RXCTL_VREF_OFS, v);
    set_rx_vref(l, v + 64'd4);
  end
  traffic(8, 64'h5555_0000_0000_0000);
  expect_up("after nudging every data lane's vref");
  for (int l = 0; l < `TRAIN_DATA_LANES; l++) begin
    `READ_UCIE(regDrv, `RXCTL + l * `RXCTL_WIDTH + `RXCTL_VREF_OFS, v);
    set_rx_vref(l, v - 64'd4);
    set_rx_delay(l, 64'd0);
  end
  traffic(8, 64'h6666_0000_0000_0000);
  expect_up("with the trims back");

  // 4. Continuous DCC calibration of the TX tiles while traffic flows: each
  // lane's own controller calibrates, then tracks, and the traffic runs until
  // each has run a tracking round.
  $$display("== continuous DCC calibration under traffic");
${dccTxLanes.map(_.write(DccMode.TrackGated)).mkString("\n")}
  begin
    int round;
    bit all;
    round = 0;
    do begin
      traffic(16, 64'h7777_0000_0000_0000 + (round << 32));
      round++;
      all = 1;
      for (int k = 0; k < ${dccTxLanes.size}; k++) if (dcc_round_edges[k] == 0) all = 0;
    end while (!all && round < 60);
    if (!all) $$fatal(1, "a lane ran no tracking round in %0d rounds of traffic", round);
    $$display("  every lane ran a tracking round by %0d rounds of traffic", round);
  end
${dccTxLanes
      .map(l =>
        s"""${l.readStatus}
  $$display("  DCC ${l.name}: code %0d, calibrating %0d, tracking %0d, after the traffic",
            $$signed(v[`DCC_STATUS_CODE_LSB +: 8]), v[`DCC_STATUS_CALIBRATING_LSB], v[`DCC_STATUS_TRACKING_LSB]);"""
      )
      .mkString("\n")}
  expect_up("with DCC calibrating continuously");
${dccTxLanes.map(_.write(DccMode.Bypass)).mkString("\n")}
  #20000;
  traffic(8, 64'h8888_0000_0000_0000);
  expect_up("after DCC back to bypass");

  // 5. A UCIe reset from a second agent, then the bring-up again. The reset
  // leaves the clocking as set; the controller comes back in reset with
  // PhyTest's registers at their defaults.
  $$display("== reset_ucie, then a second setup_ucie_digital_at_rate");
  reset_ucie();
  t0 = $$time;
  setup_ucie_digital_at_rate(64'd3);
  $$display("== link up again %0d ns after the second bring-up started", ($$time - t0) / 1000);
  expect_up("after a UCIe reset and a second bring-up");
  expect_16gts("after a UCIe reset and a second bring-up");
  traffic(8, 64'h9999_0000_0000_0000);

  // 6. The bring-up once more on the live link, with no reset. It must restart
  // the controller itself: one left running would keep the link up, and the
  // bring-up would return at once on the old training.
  $$display("== a third setup_ucie_digital_at_rate on the live link");
  t0 = $$time;
  fork
    setup_ucie_digital_at_rate(64'd3);
    begin
      wait (`LTSM.io_currentState == 0);
      $$display("  the controller restarted %0d ns after the bring-up started", ($$time - t0) / 1000);
    end
  join
  $$display("== link up again %0d ns after the third bring-up started", ($$time - t0) / 1000);
  expect_up("after a bring-up on the live link");
  expect_16gts("after a bring-up on the live link");
  traffic(8, 64'haaaa_0000_0000_0000);

  check_repair_sampling();
  check_data_sampling();
  if (fails != 0) $$fatal(1, "%0d diagnostics checks failed", fails);
end
""".trim
}

class ControllerDiagnosticsSpec extends AnyFunSpec {
  describe("PhyTest diagnostics under the UCIe controller") {
    it(
      "should capture, count, trim, calibrate and reset a loopback link the controller owns using Xcelium"
    ) {
      implicit val p = Parameters.empty
      val workDir = Utils.buildRoot / "ControllerDiagnostics_loopback"
      val probe = workDir / "probe.tcl"
      os.makeDir.all(workDir)
      // Two bring-ups and the traffic between them outrun the default
      // probe script's 200 us.
      os.write.over(
        probe,
        """database -open waves -into waves.shm -default
          |probe -create -database waves -all -depth all
          |run 3000e6
          |""".stripMargin
      )
      Utils.simulate(
        new SimTop(new ControllerDiagnosticsTestDriver),
        Utils.writeXrunSimScriptWith(probe),
        workDir
      )
    }
  }
}

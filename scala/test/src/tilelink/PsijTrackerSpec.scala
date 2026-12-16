package edu.berkeley.cs.uciedigital.tilelink

import org.chipsalliance.cde.config.Parameters
import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.Utils

/** The PSIJ tracker through the registers, on a link with it on RX data lane 4
  * (`SimTop` with `psij`), its TX looped back onto its RX.
  *
  * The tracker's model has no delays, so its closed loop does not track: it
  * only runs the code to a rail. So this checks that each control reaches the
  * tracker and each status comes back, and that the lane's delay line takes the
  * code, not how well the loop tracks:
  *
  *   - After the UCIe reset, with no RX clock yet, the code holds at 16: the
  *     lane's delay line is on 16 taps while every other lane's is on 0.
  *   - With the RX clock running and the loop open, the code is the number of
  *     ones in the lane's `Dctrl`, up to 31, and the delay line takes as many
  *     taps. Its neighbours' lines don't move.
  *   - The raw override's code (`psijCodeRaw`) replaces the count.
  *   - `psijTrackerRst` holds the code at 16, and releases it with the RX clock
  *     stopped, as the register's notes say.
  *   - With the loop closed, the code moves the way `psijTrackerEarly` and
  *     `psijTrackerEarlyInvert` say (up when they differ), and gain 0 holds it.
  *     The gain and sign change with the loop open.
  */
class PsijTrackerTestDriver extends SVTestDriver {
  override def dumpWaves: Boolean = false
  setStimulus(
    "PsijTrackerTestDriver",
    """
begin : psij_tracker
  reg [63:0] v;
  reg [63:0] early;

  `WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);
  #20000;
  expect_code("after the UCIe reset, no RX clock", 16);

  setup_ucie();
  settle();
  expect_code("loop open, Dctrl 0", 0);
  foreach (taps_list[i]) begin
    set_rx_delay(4, taps_list[i]);
    settle();
    expect_code($sformatf("Dctrl %0d taps", taps_list[i]),
                taps_list[i] > 31 ? 31 : taps_list[i]);
  end
  // Any ones count, not only a thermometer
  write_rxctl(4, `RXCTL_DCTRL_OFS, 64'h80000101);
  settle();
  expect_code("Dctrl 80000101", 3);

  // The raw override's code in place of the count
  `WRITE_UCIE(regDrv, `PSIJ_CODE_RAW, 64'd21);
  `WRITE_UCIE(regDrv, `PSIJ_RAW_SEL, 64'h2);
  settle();
  expect_code("raw code 21", 21);
  `WRITE_UCIE(regDrv, `PSIJ_RAW_SEL, 64'h0);
  settle();
  expect_code("raw override off", 3);

  // Held at 16 in reset, released with the RX clock stopped
  `WRITE_UCIE(regDrv, `PSIJ_TRACKER_RST, 64'h1);
  settle();
  expect_code("psijTrackerRst", 16);
  set_rx_clk_en(0);
  `WRITE_UCIE(regDrv, `PSIJ_TRACKER_RST, 64'h0);
  set_rx_clk_en(1);
  settle();
  expect_code("psijTrackerRst released", 3);

  // Closed loop from 16: up when early and the sign differ, by the gain
  set_rx_delay(4, 16);
  settle();
  expect_code("loop open at 16", 16);
  `READ_UCIE(regDrv, `PSIJ_TRACKER_EARLY, early);
  $display("psij: early %0d", early[0]);
  for (int inv = 0; inv < 2; inv++) begin
    `WRITE_UCIE(regDrv, `PSIJ_TRACKER_EARLY_INVERT, inv);
    `WRITE_UCIE(regDrv, `PSIJ_TRACKER_AUTO_EN, 64'h1);
    settle();
    expect_code($sformatf("loop closed, sign %0d", inv), (early[0] ^ inv) ? 31 : 0);
    `WRITE_UCIE(regDrv, `PSIJ_TRACKER_AUTO_EN, 64'h0);
    settle();
    expect_code("loop opened", 16);
  end
  `WRITE_UCIE(regDrv, `PSIJ_TRACKER_EARLY_INVERT, 64'h0);
  `WRITE_UCIE(regDrv, `PSIJ_TRACKER_GAIN, 64'h0);
  `WRITE_UCIE(regDrv, `PSIJ_TRACKER_AUTO_EN, 64'h1);
  settle();
  expect_code("loop closed, gain 0", 16);
  `WRITE_UCIE(regDrv, `PSIJ_TRACKER_AUTO_EN, 64'h0);

  $display("TEST PASSED");
end
    """.trim,
    moduleItems = PsijTrackerTestDriver.items
  )
}

object PsijTrackerTestDriver {
  private val phy = "SimTop.harness.ucieTL.phy"

  def items: String =
    s"""
// Tap counts written to lane 4's `Dctrl`; 32 is past the tracker's top code.
int taps_list[] = '{1, 7, 16, 31, 32};

// Every update the tracker makes for several register reads: its reference is
// the RX clock divided by 16.
task automatic settle();
  #2000000;
endtask

// The tracker's code as read, the code it puts on the lane's delay line, and
// both neighbours' lines (0 taps), against `want`.
task automatic expect_code(input string what, input int want);
  reg [63:0] v;
  int line, n3, n5;
  `READ_UCIE(regDrv, `PSIJ_TRACKER_CODE, v);
  line = $$countones($phy.rxdata4.verilogBlackBox.lane.Dctrl);
  n3 = $$countones($phy.rxdata3.verilogBlackBox.Dctrl);
  n5 = $$countones($phy.rxdata5.verilogBlackBox.Dctrl);
  $$display("psij: %s: code %0d, delay line %0d taps", what, v, line);
  if (v != want || line != want || n3 != 0 || n5 != 0)
    $$fatal(1, "psij: %s: code %0d, delay line %0d taps, lanes 3 and 5 on %0d and %0d, want %0d and 0",
            what, v, line, n3, n5, want);
endtask
"""
}

class PsijTrackerSpec extends AnyFunSpec {
  describe("The PSIJ tracker under the registers") {
    it(
      "should take its lane's Dctrl count or the raw code, hold 16 in reset, and follow its sign and gain closed loop, using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new PsijTrackerTestDriver, psij = true),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "PsijTracker_should_take_its_lanes_Dctrl_count_using_Xcelium"
      )
    }
  }
}

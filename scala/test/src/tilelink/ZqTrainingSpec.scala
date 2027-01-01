package edu.berkeley.cs.uciedigital.tilelink

import org.scalatest.funspec.AnyFunSpec
import org.chipsalliance.cde.config.Parameters
import edu.berkeley.cs.uciedigital.Utils
import edu.berkeley.cs.uciedigital.phy.Phy

/** Training at the ZQ calibration codes: the codes go to the generated
  * bring-up's `_zq` variant, which writes them before the controller leaves
  * reset, so the link trains at the drive and termination it will run at.
  */
object ZqTraining {

  /** Codes a fitted resistor gives on the ZQ model at its nominal values: 54 of
    * 63 termination units, six driver segments each way.
    */
  val codes: (Int, Int, Int) = (54, 0x3f, 0x3f)

  /** A monitor of every TX driver and RX termination of both dies, sampled
    * every 2 ns from the first LTSM leaving RESET to the end: a driver is off
    * or at the codes, a termination unterminated or at the code, or the sample
    * counts against the codes. `zq_report(1)` requires none of those, the codes
    * on a driven, terminated lane at 16 GT/s, and every RX lane terminated at
    * 16 GT/s; `zq_report(0)` requires training to have run at something else.
    */
  def monitor(numLanes: Int, codes: (Int, Int, Int)): String = {
    val (r, p, n) = codes
    def phy(d: String) = s"TwoDieSimTop.harness.die${d}_ucieTL.phy"
    val tx =
      (0 until Phy.numTxLanes(numLanes)).map(Phy.laneName("tx", _, numLanes))
    val rx = (0 until Phy.numRxDataLanes(numLanes))
      .map(l => Phy.laneName("rx", l, numLanes) -> ".verilogBlackBox.RES_ON") ++
      Seq("rxClkP" -> ".verilogBlackBox.RES_ON", "rxClkN" -> ".RES_ON")
    val checks = Seq("A", "B").map { d =>
      (tx.map { t =>
        val bb = s"${phy(d)}.$t.verilogBlackBox"
        s"""  zq_tx("$d $t", $bb.ENP, $bb.ENN);"""
      } ++ rx.map { case (t, pin) =>
        s"""  zq_rx("$d $t", ${phy(d)}.$t$pin);"""
      }).mkString("\n")
    }
    s"""
// Every TX driver and RX termination of both dies, from the first LTSM out
// of RESET: off or at the ZQ codes, else it counts in `zq_other`
bit zq_on = 1'b0;
bit zq_tx_hit, zq_rx_hit, zq_rx_off;
integer zq_samples = 0, zq_other = 0, zq_tx_codes = 0, zq_rx_codes = 0, zq_fast = 0, zq_fast_off = 0;
always @(`LTSM_A.io_currentState or `LTSM_B.io_currentState)
  // Start values before the reset don't count as a state
  if (!`LTSM_A.reset && `LTSM_A.io_currentState != 5'h00 ||
      !`LTSM_B.reset && `LTSM_B.io_currentState != 5'h00) zq_on = 1'b1;
task automatic zq_tx(input string name, input [8:0] enp, input [8:0] enn);
  if (enp == 9'd$p && enn == 9'd$n) zq_tx_hit = 1'b1;
  else if (enp != 9'd0 || enn != 9'd0) begin
    if (zq_other < 8) $$display("  ZQ: %s driver ENP %b ENN %b at %0t", name, enp, enn, $$realtime);
    zq_other++;
  end
endtask
task automatic zq_rx(input string name, input [5:0] res_on);
  if (res_on == 6'd$r) zq_rx_hit = 1'b1;
  else if (res_on == 6'd0) begin
    if (!zq_rx_off && zq_fast_off < 4 && `TILE_A.TxClkDiv == 0 && `TILE_B.TxClkDiv == 0)
      $$display("  ZQ: %s unterminated at 16 GT/s at %0t", name, $$realtime);
    zq_rx_off = 1'b1;
  end else begin
    if (zq_other < 8) $$display("  ZQ: %s termination RES_ON %0d at %0t", name, res_on, $$realtime);
    zq_other++;
  end
endtask
task automatic zq_sample();
  zq_tx_hit = 1'b0;
  zq_rx_hit = 1'b0;
  zq_rx_off = 1'b0;
${checks.mkString("\n")}
  zq_samples++;
  if (zq_tx_hit) zq_tx_codes++;
  if (zq_rx_hit) zq_rx_codes++;
  // 16 GT/s: both tiles undivided
  if (`TILE_A.TxClkDiv == 0 && `TILE_B.TxClkDiv == 0) begin
    if (zq_tx_hit && zq_rx_hit) zq_fast++;
    if (zq_rx_off) zq_fast_off++;
  end
endtask
initial forever begin
  #2000;
  if (zq_on) zq_sample();
end
task automatic zq_report(input bit at_codes);
  $$display("ZQ: %0d samples; %0d with a driver and %0d with a termination at the codes, %0d of both at 16 GT/s, %0d at 16 GT/s with a lane unterminated; %0d lane samples at neither 0 nor the codes",
            zq_samples, zq_tx_codes, zq_rx_codes, zq_fast, zq_fast_off, zq_other);
  if (at_codes) begin
    if (zq_other != 0)
      $$fatal(1, "ZQ: a lane ran at neither the codes nor off while the controller had it");
    if (zq_tx_codes == 0 || zq_rx_codes == 0 || zq_fast == 0)
      $$fatal(1, "ZQ: the codes were never on a driven, terminated lane at 16 GT/s");
    if (zq_fast_off != 0)
      $$fatal(1, "ZQ: an RX lane was unterminated at 16 GT/s");
  end else begin
    if (zq_other == 0) $$fatal(1, "ZQ: training never ran at anything but the codes");
    // Once the link is up, `zq_apply` reaches the drivers; the controller's
    // termination follows the rate table only with `rxTermFromRateTable`
    zq_sample();
    if (!zq_tx_hit) $$fatal(1, "ZQ: zq_apply left no driver at the codes");
    $$display("ZQ: after zq_apply, a termination at the code: %0d", zq_rx_hit);
  end
endtask
"""
  }
}

/** One die, its link still in the UCIe reset, as software finds it before any
  * setup: the calibration runs on the chip clock alone, finds codes a fitted
  * resistor gives, and leaves the reset as it was.
  */
class ZqCalInResetTestDriver extends SVTestDriver {
  override def desiredName = "ZqCalInResetTestDriver"

  setStimulus(
    desiredName,
    s"""
begin : zq
  reg [63:0] done, sat, res_on, enp, enn, rst;
  `READ_UCIE(regDrv, `UCIE_RST, rst);
  if (rst != 64'd1) $$fatal(1, "the link is not in the UCIe reset out of chip reset");
  zq_calibrate(done, sat, res_on, enp, enn);
  $$display("ZQ in the UCIe reset: done %0d, sat %b, RES_ON %0d, ENP %h, ENN %h",
            done, sat[2:0], res_on, enp, enn);
  if (done != 64'd1 || sat != 64'd0 || zq_bad_steps(sat, res_on, enp, enn) != 64'd0)
    $$fatal(1, "the calibration in the UCIe reset gave no usable codes");
  `READ_UCIE(regDrv, `UCIE_RST, rst);
  if (rst != 64'd1) $$fatal(1, "the calibration released the UCIe reset");
end
          """.trim
  )
}

class ZqTrainingSpec extends AnyFunSpec {
  private val numLanes = UcieTLParams().numLanes

  describe("ZQ calibration codes in training") {
    it(
      "should calibrate with the link still in the UCIe reset, before any setup, using Xcelium"
    ) {
      implicit val p = Parameters.empty
      Utils.simulate(
        new SimTop(new ZqCalInResetTestDriver),
        Utils.writeXrunSimScript,
        Utils.buildRoot / "UcieTL_should_calibrate_ZQ_in_the_UCIe_reset_using_Xcelium"
      )
    }

    it(
      "should drive and terminate every lane at the codes from the LTSM leaving RESET through the rate change, with setup_ucie_digital_at_rate_zq on both dies, using Xcelium"
    ) {
      ControllerTwoDieSpec.simulate(
        TwoDieBringup(
          "zq_codes_through_training",
          generated = true,
          zqCodes = Some(ZqTraining.codes),
          extraTopItems = ZqTraining.monitor(numLanes, ZqTraining.codes),
          atEnd = "  zq_report(1'b1);\n"
        )
      )
    }

    // The software trainer's bring-up, as a chip's software runs it: PLL8
    // and PLL12 clocking, 16 GT/s
    it(
      "should drive and terminate every lane at the codes through software training to 16 GT/s, with setup_ucie_digital_sw_trained_zq on both dies, using Xcelium"
    ) {
      ControllerTwoDieSpec.simulate(
        TwoDieBringup(
          "zq_codes_through_software_training",
          swTrainRate = Some(3),
          zqCodes = Some(ZqTraining.codes),
          extraTopItems = ZqTraining.monitor(numLanes, ZqTraining.codes),
          atEnd = "  zq_report(1'b1);\n"
        )
      )
    }

    // The guide's procedure before the `_zq` variants: the plain bring-up,
    // which trains at every segment and every leg, then `zq_apply`
    it(
      "should train at full strength with the plain bring-up, zq_apply after it reaching the drivers only once the link is up, using Xcelium"
    ) {
      ControllerTwoDieSpec.simulate(
        TwoDieBringup(
          "zq_codes_after_training",
          generated = true,
          zqCodes = Some(ZqTraining.codes),
          zqApplyAfter = true,
          extraTopItems = ZqTraining.monitor(numLanes, ZqTraining.codes),
          atEnd = "  zq_report(1'b0);\n"
        )
      )
    }
  }
}

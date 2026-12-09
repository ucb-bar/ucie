/*
  Wraps MainbandTxController for the checker. The RDI ports use the spec's
  signal names, and the lane and control ports keep their RTL names in snake
  case.
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.logphy.{AfeParams, MainbandTxController}
import edu.berkeley.cs.uciedigital.rdi.RdiParams

class MainbandTxView(afe: AfeParams, rdi: RdiParams) extends RawModule {
  override def desiredName = "MainbandTxView"

  val nLanes = afe.mbLanes
  val ser = afe.mbSerializerRatio

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  val lp_irdy = IO(Input(Bool()))
  val lp_valid = IO(Input(Bool()))
  val lp_data = IO(Input(UInt((rdi.nBytes * 8).W)))
  val pl_trdy = IO(Output(Bool()))

  // Lane words are packed with lane 0 in the low bits, SER_RATIO bits each
  val lanes_valid = IO(Output(Bool()))
  val lanes_ready = IO(Input(Bool()))
  val lane_data = IO(Output(UInt((nLanes * ser).W)))
  val lane_vld = IO(Output(UInt(ser.W)))
  val lane_clkp = IO(Output(UInt(ser.W)))
  val lane_clkn = IO(Output(UInt(ser.W)))
  val lane_trk = IO(Output(UInt(ser.W)))

  val clear = IO(Input(Bool()))
  val local_tx_functional_lanes = IO(Input(UInt(3.W)))
  val negotiated_by8 = IO(Input(Bool()))
  val tx_track_pattern = IO(Input(Bool()))
  val tx_track_level = IO(Input(Bool()))
  val quarter_rate = IO(Input(Bool()))
  val stuck_at_lane_mask = IO(Input(UInt(nLanes.W)))

  val mainband_active = IO(Input(Bool()))
  val lane_reversal = IO(Input(Bool()))
  val lfsr = IO(Input(UInt((nLanes * ser).W)))
  val pattern_selected = IO(Input(Bool()))
  val pattern_data = IO(Input(UInt((nLanes * ser).W)))
  val park_active = IO(Input(Bool()))
  val park_level = IO(Input(UInt(nLanes.W)))
  val tx_last_bit = IO(Output(UInt(nLanes.W)))

  // The real design resets this block asynchronously
  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new MainbandTxController(afe, rdi))
  }

  dut.io.rdi.lpIrdy := lp_irdy
  dut.io.rdi.lpValid := lp_valid
  dut.io.rdi.lpData := lp_data
  pl_trdy := dut.io.rdi.plTrdy

  lanes_valid := dut.io.lanes.valid
  dut.io.lanes.ready := lanes_ready
  lane_data := dut.io.lanes.bits.data.asUInt
  lane_vld := dut.io.lanes.bits.valid
  lane_clkp := dut.io.lanes.bits.clkP
  lane_clkn := dut.io.lanes.bits.clkN
  lane_trk := dut.io.lanes.bits.trk

  dut.io.ctrl.clear := clear
  dut.io.ctrl.localTxFunctionalLanes := local_tx_functional_lanes
  dut.io.ctrl.negotiatedBy8 := negotiated_by8
  dut.io.ctrl.txTrackPattern := tx_track_pattern
  dut.io.ctrl.txTrackLevel := tx_track_level
  dut.io.ctrl.quarterRate := quarter_rate
  dut.io.ctrl.stuckAtLaneMask := stuck_at_lane_mask

  dut.io.compose.mainbandActive := mainband_active
  dut.io.compose.laneReversal := lane_reversal
  dut.io.compose.lfsr := lfsr.asTypeOf(dut.io.compose.lfsr)
  dut.io.compose.patternSelected := pattern_selected
  dut.io.compose.patternData :=
    pattern_data.asTypeOf(dut.io.compose.patternData)
  dut.io.compose.parkActive := park_active
  dut.io.compose.parkLevel := park_level.asTypeOf(dut.io.compose.parkLevel)
  tx_last_bit := dut.io.compose.txLastBit.asUInt
}

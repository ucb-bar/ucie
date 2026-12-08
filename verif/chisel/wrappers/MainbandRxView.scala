/*
  Wraps MainbandRxController for the checker. The RDI ports use the spec's
  signal names, and the lane and control ports keep their RTL names in snake
  case.
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.logphy.{AfeParams, MainbandRxController}
import edu.berkeley.cs.uciedigital.rdi.RdiParams

class MainbandRxView(afe: AfeParams, rdi: RdiParams, asyncHistoryClear: Boolean)
    extends RawModule {
  override def desiredName = "MainbandRxView"

  val nLanes = afe.mbLanes
  val ser = afe.mbSerializerRatio

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  val pl_valid = IO(Output(Bool()))
  val pl_data = IO(Output(UInt((rdi.nBytes * 8).W)))

  // Lane words are packed with lane 0 in the low bits, SER_RATIO bits each
  val lanes_valid = IO(Input(Bool()))
  val lanes_ready = IO(Output(Bool()))
  val lane_data = IO(Input(UInt((nLanes * ser).W)))
  val lane_vld = IO(Input(UInt(ser.W)))

  val clear = IO(Input(Bool()))
  val clear_framing_history = IO(Input(Bool()))
  val local_rx_functional_lanes = IO(Input(UInt(3.W)))
  val valid_framing_error = IO(Output(Bool()))
  val framing_error_event = IO(Output(Bool()))

  // The real design resets this block asynchronously
  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new MainbandRxController(afe, rdi, asyncHistoryClear))
  }

  pl_valid := dut.io.rdi.plValid
  pl_data := dut.io.rdi.plData

  dut.io.lanes.valid := lanes_valid
  lanes_ready := dut.io.lanes.ready
  dut.io.lanes.bits.data := lane_data.asTypeOf(dut.io.lanes.bits.data)
  dut.io.lanes.bits.valid := lane_vld
  // The controller reads only data and valid
  dut.io.lanes.bits.clkP := 0.U
  dut.io.lanes.bits.clkN := 0.U
  dut.io.lanes.bits.trk := 0.U

  dut.io.ctrl.clear := clear
  dut.io.ctrl.clearFramingHistory := clear_framing_history
  dut.io.ctrl.localRxFunctionalLanes := local_rx_functional_lanes
  valid_framing_error := dut.io.ctrl.validFramingError
  framing_error_event := dut.io.ctrl.framingErrorEvent
}

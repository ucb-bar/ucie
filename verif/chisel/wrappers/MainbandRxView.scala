package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.{AfeParams, RdiParams}
import edu.berkeley.cs.uciedigital.logphy.MainbandRxController

/** MainbandRxController with its Data, Valid, RDI and control ports free. */
class MainbandRxView(afe: AfeParams, rdi: RdiParams, asyncHistoryClear: Boolean)
    extends RawModule {
  override def desiredName = "MainbandRxView"

  val nLanes = afe.mbLanes
  val ser = afe.mbSerializerRatio

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  val pl_valid = IO(Output(Bool()))
  val pl_data = IO(Output(UInt((rdi.nBytes * 8).W)))

  // Lane 0 is in the low bits, with SER_RATIO bits for each Lane
  val lanes_valid = IO(Input(Bool()))
  val lanes_ready = IO(Output(Bool()))
  val lane_data = IO(Input(UInt((nLanes * ser).W)))
  val lane_vld = IO(Input(UInt(ser.W)))

  val clear = IO(Input(Bool()))
  val clear_framing_history = IO(Input(Bool()))
  val local_rx_functional_lanes = IO(Input(UInt(3.W)))
  val valid_framing_error = IO(Output(Bool()))
  val framing_error_event = IO(Output(Bool()))

  // Asynchronous, as in the design
  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new MainbandRxController(afe, rdi, asyncHistoryClear))
  }

  pl_valid := dut.io.rdi.plValid
  pl_data := dut.io.rdi.plData

  dut.io.lanes.valid := lanes_valid
  lanes_ready := dut.io.lanes.ready
  dut.io.lanes.bits.data := lane_data.asTypeOf(dut.io.lanes.bits.data)
  dut.io.lanes.bits.valid := lane_vld

  // Controller reads only Data and Valid
  dut.io.lanes.bits.clkP := 0.U
  dut.io.lanes.bits.clkN := 0.U
  dut.io.lanes.bits.trk := 0.U

  dut.io.ctrl.clear := clear
  dut.io.ctrl.clearFramingHistory := clear_framing_history
  dut.io.ctrl.localRxFunctionalLanes := local_rx_functional_lanes
  valid_framing_error := dut.io.ctrl.validFramingError
  framing_error_event := dut.io.ctrl.framingErrorEvent
}

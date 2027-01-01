package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.SidebandParams
import edu.berkeley.cs.uciedigital.logphy.RuntimeRecalResponder
import edu.berkeley.cs.uciedigital.sideband.SidebandTxCount

/** RuntimeRecalResponder with free inputs. `in_active` means that the LTSM is
  * in ACTIVE, and `sideband_up` that the sideband carries packets. Both may
  * change at any time.
  */
class RuntimeRecalView(sb: SidebandParams) extends RawModule {
  override def desiredName = "RuntimeRecalView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val in_active = IO(Input(Bool()))
  val sideband_up = IO(Input(Bool()))
  val tx_count = IO(Input(new SidebandTxCount))
  val recal_in_progress = IO(Output(Bool()))

  // Both lanes receive every word, as in the LTSM
  val rx_valid = IO(Input(Bool()))
  val rx_data = IO(Input(UInt(128.W)))
  val pattern_rx_ready = IO(Output(Bool()))
  val adjust_rx_ready = IO(Output(Bool()))

  val pattern_tx_valid = IO(Output(Bool()))
  val pattern_tx_ready = IO(Input(Bool()))
  val pattern_tx_data = IO(Output(UInt(128.W)))
  val adjust_tx_valid = IO(Output(Bool()))
  val adjust_tx_ready = IO(Input(Bool()))
  val adjust_tx_data = IO(Output(UInt(128.W)))

  withClockAndReset(clk, rst.asAsyncReset) {
    val dut = Module(new RuntimeRecalResponder(sb))
    dut.io.inActive := in_active
    dut.io.sidebandUp := sideband_up
    dut.io.sidebandTxCount := tx_count
    recal_in_progress := dut.io.recalInProgress

    for (lane <- Seq(dut.io.patternSbLaneIo, dut.io.adjustSbLaneIo)) {
      lane.rx.valid := rx_valid
      lane.rx.bits.data := rx_data
    }
    pattern_rx_ready := dut.io.patternSbLaneIo.rx.ready
    adjust_rx_ready := dut.io.adjustSbLaneIo.rx.ready

    pattern_tx_valid := dut.io.patternSbLaneIo.tx.valid
    dut.io.patternSbLaneIo.tx.ready := pattern_tx_ready
    pattern_tx_data := dut.io.patternSbLaneIo.tx.bits.data
    adjust_tx_valid := dut.io.adjustSbLaneIo.tx.valid
    dut.io.adjustSbLaneIo.tx.ready := adjust_tx_ready
    adjust_tx_data := dut.io.adjustSbLaneIo.tx.bits.data
  }
}

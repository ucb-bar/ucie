package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.{SidebandParams, UcieTiming}
import edu.berkeley.cs.uciedigital.logphy.RuntimeRecalRequester
import edu.berkeley.cs.uciedigital.sideband.SidebandTxCount

/** RuntimeRecalRequester with `in_active`, `tarr` and software's control free.
  */
class RuntimeRecalRequesterView(sb: SidebandParams) extends RawModule {
  override def desiredName = "RuntimeRecalRequesterView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val in_active = IO(Input(Bool()))
  val tarr = IO(Input(Bool()))

  val sw_enable = IO(Input(Bool()))
  val sw_start = IO(Input(Bool()))
  val sw_adjust_valid = IO(Input(Bool()))
  val sw_adjust_bits = IO(Input(UInt(9.W)))
  val sw_finish = IO(Input(Bool()))
  val sw_timeout = IO(Input(UInt(UcieTiming.timerWidth.W)))
  val tx_count = IO(Input(new SidebandTxCount))

  val st_busy = IO(Output(Bool()))
  val st_tracking = IO(Output(Bool()))
  val st_adjust_pending = IO(Output(Bool()))
  val st_last_status = IO(Output(UInt(2.W)))
  val st_timed_out = IO(Output(Bool()))
  val pattern_timed_out = IO(Output(Bool()))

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
    val dut = Module(new RuntimeRecalRequester(sb))
    dut.io.inActive := in_active
    dut.io.tarr := tarr
    dut.io.ctrl.enable := sw_enable
    dut.io.ctrl.start := sw_start
    dut.io.ctrl.adjust.valid := sw_adjust_valid
    dut.io.ctrl.adjust.bits := sw_adjust_bits
    dut.io.ctrl.finish := sw_finish
    dut.io.handshakeTimeout := sw_timeout
    dut.io.sidebandTxCount := tx_count
    pattern_timed_out := dut.io.patternTimedOut

    st_busy := dut.io.status.busy
    st_tracking := dut.io.status.tracking
    st_adjust_pending := dut.io.status.adjustPending
    st_last_status := dut.io.status.lastStatus
    st_timed_out := dut.io.status.timedOut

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

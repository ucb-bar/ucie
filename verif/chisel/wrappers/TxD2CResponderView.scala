/*
  The receiving half of the Transmitter-initiated D2C point test. The reader
  and the sideband are ports, and rx_lane_mask is the Receiver width.
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.logphy.{
  AfeParams,
  ComparisonMode,
  PatternSelect,
  TxD2CPointTestResponder
}
import edu.berkeley.cs.uciedigital.sideband.SidebandParams

class TxD2CResponderView(afe: AfeParams, sb: SidebandParams) extends RawModule {
  override def desiredName = "TxD2CResponderView"

  val nLanes = afe.mbLanes
  val msgWidth = sb.sbNodeMsgWidth

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  val start = IO(Input(Bool()))
  val pattern_type = IO(Input(UInt(2.W)))
  val done = IO(Output(Bool()))
  val rx_lane_mask = IO(Input(UInt(nLanes.W)))

  val tx_valid = IO(Output(Bool()))
  val tx_ready = IO(Input(Bool()))
  val tx_data = IO(Output(UInt(msgWidth.W)))
  val rx_valid = IO(Input(Bool()))
  val rx_data = IO(Input(UInt(msgWidth.W)))
  val rx_ready = IO(Output(Bool()))

  val pr_req_valid = IO(Output(Bool()))
  val pr_req_ready = IO(Input(Bool()))
  val pr_req_aggregate = IO(Output(Bool()))
  val pr_done = IO(Output(Bool()))
  val pr_resp_valid = IO(Input(Bool()))
  val pr_resp_ready = IO(Output(Bool()))
  val pr_resp_lanes = IO(Input(UInt(nLanes.W)))
  val pr_resp_aggregate = IO(Input(Bool()))
  val pr_verdict_final = IO(Input(Bool()))

  withClockAndReset(clk, rst.asAsyncReset) {
    val d2c = Module(new TxD2CPointTestResponder(afe, sb))

    d2c.io.start := start
    d2c.io.patternType := pattern_type.asTypeOf(PatternSelect())
    d2c.io.rxLaneMask := rx_lane_mask
    done := d2c.io.done

    tx_valid := d2c.io.sbLaneIo.tx.valid
    tx_data := d2c.io.sbLaneIo.tx.bits.data
    d2c.io.sbLaneIo.tx.ready := tx_ready
    d2c.io.sbLaneIo.rx.valid := rx_valid
    d2c.io.sbLaneIo.rx.bits.data := rx_data
    rx_ready := d2c.io.sbLaneIo.rx.ready

    val pr = d2c.io.patternReaderIo
    pr_req_valid := pr.req.valid
    pr_req_aggregate := pr.req.bits.comparisonMode === ComparisonMode.AGGREGATE
    pr.req.ready := pr_req_ready
    pr_done := pr.done
    pr.resp.valid := pr_resp_valid
    pr_resp_ready := pr.resp.ready
    pr.resp.bits.perLaneStatusBits := pr_resp_lanes.asBools
    pr.resp.bits.aggregateStatus := pr_resp_aggregate
    pr.verdictFinal := pr_verdict_final
  }
}

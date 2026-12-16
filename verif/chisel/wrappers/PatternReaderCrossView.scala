/*
  Both halves of the reader crossing, the host on clk and the device on
  rx_clk. The reader itself is left out, and its side becomes ports the
  checker drives.
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.logphy.{
  AfeParams,
  ComparisonMode,
  PatternReaderCrossDevice,
  PatternReaderCrossHost,
  PatternSelect
}

class PatternReaderCrossView(afe: AfeParams) extends RawModule {
  override def desiredName = "PatternReaderCrossView"

  val nLanes = afe.mbLanes

  val clk = IO(Input(Clock()))
  val rx_clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // Control side. The _in ports are what the state machines compute, and the
  // flops after them make their outputs move only on clk, as theirs do.
  val ltsm_in_reset_in = IO(Input(Bool()))
  val ltsm_in_reset = IO(Output(Bool()))
  val req_valid_in = IO(Input(Bool()))
  val req_valid = IO(Output(Bool()))
  val req_ready = IO(Output(Bool()))
  // CLKREPAIR 0, VALTRAIN 1, PERLANEID 2, LFSR 3
  val req_type_in = IO(Input(UInt(2.W)))
  val req_type = IO(Output(UInt(2.W)))
  val req_aggregate_in = IO(Input(Bool()))
  val req_aggregate = IO(Output(Bool()))
  val req_threshold_in = IO(Input(UInt(16.W)))
  val req_threshold = IO(Output(UInt(16.W)))
  val req_consecutive_in = IO(Input(Bool()))
  val req_consecutive = IO(Output(Bool()))
  val done_in = IO(Input(Bool()))
  val done = IO(Output(Bool()))
  val resp_valid = IO(Output(Bool()))
  val resp_ready_in = IO(Input(Bool()))
  val resp_ready = IO(Output(Bool()))
  val resp_lanes = IO(Output(UInt(nLanes.W)))
  val resp_aggregate = IO(Output(Bool()))
  val verdict_final = IO(Output(Bool()))
  val remote_func_lanes_in = IO(Input(UInt(3.W)))
  val remote_func_lanes = IO(Output(UInt(3.W)))

  // Reader side. The _in ports are what the reader computes, and the flops
  // after them make its outputs move only on rx_clk, as the reader's do.
  val rx_start = IO(Output(Bool()))
  val rx_type = IO(Output(UInt(2.W)))
  val rx_aggregate_mode = IO(Output(Bool()))
  val rx_threshold = IO(Output(UInt(16.W)))
  val rx_consecutive = IO(Output(Bool()))
  val rx_done = IO(Output(Bool()))
  val rx_func_lanes = IO(Output(UInt(3.W)))
  val rx_resp_ready = IO(Output(Bool()))
  val rx_req_ready_in = IO(Input(Bool()))
  val rx_resp_valid_in = IO(Input(Bool()))
  val rx_lanes_in = IO(Input(UInt(nLanes.W)))
  val rx_aggregate_in = IO(Input(Bool()))
  val rx_final_in = IO(Input(Bool()))
  val rx_req_ready = IO(Output(Bool()))
  val rx_resp_valid = IO(Output(Bool()))
  val rx_lanes = IO(Output(UInt(nLanes.W)))
  val rx_aggregate = IO(Output(Bool()))
  val rx_final = IO(Output(Bool()))

  // For the checker only. A pattern word reaching the reader, and whether
  // rx_clk is running or parked, which changes only on clk.
  val rx_word = IO(Input(Bool()))
  val rx_run_in = IO(Input(Bool()))
  val rx_run = IO(Output(Bool()))

  val host = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new PatternReaderCrossHost(afe))
  }
  val device = withClockAndReset(rx_clk, rst.asAsyncReset) {
    Module(new PatternReaderCrossDevice(nLanes))
  }
  device.io.cross <> host.io.cross

  withClock(clk) {
    ltsm_in_reset := RegNext(ltsm_in_reset_in)
    req_valid := RegNext(req_valid_in)
    req_type := RegNext(req_type_in)
    req_aggregate := RegNext(req_aggregate_in)
    req_threshold := RegNext(req_threshold_in)
    req_consecutive := RegNext(req_consecutive_in)
    done := RegNext(done_in)
    resp_ready := RegNext(resp_ready_in)
    remote_func_lanes := RegNext(remote_func_lanes_in)
    rx_run := RegNext(rx_run_in)
  }

  val hio = host.io.engine
  host.io.ltsmInReset := ltsm_in_reset
  hio.req.valid := req_valid
  req_ready := hio.req.ready
  hio.req.bits.patternType := PatternSelect(req_type)
  hio.req.bits.comparisonMode := ComparisonMode(req_aggregate.asUInt)
  hio.req.bits.errorThreshold := req_threshold
  hio.req.bits.doConsecutiveCount := req_consecutive
  hio.done := done
  resp_valid := hio.resp.valid
  hio.resp.ready := resp_ready
  resp_lanes := hio.resp.bits.perLaneStatusBits.asUInt
  resp_aggregate := hio.resp.bits.aggregateStatus
  verdict_final := hio.verdictFinal
  hio.remoteFuncLanes := remote_func_lanes

  val dio = device.io.engine
  rx_start := dio.req.valid
  rx_type := dio.req.bits.patternType.asUInt
  rx_aggregate_mode := dio.req.bits.comparisonMode.asUInt.asBool
  rx_threshold := dio.req.bits.errorThreshold
  rx_consecutive := dio.req.bits.doConsecutiveCount
  rx_done := dio.done
  rx_func_lanes := dio.remoteFuncLanes
  // Reset values match the reader's
  withClockAndReset(rx_clk, rst.asAsyncReset) {
    rx_req_ready := RegNext(rx_req_ready_in, true.B)
    rx_resp_valid := RegNext(rx_resp_valid_in, false.B)
    rx_lanes := RegNext(rx_lanes_in, 0.U)
    rx_aggregate := RegNext(rx_aggregate_in, false.B)
    rx_final := RegNext(rx_final_in, true.B)
  }
  dio.req.ready := rx_req_ready
  dio.resp.valid := rx_resp_valid
  rx_resp_ready := dio.resp.ready
  dio.resp.bits.perLaneStatusBits := VecInit(rx_lanes.asBools)
  dio.resp.bits.aggregateStatus := rx_aggregate
  dio.verdictFinal := rx_final
}

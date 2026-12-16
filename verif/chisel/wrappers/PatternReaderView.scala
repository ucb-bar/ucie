/*
  Wraps PatternReader, set up as MainbandRxDomain builds it, with snake case
  port names for the checker
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.logphy.{
  AfeParams,
  ComparisonMode,
  PatternReader,
  PatternSelect
}

class PatternReaderView(afe: AfeParams) extends RawModule {
  override def desiredName = "PatternReaderView"

  val nLanes = afe.mbLanes
  val ser = afe.mbSerializerRatio

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val req_valid = IO(Input(Bool()))
  val req_ready = IO(Output(Bool()))
  // CLKREPAIR 0, VALTRAIN 1, PERLANEID 2, LFSR 3
  val req_type = IO(Input(UInt(2.W)))
  // Per lane 0, aggregate 1
  val req_aggregate = IO(Input(Bool()))
  val req_threshold = IO(Input(UInt(16.W)))
  val req_consecutive = IO(Input(Bool()))
  val done = IO(Input(Bool()))
  val resp_valid = IO(Output(Bool()))
  val resp_ready = IO(Input(Bool()))
  val resp_lanes = IO(Output(UInt(nLanes.W)))
  val resp_aggregate = IO(Output(Bool()))
  val verdict_final = IO(Output(Bool()))

  val remote_func_lanes = IO(Input(UInt(3.W)))
  val lane_mask = IO(Input(UInt(nLanes.W)))

  // Lane words are packed with lane 0 in the low bits, SER_RATIO bits each
  val in_valid = IO(Input(Bool()))
  val in_data = IO(Input(UInt((nLanes * ser).W)))
  val in_vld = IO(Input(UInt(ser.W)))
  val in_clkp = IO(Input(UInt(ser.W)))
  val in_clkn = IO(Input(UInt(ser.W)))
  val in_trk = IO(Input(UInt(ser.W)))

  val lfsr_pattern = IO(Input(UInt((nLanes * ser).W)))
  val lfsr_increment = IO(Output(Bool()))
  val lfsr_reset = IO(Output(Bool()))

  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new PatternReader(afe, restartOnRequest = true))
  }
  val io = dut.io.interfaceIo
  io.req.valid := req_valid
  req_ready := io.req.ready
  io.req.bits.patternType := PatternSelect(req_type)
  io.req.bits.comparisonMode := ComparisonMode(req_aggregate.asUInt)
  io.req.bits.errorThreshold := req_threshold
  io.req.bits.doConsecutiveCount := req_consecutive
  io.done := done
  resp_valid := io.resp.valid
  io.resp.ready := resp_ready
  resp_lanes := io.resp.bits.perLaneStatusBits.asUInt
  resp_aggregate := io.resp.bits.aggregateStatus
  verdict_final := io.verdictFinal
  io.remoteFuncLanes := remote_func_lanes
  dut.io.laneMaskRx := lane_mask

  dut.io.mbRxValid := in_valid
  dut.io.mbRxLaneIo.data :=
    VecInit(Seq.tabulate(nLanes)(l => in_data(l * ser + ser - 1, l * ser)))
  dut.io.mbRxLaneIo.valid := in_vld
  dut.io.mbRxLaneIo.clkP := in_clkp
  dut.io.mbRxLaneIo.clkN := in_clkn
  dut.io.mbRxLaneIo.trk := in_trk

  dut.io.rxLfsrCtrl.pattern :=
    VecInit(Seq.tabulate(nLanes)(l => lfsr_pattern(l * ser + ser - 1, l * ser)))
  lfsr_increment := dut.io.rxLfsrCtrl.increment
  lfsr_reset := dut.io.rxLfsrCtrl.resetLfsr
}

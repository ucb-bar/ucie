package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.AfeParams
import edu.berkeley.cs.uciedigital.logphy.{
  ComparisonMode,
  LinkOperationParameters,
  PatternReader,
  PatternSelect
}

/** PatternReader as MainbandRxDomain builds it. */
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
  val req_burst = IO(Input(Bool()))
  val req_ui = IO(Input(UInt(16.W)))
  val req_iterations = IO(Input(UInt(16.W)))
  val req_idle_ui = IO(Input(UInt(LinkOperationParameters.idleUiWidth.W)))
  val done = IO(Input(Bool()))
  val resp_valid = IO(Output(Bool()))
  val resp_ready = IO(Input(Bool()))
  val resp_lanes = IO(Output(UInt(nLanes.W)))
  val resp_aggregate = IO(Output(Bool()))
  val resp_valid_lane = IO(Output(Bool()))
  val verdict_final = IO(Output(Bool()))

  val remote_func_lanes = IO(Input(UInt(3.W)))
  val lane_mask = IO(Input(UInt(nLanes.W)))
  val words_in_phy = IO(Input(UInt(AfeParams.wordsInPhyWidth.W)))

  // Lane 0 is in the low bits, with SER_RATIO bits for each Lane
  val in_valid = IO(Input(Bool()))
  val in_data = IO(Input(UInt((nLanes * ser).W)))
  val in_vld = IO(Input(UInt(ser.W)))

  // Valid Lane as received, not aligned
  val in_raw = IO(Input(UInt(ser.W)))
  val in_start = IO(Input(Bool()))
  val in_crowded = IO(Input(Bool()))
  val in_moved = IO(Input(Bool()))
  val grid_hunt = IO(Output(Bool()))
  val grid_held = IO(Output(Bool()))
  val grid_continuous = IO(Output(Bool()))
  val grid_running = IO(Output(Bool()))
  val grid_ending = IO(Output(Bool()))
  val grid_opens = IO(Output(Bool()))
  val grid_first_ui = IO(Output(UInt(chisel3.util.log2Ceil(ser).W)))
  val grid_one_group = IO(Output(Bool()))
  val grid_one_comes = IO(Output(Bool()))
  val grid_two_left = IO(Output(Bool()))
  val grid_framed = IO(Output(Bool()))
  val grid_bursts = IO(Output(Bool()))
  val grid_idle_ui = IO(Output(UInt(LinkOperationParameters.idleUiWidth.W)))
  val in_clkp = IO(Input(UInt(ser.W)))
  val in_clkn = IO(Input(UInt(ser.W)))
  val in_trk = IO(Input(UInt(ser.W)))

  val lfsr_pattern = IO(Input(UInt((nLanes * ser).W)))
  val lfsr_increment = IO(Output(Bool()))
  val lfsr_groups = IO(Output(UInt(chisel3.util.log2Ceil(ser / 8 + 1).W)))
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
  io.req.bits.burstMode := req_burst
  io.req.bits.patternUi := req_ui
  io.req.bits.iterationCount := req_iterations
  io.req.bits.idleUi := req_idle_ui
  io.done := done
  resp_valid := io.resp.valid
  io.resp.ready := resp_ready
  resp_lanes := io.resp.bits.perLaneStatusBits.asUInt
  resp_aggregate := io.resp.bits.aggregateStatus
  resp_valid_lane := io.resp.bits.validStatus
  verdict_final := io.verdictFinal
  io.remoteFuncLanes := remote_func_lanes
  dut.io.laneMaskRx := lane_mask
  dut.io.wordsInPhy := words_in_phy

  dut.io.mbRxValid := in_valid
  dut.io.mbRxRawValid := in_raw
  dut.io.mbRxWordStart := in_start
  dut.io.mbRxStartCrowded := in_crowded
  dut.io.mbRxWordMoved := in_moved
  grid_hunt := dut.io.testGrid.hunt
  grid_held := dut.io.testGrid.held
  grid_continuous := dut.io.testGrid.continuous
  grid_running := dut.io.testGrid.running
  grid_ending := dut.io.testGrid.ending
  grid_opens := dut.io.testGrid.opens
  grid_first_ui := dut.io.testGrid.firstWordUi
  grid_one_group := dut.io.testGrid.oneGroup
  grid_one_comes := dut.io.testGrid.oneComes
  grid_two_left := dut.io.testGrid.twoLeft
  grid_framed := dut.io.testGrid.framed
  grid_bursts := dut.io.testGrid.bursts
  grid_idle_ui := dut.io.testGrid.idleUi
  dut.io.mbRxLaneIo.data :=
    VecInit(Seq.tabulate(nLanes)(l => in_data(l * ser + ser - 1, l * ser)))
  dut.io.mbRxLaneIo.valid := in_vld
  dut.io.mbRxLaneIo.clkP := in_clkp
  dut.io.mbRxLaneIo.clkN := in_clkn
  dut.io.mbRxLaneIo.trk := in_trk

  dut.io.rxLfsrCtrl.pattern :=
    VecInit(Seq.tabulate(nLanes)(l => lfsr_pattern(l * ser + ser - 1, l * ser)))
  lfsr_increment := dut.io.rxLfsrCtrl.increment
  lfsr_groups := dut.io.rxLfsrCtrl.groups
  lfsr_reset := dut.io.rxLfsrCtrl.resetLfsr
}

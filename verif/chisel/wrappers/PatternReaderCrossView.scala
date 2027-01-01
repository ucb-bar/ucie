package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.AfeParams
import edu.berkeley.cs.uciedigital.logphy.{
  ComparisonMode,
  LinkOperationParameters,
  PatternReaderCrossDevice,
  PatternReaderCrossHost,
  PatternSelect
}

/** Both halves of the reader's crossing, the host on `clk` and the device on
  * `rx_clk`. The checker drives the reader's side.
  */
class PatternReaderCrossView(afe: AfeParams) extends RawModule {
  override def desiredName = "PatternReaderCrossView"

  val nLanes = afe.mbLanes

  val clk = IO(Input(Clock()))
  val rx_clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // Control side. The state machines compute the `_in` ports, and flops make
  // them change only on clk, as in the design.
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
  val req_burst_in = IO(Input(Bool()))
  val req_burst = IO(Output(Bool()))
  val req_ui_in = IO(Input(UInt(16.W)))
  val req_ui = IO(Output(UInt(16.W)))
  val req_iterations_in = IO(Input(UInt(16.W)))
  val req_idle_ui_in = IO(Input(UInt(LinkOperationParameters.idleUiWidth.W)))
  val req_iterations = IO(Output(UInt(16.W)))
  val req_idle_ui = IO(Output(UInt(LinkOperationParameters.idleUiWidth.W)))
  val words_in_phy_in = IO(Input(UInt(AfeParams.wordsInPhyWidth.W)))
  val words_in_phy = IO(Output(UInt(AfeParams.wordsInPhyWidth.W)))
  val done_in = IO(Input(Bool()))
  val done = IO(Output(Bool()))
  val resp_valid = IO(Output(Bool()))
  val resp_ready_in = IO(Input(Bool()))
  val resp_ready = IO(Output(Bool()))
  val resp_lanes = IO(Output(UInt(nLanes.W)))
  val resp_aggregate = IO(Output(Bool()))
  val resp_valid_lane = IO(Output(Bool()))
  val verdict_final = IO(Output(Bool()))
  val remote_func_lanes_in = IO(Input(UInt(3.W)))
  val remote_func_lanes = IO(Output(UInt(3.W)))

  // Reader's side. The reader computes the `_in` ports, and flops make them
  // change only on rx_clk, as in the design.
  val rx_start = IO(Output(Bool()))
  val rx_type = IO(Output(UInt(2.W)))
  val rx_aggregate_mode = IO(Output(Bool()))
  val rx_threshold = IO(Output(UInt(16.W)))
  val rx_consecutive = IO(Output(Bool()))
  val rx_burst = IO(Output(Bool()))
  val rx_ui = IO(Output(UInt(16.W)))
  val rx_iterations = IO(Output(UInt(16.W)))
  val rx_idle_ui = IO(Output(UInt(LinkOperationParameters.idleUiWidth.W)))
  val rx_words = IO(Output(UInt(AfeParams.wordsInPhyWidth.W)))
  val rx_done = IO(Output(Bool()))
  val rx_func_lanes = IO(Output(UInt(3.W)))
  val rx_resp_ready = IO(Output(Bool()))
  val rx_req_ready_in = IO(Input(Bool()))
  val rx_resp_valid_in = IO(Input(Bool()))
  val rx_lanes_in = IO(Input(UInt(nLanes.W)))
  val rx_aggregate_in = IO(Input(Bool()))
  val rx_valid_lane_in = IO(Input(Bool()))
  val rx_final_in = IO(Input(Bool()))
  val rx_req_ready = IO(Output(Bool()))
  val rx_resp_valid = IO(Output(Bool()))
  val rx_lanes = IO(Output(UInt(nLanes.W)))
  val rx_aggregate = IO(Output(Bool()))
  val rx_valid_lane = IO(Output(Bool()))
  val rx_final = IO(Output(Bool()))

  // Only for the checker. A pattern word arrives at the reader, and rx_clk is
  // running or parked, which changes only on clk.
  val rx_word = IO(Input(Bool()))

  // High for a sample of the result that is neither the old value nor the new
  // one. The result is logic in the reader, so a sample during a change can be
  // wrong.
  val verdict_glitch = IO(Input(Bool()))
  val rx_run_in = IO(Input(Bool()))
  val rx_run = IO(Output(Bool()))

  // Source of rx_clk is being changed
  val clock_moves_in = IO(Input(Bool()))
  val clock_moves = IO(Output(Bool()))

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
    req_burst := RegNext(req_burst_in)
    req_ui := RegNext(req_ui_in)
    req_iterations := RegNext(req_iterations_in)
    req_idle_ui := RegNext(req_idle_ui_in)
    words_in_phy := RegNext(words_in_phy_in)
    done := RegNext(done_in)
    resp_ready := RegNext(resp_ready_in)
    remote_func_lanes := RegNext(remote_func_lanes_in)
    rx_run := RegNext(rx_run_in)
    clock_moves := RegNext(clock_moves_in)
  }

  val hio = host.io.engine
  host.io.ltsmInReset := ltsm_in_reset
  host.io.clockMoves := clock_moves
  host.io.wordsInPhy := words_in_phy
  hio.req.valid := req_valid
  req_ready := hio.req.ready
  hio.req.bits.patternType := PatternSelect(req_type)
  hio.req.bits.comparisonMode := ComparisonMode(req_aggregate.asUInt)
  hio.req.bits.errorThreshold := req_threshold
  hio.req.bits.doConsecutiveCount := req_consecutive
  hio.req.bits.burstMode := req_burst
  hio.req.bits.patternUi := req_ui
  hio.req.bits.iterationCount := req_iterations
  hio.req.bits.idleUi := req_idle_ui
  hio.done := done
  resp_valid := hio.resp.valid
  hio.resp.ready := resp_ready
  resp_lanes := hio.resp.bits.perLaneStatusBits.asUInt
  resp_aggregate := hio.resp.bits.aggregateStatus
  resp_valid_lane := hio.resp.bits.validStatus
  verdict_final := hio.verdictFinal
  hio.remoteFuncLanes := remote_func_lanes

  val dio = device.io.engine
  rx_start := dio.req.valid
  rx_type := dio.req.bits.patternType.asUInt
  rx_aggregate_mode := dio.req.bits.comparisonMode.asUInt.asBool
  rx_threshold := dio.req.bits.errorThreshold
  rx_consecutive := dio.req.bits.doConsecutiveCount
  rx_burst := dio.req.bits.burstMode
  rx_ui := dio.req.bits.patternUi
  rx_iterations := dio.req.bits.iterationCount
  rx_idle_ui := dio.req.bits.idleUi
  rx_words := device.io.wordsInPhy
  rx_done := dio.done
  rx_func_lanes := dio.remoteFuncLanes

  // Same reset values as in the reader
  withClockAndReset(rx_clk, rst.asAsyncReset) {
    rx_req_ready := RegNext(rx_req_ready_in, true.B)
    rx_resp_valid := RegNext(rx_resp_valid_in, false.B)
    rx_lanes := RegNext(rx_lanes_in, 0.U)
    rx_aggregate := RegNext(rx_aggregate_in, false.B)
    rx_valid_lane := RegNext(rx_valid_lane_in, false.B)
    rx_final := RegNext(rx_final_in, true.B)
  }
  dio.req.ready := rx_req_ready
  dio.resp.valid := rx_resp_valid
  rx_resp_ready := dio.resp.ready
  dio.resp.bits.perLaneStatusBits := VecInit(rx_lanes.asBools)
  dio.resp.bits.aggregateStatus := rx_aggregate
  dio.resp.bits.validStatus := rx_valid_lane
  dio.verdictFinal := rx_final
}

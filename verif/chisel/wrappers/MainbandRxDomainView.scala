package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import chisel3.util.experimental.BoringUtils
import edu.berkeley.cs.uciedigital.config.{AfeParams, RdiParams}
import edu.berkeley.cs.uciedigital.logphy._

/** MainbandRxDomain with taps on the aligner, the descrambler, the pattern
  * reader and the controller's handshakes.
  */
class MainbandRxDomainView(
    afe: AfeParams,
    rdi: RdiParams,
    separate: Boolean,
    wordsInPhy: Int
) extends RawModule {
  override def desiredName = "MainbandRxDomainView"

  val nLanes = afe.mbLanes
  val ser = afe.mbSerializerRatio

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val ctrl = IO(new MainbandRxDomainCtrlIO(nLanes))
  val pattern_cross = IO(Flipped(new PatternReaderCrossIO(nLanes)))

  // Words from the deserializer, with Lane 0 in the low bits
  val rx_valid = IO(Input(Bool()))
  val rx_ready = IO(Output(Bool()))
  val rx_vld = IO(Input(UInt(ser.W)))
  val rx_data = IO(Input(UInt((nLanes * ser).W)))

  val pl_valid = IO(Output(Bool()))
  val pl_data = IO(Output(UInt((rdi.nBytes * 8).W)))
  val pl_error = IO(Output(Bool()))

  val al_active = IO(Output(Bool()))
  val dsc_advance = IO(Output(Bool()))
  val dsc_advance_word = IO(Output(Bool()))
  val dsc_reset = IO(Output(Bool()))
  val dsc_vld = IO(Output(UInt(ser.W)))
  val dsc_lfsr = IO(Output(UInt((nLanes * ser).W)))
  val rd_reset = IO(Output(Bool()))
  val rd_increment = IO(Output(Bool()))
  val rd_start = IO(Output(Bool()))
  val rd_done = IO(Output(Bool()))
  val rd_in_valid = IO(Output(Bool()))
  val rd_in_vld = IO(Output(UInt(ser.W)))
  val rd_in_start = IO(Output(Bool()))
  val al_word_start = IO(Output(Bool()))
  val rd_in_crowded = IO(Output(Bool()))
  val al_start_crowded = IO(Output(Bool()))
  val rd_in_raw = IO(Output(UInt(ser.W)))
  val rd_lane_mask = IO(Output(UInt(afe.mbLanes.W)))
  val rd_type = IO(Output(UInt(2.W)))
  val rd_aggregate = IO(Output(Bool()))
  val rd_threshold = IO(Output(UInt(16.W)))
  val rd_consecutive = IO(Output(Bool()))
  val rd_burst = IO(Output(Bool()))
  val rd_ui = IO(Output(UInt(16.W)))
  val rd_iterations = IO(Output(UInt(16.W)))
  val rd_idle_ui = IO(Output(UInt(LinkOperationParameters.idleUiWidth.W)))
  val rd_lanes = IO(Output(UInt(3.W)))
  val rd_resp_valid = IO(Output(Bool()))
  val rd_resp_lanes = IO(Output(UInt(nLanes.W)))
  val rd_resp_valid_lane = IO(Output(Bool()))
  val ctl_valid = IO(Output(Bool()))
  val ctl_vld = IO(Output(UInt(ser.W)))
  val ctl_clear = IO(Output(Bool()))
  val ctl_clear_hist = IO(Output(Bool()))
  val ctl_lane_map = IO(Output(UInt(3.W)))

  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new MainbandRxDomain(afe, rdi, separate))
  }
  dut.io.ctrl <> ctrl
  dut.io.patternCross <> pattern_cross

  // Fixed at the register's reset value. pattern_reader covers every value.
  dut.io.patternCross.wordsInPhy := wordsInPhy.U
  dut.io.analogRx.valid := rx_valid
  rx_ready := dut.io.analogRx.ready
  dut.io.analogRx.bits.valid := rx_vld
  dut.io.analogRx.bits.data := rx_data.asTypeOf(dut.io.analogRx.bits.data)

  // Clock and Track only pass through to the reader
  dut.io.analogRx.bits.clkP := 0.U
  dut.io.analogRx.bits.clkN := 0.U
  dut.io.analogRx.bits.trk := 0.U
  pl_valid := dut.io.rdi.plValid
  pl_data := dut.io.rdi.plData
  pl_error := dut.io.rdi.plError

  al_active := BoringUtils.tapAndRead(dut.aligner.io.active)
  dsc_advance := BoringUtils.tapAndRead(dut.descrambler.io.advance)
  dsc_advance_word := BoringUtils.tapAndRead(dut.descrambler.io.advanceWord)
  dsc_reset := BoringUtils.tapAndRead(dut.descrambler.io.resetLfsr)
  dsc_vld := BoringUtils.tapAndRead(dut.descrambler.io.in.valid)
  dsc_lfsr := BoringUtils.tapAndRead(dut.descrambler.io.lfsrOutput).asUInt
  rd_reset := BoringUtils.tapAndRead(dut.patternReader.io.rxLfsrCtrl.resetLfsr)
  rd_increment :=
    BoringUtils.tapAndRead(dut.patternReader.io.rxLfsrCtrl.increment)
  rd_start := BoringUtils.tapAndRead(dut.patternReader.io.interfaceIo.req.valid)
  rd_done := BoringUtils.tapAndRead(dut.patternReader.io.interfaceIo.done)
  rd_in_valid := BoringUtils.tapAndRead(dut.patternReader.io.mbRxValid)
  rd_in_vld := BoringUtils.tapAndRead(dut.patternReader.io.mbRxLaneIo.valid)
  rd_in_start := BoringUtils.tapAndRead(dut.patternReader.io.mbRxWordStart)
  al_word_start := BoringUtils.tapAndRead(dut.aligner.io.wordStart)
  rd_in_crowded :=
    BoringUtils.tapAndRead(dut.patternReader.io.mbRxStartCrowded)
  al_start_crowded := BoringUtils.tapAndRead(dut.aligner.io.startCrowded)
  rd_in_raw := BoringUtils.tapAndRead(dut.patternReader.io.mbRxRawValid)
  rd_lane_mask := BoringUtils.tapAndRead(dut.patternReader.io.laneMaskRx)
  val rd = dut.patternReader.io.interfaceIo
  rd_type := BoringUtils.tapAndRead(rd.req.bits.patternType).asUInt
  rd_aggregate := BoringUtils.tapAndRead(rd.req.bits.comparisonMode).asUInt
  rd_threshold := BoringUtils.tapAndRead(rd.req.bits.errorThreshold)
  rd_consecutive := BoringUtils.tapAndRead(rd.req.bits.doConsecutiveCount)
  rd_burst := BoringUtils.tapAndRead(rd.req.bits.burstMode)
  rd_ui := BoringUtils.tapAndRead(rd.req.bits.patternUi)
  rd_iterations := BoringUtils.tapAndRead(rd.req.bits.iterationCount)
  rd_idle_ui := BoringUtils.tapAndRead(rd.req.bits.idleUi)
  rd_lanes := BoringUtils.tapAndRead(rd.remoteFuncLanes)
  rd_resp_valid := BoringUtils.tapAndRead(rd.resp.valid)
  rd_resp_lanes :=
    BoringUtils.tapAndRead(rd.resp.bits.perLaneStatusBits).asUInt
  rd_resp_valid_lane := BoringUtils.tapAndRead(rd.resp.bits.validStatus)
  ctl_valid := BoringUtils.tapAndRead(dut.rxController.io.lanes.valid)
  ctl_vld := BoringUtils.tapAndRead(dut.rxController.io.lanes.bits.valid)
  ctl_clear := BoringUtils.tapAndRead(dut.rxController.io.ctrl.clear)
  ctl_clear_hist :=
    BoringUtils.tapAndRead(dut.rxController.io.ctrl.clearFramingHistory)
  ctl_lane_map :=
    BoringUtils.tapAndRead(dut.rxController.io.ctrl.localRxFunctionalLanes)
}

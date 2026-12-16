/*
  MainbandRxDomain with the aligner, descrambler, pattern reader and
  controller handshakes tapped out, for the domain level checks
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import chisel3.util.experimental.BoringUtils
import edu.berkeley.cs.uciedigital.logphy._
import edu.berkeley.cs.uciedigital.rdi.RdiParams

class MainbandRxDomainView(afe: AfeParams, rdi: RdiParams, separate: Boolean)
    extends RawModule {
  override def desiredName = "MainbandRxDomainView"

  val nLanes = afe.mbLanes
  val ser = afe.mbSerializerRatio

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val ctrl = IO(new MainbandRxDomainCtrlIO(nLanes))
  val pattern_cross = IO(Flipped(new PatternReaderCrossIO(nLanes)))

  // Raw words from the deserializer, lane 0 in the low bits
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
  dut.io.analogRx.valid := rx_valid
  rx_ready := dut.io.analogRx.ready
  dut.io.analogRx.bits.valid := rx_vld
  dut.io.analogRx.bits.data := rx_data.asTypeOf(dut.io.analogRx.bits.data)
  // Clock and track only pass through to the reader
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
  ctl_valid := BoringUtils.tapAndRead(dut.rxController.io.lanes.valid)
  ctl_vld := BoringUtils.tapAndRead(dut.rxController.io.lanes.bits.valid)
  ctl_clear := BoringUtils.tapAndRead(dut.rxController.io.ctrl.clear)
  ctl_clear_hist :=
    BoringUtils.tapAndRead(dut.rxController.io.ctrl.clearFramingHistory)
  ctl_lane_map :=
    BoringUtils.tapAndRead(dut.rxController.io.ctrl.localRxFunctionalLanes)
}

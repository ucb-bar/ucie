/*
  MainbandTxDomain with the scrambler step and the controller and pattern
  writer handshakes tapped out, for the domain level checks
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import chisel3.util.experimental.BoringUtils
import edu.berkeley.cs.uciedigital.logphy._
import edu.berkeley.cs.uciedigital.rdi.RdiParams

class MainbandTxDomainView(afe: AfeParams, rdi: RdiParams, separate: Boolean)
    extends RawModule {
  override def desiredName = "MainbandTxDomainView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val ctrl = IO(new MainbandTxDomainCtrlIO(afe))
  val pattern_cross = IO(Flipped(new PatternWriterCrossIO))
  val lp_irdy = IO(Input(Bool()))
  val lp_valid = IO(Input(Bool()))
  val lp_data = IO(Input(UInt((rdi.nBytes * 8).W)))
  val pl_trdy = IO(Output(Bool()))
  val tx_ready = IO(Input(Bool()))
  val tx_valid = IO(Output(Bool()))
  val tx_vld = IO(Output(UInt(afe.mbSerializerRatio.W)))
  val tx_clkp = IO(Output(UInt(afe.mbSerializerRatio.W)))
  val tx_data = IO(Output(UInt((afe.mbLanes * afe.mbSerializerRatio).W)))
  val tx_trk = IO(Output(UInt(afe.mbSerializerRatio.W)))
  val word_track = IO(Output(Bool()))
  val scr_step = IO(Output(Bool()))
  val scr_reset = IO(Output(Bool()))
  val word_valid = IO(Output(Bool()))
  val word_ready = IO(Output(Bool()))
  val word_park = IO(Output(Bool()))
  val word_clear = IO(Output(Bool()))
  val word_active = IO(Output(Bool()))
  val word_offer = IO(Output(Bool()))
  val word_lfsr = IO(Output(UInt((afe.mbLanes * afe.mbSerializerRatio).W)))
  val clk_demand = IO(Output(Bool()))
  val clk_predrive = IO(Output(Bool()))
  val pattern_valid = IO(Output(Bool()))
  val pattern_ready = IO(Output(Bool()))

  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new MainbandTxDomain(afe, rdi, separate))
  }
  dut.io.ctrl <> ctrl
  dut.io.patternCross <> pattern_cross
  dut.io.rdi.lpIrdy := lp_irdy
  dut.io.rdi.lpValid := lp_valid
  dut.io.rdi.lpData := lp_data
  pl_trdy := dut.io.rdi.plTrdy
  dut.io.analogTx.ready := tx_ready
  tx_valid := dut.io.analogTx.valid
  tx_vld := dut.io.analogTx.bits.valid
  tx_clkp := dut.io.analogTx.bits.clkP
  tx_data := dut.io.analogTx.bits.data.asUInt
  tx_trk := dut.io.analogTx.bits.trk

  scr_step := BoringUtils.tapAndRead(dut.scrambler.io.increment(0))
  scr_reset := BoringUtils.tapAndRead(dut.scrambler.io.resetLfsr(0))
  word_valid := BoringUtils.tapAndRead(dut.txController.io.lanes.valid)
  word_ready := BoringUtils.tapAndRead(dut.txController.io.lanes.ready)
  word_park := BoringUtils.tapAndRead(dut.txController.io.compose.parkActive)
  word_clear := BoringUtils.tapAndRead(dut.txController.io.ctrl.clear)
  word_active :=
    BoringUtils.tapAndRead(dut.txController.io.compose.mainbandActive)
  word_track := BoringUtils.tapAndRead(dut.txController.io.ctrl.txTrackPattern)
  word_lfsr :=
    BoringUtils.tapAndRead(dut.txController.io.compose.lfsr).asUInt
  clk_demand := BoringUtils.tapAndRead(dut.clockWaveform.io.txDemand)
  clk_predrive := BoringUtils.tapAndRead(dut.clockWaveform.io.predriveWord)
  word_offer := BoringUtils.tapAndRead(dut.txController.io.rdi.lpIrdy) &&
    BoringUtils.tapAndRead(dut.txController.io.rdi.lpValid)
  pattern_valid :=
    BoringUtils.tapAndRead(dut.patternWriter.io.mbTxLaneIo.valid)
  pattern_ready :=
    BoringUtils.tapAndRead(dut.patternWriter.io.mbTxLaneIo.ready)
}

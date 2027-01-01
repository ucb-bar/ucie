package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.AfeParams
import edu.berkeley.cs.uciedigital.logphy.MainbandClockWaveform

/** MainbandClockWaveform with every port free. */
class MainbandClockWaveformView(afe: AfeParams) extends RawModule {
  override def desiredName = "MainbandClockWaveformView"

  val nLanes = afe.mbLanes
  val ser = afe.mbSerializerRatio

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val tx_demand = IO(Input(Bool()))
  val burst_groups = IO(Input(UInt((ser / 8).W)))
  val analog_ready = IO(Input(Bool()))
  val tx_last_bit = IO(Input(UInt(nLanes.W)))
  val continuous = IO(Input(Bool()))
  val quarter_rate = IO(Input(Bool()))
  val park_low_only = IO(Input(Bool()))
  val in_active = IO(Input(Bool()))
  val postamble_words =
    IO(Input(UInt(MainbandClockWaveform.postambleWordsWidth.W)))
  val drop_burst = IO(Input(Bool()))
  val clk_p = IO(Output(UInt(ser.W)))
  val clk_n = IO(Output(UInt(ser.W)))
  val park_level = IO(Output(UInt(nLanes.W)))
  val in_idle = IO(Output(Bool()))
  val owes_postamble = IO(Output(Bool()))
  val predrive_word = IO(Output(Bool()))

  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new MainbandClockWaveform(nLanes, ser))
  }
  dut.io.txDemand := tx_demand
  dut.io.burstGroups := burst_groups
  dut.io.analogReady := analog_ready
  dut.io.txLastBit := tx_last_bit.asBools
  dut.io.continuous := continuous
  dut.io.quarterRate := quarter_rate
  dut.io.parkLowOnly := park_low_only
  dut.io.inActive := in_active
  dut.io.postambleWords := postamble_words
  dut.io.dropBurst := drop_burst
  clk_p := dut.io.clkP
  clk_n := dut.io.clkN
  park_level := dut.io.parkLevel.asUInt
  in_idle := dut.io.inIdle
  owes_postamble := dut.io.owesPostamble
  predrive_word := dut.io.predriveWord
}

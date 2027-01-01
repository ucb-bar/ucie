package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.AfeParams
import edu.berkeley.cs.uciedigital.logphy.{
  LinkOperationParameters,
  MainbandRxAligner
}

/** MainbandRxAligner with every port free except Clock and Track. */
class MainbandRxAlignerView(afe: AfeParams) extends RawModule {
  override def desiredName = "MainbandRxAlignerView"

  val nLanes = afe.mbLanes
  val ser = afe.mbSerializerRatio

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // Words from the deserializer, with Lane 0 in the low bits
  val word_valid = IO(Input(Bool()))
  val active = IO(Input(Bool()))
  val in_data = IO(Input(UInt((nLanes * ser).W)))
  val in_vld = IO(Input(UInt(ser.W)))

  val out_data = IO(Output(UInt((nLanes * ser).W)))
  val out_vld = IO(Output(UInt(ser.W)))
  val burst_start = IO(Output(Bool()))
  val word_start = IO(Output(Bool()))
  val start_crowded = IO(Output(Bool()))
  val word_moved = IO(Output(Bool()))
  val test_hunt = IO(Input(Bool()))
  val test_held = IO(Input(Bool()))
  val test_continuous = IO(Input(Bool()))
  val test_running = IO(Input(Bool()))
  val test_ending = IO(Input(Bool()))
  val test_opens = IO(Input(Bool()))
  val test_first_ui = IO(Input(UInt(chisel3.util.log2Ceil(ser).W)))
  val test_one_group = IO(Input(Bool()))
  val test_one_comes = IO(Input(Bool()))
  val test_two_left = IO(Input(Bool()))
  val test_framed = IO(Input(Bool()))
  val test_bursts = IO(Input(Bool()))
  val test_idle_ui = IO(Input(UInt(LinkOperationParameters.idleUiWidth.W)))
  val offset = IO(Output(UInt(chisel3.util.log2Ceil(ser).W)))

  // Asynchronous, as in the design
  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new MainbandRxAligner(afe))
  }

  dut.io.inValid := word_valid
  dut.io.active := active
  dut.io.in.data := in_data.asTypeOf(dut.io.in.data)
  dut.io.in.valid := in_vld

  // Clock and Track pass unchanged
  dut.io.in.clkP := 0.U
  dut.io.in.clkN := 0.U
  dut.io.in.trk := 0.U

  out_data := dut.io.out.data.asUInt
  out_vld := dut.io.out.valid
  burst_start := dut.io.burstStart
  word_start := dut.io.wordStart
  start_crowded := dut.io.startCrowded
  word_moved := dut.io.wordMoved
  dut.io.test.hunt := test_hunt
  dut.io.test.held := test_held
  dut.io.test.continuous := test_continuous
  dut.io.test.running := test_running
  dut.io.test.ending := test_ending
  dut.io.test.opens := test_opens
  dut.io.test.firstWordUi := test_first_ui
  dut.io.test.oneGroup := test_one_group
  dut.io.test.oneComes := test_one_comes
  dut.io.test.twoLeft := test_two_left
  dut.io.test.framed := test_framed
  dut.io.test.bursts := test_bursts
  dut.io.test.idleUi := test_idle_ui
  offset := dut.io.offset
}

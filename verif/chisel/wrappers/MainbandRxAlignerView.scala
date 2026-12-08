/*
  Wraps MainbandRxAligner with snake case port names for the checker. None of
  its ports are on RDI, so none take spec names.
 */

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.logphy.{AfeParams, MainbandRxAligner}

class MainbandRxAlignerView(afe: AfeParams) extends RawModule {
  override def desiredName = "MainbandRxAlignerView"

  val nLanes = afe.mbLanes
  val ser = afe.mbSerializerRatio

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // Raw words from the deserializer, lane 0 in the low bits
  val word_valid = IO(Input(Bool()))
  val active = IO(Input(Bool()))
  val in_data = IO(Input(UInt((nLanes * ser).W)))
  val in_vld = IO(Input(UInt(ser.W)))

  val out_data = IO(Output(UInt((nLanes * ser).W)))
  val out_vld = IO(Output(UInt(ser.W)))
  val burst_start = IO(Output(Bool()))
  val locked = IO(Output(Bool()))
  val offset = IO(Output(UInt(chisel3.util.log2Ceil(ser).W)))
  val offset_moved = IO(Output(Bool()))

  // The real design resets this block asynchronously
  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new MainbandRxAligner(afe))
  }

  dut.io.inValid := word_valid
  dut.io.active := active
  dut.io.in.data := in_data.asTypeOf(dut.io.in.data)
  dut.io.in.valid := in_vld
  // Clock and track pass through untouched
  dut.io.in.clkP := 0.U
  dut.io.in.clkN := 0.U
  dut.io.in.trk := 0.U

  out_data := dut.io.out.data.asUInt
  out_vld := dut.io.out.valid
  burst_start := dut.io.burstStart
  locked := dut.io.locked
  offset := dut.io.offset
  offset_moved := dut.io.offsetMoved
}

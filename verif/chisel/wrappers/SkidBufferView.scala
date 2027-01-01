package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.utils.SkidBuffer

/** Skid buffer with every port free, in the width that the sideband channels
  * use.
  */
class SkidBufferView(dataWidth: Int) extends RawModule {
  override def desiredName = "SkidBufferView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  val in_valid = IO(Input(Bool()))
  val in_ready = IO(Output(Bool()))
  val in_bits = IO(Input(UInt(dataWidth.W)))

  val out_valid = IO(Output(Bool()))
  val out_ready = IO(Input(Bool()))
  val out_bits = IO(Output(UInt(dataWidth.W)))

  val buf = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new SkidBuffer(dataWidth))
  }
  buf.io.in.valid := in_valid
  buf.io.in.bits := in_bits
  in_ready := buf.io.in.ready
  out_valid := buf.io.out.valid
  out_bits := buf.io.out.bits
  buf.io.out.ready := out_ready
}

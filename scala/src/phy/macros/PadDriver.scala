package edu.berkeley.cs.uciedigital.phy.macros

import chisel3._
import chisel3.util._

class PadDriverIO extends Bundle {
  val din = Input(Bool())
  val dout = Output(Bool())
}

/** A 50 ohm pad driver for an observation bump, the hard macro
  * `High_Speed_Driver`: a pre-driver, the output stage and the bump's ESD
  * clamp. It does not invert, and has no enable or impedance control, so the
  * bump always carries `din`.
  */
class PadDriver(implicit includeDefaultModels: Boolean = false)
    extends RawModule {
  val io = IO(new PadDriverIO)

  val verilogBlackBox = Module(new VerilogPadDriver)
  verilogBlackBox.io.IN := io.din
  io.dout := verilogBlackBox.io.IO_signal
}

/** `High_Speed_Driver`, with its pin names. The physical flow connects the
  * supplies.
  */
class VerilogPadDriver(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new Bundle {
    val IN = Input(Bool())
    val IO_signal = Output(Bool())
  })

  override val desiredName = "High_Speed_Driver"

  if (includeDefaultModels) {
    addResource("/vsrc/High_Speed_Driver.v")
  }
}

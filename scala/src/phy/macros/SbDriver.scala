package edu.berkeley.cs.uciedigital.phy.macros

import chisel3._
import chisel3.util._

object SbDriver {

  /** Drives one bump from its half rate pair, returning what a receiver on that
    * bump would see.
    *
    * For wiring a sideband bump straight into a receiver, as a loopback harness
    * does: the 2:1 lives in this cell, so the pair has to pass through one to
    * become the serial stream the far side expects.
    */
  def bump(
      clk: Clock,
      d0: Bool,
      d1: Bool,
      includeDefaultModels: Boolean = false
  ): Bool = {
    val driver = Module(new SbDriver()(includeDefaultModels))
    driver.io.in.clk := clk
    driver.io.in.d0 := d0
    driver.io.in.d1 := d1
    driver.io.out
  }
}

/** The two half rate bits an [[SbDriver]] serializes, and the clock it
  * serializes them on.
  *
  * Both are taken on the rising edge of `clk`. `d0` goes out first, while `clk`
  * is low, and `d1` next, while it is high. Holding the two equal therefore
  * sends one bit per clock period. `d0 = enable, d1 = 0` sends a gated clock,
  * high in the first half of each period and low in the second, which is how
  * the sideband forwards its clock.
  */
class SbSerialIO extends Bundle {
  val clk = Clock()
  val d0 = Bool()
  val d1 = Bool()
}

class SbDriverIO extends Bundle {
  val in = Input(new SbSerialIO)

  /** Sideband bump. */
  val out = Output(Bool())
}

/** One sideband bump driver, the hard macro `SIDEBAND_TX`: a 2:1 serializer, a
  * pad driver and the bump's ESD clamp, in one cell.
  *
  * Two flops take `EVEN` and `ODD` on the rising edge of `CLK`, and a third
  * retakes `EVEN` on the falling edge. A mux passes that third flop while `CLK`
  * is high and `ODD` while it is low. So of a pair taken on one rising edge,
  * `ODD` goes out first, in the low half of that cycle, and `EVEN` in the high
  * half of the next. The cell does not invert. `d0` goes to `ODD` and `d1` to
  * `EVEN`, so `d0` goes out first.
  */
class SbDriver(implicit includeDefaultModels: Boolean = false)
    extends RawModule {
  val io = IO(new SbDriverIO)

  val verilogBlackBox = Module(new VerilogSbDriver)
  verilogBlackBox.io.CLK := io.in.clk
  verilogBlackBox.io.ODD := io.in.d0
  verilogBlackBox.io.EVEN := io.in.d1
  io.out := verilogBlackBox.io.IO_signal
}

/** `SIDEBAND_TX`, with its pin names. The physical flow connects the supplies.
  */
class VerilogSbDriver(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new Bundle {
    val CLK = Input(Clock())
    val EVEN = Input(Bool())
    val ODD = Input(Bool())
    val IO_signal = Output(Bool())
  })

  override val desiredName = "SIDEBAND_TX"

  if (includeDefaultModels) {
    addResource("/vsrc/SIDEBAND_TX.v")
  }
}

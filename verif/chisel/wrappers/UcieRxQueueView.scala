package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.tilelink.{UcieRxQueue, UcieTLParams}
import freechips.rocketchip.util.ResetCatchAndSync

object UcieRxQueueView {
  val WordBits = 8
  def depth: Int = UcieTLParams().queueParams.depth
}

/** Chip's receive queue on its three clocks, as deep as on the chip. The words
  * are narrow, as the queue never reads them.
  */
class UcieRxQueueView extends RawModule {
  override def desiredName = "UcieRxQueueView"

  // Clocks of the controller, the received words and the chip
  val clk = IO(Input(Clock()))
  val rx_clk = IO(Input(Clock()))
  val chip_clk = IO(Input(Clock()))

  // Controller's reset, and the chip's, which resets both
  val rst = IO(Input(Bool()))
  val chip_rst = IO(Input(Bool()))

  val in_valid = IO(Input(Bool()))
  val in_bits = IO(Input(UInt(UcieRxQueueView.WordBits.W)))
  val out_valid = IO(Output(Bool()))
  val out_ready = IO(Input(Bool()))
  val out_bits = IO(Output(UInt(UcieRxQueueView.WordBits.W)))
  val overflow = IO(Output(Bool()))
  val rx_rst = IO(Output(Bool()))

  // Inputs of the controller's flops
  val drop_next = IO(Input(Bool()))
  val clear_next = IO(Input(Bool()))
  val drop = IO(Output(Bool()))
  val clear = IO(Output(Bool()))
  val controllerReset = rst || chip_rst
  withClockAndReset(clk, controllerReset.asAsyncReset) {
    drop := RegNext(drop_next, true.B)
    clear := RegNext(clear_next, false.B)
  }
  rx_rst := ResetCatchAndSync(rx_clk, controllerReset)

  val dut = Module(
    new UcieRxQueue(
      UInt(UcieRxQueueView.WordBits.W),
      UcieTLParams().queueParams
    )
  )
  dut.rxClock := rx_clk
  dut.rxReset := rx_rst
  dut.chipClock := chip_clk
  dut.chipReset := chip_rst
  dut.in.valid := in_valid
  dut.in.bits := in_bits
  dut.out.ready := out_ready
  out_valid := dut.out.valid
  out_bits := dut.out.bits
  dut.drop := drop
  dut.clear := clear
  overflow := dut.overflow
}

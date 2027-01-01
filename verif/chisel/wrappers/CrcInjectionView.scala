package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.common.CrcInjectionRegs
import edu.berkeley.cs.uciedigital.d2dadapter.CrcInjection

/** Injection of CRC errors, with the registers and the flit path as pins.
  */
class CrcInjectionView(separate: Boolean) extends RawModule {
  override def desiredName = "CrcInjectionView"

  val clk = IO(Input(Clock()))
  val tx_clk = Option.when(separate)(IO(Input(Clock())))

  val flit_clk = IO(Output(Clock()))
  val rst = IO(Input(Bool()))

  // Inputs of the registers, which change only on clk
  val enable_in = IO(Input(UInt(2.W)))
  val count_in = IO(Input(UInt(2.W)))
  val has_flits_in = IO(Input(Bool()))
  val is_raw_in = IO(Input(Bool()))
  val enable = IO(Output(UInt(2.W)))
  val count = IO(Output(UInt(2.W)))
  val has_flits = IO(Output(Bool()))
  val is_raw = IO(Output(Bool()))
  val busy = IO(Output(Bool()))

  val free = IO(Input(Bool()))
  val done = IO(Input(Bool()))
  val flip = IO(Output(UInt(CrcInjection.mostBits.W)))

  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    enable := RegNext(enable_in, 0.U)
    count := RegNext(count_in, 0.U)
    has_flits := RegNext(has_flits_in, false.B)
    is_raw := RegNext(is_raw_in, false.B)
    Module(new CrcInjection(bypass = !separate))
  }
  flit_clk := tx_clk.getOrElse(clk)
  dut.io.txClock := flit_clk
  dut.io.txReset := rst
  dut.io.regs.enable := enable
  dut.io.regs.count := count
  dut.io.hasFlits := has_flits
  dut.io.isRaw := is_raw
  busy := dut.io.busy
  dut.io.flit.free := free
  dut.io.flit.done := done
  flip := dut.io.flit.flip
}

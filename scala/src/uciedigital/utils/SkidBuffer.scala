package edu.berkeley.cs.uciedigital.utils

import chisel3._
import chisel3.util._

/** Buffer for one word, so that a stall reaches the sender one cycle later. An
  * empty buffer passes a word on in the same cycle. The sender must not be
  * valid in reset, as the word would show at the output.
  */
class SkidBuffer(dataWidth: Int) extends Module {
  val io = IO(new Bundle {
    val in = Flipped(Decoupled(UInt(dataWidth.W)))
    val out = Decoupled(UInt(dataWidth.W))
  })

  val dataReg = RegInit(0.U(dataWidth.W))
  val bypassReg = RegInit(true.B)

  when(bypassReg) {
    when(!io.out.ready && io.in.valid) {
      dataReg := io.in.bits
      bypassReg := false.B
    }
  }.otherwise {
    when(io.out.ready) {
      bypassReg := true.B
    }
  }

  io.in.ready := bypassReg
  io.out.bits := Mux(bypassReg, io.in.bits, dataReg)
  io.out.valid := Mux(
    bypassReg,
    io.in.valid,
    true.B
  )
}

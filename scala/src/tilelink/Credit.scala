package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._

class CreditCounter(counter_size: Int, buffer_depth: Int) extends Module {
  val io = IO(new Bundle {
    val avail = Output(Bool())
    val used = Input(Bool())
    val ret = Flipped(Valid(UInt(log2Up(buffer_depth).W)))
    // Credit flow on. Off, both counts hold at their reset values, so credit
    // flow is disabled, and turning it off and on again with both sides idle
    // restarts the counts from a full partner buffer.
    val mode = Input(Bool())
  })

  val cred_used = RegInit(0.U(log2Up(counter_size).W))
  val cred_gnt = RegInit(buffer_depth.U(log2Up(counter_size).W))
  val overflow = Wire(UInt((log2Up(counter_size) + 1).W))

  when(io.used) {
    cred_used := cred_used + 1.U
  }

  when(io.ret.valid) {
    cred_gnt := cred_gnt + io.ret.bits
  }

  when(!io.mode) {
    cred_used := 0.U
    cred_gnt := buffer_depth.U
  }

  overflow := cred_gnt - cred_used
  io.avail := overflow(log2Up(counter_size) - 1, 0) =/= 0.U
}

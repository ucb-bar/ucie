package edu.berkeley.cs.uciedigital.utils

import chisel3._
import chisel3.util._

/** Round robin arbiter whose last grant has a reset. Without one,
  * chisel3.util.RRArbiter gives X in simulation.
  */
class ResetRRArbiter[T <: Data](gen: T, n: Int)
    extends LockingRRArbiter[T](gen, n, 1) {
  override lazy val lastGrant =
    RegEnable(io.chosen, 0.U(log2Ceil(n).W), io.out.fire)
}

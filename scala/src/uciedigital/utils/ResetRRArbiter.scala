/*
  A round-robin arbiter whose last grant resets, for the sideband TX path
 */

package edu.berkeley.cs.uciedigital.utils

import chisel3._
import chisel3.util._

// chisel3.util.RRArbiter leaves its last grant unreset, so in simulation
// without register init its ready and bits go X once two inputs ask
class ResetRRArbiter[T <: Data](gen: T, n: Int)
    extends LockingRRArbiter[T](gen, n, 1) {
  override lazy val lastGrant =
    RegEnable(io.chosen, 0.U(log2Ceil(n).W), io.out.fire)
}

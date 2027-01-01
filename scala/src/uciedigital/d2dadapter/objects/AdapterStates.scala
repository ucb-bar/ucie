package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._

/** Steps of the bring-up, in order. */
object LinkInitState extends ChiselEnum {
  val INIT_START = Value(0x0.U(3.W))
  val RDI_BRINGUP = Value(0x1.U(3.W))
  val PARAM_EXCH = Value(0x2.U(3.W))
  val FDI_BRINGUP = Value(0x3.U(3.W))
  val INIT_DONE = Value(0x4.U(3.W))
}

/** Requests to the remote. All use MsgCode 03h, so only one may be open at a
  * time.
  */
object AdapterLSMRequest extends ChiselEnum {
  val none, active, linkReset, disable, l1, l2 = Value
}

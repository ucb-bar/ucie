package edu.berkeley.cs.uciedigital.phy.macros

import chisel3._
import chisel3.util._

/** One sideband RX bump's receiver, `sb_receiver`: the bump's ESD clamp and a
  * buffer, as a single cell, not inverting. A stand-in until its cell is
  * delivered. Port names match the clock receivers'; the physical flow connects
  * the supplies.
  */
class SbReceiver(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new Bundle {

    /** The bump. */
    val Vin = Input(Bool())

    /** What the sideband logic takes. */
    val Vout = Output(Bool())
  })

  override val desiredName = "sb_receiver"

  if (includeDefaultModels) {
    addResource("/vsrc/sb_receiver.v")
  }
}

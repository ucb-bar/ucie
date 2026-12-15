package edu.berkeley.cs.uciedigital.phy.macros

import chisel3._
import chisel3.util._

/** One sideband RX bump's receiver, the hard macro `sb_rx`: the bump's ESD
  * clamp and a buffer, as a single cell, not inverting. Port names match the
  * cell's; the physical flow connects the supplies.
  */
class SbReceiver(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new Bundle {

    /** The bump. */
    val D2D_RX = Input(Bool())

    /** What the sideband logic takes. */
    val Vout = Output(Bool())
  })

  override val desiredName = "sb_rx"

  if (includeDefaultModels) {
    addResource("/vsrc/sb_rx.v")
  }
}

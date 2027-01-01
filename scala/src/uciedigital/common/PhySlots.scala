package edu.berkeley.cs.uciedigital.common

import chisel3._
import chisel3.util._

/** Order of the Lanes in a training result, which depends on the number of
  * Lanes.
  */
case class PhySlots(numDataLanes: Int) {
  require(numDataLanes > 0)

  // Same order as in Phy, so a slot is the PHY's Lane index
  val valid: Int = numDataLanes
  val track: Int = numDataLanes + 1
  val clkP: Int = numDataLanes + 2
  val clkN: Int = numDataLanes + 3
  val count: Int = numDataLanes + 4
  val width: Int = log2Ceil(count)
}

/** Eye edges as sent on the sideband, 8 bits each. */
class EyeEdges extends Bundle {
  val left = UInt(8.W)
  val right = UInt(8.W)
}

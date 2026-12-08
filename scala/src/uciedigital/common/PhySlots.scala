/*
  The slot order of a training result, and the eye edges the sideband carries
 */

package edu.berkeley.cs.uciedigital.common

import chisel3._
import chisel3.util._

// Slot indices, and so the result bits, change with the Lane count
case class PhySlots(numDataLanes: Int) {
  require(numDataLanes > 0)

  // The order matches Phy.validLane, trackLane, clkPLane and clkNLane, so a
  // slot index is the PHY's lane index
  val valid: Int = numDataLanes
  val track: Int = numDataLanes + 1
  val clkP: Int = numDataLanes + 2
  val clkN: Int = numDataLanes + 3
  val count: Int = numDataLanes + 4
  val width: Int = log2Ceil(count)
}

// Each edge is 8 bits, for ours and the remote's alike
class EyeEdges extends Bundle {
  val left = UInt(8.W)
  val right = UInt(8.W)
}

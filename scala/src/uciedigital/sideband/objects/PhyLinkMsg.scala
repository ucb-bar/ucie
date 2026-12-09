/*
  Sideband messages from the Logical PHY to the remote's Logical PHY
 */

package edu.berkeley.cs.uciedigital.sideband

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.sideband._

object PhyLinkMsg {
  def create(
      base: MixedVec[UInt],
      msgInfo: UInt = 0.U(16.W),
      data: UInt = 0.U(64.W)
  ): UInt =
    SBMsgCreate(
      base,
      "PHY",
      "PHY",
      remote = true,
      msgInfo = msgInfo,
      data = data
    )
}

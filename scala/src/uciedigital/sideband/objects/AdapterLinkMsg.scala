package edu.berkeley.cs.uciedigital.sideband

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.sideband._

/** Creates and distinguishes the messages between the two Adapters. */
object AdapterLinkMsg {
  // Stall response only restarts the 8 ms timeout. SBMsgCompare ignores
  // MsgInfo, so the two forms are distinguished here. Only for messages with
  // defined values of MsgInfo, where any other value is neither form.
  val stallMsgInfo: UInt = "hFFFF".U(16.W)

  def create(base: MixedVec[UInt], data: UInt = 0.U(64.W)): UInt =
    SBMsgCreate(base, "D2D", "D2D", remote = true, data = data)

  def msgInfo(packet: UInt): UInt = packet(55, 40)

  def isRegular(packet: UInt, base: MixedVec[UInt]): Bool =
    SBMsgCompare(packet, base) && msgInfo(packet) === 0.U

  def isStall(packet: UInt, base: MixedVec[UInt]): Bool =
    SBMsgCompare(packet, base) && msgInfo(packet) === stallMsgInfo
}

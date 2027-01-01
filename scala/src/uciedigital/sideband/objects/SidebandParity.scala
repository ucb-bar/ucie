package edu.berkeley.cs.uciedigital.sideband

import chisel3._
import chisel3.util._

/** Parity of sideband packets, for sender and receiver. */
object SidebandParity {
  // Priority packets and Management Port messages with data have another header
  // format
  def usesDp(opcode: UInt): Bool =
    !(SBMsgOpcode.OpsThatDontUseDPField.map(_.asUInt === opcode).reduce(_ || _))

  // CP at [62] is the even parity of header bits [61:0], without CP and DP
  def cp(packet: UInt): Bool = packet(61, 0).xorR

  def cpWrong(packet: UInt): Bool = packet(62) ^ cp(packet)

  // DP at [63] is the even parity of the payload [127:64]
  def dp(packet: UInt, applies: Bool): Bool =
    Mux(applies, packet(127, 64), 0.U).xorR

  def set(packet: UInt): UInt =
    Cat(
      packet(127, 64),
      dp(packet, usesDp(packet(4, 0))),
      cp(packet),
      packet(61, 0)
    )

  case class Errors(cp: Bool, dp: Bool) {
    def any: Bool = cp || dp
  }

  // DP is 0 without a payload, so a set bit is an error
  def check(packet: UInt): Errors = {
    val opcode = packet(4, 0)

    val cpError = cpWrong(packet)

    val standardNoData = Seq(
      SBMsgOpcode.MemoryRead_32b,
      SBMsgOpcode.DMSRegisterRead_32b,
      SBMsgOpcode.ConfigurationRead_32b,
      SBMsgOpcode.MemoryRead_64b,
      SBMsgOpcode.DMSRegisterRead_64b,
      SBMsgOpcode.ConfigurationRead_64b,
      SBMsgOpcode.CompletionWithoutData,
      SBMsgOpcode.MessageWithoutData
    ).map(_.asUInt === opcode).reduce(_ || _)

    val doDp = usesDp(opcode)
    val expectedDp = packet(63)
    val dpError =
      Mux(standardNoData, expectedDp, doDp && (expectedDp ^ dp(packet, doDp)))

    Errors(cpError, dpError)
  }
}

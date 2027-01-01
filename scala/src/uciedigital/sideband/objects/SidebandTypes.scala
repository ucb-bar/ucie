package edu.berkeley.cs.uciedigital.sideband

import chisel3._

/** RAW for the pattern of SBINIT, PACKET for words with a header. */
object SBRxTxMode extends ChiselEnum {
  val RAW, PACKET = Value
}

/** Received word, and whether it arrived in RAW mode. */
class SbLinkRxWord(msgW: Int) extends Bundle {
  val data = UInt(msgW.W)
  val isRaw = Bool()
}

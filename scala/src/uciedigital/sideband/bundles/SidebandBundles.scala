package edu.berkeley.cs.uciedigital.sideband

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.SidebandParams

/** Bits of one packet. The clock is left out, as only the deserializer uses it.
  */
class SidebandLanes(sbMsgWidth: Int) extends Bundle {
  val data = Bits(sbMsgWidth.W)
}

/** Whole packets in both directions. */
class SidebandLaneIO(sbParams: SidebandParams) extends Bundle {
  val tx = Decoupled(new SidebandLanes(sbParams.sbNodeMsgWidth))
  val rx = Flipped(Decoupled(new SidebandLanes(sbParams.sbNodeMsgWidth)))
}

/** Half rate bits for the sideband drivers, which contain the 2:1 serializer.
  * `d0` is sent first, while `clk` is low, and `d1` second, while it is high.
  */
class SidebandTxPins(sbLinkWidth: Int) extends Bundle {
  val clk = Output(Clock())
  val d0 = Output(UInt(sbLinkWidth.W))
  val d1 = Output(UInt(sbLinkWidth.W))
  val fwClockD0 = Output(UInt(1.W))
  val fwClockD1 = Output(UInt(1.W))
}

/** Bits from the sideband receivers, with their forwarded clock. */
class SidebandRxPins(sbLinkWidth: Int) extends Bundle {
  val bits = Input(UInt(sbLinkWidth.W))
  val fwClock = Input(UInt(1.W))
}

/** Words that the Physical Layer has queued, and how many of them have left the
  * die. The counters wrap, which is unambiguous as only a few words fit in the
  * queue.
  */
class SidebandTxCount extends Bundle {
  val taken = UInt(3.W)
  val left = UInt(3.W)

  // High from the cycle after `fire` until the last bit of that word has left,
  // whatever is queued later
  def onTheWay(fire: Bool): Bool = {
    val mine = RegInit(0.U(left.getWidth.W))
    val waiting = RegInit(false.B)
    when(fire) {
      mine := taken + 1.U
      waiting := true.B
    }.elsewhen(left === mine) {
      waiting := false.B
    }
    waiting && left =/= mine
  }
}

/** Counts the words that enter the queue and those that leave. */
object SidebandTxCount {
  def apply(takes: Bool, leaves: Bool): SidebandTxCount = {
    val count = RegInit(0.U.asTypeOf(new SidebandTxCount))
    when(takes) { count.taken := count.taken + 1.U }
    when(leaves) { count.left := count.left + 1.U }
    count
  }
}

/** Sideband pins of the PHY. */
class SidebandPhyLinkIO(sbLinkWidth: Int) extends Bundle {
  val in = new SidebandRxPins(sbLinkWidth)
  val out = new SidebandTxPins(sbLinkWidth)
}

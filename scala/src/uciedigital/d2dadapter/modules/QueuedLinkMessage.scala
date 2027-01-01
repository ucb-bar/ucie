package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.sideband._

/** Tracks one kind of link management message in the Adapter's queue.
  *
  * If a Retrain makes the sender start again while its message is queued, the
  * next one has to wait, or the old one would count for it. A message whose
  * exchange is over is dropped, or the remote would take it for the next.
  */
private[d2dadapter] class QueuedLinkMessage(
    tx: AdapterSbTxIO,
    base: MixedVec[UInt],
    over: Bool = false.B
) {
  // Has left on RDI
  val left: Bool = tx.left.valid && SBMsgCompare(tx.left.bits, base)

  // Is in the queue, so the next one has to wait
  val waiting: Bool = RegInit(false.B)

  // Removes an old message once it is the next to leave
  private val stale = RegInit(false.B)
  val drop: Bool = stale && tx.next.valid && SBMsgCompare(tx.next.bits, base)

  when(tx.valid && tx.rdy && SBMsgCompare(tx.bits, base)) {
    waiting := true.B
  }.elsewhen(left || tx.dropped || drop) {
    waiting := false.B
  }
  when(!waiting || left || tx.dropped || drop) {
    stale := false.B
  }.elsewhen(over) {
    stale := true.B
  }
}

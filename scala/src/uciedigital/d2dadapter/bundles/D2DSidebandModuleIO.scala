package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.SidebandParams
import edu.berkeley.cs.uciedigital.sideband._

/** Whole packets between the Adapter's state machine and its sideband path. The
  * parity is set later.
  */
class D2DSidebandModuleIO(val sbParams: SidebandParams) extends Bundle {
  // Sent and received messages show here pinDelay cycles after their last beat
  // on RDI, which keeps their order
  val rcvValid = Output(Bool())
  val rcvBits = Output(UInt(sbParams.sbNodeMsgWidth.W))
  val sntValid = Input(Bool())
  val sntBits = Input(UInt(sbParams.sbNodeMsgWidth.W))
  val rdy = Output(Bool())

  // Header of a packet that has left on lp_cfg
  val left = Valid(UInt(64.W))

  // Header of the next message to send. `drop` removes it.
  val next = Valid(UInt(64.W))
  val drop = Input(Bool())
}

/** Delay of a message between the RDI pins and the state machine. */
object D2DSidebandModuleIO {
  // Keeps the node's parity check out of the LSM's timing paths
  val arrivalRegisters = 1

  // Events on RDI get the same delay, so that they stay in order with the
  // packets
  val pinDelay = SidebandInterfaceNode.arrivalDelay + arrivalRegisters
}

/** Message to the remote's Adapter.
  *
  * `rdy` only means that it is queued, and `left` that it has been sent. `drop`
  * removes the message on `next`. While `dropped` is high, all that still wait
  * are removed.
  */
class AdapterSbTxIO(val sbParams: SidebandParams) extends Bundle {
  val valid = Output(Bool())
  val bits = Output(UInt(sbParams.sbNodeMsgWidth.W))
  val rdy = Input(Bool())
  val left = Flipped(Valid(UInt(64.W)))
  val dropped = Input(Bool())
  val next = Flipped(Valid(UInt(64.W)))
  val drop = Output(Bool())
}

/** Message from the remote, valid for one cycle. */
class AdapterSbRxIO(val sbParams: SidebandParams) extends Bundle {
  val valid = Input(Bool())
  val bits = Input(UInt(sbParams.sbNodeMsgWidth.W))
}

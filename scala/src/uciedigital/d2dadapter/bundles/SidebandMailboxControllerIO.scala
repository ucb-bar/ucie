package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.{SidebandParams, UcieTiming}
import edu.berkeley.cs.uciedigital.regs._

/** Ports of the Adapter's register accesses over the sideband. What the state
  * of the Link means for them is decided outside.
  */
class SidebandMailboxControllerIO(val sbParams: SidebandParams) extends Bundle {
  val mailbox = Flipped(new MailboxToSideband)
  val regTarget = Flipped(new SidebandRegTargetIO)
  val timeoutCycles = Input(UInt(UcieTiming.timerWidth.W))
  val remoteRegAccessThreshold = Input(UInt(4.W))
  val linkReset = Input(Bool())
  val parityErrEvent = Input(Bool())

  val clearEngine = Input(Bool())
  val regCompleterFlush = Input(Bool())
  val newRdiEpoch = Input(Bool())
  val regTrafficEligible = Input(Bool())

  val rxValid = Input(Bool())
  val rxBits = Input(UInt(sbParams.sbNodeMsgWidth.W))

  // From FDI, not from RDI
  val rxFromFdi = Input(Bool())

  val rxReady = Output(Bool())

  // Packet from RDI ahead of the queues, with the same delay as txPacketLeft
  val rxArrived = Flipped(Valid(UInt(sbParams.sbNodeMsgWidth.W)))

  val completion = Valid(UInt(sbParams.sbNodeMsgWidth.W))
  val request = Valid(UInt(sbParams.sbNodeMsgWidth.W))
  val completionFire = Input(Bool())

  // This completion is for the Protocol Layer
  val completionLocal = Output(Bool())

  val requestFire = Input(Bool())
  val txCreditAvailable = Input(Bool())
  val txPacketCommit = Flipped(Valid(UInt(sbParams.sbNodeMsgWidth.W)))

  // Header of a packet whose last beat is on RDI
  val txPacketLeft = Flipped(Valid(UInt(64.W)))

  val remoteRegAccessTimeout = Output(Bool())
  val linkErrorRequest = Output(Bool())
}

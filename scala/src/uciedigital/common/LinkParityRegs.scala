package edu.berkeley.cs.uciedigital.common

import chisel3._

/** Settings of Runtime Link Testing, which sends parity between the flits. */
class LinkParityRegs extends Bundle {
  val txEnable = Bool()
  val rxEnable = Bool()

  // Code for the number of 64 byte parity blocks at a time
  val inserts = UInt(3.W)
}

/** Status of Runtime Link Testing. */
class LinkParityStatus extends Bundle {
  // Remote refused our request
  val nak = Bool()

  // Pulse for each Lane with a parity error
  val laneErrors = UInt(64.W)

  val txRuns = Bool()
  val rxRuns = Bool()
}

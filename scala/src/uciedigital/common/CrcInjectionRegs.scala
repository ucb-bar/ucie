package edu.berkeley.cs.uciedigital.common

import chisel3._

/** Settings for injecting CRC errors. */
class CrcInjectionRegs extends Bundle {
  // Number of bits to invert, 0 for none
  val enable = UInt(2.W)

  // Single flit, or one in every 8, 16 or 64
  val count = UInt(2.W)
}

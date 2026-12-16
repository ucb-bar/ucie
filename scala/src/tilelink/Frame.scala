package edu.berkeley.cs.uciedigital.tilelink

import chisel3._

// TL wire bundles
object UcieTLFrame {

  // A 32-byte TL bus. Narrower ports ride zero-extended; both dies need the same width.
  val dataBits = 256
  val beatBytes = dataBits / 8
}

class UcieTLBundleA extends Bundle {
  val opcode = UInt(3.W)
  val param = UInt(3.W)
  val size = UInt(4.W)
  val address = UInt(64.W) // to
  val mask = UInt((UcieTLFrame.dataBits / 8).W)
  val data = UInt(UcieTLFrame.dataBits.W)
  val source = UInt(8.W) // to
  val corrupt = Bool()
}

class UcieTLBundleD extends Bundle {
  // fixed fields during multibeat:
  val opcode = UInt(3.W)
  val param = UInt(2.W)
  val size = UInt(4.W)
  val data = UInt(UcieTLFrame.dataBits.W)
  val source = UInt(8.W) // to
  val sink = UInt(1.W) // from
  val denied = Bool() // implies corrupt iff *Data
  val corrupt = Bool()
}

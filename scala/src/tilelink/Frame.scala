package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._

/** The framed TileLink packets UcieTL exchanges with its partner die.
  *
  * A frame carries one A or D beat (or none) plus a credit return, with a
  * one-bit tag in bit 0 that says which channel's payload it holds: 1 for D,
  * 0 for A. Everything here is combinational; the flow control that decides
  * what goes in a frame lives in `UcieTLProtocol`.
  */
object UcieTLFrame {

  /** The wire is a 32-byte TL bus: a beat's `mask` and `data` lanes are those
    * of a 256-bit bus, so a byte at address `x` sits in lane `x % 32`. Both
    * dies' TL ports must be this wide (`UcieStreamingProtocol.connectTL`
    * checks); other widths would place bytes in different lanes.
    */
  val dataBits = 256
  val beatBytes = dataBits / 8

  /** Bits in a framed TL packet: the wider of the two channel payloads plus the
    * one-bit tag that says which channel it is. The mainband pads this out to
    * `numLanes * Phy.SerdesRatio` bits; the sideband shifts exactly this many.
    */
  def frameBits(creditBits: Int): Int =
    math.max(
      new UcieTXA(creditBits).getWidth,
      new UcieTXD(creditBits).getWidth
    ) + 1

  /** Frames a D payload if `isD`, else an A payload. */
  def apply(isD: Bool, d: UcieTXD, a: UcieTXA): UInt =
    Mux(isD, Cat(d.asUInt, 1.U), Cat(a.asUInt, 0.U))

  /** Whether `frame` carries a D payload rather than an A one. */
  def isD(frame: UInt): Bool = frame(0)

  /** The payload of `frame`, to be cast with `asTypeOf` to the channel's type. */
  def payload(frame: UInt): UInt = frame(frame.getWidth - 1, 1)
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

class UcieTXA(creditBits: Int = 5) extends Bundle {
  val tl_valid = Bool()
  val credit_valid = Bool()
  val credit_a = UInt(creditBits.W)
  val credit_d = UInt(creditBits.W)
  val tl = new UcieTLBundleA
}

class UcieTXD(creditBits: Int = 5) extends Bundle {
  val tl_valid = Bool()
  val credit_valid = Bool()
  val credit_a = UInt(creditBits.W)
  val credit_d = UInt(creditBits.W)
  val tl = new UcieTLBundleD
}

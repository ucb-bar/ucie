package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._

/** Positions of the header and the CRCs in each 256B format. */
object Flit256BLayout {
  import FlitFormatNumber._

  private def halvesAlone(format: Int) =
    format == LatOpt256B || format == LatOpt256BOptionalBytes

  // First header byte
  def headerByte(format: Int): Int = if (format == Std256BEndHeader) 236 else 0

  // First byte of each CRC
  def crcBytes(format: Int): Seq[Int] =
    if (halvesAlone(format)) Seq(126, 254) else Seq(252, 254)

  // Bytes that nobody uses
  def reserved(format: Int): Seq[Int] = format match {
    case LatOpt256B              => (122 to 125) ++ (244 to 253)
    case LatOpt256BOptionalBytes => Seq()
    case _                       => 242 to 251
  }
}

/** The two header bytes, the first one in the low bits. */
object FlitHeader {
  val bytes = 2

  // Marks our own flits, which are NOPs
  val adapterNop = 0.U(2.W)

  // Streaming flits and NOPs
  val regularType = 0.U(2.W)

  def protocolId(header: UInt): UInt = header(7, 6)
  def stack(header: UInt): Bool = header(5)
  def flitType(header: UInt): UInt = header(15, 14)

  // Reserved without Retry
  def command(header: UInt): UInt = header(13, 12)
  def number(header: UInt): UInt = Cat(header(3, 0), header(11, 8))

  // All other bits are 0 on Stack 0
  def pack(fromProtocol: UInt, retryOn: Bool, own: FlitSequence): UInt =
    Cat(
      regularType,
      Cat(own.command, own.number(3, 0)) & Fill(6, retryOn),
      protocolId(fromProtocol),
      0.U(2.W),
      own.number(7, 4) & Fill(4, retryOn)
    )
}

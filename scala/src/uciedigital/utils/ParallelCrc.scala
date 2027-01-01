package edu.berkeley.cs.uciedigital.utils

import chisel3._
import chisel3.util._

/** CRC of one bit at a time, from which the parallel one is derived. The
  * polynomial omits the leading term, so x^16 + x^15 + x^2 + 1 is 0x8005.
  */
class SerialCrc(val width: Int, polynomial: Int) {
  require(width > 0 && width < 31, "the state has to fit an Int")
  require((polynomial & 1) == 1, "a step can't be undone without the 1 term")

  private val mask = (1 << width) - 1

  def step(state: Int, bit: Int): Int = {
    val feedback = ((state >> (width - 1)) & 1) ^ bit
    val shifted = (state << 1) & mask
    if (feedback == 1) shifted ^ polynomial else shifted
  }

  // Reverses a step with a 0 bit
  def unstep(state: Int): Int =
    if ((state & 1) == 1) ((state ^ polynomial) >> 1) | (1 << (width - 1))
    else state >> 1

  // After `zeros` more 0 bits, or before them if negative
  def shift(state: Int, zeros: Int): Int =
    if (zeros >= 0) (0 until zeros).foldLeft(state)((s, _) => step(s, 0))
    else (0 until -zeros).foldLeft(state)((s, _) => unstep(s))

  // CRC of a 1 followed by `zeros` 0 bits
  def ofOne(zeros: Int): Int = shift(step(0, 1), zeros)

  // For a run of bits, the first with the most bits after it
  def ofOnes(count: Int, zerosBehind: Int): IndexedSeq[Int] =
    (1 until count)
      .scanLeft(ofOne(zerosBehind))((s, _) => step(s, 0))
      .reverse
      .toIndexedSeq
}

/** CRC of many bits per cycle, as an XOR tree. */
object ParallelCrc {
  // Only the groups with `keep` count. Gating the partial sums loads fewer
  // gates than gating the bits.
  def masked(
      bits: UInt,
      columns: IndexedSeq[Int],
      width: Int,
      groupBits: Int
  )(keep: Int => Bool): UInt = {
    require(bits.getWidth % groupBits == 0, "a group can't be cut")
    val sums = Seq.tabulate(bits.getWidth / groupBits) { g =>
      val first = g * groupBits
      val sum = ParallelCrc(
        bits(first + groupBits - 1, first),
        columns.slice(first, first + groupBits),
        width
      )
      sum & Fill(width, keep(g))
    }
    VecInit(
      Seq.tabulate(width)(out => VecInit(sums.map(_(out))).asUInt.xorR)
    ).asUInt
  }

  // CRC is linear, so it is the XOR of the CRCs of its single bits in
  // `columns`
  def apply(bits: UInt, columns: IndexedSeq[Int], width: Int): UInt = {
    require(bits.getWidth == columns.length, "each bit needs its column")
    VecInit(Seq.tabulate(width) { out =>
      val uses = columns.zipWithIndex.collect {
        case (column, i) if ((column >> out) & 1) == 1 => i
      }
      val mask = uses.foldLeft(BigInt(0))((m, i) => m.setBit(i))
      (bits & mask.U(columns.length.W)).xorR
    }).asUInt
  }
}

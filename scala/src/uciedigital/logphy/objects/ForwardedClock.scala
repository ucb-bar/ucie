package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._

/** Words of the forwarded clock and of Track at half and quarter rate, and the
  * park levels of the clock.
  */
object ForwardedClock {
  def periodUI(quarterRate: Boolean): Int = if (quarterRate) 4 else 2

  def phase1(i: Int, quarterRate: Boolean): Boolean = {
    val p = periodUI(quarterRate)
    (i % p) < (p / 2)
  }

  // Phase-2 is one UI behind Phase-1, which is the complement at half rate
  def phase2(i: Int, quarterRate: Boolean): Boolean = {
    val p = periodUI(quarterRate)
    phase1((i + p - 1) % p, quarterRate)
  }

  def word(
      serRatio: Int,
      quarterRate: Boolean,
      ui: (Int, Boolean) => Boolean
  ): UInt =
    VecInit(Seq.tabulate(serRatio)(i => ui(i, quarterRate).B)).asUInt

  // No phase continues from one word to the next, as both periods divide 8 UI
  def checked(serRatio: Int): Unit =
    require(
      serRatio % 8 == 0,
      s"serRatio must be a whole number of 8 UI frames, got $serRatio"
    )

  def clkPWord(serRatio: Int, quarterRate: Boolean): UInt = {
    checked(serRatio); word(serRatio, quarterRate, phase1)
  }

  def clkNWord(serRatio: Int, quarterRate: Boolean): UInt = {
    checked(serRatio); word(serRatio, quarterRate, phase2)
  }

  // Track pattern is aligned with Phase-1, so it is the word of CLKP
  def trackWord(serRatio: Int, quarterRate: Boolean): UInt =
    clkPWord(serRatio, quarterRate)

  // 8 UI of the pattern, with the first UI in the lowest bit
  def tile(
      quarterRate: Boolean,
      ui: (Int, Boolean) => Boolean
  ): BigInt =
    (0 until 8).foldLeft(BigInt(0)) { (acc, i) =>
      if (ui(i, quarterRate)) acc.setBit(i) else acc
    }

  val TileUI = 8
  def clkPTile(quarterRate: Boolean): BigInt = tile(quarterRate, phase1)
  def clkNTile(quarterRate: Boolean): BigInt = tile(quarterRate, phase2)

  def clkP(serRatio: Int, quarterRate: Bool): UInt =
    Mux(quarterRate, clkPWord(serRatio, true), clkPWord(serRatio, false))

  def clkN(serRatio: Int, quarterRate: Bool): UInt =
    Mux(quarterRate, clkNWord(serRatio, true), clkNWord(serRatio, false))

  def track(serRatio: Int, quarterRate: Bool): UInt =
    Mux(quarterRate, trackWord(serRatio, true), trackWord(serRatio, false))

  // Differential low at half rate, and both low at quarter rate
  def parkPair(high: Bool, quarterRate: Bool): (Bool, Bool) =
    (high, Mux(quarterRate, high, !high))

  def parkWord(serRatio: Int, level: Bool): UInt = Fill(serRatio, level)
}

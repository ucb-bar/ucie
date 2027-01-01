package edu.berkeley.cs.uciedigital.logphy

import chisel3._

/** Training patterns and their words for each serializer ratio, used by both
  * the writer and the reader.
  */
object PatternDefs {

  // 16 clock cycles, then 8 cycles low, with the first UI in the lowest bit
  val clkRepairWidth = 48
  val clkRepair = BigInt("000055555555", 16)

  // 4 UI high, then 4 UI low
  val valTrainWidth = 8
  val valTrain = BigInt("00001111", 2)

  // `0101`, the 8 bit Lane ID, then `0101`
  val perLaneIdWidth = 16

  // `1010` is `0101` with the first UI in the lowest bit
  def perLaneId(lane: Int): BigInt =
    (BigInt("1010", 2) << 12) | (BigInt(lane & 0xff) << 4) | BigInt("1010", 2)

  // Same pattern from the middle of an ID on
  def perLaneIdLate(lane: Int): BigInt = {
    val half = perLaneIdWidth / 2
    val id = perLaneId(lane)
    (id >> half) | ((id & ((BigInt(1) << half) - 1)) << half)
  }

  // Clock pattern of SBINIT, 64 UI of alternating bits
  val sbInitClock = BigInt("5555555555555555", 16)

  // Words of a pattern that repeats without a pause, until the words also
  // repeat. The writer and the reader have to use the same sequence.
  def repeatedPatternValues(
      pattern: BigInt,
      patternWidth: Int,
      serRatio: Int
  ): Seq[BigInt] = {
    val numPhases =
      patternWidth / BigInt(patternWidth).gcd(BigInt(serRatio)).toInt
    Seq.tabulate(numPhases) { phase =>
      (0 until serRatio)
        .filter(bit => pattern.testBit((phase * serRatio + bit) % patternWidth))
        .foldLeft(BigInt(0))(_ setBit _)
    }
  }

  def repeatedPatternWords(
      pattern: BigInt,
      patternWidth: Int,
      serRatio: Int
  ): Seq[UInt] =
    repeatedPatternValues(pattern, patternWidth, serRatio)
      .map(_.U(serRatio.W))
}

/** Patterns of the training. */
object PatternSelect extends ChiselEnum {
  val CLKREPAIR, VALTRAIN, PERLANEID, LFSR = Value
}

package edu.berkeley.cs.uciedigital.logphy

import chisel3._

/** Framing of the Valid Lane in groups of 8 UI, 0x0F for a byte and 0x00 for
  * idle.
  */
object ValidFraming {
  val GroupUI = 8
  val DataGroup = 0x0f

  def framePattern(serRatio: Int): UInt =
    VecInit(Seq.tabulate(serRatio)(i => ((i % GroupUI) < 4).B)).asUInt

  // For each group, as a burst can start or end within a word
  def groups(valid: UInt, serRatio: Int): Seq[UInt] =
    Seq.tabulate(serRatio / GroupUI)(g =>
      valid(GroupUI * g + GroupUI - 1, GroupUI * g)
    )

  def hasData(valid: UInt, serRatio: Int): Bool =
    groups(valid, serRatio).map(_ === DataGroup.U(GroupUI.W)).reduce(_ || _)

  // Detects a rotation by part of a group, but not one by whole groups
  def isBad(valid: UInt, serRatio: Int): Bool =
    groups(valid, serRatio)
      .map(g => g =/= DataGroup.U(GroupUI.W) && g =/= 0.U(GroupUI.W))
      .reduce(_ || _)
}

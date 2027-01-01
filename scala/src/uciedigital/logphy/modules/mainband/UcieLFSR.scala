package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.AfeParams
import edu.berkeley.cs.uciedigital.utils._

/** Polynomial and Lane seeds of the spec. */
object UcieLFSR {
  // X23 + X21 + X16 + X8 + X5 + X2 + 1, without the X23 term
  val polynomial = 0x210125

  val lfsrWidth = 23

  // Without the seeds of RD0 to RD3, as a Standard Package has no redundant
  // Lanes
  val laneSeeds = List(
    0x1dbfbc, 0x0607bb, 0x1ec760, 0x18c0db, 0x010f12, 0x19cfc9, 0x0277ce,
    0x1bb807
  )

  def seedFor(lane: Int): Int = laneSeeds(lane % laneSeeds.length)
}

/** Mainband scrambler, with one LFSR for each Lane. The output is the part of
  * the sequence for the current word, and a step advances it by `groups` groups
  * of 8 UI. A reset has priority over a step and is visible one cycle later.
  */
class UcieLFSR(afeParams: AfeParams) extends Module {
  val groupUi = ValidFraming.GroupUI
  require(
    afeParams.mbSerializerRatio % groupUi == 0,
    "the scrambler steps by whole Valid groups"
  )
  val groupsPerWord = afeParams.mbSerializerRatio / groupUi

  val io = IO(new Bundle {
    val increment = Input(Vec(afeParams.mbLanes, Bool()))

    val groups = Input(UInt(log2Ceil(groupsPerWord + 1).W))
    val resetLfsr = Input(Vec(afeParams.mbLanes, Bool()))
    val lfsrOutput =
      Output(Vec(afeParams.mbLanes, UInt(afeParams.mbSerializerRatio.W)))
  })

  val seeds =
    (for (i <- 0 until afeParams.mbLanes) yield UcieLFSR.seedFor(i)).toList

  val lfsr = seeds.map(seed =>
    Module(
      new GroupSteppedLFSR(
        seed = seed,
        lfsrWidth = UcieLFSR.lfsrWidth,
        groupWidth = groupUi,
        maxGroups = groupsPerWord,
        polynomial = UcieLFSR.polynomial,
        seedAtOnce = false
      )
    )
  )
  for (i <- 0 until lfsr.length) {
    lfsr(i).io.resetLfsr := io.resetLfsr(i)
    lfsr(i).io.steps := Mux(io.increment(i), io.groups, 0.U)
    io.lfsrOutput(i) := lfsr(i).io.lfsrOutput
  }
}

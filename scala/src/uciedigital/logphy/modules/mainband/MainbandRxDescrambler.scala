package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.AfeParams
import edu.berkeley.cs.uciedigital.utils._

/** Descrambles the received words in the same cycle.
  *
  * Remote's scrambler doesn't advance in idle groups, so this one advances only
  * for groups with data, and in training for the `wordGroups` from the pattern
  * reader. After a reset the word of the seed is available at once, as the
  * remote's first word may arrive with it.
  */
class MainbandRxDescrambler(afeParams: AfeParams) extends Module {
  val nLanes = afeParams.mbLanes
  val serRatio = afeParams.mbSerializerRatio
  val groupUi = ValidFraming.GroupUI
  val groups = serRatio / groupUi

  val io = IO(new Bundle {
    val in = Input(new MainbandLanes(nLanes, serRatio))
    val advance = Input(Bool())
    val advanceWord = Input(Bool())
    val wordGroups = Input(UInt(log2Ceil(groups + 1).W))
    val resetLfsr = Input(Bool())
    val out = Output(new MainbandLanes(nLanes, serRatio))
    val lfsrOutput = Output(Vec(nLanes, UInt(serRatio.W)))
  })

  val dataGroups = ValidFraming
    .groups(io.in.valid, serRatio)
    .map(_ === ValidFraming.DataGroup.U(groupUi.W))

  // In training, the groups that the remote sent in a word, all of them except
  // at the end of a burst
  val steps = Mux(
    io.advanceWord,
    io.wordGroups,
    Mux(io.advance, PopCount(dataGroups), 0.U)
  )

  io.out := io.in
  for (lane <- 0 until nLanes) {
    val lfsr = Module(
      new GroupSteppedLFSR(
        seed = UcieLFSR.seedFor(lane),
        lfsrWidth = UcieLFSR.lfsrWidth,
        groupWidth = groupUi,
        maxGroups = groups,
        polynomial = UcieLFSR.polynomial
      )
    )
    lfsr.io.steps := steps
    lfsr.io.resetLfsr := io.resetLfsr
    io.lfsrOutput(lane) := lfsr.io.lfsrOutput

    val stream = lfsr.io.lfsrOutput.asTypeOf(Vec(groups, UInt(groupUi.W)))
    val clear = Seq.tabulate(groups) { g =>
      val mask =
        if (g == 0) stream(0)
        else VecInit(stream.take(g + 1))(PopCount(dataGroups.take(g)))
      io.in.data(lane)(groupUi * g + groupUi - 1, groupUi * g) ^ mask
    }
    io.out.data(lane) := Cat(clear.reverse)
  }
}

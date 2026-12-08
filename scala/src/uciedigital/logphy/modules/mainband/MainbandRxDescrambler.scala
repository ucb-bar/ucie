/*
  The RX descrambler. The remote's scrambler holds through idle groups, so
  this one steps 8 UI per data group, not per word.
 */

package edu.berkeley.cs.uciedigital.logphy

import edu.berkeley.cs.uciedigital.utils._
import chisel3._
import chisel3.util._

class MainbandRxDescrambler(afeParams: AfeParams) extends Module {
  val nLanes = afeParams.mbLanes
  val serRatio = afeParams.mbSerializerRatio
  val groupUi = ValidFraming.GroupUI
  val groups = serRatio / groupUi

  val io = IO(new Bundle {
    val in = Input(new MainbandLanes(nLanes, serRatio))
    val advance = Input(Bool())
    val advanceWord = Input(Bool())
    val resetLfsr = Input(Bool())
    val out = Output(new MainbandLanes(nLanes, serRatio))
    val lfsrOutput = Output(Vec(nLanes, UInt(serRatio.W)))
  })

  val dataGroups = ValidFraming
    .groups(io.in.valid, serRatio)
    .map(_ === ValidFraming.DataGroup.U(groupUi.W))
  // Training steps whole words
  val steps = Mux(
    io.advanceWord,
    groups.U,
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

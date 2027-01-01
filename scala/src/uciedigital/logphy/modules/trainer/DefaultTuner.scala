package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import edu.berkeley.cs.uciedigital.config.AfeParams

/** Hardware tuner for a PHY with fixed codes.
  *
  * It runs no test, which the spec allows if none is needed, and answers each
  * request for a phase or a calibration at once. The Link is then limited to 4
  * GT/s, unless software confirms that the codes are valid for every rate. It
  * has no state, so it needs no clock and adds no cycle to any answer.
  */
class DefaultTuner(afeParams: AfeParams) extends RawModule {
  val io = IO(new TunerIO(afeParams))

  // Every state with a test ends at once, and the remote's Rx eye sweep after
  // one step. The trainer takes a finish only in those cases, so this can stay
  // high.
  io.finish := true.B

  // Codes are fixed, so there is nothing to change
  io.phaseDone := io.phaseReq.valid
  io.calDone := io.calPending

  // Eye isn't measured, so the remote is told 0 for both edges
  io.ourEdges := 0.U.asTypeOf(io.ourEdges)

  io.job.valid := false.B
  io.job.bits := 0.U.asTypeOf(io.job.bits)
  io.abort := false.B
  io.repeat := false.B
  io.fail := false.B
  io.result.ready := true.B
}

/*
  The hardware tuner a PHY with fixed codes uses. It skips every operation,
  which the spec allows, so the link trains on the PHY's reset codes.
 */

package edu.berkeley.cs.uciedigital.logphy

import chisel3._

// No state, so it needs no clock and adds no cycle to any answer
class DefaultTuner(afeParams: AfeParams) extends RawModule {
  val io = IO(new TunerIO(afeParams))

  // Every sub-state with an operation ends at once, and the remote's Rx eye
  // sweep after one step. The trainer takes a finish only there, so it can
  // stay up.
  io.finish := true.B

  // The phase and the calibration are already as good as they get
  io.phaseDone := io.phaseReq.valid
  io.calDone := io.calPending

  // No eye is learned, so the remote is told 0 and 0
  io.ourEdges := 0.U.asTypeOf(io.ourEdges)

  io.job.valid := false.B
  io.job.bits := 0.U.asTypeOf(io.job.bits)
  io.abort := false.B
  io.repeat := false.B
  io.fail := false.B
  io.result.ready := true.B
}

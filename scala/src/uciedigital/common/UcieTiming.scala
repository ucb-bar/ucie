/*
  The spec's timeouts in cycles of the 800 MHz sideband clock
 */

package edu.berkeley.cs.uciedigital.common

object UcieTiming {
  val sidebandFreqHz: Long = 800000000L

  def cyclesFor(seconds: Double): Int = {
    val cycles = sidebandFreqHz * seconds
    require(cycles >= 1.0, s"$seconds s is shorter than one sideband bit time")
    cycles.toInt
  }

  // Each state has an 8 ms residency timeout, -0% and +50%
  val trainingTimeoutCycles: Int = cyclesFor(0.008)

  // RESET holds for at least 4 ms on every entry
  val resetMinResidencyCycles: Int = cyclesFor(0.004)

  // LinkError holds for at least 16 ms
  val linkErrorMinResidencyCycles: Int = cyclesFor(0.016)

  // A PMNAK goes out no earlier than 1 us and no later than 2 us after a PM
  // request, and the requester may retry 2 us after a PMNAK.
  val pmNakFloorCycles: Int = cyclesFor(0.000001)
  val pmResponseDeadlineCycles: Int = cyclesFor(0.000002)
  val pmRetryFloorCycles: Int = cyclesFor(0.000002)
}

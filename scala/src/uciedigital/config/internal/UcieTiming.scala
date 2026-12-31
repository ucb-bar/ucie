package edu.berkeley.cs.uciedigital.config

/** Spec's times in cycles of the 800 MHz sideband clock. */
object UcieTiming {
  val sidebandFreqHz: Long = 800000000L

  def cyclesFor(seconds: Double): Int = {
    val cycles = sidebandFreqHz * seconds
    require(cycles >= 1.0, s"$seconds s is shorter than one sideband bit time")
    cycles.toInt
  }

  // At 4 GT/s, the slowest rate
  def slowestWordCycles(serRatio: Int): Int = (serRatio + 4) / 5

  // Divided clock without an edge for this long is parked. Covers a round
  // trip through both clocks at the slowest rate.
  def parkedAfterCycles(serRatio: Int): Int = 3 * serRatio

  // Holds 20 ms, for timers that software changes
  val timerWidth: Int = 24

  // 8 ms with -0% and +50%. The timer registers reset to this and to the
  // minimum times below.
  val trainingTimeoutCycles: Int = cyclesFor(0.008)

  // SBINIT sends for 1 ms and pauses for 1 ms
  val sbInitPhaseCycles: Int = cyclesFor(0.001)

  val resetMinResidencyCycles: Int = cyclesFor(0.004)

  val linkErrorMinResidencyCycles: Int = cyclesFor(0.016)

  // PMNAK leaves 1 us to 2 us after the request, and the next request may
  // follow after 2 us
  val pmNakFloorCycles: Int = cyclesFor(0.000001)
  val pmResponseDeadlineCycles: Int = cyclesFor(0.000002)
  val pmRetryFloorCycles: Int = cyclesFor(0.000002)
}

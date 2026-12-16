package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.simulator.scalatest.ChiselSim
import edu.berkeley.cs.uciedigital.logphy.PatternDefs
import org.scalatest.funspec.AnyFunSpec

import scala.util.Random

/** [[ClkRepairDetector]] on the clock repair pattern at every alignment,
  * sampled mid-UI, and on lanes that must fail. REPAIRCLK's own phase
  * (`set_repair_clk_phase`) keeps the samples off the partner's edges, so
  * nothing here samples on one.
  */
class ClkRepairDetectorSpec extends AnyFunSpec with ChiselSim {
  val n = 32
  val width = PatternDefs.clkRepairWidth

  def high(i: Int): Boolean =
    PatternDefs.clkRepair.testBit(Math.floorMod(i, width))

  /** The pattern from alignment `s`, one UI at a time. */
  def pattern(s: Int): Iterator[Boolean] =
    Iterator.from(0).map(u => high(s + u))

  /** UI in order, the earliest in bit 0. */
  def words(bits: Iterator[Boolean]): Iterator[BigInt] =
    bits
      .grouped(n)
      .map(_.zipWithIndex.collect { case (true, i) => BigInt(1) << i }.sum)

  /** Resets the detector, feeds `count` words and hands each word's index and
    * the detector's output after it to `check`.
    */
  def feed(c: ClkRepairDetector, ws: Iterator[BigInt], count: Int)(
      check: (Int, Boolean) => Unit
  ): Unit = {
    c.reset.poke(true.B)
    c.clock.step()
    c.reset.poke(false.B)
    for (k <- 0 until count) {
      c.io.word.poke(ws.next().U(n.W))
      c.clock.step()
      check(k, c.io.detected.peek().litToBoolean)
    }
  }

  describe("ClkRepairDetector") {
    it("holds from the third word at every alignment") {
      simulate(new ClkRepairDetector(n)) { c =>
        for (s <- 0 until width) {
          feed(c, words(pattern(s)), 40) { (k, detected) =>
            if (k >= 2) assert(detected, s"alignment $s, word $k")
          }
        }
      }
    }

    it("never passes a parked, stuck, free-running or data lane") {
      simulate(new ClkRepairDetector(n)) { c =>
        val rnd = new Random(2)
        val lanes = Seq(
          "parked" -> Iterator.continually(BigInt(0)),
          "stuck at 1" -> Iterator.continually((BigInt(1) << n) - 1),
          "free-running clock" -> Iterator.continually(BigInt("55555555", 16)),
          "data" -> Iterator.continually(BigInt(n, rnd))
        )
        for ((name, ws) <- lanes) {
          feed(c, ws, 2000) { (k, detected) =>
            assert(!detected, s"$name lane passed at word $k")
          }
        }
      }
    }
  }
}

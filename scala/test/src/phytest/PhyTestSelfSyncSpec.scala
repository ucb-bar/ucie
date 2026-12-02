package edu.berkeley.cs.uciedigital.phytest

import chisel3._
import chisel3.simulator.HasSimulator
import chisel3.simulator.HasSimulator.simulators.verilator
import chisel3.simulator.scalatest.ChiselSim

import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.Utils
import edu.berkeley.cs.uciedigital.phy.Phy

/** The self-synchronizing check, the auto-seeded check, the TX error injection
  * that proves the checkers count, and the LFSRs out of reset.
  */
class PhyTestSelfSyncSpec extends AnyFunSpec with ChiselSim {
  implicit val sim: HasSimulator =
    verilator(verilatorSettings = Utils.quietVerilatorSettings)

  import PhyTestRegLoopback._

  val numLanes = 4
  val scoredLanes = 0 to PhyTest.trackLane(numLanes)
  val patternLanes = scoredLanes.filter(_ != PhyTest.validLane(numLanes))
  val packets = 128

  /** Runs `packets` packets, optionally injecting one error on `injectLane`
    * halfway through, and returns the counts at `framing`.
    */
  def run(
      c: PhyTestRegLoopback,
      framing: Int = PhyTest.NominalFraming,
      injectLane: Option[Int] = None
  ): Seq[BigInt] = {
    strobe(c, c.io.regs.txExecute)
    c.clock.step(packets / 2)
    for (lane <- injectLane) {
      c.io.regs.txInjectLane.poke(lane.U)
      strobe(c, c.io.regs.txInjectError)
    }
    c.clock.step(packets / 2 + outputDelay)
    errors(c, framing)
  }

  describe("PhyTest error injection") {
    it("should count exactly the one flipped bit, on the lane it was sent on") {
      // The loopback lane isn't the target, so it counts nothing either.
      val lane = 2
      simulate(new PhyTestRegLoopback(numLanes)) { c =>
        setupLfsr(c)
        val counts = run(c, injectLane = Some(lane))
        for (l <- 0 until PhyTest.numTestLanes(numLanes)) {
          withClue(s"lane $l: ") {
            assert(counts(l) == (if (l == lane) 1 else 0))
          }
        }
      }
    }

    it("should frame one UI late when the first valid bit is dropped") {
      // Valid's bit 0 is the first one the RX sees, so flipping it in the
      // first packet aligns the RX a UI late: the case `rxBitErrorsEarly`
      // exists for.
      simulate(new PhyTestRegLoopback(numLanes)) { c =>
        setupLfsr(c)
        c.io.regs.txInjectLane.poke(PhyTest.validLane(numLanes).U)
        strobe(c, c.io.regs.txInjectError)
        val early = run(c, framing = PhyTest.EarlyFraming)
        val nominal = errors(c, PhyTest.NominalFraming)
        for (l <- scoredLanes) {
          withClue(s"lane $l: ") { assert(early(l) == 0) }
        }
        for (l <- patternLanes) {
          withClue(s"lane $l: ") { assert(nominal(l) > 0) }
        }
      }
    }
  }

  describe("PhyTest self-synchronizing check") {
    it("should score every pattern lane clean without the TX's seeds") {
      simulate(new PhyTestRegLoopback(numLanes)) { c =>
        // The RX's own LFSRs disagree with the TX on every lane, so the
        // seeded check reads about half the bits wrong.
        setupLfsr(c, rxSeed = lane => seed(lane + 7))
        c.io.regs.rxSelfSync.poke(true.B)
        val counts = run(c)
        for (l <- scoredLanes) {
          withClue(s"lane $l: ") { assert(counts(l) == 0) }
        }
        // The seeded check is still there, on the early and late counts.
        val early = errors(c, PhyTest.EarlyFraming)
        assert(patternLanes.forall(early(_) > 0))
      }
    }

    it("should read clean with the pattern a UI out from the valid edge") {
      simulate(new PhyTestRegLoopback(numLanes, dataDelay = true)) { c =>
        setupLfsr(c)
        c.io.regs.rxSelfSync.poke(true.B)
        val counts = run(c)
        for (l <- patternLanes) {
          withClue(s"lane $l: ") {
            // The first packet holds one bit from before the pattern, and
            // the first scored packet still depends on it through the
            // largest tap.
            assert(counts(l) <= 1)
          }
        }
      }
    }

    it("should score an inverted lane against its own stream") {
      // The RX's seeds disagree with the TX's, so only self-sync can read
      // the inverted lane clean. One flipped bit there still counts once per
      // term.
      val lane = 2
      simulate(new PhyTestRegLoopback(numLanes)) { c =>
        setupLfsr(c, rxSeed = lane => seed(lane + 7))
        c.io.regs.txLaneInvert.poke((1 << lane).U)
        c.io.regs.rxLaneInvert.poke((1 << lane).U)
        c.io.regs.rxSelfSync.poke(true.B)
        val counts = run(c, injectLane = Some(lane))
        for (l <- patternLanes) {
          withClue(s"lane $l: ") {
            assert(
              counts(l) == (if (l == lane) 1 + PhyTest.LfsrTaps.size else 0)
            )
          }
        }
      }
    }

    it("should count a single bit error once per term of the recurrence") {
      val lane = 1
      simulate(new PhyTestRegLoopback(numLanes)) { c =>
        setupLfsr(c)
        c.io.regs.rxSelfSync.poke(true.B)
        val counts = run(c, injectLane = Some(lane))
        for (l <- patternLanes) {
          withClue(s"lane $l: ") {
            assert(
              counts(l) == (if (l == lane) 1 + PhyTest.LfsrTaps.size else 0)
            )
          }
        }
      }
    }
  }

  describe("PhyTest LFSRs out of reset") {

    /** The first two data words on each pattern lane of a finite LFSR run, data
      * lanes then track, each pair as one number. The reset seeds differ only
      * in their low bits, which go out second, so every lane's first word is
      * the same.
      */
    def firstWords(c: PhyTestRegLoopback): Seq[BigInt] = {
      val r = c.io.regs
      r.testTarget.poke(TestTarget.mainband)
      r.mainbandMode.poke(BandMode.manual)
      r.txTestMode.poke(TxTestMode.lfsr)
      r.txDataMode.poke(DataMode.finite)
      r.txPacketsToSend.poke(4.U)
      r.txValid.poke(validWord.U)
      r.txValidLaneSel.poke(Phy.defaultValidLaneSel(numLanes).U)
      strobe(c, r.txExecute)
      var waited = 0
      while (c.io.tx.valid.peek().litValue == 0) {
        c.clock.step()
        waited += 1
        assert(waited < 64, "no data word went out")
      }
      def words = c.io.tx.data.map(_.peek().litValue) :+
        c.io.tx.track.peek().litValue
      val first = words
      c.clock.step()
      assert(c.io.tx.valid.peek().litValue != 0, "the run stopped after a word")
      first.zip(words).map { case (a, b) => (b << Phy.SerdesRatio) | a }
    }

    it("should send each lane's reset seed, as an FSM reset loads it") {
      // A run started straight out of reset, with no FSM reset: the LFSRs'
      // own reset value. The seed registers here read 0, so the LFSRs keep
      // it.
      var fromReset = Seq.empty[BigInt]
      simulate(new PhyTestRegLoopback(numLanes)) { c =>
        fromReset = firstWords(c)
      }
      var fromSeeds = Seq.empty[BigInt]
      simulate(new PhyTestRegLoopback(numLanes)) { c =>
        for (lane <- 0 until PhyTest.numTestLanes(numLanes)) {
          c.io.regs.txLfsrSeed(lane).poke(PhyTest.defaultLfsrSeed(lane).U)
        }
        strobe(c, c.io.regs.txFsmRst)
        fromSeeds = firstWords(c)
      }
      assert(fromReset == fromSeeds)
      assert(
        fromReset.distinct.size == fromReset.size,
        "two lanes sent one stream"
      )
    }
  }

  describe("PhyTest auto-seeded check") {
    it("should score every pattern lane clean without the TX's seeds") {
      simulate(new PhyTestRegLoopback(numLanes)) { c =>
        setupLfsr(c, rxSeed = lane => seed(lane + 7))
        c.io.regs.rxAutoSeed.poke(true.B)
        val counts = run(c)
        for (l <- scoredLanes) {
          withClue(s"lane $l: ") { assert(counts(l) == 0) }
        }
      }
    }

    it("should read clean with the pattern a UI out from the valid edge") {
      // The first packet holds a bit from before the pattern. It isn't used
      // for the seed.
      simulate(new PhyTestRegLoopback(numLanes, dataDelay = true)) { c =>
        setupLfsr(c)
        c.io.regs.rxAutoSeed.poke(true.B)
        val counts = run(c)
        for (l <- patternLanes) {
          withClue(s"lane $l: ") { assert(counts(l) == 0) }
        }
      }
    }

    it("should count a single bit error once") {
      val lane = 1
      simulate(new PhyTestRegLoopback(numLanes)) { c =>
        setupLfsr(c)
        c.io.regs.rxAutoSeed.poke(true.B)
        val counts = run(c, injectLane = Some(lane))
        for (l <- patternLanes) {
          withClue(s"lane $l: ") {
            assert(counts(l) == (if (l == lane) 1 else 0))
          }
        }
      }
    }

    it("should seed an inverted lane from its stream inverted back") {
      val lane = 2
      simulate(new PhyTestRegLoopback(numLanes)) { c =>
        setupLfsr(c, rxSeed = lane => seed(lane + 7))
        c.io.regs.txLaneInvert.poke((1 << lane).U)
        c.io.regs.rxLaneInvert.poke((1 << lane).U)
        c.io.regs.rxAutoSeed.poke(true.B)
        val counts = run(c)
        for (l <- patternLanes) {
          withClue(s"lane $l: ") { assert(counts(l) == 0) }
        }
      }
    }

    it("should fail a lane of zeros, which self-sync passes") {
      val lane = 0
      simulate(new PhyTestRegLoopback(numLanes)) { c =>
        setupLfsr(c)
        c.io.regs.txFixedWord.poke(0.U)
        c.io.regs.txLaneFixed.poke((1 << lane).U)
        c.io.regs.rxAutoSeed.poke(true.B)
        val counts = run(c)
        // About half of every scored bit.
        assert(counts(lane) > packets * Phy.SerdesRatio / 8)
        for (l <- patternLanes.filter(_ != lane)) {
          withClue(s"lane $l: ") { assert(counts(l) == 0) }
        }
      }
    }
  }
}

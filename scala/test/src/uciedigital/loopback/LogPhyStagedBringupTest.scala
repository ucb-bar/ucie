package edu.berkeley.cs.uciedigital.loopback

import chisel3._
import chisel3.simulator.scalatest.ChiselSim
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.rdi._
import org.scalatest.funspec.AnyFunSpec

import scala.collection.mutable.ArrayBuffer

/** Walks two cross-wired LogicalPhy instances up the link training state
  * machine, one state per test, from RESET to ACTIVE and then across the
  * mainband.
  *
  * The tests follow the LTSM in order:
  *
  * RESET -> SBINIT -> MBINIT -> MBTRAIN -> LINKINIT -> ACTIVE -> data
  *
  * Every test is a cold start that climbs to the state it names, so the tests
  * are independent and the first failing test names the first state the link
  * cannot reach.
  *
  * Only die 0 takes the software trigger. Die 1 has to wake on the sideband
  * clock pattern die 0 transmits, which is the arrival order two chiplets
  * actually see and which a testbench that pulses both dies together would
  * hide.
  */
class LogPhyStagedBringupTest extends AnyFunSpec with ChiselSim {

  // The LTSM asserts on substates the link passes through on its way up.
  private val firtoolOpts = Array[String]()

  // Both dies come out of a reset several cycles long, as a chip's is. With
  // ChiselSim's single cycle, a sideband serializer's state from before reset
  // can put one forwarded clock edge on the partner's bump after the
  // partner's receiver has left reset, which strands it mid-word until its
  // deserializer timeout latches.
  private val chipResetCycles = 8

  // The LTSM holds RESET for half of its 6.4M-cycle substate timeout.
  private val resetWait = 3200000

  // Cycle budgets per milestone, sized to the sideband exchanges each one runs.
  private val sbinitEntryCycles = 4096
  private val sidebandCycles = 400000
  private val mbInitCycles = 800000
  private val mbTrainCycles = 1500000
  private val rdiFlagCycles = 4096

  private val rdiWordBits = 512
  private val burstLength = 4

  // The forward bring-up path. A die that derails into TRAINERROR, PHYRETRAIN
  // or L1_L2 is not on this list, so it never satisfies a milestone.
  private val forwardPath = Seq(
    LTState.sRESET,
    LTState.sSBINIT,
    LTState.sMBINIT,
    LTState.sMBTRAIN,
    LTState.sLINKINIT,
    LTState.sACTIVE
  )

  // ---------------------------------------------------------------------------
  // Observing and stepping
  // ---------------------------------------------------------------------------

  /** Both dies, as "die0=MBINIT/MBINIT_REPAIRCLK, die1=TRAINERROR/TRAINERROR".
    */
  private def states(h: LogPhyLoopbackHarness): String =
    (0 until 2)
      .map { die =>
        s"die$die=${h.io.ltState(die).peek()}/${h.io.ltsmState(die).peek()}"
      }
      .mkString(", ")

  private def bothDies(check: Int => Boolean): Boolean = check(0) && check(1)

  private def expectNoSbFault(
      h: LogPhyLoopbackHarness,
      die: Int,
      what: String
  ): Unit = {
    val bits = h.io.sbFaults(die).peek().litValue
    assert(
      bits == 0,
      s"die $die: $what: ${LoopbackPhy.describeSbFaults(bits)}, first " +
        s"header 0x${h.io.sbFirstFault(die).peek().litValue.toString(16)}"
    )
  }

  /** True once both dies are at `target` or past it on the forward path. */
  private def reached(
      h: LogPhyLoopbackHarness,
      target: LTState.Type
  ): Boolean = {
    val goal = forwardPath.indexOf(target)
    bothDies { die =>
      val at = h.io.ltState(die).peek().litValue
      forwardPath.indexWhere(_.litValue == at) >= goal
    }
  }

  /** True once a die has left the forward path, which it cannot come back from
    * on its own. A training error drains back to RESET, so a test that kept
    * stepping would report RESET and hide where the link actually broke.
    */
  private def derailed(h: LogPhyLoopbackHarness): Boolean =
    (0 until 2).exists { die =>
      val at = h.io.ltState(die).peek().litValue
      !forwardPath.exists(_.litValue == at)
    }

  /** Step until `done` holds, then fail naming the milestone if it never did.
    */
  private def stepUntil(
      h: LogPhyLoopbackHarness,
      limit: Int,
      milestone: String
  )(
      done: => Boolean
  ): Unit = {
    var left = limit
    while (left > 0 && !done && !derailed(h)) {
      h.clock.step(1)
      left -= 1
    }
    assert(done, s"$milestone was not reached: ${states(h)}")
  }

  private def climbTo(
      h: LogPhyLoopbackHarness,
      target: LTState.Type,
      limit: Int
  ): Unit =
    stepUntil(h, limit, s"$target")(reached(h, target))

  /** Sit out the hardware reset wait, then trigger die 0 alone. */
  private def coldStart(h: LogPhyLoopbackHarness): Unit = {
    for (die <- 0 until 2) {
      h.io.lpStateReq(die).poke(RDIStateReq.nop)
      h.io.swStartLinkTraining(die).poke(false.B)
      h.io.pwrGood(die).poke(true.B)
    }
    h.clock.step(resetWait + 128)
    for (die <- 0 until 2) {
      h.io.ltState(die).expect(LTState.sRESET, "no training without a trigger")
    }
    h.io.swStartLinkTraining(0).poke(true.B)
    h.clock.step(4)
    h.io.swStartLinkTraining(0).poke(false.B)
  }

  /** The Adapter's part of the RDI bring-up: once the PHY shows inband
    * presence, the NOP held from reset becomes Active on both dies.
    */
  private def requestRdiActive(h: LogPhyLoopbackHarness): Unit = {
    stepUntil(h, rdiFlagCycles, "inband presence")(
      bothDies(h.io.plInbandPres(_).peekBoolean())
    )
    for (die <- 0 until 2) h.io.lpStateReq(die).poke(RDIStateReq.active)
  }

  /** Climb all the way to a live link, which every ACTIVE-level test needs. */
  private def bringUpToActive(h: LogPhyLoopbackHarness): Unit = {
    coldStart(h)
    climbTo(h, LTState.sSBINIT, sbinitEntryCycles)
    climbTo(h, LTState.sMBINIT, sidebandCycles)
    climbTo(h, LTState.sMBTRAIN, mbInitCycles)
    climbTo(h, LTState.sLINKINIT, mbTrainCycles)
    requestRdiActive(h)
    climbTo(h, LTState.sACTIVE, sidebandCycles)
  }

  // ---------------------------------------------------------------------------
  // Mainband data
  // ---------------------------------------------------------------------------

  /** A word tagged by die and sequence number, so a swapped, stale or
    * lane-permuted word each fail differently.
    */
  private def payload(die: Int, seq: Int): BigInt =
    (0 until rdiWordBits / 16).foldLeft(BigInt(0)) { (acc, i) =>
      val half =
        ((die + 1) << 12) | ((seq + 1) << 8) | ((i * 7 + die * 3 + seq) & 0xff)
      acc | (BigInt(half & 0xffff) << (i * 16))
    }

  /** Send each die's words back to back, collecting what each die receives
    * until the link has been quiet a while, and check every word arrives once,
    * in order and byte for byte. The mainband path has some cycles of latency,
    * so arrival is not in the cycle a word is taken.
    */
  private def transfer(
      h: LogPhyLoopbackHarness,
      words: Seq[Seq[BigInt]]
  ): Unit = {
    val pending = words.map(_.to(ArrayBuffer))
    val got = Seq.fill(2)(ArrayBuffer.empty[BigInt])
    var quiet = 0
    var left = rdiFlagCycles
    while ((pending.exists(_.nonEmpty) || quiet < 64) && left > 0) {
      for (die <- 0 until 2) {
        val send = pending(die).nonEmpty
        h.io.lpValid.get(die).poke(send.B)
        h.io.lpIrdy.get(die).poke(send.B)
        if (send) h.io.lpData.get(die).poke(pending(die).head.U(rdiWordBits.W))
      }
      val taken = (0 until 2).map { die =>
        pending(die).nonEmpty && h.io.plTrdy(die).peekBoolean()
      }
      for (die <- 0 until 2) {
        assert(!h.io.plError(die).peekBoolean(), s"die $die raised pl_error")
        if (h.io.plValid(die).peekBoolean()) {
          got(die) += h.io.plData.get(die).peek().litValue
        }
      }
      h.clock.step(1)
      left -= 1
      for (die <- 0 until 2) if (taken(die)) pending(die).remove(0)
      if (pending.forall(_.isEmpty)) quiet += 1
    }
    for (die <- 0 until 2) {
      h.io.lpValid.get(die).poke(false.B)
      h.io.lpIrdy.get(die).poke(false.B)
    }
    assert(
      pending.forall(_.isEmpty),
      s"the RDI never took every word: ${states(h)}"
    )
    for (from <- 0 until 2) {
      val to = 1 - from
      assert(
        got(to) == words(from),
        s"die $from to die $to: sent ${words(from).size} words, " +
          s"received ${got(to).size}" +
          (if (got(to).size == words(from).size) ", corrupted or reordered"
           else "")
      )
    }
  }

  // ---------------------------------------------------------------------------
  // The ladder
  // ---------------------------------------------------------------------------

  describe("LogicalPhy link training") {

    // Die 0 alone is triggered. Die 1 has to count two clock patterns off the
    // sideband to wake, which is the arrival order two chiplets actually see.
    it("Stage 1: reaches SBINIT") {
      simulate(
        new LogPhyLoopbackHarness(),
        firtoolOpts = firtoolOpts,
        additionalResetCycles = chipResetCycles
      ) { h =>
        coldStart(h)
        climbTo(h, LTState.sSBINIT, sbinitEntryCycles)
        for (die <- 0 until 2) {
          h.io.ltsmState(die).expect(LTSMState.sSBINIT)
          h.io.plPhyInRecenter(die).expect(true.B)
          h.io.plStateSts(die).expect(RDIState.reset)
          h.io.trainingTimedout(die).expect(false.B)
        }
      }
    }

    it("Stage 2: completes SBINIT") {
      simulate(
        new LogPhyLoopbackHarness(),
        firtoolOpts = firtoolOpts,
        additionalResetCycles = chipResetCycles
      ) { h =>
        coldStart(h)
        climbTo(h, LTState.sSBINIT, sbinitEntryCycles)
        climbTo(h, LTState.sMBINIT, sidebandCycles)
        for (die <- 0 until 2) {
          expectNoSbFault(h, die, "sideband fault during SBINIT")
          h.io.trainingTimedout(die).expect(false.B)
          h.io.plTrainError(die).expect(false.B)
        }
      }
    }

    // Both dies advertise the same all-zero parameters, so this only proves the
    // exchange runs. Real interoperability needs dies that differ.
    it("Stage 3: negotiates PHY parameters") {
      simulate(
        new LogPhyLoopbackHarness(),
        firtoolOpts = firtoolOpts,
        additionalResetCycles = chipResetCycles
      ) { h =>
        coldStart(h)
        climbTo(h, LTState.sMBINIT, sidebandCycles)
        stepUntil(h, sidebandCycles, "PARAM exchange")(
          bothDies(h.io.negotiatedParamsValid(_).peekBoolean())
        )
        for (die <- 0 until 2) {
          h.io.plTrainError(die).expect(false.B)
          h.io.plSpeedmode(die).expect(SpeedMode.speed4)
        }
      }
    }

    it("Stage 4: completes MBINIT") {
      simulate(
        new LogPhyLoopbackHarness(),
        firtoolOpts = firtoolOpts,
        additionalResetCycles = chipResetCycles
      ) { h =>
        coldStart(h)
        climbTo(h, LTState.sSBINIT, sbinitEntryCycles)
        climbTo(h, LTState.sMBINIT, sidebandCycles)
        climbTo(h, LTState.sMBTRAIN, mbInitCycles)
        for (die <- 0 until 2) {
          h.io.trainingTimedout(die).expect(false.B)
          h.io.plTrainError(die).expect(false.B)
          expectNoSbFault(h, die, "sideband fault during MBINIT")
          // REPAIRCLK checked the clock lanes through the PHY's switch
          h.io
            .repairClkSwitched(die)
            .expect(true.B, "REPAIRCLK passed without the clock-detect switch")
        }
      }
    }

    // The vref and centering substates complete immediately: PhyLaneTrainer has
    // no calibration hardware to drive, so it holds req.complete high. Revisit
    // once the analog knobs are wired.
    it("Stage 5: completes MBTRAIN") {
      simulate(
        new LogPhyLoopbackHarness(),
        firtoolOpts = firtoolOpts,
        additionalResetCycles = chipResetCycles
      ) { h =>
        coldStart(h)
        climbTo(h, LTState.sMBINIT, sidebandCycles)
        climbTo(h, LTState.sMBTRAIN, mbInitCycles)
        climbTo(h, LTState.sLINKINIT, mbTrainCycles)
        for (die <- 0 until 2) {
          h.io.plSpeedmode(die).expect(SpeedMode.speed4)
          h.io.trainingTimedout(die).expect(false.B)
          h.io.plTrainError(die).expect(false.B)
        }
      }
    }

    it("Stage 6: raises inband presence") {
      simulate(
        new LogPhyLoopbackHarness(),
        firtoolOpts = firtoolOpts,
        additionalResetCycles = chipResetCycles
      ) { h =>
        coldStart(h)
        climbTo(h, LTState.sMBTRAIN, mbInitCycles)
        climbTo(h, LTState.sLINKINIT, mbTrainCycles)
        stepUntil(h, rdiFlagCycles, "inband presence")(
          bothDies(h.io.plInbandPres(_).peekBoolean())
        )
        for (die <- 0 until 2) h.io.plTrainError(die).expect(false.B)
      }
    }

    it("Stage 7: brings the RDI to active") {
      simulate(
        new LogPhyLoopbackHarness(),
        firtoolOpts = firtoolOpts,
        additionalResetCycles = chipResetCycles
      ) { h =>
        coldStart(h)
        climbTo(h, LTState.sMBTRAIN, mbInitCycles)
        climbTo(h, LTState.sLINKINIT, mbTrainCycles)
        requestRdiActive(h)
        stepUntil(h, sidebandCycles, "RDI active")(
          bothDies(die =>
            h.io.plStateSts(die).peek().litValue == RDIState.active.litValue
          )
        )
        for (die <- 0 until 2) {
          h.io.plStateSts(die).expect(RDIState.active)
          h.io.plInbandPres(die).expect(true.B)
          h.io.plTrainError(die).expect(false.B)
        }
      }
    }

    // Touching ACTIVE for one cycle is not the same as holding the link up.
    it("Stage 8: holds ACTIVE") {
      simulate(
        new LogPhyLoopbackHarness(),
        firtoolOpts = firtoolOpts,
        additionalResetCycles = chipResetCycles
      ) { h =>
        bringUpToActive(h)
        for (die <- 0 until 2) {
          h.io.ltsmState(die).expect(LTSMState.sACTIVE)
          h.io.plStateSts(die).expect(RDIState.active)
          h.io.plInbandPres(die).expect(true.B)
          h.io.plSpeedmode(die).expect(SpeedMode.speed4)
          h.io.plPhyInRecenter(die).expect(false.B, "recentering must be done")
          expectNoSbFault(h, die, "sideband fault during training")
          h.io.trainingTimedout(die).expect(false.B)
        }

        h.clock.step(20000)
        for (die <- 0 until 2) {
          h.io.ltsmState(die).expect(LTSMState.sACTIVE, "the link did not hold")
          h.io.plStateSts(die).expect(RDIState.active)
          h.io.plTrainError(die).expect(false.B)
        }
      }
    }

    // Bursts matter: each scrambler steps once per accepted word, so a lockstep
    // error corrupts the second word rather than the first.
    it("Stage 9: carries mainband data") {
      simulate(
        new LogPhyLoopbackHarness(dataPath = true),
        firtoolOpts = firtoolOpts,
        additionalResetCycles = chipResetCycles
      ) { h =>
        bringUpToActive(h)

        // One word each way on its own, then a burst one way at a time, then
        // bursts both ways on the same cycles, so the two scrambler and
        // descrambler pairs advance together in both directions at once
        val none = Seq.empty[BigInt]
        transfer(h, Seq(Seq(payload(0, 0)), none))
        transfer(h, Seq(none, Seq(payload(1, 0))))
        transfer(h, Seq((1 until burstLength).map(payload(0, _)), none))
        transfer(h, Seq(none, (1 until burstLength).map(payload(1, _))))
        transfer(
          h,
          Seq(
            (0 until burstLength).map(s => payload(0, burstLength + s)),
            (0 until burstLength).map(s => payload(1, burstLength + s))
          )
        )

        for (die <- 0 until 2) {
          h.io.ltsmState(die).expect(LTSMState.sACTIVE, "the link did not hold")
          h.io.plStateSts(die).expect(RDIState.active)
          h.io.plTrainError(die).expect(false.B)
          expectNoSbFault(h, die, "sideband fault")
        }
      }
    }
  }

  // ---------------------------------------------------------------------------
  // Error recovery
  // ---------------------------------------------------------------------------

  // The LTSM's substate timeout, which the reset wait is half of.
  private val substateTimeout = 2 * resetWait

  // RDI holds LinkError at least 16 ms, twice the substate timeout.
  private val linkErrorResidency = 2 * substateTimeout

  /** Step in chunks until `done` holds, then fail naming the milestone if it
    * never did. Unlike `stepUntil` this keeps going off the forward path, which
    * is where these tests mean to be.
    */
  private def stepThrough(
      h: LogPhyLoopbackHarness,
      limit: Int,
      milestone: String
  )(
      done: => Boolean
  ): Unit = {
    val chunk = 1024
    var left = limit
    while (left > 0 && !done) {
      h.clock.step(chunk)
      left -= chunk
    }
    assert(done, s"$milestone was not reached: ${states(h)}")
  }

  private def isAt(h: LogPhyLoopbackHarness, die: Int, s: LTState.Type) =
    h.io.ltState(die).peek().litValue == s.litValue

  describe("LogicalPhy training error recovery") {

    // Die 1 never powers up, so die 0 times out in SBINIT, times out again
    // waiting for the train error handshake, and drains back to RESET. It has
    // to be able to train again from there. RESET used to keep requesting a
    // train error off the sticky timeout flag, each request zeroing the counter
    // its minimum wait counts on, so it never ended.
    it("leaves RESET again after a training timeout") {
      simulate(
        new LogPhyLoopbackHarness(),
        firtoolOpts = firtoolOpts,
        additionalResetCycles = chipResetCycles
      ) { h =>
        for (die <- 0 until 2) {
          h.io.lpStateReq(die).poke(RDIStateReq.nop)
          h.io.swStartLinkTraining(die).poke(false.B)
        }
        h.io.pwrGood(0).poke(true.B)
        h.io.pwrGood(1).poke(false.B)
        h.clock.step(resetWait + 128)

        h.io.swStartLinkTraining(0).poke(true.B)
        h.clock.step(4)
        h.io.swStartLinkTraining(0).poke(false.B)
        stepThrough(h, substateTimeout + 65536, "die 0 timing out")(
          h.io.timedOutSeen(0).peekBoolean()
        )
        // The fatal error holds RDI in LinkError, at least 16 ms, and
        // TRAINERROR waits for it to end. An Adapter ends it by asking for
        // Active, so the testbench does, then drops back to NOP in RESET.
        h.io.lpStateReq(0).poke(RDIStateReq.active)
        stepThrough(
          h,
          linkErrorResidency + substateTimeout,
          "die 0 back in RESET"
        )(
          isAt(h, 0, LTState.sRESET)
        )
        h.io.lpStateReq(0).poke(RDIStateReq.nop)

        h.io.swStartLinkTraining(0).poke(true.B)
        h.clock.step(4)
        h.io.swStartLinkTraining(0).poke(false.B)
        stepThrough(h, resetWait + 65536, "die 0 training again")(
          isAt(h, 0, LTState.sSBINIT)
        )
        h.io.trainingTimedout(0).expect(false.B, "the timeout outlived RESET")
      }
    }
  }

  /** Retrain from ACTIVE twice, with the dies in `askers` asking for RDI
    * Retrain. The LTSM follows RDI Retrain from ACTIVE into PHYRETRAIN, a die
    * that did not ask follows its partner's request, and each leaves Retrain
    * with the NOP to Active edge an Adapter gives.
    */
  private def retrainTwice(h: LogPhyLoopbackHarness, askers: Seq[Int]): Unit = {
    def rdiIs(die: Int, s: RDIState.Type) =
      h.io.plStateSts(die).peek().litValue == s.litValue

    for (round <- 1 to 2) {
      for (die <- askers) h.io.lpStateReq(die).poke(RDIStateReq.retrain)

      val retrained = Array(false, false)
      val nopShown = Array(false, false)
      var left = mbTrainCycles + sidebandCycles
      def back =
        retrained.forall(identity) && bothDies(isAt(h, _, LTState.sACTIVE))
      while (left > 0 && !back) {
        for (die <- 0 until 2) {
          if (isAt(h, die, LTState.sPHYRETRAIN)) retrained(die) = true
          assert(
            !isAt(h, die, LTState.sTRAINERROR),
            s"retrain $round failed: ${states(h)}"
          )
          // In Retrain the request drops to NOP for a cycle, then Active
          if (rdiIs(die, RDIState.retrain)) {
            h.io
              .lpStateReq(die)
              .poke(if (nopShown(die)) RDIStateReq.active else RDIStateReq.nop)
            nopShown(die) = true
          }
        }
        h.clock.step(1)
        left -= 1
      }
      assert(back, s"retrain $round did not come back: ${states(h)}")
      for (die <- 0 until 2) {
        h.io.plStateSts(die).expect(RDIState.active)
        h.io.plTrainError(die).expect(false.B)
        h.io.trainingTimedout(die).expect(false.B)
        expectNoSbFault(h, die, s"sideband fault in retrain $round")
      }
    }
  }

  describe("LogicalPhy retraining") {

    // Twice, because what one retrain leaves behind only shows in the next.
    // The resolved retrain encoding used to outlive PHYRETRAIN, so the next
    // one answered the remote's request before it had arrived. Both dies are
    // asked, the way the runtime link test asks each one, so the two Retrain
    // requests cross on the sideband.
    it("retrains from ACTIVE and comes back, twice") {
      simulate(
        new LogPhyLoopbackHarness(),
        firtoolOpts = firtoolOpts,
        additionalResetCycles = chipResetCycles
      ) { h =>
        bringUpToActive(h)
        retrainTwice(h, askers = Seq(0, 1))
      }
    }

    // One die asks and the other follows its request, so no requests cross
    it("retrains when one die asks, twice") {
      simulate(
        new LogPhyLoopbackHarness(),
        firtoolOpts = firtoolOpts,
        additionalResetCycles = chipResetCycles
      ) { h =>
        bringUpToActive(h)
        retrainTwice(h, askers = Seq(0))
      }
    }
  }
}

package edu.berkeley.cs.uciedigital.phytest

import chisel3._
import edu.berkeley.cs.uciedigital.phy.macros.SbDriver
import chisel3.util._
import chisel3.simulator.HasSimulator
import chisel3.simulator.scalatest.ChiselSim

import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.UcieSimBackend
import edu.berkeley.cs.uciedigital.Utils
import edu.berkeley.cs.uciedigital.phy.Phy

class PhyTestLfsrLoopbackIO(numLanes: Int) extends Bundle {
  val lfsrSeed =
    Input(Vec(PhyTest.numTestLanes(numLanes), UInt(PhyTest.LfsrWidth.W)))
  // Sent on the valid lane every packet, and used as the RX's expected waveform.
  val validPattern = Input(UInt(Phy.SerdesRatio.W))
  // Must be pulsed after reset to load the seeds: the LFSRs' seed port only fires
  // while a datapath reset is high, and during module reset the `RegInit`
  // value wins, so a bare reset leaves them at their elaboration-time state.
  val fsmRst = Input(Bool())
  val execute = Input(Bool())
  val validStartThreshold = Input(UInt(log2Ceil(Phy.SerdesRatio + 1).W))
  // While valid, the RX gets this on valid and zeros on every other lane, in
  // place of whatever the TX sends: an idle link, glitching if it is nonzero.
  val inject = Input(Valid(UInt(Phy.SerdesRatio.W)))
  val frameOffset = Output(UInt(log2Ceil(Phy.SerdesRatio).W))
  val bitErrors =
    Output(
      Vec(
        PhyTest.NumFramings,
        Vec(PhyTest.numTestLanes(numLanes), UInt(64.W))
      )
    )
  val packetsReceived = Output(UInt(64.W))
}

/** Loops the PHY tester's LFSR-mode TX lanes back onto its own RX lanes.
  *
  * With `dataDelay` set, the data lanes arrive one UI later than the valid
  * lane, so the RX latches onto the valid edge one UI before the pattern
  * actually starts. Skewing the framing the other way needs no harness support:
  * a valid pattern whose lowest set bit is 1 makes the RX align one UI late.
  *
  * `linkDelay` puts every lane, valid included, that many UI late, as a link
  * whose RX word boundary is that far from the TX's.
  */
class PhyTestLfsrLoopback(
    numLanes: Int = 4,
    dataDelay: Boolean = false,
    validLaneSel: Int = -1,
    linkDelay: Int = 0
) extends Module {
  require(linkDelay >= 0 && linkDelay < Phy.SerdesRatio)
  // Which lane carries the framing waveform; negative means leave it on the
  // dedicated valid lane.
  val validSel =
    if (validLaneSel >= 0) validLaneSel else Phy.defaultValidLaneSel(numLanes)
  val io = IO(new PhyTestLfsrLoopbackIO(numLanes))

  // The tester carries analog macros (the observation bump drivers, the TX data
  // debug lane, and the loopback pair), so this needs their behavioral models.
  // PhyTest resets asynchronously, as it does in the full block.
  val dut = withReset(reset.asAsyncReset) {
    Module(new PhyTest(numLanes = numLanes)(true))
  }
  dut.io.regs := DontCare
  // In the full block the divider resets come from the clock register
  // block; the harness reset stands in for it here.
  dut.io.txDividerRstb := (!reset.asBool).asAsyncReset
  // Every raw override off: the registers' decoded pins
  dut.io.raw := 0.U.asTypeOf(dut.io.raw)
  dut.io.rxDividerRstb := (!reset.asBool).asAsyncReset

  dut.io.regs.testTarget := TestTarget.mainband
  dut.io.regs.txTestMode := TxTestMode.lfsr
  dut.io.regs.txDataMode := DataMode.infinite
  dut.io.regs.rxDataMode := DataMode.infinite
  dut.io.regs.txLfsrSeed := io.lfsrSeed
  dut.io.regs.rxLfsrSeed := io.lfsrSeed
  dut.io.regs.txValid := io.validPattern
  dut.io.regs.txValidLaneSel := validSel.U
  dut.io.regs.rxValidLaneSel := validSel.U
  dut.io.regs.rxValid := io.validPattern
  dut.io.regs.rxValidStartThreshold := io.validStartThreshold
  dut.io.regs.rxUiDelay.foreach(_ := 0.U)
  dut.io.regs.txClkP := 0.U
  dut.io.regs.txClkN := 0.U
  dut.io.regs.txExecute := io.execute
  dut.io.regs.txDatapathRst := io.fsmRst
  dut.io.regs.rxDatapathRst := io.fsmRst
  dut.io.regs.rxPauseCounters := false.B
  dut.io.regs.txPacketsToSend := 0.U
  dut.io.regs.rxPacketsToReceive := 0.U
  dut.io.regs.txManualRepeatPeriod := 0.U
  dut.io.regs.txDataLaneGroup := 0.U
  dut.io.regs.txDataOffset := 0.U
  dut.io.regs.txDataChunkIn.valid := false.B
  dut.io.regs.txDataChunkIn.bits := 0.U
  dut.io.regs.rxDataLane := 0.U
  dut.io.regs.rxDataOffset := 0.U
  dut.io.regs.sb.txPacket := 0.U
  dut.io.regs.sb.txSend := false.B
  dut.io.regs.sb.rxPop := false.B
  dut.io.regs.sb.rxRst := false.B
  // Only the debug bumps and the tester's own lanes watch these, and this test
  // exercises neither.
  dut.io.debug.testTxLaneClk.foreach(_ := false.B.asClock)
  dut.io.debug.txDivClk := false.B.asClock
  Seq(
    dut.io.debug.sbTxClkD0,
    dut.io.debug.sbTxClkD1,
    dut.io.debug.sbTxDataD0,
    dut.io.debug.sbTxDataD1
  ).foreach(_ := false.B)
  dut.io.debug.rxDivClk := false.B.asClock
  dut.io.debug.phyTestClk := clock
  Seq(
    dut.io.debug.txClkQDiv16,
    dut.io.debug.psijPllDiv16,
    dut.io.debug.digitalBypassClk,
    dut.io.debug.sidebandBypassClk,
    dut.io.debug.refClk,
    dut.io.debug.txClkDiv256,
    dut.io.debug.rxClkDiv256
  ).flatten.foreach(_ := false.B.asClock)
  dut.io.debug.rxDataLsb := false.B
  dut.io.debug.txDataLsb := false.B
  // The correctors stay in bypass, which ignores it.
  dut.io.debug.txDccVinGated := false.B
  // The sideband tester is never sent anything, so its serializer's clock is
  // the main one.
  dut.io.sbTxClock := clock
  dut.io.sbTxReset := reset.asBool
  // Loop back through real bump drivers, so the 2:1 is exercised too.
  dut.io.sb.rxClk := SbDriver
    .bump(
      dut.io.sb.txClk.clk,
      dut.io.sb.txClk.d0,
      dut.io.sb.txClk.d1,
      includeDefaultModels = true
    )
    .asClock
  dut.io.sb.rxData :=
    SbDriver.bump(
      dut.io.sb.txData.clk,
      dut.io.sb.txData.d0,
      dut.io.sb.txData.d1,
      includeDefaultModels = true
    )

  dut.io.tx.ready := true.B
  dut.io.rx.valid := dut.io.tx.valid || io.inject.valid
  // Only the TX's words go in, so the UI pulled in ahead of the first are
  // zeros.
  def linkDelayed(word: UInt): UInt =
    if (linkDelay == 0) word
    else {
      val prev = RegEnable(word, 0.U, dut.io.tx.valid)
      (Cat(word, prev) >> (Phy.SerdesRatio - linkDelay))(
        Phy.SerdesRatio - 1,
        0
      )
    }
  // Bit 0 is the oldest UI, so delaying by one UI shifts each word up a bit
  // and pulls in the previous word's newest bit.
  def delayed(word: UInt): UInt =
    if (!dataDelay) word
    else {
      val prev = RegNext(word, 0.U)
      Cat(word(Phy.SerdesRatio - 2, 0), prev(Phy.SerdesRatio - 1))
    }

  // Valid frames the capture, so it is never delayed. Every other pattern lane
  // -- the data lanes and track -- is.
  dut.io.rx.bits.valid :=
    Mux(io.inject.valid, io.inject.bits, linkDelayed(dut.io.tx.bits.valid))
  dut.io.rx.bits.track :=
    Mux(io.inject.valid, 0.U, delayed(linkDelayed(dut.io.tx.bits.track)))
  // The RX P clock lane is only captured, and nothing here reads it.
  dut.io.rx.bits.clkp := 0.U
  for (lane <- 0 until numLanes) {
    dut.io.rx.bits.data(lane) := Mux(
      io.inject.valid,
      0.U,
      delayed(linkDelayed(dut.io.tx.bits.data(lane)))
    )
  }

  io.bitErrors(PhyTest.NominalFraming) := dut.io.regs.rxBitErrors
  io.bitErrors(PhyTest.EarlyFraming) := dut.io.regs.rxBitErrorsEarly
  io.bitErrors(PhyTest.LateFraming) := dut.io.regs.rxBitErrorsLate
  io.packetsReceived := dut.io.regs.rxPacketsReceived
  io.frameOffset := dut.io.regs.rxFrameOffset
}

class PhyTestFramingSpec extends AnyFunSpec with ChiselSim {
  // The tester instantiates analog macros, whose behavioral models Verilator
  // lints at.
  implicit val sim: HasSimulator =
    UcieSimBackend.orVerilator(Utils.quietVerilatorSettings)

  val numLanes = 4
  val packets = 256
  // Distinct per lane so a lane comparing against the wrong LFSR cannot pass.
  def seed(lane: Int): BigInt =
    (BigInt("0123456789abcdef", 16) + lane * BigInt("1111", 16)) &
      ((BigInt(1) << PhyTest.LfsrWidth) - 1)
  // Lowest set bit 0, so the RX frames the pattern exactly. Rotating it gives a
  // different word, so the valid lane's framing counters are informative too.
  val alignedValid = BigInt("0f0f0f0f", 16)
  // The same waveform one UI later, so the RX aligns one UI late.
  val lateValid = alignedValid << 1

  // Error counts indexed by framing then by lane, packets received, and the
  // RX's frame offset.
  case class Run(
      errors: Seq[Seq[BigInt]],
      received: BigInt,
      frameOffset: Int
  )

  // Runs the loopback for `packets` packets, after `glitch` on valid for a
  // word and then an idle word if it is nonzero.
  def run(
      dataDelay: Boolean,
      validPattern: BigInt,
      validLaneSel: Int = -1,
      linkDelay: Int = 0,
      threshold: Int = PhyTest.rxValidStartThresholdReset,
      glitch: BigInt = 0
  ): Run = {
    var result: Run = null
    simulate(
      new PhyTestLfsrLoopback(numLanes, dataDelay, validLaneSel, linkDelay)
    ) { c =>
      for (lane <- 0 until PhyTest.numTestLanes(numLanes)) {
        c.io.lfsrSeed(lane).poke(seed(lane).U)
      }
      c.io.validPattern.poke(validPattern.U)
      c.io.validStartThreshold.poke(threshold.U)
      c.io.inject.valid.poke(false.B)
      c.io.inject.bits.poke(0.U)
      c.io.execute.poke(false.B)
      c.io.fsmRst.poke(false.B)
      c.clock.step(4)
      // Load the seeds before starting the TX.
      c.io.fsmRst.poke(true.B)
      c.clock.step()
      c.io.fsmRst.poke(false.B)
      c.clock.step(2)
      if (glitch != 0) {
        c.io.inject.valid.poke(true.B)
        c.io.inject.bits.poke(glitch.U)
        c.clock.step()
        c.io.inject.bits.poke(0.U)
        c.clock.step()
        c.io.inject.valid.poke(false.B)
        c.clock.step()
      }
      c.io.execute.poke(true.B)
      c.clock.step()
      c.io.execute.poke(false.B)
      c.clock.step(packets + 4)
      result = Run(
        (0 until PhyTest.NumFramings).map(f =>
          (0 until PhyTest.numTestLanes(numLanes)).map(lane =>
            c.io.bitErrors(f)(lane).peek().litValue
          )
        ),
        c.io.packetsReceived.peek().litValue,
        c.io.frameOffset.peek().litValue.toInt
      )
    }
    result
  }

  def counts(
      dataDelay: Boolean,
      validPattern: BigInt,
      validLaneSel: Int = -1
  ): (Seq[Seq[BigInt]], BigInt) = {
    val r = run(dataDelay, validPattern, validLaneSel)
    (r.errors, r.received)
  }

  // Every lane this harness loops back: the data lanes, valid, and track. The
  // loopback lane is not wired up here, so its counter compares zeros against
  // the pattern and is meaningless.
  val scoredLanes = 0 to PhyTest.trackLane(numLanes)
  // Of those, the ones carrying an LFSR pattern rather than the valid waveform.
  val patternLanes =
    scoredLanes.filter(_ != PhyTest.validLane(numLanes))

  describe("PhyTest LFSR framing counters") {
    it("should score the nominal framing clean when the RX aligns exactly") {
      val (errors, received) = counts(dataDelay = false, alignedValid)
      assert(received >= packets / 2, s"only $received packets received")
      val bits = received * Phy.SerdesRatio
      for (lane <- scoredLanes) {
        withClue(s"lane $lane: ") {
          assert(errors(PhyTest.NominalFraming)(lane) == 0)
          // A one UI shift of the reference has to make the count go bad, or the
          // extra counters are not actually looking at a different framing.
          assert(errors(PhyTest.EarlyFraming)(lane) > 0)
          assert(errors(PhyTest.LateFraming)(lane) > 0)
        }
      }
      // Sanity check on the magnitude: a one UI slip against an LFSR is as good as
      // random, so a misframed data lane sits near half the bits seen, nowhere
      // near zero. The valid lane is excluded because its count is set by the
      // shape of the valid waveform, not by chance.
      for (
        lane <- patternLanes;
        f <- Seq(PhyTest.EarlyFraming, PhyTest.LateFraming)
      ) {
        withClue(s"lane $lane framing $f of $bits bits: ") {
          assert(errors(f)(lane) > bits / 5)
          assert(errors(f)(lane) < 4 * bits / 5)
        }
      }
    }

    it("should score every lane clean with valid moved onto a data lane") {
      // `txValidLaneSel` sends the framing waveform on a data lane instead of
      // the dedicated one, and `rxValidLaneSel` tells the RX where to find it.
      // The lane it lands on carries the waveform rather than its own pattern,
      // so it has to be scored against the waveform too -- scoring it against
      // its LFSR would report about half the bits wrong.
      val moved = 1
      val (errors, received) =
        counts(dataDelay = false, alignedValid, validLaneSel = moved)
      assert(received >= packets / 2, s"only $received packets received")
      for (lane <- scoredLanes) {
        withClue(s"lane $lane with valid moved to lane $moved: ") {
          assert(errors(PhyTest.NominalFraming)(lane) == 0)
        }
      }
    }

    it("should score the early framing clean when the RX aligns one UI late") {
      // A dropped valid bit: the RX latches one UI after the pattern started, so
      // the pattern really began earlier than the edge indicated.
      val (errors, received) = counts(dataDelay = false, lateValid)
      assert(received >= packets / 2, s"only $received packets received")
      for (lane <- scoredLanes) {
        withClue(s"lane $lane: ") {
          assert(errors(PhyTest.EarlyFraming)(lane) == 0)
          assert(errors(PhyTest.NominalFraming)(lane) > 0)
        }
      }
    }

    it("should score the late framing clean when the RX aligns one UI early") {
      // A spuriously set valid bit: the RX latches one UI before the pattern
      // started, so the pattern really began later than the edge indicated.
      val (errors, received) = counts(dataDelay = true, alignedValid)
      assert(received >= packets / 2, s"only $received packets received")
      for (lane <- patternLanes) {
        withClue(s"lane $lane: ") {
          // The very first packet compares one pre-pattern bit, which may or may
          // not happen to match.
          assert(errors(PhyTest.LateFraming)(lane) <= 1)
          assert(errors(PhyTest.NominalFraming)(lane) > 1)
        }
      }
    }
  }

  describe("PhyTest valid start threshold") {
    def assertClean(r: Run): Unit = {
      assert(r.received >= packets / 2, s"only ${r.received} packets received")
      for (lane <- scoredLanes) {
        withClue(s"lane $lane: ") {
          assert(r.errors(PhyTest.NominalFraming)(lane) == 0)
        }
      }
    }

    it("should frame on a run of valid that straddles two words") {
      // At a threshold of 4: the valid waveform's first run of four lands on
      // UI 30 and 31 of one word and UI 0 and 1 of the next, so only the two
      // words together show four in a row.
      for (linkDelay <- Seq(29, 30, 31)) {
        withClue(s"$linkDelay UI late: ") {
          val r = run(
            dataDelay = false,
            alignedValid,
            linkDelay = linkDelay,
            threshold = 4
          )
          assert(r.frameOffset == linkDelay)
          assertClean(r)
        }
      }
    }

    it("should frame past a glitch on valid shorter than the threshold") {
      // At a threshold of 4: a lone bit on an idle valid lane, and a pair
      // ending its word, which the start search must not join onto the idle
      // word after it.
      for (glitch <- Seq(BigInt(1) << 8, BigInt(3) << 30)) {
        withClue(f"glitch $glitch%08x: ") {
          val r =
            run(dataDelay = false, alignedValid, threshold = 4, glitch = glitch)
          assert(r.frameOffset == 0)
          assertClean(r)
        }
      }
    }

    it("should frame on the first set bit at a threshold of 1 or 0") {
      for (threshold <- Seq(0, 1)) {
        withClue(s"threshold $threshold: ") {
          val r = run(
            dataDelay = false,
            alignedValid,
            threshold = threshold,
            glitch = BigInt(1) << 8
          )
          assert(r.frameOffset == 8)
          assert(r.errors(PhyTest.NominalFraming)(0) > 0)
        }
      }
    }

    it("should frame on the valid lane for a select code past track") {
      // The TX sends valid on the valid lane for these codes, as for 16, so
      // the RX must frame there too. A run straddling two words checks that both
      // words come from that lane.
      val codes = Phy.trackValidLaneSel(numLanes) + 1 until
        (1 << Phy.validLaneSelWidth(numLanes))
      assert(codes.nonEmpty)
      for (code <- codes) {
        withClue(s"code $code: ") {
          val r = run(
            dataDelay = false,
            alignedValid,
            validLaneSel = code,
            linkDelay = 30,
            threshold = 4
          )
          assert(r.frameOffset == 30)
          assertClean(r)
        }
      }
    }
  }
}

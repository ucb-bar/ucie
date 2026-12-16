package edu.berkeley.cs.uciedigital.phytest

import chisel3._
import chisel3.util._
import chisel3.simulator.PeekPokeAPI._

import edu.berkeley.cs.uciedigital.phy.{Phy, TxIO}

/** Loops PhyTest's mainband TX back onto its own RX through a [[TxClkGater]],
  * as the PHY end has it, with every control register brought out to the test.
  *
  * Unlike [[PhyTestLfsrLoopback]], which fixes its mode, this leaves every
  * register to the test, so one harness covers every mode added on top of the
  * original ones. Registers a test does not poke read zero, and zero in each
  * added control leaves the original modes unchanged.
  *
  * @param dataDelay
  *   delay every pattern lane one UI behind valid, so the RX latches onto the
  *   valid edge one UI before the pattern starts.
  * @param rxNeedsClock
  *   only hand the RX the UIs the forwarded clock was running for, the way a
  *   real RX stops when the clock is parked.
  */
class PhyTestRegLoopback(
    val numLanes: Int = 4,
    dataDelay: Boolean = false,
    rxNeedsClock: Boolean = false
) extends Module {
  val io = IO(new Bundle {
    val regs =
      new PhyTestRegsIO(PhyTestRegLoopback.bufferDepthPerLane, numLanes)
    // What goes on the lanes, every cycle: the RX takes it the same cycle.
    val tx = Output(new TxIO(numLanes))
  })

  // PhyTest resets asynchronously, as it does in the full block.
  val dut = withReset(reset.asAsyncReset) {
    Module(new PhyTest(PhyTestRegLoopback.bufferDepthPerLane, numLanes)(true))
  }
  dut.io.regs <> io.regs
  // In the full block the divider resets come from the clock register
  // block; the harness reset stands in for it here.
  dut.io.txDividerRstb := (!reset.asBool).asAsyncReset
  // Every raw override off: the registers' decoded pins
  dut.io.raw := 0.U.asTypeOf(dut.io.raw)
  dut.io.rxDividerRstb := (!reset.asBool).asAsyncReset

  // Only the debug bumps and the tester's own lanes watch these, and nothing
  // here exercises either.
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
  dut.io.sbTxClock := clock
  dut.io.sbTxReset := reset.asBool
  dut.io.sb.rxClk := false.B.asClock
  dut.io.sb.rxData := false.B

  // PhyTest queues only data; the gater makes every other word, from the
  // same registers the full block gives it.
  val gater = Module(new TxClkGater(numLanes))
  gater.io.in.valid := dut.io.tx.valid
  gater.io.in.bits.word := dut.io.tx.bits
  gater.io.in.bits.gapAfter := dut.io.txGapAfter
  gater.io.in.bits.continues := dut.io.txContinues
  gater.io.in.bits.first := dut.io.txFirst
  dut.io.tx.ready := gater.io.in.ready
  gater.io.gate := io.regs.txClkGate
  gater.io.preamble := io.regs.txClkPreamble
  gater.io.postamble := io.regs.txClkPostamble
  gater.io.idlePackets := io.regs.txIdlePackets
  gater.io.parkAlternate := io.regs.txClkParkAlternate
  gater.io.clkP := io.regs.txClkP
  gater.io.clkN := io.regs.txClkN
  gater.io.fill := 0.U.asTypeOf(gater.io.fill)
  gater.io.fill.track := Mux(
    io.regs.txTrackClk &&
      !(io.regs.txTestMode === TxTestMode.lfsr &&
        io.regs.txValidLaneSel === Phy.trackValidLaneSel(numLanes).U),
    io.regs.txTrackWord,
    0.U
  )
  val out = gater.io.out
  io.tx := out
  // The lanes only carry PhyTest's words while it drives the mainband.
  val driving = io.regs.mainbandMode === BandMode.manual

  // Bit 0 is the oldest UI, so delaying by one UI shifts each word up a bit
  // and pulls in the previous word's newest bit.
  def delayed(word: UInt): UInt =
    if (!dataDelay) word
    else {
      val prev = RegEnable(word, 0.U, driving)
      Cat(word(Phy.SerdesRatio - 2, 0), prev(Phy.SerdesRatio - 1))
    }
  // Data lanes, then valid and track.
  val sent = out.data.map(delayed) ++ Seq(out.valid, delayed(out.track))
  val received =
    if (!rxNeedsClock) {
      dut.io.rx.valid := driving
      sent
    } else {
      // The RX deserializer counts word boundaries on forwarded clock edges:
      // it takes only the UIs an edge samples, and hands over a word once it
      // has a whole one. The clock lanes change at the start of a UI and the
      // clock is centred on the data, so an edge on P samples the UI it
      // starts. A parked clock samples nothing, and a high park's late
      // falling edge samples the UI it occurs in.
      val clkp = out.clkp
      val lastClkp =
        RegEnable(clkp(Phy.SerdesRatio - 1), false.B, driving)
      val edges = Mux(
        driving,
        clkp ^ Cat(clkp(Phy.SerdesRatio - 2, 0), lastClkp),
        0.U
      )
      val held = RegInit(0.U(log2Ceil(Phy.SerdesRatio).W))
      val total = held +& PopCount(edges)
      val wordDone = total >= Phy.SerdesRatio.U
      held := Mux(wordDone, total - Phy.SerdesRatio.U, total)
      dut.io.rx.valid := wordDone
      // The UIs of `word` an edge sampled, in order, in its low bits.
      def sampled(word: UInt): UInt = (0 until Phy.SerdesRatio)
        .map { t =>
          val before = if (t == 0) 0.U else PopCount(edges(t - 1, 0))
          Mux(edges(t), word(t).asUInt << before, 0.U)
        }
        .reduce(_ | _)
      sent.map { word =>
        val buf = RegInit(0.U(Phy.SerdesRatio.W))
        val merged = buf | (sampled(word) << held)
        buf := Mux(wordDone, merged >> Phy.SerdesRatio, merged)
        merged(Phy.SerdesRatio - 1, 0)
      }
    }
  for (lane <- 0 until numLanes) {
    dut.io.rx.bits.data(lane) := received(lane)
  }
  dut.io.rx.bits.valid := received(numLanes)
  dut.io.rx.bits.track := received(numLanes + 1)
  // The RX P clock lane is only captured, and nothing here reads it.
  dut.io.rx.bits.clkp := 0.U
}

object PhyTestRegLoopback {

  /** Capture SRAM depth `2^(bufferDepthPerLane - 5)` packets, small enough to
    * wrap in a short run.
    */
  val bufferDepthPerLane = 10
  val sramPackets = 1 << (bufferDepthPerLane - 5)

  /** The valid waveform every test sends. Bit 0 is set, so the RX frames on the
    * TX's packet boundaries.
    */
  val validWord = BigInt("0f0f0f0f", 16)
  val clkPWord = BigInt("55555555", 16)
  val clkNWord = BigInt("aaaaaaaa", 16)

  /** Distinct per lane, so a lane compared against the wrong LFSR fails. */
  def seed(lane: Int): BigInt =
    (BigInt("0123456789abcdef", 16) + lane * BigInt("1111", 16)) &
      ((BigInt(1) << PhyTest.LfsrWidth) - 1)

  /** Programs an LFSR run over the mainband, with the TX and RX seeded from
    * `txSeed` and `rxSeed`, and loads the seeds. Starts nothing.
    */
  def setupLfsr(
      c: PhyTestRegLoopback,
      txSeed: Int => BigInt = seed,
      rxSeed: Int => BigInt = seed
  ): Unit = {
    val r = c.io.regs
    r.testTarget.poke(TestTarget.mainband)
    r.mainbandMode.poke(BandMode.manual)
    r.txTestMode.poke(TxTestMode.lfsr)
    r.txDataMode.poke(DataMode.infinite)
    r.rxDataMode.poke(DataMode.infinite)
    for (lane <- 0 until PhyTest.numTestLanes(c.numLanes)) {
      r.txLfsrSeed(lane).poke(txSeed(lane).U)
      r.rxLfsrSeed(lane).poke(rxSeed(lane).U)
    }
    r.txValid.poke(validWord.U)
    r.rxValid.poke(validWord.U)
    r.txValidLaneSel.poke(Phy.defaultValidLaneSel(c.numLanes).U)
    r.rxValidLaneSel.poke(Phy.defaultValidLaneSel(c.numLanes).U)
    r.txClkP.poke(clkPWord.U)
    r.txClkN.poke(clkNWord.U)
    c.clock.step(4)
    resetFsms(c)
  }

  /** Resets both FSMs, which reseeds their LFSRs from the seed registers. */
  def resetFsms(c: PhyTestRegLoopback): Unit = {
    c.io.regs.txFsmRst.poke(true.B)
    c.io.regs.rxFsmRst.poke(true.B)
    c.clock.step()
    c.io.regs.txFsmRst.poke(false.B)
    c.io.regs.rxFsmRst.poke(false.B)
    c.clock.step(2)
  }

  def strobe(c: PhyTestRegLoopback, reg: Bool): Unit = {
    reg.poke(true.B)
    c.clock.step()
    reg.poke(false.B)
  }

  /** The counts and the packet count sit behind a couple of registers. */
  val outputDelay = 3

  /** Packets between the TX building one and it reaching `io.tx`: none, since
    * the gater passes a queued word straight through.
    */
  val txOutputDelay = 0

  def errors(c: PhyTestRegLoopback, framing: Int): Seq[BigInt] = {
    val counts = framing match {
      case PhyTest.NominalFraming => c.io.regs.rxBitErrors
      case PhyTest.EarlyFraming   => c.io.regs.rxBitErrorsEarly
      case PhyTest.LateFraming    => c.io.regs.rxBitErrorsLate
    }
    counts.map(_.peek().litValue)
  }

  def packetsReceived(c: PhyTestRegLoopback): BigInt =
    c.io.regs.rxPacketsReceived.peek().litValue

  /** One word of the RX capture SRAM. */
  def captured(c: PhyTestRegLoopback, lane: Int, offset: Int): BigInt = {
    c.io.regs.rxDataLane.poke(lane.U)
    c.io.regs.rxDataOffset.poke(offset.U)
    c.clock.step()
    c.io.regs.rxDataChunk.peek().litValue
  }

  /** Whether consecutive pattern words follow the LFSR recurrence: every bit
    * past the first `LfsrWidth` is the XOR of the bits `LfsrTaps` before it.
    */
  def followsLfsr(words: Seq[BigInt]): Boolean = {
    val bits = words.flatMap(w => (0 until Phy.SerdesRatio).map(w.testBit))
    (PhyTest.LfsrWidth until bits.length).forall(m =>
      PhyTest.LfsrTaps.toSeq.map(t => bits(m - t)).reduce(_ ^ _) == bits(m)
    )
  }
}

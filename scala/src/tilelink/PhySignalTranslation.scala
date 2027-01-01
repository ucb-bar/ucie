/*
  Maps the controller's PHY boundary onto the Chisel PHY. The mainband words
  go across as they are, and the controller's lane controls reach the tiles.
  PhyTest registers own every tile setting, and the controller only gates
  them while it is selected, except Rx termination, which the controller
  sets per rate: every leg, or the rate table's code for the rate. A mode
  bit each hands Tx EQ and Rx termination back to PhyTest.
 */

package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.AfeParams
import edu.berkeley.cs.uciedigital.logphy.{
  AnalogSignalIO,
  MainbandLanes,
  PatternDefs
}
import edu.berkeley.cs.uciedigital.phy.macros.{RxDataLane, TxLaneCtlIO}
import edu.berkeley.cs.uciedigital.phy.{
  Phy,
  RxIO,
  RxLaneDigitalCtlIO,
  TxIO,
  TxLaneDigitalCtlIO
}

class PhySignalTranslation(numLanes: Int, afe: AfeParams) extends RawModule {
  require(afe.mbLanes == numLanes, "controller and PHY lane counts differ")
  require(
    afe.mbSerializerRatio == Phy.SerdesRatio,
    "controller and PHY word widths differ"
  )

  val io = IO(new Bundle {
    // The controller's side
    val analog = Flipped(new AnalogSignalIO(afe))
    val mbTx = Input(new MainbandLanes(numLanes, afe.mbSerializerRatio))
    val mbRx = Output(new MainbandLanes(numLanes, afe.mbSerializerRatio))
    val pllLock = Input(Bool())

    // The PHY's side
    val phyTx = Output(new TxIO(numLanes))
    val phyRx = Input(new RxIO(numLanes))

    // The controller owns the lanes, a level held while configured
    val ctlSel = Input(Bool())
    // With the controller selected, PhyTest's Tx EQ and Rx termination
    // settings stand in place of the controller's; see below. Static.
    val txEqFromPhyTest = Input(Bool())
    val rxTermFromPhyTest = Input(Bool())
    // With the controller selected, a lane it terminates takes `rxTermCode`,
    // the rate table's code for the rate training settled on, instead of
    // every leg. Both from the clock register block, each off a flop; the
    // code moves only with the rate or when software rewrites the entry.
    val rxTermFromRateTable = Input(Bool())
    val rxTermCode = Input(UInt(RxDataLane.TerminationBits.W))

    // The tile settings PhyTest holds, and what reaches the tiles
    val txctlIn = Input(Vec(numLanes + 4, new TxLaneDigitalCtlIO))
    val txctlOut = Output(Vec(numLanes + 4, new TxLaneDigitalCtlIO))
    val rxctlIn = Input(Vec(numLanes + 4, new RxLaneDigitalCtlIO))
    val rxctlOut = Output(Vec(numLanes + 4, new RxLaneDigitalCtlIO))

    // MBINIT.REPAIRCLK's clock-detect switch, to the clock register block
    // that runs the RX clock mux (`rxClkFromTxQ`), and its answer
    val rxClkFromTxQReq = Output(Bool())
    val rxClkFromTxQAck = Input(Bool())

    // The receive divided clock, for the clock lane detectors below
    val rxClock = Input(Clock())
    val rxReset = Input(Reset())
  })

  // Clock register block's lock drops in the cycle the rate changes, so it
  // always speaks for the new one and the request can be answered at once
  io.analog.pllLock := io.pllLock
  io.analog.freqAck := io.analog.freqReq
  io.rxClkFromTxQReq := io.analog.rxClkFromTxQReq
  io.analog.rxClkFromTxQAck := io.rxClkFromTxQAck

  // ===========================================================================
  // Mainband words
  // ===========================================================================
  io.phyTx.data := io.mbTx.data
  io.phyTx.valid := io.mbTx.valid
  io.phyTx.track := io.mbTx.trk
  io.phyTx.clkp := io.mbTx.clkP
  io.phyTx.clkn := io.mbTx.clkN

  io.mbRx.data := io.phyRx.data
  io.mbRx.valid := io.phyRx.valid

  // The clock lanes and track, for MBINIT.REPAIRCLK. The P clock lane
  // deserializes the forwarded clock with the RX clock, so it shows the
  // partner's clock repair pattern only while the RX runs on this die's own
  // TX clock, which the controller asks for through `rxClkFromTxQReq` for
  // the length of that state. On that clock the RX word boundary sits
  // anywhere in the partner's pattern, and the track lane is also held back
  // `rxUiDelay` UI, while the controller's reader expects the pattern on its
  // own word boundary. So each lane goes through a detector that finds the
  // pattern at any of its 48 UI alignments, as PhyTest's software check
  // does, and the reader is handed the pattern at its own phase while the
  // detector holds, zeros otherwise. Where in each UI the samples land is
  // the two dies' clock offset; REPAIRCLK's own phase (`repairClkPhase` in
  // the clock register block) keeps them off the partner's edges. The N bump has no receiver: the pair is
  // received single-ended on P, so RCKN reports what RCKP does. Track
  // reaches the controller through this detector alone, since the clock
  // repair check is the only thing it reads it for.
  val n = afe.mbSerializerRatio
  val (clkPDetected, trkDetected, repairRef) =
    withClockAndReset(io.rxClock, io.rxReset) {
      val words = PatternDefs.repeatedPatternWords(
        PatternDefs.clkRepair,
        PatternDefs.clkRepairWidth,
        n
      )
      val phase = RegInit(0.U(log2Ceil(math.max(2, words.length)).W))
      phase := Mux(phase === (words.length - 1).U, 0.U, phase + 1.U)
      val clkP = Module(new ClkRepairDetector(n))
      clkP.io.word := io.phyRx.clkp
      val trk = Module(new ClkRepairDetector(n))
      trk.io.word := io.phyRx.track
      (clkP.io.detected, trk.io.detected, VecInit(words)(phase))
    }
  io.mbRx.clkP := Mux(clkPDetected, repairRef, 0.U)
  io.mbRx.clkN := io.mbRx.clkP
  io.mbRx.trk := Mux(trkDetected, repairRef, 0.U)

  // ===========================================================================
  // Tile controls
  // ===========================================================================
  // With the UCIe controller selected over PhyTest, a lane it disables is
  // tri-stated, and Tx EQ is on only where it enables it (PHY Control's Tx
  // Eq Enable), or as PhyTest set it with `txEqFromPhyTest`. Electrical idle
  // keeps the Transmitter on with the lane held low.
  val lanes = io.analog.lanes
  val txEn = lanes.mbTxDataEn ++ Seq(
    lanes.mbTxValidEn,
    lanes.mbTxTrackEn,
    lanes.mbTxClkEn,
    lanes.mbTxClkEn
  )
  require(txEn.length == Phy.clkNLane(numLanes) + 1)
  val tileOff = TxLaneCtlIO.off
  for (((out, in), en) <- io.txctlOut.zip(io.txctlIn).zip(txEn)) {
    out := in
    when(
      io.ctlSel && (!en || !(io.analog.txEqEnable || io.txEqFromPhyTest))
    ) {
      out.tile.ENP_EQ := tileOff.ENP_EQ
      out.tile.ENN_EQ := tileOff.ENN_EQ
    }
    when(io.ctlSel && !en) {
      out.tile.ENP := tileOff.ENP
      out.tile.ENN := tileOff.ENN
    }
  }

  // With the controller selected, it sets Rx termination on every lane: every
  // leg on where Rx Termination Status says terminated (its per-rate table at
  // the operating rate, under PHY Control), every leg off elsewhere. With
  // `rxTermFromRateTable`, a terminated lane takes the clock register block's
  // code for the rate instead of every leg, as calibrated against the ZQ
  // resistor. With `rxTermFromPhyTest`, PhyTest's legs stand at every rate,
  // as when PhyTest owns the lanes; Rx Termination Status then shows only
  // what the controller would have set.
  val termLegs = Mux(
    io.rxTermFromRateTable,
    io.rxTermCode,
    PhySignalTranslation.allTermLegs
  )
  for ((out, in) <- io.rxctlOut.zip(io.rxctlIn)) {
    out := in
    when(io.ctlSel && !io.rxTermFromPhyTest) {
      out.tile.RES_ON := Mux(io.analog.rxTermEnable, termLegs, 0.U)
    }
  }
}

object PhySignalTranslation {

  /** Every Rx termination leg on: the controller's "terminated". */
  def allTermLegs: UInt =
    ((BigInt(1) << RxDataLane.TerminationBits) - 1).U(
      RxDataLane.TerminationBits.W
    )
}

/** Whether a lane carries the clock repair pattern, at any of its 48 UI
  * alignments. The pattern is 48 UI (16 clock cycles, then 8 low). Over two
  * words (64 UI) the 15 UI in the middle of the low stretch read 0 and
  * something reads 1, and the next two words do the same 32 UI on. A parked
  * lane, a lane stuck at 1, a free-running clock and data all fail. Registered,
  * so the compare stays off the word's own path. It needs the samples off the
  * partner's edges, which REPAIRCLK's own phase arranges.
  */
class ClkRepairDetector(serRatio: Int) extends Module {
  val io = IO(new Bundle {
    val word = Input(UInt(serRatio.W))
    val detected = Output(Bool())
  })
  val width = PatternDefs.clkRepairWidth
  val span = 2 * serRatio
  require(span >= width, "two words must cover a whole pattern")
  def high(i: Int): Boolean =
    PatternDefs.clkRepair.testBit(Math.floorMod(i, width))
  // 0 with both neighbours 0, so 0 wherever in its UI the sample lands
  val quiet =
    (0 until width).filter(i => !high(i - 1) && !high(i) && !high(i + 1))
  require(quiet.nonEmpty)

  // The older word in the low bits, so window bit b is b UI after its start
  val window = Cat(io.word, RegNext(io.word, 0.U(serRatio.W)))
  val active = window.orR
  val fits = VecInit((0 until width).map { s =>
    val mask = (0 until span)
      .filter(b => quiet.contains((s + b) % width))
      .map(BigInt(1) << _)
      .sum
    active && (window & mask.U(span.W)) === 0.U
  })
  val fitsPrev = RegNext(fits, VecInit(Seq.fill(width)(false.B)))
  io.detected := RegNext(
    (0 until width)
      .map(s => fits((s + serRatio) % width) && fitsPrev(s))
      .reduce(_ || _),
    false.B
  )
}

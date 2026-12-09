/*
  Maps the controller's PHY boundary onto the Chisel PHY. The mainband words
  go across as they are, and the controller's lane controls reach the tiles.
  PhyTest registers own every tile setting, and the controller only gates
  them while it is selected.
 */

package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.logphy.{
  AfeParams,
  AnalogSignalIO,
  MainbandLanes,
  PatternDefs
}
import edu.berkeley.cs.uciedigital.phy.{
  Phy,
  RxIO,
  RxLaneDigitalCtlIO,
  TxIO,
  TxLaneDigitalCtlIO
}
import edu.berkeley.cs.uciedigital.phy.macros.TxLaneCtlIO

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

    // The tile settings PhyTest holds, and what reaches the tiles
    val txctlIn = Input(Vec(numLanes + 4, new TxLaneDigitalCtlIO))
    val txctlOut = Output(Vec(numLanes + 4, new TxLaneDigitalCtlIO))
    val rxctlIn = Input(Vec(numLanes + 4, new RxLaneDigitalCtlIO))
    val rxctlOut = Output(Vec(numLanes + 4, new RxLaneDigitalCtlIO))

    // The receive divided clock, for the clock lane words made up below
    val rxClock = Input(Clock())
    val rxReset = Input(Reset())
  })

  io.analog.pllLock := io.pllLock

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
  io.mbRx.trk := io.phyRx.track

  // (TODO) the controller does not take the P clock lane's words yet, and
  // there is no N clock lane, so RCKP and RCKN get the REPAIRCLK clock
  // repair pattern here.
  val rxClkRepairWord = withClockAndReset(io.rxClock, io.rxReset) {
    val words = PatternDefs.repeatedPatternWords(
      PatternDefs.clkRepair,
      PatternDefs.clkRepairWidth,
      afe.mbSerializerRatio
    )
    val phase = RegInit(0.U(log2Ceil(math.max(2, words.length)).W))
    phase := Mux(phase === (words.length - 1).U, 0.U, phase + 1.U)
    VecInit(words)(phase)
  }
  io.mbRx.clkP := rxClkRepairWord
  io.mbRx.clkN := rxClkRepairWord

  // ===========================================================================
  // Tile controls
  // ===========================================================================
  // With the UCIe controller selected over PhyTest, a lane it disables is
  // tri-stated, and Tx EQ is on only where it enables it. Electrical idle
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
    when(io.ctlSel && (!en || !io.analog.txEqEnable)) {
      out.tile.ENP_EQ := tileOff.ENP_EQ
      out.tile.ENN_EQ := tileOff.ENN_EQ
    }
    when(io.ctlSel && !en) {
      out.tile.ENP := tileOff.ENP
      out.tile.ENN := tileOff.ENN
    }
  }

  // With the controller selected, Rx termination is on only where PhyTest
  // set it and the controller enables it, as Rx Termination Status reports
  for ((out, in) <- io.rxctlOut.zip(io.rxctlIn)) {
    out := in
    when(io.ctlSel && !io.analog.rxTermEnable) { out.tile.RES_ON := 0.U }
  }
}

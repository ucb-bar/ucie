package edu.berkeley.cs.uciedigital.phy

import chisel3._
import chisel3.experimental.noPrefix
import chisel3.util._
import edu.berkeley.cs.uciedigital.phy.macros._
import edu.berkeley.cs.uciedigital.phy.macros.clocking._

/** Lane numbering, the same in both directions: the `numLanes` data lanes, then
  * valid, track, and the two forwarded-clock lanes. TX has all `numLanes + 4`
  * tiles. On RX the first `numLanes + 2` carry the link's words; the P clock
  * lane taps the forwarded clock for the lane clock network and deserializes it
  * too, for `PhyTest` to show software. The N clock bump has only a termination
  * and an ESD clamp: nothing uses it.
  *
  * Per-lane controls in [[PhyRegsIO]], lane clocks from `ClkDistNetwork`, taps
  * in [[PhyDebugIO]] and the bump fan-out all use this order. [[TxIO]] and
  * [[RxIO]] name their lanes instead.
  *
  * The PHY does not repair lanes. Moving valid to another lane is a test
  * function in `PhyTest`. For checking the forwarded clock, the RX can run off
  * this die's TX clock (`rxClkFromTxQ`), so that the P clock lane's
  * deserializer samples the forwarded clock as data.
  */
object Phy {
  // Bits per lane per divided clock cycle, set by the TX tile's serializer.
  val SerdesRatio = TxLane.SerdesRatio

  // Lanes that can carry the valid waveform in a test: the data lanes, the
  // valid lane and the track lane. Not the clock lanes, which have no RX
  // counterpart. Codes equal the physical lane index for data and valid.
  // `trackValidLaneSel` names TX physical lane `numLanes + 3` and RX physical
  // lane `numLanes + 1`, because only TX has clock lanes in between.
  def validLaneSelCount(numLanes: Int): Int = numLanes + 2

  // Width of a valid lane select field.
  def validLaneSelWidth(numLanes: Int): Int =
    log2Ceil(validLaneSelCount(numLanes))

  // Default and reset value of both selects: the valid lane.
  def defaultValidLaneSel(numLanes: Int): Int = numLanes

  // Select code for the track lane. The mainband protocol doesn't use track,
  // so moving valid there works around a broken valid lane without losing a
  // data lane.
  def trackValidLaneSel(numLanes: Int): Int = numLanes + 1

  // Lane layout; see the numbering above.
  def numTxLanes(numLanes: Int): Int = numLanes + 4
  // Every RX tile: data, valid, track and the P clock lane.
  def numRxLanes(numLanes: Int): Int = numLanes + 3
  // The RX lanes whose words carry the link: data, valid and track.
  def numRxDataLanes(numLanes: Int): Int = numLanes + 2
  def validLane(numLanes: Int): Int = numLanes
  def trackLane(numLanes: Int): Int = numLanes + 1
  def clkPLane(numLanes: Int): Int = numLanes + 2
  def clkNLane(numLanes: Int): Int = numLanes + 3

  // The RX words in lane order. Useful wherever a lane index is dynamic, since
  // a bundle cannot be indexed.
  def rxLaneWords(rx: RxIO, numLanes: Int): Vec[UInt] =
    VecInit((0 until numLanes).map(rx.data(_)) ++ Seq(rx.valid, rx.track))

  // Maximum `PhyRegsIO.txUiDelay` and `rxUiDelay`: two words. Enough to move
  // any word boundary to any other, plus a word of lane-to-lane skew.
  val MaxUiDelay = 2 * SerdesRatio
  val uiDelayWidth = log2Ceil(MaxUiDelay + 1)

  // Delays a lane's stream by `delay` UI, using the two previous words. 0
  // returns `word` with no added latency; larger than `MaxUiDelay` is clamped.
  // Takes one word per cycle of the current clock.
  def delayUi(word: UInt, delay: UInt): UInt = {
    val prev = RegNext(word, 0.U)
    val prev2 = RegNext(prev, 0.U)
    val clamped =
      Mux(delay > MaxUiDelay.U, MaxUiDelay.U, delay)
    (Cat(word, prev, prev2) >> (MaxUiDelay.U - clamped))(SerdesRatio - 1, 0)
  }

  // Lane tile instance names, by role, so the physical flow and waveforms are
  // easier to read.
  def laneName(prefix: String, lane: Int, numLanes: Int): String =
    if (lane < numLanes) s"${prefix}data$lane"
    else if (lane == validLane(numLanes)) s"${prefix}valid"
    else if (lane == trackLane(numLanes)) s"${prefix}track"
    else if (lane == clkPLane(numLanes)) s"${prefix}clkp"
    else s"${prefix}clkn"
}

/** One serdes word per TX lane, declared in lane order. */
class TxIO(numLanes: Int = 16) extends Bundle {
  val data = Vec(numLanes, Bits(Phy.SerdesRatio.W))
  val valid = Bits(Phy.SerdesRatio.W)
  val track = Bits(Phy.SerdesRatio.W)
  val clkp = Bits(Phy.SerdesRatio.W)
  val clkn = Bits(Phy.SerdesRatio.W)
}

/** One deserialized word per RX tile, in [[TxIO]]'s order. The P clock lane's
  * word is what its deserializer makes of the forwarded clock: only `PhyTest`
  * reads it, for software to check that clock with. The N clock bump has no
  * tile.
  */
class RxIO(numLanes: Int = 16) extends Bundle {
  val data = Vec(numLanes, Bits(Phy.SerdesRatio.W))
  val valid = Bits(Phy.SerdesRatio.W)
  val track = Bits(Phy.SerdesRatio.W)
  val clkp = Bits(Phy.SerdesRatio.W)
}

// Sideband bumps as the PHY sees them. On TX, the `SbDriver` on each bump does
// the 2:1 serialization, so the digital side provides two half-rate bits and
// their clock.
class SbIO extends Bundle {
  val txClk = Input(new SbSerialIO)
  val txData = Input(new SbSerialIO)
  val rxClk = Output(Clock())
  val rxData = Output(Bool())
}

/** Nets the PHY taps for observation: fanouts of existing link nets. The debug
  * bumps, their mux and their pad drivers are in `PhyTest`.
  */
class PhyDebugIO(numLanes: Int = 16) extends Bundle {
  // Lane clocks for the tester's own lanes (TX data debug, loopback TX,
  // loopback RX, in that order), from TxClk through the lane clock network.
  val testTxLaneClk = Output(Vec(ClkDistNetwork.numTestLanes, Clock()))
  // The two half rate bits each sideband bump driver serializes, clock then
  // data: `D0` goes out first. Tapped here rather than taken from the tester's
  // own sideband output so that they are whichever controller's currently owns
  // the sideband.
  val sbTxClkD0 = Output(Bool())
  val sbTxClkD1 = Output(Bool())
  val sbTxDataD0 = Output(Bool())
  val sbTxDataD1 = Output(Bool())
  // TX global divided clock, i.e. the clock the TX lanes take their words on.
  val txDivClk = Output(Clock())
  // `vin_gated` for the duty-cycle corrector controllers of the tester's
  // lanes, all of them on TxClk: high while the TX clock gate may stop it.
  val txDccVinGated = Output(Bool())
  // RX global divided clock, the one the RX lanes hand their words over on.
  val rxDivClk = Output(Clock())
  // The PHY test clock, the tile's `PhyTestClk`; the router takes it to the
  // muxes, as it does the two divided clocks above.
  val phyTestClk = Output(Clock())
  // The clocks the lane clock distribution network delivers to the tester's
  // observation muxes, one buffered branch per mux:
  //   - the quadrature TX clock divided by 16;
  //   - the PSIJ trainer PLL divided by 16, low on a PHY without it;
  //   - the digital bypass, sideband bypass and reference clocks, each after
  //     its clock receiver;
  //   - the TX and forwarded RX clocks, each divided by 256.
  val txClkQDiv16 = Output(Vec(ClkDistNetwork.numDebugMuxes, Clock()))
  val psijPllDiv16 = Output(Vec(ClkDistNetwork.numDebugMuxes, Clock()))
  val digitalBypassClk = Output(Vec(ClkDistNetwork.numDebugMuxes, Clock()))
  val sidebandBypassClk = Output(Vec(ClkDistNetwork.numDebugMuxes, Clock()))
  val refClk = Output(Vec(ClkDistNetwork.numDebugMuxes, Clock()))
  val txClkDiv256 = Output(Vec(ClkDistNetwork.numDebugMuxes, Clock()))
  val rxClkDiv256 = Output(Vec(ClkDistNetwork.numDebugMuxes, Clock()))
  // Bit 0 of RX data lane 0's deserializer output, before the bit shuffle,
  // in the RX divided clock domain.
  val rxDataLsb = Output(Bool())
  // Bit 0 of TX data lane 0's word after the bit shuffle, one word before the
  // lane's hand-off registers pass it to the serializer, in the TX divided
  // clock domain.
  val txDataLsb = Output(Bool())
}

class PhyBumpsIO(numLanes: Int = 16) extends Bundle {
  val txData = Output(Vec(numLanes, Bool()))
  val txValid = Output(Bool())
  val txTrack = Output(Bool())
  val txClkP = Output(Clock())
  val txClkN = Output(Clock())
  val rxData = Input(Vec(numLanes, Bool()))
  val rxValid = Input(Bool())
  val rxTrack = Input(Bool())
  val rxClkP = Input(Clock())
  val rxClkN = Input(Clock())
  val sbTxClk = Output(Clock())
  val sbTxData = Output(Bool())
  val sbRxClk = Input(Clock())
  val sbRxData = Input(Bool())
  val bypassClk = Input(Clock())
  val digitalBypassClk = Input(Clock())
  // 800 MHz bypass for the sideband, which runs at its own rate.
  val sidebandBypassClk = Input(Clock())
  // 100 MHz reference for the clocking tile's PLL.
  val refClk = Input(Clock())

}

// PHY clock and reset IOs.
class PhyClkRstIO extends Bundle {
  // The UCIe reset, from the clock register block on the chip clock, so
  // asynchronous to every PHY clock. Each UCIe clock domain synchronizes it
  // separately. The chip reset doesn't reach them.
  val reset = Input(Bool())
  // Divider resets, one per direction, from the clock register block. Only the
  // UCIe reset and the divider reset bit assert them, so the global divider
  // and every tile divider start together and keep a fixed phase. They are
  // asynchronous, so release them only with that direction's clock stopped
  // (`clkEn` low for TX, `rxClkEn` low for RX). Every divider then restarts on
  // the first edge after the clock returns.
  val txDividerRstb = Input(AsyncReset())
  val rxDividerRstb = Input(AsyncReset())
  // Meant to reset the clocking tile's main clock dividers, which make TxClk
  // and TxClkQ, but `main_clk_sel_core` has no reset, so it reaches nothing.
  // An apply pulses it after a change that may upset their phase, and it
  // asserts with `txDividerRstb`.
  val txClkGenRstb = Input(AsyncReset())
  // Resets the clocking tile's PHY test and sideband dividers and the TX clock
  // gate, and the RX clock gate. From the chip reset.
  val clkTileRstb = Input(AsyncReset())
  // Per-direction datapath resets for logic on the TX or RX divided clock
  // (serdes handoff registers, PHY side of the async queues), not the
  // dividers. The clock keeps running, so the reset applies and releases
  // synchronously.
  val txDatapathRst = Input(Bool())
  val rxDatapathRst = Input(Bool())

  // Clocking tile configuration. It decides where the PHY clocks come from, so
  // it lives in a register block on the chip clock and arrives here, not
  // through `PhyRegsIO`.
  val mainClkSel = Input(UInt(ClockingTile.mainClkSelWidth.W))
  val pll8En = Input(Bool())
  val pll12En = Input(Bool())
  // Each PLL's loop settings and RDAC code, and PLL8's coarse frequency code.
  val pll8Cfg = Input(new PllCfgIO)
  val pll12Cfg = Input(new PllCfgIO)
  val pll8Dcoarse = Input(UInt(ClockingTile.pllDcoarseWidth.W))
  val txClkDiv = Input(UInt(ClockingTile.txClkDivWidth.W))
  val txClkPhase = Input(UInt(ClockingTile.txClkPhaseWidth.W))
  val phyTestClkDiv = Input(UInt(ClockingTile.phyTestClkDivWidth.W))
  // Sources of the PHY test and TX sideband dividers: a PLL or the analog
  // bypass pin.
  val phyTestClkSrcSel = Input(UInt(ClockingTile.phyTestClkSrcSelWidth.W))
  val phyTestClkBypassEn = Input(Bool())
  val sbClkDiv = Input(UInt(ClockingTile.sbClkDivWidth.W))
  val sbClkSrcSel = Input(UInt(ClockingTile.sbClkSrcSelWidth.W))
  val sbClkBypassEn = Input(Bool())
  // Enables for the PHY test and TX sideband clocks, each at a glitch-free
  // gate after its bypass mux. Low stops the clock so its source, ratio or
  // bypass select can change safely.
  val phyTestClkEn = Input(Bool())
  val sbClkEn = Input(Bool())
  // Runs the RX lanes from the TX quadrature clock rather than the recovered
  // RX forwarded clock, for when the far side's clock is not behaving. The P
  // clock lane then samples the forwarded clock as data, so software can see
  // in its words (`PhyTest`'s `rxClkPWords`) whether one arrives.
  val rxClkFromTxQ = Input(Bool())
  // The global delay line on the TX quadrature clock.
  val clkPhaseSel = Input(UInt(ClockingTile.phaseSelWidth.W))
  // Enables TxClk and TxClkQ at the TX clock gate after the global delay line.
  // Low stops both, so the source, ratio, phase or delay code can change with
  // no edge reaching a lane. The PHY test and sideband clocks keep running.
  val clkEn = Input(Bool())
  // The TX clock gate's tap select: 0 the tap that changes as TxClk rises, 1
  // the one half a period earlier. See `ClkGateEdgeSel`.
  val clkGateEdgeSel = Input(Bool())
  // Enables the RX clock at the RX clock gate, after the mux `rxClkFromTxQ`
  // switches. Low stops the whole RX clock tree, on either source. The gate
  // synchronizes it to the clock it gates, as the TX gate does to TxClk, so
  // it takes effect 3 to 4 RX clock periods later, and only while that clock
  // runs.
  val rxClkEn = Input(Bool())

  // The PSIJ tracker and trainer PLL, on a PHY that has them.
  val psij = new PhyPsijIO

  // The chip clock and the chip reset, as the clock register block takes
  // them: the reset asynchronous and active high, released in step with the
  // clock. The ZQ calibration controller runs on them, so its settings and
  // status reach that block with no crossing. 500 MHz or slower
  // (`ZqCal.MaxClockMHz`).
  val chipClk = Input(Clock())
  val chipRst = Input(Bool())
  // The ZQ calibration, on a PHY that has it.
  val zqCal = new PhyZqCalIO

  // Per-PLL lock from the clocking tile, which ties both high (the PLL cells
  // have no lock output). After a change, the register block waits for the
  // PLL `mainClkSel` selects before opening the clocks. X2 counts as locked
  // when PLL8 is.
  val pll8Lock = Output(Bool())
  val pll12Lock = Output(Bool())
  // Each PLL's loop state, for observation; asynchronous to every clock here.
  val pll8CodeFull = Output(UInt(20.W))
  val pll8CodeInt = Output(UInt(8.W))
  val pll12CodeFull = Output(UInt(20.W))
  val pll12CodeInt = Output(UInt(8.W))

  // PHY test clock (~1 GHz), the tile's `PhyTestClk`. Clocks PhyTest, its
  // register block and the lane controls. It must run whenever the RX AFEs
  // must be active: its source running and `phyTestClkEn` on. The TX clock
  // gate doesn't affect it.
  val phyTestClk = Output(Clock())
  // The UCIe reset for the PHY test clock domain, released against
  // `phyTestClk`.
  val phyTestRst = Output(Bool())

  // TX sideband clock (800 MHz), the tile's `SbClk`, and its reset. Clocks the
  // UCIe controller, its registers and the sideband serializers.
  val sbClk = Output(Clock())
  val sbRst = Output(Bool())

  val txDivClk = Output(Clock())
  // Reset for logic on `txDivClk`: the PHY side of the async queues and the
  // control logic beside them. Not a divider reset (see `txDividerRstb`).
  // The UI-delay and hand-off registers take the reset unsynchronized
  // instead; see `Phy`.
  // Synchronized here because `txDivClk` exists only inside the PHY, but the
  // queues' divided-clock ends outside it need this reset too.
  val txDatapathRstSync = Output(Bool())

  val rxDivClk = Output(Clock())
  val rxDatapathRstSync = Output(Bool())
}

// Combinational bit remap of a serdes word: `dout(i)` is `din(permutation(i))`.
//
// One sits before each TX lane's hand-off registers and after each RX lane's,
// so software can fix a bit-order mismatch. Both reset to the identity: the lane
// wrappers already put bit 0 first on the wire (TX) or first received (RX), so
// an offset capture is a rotation of the stream, not a scramble.
// `permutation` need not be a bijection; repeating an index broadcasts that
// bit, which helps drive fixed patterns in bring-up.
class Shuffler(width: Int) extends RawModule {
  val io = IO(new Bundle {
    val din = Input(UInt(width.W))
    val dout = Output(UInt(width.W))
    val permutation = Input(Vec(width, UInt(log2Ceil(width).W)))
  })

  io.dout := VecInit((0 until width).map(i => io.din(io.permutation(i)))).asUInt
}

class HandoffIO extends Bundle {
  val clk = Input(Clock())
  val rst = Input(AsyncReset())
  val sampleNegedge = Input(Bool())
  val din = Input(UInt(Phy.SerdesRatio.W))
  val dout = Output(UInt(Phy.SerdesRatio.W))
}

/** The registers that hand a word to a TX tile, beside its word pins. The tile
  * takes `direct`, or with `sampleNegedge` a copy from the other clock edge,
  * which it loads one word later.
  */
class TxHandoff extends RawModule {
  val io = IO(new HandoffIO)
  val direct = withClockAndReset(io.clk, io.rst) { RegNext(io.din, 0.U) }
  val backup = withClockAndReset((!io.clk.asBool).asClock, io.rst) {
    RegNext(direct, 0.U)
  }
  io.dout := Mux(io.sampleNegedge, backup, direct)
}

/** The registers that take a word from an RX tile's word pins. `direct`
  * captures half a period after the tile's update; with `sampleNegedge`,
  * `backup` captures a whole period after it and `retimed` passes that on.
  */
class RxHandoff extends RawModule {
  val io = IO(new HandoffIO)
  val direct = withClockAndReset(io.clk, io.rst) { RegNext(io.din, 0.U) }
  val backup = withClockAndReset((!io.clk.asBool).asClock, io.rst) {
    RegNext(io.din, 0.U)
  }
  val retimed = withClockAndReset(io.clk, io.rst) { RegNext(backup, 0.U) }
  io.dout := Mux(io.sampleNegedge, retimed, direct)
}

class TxLaneDigitalCtlIO extends Bundle {
  // Control that goes straight out to the analog tile's pins.
  val tile = new TxLaneCtlIO
  val shuffler = Vec(32, UInt(5.W))
  val sample_negedge = Bool()
  // The settings of the tile's duty-cycle corrector controller.
  val dcc = new DccCtlIO
}

class RxLaneDigitalCtlIO extends Bundle {
  // Control that goes straight out to the analog tile's pins: termination,
  // the front end's DAC, and the clock delay line (more taps sample later).
  val tile = new RxLaneCtlIO
  val shuffler = Vec(32, UInt(5.W))
  val sample_negedge = Bool()
  // The settings of the tile's duty-cycle corrector controller.
  val dcc = new DccCtlIO
}

class PhyRegsIO(numLanes: Int = 16) extends Bundle {
  // TX CONTROL
  // Per-tile lane control, one entry per lane in the layout order described on
  // `Phy`. Each `shuffler` is a bit permutation within its own lane.
  val txctl = Input(Vec(numLanes + 4, new TxLaneDigitalCtlIO))

  // RX CONTROL
  // Per-tile lane control, indexed like `txctl`. The P forwarded-clock lane is
  // an RX tile like the rest; its delay line and corrector are on its
  // deserializer's clock, not on the tap it hands the lane clock network. The
  // N clock bump has only a termination, so only its `RES_ON` does anything.
  // On the PSIJ tracker's lane the tracker is part of the tile, and `Dctrl`
  // reaches the tile's delay line as the tracker's manual code.
  val rxctl = Input(Vec(numLanes + 4, new RxLaneDigitalCtlIO))
  // Per TX lane (indexed like `txctl`): whole-UI delay before the serializer,
  // 0 to `Phy.MaxUiDelay`. At 1, a word's last UI goes out first in the next
  // word. Removes whole-UI lane-to-lane skew at the far RX; the tile's `Dctrl`
  // handles fractions of a UI. A gated clock's postamble must cover the
  // largest data lane delay, or the end of a burst has no clock. On a
  // forwarded clock lane, an odd delay inverts the clock relative to the data.
  val txUiDelay =
    Input(Vec(Phy.numTxLanes(numLanes), UInt(Phy.uiDelayWidth.W)))
  // Per RX lane (data, valid, track): whole-UI delay after the shuffler, 0 to
  // `Phy.MaxUiDelay`. At 1, a word's last UI becomes the first UI of the next.
  // The RX word boundary depends on where the RX dividers left reset, so it
  // need not match the far TX's words. `align_rx_words` measures this with
  // PhyTest and sets these so each lane's words start where the far TX's do;
  // the UCIe controller's aligner finds the boundary on valid by itself.
  // Different values per lane remove whole-UI skew. They count UI, so they
  // hold at one rate: the UCIe controller changes rate during training
  // (MBINIT at 4 GT/s), so under it only a shift that is whole UI at every
  // rate it trains through carries over, and skew in ps belongs in the tiles'
  // `Dctrl`. After a gated burst, the RX hands on its last word only after
  // `rxUiDelay` more UI of forwarded clock arrive.
  val rxUiDelay =
    Input(Vec(Phy.numRxDataLanes(numLanes), UInt(Phy.uiDelayWidth.W)))

  // DUTY-CYCLE CORRECTORS
  // Each tile's controller settings are the `dcc` field of its `txctl`/`rxctl`
  // entry, the RDAC target among them. Each tile's controller status, in lane
  // order, `txctl` and `rxctl`; RX has no entry for the N clock bump, the last.
  val txDcc = Output(Vec(Phy.numTxLanes(numLanes), new DccStatusIO))
  val rxDcc = Output(Vec(Phy.numRxLanes(numLanes), new DccStatusIO))
}

/** Raw overrides of the PHY's analog macro pins that the register file
  * otherwise reaches through decoding: while one is selected, its pins come
  * from its registers as written. See `UcieAnalogRegs`.
  */
class PhyRawIO(numLanes: Int) extends Bundle {
  val clkTile = new ClkTileRawIO

  /** The TX tiles' correctors, in `txctl` order. */
  val txDcc = Vec(numLanes + 4, new RawOverride(new DccRawPinsIO))

  /** The RX tiles' correctors, in `rxctl` order: data, valid, track and the P
    * clock lane (the N clock bump has no tile).
    */
  val rxDcc = Vec(Phy.numRxLanes(numLanes), new RawOverride(new DccRawPinsIO))

  /** Every tile's and divider's reset pin, each its own bit. */
  val rst = new RawOverride(new PhyRstRawPinsIO(numLanes))

  /** The PSIJ trainer PLL's pins that follow its enable, and its debug
    * divider's reset. Only on a PHY with the PLL.
    */
  val psijPll = new RawOverride(new PsijPllRawPinsIO)

  /** The PSIJ tracker's manual code, which the tracker lane's `Dctrl` count
    * sets. Only on a PHY with the tracker.
    */
  val psijCode = new RawOverride(UInt(PsijTracker.codeWidth.W))
}

/** The PSIJ trainer PLL's pins that the decoded path ties to its enable, as
  * written: `reset`, `Dbias` and its debug divider's `RESET`.
  */
class PsijPllRawPinsIO extends Bundle {
  val reset = Bool()
  val Dbias = UInt(9.W)
  val debugDivRst = Bool()
}

/** The PHY's reset pins, active high, one bit each: in place of the divider
  * resets (the shared ones and the PSIJ tracker's reference divider's own) and
  * the clocking tile's reset while selected.
  */
class PhyRstRawPinsIO(numLanes: Int) extends Bundle {
  val txTile = UInt((numLanes + 4).W)
  val rxTile = UInt(Phy.numRxLanes(numLanes).W)

  /** `txClkDiv`, `rxClkDiv`, `txClkQDebugDiv`, `txDebugDiv`, `rxDebugDiv` and
    * the PSIJ tracker's reference divider, from bit 0.
    */
  val divider = UInt(6.W)

  /** The RX clock gate in the distribution network. */
  val rxClkGate = Bool()
}

class PhyIO(numLanes: Int = 16, hasZqCal: Boolean = false) extends Bundle {
  // DIGITAL INTERFACE
  // =====================
  val clkRst = new PhyClkRstIO
  val regs = new PhyRegsIO(numLanes)
  val tx = Input(new TxIO(numLanes))
  val rx = Output(new RxIO(numLanes))
  val sb = new SbIO
  // Observation taps for the tester's debug bumps.
  val debug = new PhyDebugIO(numLanes)
  val raw = Input(new PhyRawIO(numLanes))

  // TOP INTERFACE
  // =====================
  val top = new PhyBumpsIO(numLanes)
  // The ZQ bump, with the external 50 ohm resistor, on a PHY with the ZQ
  // calibration.
  val zqCal50ohm = Option.when(hasZqCal)(Input(Bool()))
}

/** @param psijTrackerLane
  *   the RX data lane whose tile has the PSIJ tracker built in, if any
  * @param hasPsijPll
  *   whether the PHY has the PSIJ trainer PLL
  * @param dccCalImpl
  *   the source of `dcc_cal`, the controller beside each lane tile
  * @param hasZqCal
  *   whether the PHY has the ZQ calibration macro and its controller
  */
class Phy(
    numLanes: Int = 16,
    clkDistLayout: ClkDistLayout = ClkDistLayout.Behavioral,
    psijTrackerLane: Option[Int] = None,
    hasPsijPll: Boolean = false,
    dccCalImpl: DccCalImpl = DccCalImpl.Model,
    hasZqCal: Boolean = false
)(implicit includeDefaultModels: Boolean = false)
    extends RawModule {
  val io = IO(new PhyIO(numLanes, hasZqCal))
  psijTrackerLane.foreach(lane =>
    require(
      lane >= 0 && lane < numLanes,
      s"the PSIJ tracker drives a data lane, not lane $lane"
    )
  )

  // Single-ended clock bumps, each into a clock receiver (ESD clamp
  // and receiver in one macro, not inverting). All four are the same cell; the
  // analog bypass clock is the high-speed one, and the other three run at
  // 1 GHz or less.
  val bypassClkRx = Module(new ClkRx(ClkRxKind.HighSpeed))
  bypassClkRx.io.Vin := io.top.bypassClk
  val digitalBypassClkRx = Module(new ClkRx(ClkRxKind.LowSpeed))
  digitalBypassClkRx.io.Vin := io.top.digitalBypassClk
  val sidebandBypassClkRx = Module(new ClkRx(ClkRxKind.LowSpeed))
  sidebandBypassClkRx.io.Vin := io.top.sidebandBypassClk
  val refClkRx = Module(new ClkRx(ClkRxKind.LowSpeed))
  refClkRx.io.Vin := io.top.refClk

  // Clocking tile: sources the PHY test, TX sideband, TX data, and TX
  // quadrature clocks.
  val clkTile = Module(new ClockingTile)
  clkTile.io.Raw := io.raw.clkTile
  clkTile.io.PhaseSel := io.clkRst.clkPhaseSel
  clkTile.io.MainClkSel := io.clkRst.mainClkSel
  clkTile.io.Pll8En := io.clkRst.pll8En
  clkTile.io.Pll12En := io.clkRst.pll12En
  clkTile.io.Pll8Cfg := io.clkRst.pll8Cfg
  clkTile.io.Pll12Cfg := io.clkRst.pll12Cfg
  clkTile.io.Pll8Dcoarse := io.clkRst.pll8Dcoarse
  clkTile.io.TxClkDiv := io.clkRst.txClkDiv
  clkTile.io.TxClkPhase := io.clkRst.txClkPhase
  clkTile.io.PhyTestClkDiv := io.clkRst.phyTestClkDiv
  clkTile.io.PhyTestClkSrcSel := io.clkRst.phyTestClkSrcSel
  // The tile pin keeps the cell's name; `clkEn` is the same enable.
  clkTile.io.ClkGateEn := io.clkRst.clkEn
  clkTile.io.ClkGateEdgeSel := io.clkRst.clkGateEdgeSel
  clkTile.io.TxClkGenRstb := io.clkRst.txClkGenRstb
  clkTile.io.ClkTileRstb := io.clkRst.clkTileRstb
  clkTile.io.PhyTestClkBypassEn := io.clkRst.phyTestClkBypassEn
  clkTile.io.PhyTestClkEn := io.clkRst.phyTestClkEn
  clkTile.io.SbClkDiv := io.clkRst.sbClkDiv
  clkTile.io.SbClkSrcSel := io.clkRst.sbClkSrcSel
  clkTile.io.SbClkBypassEn := io.clkRst.sbClkBypassEn
  clkTile.io.SbClkEn := io.clkRst.sbClkEn

  io.clkRst.pll8Lock := clkTile.io.Pll8Lock
  io.clkRst.pll12Lock := clkTile.io.Pll12Lock
  io.clkRst.pll8CodeFull := clkTile.io.Pll8CodeFull
  io.clkRst.pll8CodeInt := clkTile.io.Pll8CodeInt
  io.clkRst.pll12CodeFull := clkTile.io.Pll12CodeFull
  io.clkRst.pll12CodeInt := clkTile.io.Pll12CodeInt

  io.clkRst.phyTestClk := clkTile.io.PhyTestClk
  io.clkRst.sbClk := clkTile.io.SbClk
  // The TX sideband clock is its own domain, so its logic needs the UCIe reset
  // released on that clock, not the PHY test clock.
  val sbRstSync = Module(new RstSync)
  sbRstSync.io.rstbAsync := !io.clkRst.reset
  sbRstSync.io.clk := io.clkRst.sbClk
  io.clkRst.sbRst := !sbRstSync.io.rstbSync
  val phyTestRstSync = Module(new RstSync)
  phyTestRstSync.io.rstbAsync := !io.clkRst.reset
  phyTestRstSync.io.clk := io.clkRst.phyTestClk
  io.clkRst.phyTestRst := !phyTestRstSync.io.rstbSync

  // DUTY-CYCLE CORRECTORS
  //
  // Each lane tile's controller runs on the PHY test clock, beside its tile,
  // with its settings from `txctl`/`rxctl`. For mode 3 it needs to know when
  // its lane's clock may stop. The TX lanes' clock stops at the TX clock gate,
  // and the RX lanes' at the RX clock gate. Each flag follows its gate's
  // enable alone. So the RX clock stops with no flag when the RX runs on
  // TxClkQ and the TX gate shuts, and when a partner stops its forwarded clock
  // between bursts.
  def dccLane(dcc: DccLaneIO, ctl: DccCtlIO, vinGated: Bool): Unit = {
    dcc.clk := io.clkRst.phyTestClk
    dcc.rst := io.clkRst.phyTestRst
    dcc.ctl := ctl
    dcc.vinGated := vinGated
  }
  val txDccVinGated = Module(new DccVinGated)
  txDccVinGated.io.clk := io.clkRst.phyTestClk
  txDccVinGated.io.en := io.clkRst.clkEn
  val rxDccVinGated = Module(new DccVinGated)
  rxDccVinGated.io.clk := io.clkRst.phyTestClk
  rxDccVinGated.io.en := io.clkRst.rxClkEn
  io.debug.txDccVinGated := txDccVinGated.io.vinGated

  // Lane clocks are single-ended; each tile makes its own differential pair.
  // The network sends TxClk to the data, valid and track lanes and TxClkQ to
  // the two forwarded-clock lanes. It also carries the analog and PHY test
  // bypass clocks into the clocking tile.
  val clkDist = Module(new ClkDistNetwork(clkDistLayout))
  clkDist.io.bypassClk := bypassClkRx.io.Vout
  clkDist.io.digitalBypassClk := digitalBypassClkRx.io.Vout
  clkDist.io.sidebandBypassClk := sidebandBypassClkRx.io.Vout
  clkDist.io.refClk := refClkRx.io.Vout
  clkTile.io.BypassClk := clkDist.io.tileBypassClk
  clkTile.io.DigBypassClk := clkDist.io.tileDigitalBypassClk
  clkTile.io.SbBypassClk := clkDist.io.tileSidebandBypassClk
  clkTile.io.RefClk := clkDist.io.tileRefClk
  clkDist.io.txClk := clkTile.io.TxClk
  clkDist.io.txClkQ := clkTile.io.TxClkQ
  // The tile's PLL outputs, through the network and back into the tile.
  clkDist.io.pll8Clk := clkTile.io.Pll8Clk
  clkDist.io.pll12Clk := clkTile.io.Pll12Clk
  clkTile.io.TxClkGenPll8Clk := clkDist.io.tileTxClkGenPll8Clk
  clkTile.io.TxClkGenPll12Clk := clkDist.io.tileTxClkGenPll12Clk
  clkTile.io.PhyTestDivPll8Clk := clkDist.io.tilePhyTestDivPll8Clk
  clkTile.io.PhyTestDivPll12Clk := clkDist.io.tilePhyTestDivPll12Clk
  clkTile.io.SbDivPll8Clk := clkDist.io.tileSbDivPll8Clk
  clkTile.io.SbDivPll12Clk := clkDist.io.tileSbDivPll12Clk
  clkDist.io.txClkGenTxClk := clkTile.io.TxClkGenTxClk
  clkDist.io.txClkGenTxClkQ := clkTile.io.TxClkGenTxClkQ
  clkDist.io.txDelayLineVout := clkTile.io.TxDelayLineVout
  // The tester's lanes and observation muxes also take clocks from the
  // network, so nothing else loads its roots.
  io.debug.testTxLaneClk := clkDist.io.testTxLaneClk
  io.debug.digitalBypassClk := clkDist.io.muxDigitalBypassClk
  io.debug.sidebandBypassClk := clkDist.io.muxSidebandBypassClk
  io.debug.refClk := clkDist.io.muxRefClk

  // Set up sideband. Each bump gets an `SbDriver`, which is the 2:1 serializer,
  // the pad driver and the ESD clamp as one cell.
  val sbTxClk = Module(new SbDriver)
  sbTxClk.io.in := io.sb.txClk
  io.top.sbTxClk := sbTxClk.io.out.asClock
  val sbTxData = Module(new SbDriver)
  sbTxData.io.in := io.sb.txData
  io.top.sbTxData := sbTxData.io.out
  // Each sideband RX bump lands on a receiver, its ESD clamp and a buffer.
  val sbRxClkRx = Module(new SbReceiver)
  val sbRxDataRx = Module(new SbReceiver)
  sbRxClkRx.io.D2D_RX := io.top.sbRxClk.asBool
  sbRxDataRx.io.D2D_RX := io.top.sbRxData
  io.sb.rxClk := sbRxClkRx.io.Vout.asClock
  io.sb.rxData := sbRxDataRx.io.Vout
  // The half rate pairs as the bump drivers take them.
  io.debug.sbTxClkD0 := io.sb.txClk.d0
  io.debug.sbTxClkD1 := io.sb.txClk.d1
  io.debug.sbTxDataD0 := io.sb.txData.d0
  io.debug.sbTxDataD1 := io.sb.txData.d1

  // Global clock dividers.
  //
  // These and the lane tile dividers share each direction's reset and start
  // on the same edge, so `CLK16` runs in step with every tile's divided
  // clock. Words are handed over half a word period from where the tile acts:
  //  - A TX tile loads on its divided clock's rising edge, so the TX divided
  //    clock is `CLK16` inverted.
  //  - An RX tile outputs on its divided clock's falling edge, so the RX
  //    divided clock is `CLK16`.
  // TX
  // Each datapath reset comes from a flop, so the synchronizer input can't
  // glitch the way an OR of the UCIe reset and the strobe could. The flop is
  // set by the PHY test domain's reset (which asserts with the UCIe reset even
  // with no clock) and otherwise follows the strobe.
  val (txDatapathRstReg, rxDatapathRstReg) = withClockAndReset(
    io.clkRst.phyTestClk,
    io.clkRst.phyTestRst.asAsyncReset
  ) {
    (
      RegNext(io.clkRst.txDatapathRst, true.B),
      RegNext(io.clkRst.rxDatapathRst, true.B)
    )
  }
  // The dividers' reset is active high, the divider resets here active low.
  // Each pin takes its own raw reset bit instead while the override is on.
  def rstPin(shared: Bool, raw: Bool): AsyncReset =
    Mux(io.raw.rst.sel, raw, shared).asAsyncReset
  val txDividerRstHi = !io.clkRst.txDividerRstb.asBool
  val rxDividerRstHi = !io.clkRst.rxDividerRstb.asBool
  val dividerRaw = io.raw.rst.pins.divider
  val txClkDiv = Module(new Divider16Tx)
  txClkDiv.io.CLK_Single := clkDist.io.txClkDivClk
  txClkDiv.io.RESET := rstPin(txDividerRstHi, dividerRaw(0))
  // Through the network's buffer beside the divider (`txWordClk`), not
  // straight off the divider's output.
  io.clkRst.txDivClk := (!clkDist.io.txWordClk.asBool).asClock
  val txRstSync = Module(new RstSync)
  txRstSync.io.rstbAsync := !txDatapathRstReg
  txRstSync.io.clk := io.clkRst.txDivClk
  io.clkRst.txDatapathRstSync := !txRstSync.io.rstbSync
  io.debug.txDivClk := io.clkRst.txDivClk
  // RX
  val rxClkDiv = Module(new Divider16Rx)
  rxClkDiv.io.CLK_Single := clkDist.io.rxClkDivClk
  rxClkDiv.io.RESET := rstPin(rxDividerRstHi, dividerRaw(1))
  io.clkRst.rxDivClk := rxClkDiv.io.CLK16
  io.debug.rxDivClk := io.clkRst.rxDivClk
  io.debug.phyTestClk := clkTile.io.PhyTestClk
  val rxRstSync = Module(new RstSync)
  rxRstSync.io.rstbAsync := !rxDatapathRstReg
  rxRstSync.io.clk := io.clkRst.rxDivClk
  io.clkRst.rxDatapathRstSync := !rxRstSync.io.rstbSync

  // Observation dividers.
  //
  // The tester's muxes watch the quadrature TX clock divided by 16, through
  // one divider, and the TX and RX clocks divided by 256, through one more
  // divider on each global divider's output. The network buffers every clock
  // into a divider and every divided clock on from it, so none of these wires
  // is the router's. Each takes its direction's divider reset.
  val txClkQDebugDiv = Module(new Divider16Tx)
  txClkQDebugDiv.io.CLK_Single := clkDist.io.txClkQDebugDivClk
  txClkQDebugDiv.io.RESET := rstPin(txDividerRstHi, dividerRaw(2))
  clkDist.io.txClkQDiv16 := txClkQDebugDiv.io.CLK16
  io.debug.txClkQDiv16 := clkDist.io.muxTxClkQDiv16
  val txDebugDiv = Module(new Divider16Tx)
  clkDist.io.txClkDiv16 := txClkDiv.io.CLK16
  txDebugDiv.io.CLK_Single := clkDist.io.txDebugDivClk
  txDebugDiv.io.RESET := rstPin(txDividerRstHi, dividerRaw(3))
  clkDist.io.txClkDiv256 := txDebugDiv.io.CLK16
  io.debug.txClkDiv256 := clkDist.io.muxTxClkDiv256
  val rxDebugDiv = Module(new Divider16Rx)
  clkDist.io.rxClkDiv16 := rxClkDiv.io.CLK16
  rxDebugDiv.io.CLK_Single := clkDist.io.rxDebugDivClk
  rxDebugDiv.io.RESET := rstPin(rxDividerRstHi, dividerRaw(4))
  clkDist.io.rxClkDiv256 := rxDebugDiv.io.CLK16
  io.debug.rxClkDiv256 := clkDist.io.muxRxClkDiv256

  // PSIJ TRACKER
  //
  // The tracker is part of one RX data lane's tile (`RxPsijLane`): it drives
  // the tile's local delay line, and its replica runs on the tile's own clock.
  // So that the lane works whether or not the tracker does, the tracker starts
  // out of the loop: with `autoEn` low, the lane's own delay register goes to
  // the lane, as a tap count, from the tracker's next update. Updates follow
  // the tracker's reference, which runs whenever the RX clock does and its
  // divider is out of reset. With `rst` set the lane stays at 16 taps.
  //
  // The reference is the RX clock from the tree's root, divided by 16 with a
  // phase select (`PsijRefDiv`). Its reset is its own register's and the UCIe
  // reset, not the RX dividers': the replica's divider in the tracker has no
  // reset, and both count the same RX clock edges from behind the RX clock
  // gate, so their phase, and the lock, holds through an RX divider reset.
  // The lane loop below wires the rest of the tracker's pins.
  if (psijTrackerLane.nonEmpty) {
    val refDiv = Module(new PsijRefDiv)
    refDiv.suggestName("psijTrackerRefDiv")
    refDiv.io.Vin := clkDist.io.psijTrackerRefDivClk
    refDiv.io.rst := rstPin(io.clkRst.psij.trackerRefDiv.rst, dividerRaw(5))
    refDiv.io.sel := io.clkRst.psij.trackerRefDiv.sel
    clkDist.io.psijTrackerRefDiv16 := refDiv.io.clk_divided
  } else {
    clkDist.io.psijTrackerRefDiv16 := false.B.asClock
    io.clkRst.psij.trackerStatus := 0.U.asTypeOf(io.clkRst.psij.trackerStatus)
  }

  // PSIJ TRAINER PLL
  //
  // An 8 GHz PLL with a canceller for one periodic supply tone. It runs only
  // for observation: its clock goes to the tester's muxes divided by 16, and
  // at full rate to the TX data debug lane, which can take it in place of
  // TxClk. Its supply is its own, apart from that path's.
  if (hasPsijPll) {
    val pll = Module(new PsijPll)
    pll.suggestName("psijPll")
    val psij = io.clkRst.psij
    pll.io.clk_ref := clkDist.io.psijPllRefClk
    // As PLL8: off with its RDAC at zero, and its loop held, unless the raw
    // override drives them as written.
    val pllRaw = io.raw.psijPll
    pll.io.reset := Mux(pllRaw.sel, pllRaw.pins.reset, !psij.pllEn)
    pll.io.Dbias := Mux(
      pllRaw.sel,
      pllRaw.pins.Dbias,
      Mux(psij.pllEn, psij.pllCfg.dbias, 0.U)
    )
    pll.io.byp_en := !psij.pllCfg.autoEn
    pll.io.kp := psij.pllCfg.kp
    pll.io.ki := psij.pllCfg.ki
    pll.io.code_init := psij.pllCfg.codeInit
    pll.io.code_byp := psij.pllCfg.codeByp
    pll.io.Dcoarse := psij.pllDcoarse
    pll.io.Dcoarseb := ~psij.pllDcoarse
    val c = psij.pllCanceller
    pll.io.lms_en := c.lmsEn
    pll.io.trn_auto := c.trnAuto
    pll.io.w0_manual := c.w0Manual
    pll.io.trk_en := c.trkEn
    pll.io.freeze := c.freeze
    pll.io.phis_sel := c.phisSel
    pll.io.mu_sh0 := c.muSh0
    pll.io.mu_sh1 := c.muSh1
    pll.io.gear_en := c.gearEn
    pll.io.trk_sel := c.trkSel
    pll.io.listen_sel := c.listenSel
    pll.io.thr_k := c.thrK
    pll.io.mon_sel := c.monSel
    pll.io.mon_hold := c.monHold
    psij.pllStatus.codeInt := pll.io.code_int
    psij.pllStatus.codeFrac := pll.io.code_frac
    psij.pllStatus.stage := pll.io.stage
    psij.pllStatus.u := pll.io.u_out
    psij.pllStatus.w0 := pll.io.w0
    psij.pllStatus.a := pll.io.a_out
    psij.pllStatus.b := pll.io.b_out
    psij.pllStatus.mon := pll.io.mon
    clkDist.io.psijPllClk := pll.io.clk_out
    // Held while the PLL is off, so it leaves reset before the PLL's clock
    // starts.
    val debugDiv = Module(new Divider16Tx)
    debugDiv.suggestName("psijPllDebugDiv")
    debugDiv.io.CLK_Single := clkDist.io.psijPllDebugDivClk
    debugDiv.io.RESET :=
      Mux(pllRaw.sel, pllRaw.pins.debugDivRst, !psij.pllEn).asAsyncReset
    clkDist.io.psijPllDiv16 := debugDiv.io.CLK16
    clkDist.io.txDebugClkFromPsijPll := psij.txDebugClkFromPll
  } else {
    clkDist.io.psijPllClk := false.B.asClock
    clkDist.io.psijPllDiv16 := false.B.asClock
    clkDist.io.txDebugClkFromPsijPll := false.B
    io.clkRst.psij.pllStatus := 0.U.asTypeOf(io.clkRst.psij.pllStatus)
  }
  io.debug.psijPllDiv16 := clkDist.io.muxPsijPllDiv16

  // ZQ CALIBRATION
  //
  // The macro and its controller (`ZqCal`), on the chip clock and chip reset,
  // like the clock register block that drives them. The controller never
  // drives the lanes: software copies its codes into them. Without it, the
  // status reads 0.
  if (hasZqCal) {
    val zqCal = Module(new ZqCal)
    zqCal.suggestName("zqCal")
    zqCal.io.clk := io.clkRst.chipClk
    zqCal.io.rstN := !io.clkRst.chipRst
    zqCal.io.zq := io.zqCal50ohm.get
    zqCal.io.regs <> io.clkRst.zqCal
  } else {
    io.clkRst.zqCal.status := 0.U.asTypeOf(io.clkRst.zqCal.status)
  }

  // The UI delays and the hand-off registers below hold only data, so they
  // take each datapath reset flop directly, as an asynchronous reset,
  // with no synchronizer: it asserts and releases with no regard to the
  // divided clock. A release on a divided-clock edge can garble one word,
  // which the next edge overwrites; it leaves nothing in a wrong state.
  // Static timing needs an exception for their recovery and removal checks.
  val txDataRegRst = txDatapathRstReg.asAsyncReset
  val rxDataRegRst = rxDatapathRstReg.asAsyncReset

  // The TX words in lane order, for the uniform lane pipeline below.
  val txLaneDin = Wire(Vec(Phy.numTxLanes(numLanes), Bits(Phy.SerdesRatio.W)))
  for (lane <- 0 until numLanes) {
    txLaneDin(lane) := io.tx.data(lane)
  }
  txLaneDin(Phy.validLane(numLanes)) := io.tx.valid
  txLaneDin(Phy.trackLane(numLanes)) := io.tx.track
  txLaneDin(Phy.clkPLane(numLanes)) := io.tx.clkp
  txLaneDin(Phy.clkNLane(numLanes)) := io.tx.clkn
  val txLaneDelayed = withClockAndReset(io.clkRst.txDivClk, txDataRegRst) {
    VecInit(
      (0 until Phy.numTxLanes(numLanes)).map(lane =>
        Phy.delayUi(txLaneDin(lane), io.regs.txUiDelay(lane))
      )
    )
  }

  // TX lanes. Every lane is the same: a bit shuffle, the hand-off registers,
  // then a serializer.
  for (lane <- 0 until Phy.numTxLanes(numLanes)) {
    val laneName = Phy.laneName("tx", lane, numLanes)

    // Bit remap in terms of the lane's own word.
    val txShuffler = Module(new Shuffler(Phy.SerdesRatio))
    txShuffler.suggestName(s"${laneName}_shuffler")
    txShuffler.io.din := txLaneDelayed(lane)
    txShuffler.io.permutation := io.regs.txctl(lane).shuffler

    // The word is registered on the rising edge of `txDivClk` and the tile
    // loads it half a word period later, if the clock distribution is as
    // designed. Lanes with `sample_negedge` set relaunch it on the other edge
    // instead, one word period later. Which edge is centered in the load
    // window is found in bring-up, so it is per lane.
    val txHandoff = Module(new TxHandoff)
    txHandoff.suggestName(s"${laneName}_handoff")
    txHandoff.io.clk := io.clkRst.txDivClk
    // The forwarded clock runs through a datapath reset, so its lanes' hand-offs
    // reset with the registers that set it instead.
    txHandoff.io.rst := (if (lane >= Phy.clkPLane(numLanes))
                           io.clkRst.phyTestRst.asAsyncReset
                         else txDataRegRst)
    txHandoff.io.sampleNegedge := io.regs.txctl(lane).sample_negedge
    txHandoff.io.din := txShuffler.io.dout

    val txLane = Module(new TxLane(dccCalImpl));
    txLane.suggestName(laneName);
    // The tile's divider reset is active high, `txDividerRstb` active low.
    txLane.io.rst := rstPin(txDividerRstHi, io.raw.rst.pins.txTile(lane))
    txLane.io.clk := clkDist.io.txLaneClk(lane)
    txLane.io.din := txHandoff.io.dout
    if (lane == 0) {
      io.debug.txDataLsb := txShuffler.io.dout(0)
    }
    // The bumps are named, so this is the one place the TX side maps a lane
    // index onto a role.
    if (lane < numLanes) {
      io.top.txData(lane) := txLane.io.dout
    } else if (lane == Phy.validLane(numLanes)) {
      io.top.txValid := txLane.io.dout
    } else if (lane == Phy.trackLane(numLanes)) {
      io.top.txTrack := txLane.io.dout
    } else if (lane == Phy.clkPLane(numLanes)) {
      io.top.txClkP := txLane.io.dout.asClock
    } else {
      io.top.txClkN := txLane.io.dout.asClock
    }
    txLane.io.ctl := io.regs.txctl(lane).tile
    dccLane(
      txLane.io.dcc,
      io.regs.txctl(lane).dcc,
      txDccVinGated.io.vinGated
    )
    txLane.io.dccRaw := io.raw.txDcc(lane)
    io.regs.txDcc(lane) := txLane.io.dcc.status
  }

  // RX Lanes
  val rxLaneDout = Wire(
    Vec(Phy.numRxLanes(numLanes), Bits(Phy.SerdesRatio.W))
  )
  withClockAndReset(io.clkRst.phyTestClk, io.clkRst.phyTestRst.asAsyncReset) {
    // Set up clocking. The forwarded clock is a bump pair, but everything after
    // it is single-ended, so only the P lane is an RX tile, with a tap ahead
    // of its deserializer. The N bump has a termination and an ESD clamp and
    // nothing else; its termination takes that lane's `RES_ON`.
    val rxClkP = Module(new RxClkLane(dccCalImpl))
    val rxClkN = Module(new RxTermination)
    rxClkN.io.D2D_RX := io.top.rxClkN.asBool
    rxClkN.io.RES_ON := io.regs.rxctl(Phy.clkNLane(numLanes)).tile.RES_ON
    // The RX clock is the RX forwarded clock or this die's TxClkQ after the
    // global delay line, so the RX samples on the phase the TX sends; the
    // network's clock mux picks one, and its RX clock gate follows the mux. It
    // clocks every RX lane, the P clock lane's deserializer included: on
    // TxClkQ, that samples the forwarded clock as data.
    clkDist.io.rxClk := rxClkP.io.clkout
    clkDist.io.rxClkFromTxQ := io.clkRst.rxClkFromTxQ
    clkDist.io.rxClkGateEn := io.clkRst.rxClkEn
    // The reset the TX clock gate takes in the clocking tile.
    clkDist.io.rxClkGateRst := Mux(
      io.raw.rst.sel,
      io.raw.rst.pins.rxClkGate,
      !io.clkRst.clkTileRstb.asBool
    )

    // Every lane is the same: a deserializer, the hand-off registers, then a
    // bit shuffle.
    for (lane <- 0 until Phy.numRxLanes(numLanes)) {
      val laneName = Phy.laneName("rx", lane, numLanes)

      // A data lane is named by its role alone (`rxdata0`), with no prefix
      // from this `val`, as the physical flow knows it. The PSIJ tracker's
      // lane is the tile with the tracker built in.
      val rxLane: RxDataLaneIO =
        if (lane == Phy.clkPLane(numLanes)) rxClkP.io
        else if (psijTrackerLane.contains(lane))
          noPrefix {
            val trackerLane = Module(new RxPsijLane(dccCalImpl))
            trackerLane.suggestName(laneName)
            trackerLane.io.psijRefClk := clkDist.io.psijTrackerRefClk
            trackerLane.io.psijCfg := io.clkRst.psij.tracker
            trackerLane.io.psijCodeRaw := io.raw.psijCode
            io.clkRst.psij.trackerStatus := trackerLane.io.psijStatus
            trackerLane.io
          }
        else
          noPrefix {
            val dataLane = Module(new RxDataLane(dccCalImpl))
            dataLane.suggestName(laneName)
            dataLane.io
          }
      rxLane.ctl := io.regs.rxctl(lane).tile
      dccLane(
        rxLane.dcc,
        io.regs.rxctl(lane).dcc,
        rxDccVinGated.io.vinGated
      )
      rxLane.dccRaw := io.raw.rxDcc(lane)
      io.regs.rxDcc(lane) := rxLane.dcc.status
      // As on TX, the bump fan-out is the one place a lane index becomes a
      // role.
      if (lane < numLanes) {
        rxLane.din := io.top.rxData(lane)
      } else if (lane == Phy.validLane(numLanes)) {
        rxLane.din := io.top.rxValid
      } else if (lane == Phy.trackLane(numLanes)) {
        rxLane.din := io.top.rxTrack
      } else {
        rxLane.din := io.top.rxClkP.asBool
      }

      // The tile updates its word on the falling edge of `rxDivClk` and
      // `direct` takes it on the rising edge. Lanes with `sample_negedge` set
      // take it on the falling edge instead, one word period later.
      val rxHandoff = Module(new RxHandoff)
      rxHandoff.suggestName(s"${laneName}_handoff")
      rxHandoff.io.clk := io.clkRst.rxDivClk
      rxHandoff.io.rst := rxDataRegRst
      rxHandoff.io.sampleNegedge := io.regs.rxctl(lane).sample_negedge
      rxHandoff.io.din := rxLane.dout.asUInt

      // Bit remap mirroring the TX side.
      val rxShuffler = Module(new Shuffler(Phy.SerdesRatio))
      rxShuffler.suggestName(s"${laneName}_shuffler")
      rxShuffler.io.din := rxHandoff.io.dout
      rxShuffler.io.permutation := io.regs.rxctl(lane).shuffler
      if (lane == 0) {
        io.debug.rxDataLsb := rxLane.dout(0)
      }

      rxLaneDout(lane) := rxShuffler.io.dout
      rxLane.clk := clkDist.io.rxLaneClk(lane)
      // The tile's divider reset is active high, `rxDividerRstb` active low.
      rxLane.rst := rstPin(rxDividerRstHi, io.raw.rst.pins.rxTile(lane))
    }
  }

  // The words the RX queues take each `rxDivClk` cycle, delayed in UI as they
  // came off the shufflers.
  val rxLaneDelayed = withClockAndReset(io.clkRst.rxDivClk, rxDataRegRst) {
    VecInit(
      (0 until Phy.numRxDataLanes(numLanes)).map(lane =>
        Phy.delayUi(rxLaneDout(lane), io.regs.rxUiDelay(lane))
      )
    )
  }

  for (lane <- 0 until numLanes) {
    io.rx.data(lane) := rxLaneDelayed(lane)
  }
  io.rx.valid := rxLaneDelayed(Phy.validLane(numLanes))
  io.rx.track := rxLaneDelayed(Phy.trackLane(numLanes))
  // The P clock lane's word carries no data to frame, so it takes no UI delay.
  io.rx.clkp := rxLaneDout(Phy.clkPLane(numLanes))

}

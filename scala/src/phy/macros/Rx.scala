package edu.berkeley.cs.uciedigital.phy.macros

import chisel3._
import chisel3.util._

import edu.berkeley.cs.uciedigital.phy.Phy
import edu.berkeley.cs.uciedigital.phy.macros.clocking.{
  PsijTracker,
  PsijTrackerCfgIO,
  PsijTrackerStatusIO
}

/** Front-end control of an RX tile, passed to its pins unchanged. */
class RxLaneCtlIO extends Bundle {

  /** Delay taps on the lane's clock, after the clock tree arm and before the
    * samplers, thermometer coded as on the TX tile: about 0.6 ps a tap. A one
    * enables its tap; more taps sample later in the UI. This is the lane's
    * local trim; it moves only this lane's sampling point.
    */
  val Dctrl = UInt(RxDataLane.DelayTaps.W)

  /** Termination legs to VSS, binary weighted: bit k switches in 2^k legs,
    * except bit 5, which switches in 33. All zeros is unterminated.
    */
  val RES_ON = UInt(RxDataLane.TerminationBits.W)

  /** The front end's offset-loop DAC code, which sets its threshold. A higher
    * code is a lower threshold.
    */
  val VREF = UInt(RxDataLane.VrefBits.W)
}

class RxDataLaneIO extends Bundle {

  /** Serial input from the bump (`D2D_RX`). */
  val din = Input(Bool())

  /** The word, the bit received first in bit 0. */
  val dout = Output(UInt(Phy.SerdesRatio.W))

  /** The tile's clock divided by 16 (`CLK16`). `dout` changes shortly after its
    * falling edge.
    */
  val divclk = Output(Bool())

  /** The lane's sampling clock (`CLK_IN_RX`). */
  val clk = Input(Clock())

  /** Asynchronous reset for the tile's dividers (`RESET`). High holds them at
    * zero.
    */
  val rst = Input(AsyncReset())
  val ctl = Input(new RxLaneCtlIO)

  /** The controller of the tile's duty-cycle corrector. */
  val dcc = new DccLaneIO

  /** The corrector's pins as written, in place of `dccCal`'s while selected.
    */
  val dccRaw = Input(new RawOverride(new DccRawPinsIO))
}

/** One UCIe RX data tile: termination, a front end with its own offset loop,
  * odd and even samplers on the two clock edges, and a 1:32 deserializer, on a
  * clock through a local delay line and a duty-cycle corrector. The corrector's
  * controller, `dccCal`, sits beside the tile.
  *
  * The tile hands over `O_ST5<k>`, the k-th rising-edge sample, and `E_ST5<k>`,
  * the k-th falling-edge one. Interleaving them gives the word in arrival
  * order, bit 0 first. Which 32 bits form a word depends on when the dividers
  * left reset and on the channel; the PHY's UI delays realign them. An odd
  * rotation swaps which edge carries the TX's even bits.
  */
class RxDataLane(dccCalImpl: DccCalImpl = DccCalImpl.Model)(implicit
    includeDefaultModels: Boolean = false
) extends RawModule {
  val io = IO(new RxDataLaneIO)

  val verilogBlackBox = Module(new VerilogRxDataLane)
  RxDataLane.connect(io, verilogBlackBox.io, dccCalImpl)
}

object RxDataLane {

  /** Taps on the RX lane's clock delay line, thermometer coded. Same count as
    * the TX tile's, so the two trims are programmed the same way.
    */
  val DelayTaps = 32

  /** Termination enable pins (`RES_ON`), to VSS: binary weighted groups of
    * legs, 33 on the top bit, so every bit on is 64 legs.
    */
  val TerminationBits = 6

  /** Offset-loop DAC code pins (`VREF`). The DAC spans the core supply and is
    * driven through inverters, so a higher code is a lower threshold, the top
    * code at VSS. Codes below mid-scale slice high in the unterminated swing or
    * above it.
    */
  val VrefBits = 8

  /** `VREF` for a terminated lane: the middle of the terminated eye, about
    * 0xC0. With termination on, the bump swings from VSS to less than half the
    * core supply, since the TX driver runs from its own, lower supply and the
    * termination divides that down.
    */
  val VrefTerminated = 0xc0

  /** `VREF` for an unterminated lane: the middle of the unterminated swing,
    * about 0xA8. The bump then swings from VSS up to the TX driver's supply,
    * below the core supply the DAC spans, so mid-scale would slice near the top
    * of it. A lane that gets terminated without its `VREF` moving still slices
    * inside the terminated swing, off centre, high in it.
    */
  val VrefUnterminated = 0xa8

  /** `VREF` out of reset. Every lane, the clock lanes too, comes out of reset
    * unterminated, so the unterminated code.
    */
  val VrefReset = VrefUnterminated

  /** Wires an RX tile's pins, data or clock lane, to the lane's bundle, and
    * puts the corrector's controller beside the tile. `Dctrl` goes to the tile
    * only if it has the pins.
    */
  def connect(io: RxDataLaneIO, bb: RxTileBasePins, dccCalImpl: DccCalImpl)(
      implicit includeDefaultModels: Boolean
  ): Unit = {
    bb.D2D_RX := io.din
    bb.CLK_IN_RX := io.clk
    bb.RESET := io.rst
    io.dout := VecInit(
      (0 until Phy.SerdesRatio).map(j =>
        if (j % 2 == 0) bb.O_ST5(j / 2) else bb.E_ST5(j / 2)
      )
    ).asUInt
    io.divclk := bb.CLK16

    bb match {
      case t: RxTilePins => t.Dctrl := io.ctl.Dctrl
      case _             =>
    }
    bb.RES_ON := io.ctl.RES_ON
    bb.VREF := io.ctl.VREF

    DccCal.attach(io.dcc, bb, dccCalImpl, io.dccRaw)
  }
}

/** The pins of the RX data tile, `RX_EDIT_DCC`, under its names, all but its
  * delay line's `Dctrl`. Left off are the supplies (VDD, VSS), which the
  * physical flow connects, and the internal nodes the tile brings out for
  * probing.
  */
class RxTileBasePins extends Bundle {
  val D2D_RX = Input(Bool())
  val CLK_IN_RX = Input(Clock())
  val RESET = Input(AsyncReset())
  val CLK16 = Output(Bool())
  val O_ST5 = Output(Bits((Phy.SerdesRatio / 2).W))
  val E_ST5 = Output(Bits((Phy.SerdesRatio / 2).W))
  val RES_ON = Input(Bits(RxDataLane.TerminationBits.W))
  val VREF = Input(Bits(RxDataLane.VrefBits.W))
  val en_n = Input(Bits(Dcc.PullDownSwitches.W))
  val en_p_b = Input(Bits(Dcc.PullUpSwitches.W))
  val cap_sel = Input(Bits(2.W))
  val cap_sel_b = Input(Bits(2.W))
  val sense_en = Input(Bool())
  val sense_en_b = Input(Bool())
  val rdac_code = Input(Bits(Dcc.RdacWidth.W))
  val cmp_swap = Input(Bool())
  val cmp_swap_b = Input(Bool())
  val cmp_clk = Input(Bool())
  val cmp_q = Output(Bool())
}

/** The pins of the RX data tile, `RX_EDIT_DCC`. */
class RxTilePins extends RxTileBasePins {
  val Dctrl = Input(Bits(RxDataLane.DelayTaps.W))
}

/** The RX data tile, `RX_EDIT_DCC`. */
class VerilogRxDataLane(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new RxTilePins)

  override val desiredName = "RX_EDIT_DCC"

  if (includeDefaultModels) {
    addResource("/vsrc/RX_EDIT_DCC.v")
    addResource("/vsrc/dcc.v")
  }
}

class RxClkLaneIO extends RxDataLaneIO {

  /** The forwarded clock, tapped after the front end and before the
    * deserializer. Not gated: the RX clock gate is in the lane clock network.
    */
  val clkout = Output(Clock())
}

/** The P forwarded-clock RX tile: an RX data tile with a tap on its front end's
  * output, ahead of the deserializer, which leaves the lane as `clkout`.
  *
  * The deserializer is clocked like any data lane's, from the RX lane clock
  * network, whose root picks this tap or the TX quadrature clock. So with the
  * TX clock picked, the lane samples the forwarded clock as data, and software
  * can check from its words that a forwarded clock arrives at all.
  */
class RxClkLane(dccCalImpl: DccCalImpl = DccCalImpl.Model)(implicit
    includeDefaultModels: Boolean = false
) extends RawModule {
  val io = IO(new RxClkLaneIO)

  val verilogBlackBox = Module(new VerilogRxClkLane)
  RxDataLane.connect(io, verilogBlackBox.io, dccCalImpl)
  io.clkout := verilogBlackBox.io.CLK_OUT
}

/** The forwarded-clock RX tile's pins: the data tile's, under the same names,
  * and the tap.
  */
class RxClkTilePins extends RxTilePins {
  val CLK_OUT = Output(Clock())
}

/** The forwarded-clock RX tile, `RX_CKP`.
  *
  * Its model instantiates the data tile's, `RX_EDIT_DCC`, which only
  * [[VerilogRxDataLane]] adds: firtool rejects a second copy of that file. So a
  * design with a clock lane and no data lane has to bring a data lane along for
  * the model.
  */
class VerilogRxClkLane(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new RxClkTilePins)

  override val desiredName = "RX_CKP"

  if (includeDefaultModels) {
    addResource("/vsrc/RX_CKP.v")
  }
}

class RxPsijLaneIO extends RxDataLaneIO {

  /** The tracker's reference: the RX clock from the tree's root, divided by 16
    * (`clk_clean_divided`).
    */
  val psijRefClk = Input(Clock())
  val psijCfg = Input(new PsijTrackerCfgIO)
  val psijStatus = Output(new PsijTrackerStatusIO)

  /** The tracker's manual code as written, in place of the `Dctrl` count while
    * selected.
    */
  val psijCodeRaw = Input(new RawOverride(UInt(PsijTracker.codeWidth.W)))
}

/** An RX data tile with the PSIJ tracker built in. The tracker drives the
  * tile's local delay line, and its replica runs on the tile's own clock. The
  * tile has no `Dctrl` pins, so `ctl.Dctrl` reaches it as the tracker's manual
  * code: with `psijCfg.autoEn` low, the delay line takes as many taps as
  * `ctl.Dctrl` sets, up to `PsijTracker.maxCode`, from the tracker's next
  * update. The tracker's code order differs from the register's, so the same
  * count gives about the same delay.
  */
class RxPsijLane(dccCalImpl: DccCalImpl = DccCalImpl.Model)(implicit
    includeDefaultModels: Boolean = false
) extends RawModule {
  val io = IO(new RxPsijLaneIO)

  val verilogBlackBox = Module(new VerilogRxPsijLane)
  RxDataLane.connect(io, verilogBlackBox.io, dccCalImpl)

  val bb = verilogBlackBox.io
  bb.clk_clean_divided := io.psijRefClk
  bb.global_delayline_Dctrl := io.psijCfg.delay
  bb.psij_digital_arst := io.psijCfg.rst
  bb.psij_digital_auto_enable := io.psijCfg.autoEn
  bb.psij_digital_gain := io.psijCfg.gain
  bb.psij_digital_early_invert := io.psijCfg.earlyInvert
  val taps = PopCount(io.ctl.Dctrl)
  bb.psij_digital_code_manual := Mux(
    io.psijCodeRaw.sel,
    io.psijCodeRaw.pins,
    Mux(taps > PsijTracker.maxCode.U, PsijTracker.maxCode.U, taps)
  )
  io.psijStatus.code := bb.psij_digital_code_monitor
  io.psijStatus.early := bb.bbpd_early_out
}

/** The pins of the RX data tile with the PSIJ tracker: the data tile's but
  * `Dctrl`, under the same names, and the tracker's, as in `PsijTrackerIO`.
  */
class RxPsijTilePins extends RxTileBasePins {
  val clk_clean_divided = Input(Clock())
  val global_delayline_Dctrl = Input(UInt(PsijTracker.delayTaps.W))
  val psij_digital_arst = Input(Bool())
  val psij_digital_auto_enable = Input(Bool())
  val psij_digital_code_manual = Input(UInt(PsijTracker.codeWidth.W))
  val psij_digital_gain = Input(UInt(PsijTracker.gainWidth.W))
  val psij_digital_early_invert = Input(Bool())
  val psij_digital_code_monitor = Output(UInt(PsijTracker.codeWidth.W))
  val bbpd_early_out = Output(Bool())
}

/** The RX data tile with the PSIJ tracker, `RX_with_psij_tracker_top`.
  *
  * Its model instantiates the data tile's and the tracker's. Only
  * [[VerilogRxDataLane]] adds the data tile's, as for [[VerilogRxClkLane]].
  * This adds the tracker's, so it must not share a design with the bare
  * tracker, `PsijTracker`.
  */
class VerilogRxPsijLane(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new RxPsijTilePins)

  override val desiredName = "RX_with_psij_tracker_top"

  if (includeDefaultModels) {
    addResource("/vsrc/RX_with_psij_tracker_top.v")
    addResource("/vsrc/psij_tracker_top_split.v")
  }
}

/** The N forwarded-clock bump's termination and ESD clamp, `RX_CKN`, and
  * nothing else: only the P lane carries the forwarded clock on, so the N bump
  * is just loaded like a lane. `RES_ON` enables its termination legs to VSS, as
  * on an RX tile. The physical flow connects the supplies.
  */
class RxTermination(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new Bundle {

    /** The bump. */
    val D2D_RX = Input(Bool())

    /** Termination legs to VSS, binary weighted as on the RX tile (33 legs on
      * bit 5). All zeros is unterminated.
      */
    val RES_ON = Input(Bits(RxDataLane.TerminationBits.W))
  })

  override val desiredName = "RX_CKN"

  if (includeDefaultModels) {
    addResource("/vsrc/RX_CKN.v")
  }
}

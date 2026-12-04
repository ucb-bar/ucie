package edu.berkeley.cs.uciedigital.phy.macros

import chisel3._
import chisel3.util._

import edu.berkeley.cs.uciedigital.phy.Phy

/** Front-end control of an RX tile, passed to its pins unchanged. */
class RxLaneCtlIO extends Bundle {

  /** Delay taps on the lane's clock, after the clock tree arm and before the
    * samplers, thermometer coded as on the TX tile: about 0.6 ps a tap. A one
    * enables its tap; more taps sample later in the UI. This is the lane's
    * local trim; it moves only this lane's sampling point.
    */
  val Dctrl = UInt(RxDataLane.DelayTaps.W)

  /** Termination legs to VSS, one bit each. All zeros is unterminated. */
  val RES_ON = UInt(RxDataLane.TerminationBits.W)

  /** The front end's offset-loop DAC code. */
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

  /** The tile's duty-cycle corrector. */
  val dcc = Input(new DccPinsIO)

  /** The corrector's comparator decision, asynchronous. */
  val cmpQ = Output(Bool())
}

/** One UCIe RX data tile: termination, a front end with its own offset loop,
  * odd and even samplers on the two clock edges, and a 1:32 deserializer, on a
  * clock through a local delay line and a duty-cycle corrector.
  *
  * The tile hands over `O_ST5<k>`, the k-th rising-edge sample, and `E_ST5<k>`,
  * the k-th falling-edge one. Interleaving them gives the word in arrival
  * order, bit 0 first. Which 32 bits form a word depends on when the dividers
  * left reset and on the channel; the PHY's UI delays realign them. An odd
  * rotation swaps which edge carries the TX's even bits.
  */
class RxDataLane(implicit includeDefaultModels: Boolean = false)
    extends RawModule {
  val io = IO(new RxDataLaneIO)

  val verilogBlackBox = Module(new VerilogRxDataLane)
  RxDataLane.connect(io, verilogBlackBox.io)
}

object RxDataLane {

  /** Taps on the RX lane's clock delay line, thermometer coded. Same count as
    * the TX tile's, so the two trims are programmed the same way.
    */
  val DelayTaps = 32

  /** Termination enable pins (`RES_ON`), one leg each, to VSS. */
  val TerminationBits = 6

  /** Offset-loop DAC code pins (`VREF`). */
  val VrefBits = 8

  /** `VREF` out of reset: mid-scale. */
  val VrefMid = 1 << (VrefBits - 1)

  /** Wires an RX tile's pins, data or clock lane, to the lane's bundle. */
  def connect(io: RxDataLaneIO, bb: RxTilePins): Unit = {
    bb.D2D_RX := io.din
    bb.CLK_IN_RX := io.clk
    bb.RESET := io.rst
    io.dout := VecInit(
      (0 until Phy.SerdesRatio).map(j =>
        if (j % 2 == 0) bb.O_ST5(j / 2) else bb.E_ST5(j / 2)
      )
    ).asUInt
    io.divclk := bb.CLK16

    bb.Dctrl := io.ctl.Dctrl
    bb.RES_ON := io.ctl.RES_ON
    bb.VREF := io.ctl.VREF

    val (enN, enPB, capSel) = Dcc.decode(io.dcc.code, io.dcc.band)
    bb.en_n := enN
    bb.en_p_b := enPB
    bb.cap_sel := capSel
    bb.cap_sel_b := ~capSel
    bb.sense_en := io.dcc.senseEn
    bb.sense_en_b := !io.dcc.senseEn
    bb.rdac_code := io.dcc.rdac
    bb.cmp_swap := io.dcc.swap
    bb.cmp_swap_b := !io.dcc.swap
    bb.cmp_clk := io.dcc.cmpClk
    io.cmpQ := bb.cmp_q
  }
}

/** The pins of the delivered RX data tile, `RX_EDIT_DCC`, under its names. Left
  * off are the supplies (VDD, VSS), which the physical flow connects, and the
  * internal nodes the tile brings out for probing.
  */
class RxTilePins extends Bundle {
  val D2D_RX = Input(Bool())
  val CLK_IN_RX = Input(Clock())
  val RESET = Input(AsyncReset())
  val CLK16 = Output(Bool())
  val O_ST5 = Output(Bits((Phy.SerdesRatio / 2).W))
  val E_ST5 = Output(Bits((Phy.SerdesRatio / 2).W))
  val Dctrl = Input(Bits(RxDataLane.DelayTaps.W))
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

/** The delivered RX data tile, `RX_EDIT_DCC`. */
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
    * deserializer, through the lane's gate.
    */
  val clkout = Output(Clock())

  /** The gate's enable, asynchronous: low holds `clkout` low. */
  val clkGateEn = Input(Bool())
}

/** The P forwarded-clock RX tile: an RX data tile with a tap on its front end's
  * output, ahead of the deserializer, which leaves the lane as `clkout`.
  *
  * The deserializer is clocked like any data lane's, from the RX lane clock
  * network, whose root picks this tap or the TX quadrature clock. So with the
  * TX clock picked, the lane samples the forwarded clock as data, and software
  * can check from its words that a forwarded clock arrives at all.
  *
  * A stand-in until its cell is delivered: the data tile's pins, plus the tap
  * and its gate.
  */
class RxClkLane(implicit includeDefaultModels: Boolean = false)
    extends RawModule {
  val io = IO(new RxClkLaneIO)

  val verilogBlackBox = Module(new VerilogRxClkLane)
  RxDataLane.connect(io, verilogBlackBox.io)
  io.clkout := verilogBlackBox.io.clkout
  verilogBlackBox.io.clk_gate_en := io.clkGateEn
}

/** The forwarded-clock RX tile's pins: the data tile's, under the same names,
  * and the tap with its gate's enable.
  */
class RxClkTilePins extends RxTilePins {
  val clkout = Output(Clock())
  val clk_gate_en = Input(Bool())
}

/** The forwarded-clock RX tile's stand-in, `rx_clock_lane`.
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

  override val desiredName = "rx_clock_lane"

  if (includeDefaultModels) {
    addResource("/vsrc/rx_clock_lane.v")
  }
}

/** The N forwarded-clock bump's termination and ESD clamp, `rx_termination`,
  * and nothing else: only the P lane carries the forwarded clock on, so the N
  * bump is just loaded like a lane. `RES_ON` enables its termination legs to
  * VSS, as on an RX tile. A stand-in until its cell is delivered; the physical
  * flow connects the supplies.
  */
class RxTermination(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new Bundle {

    /** The bump. */
    val D2D_RX = Input(Bool())

    /** Termination legs to VSS, one bit each. All zeros is unterminated. */
    val RES_ON = Input(Bits(RxDataLane.TerminationBits.W))
  })

  override val desiredName = "rx_termination"

  if (includeDefaultModels) {
    addResource("/vsrc/rx_termination.v")
  }
}

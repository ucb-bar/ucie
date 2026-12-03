package edu.berkeley.cs.uciedigital.phy.macros

import chisel3._
import chisel3.util._

import edu.berkeley.cs.uciedigital.phy.Phy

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
}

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
  val bb = verilogBlackBox.io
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

/** The delivered RX data tile, `RX_EDIT_DCC`, with port names matching its
  * pins. Left off are the supplies (VDD, VSS), which the physical flow
  * connects, and the internal nodes the tile brings out for probing.
  */
class VerilogRxDataLane(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new Bundle {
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
  })

  override val desiredName = "RX_EDIT_DCC"

  if (includeDefaultModels) {
    addResource("/vsrc/RX_EDIT_DCC.v")
    addResource("/vsrc/dcc.v")
  }
}

/** One forwarded-clock RX tile, a stand-in until its cell is delivered: it
  * takes the RX data tile's termination and front-end controls, and gates the
  * recovered clock with `clk_gate_en`. It has no delay line or corrector.
  */
class RxClkLane(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new Bundle {
    val clkin = Input(Clock())
    val clkout = Output(Clock())
    val clk_gate_en = Input(Bool())
    val RES_ON = Input(Bits(RxDataLane.TerminationBits.W))
    val VREF = Input(Bits(RxDataLane.VrefBits.W))
  })

  override val desiredName = "rx_clock_lane"

  if (includeDefaultModels) {
    addResource("/vsrc/rx_clock_lane.v")
  }

  /** Drives this lane's control pins. The bundle's `Dctrl` goes nowhere. */
  def connectCtl(ctl: RxLaneCtlIO): Unit = {
    io.RES_ON := ctl.RES_ON
    io.VREF := ctl.VREF
  }
}

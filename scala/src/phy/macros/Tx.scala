package edu.berkeley.cs.uciedigital.phy.macros

import chisel3._
import chisel3.util._
import chisel3.experimental.BundleLiterals._

object TxLane {

  /** Bits of parallel data (`DataIN`) the tile consumes per divided clock
    * cycle. The serializer is 32:1 and sends on both edges of `CK`, so the tile
    * emits two bits per `CK` period.
    */
  val SerdesRatio = 32

  /** Segments in the output driver (`ENP`/`ENN`). */
  val DriverSegments = 9

  /** Segments in the capacitive-peaking equalizer branch (`ENP_EQ`/`ENN_EQ`).
    */
  val EqSegments = 4

  /** Taps in the delay line on the high speed clock (`Dctrl`). */
  val DelayTaps = 32

  /** Thermometer code with the low `count` of `segments` segments enabled, for
    * the active high control bits: all but `ENP_EQ`, which takes
    * [[thermometerLow]].
    */
  def thermometer(count: Int, segments: Int): BigInt = {
    require(
      count >= 0 && count <= segments,
      s"count $count out of range for $segments segments"
    )
    (BigInt(1) << count) - 1
  }

  /** Active low thermometer code: the low `count` of `segments` segments
    * enabled by a zero, every other bit one. The code for `ENP_EQ`.
    */
  def thermometerLow(count: Int, segments: Int): BigInt =
    thermometer(count, segments) ^ thermometer(segments, segments)
}

/** Control pins of a [[TxLane]], passed to the tile unchanged.
  *
  * Thermometer coded: each control bit drives one pin and enables one segment
  * or tap. All are active high except `ENP_EQ`, which gates the equalizer's
  * PMOS headers and is active low.
  *
  * There is no driver enable: the driver is high impedance with `ENP`, `ENN`
  * and `ENN_EQ` all zeros and `ENP_EQ` all ones.
  */
class TxLaneCtlIO extends Bundle {

  /** Pull-up driver impedance. A one turns its segment on. */
  val ENP = UInt(TxLane.DriverSegments.W)

  /** Pull-down driver impedance. A one turns its segment on. */
  val ENN = UInt(TxLane.DriverSegments.W)

  /** Pull-up impedance of the equalizer branch. Active low: a zero turns its
    * segment on.
    */
  val ENP_EQ = UInt(TxLane.EqSegments.W)

  /** Pull-down impedance of the equalizer branch. A one turns its segment on.
    */
  val ENN_EQ = UInt(TxLane.EqSegments.W)

  /** Delay taps on the high speed clock. A one enables its tap. */
  val Dctrl = UInt(TxLane.DelayTaps.W)
}

object TxLaneCtlIO {

  /** Every driver segment off (high impedance), no added clock delay. A lane
    * resets to this.
    */
  def off: TxLaneCtlIO = codes(driver = 0, eq = 0, delay = 0)

  /** Every main driver segment on, equalizer branch off, no added clock delay.
    */
  def full: TxLaneCtlIO =
    codes(driver = TxLane.DriverSegments, eq = 0, delay = 0)

  /** Control with `driver` segments of each main stack, `eq` of each equalizer
    * stack, and `delay` clock taps enabled.
    */
  def codes(driver: Int, eq: Int, delay: Int): TxLaneCtlIO =
    raw(
      enp = TxLane.thermometer(driver, TxLane.DriverSegments),
      enn = TxLane.thermometer(driver, TxLane.DriverSegments),
      enpEq = TxLane.thermometerLow(eq, TxLane.EqSegments),
      ennEq = TxLane.thermometer(eq, TxLane.EqSegments),
      dctrl = TxLane.thermometer(delay, TxLane.DelayTaps)
    )

  /** Control given bit for bit as the pins take it, for patterns [[codes]]
    * cannot build.
    */
  def raw(
      enp: BigInt,
      enn: BigInt,
      enpEq: BigInt,
      ennEq: BigInt,
      dctrl: BigInt
  ): TxLaneCtlIO =
    (new TxLaneCtlIO).Lit(
      _.ENP -> enp.U(TxLane.DriverSegments.W),
      _.ENN -> enn.U(TxLane.DriverSegments.W),
      _.ENP_EQ -> enpEq.U(TxLane.EqSegments.W),
      _.ENN_EQ -> ennEq.U(TxLane.EqSegments.W),
      _.Dctrl -> dctrl.U(TxLane.DelayTaps.W)
    )
}

class TxLaneIO extends Bundle {

  /** Asynchronous reset for the tile's clock dividers (`RESET`). High holds the
    * divided clocks at zero; low lets them run.
    */
  val rst = Input(AsyncReset())

  /** High speed clock (`CLK_IN_TX`). The tile makes its own complement
    * internally.
    */
  val clk = Input(Clock())

  /** The word, sent bit 0 first. */
  val din = Input(Bits(TxLane.SerdesRatio.W))

  /** Tile output to the die-to-die channel (`D2D_TX`). */
  val dout = Output(Bool())
  val ctl = Input(new TxLaneCtlIO)

  /** The tile's duty-cycle corrector. */
  val dcc = Input(new DccPinsIO)

  /** The corrector's pins as written, in place of `dcc` while selected. */
  val dccRaw = Input(new RawOverride(new DccRawPinsIO))

  /** The corrector's comparator decision, asynchronous. */
  val cmpQ = Output(Bool())
}

/** One UCIe TX tile: a 32:1 serializer on both clock edges, a delay line and
  * duty-cycle corrector on the high speed clock, and the N-over-N output driver
  * with its capacitive peaking equalizer branch.
  *
  * The tile takes a word on each rising edge of its own clock divided by 16 and
  * sends `O_ST5<0>`, `E_ST5<0>`, `O_ST5<1>`, ..., `E_ST5<15>`. Splitting `din`
  * into its even and odd bits sends it bit 0 first, in plain order.
  *
  * Control reaches the tile's pins unchanged, so what the register file holds
  * is what the driver sees. The corrector's code and band are decoded here,
  * unless its raw override is selected, which drives every corrector pin as
  * written.
  */
class TxLane(implicit includeDefaultModels: Boolean = false) extends RawModule {
  val io = IO(new TxLaneIO)

  val verilogBlackBox = Module(new VerilogTxLane)
  val bb = verilogBlackBox.io
  bb.RESET := io.rst
  bb.CLK_IN_TX := io.clk
  bb.O_ST5 := VecInit(
    (0 until TxLane.SerdesRatio / 2).map(k => io.din(2 * k))
  ).asUInt
  bb.E_ST5 := VecInit(
    (0 until TxLane.SerdesRatio / 2).map(k => io.din(2 * k + 1))
  ).asUInt
  io.dout := bb.D2D_TX

  bb.ENP := io.ctl.ENP
  bb.ENN := io.ctl.ENN
  bb.ENP_EQ := io.ctl.ENP_EQ
  bb.ENN_EQ := io.ctl.ENN_EQ
  bb.Dctrl := io.ctl.Dctrl

  val dcc = Mux(io.dccRaw.sel, io.dccRaw.pins, DccRawPinsIO(io.dcc))
  bb.en_n := dcc.en_n
  bb.en_p_b := dcc.en_p_b
  bb.cap_sel := dcc.cap_sel
  bb.cap_sel_b := ~dcc.cap_sel
  bb.sense_en := dcc.sense_en
  bb.sense_en_b := !dcc.sense_en
  bb.rdac_code := dcc.rdac_code
  bb.cmp_swap := dcc.cmp_swap
  bb.cmp_swap_b := !dcc.cmp_swap
  bb.cmp_clk := dcc.cmp_clk
  io.cmpQ := bb.cmp_q
}

/** The TX tile, `TX_EDIT4_DCC`, with port names matching its pins. Left off are
  * the supplies (VDDQ, VDD, VSS), which the physical flow connects, and the
  * internal nodes the tile brings out for probing. `CLK16`, its divided clock,
  * isn't used: the PHY hands words over on the global divided clock, whose
  * divider leaves reset with the tile's.
  */
class VerilogTxLane(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new Bundle {
    val CLK_IN_TX = Input(Clock())
    val RESET = Input(AsyncReset())
    val O_ST5 = Input(Bits((TxLane.SerdesRatio / 2).W))
    val E_ST5 = Input(Bits((TxLane.SerdesRatio / 2).W))
    val CLK16 = Output(Bool())
    val D2D_TX = Output(Bool())
    val Dctrl = Input(Bits(TxLane.DelayTaps.W))
    val ENP = Input(Bits(TxLane.DriverSegments.W))
    val ENN = Input(Bits(TxLane.DriverSegments.W))
    val ENP_EQ = Input(Bits(TxLane.EqSegments.W))
    val ENN_EQ = Input(Bits(TxLane.EqSegments.W))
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

  override val desiredName = "TX_EDIT4_DCC"

  if (includeDefaultModels) {
    addResource("/vsrc/TX_EDIT4_DCC.v")
    addResource("/vsrc/dcc.v")
  }
}

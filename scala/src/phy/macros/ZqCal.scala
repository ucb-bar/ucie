package edu.berkeley.cs.uciedigital.phy.macros

import chisel3._
import chisel3.util._

/** ZQ calibration: a macro with replicas of the lanes' RX termination and TX
  * driver, and the controller that searches for the codes that match them to
  * one external resistor on the ZQ bump.
  *
  * Three steps, each against its own reference in the macro: the termination
  * replica against the external resistor (target 50 ohm), the pull-up replica
  * loaded by a copy of that termination (30 ohm), and the pull-down replica
  * against the external resistor (30 ohm). Software starts a calibration, waits
  * for `done`, reads the three codes and writes them into every lane's
  * settings. The controller never drives the lanes.
  *
  * In manual mode software drives every macro input itself and reads the
  * comparators, so the whole search can also run from software.
  */
object ZqCal {

  /** Termination code bits, as the lanes' `RES_ON`. */
  val TermBits: Int = RxDataLane.TerminationBits

  /** Pull-up and pull-down segments, one bit each, as the lanes' `ENP`/`ENN`.
    */
  val Segments: Int = TxLane.DriverSegments

  /** Clock cycles the controller waits between a change of the macro's inputs
    * and the comparator strobe (`SETTLE` of `zq_cal_ctrl`, at its default). The
    * macro needs 150 ns, so the controller's clock must be 500 MHz or slower.
    */
  val SettleCycles: Int = 75

  /** The fastest controller clock [[SettleCycles]] allows. */
  val MaxClockMHz: Int = 500

  /** Steps, in the order the controller runs them, and their bit in `sat`,
    * `stepEn` and `cmpOut`.
    */
  val TermStep: Int = 0
  val PullUpStep: Int = 1
  val PullDownStep: Int = 2
  val Steps: Int = 3
}

/** What software drives the controller with: the start level, and the macro's
  * inputs for manual mode.
  */
class ZqCalCfgIO extends Bundle {

  /** A rising edge starts a calibration; write 1, then 0 after `done`. */
  val start = Bool()

  /** Manual mode: the controller's search held idle, and the macro driven from
    * the fields below.
    */
  val manEn = Bool()

  /** Comparator strobe: the comparators decide as it rises. */
  val manClk = Bool()

  /** Exchanges every comparator's inputs, for the second pass of a step. */
  val manSwap = Bool()

  /** Termination replica on the pad, binary. */
  val manResOnPad = UInt(ZqCal.TermBits.W)

  /** Termination copy that loads the pull-up replica, binary. */
  val manResOnInt = UInt(ZqCal.TermBits.W)

  /** Pull-up replica, one bit per segment. */
  val manEnp = UInt(ZqCal.Segments.W)

  /** Pull-down replica on the pad, one bit per segment. */
  val manEnn = UInt(ZqCal.Segments.W)
}

/** What the controller reports. */
class ZqCalStatusIO extends Bundle {

  /** The last calibration finished. Held until the next start. */
  val done = Bool()

  /** Per step (`ZqCal.TermStep` in bit 0): the search ended at a code limit, so
    * the target is out of range, as with no resistor fitted.
    */
  val sat = UInt(ZqCal.Steps.W)

  /** The result codes, as the lanes take them: termination binary, pull-up and
    * pull-down one bit per segment. While a calibration runs, the code being
    * tried.
    */
  val resOnCode = UInt(ZqCal.TermBits.W)
  val enpCode = UInt(ZqCal.Segments.W)
  val ennCode = UInt(ZqCal.Segments.W)

  /** Which step is running, one bit each. */
  val stepEn = UInt(ZqCal.Steps.W)

  /** The comparators' outputs, through the controller's synchronizer, as the
    * macro gives them: not corrected for `manSwap`.
    */
  val cmpOut = UInt(ZqCal.Steps.W)
}

/** The ZQ calibration's settings and status, from the PHY's side. */
class PhyZqCalIO extends Bundle {
  val cfg = Input(new ZqCalCfgIO)
  val status = Output(new ZqCalStatusIO)
}

class ZqCalIO extends Bundle {

  /** The controller's clock: 500 MHz or slower (`ZqCal.MaxClockMHz`). */
  val clk = Input(Clock())

  /** The controller's reset, asynchronous, active low. */
  val rstN = Input(Bool())

  /** The ZQ bump, with the external resistor on it. */
  val zq = Input(Bool())

  val regs = new PhyZqCalIO
}

/** The ZQ calibration macro, `verilogBlackBox`, and its controller, `ctrl`,
  * connected pin to pin: the controller's macro ports carry the macro's pin
  * names. The physical flow finds both by these instance names.
  */
class ZqCal(implicit includeDefaultModels: Boolean = false) extends RawModule {
  val io = IO(new ZqCalIO)

  val verilogBlackBox = Module(new VerilogZqCal)
  val ctrl = Module(new ZqCalCtrl)
  val (m, c) = (verilogBlackBox.io, ctrl.io)

  m.CLK := c.CLK
  m.SWAP := c.SWAP
  m.RES_ON_PAD := c.RES_ON_PAD
  m.RES_ON_INT := c.RES_ON_INT
  m.ENP := c.ENP
  m.ENN := c.ENN
  c.RES_ON_OUT := m.RES_ON_OUT
  c.ENP_OUT := m.ENP_OUT
  c.ENN_OUT := m.ENN_OUT
  m.IO_signal := io.zq

  c.clk_sys := io.clk
  c.rst_n := io.rstN
  val cfg = io.regs.cfg
  c.start := cfg.start
  c.man_en := cfg.manEn
  c.man_clk := cfg.manClk
  c.man_swap := cfg.manSwap
  c.man_res_on_pad := cfg.manResOnPad
  c.man_res_on_int := cfg.manResOnInt
  c.man_enp := cfg.manEnp
  c.man_enn := cfg.manEnn

  val status = io.regs.status
  status.done := c.done
  status.sat := c.sat
  status.resOnCode := c.RES_ON_CODE
  status.enpCode := c.ENP_CODE
  status.ennCode := c.ENN_CODE
  status.stepEn := Cat(c.pd_cal_en, c.pu_cal_en, c.term_cal_en)
  status.cmpOut := c.cmp_out
}

/** The ZQ calibration macro, `ZQ_CAL`, with port names matching its pins. Left
  * off are the supplies, which the physical flow connects, and the probe pins.
  * `IO_signal` is the ZQ bump.
  */
class VerilogZqCal(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new Bundle {
    val CLK = Input(Bool())
    val SWAP = Input(Bool())
    val RES_ON_PAD = Input(UInt(ZqCal.TermBits.W))
    val RES_ON_INT = Input(UInt(ZqCal.TermBits.W))
    val ENP = Input(UInt(ZqCal.Segments.W))
    val ENN = Input(UInt(ZqCal.Segments.W))
    val RES_ON_OUT = Output(Bool())
    val ENP_OUT = Output(Bool())
    val ENN_OUT = Output(Bool())
    val IO_signal = Input(Bool())
  })

  override val desiredName = "ZQ_CAL"

  if (includeDefaultModels) {
    addResource("/vsrc/ZQ_CAL.v")
  }
}

/** The ZQ calibration controller, `zq_cal_ctrl`, with its port names. Its
  * source is the RTL the physical flow synthesizes, not a model, so it is
  * always added. Built with its default parameters: 9 segments, and a settle
  * time of 75 cycles, which needs a clock of 500 MHz or slower
  * (`ZqCal.MaxClockMHz`).
  */
class ZqCalCtrl extends BlackBox with HasBlackBoxResource {
  val io = IO(new Bundle {
    val clk_sys = Input(Clock())
    val rst_n = Input(Bool())
    val start = Input(Bool())
    val RES_ON_OUT = Input(Bool())
    val ENP_OUT = Input(Bool())
    val ENN_OUT = Input(Bool())
    val RES_ON_PAD = Output(UInt(ZqCal.TermBits.W))
    val RES_ON_INT = Output(UInt(ZqCal.TermBits.W))
    val ENP = Output(UInt(ZqCal.Segments.W))
    val ENN = Output(UInt(ZqCal.Segments.W))
    val CLK = Output(Bool())
    val SWAP = Output(Bool())
    val RES_ON_CODE = Output(UInt(ZqCal.TermBits.W))
    val ENP_CODE = Output(UInt(ZqCal.Segments.W))
    val ENN_CODE = Output(UInt(ZqCal.Segments.W))
    val term_cal_en = Output(Bool())
    val pu_cal_en = Output(Bool())
    val pd_cal_en = Output(Bool())
    val done = Output(Bool())
    val sat = Output(UInt(ZqCal.Steps.W))
    val man_en = Input(Bool())
    val man_clk = Input(Bool())
    val man_swap = Input(Bool())
    val man_res_on_pad = Input(UInt(ZqCal.TermBits.W))
    val man_res_on_int = Input(UInt(ZqCal.TermBits.W))
    val man_enp = Input(UInt(ZqCal.Segments.W))
    val man_enn = Input(UInt(ZqCal.Segments.W))
    val cmp_out = Output(UInt(ZqCal.Steps.W))
  })

  override val desiredName = "zq_cal_ctrl"

  addResource("/vsrc/zq_cal_ctrl.v")
}

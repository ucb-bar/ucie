package edu.berkeley.cs.uciedigital.phy.macros.clocking

import chisel3._
import chisel3.experimental.BundleLiterals._
import chisel3.util._

// The two power-supply-induced jitter (PSIJ) test macros: the tracker, which
// is built into one RX data lane's tile (`RxPsijLane`) and drives its local
// delay line, and the trainer PLL, an 8 GHz PLL with a supply-tone canceller
// in its loop. Blackboxes keep the cells' module and pin names. Supplies are
// omitted; the physical flow connects them.

object PsijTracker {

  /** Taps on the tracker's internal global delay line. */
  val delayTaps = 64

  /** Width of the tracker's code, 0 to 31. */
  val codeWidth = 5

  /** Highest code. The cell saturates there. */
  val maxCode = 31

  /** Width of `gain`, in 1/16 code per update. */
  val gainWidth = 6

  /** `gain` out of reset: one code per update. */
  val defaultGain = 16
}

/** The tracker's settings, as registers drive them. */
class PsijTrackerCfgIO extends Bundle {

  /** Holds the code at 16 (`psij_digital_arst`). The UCIe reset also holds it.
    */
  val rst = Bool()

  /** 1: closed loop. 0: the code follows the lane's own delay register. */
  val autoEn = Bool()

  /** Step per update, in 1/16 code. */
  val gain = UInt(PsijTracker.gainWidth.W)

  /** Flips the loop's sign. 0 is negative feedback for the hard macro. */
  val earlyInvert = Bool()

  /** The internal global delay line on the reference, thermometer coded. Sets
    * where the loop locks.
    */
  val delay = UInt(PsijTracker.delayTaps.W)
}

/** What the tracker reports. Both change on its own clock, so they are
  * asynchronous to every clock outside it.
  */
class PsijTrackerStatusIO extends Bundle {

  /** The code the lane's delay line is on (`psij_digital_code_monitor`). */
  val code = UInt(PsijTracker.codeWidth.W)

  /** The last phase decision, 1 when the replica was early (`bbpd_early_out`).
    */
  val early = Bool()
}

class PsijTrackerIO extends Bundle {
  // Full-rate clock at the lane, after the tree's repeaters: the replica
  // delay line's input.
  val clk_dirty = Input(Clock())
  // Full-rate clock from before the repeaters, divided by 16.
  val clk_clean_divided = Input(Clock())
  val global_delayline_Dctrl = Input(UInt(PsijTracker.delayTaps.W))
  // Active high, asynchronous.
  val psij_digital_arst = Input(Bool())
  val psij_digital_auto_enable = Input(Bool())
  val psij_digital_code_manual = Input(UInt(PsijTracker.codeWidth.W))
  val psij_digital_gain = Input(UInt(PsijTracker.gainWidth.W))
  val psij_digital_early_invert = Input(Bool())
  // To the lane's delay line and the replica.
  val local_delayline_Dctrl = Output(UInt(32.W))
  val psij_digital_code_monitor = Output(UInt(PsijTracker.codeWidth.W))
  val bbpd_early_out = Output(Bool())
}

/** The PSIJ tracker, `psij_tracker_top_split`.
  *
  * A replica of the lane's local delay line, on the lane's supply, runs on the
  * lane's clock. A bang-bang loop compares it with a clean reference and moves
  * the code of the lane's delay line against the supply's effect. The code
  * changes on the falling edge of the reference after the cell's own delay
  * line, so nothing moves while the reference is stopped.
  *
  * Code k sets the `local_delayline_Dctrl` bits of ranks 0 to k-1, in the
  * cell's scrambled order. With `psij_digital_auto_enable` low, the code is
  * `psij_digital_code_manual` from the next update on.
  *
  * The PHY has the tracker only inside its lane's tile, `RxPsijLane`. This bare
  * cell is for checking the tracker's model, and must not share a design with
  * that tile, whose model adds the same file.
  */
class PsijTracker(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new PsijTrackerIO)
  override val desiredName = "psij_tracker_top_split"

  if (includeDefaultModels) {
    addResource("/vsrc/psij_tracker_top_split.v")
  }
}

object PsijRefDiv {

  /** Width of the phase select. */
  val selWidth = 5

  /** Phases the select reaches, half a period of the divider's input apart. */
  val phases = 32

  /** The select's code for phase `n`, a delay of `n` half periods of the input:
    * its Gray code.
    */
  def sel(n: Int): Int = {
    require(n >= 0 && n < phases, s"phase $n is not in 0 to ${phases - 1}")
    n ^ (n >> 1)
  }
}

/** The tracker's reference divider's settings, as registers drive them. */
class PsijRefDivCfgIO extends Bundle {

  /** Holds the divider in reset; its output goes high once its input has been
    * low. The UCIe reset holds it too.
    */
  val rst = Bool()

  /** The output's phase, Gray coded: [[PsijRefDiv.sel]]. */
  val sel = UInt(PsijRefDiv.selWidth.W)
}

class PsijRefDivIO extends Bundle {
  val Vin = Input(Clock())
  // Active high, asynchronous.
  val rst = Input(AsyncReset())
  val sel = Input(UInt(PsijRefDiv.selWidth.W))
  val clk_divided = Output(Clock())
}

/** The PSIJ tracker's reference divider, `hexadecture_gen_rst`: `Vin` divided
  * by 16, with 32 output phases half a `Vin` period apart.
  *
  * Phase `n` (`sel` = [[PsijRefDiv.sel]]`(n)`) delays the output by `n` half
  * periods against phase 0 since the last reset. The divider gets there by
  * swallowing `Vin` pulses, one per period of its output, and a swallow only
  * moves it later: one step up (`n` to `n + 1`, 31 to 0 included) settles in
  * about three output periods; one step down from an even `n` takes 15 swallows
  * (about 18 output periods), from an odd `n` none (the output mux moves it
  * `Vin`'s low time earlier). A step never glitches the output. `sel` passes
  * two flops on the divider's own clock, so it may change at any time; one Gray
  * bit at a time settles quickest. `rst` clears the divider's flops whether
  * `Vin` runs or not, but not its output latches: the output goes high once
  * `Vin` has been low. The divider starts on the first rising edge of `Vin`
  * after `rst` falls. See the model's header.
  */
class PsijRefDiv(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new PsijRefDivIO)
  override val desiredName = "hexadecture_gen_rst"

  if (includeDefaultModels) {
    addResource("/vsrc/hexadecture_gen_rst.v")
  }
}

object PsijPll {

  /** Reset values of the canceller's settings: the cell's preferred ones. */
  val cancellerReset = (new PsijPllCancellerIO).Lit(
    _.lmsEn -> true.B,
    _.trnAuto -> true.B,
    _.w0Manual -> 0.U,
    _.trkEn -> true.B,
    _.freeze -> false.B,
    _.phisSel -> 2.U,
    _.muSh0 -> 4.U,
    _.muSh1 -> 6.U,
    _.gearEn -> true.B,
    _.trkSel -> 2.U,
    _.listenSel -> 2.U,
    _.thrK -> 4.U,
    _.monSel -> 0.U,
    _.monHold -> false.B
  )
}

/** The trainer PLL's canceller settings, with the cell's pin widths. Single
  * bits pass a synchronizer in the cell. Change the rest in reset, or with
  * `lmsEn` low where the cell allows it.
  */
class PsijPllCancellerIO extends Bundle {
  // Inject the correction and adapt.
  val lmsEn = Bool()
  // Learn the tone's frequency; 0 runs at `w0Manual`.
  val trnAuto = Bool()
  val w0Manual = UInt(32.W)
  // Track the tone's frequency in RUN.
  val trkEn = Bool()
  // Hold the learned weights and frequency.
  val freeze = Bool()
  // Reference phase offset, in 45 degree steps.
  val phisSel = UInt(3.W)
  // Step sizes before and after the gear shift, 2^-n.
  val muSh0 = UInt(4.W)
  val muSh1 = UInt(4.W)
  val gearEn = Bool()
  val trkSel = UInt(2.W)
  // LISTEN length, 2^(10+n) reference cycles.
  val listenSel = UInt(2.W)
  // Peak threshold.
  val thrK = UInt(3.W)
  // What `mon` shows.
  val monSel = UInt(3.W)
  // Freezes `w0`, `a`, `b` and `mon` as one snapshot.
  val monHold = Bool()
}

/** What the trainer PLL reports, with the cell's pin widths. The signed fields
  * are two's complement with 12 fractional bits. All are asynchronous to every
  * clock outside the PLL; `w0`, `a`, `b` and `mon` hold still under `monHold`.
  */
class PsijPllStatusIO extends Bundle {
  val codeInt = UInt(8.W)
  val codeFrac = UInt(12.W)
  // 0 LISTEN, 1 SCAN or DIV, 2 RUN.
  val stage = UInt(2.W)
  // The correction added to the DCO code.
  val u = UInt(19.W)
  val w0 = UInt(32.W)
  val a = UInt(19.W)
  val b = UInt(19.W)
  val mon = UInt(32.W)
}

class PsijPllIO extends Bundle {
  val clk_ref = Input(Clock())
  // Holds the digital loop.
  val reset = Input(Bool())
  // 1: open loop at `code_byp`. The inverse of `pll8g_top`'s `auto_en`.
  val byp_en = Input(Bool())
  val kp = Input(UInt(16.W))
  val ki = Input(UInt(16.W))
  val code_init = Input(UInt(8.W))
  val code_byp = Input(UInt(20.W))
  val Dbias = Input(UInt(9.W))
  val Dcoarse = Input(UInt(6.W))
  val Dcoarseb = Input(UInt(6.W))
  val lms_en = Input(Bool())
  val trn_auto = Input(Bool())
  val w0_manual = Input(UInt(32.W))
  val trk_en = Input(Bool())
  val freeze = Input(Bool())
  val phis_sel = Input(UInt(3.W))
  val mu_sh0 = Input(UInt(4.W))
  val mu_sh1 = Input(UInt(4.W))
  val gear_en = Input(Bool())
  val trk_sel = Input(UInt(2.W))
  val listen_sel = Input(UInt(2.W))
  val thr_k = Input(UInt(3.W))
  val mon_sel = Input(UInt(3.W))
  val mon_hold = Input(Bool())
  val code_int = Output(UInt(8.W))
  val code_frac = Output(UInt(12.W))
  val stage = Output(UInt(2.W))
  val u_out = Output(UInt(19.W))
  val w0 = Output(UInt(32.W))
  val a_out = Output(UInt(19.W))
  val b_out = Output(UInt(19.W))
  val mon = Output(UInt(32.W))
  val clk_out = Output(Clock())
}

/** The PSIJ trainer PLL, `psij_pll_top`: `pll8g_top`'s DCO and loop with a
  * canceller for one periodic supply tone. The cell also has `auto_en` and
  * `code_full` pins, which connect to nothing inside it; they are left off.
  *
  * Its model instantiates `pll8g_top`'s, which only [[Pll8g]] adds, so a design
  * with this PLL also needs a [[Pll8g]] for the model.
  */
class PsijPll(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new PsijPllIO)
  override val desiredName = "psij_pll_top"

  if (includeDefaultModels) {
    addResource("/vsrc/psij_pll_top.v")
  }
}

/** The PSIJ macros' controls and status, between the clock register block and
  * the PHY. A link without a macro ignores its controls and reports zeros.
  */
class PhyPsijIO extends Bundle {
  val tracker = Input(new PsijTrackerCfgIO)
  val trackerStatus = Output(new PsijTrackerStatusIO)

  /** The tracker's reference divider ([[PsijRefDiv]]). */
  val trackerRefDiv = Input(new PsijRefDivCfgIO)

  /** The trainer PLL's enable, as `pll8En`: low zeroes its RDAC and holds its
    * loop.
    */
  val pllEn = Input(Bool())

  /** Loop settings and RDAC code, as PLL8's. `autoEn` low is the cell's
    * `byp_en`.
    */
  val pllCfg = Input(new PllCfgIO)
  val pllDcoarse = Input(UInt(ClockingTile.pllDcoarseWidth.W))
  val pllCanceller = Input(new PsijPllCancellerIO)
  val pllStatus = Output(new PsijPllStatusIO)

  /** Clocks the TX data debug lane from the trainer PLL rather than TxClk. */
  val txDebugClkFromPll = Input(Bool())
}

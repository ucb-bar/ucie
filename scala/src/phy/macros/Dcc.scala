package edu.berkeley.cs.uciedigital.phy.macros

import chisel3._
import chisel3.util._
import chisel3.experimental.BundleLiterals._

import edu.berkeley.cs.uciedigital.phy.macros.clocking.RstSync

/** The duty-cycle corrector (`dcc`) inside every TX and RX lane tile, and the
  * controller beside each tile that drives it.
  *
  * The cell has an actuator, two banks of switches that move the clock's duty
  * cycle, and a sensing path: a filter on the corrected clock, a 7-bit RDAC for
  * a reference, and a clocked comparator between the two. Its controller,
  * `dcc_cal`, decodes a code into the switch enables and runs the calibration.
  */
object Dcc {

  /** Switches in the actuator's pull-up bank (`en_p_b`). */
  val PullUpSwitches = 79

  /** Switches in the actuator's pull-down bank (`en_n`). */
  val PullDownSwitches = 83

  /** Signed actuator code. A positive code turns that many pull-down switches
    * off, which raises the duty cycle; a negative one turns pull-up switches
    * off, which lowers it. 0 leaves every switch on.
    */
  val CodeMin = -PullUpSwitches
  val CodeMax = PullDownSwitches
  val CodeWidth = 8

  val RdacWidth = 7
  val RdacMax = (1 << RdacWidth) - 1

  /** The RDAC code for half the supply, so a 50% duty cycle. */
  val RdacMid = 63

  /** Load band for the clock frequency: 0 16 GHz, 1 12 GHz, 2 or 3 8 GHz. */
  val BandWidth = 2

  /** PHY test clock cycles `vin_gated` stays high after a clock enable rises.
    */
  val VinGatedFallCycles = 8

  /** The actuator's pins for a code and band: `en_n`, `en_p_b` and `cap_sel`,
    * as the designers' decoder builds them.
    */
  def decode(code: SInt, band: UInt): (UInt, UInt, UInt) = {
    val lower = code < 0.S
    val mag = Mux(lower, (-code).asUInt, code.asUInt)
    val enPB =
      VecInit((0 until PullUpSwitches).map(i => lower && mag > i.U)).asUInt
    val enN = VecInit(
      (0 until PullDownSwitches).map(i => !(!lower && mag > i.U))
    ).asUInt
    (enN, enPB, Cat(band(1), band.orR))
  }
}

/** What a lane's controller does, its `mode`. */
object DccMode {
  val Width = 2

  /** The actuator takes `codeIn`, and nothing else runs. The reset mode. */
  val Bypass = 0

  /** Calibrate from `codeIn`, then hold the code. */
  val Hold = 1

  /** Calibrate, then track. The lane's clock must never stop. */
  val Track = 2

  /** As [[Track]], but a tracking round runs only while `vin_gated` is low. */
  val TrackGated = 3
}

/** One lane's controller settings. Entering mode 1, 2 or 3 from 0 starts a
  * calibration, and mode 0 ends it. To calibrate again, go through mode 0.
  */
class DccCtlIO extends Bundle {

  /** [[DccMode]]. */
  val mode = UInt(DccMode.Width.W)

  /** Load band: 0 16 GHz, 1 12 GHz, 2 or 3 8 GHz. Change it only while the
    * lane's clock is stopped, then calibrate again.
    */
  val band = UInt(Dcc.BandWidth.W)

  /** The actuator's code in mode 0, and the code a calibration starts from.
    * The controller clamps it to `Dcc.CodeMin` to `Dcc.CodeMax`.
    */
  val codeIn = SInt(Dcc.CodeWidth.W)
}

object DccCtlIO {

  /** Mode 0 at code 0, every switch on, in the 8 GHz band of the reset
    * clocking.
    */
  def bypass: DccCtlIO = (new DccCtlIO).Lit(
    _.mode -> DccMode.Bypass.U,
    _.band -> 2.U,
    _.codeIn -> 0.S(Dcc.CodeWidth.W)
  )
}

/** One lane's controller status. Each bit is a flop on the PHY test clock, the
  * clock the register block runs on, so it is read with no synchronizer.
  */
class DccStatusIO extends Bundle {

  /** The calibration runs. */
  val calibrating = Bool()

  /** Modes 2 and 3: the calibration is done, and tracking rounds run. */
  val tracking = Bool()

  /** The actuator's code. The enables follow it one cycle later. */
  val code = SInt(Dcc.CodeWidth.W)
}

/** What a lane tile's controller takes and gives. */
class DccLaneIO extends Bundle {

  /** The PHY test clock. */
  val clk = Input(Clock())

  /** The PHY test domain's reset, active high. The lane releases it on `clk`
    * through a synchronizer of its own.
    */
  val rst = Input(Bool())
  val ctl = Input(new DccCtlIO)

  /** The RDAC code of a 50% duty cycle: `Dcc.RdacMid`. */
  val target = Input(UInt(Dcc.RdacWidth.W))

  /** High while the lane's clock may be stopped. See [[DccVinGated]]. */
  val vinGated = Input(Bool())
  val status = Output(new DccStatusIO)
}

/** Which source `dcc_cal`, the controller beside each tile, comes from.
  *
  * The lanes instantiate it as a blackbox, so a physical design can swap the
  * public model for the delivered controller and keep its source out of this
  * repository. Such an implementation lives in the physical design's project:
  *
  *   - Its module is `dcc_cal`, with the port list of `dcc_cal.v`.
  *   - Its resources are classpath paths, so they can be in any project on the
  *     classpath.
  *   - It is a case class or case object: implementations are compared as part
  *     of `UcieTLParams`.
  */
trait DccCalImpl {

  /** The Verilog `dcc_cal` needs: its source and the modules it instantiates.
    */
  def resources(includeDefaultModels: Boolean): Seq[String]
}

object DccCalImpl {

  /** The public functional model, `dcc_cal.v`, for simulation. Mode 0 is
    * exact; a calibration is a short search of its own.
    */
  case object Model extends DccCalImpl {
    def resources(includeDefaultModels: Boolean) =
      if (includeDefaultModels) Seq("/vsrc/dcc_cal.v") else Seq()
  }
}

/** `dcc_cal`, one tile's controller, with its port names. */
class DccCal(impl: DccCalImpl)(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new Bundle {
    val clk = Input(Clock())
    val rst_n = Input(Bool())
    val mode = Input(UInt(DccMode.Width.W))
    val code_in = Input(UInt(Dcc.CodeWidth.W))
    val band = Input(UInt(Dcc.BandWidth.W))
    val target = Input(UInt(Dcc.RdacWidth.W))
    val vin_gated = Input(Bool())
    val cmp_q = Input(Bool())
    val cmp_clk = Output(Bool())
    val en_n = Output(UInt(Dcc.PullDownSwitches.W))
    val en_p_b = Output(UInt(Dcc.PullUpSwitches.W))
    val cap_sel = Output(UInt(2.W))
    val cap_sel_b = Output(UInt(2.W))
    val rdac_code = Output(UInt(Dcc.RdacWidth.W))
    val cmp_swap = Output(Bool())
    val cmp_swap_b = Output(Bool())
    val sense_en = Output(Bool())
    val sense_en_b = Output(Bool())
    val code = Output(UInt(Dcc.CodeWidth.W))
    val calibrating = Output(Bool())
    val tracking = Output(Bool())
  })

  override val desiredName = "dcc_cal"

  impl.resources(includeDefaultModels).foreach(addResource)
}

object DccCal {

  /** The tile pins `dcc_cal` drives. Both use the same names. */
  val tilePins: Seq[String] = Seq(
    "en_n",
    "en_p_b",
    "cap_sel",
    "cap_sel_b",
    "rdac_code",
    "cmp_swap",
    "cmp_swap_b",
    "sense_en",
    "sense_en_b",
    "cmp_clk"
  )

  /** Puts a tile's controller, `dccCal`, in the tile's wrapper, with its own
    * reset synchronizer, `dccRstSync`. Each output goes straight to the tile's
    * pin of the same name. Each is a flop in `dcc_cal`, so with nothing between
    * them a pin cannot glitch.
    */
  def attach(io: DccLaneIO, tile: Record, impl: DccCalImpl)(implicit
      includeDefaultModels: Boolean
  ): Unit = {
    val rstSync = Module(new RstSync)
    rstSync.suggestName("dccRstSync")
    rstSync.io.clk := io.clk
    rstSync.io.rstbAsync := !io.rst
    val cal = Module(new DccCal(impl))
    cal.suggestName("dccCal")
    cal.io.clk := io.clk
    cal.io.rst_n := rstSync.io.rstbSync
    cal.io.mode := io.ctl.mode
    cal.io.code_in := io.ctl.codeIn.asUInt
    cal.io.band := io.ctl.band
    cal.io.target := io.target
    cal.io.vin_gated := io.vinGated
    for (pin <- tilePins) {
      tile.elements(pin) := cal.io.elements(pin)
    }
    cal.io.cmp_q := tile.elements("cmp_q")
    io.status.calibrating := cal.io.calibrating
    io.status.tracking := cal.io.tracking
    io.status.code := cal.io.code.asSInt
  }
}

/** `vin_gated` for the controllers of the lanes on one clock: high while that
  * clock may be stopped, for mode 3.
  *
  * `en` is the enable of the clock gate that stops the clock. It must come
  * straight from a flop, as it sets every flop here at once. When it falls,
  * the flag rises with it, before the gate stops the clock a few of the
  * clock's periods later. When it rises, the flag falls
  * `Dcc.VinGatedFallCycles` cycles of `clk` later, after the gate has let the
  * clock through. The flag is a flop's output, so it cannot glitch, and a
  * short low pulse on `en` still holds it high for that many cycles.
  */
class DccVinGated extends RawModule {
  val io = IO(new Bundle {

    /** The PHY test clock. */
    val clk = Input(Clock())

    /** The clock gate's enable. Asynchronous. */
    val en = Input(Bool())
    val vinGated = Output(Bool())
  })

  io.vinGated := withClockAndReset(io.clk, (!io.en).asAsyncReset) {
    ShiftRegister(false.B, Dcc.VinGatedFallCycles, true.B, true.B)
  }
}

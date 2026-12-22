package edu.berkeley.cs.uciedigital.phy.macros.clocking

import chisel3._
import chisel3.experimental.BundleLiterals._
import chisel3.util._

import edu.berkeley.cs.uciedigital.phy.macros.RawOverride

// Clocking, reset, and pad macros used by the PHY.
//
// Blackboxes that wrap an analog cell use the cell's module and pin names
// verbatim so that the emitted Verilog instantiates the cell directly.
// Supplies (VDD/VSS) are pins on the cell but are omitted here; they are
// connected by the physical flow.

object ClkMux {

  // Inputs the observation mux selects between, clocks or data.
  val numInputs = 16

  def selWidth: Int = log2Ceil(numInputs)

  // The cell's select code for input `index`, which is Gray coded.
  def gray(index: UInt): UInt = index ^ (index >> 1)
}

class ClkMuxIO extends Bundle {
  // Clocks or data, one bit per input. A bus rather than a `Vec` of clocks so
  // the port is `Q[15:0]`, as the cell names it.
  val Q = Input(UInt(ClkMux.numInputs.W))
  val sel = Input(UInt(ClkMux.selWidth.W))
  val clk_divided = Output(Clock())
}

// The 16:1 clock mux `mux16to1`. `sel` =
// `ClkMux.gray(i)` picks `Q[i]`, not inverted, and every code picks some
// input; use `connect` rather than driving `sel` by hand.
class ClkMux(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new ClkMuxIO)

  override val desiredName = "mux16to1"

  if (includeDefaultModels) {
    addResource("/vsrc/mux16to1.v")
  }

  // Returns `ins(index)`, Gray coding `index` into the cell's select. Inputs
  // past the end of `ins` are tied low, so selecting one gives a constant 0.
  def connect(ins: Seq[Clock], index: UInt): Clock = {
    require(
      ins.length <= ClkMux.numInputs,
      s"${ins.length} clocks does not fit a ${ClkMux.numInputs} input mux"
    )
    io.Q := VecInit(
      Seq.tabulate(ClkMux.numInputs)(i =>
        ins.lift(i).map(_.asBool).getOrElse(false.B)
      )
    ).asUInt
    io.sel := ClkMux.gray(index)
    io.clk_divided
  }
}

object ClockingTile {
  val phaseSelWidth = 64
  val mainClkSelWidth = 2
  val txClkDivWidth = 2
  val txClkPhaseWidth = 3
  val phyTestClkDivWidth = 3
  val phyTestClkSrcSelWidth = 1
  val sbClkDivWidth = 2
  val sbClkSrcSelWidth = 1

  /** Reset values of one PLL's loop settings registers (`UcieClkRegs`).
    * `Dcoarseb` is tied to the complement of `dcoarse`. `dbias` is the RDAC
    * code used while the PLL is enabled; the tile drives zero to turn the PLL
    * off, so zero here leaves it off.
    */
  case class PllSettings(
      autoEn: Boolean,
      kp: Int,
      ki: Int,
      codeInit: Int,
      codeByp: Int,
      dbias: Int,
      dcoarse: Int
  )

  /** PLL8 nominal settings: closed loop from code 72, Kp 8979/4096, Ki
    * 1180/4096, Dcoarse 6'b111100. Bypass code is also 72 (Q8.12). Dbias 374
    * gives Vbias = 0.2 V.
    */
  val pll8Settings = PllSettings(true, 8979, 1180, 72, 72 << 12, 374, 0x3c)

  /** PLL12 nominal settings: as PLL8, with the gains scaled by 0.34 for its
    * roughly 4 MHz fine step at Dbias 142 (loop gain Kp * Kdco / N kept), Kp
    * 3053/4096 and Ki 401/4096. Dbias 142 puts the DCO at the knee of its bias
    * curve, where the fine range (about 11.9-12.4 GHz) covers 12.0 GHz; at
    * higher Dbias the bias current saturates and the range sits above it. It
    * has no coarse band, so `dcoarse` is unused.
    */
  val pll12Settings = PllSettings(true, 3053, 401, 72, 72 << 12, 142, 0)

  /** Width of PLL8's coarse frequency code. */
  val pllDcoarseWidth = 6

  /** `settings` as the registers' reset value. */
  def pllCfgReset(settings: PllSettings): PllCfgIO =
    (new PllCfgIO).Lit(
      _.autoEn -> settings.autoEn.B,
      _.kp -> settings.kp.U,
      _.ki -> settings.ki.U,
      _.codeInit -> settings.codeInit.U,
      _.codeByp -> settings.codeByp.U,
      _.dbias -> settings.dbias.U
    )
}

/** One PLL's digital loop settings and RDAC code, as registers drive them.
  * Widths are the cells' pins.
  */
class PllCfgIO extends Bundle {
  val autoEn = Bool()
  val kp = UInt(16.W)
  val ki = UInt(16.W)
  val codeInit = UInt(8.W)
  val codeByp = UInt(20.W)
  // Used only while the PLL is enabled. Zero leaves it off.
  val dbias = UInt(9.W)
}

/** A PLL's loop pins: its digital loop's reset and settings. */
class PllLoopPinsIO extends Bundle {
  val reset = Bool()
  val auto_en = Bool()
  val kp = UInt(16.W)
  val ki = UInt(16.W)
  val code_init = UInt(8.W)
}

/** A PLL's oscillator pins: the bypass code, the RDAC and, on PLL8 only, the
  * coarse band. The cell's `Dcoarseb` is always its complement.
  */
class PllDcoPinsIO(coarse: Boolean) extends Bundle {
  val code_byp = UInt(20.W)
  val Dbias = UInt(9.W)
  val Dcoarse = Option.when(coarse)(UInt(ClockingTile.pllDcoarseWidth.W))
}

/** Every control pin of a PLL, as the cell names them. */
class PllRawPinsIO(coarse: Boolean) extends Bundle {
  val loop = new PllLoopPinsIO
  val dco = new PllDcoPinsIO(coarse)
}

/** Every control pin of `main_clk_sel_core`, as the cell names them, but the
  * `S2DSel_B` pins: each is always its pair's complement.
  */
class MainClkSelRawPinsIO extends Bundle {
  val mainClkSel = UInt(2.W)
  val TxClkSel = UInt(2.W)
  val TxClkQSel = UInt(2.W)
  val TxClkQDiv2PhaseSel = Bool()
  val TxClkQDiv2PhaseS2DSel = Bool()
  val TxClkQDiv4PhaseSel = UInt(2.W)
  val TxClkQDiv4PhaseS2DSel = Bool()
}

/** Every control pin of `global_delayline_gate`. */
class ClkGateRawPinsIO extends Bundle {
  val clkEn = Bool()
  val clkGateEdgeSel = Bool()
  val rst = Bool()
}

/** Every control pin of `phytest_div_core`. */
class PhyTestDivRawPinsIO extends Bundle {
  val PLL_sel = Bool()
  val sel = UInt(3.W)
  val phyTestClkEn = Bool()
  val rst = Bool()
}

/** Every control pin of `sb_div_core`. */
class SbDivRawPinsIO extends Bundle {
  val PLL_sel = Bool()
  val sb_sel = UInt(2.W)
  val sbClkEn = Bool()
  val rst = Bool()
}

/** Raw overrides for the clocking tile's macros, one per macro: while one is
  * selected, that macro's pins come from its registers as written, not from the
  * tile's mapping of the clock registers. The global delay line has none: its
  * taps are already one register bit each.
  */
class ClkTileRawIO extends Bundle {
  val pll8 = new RawOverride(new PllRawPinsIO(coarse = true))
  val pll12 = new RawOverride(new PllRawPinsIO(coarse = false))
  val mainClkSel = new RawOverride(new MainClkSelRawPinsIO)
  val gate = new RawOverride(new ClkGateRawPinsIO)
  val phyTestDiv = new RawOverride(new PhyTestDivRawPinsIO)
  val sbDiv = new RawOverride(new SbDivRawPinsIO)
}

/** The clocking tile's controls and clocks. The tile is six macros: two PLLs,
  * the TX clock generator, the global delay line and gate, and the PHY test and
  * TX sideband dividers. `ClockingTile` maps each control to its macro's pins.
  */
class ClockingTileIO extends Bundle {

  /** Global delay line on TxClkQ, thermometer coded. It is before the TX clock
    * gate, which an apply shuts during a change.
    */
  val PhaseSel = Input(UInt(ClockingTile.phaseSelWidth.W))

  /** UCIe main clock source: 0 PLL8, 1 PLL12, 2 PLL8 X2 (16 GHz), 3 the analog
    * bypass pin (up to 16 GHz). PLLs are named for their output in GHz.
    */
  val MainClkSel = Input(UInt(ClockingTile.mainClkSelWidth.W))

  /** Per-PLL enables. Either PLL can also feed the PHY test and TX sideband
    * dividers. Low sets the RDAC (`Dbias`) to zero, which turns the PLL off,
    * and holds its digital loop in reset. The X2 multiplier in
    * `main_clk_sel_core` has no enable and runs whenever PLL8 does, so turning
    * PLL8 off is the only way to stop it.
    */
  val Pll8En = Input(Bool())
  val Pll12En = Input(Bool())

  /** Per-PLL lock, tied high: the PLL cells have no lock output. So an apply
    * that waits on lock (`clkCfgUngateSrc` 0) opens the clock gate as soon as
    * the configuration moves. Software holds the gate across a PLL's wake-up
    * with the delay or MMIO release instead.
    */
  val Pll8Lock = Output(Bool())
  val Pll12Lock = Output(Bool())

  /** Per-PLL loop settings and RDAC code, and PLL8's coarse frequency code
    * (`Dcoarseb` gets its complement).
    */
  val Pll8Cfg = Input(new PllCfgIO)
  val Pll12Cfg = Input(new PllCfgIO)
  val Pll8Dcoarse = Input(UInt(ClockingTile.pllDcoarseWidth.W))

  /** Per-PLL loop state, the cells' `code_full` and `code_int`, for
    * observation. Asynchronous to every clock outside the PLL.
    */
  val Pll8CodeFull = Output(UInt(20.W))
  val Pll8CodeInt = Output(UInt(8.W))
  val Pll12CodeFull = Output(UInt(20.W))
  val Pll12CodeInt = Output(UInt(8.W))

  /** TX data clock division of the UCIe main clock: 0 /1, 1 /2, 2 /4; 3 is
    * spare and selects /4 too.
    */
  val TxClkDiv = Input(UInt(ClockingTile.txClkDivWidth.W))

  /** TxClkQ's lead over TxClk, in UCIe main clock half cycles, 0 to 2*div-1. A
    * step of half a main clock period is within the global delay line's tap
    * range for main clocks of about 5 GHz and up (every PLL rate), so this and
    * the delay line together reach any phase. A slower bypass clock leaves
    * gaps. At /1 this has no effect: TxClkQ is the main clock.
    */
  val TxClkPhase = Input(UInt(ClockingTile.txClkPhaseWidth.W))

  /** PHY test clock divider for the source `PhyTestClkSrcSel` picks: 3 /6, 4
    * /8, 5 /12, 6 and 7 /15. 0, 1 and 2 select /8, the reset value. 1 GHz is
    * PLL8/8 or PLL12/12; 800 MHz is PLL12/15. The source is never the UCIe main
    * clock, so main clock changes don't affect it. /15 has no duty cycle
    * corrector: high for 9 source cycles, low for 6.
    */
  val PhyTestClkDiv = Input(UInt(ClockingTile.phyTestClkDivWidth.W))

  /** PHY test divider source: 0 PLL8, 1 PLL12. To run without a PLL, use the
    * bypass pin (`PhyTestClkBypassEn`).
    */
  val PhyTestClkSrcSel = Input(UInt(ClockingTile.phyTestClkSrcSelWidth.W))

  /** Takes the PHY test clock from the bypass pin rather than the divider. */
  val PhyTestClkBypassEn = Input(Bool())

  /** Active-high enable for the glitch-free gate after the PHY test clock's
    * bypass mux. Change the source, ratio or bypass select only while it is
    * shut; the muxes are not glitch-free. The enable goes through three flops
    * on the gated clock's falling edge, so it takes effect 3-4 periods later,
    * and only while that clock runs. When shut, `PhyTestClk` stays high.
    */
  val PhyTestClkEn = Input(Bool())

  /** TX sideband clock divider for the source `SbClkSrcSel` picks: 1 /5, 2 /10,
    * 3 /15. 0 selects /10, the reset value. 800 MHz is PLL8/10 or PLL12/15. /5
    * and /15 have no duty cycle corrector: `SbClk` is high for 3 of 5 and 10 of
    * 15 source cycles.
    */
  val SbClkDiv = Input(UInt(ClockingTile.sbClkDivWidth.W))

  /** What the TX sideband divider divides, coded as `PhyTestClkSrcSel`. */
  val SbClkSrcSel = Input(UInt(ClockingTile.sbClkSrcSelWidth.W))

  /** Takes the TX sideband clock from its own bypass pin. */
  val SbClkBypassEn = Input(Bool())

  /** Active-high enable for the glitch-free gate after the TX sideband clock's
    * bypass mux, like `PhyTestClkEn`.
    */
  val SbClkEn = Input(Bool())

  /** Active-high enable for the TX clock gate, driven by the `clkEn` register.
    * The gate is after the global delay line. Three flops synchronize the
    * enable to TxClk, and three more delay it to match TxClkQ's three flops.
    * Each clock goes through a clock gate cell driven by a flop on the same
    * clock, so no pulse is cut short and no path has to fit in half a period.
    * Low stops both clocks 6-7 TxClk periods later. The main clock dividers
    * before the gate keep running, so the source, ratio, phase or delay code
    * can change with no edge reaching a lane. The PHY test and sideband clocks
    * keep running, so the PHY test domain can still service the RX AFEs.
    */
  val ClkGateEn = Input(Bool())

  /** TX clock gate tap select, driven by the `clkGateEdgeSel` register. It
    * picks the TxClk-chain tap that TxClkQ's flops sample. 0: flop 4, which
    * changes as TxClk rises. 1: flop 3 through a latch open while TxClk is low,
    * half a period earlier. Each tap has a race: a lag where a gate change can
    * take effect on either of two TxClkQ pulses, though none is cut. Tap 0's
    * race is at its flop and mux delay; tap 1's is half a period before.
    * Software sets this to 1 within a quarter period of tap 0's race. It has no
    * effect while the gate stays open or shut.
    */
  val ClkGateEdgeSel = Input(Bool())

  /** Meant to reset the main clock dividers, but drives nothing:
    * `main_clk_sel_core` has no reset. The dividers run whenever the main clock
    * does, so TxClkQ's lead is `TxClkPhase` give or take whole main clock
    * periods.
    */
  val TxClkGenRstb = Input(AsyncReset())

  /** Resets the PHY test and sideband dividers and the TX clock gate. */
  val ClkTileRstb = Input(AsyncReset())

  /** 100 MHz ref clock the PLLs lock to. */
  /** Raw overrides of the macros' pins. */
  val Raw = Input(new ClkTileRawIO)

  val RefClk = Input(Clock())
  // `DigBypassClk`, the PHY test bypass clock, keeps its old name, which
  // existing physical designs route it by.
  val DigBypassClk = Input(Clock())
  val SbBypassClk = Input(Clock())
  val BypassClk = Input(Clock())
  val PhyTestClk = Output(Clock())
  val SbClk = Output(Clock())
  val TxClkQ = Output(Clock())
  val TxClk = Output(Clock())

  /** The tile's clocks between its own macros leave it and come back through
    * the distribution network, one input per macro pin, so a physical network
    * can buffer each: each PLL's output to the TX clock generator and both
    * dividers.
    */
  val Pll8Clk = Output(Clock())
  val Pll12Clk = Output(Clock())
  val TxClkGenPll8Clk = Input(Clock())
  val TxClkGenPll12Clk = Input(Clock())
  val PhyTestDivPll8Clk = Input(Clock())
  val PhyTestDivPll12Clk = Input(Clock())
  val SbDivPll8Clk = Input(Clock())
  val SbDivPll12Clk = Input(Clock())

  /** The tile's own clocks between its macros, out for the network to sense:
    * the TX clock generator's TxClk and TxClkQ, and the delay line's output.
    * Nothing in the network drives anything from them.
    */
  val TxClkGenTxClk = Output(Clock())
  val TxClkGenTxClkQ = Output(Clock())
  val TxDelayLineVout = Output(Clock())
}

/** The clocking tile behind `ClockingTileIO`. Each PLL feeds the TX clock
  * generator and both dividers, through the distribution network; the analog
  * bypass pin feeds the TX clock generator only. Controls are translated here
  * into each macro's pins and codes.
  */
class ClockingTile(implicit includeDefaultModels: Boolean = false)
    extends RawModule {
  val io = FlatIO(new ClockingTileIO)
  // Drives nothing until `main_clk_sel_core` has a reset.
  dontTouch(io.TxClkGenRstb)

  // A PLL is off with its RDAC at zero, and `reset` holds only its digital
  // loop, so the enable drives both. A raw override drives every pin as
  // written instead.
  def pllPins(
      en: Bool,
      cfg: PllCfgIO,
      coarse: Option[UInt],
      raw: RawOverride[PllRawPinsIO]
  ): PllRawPinsIO = {
    val d = Wire(chiselTypeOf(raw.pins))
    d.loop.reset := !en
    d.loop.auto_en := cfg.autoEn
    d.loop.kp := cfg.kp
    d.loop.ki := cfg.ki
    d.loop.code_init := cfg.codeInit
    d.dco.code_byp := cfg.codeByp
    d.dco.Dbias := Mux(en, cfg.dbias, 0.U)
    d.dco.Dcoarse.foreach(_ := coarse.get)
    Mux(raw.sel, raw.pins, d)
  }
  def drive(pll: PllIO, p: PllRawPinsIO): Unit = {
    pll.reset := p.loop.reset
    pll.auto_en := p.loop.auto_en
    pll.kp := p.loop.kp
    pll.ki := p.loop.ki
    pll.code_init := p.loop.code_init
    pll.code_byp := p.dco.code_byp
    pll.Dbias := p.dco.Dbias
  }

  val pll8 = Module(new Pll8g)
  pll8.io.clk_ref := io.RefClk
  val pll8Pins =
    pllPins(io.Pll8En, io.Pll8Cfg, Some(io.Pll8Dcoarse), io.Raw.pll8)
  drive(pll8.io, pll8Pins)
  pll8.io.Dcoarse := pll8Pins.dco.Dcoarse.get
  pll8.io.Dcoarseb := ~pll8Pins.dco.Dcoarse.get
  io.Pll8Lock := true.B
  io.Pll8CodeFull := pll8.io.code_full
  io.Pll8CodeInt := pll8.io.code_int
  io.Pll8Clk := pll8.io.clk_out

  val pll12 = Module(new Pll12g)
  pll12.io.clk_ref := io.RefClk
  drive(pll12.io, pllPins(io.Pll12En, io.Pll12Cfg, None, io.Raw.pll12))
  io.Pll12Lock := true.B
  io.Pll12CodeFull := pll12.io.code_full
  io.Pll12CodeInt := pll12.io.code_int
  io.Pll12Clk := pll12.io.clk_out

  // TX clock generator. The cell's main clock codes run PLL12, PLL8, X2,
  // bypass, so PLL8 and PLL12 trade places.
  val txClkGen = Module(new MainClkSelCore)
  txClkGen.io.PLLclk_8G := io.TxClkGenPll8Clk
  txClkGen.io.PLLclk_12G := io.TxClkGenPll12Clk
  txClkGen.io.clk_bypass := io.BypassClk
  val mainDec = Wire(new MainClkSelRawPinsIO)
  mainDec.mainClkSel := Cat(
    io.MainClkSel(1),
    io.MainClkSel(0) ^ !io.MainClkSel(1)
  )
  // The cell's division codes run /2, /1, off, /4.
  val txClkSel = MuxLookup(io.TxClkDiv, 3.U)(Seq(0.U -> 1.U, 1.U -> 0.U))
  mainDec.TxClkSel := txClkSel
  mainDec.TxClkQSel := txClkSel
  // The cell sets TxClkQ's lag behind TxClk: whole main clock cycles by
  // rotating its divider, half a cycle by clocking it on the other main clock
  // edge (`S2DSel` low). `TxClkPhase` is a lead in half cycles, so the lag is
  // its negative modulo 2*div: 3 bits wrap at 8 (/4), the low 2 at 4 (/2).
  // Both dividers get the setting; only the selected one is used.
  val txClkLag = 0.U(ClockingTile.txClkPhaseWidth.W) - io.TxClkPhase
  mainDec.TxClkQDiv2PhaseSel := txClkLag(1)
  mainDec.TxClkQDiv2PhaseS2DSel := !txClkLag(0)
  mainDec.TxClkQDiv4PhaseSel := txClkLag(2, 1)
  mainDec.TxClkQDiv4PhaseS2DSel := !txClkLag(0)
  val main = Mux(io.Raw.mainClkSel.sel, io.Raw.mainClkSel.pins, mainDec)
  txClkGen.io.mainClkSel := main.mainClkSel
  txClkGen.io.TxClkSel := main.TxClkSel
  txClkGen.io.TxClkQSel := main.TxClkQSel
  txClkGen.io.TxClkQDiv2PhaseSel := main.TxClkQDiv2PhaseSel
  txClkGen.io.TxClkQDiv2PhaseS2DSel := main.TxClkQDiv2PhaseS2DSel
  txClkGen.io.TxClkQDiv2PhaseS2DSel_B := !main.TxClkQDiv2PhaseS2DSel
  txClkGen.io.TxClkQDiv4PhaseSel := main.TxClkQDiv4PhaseSel
  txClkGen.io.TxClkQDiv4PhaseS2DSel := main.TxClkQDiv4PhaseS2DSel
  txClkGen.io.TxClkQDiv4PhaseS2DSel_B := !main.TxClkQDiv4PhaseS2DSel

  // Global delay line on the TX quadrature clock, and the TX clock gate on
  // both clocks after it.
  val txDelayLine = Module(new GlobalDelayline)
  txDelayLine.io.Dctrl := io.PhaseSel
  txDelayLine.io.Vin := txClkGen.io.TxClkQ
  val txClkGate = Module(new GlobalDelaylineGate)
  txClkGate.io.TxClk := txClkGen.io.TxClk
  txClkGate.io.TxClkQ := txDelayLine.io.Vout
  io.TxClkGenTxClk := txClkGen.io.TxClk
  io.TxClkGenTxClkQ := txClkGen.io.TxClkQ
  io.TxDelayLineVout := txDelayLine.io.Vout
  val gateDec = Wire(new ClkGateRawPinsIO)
  gateDec.clkEn := io.ClkGateEn
  gateDec.clkGateEdgeSel := io.ClkGateEdgeSel
  gateDec.rst := !io.ClkTileRstb.asBool
  val gate = Mux(io.Raw.gate.sel, io.Raw.gate.pins, gateDec)
  txClkGate.io.clkEn := gate.clkEn
  txClkGate.io.clkGateEdgeSel := gate.clkGateEdgeSel
  txClkGate.io.rst := gate.rst
  io.TxClkQ := txClkGate.io.TxClkQ_out
  io.TxClk := txClkGate.io.TxClk_out

  // PHY test divider. Its ratio codes run /6, /8, /15, /12; the bypass select
  // is the top bit, low for the bypass pin.
  val phyTestDiv = Module(new PhyTestDivCore)
  phyTestDiv.io.PLLclk_8G := io.PhyTestDivPll8Clk
  phyTestDiv.io.PLLclk_12G := io.PhyTestDivPll12Clk
  phyTestDiv.io.clk_bypass := io.DigBypassClk
  val phyTestDec = Wire(new PhyTestDivRawPinsIO)
  // The cells' `PLL_sel` is high for PLL8; the source selects are 0 for PLL8.
  phyTestDec.PLL_sel := !io.PhyTestClkSrcSel(0)
  phyTestDec.sel := Cat(
    !io.PhyTestClkBypassEn,
    MuxLookup(io.PhyTestClkDiv, 1.U(2.W))(
      Seq(3.U -> 0.U, 5.U -> 3.U, 6.U -> 2.U, 7.U -> 2.U)
    )
  )
  phyTestDec.phyTestClkEn := io.PhyTestClkEn
  phyTestDec.rst := !io.ClkTileRstb.asBool
  val phyTest =
    Mux(io.Raw.phyTestDiv.sel, io.Raw.phyTestDiv.pins, phyTestDec)
  phyTestDiv.io.PLL_sel := phyTest.PLL_sel
  phyTestDiv.io.sel := phyTest.sel
  phyTestDiv.io.phyTestClkEn := phyTest.phyTestClkEn
  phyTestDiv.io.rst := phyTest.rst
  io.PhyTestClk := phyTestDiv.io.PhyTestClk

  // TX sideband divider. Its codes run /5, /10, bypass, /15.
  val sbDiv = Module(new SbDivCore)
  sbDiv.io.PLLclk_8G := io.SbDivPll8Clk
  sbDiv.io.PLLclk_12G := io.SbDivPll12Clk
  sbDiv.io.clk_bypass := io.SbBypassClk
  val sbDec = Wire(new SbDivRawPinsIO)
  sbDec.PLL_sel := !io.SbClkSrcSel(0)
  sbDec.sb_sel := Mux(
    io.SbClkBypassEn,
    2.U,
    MuxLookup(io.SbClkDiv, 1.U(2.W))(Seq(1.U -> 0.U, 3.U -> 3.U))
  )
  sbDec.sbClkEn := io.SbClkEn
  sbDec.rst := !io.ClkTileRstb.asBool
  val sb = Mux(io.Raw.sbDiv.sel, io.Raw.sbDiv.pins, sbDec)
  sbDiv.io.PLL_sel := sb.PLL_sel
  sbDiv.io.sb_sel := sb.sb_sel
  sbDiv.io.sbClkEn := sb.sbClkEn
  sbDiv.io.rst := sb.rst
  io.SbClk := sbDiv.io.SbClk
}

// The clocking tile's macros, with the cells' module and pin names.

/** Pins shared by `pll8g_top` and `pll12g_top`: ref clock, digital loop reset
  * and settings, and the RDAC (zero turns the PLL off). `ClockingTile` drives
  * the reset from the enable, and the rest from registers.
  */
class PllIO extends Bundle {
  val clk_ref = Input(Clock())
  val reset = Input(Bool())
  val auto_en = Input(Bool())
  val kp = Input(UInt(16.W))
  val ki = Input(UInt(16.W))
  val code_init = Input(UInt(8.W))
  val code_byp = Input(UInt(20.W))
  val Dbias = Input(UInt(9.W))
  val code_full = Output(UInt(20.W))
  val code_int = Output(UInt(8.W))
  val clk_out = Output(Clock())
}

class Pll8gIO extends PllIO {
  val Dcoarse = Input(UInt(6.W))
  val Dcoarseb = Input(UInt(6.W))
}

// The 8 GHz PLL.
class Pll8g(params: Map[String, chisel3.experimental.Param] = Map.empty)(
    implicit includeDefaultModels: Boolean = false
) extends BlackBox(params)
    with HasBlackBoxResource {
  val io = IO(new Pll8gIO)
  override val desiredName = "pll8g_top"

  if (includeDefaultModels) {
    addResource("/vsrc/pll8g_top.v")
  }
}

// The 12 GHz PLL.
class Pll12g(params: Map[String, chisel3.experimental.Param] = Map.empty)(
    implicit includeDefaultModels: Boolean = false
) extends BlackBox(params)
    with HasBlackBoxResource {
  val io = IO(new PllIO)
  override val desiredName = "pll12g_top"

  if (includeDefaultModels) {
    addResource("/vsrc/pll12g_top.v")
  }
}

class MainClkSelCoreIO extends Bundle {
  val PLLclk_8G = Input(Clock())
  val PLLclk_12G = Input(Clock())
  val clk_bypass = Input(Clock())
  val mainClkSel = Input(UInt(2.W))
  val TxClkSel = Input(UInt(2.W))
  val TxClkQSel = Input(UInt(2.W))
  val TxClkQDiv2PhaseSel = Input(Bool())
  val TxClkQDiv2PhaseS2DSel = Input(Bool())
  val TxClkQDiv2PhaseS2DSel_B = Input(Bool())
  val TxClkQDiv4PhaseSel = Input(UInt(2.W))
  val TxClkQDiv4PhaseS2DSel = Input(Bool())
  val TxClkQDiv4PhaseS2DSel_B = Input(Bool())
  val TxClk = Output(Clock())
  val TxClkQ = Output(Clock())
}

// TX clock generator: the X2 multiplier, the UCIe main clock mux, and the
// main clock dividers, which make TxClk and TxClkQ. The cell has no reset.
class MainClkSelCore(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new MainClkSelCoreIO)
  override val desiredName = "main_clk_sel_core"

  if (includeDefaultModels) {
    addResource("/vsrc/main_clk_sel_core.v")
  }
}

class GlobalDelaylineIO extends Bundle {
  val Dctrl = Input(UInt(ClockingTile.phaseSelWidth.W))
  val Vin = Input(Clock())
  val Vout = Output(Clock())
}

// Global delay line on TxClkQ: one tap per set bit of `Dctrl`.
class GlobalDelayline(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new GlobalDelaylineIO)
  override val desiredName = "global_delayline_v6"

  if (includeDefaultModels) {
    addResource("/vsrc/global_delayline_v6.v")
  }
}

class GlobalDelaylineGateIO extends Bundle {
  val TxClk = Input(Clock())
  // TxClkQ after the global delay line.
  val TxClkQ = Input(Clock())
  val TxClk_out = Output(Clock())
  val TxClkQ_out = Output(Clock())
  val clkEn = Input(Bool())
  val clkGateEdgeSel = Input(Bool())
  // Active high, asynchronous.
  val rst = Input(Bool())
}

// The TX clock gate on both TX clocks, after the global delay line.
class GlobalDelaylineGate(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new GlobalDelaylineGateIO)
  override val desiredName = "global_delayline_gate"

  if (includeDefaultModels) {
    addResource("/vsrc/global_delayline_gate.v")
  }
}

class PhyTestDivCoreIO extends Bundle {
  // `PLL_sel` high picks PLL8.
  val PLLclk_8G = Input(Clock())
  val PLLclk_12G = Input(Clock())
  val PLL_sel = Input(Bool())
  val clk_bypass = Input(Clock())
  val sel = Input(UInt(3.W))
  val phyTestClkEn = Input(Bool())
  // Active high, asynchronous.
  val rst = Input(Bool())
  val PhyTestClk = Output(Clock())
}

// PHY test divider: PLL mux, dividers, ratio and bypass muxes, and gate.
class PhyTestDivCore(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new PhyTestDivCoreIO)
  override val desiredName = "phytest_div_core"

  if (includeDefaultModels) {
    addResource("/vsrc/phytest_div_core.v")
  }
}

class SbDivCoreIO extends Bundle {
  // `PLL_sel` high picks PLL8.
  val PLLclk_8G = Input(Clock())
  val PLLclk_12G = Input(Clock())
  val PLL_sel = Input(Bool())
  val clk_bypass = Input(Clock())
  val sb_sel = Input(UInt(2.W))
  val sbClkEn = Input(Bool())
  // Active high, asynchronous.
  val rst = Input(Bool())
  val SbClk = Output(Clock())
}

// TX sideband divider: PLL mux, dividers, the ratio and bypass mux, and gate.
class SbDivCore(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new SbDivCoreIO)
  override val desiredName = "sb_div_core"

  if (includeDefaultModels) {
    addResource("/vsrc/sb_div_core.v")
  }
}

class RstSyncIO extends Bundle {
  val clk = Input(Clock())
  val rstbAsync = Input(Bool())
  val rstbSync = Output(Bool())
}

class RstSync(implicit includeDefaultModels: Boolean = true)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new RstSyncIO)

  override val desiredName = "ucie_rst_sync"

  if (includeDefaultModels) {
    addResource("/vsrc/ucie_rst_sync.v")
  }
}

class Divider16IO extends Bundle {
  val CLK_Single = Input(Clock())
  // Active high, asynchronous.
  val RESET = Input(AsyncReset())
  val CLK16 = Output(Clock())
}

// The divide-by-16 on the TX clocks.
class Divider16Tx(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new Divider16IO)

  override val desiredName = "Divider16_TX"

  if (includeDefaultModels) {
    addResource("/vsrc/Divider16_TX.v")
  }
}

// The divide-by-16 on the RX clock.
class Divider16Rx(implicit includeDefaultModels: Boolean = false)
    extends BlackBox
    with HasBlackBoxResource {
  val io = IO(new Divider16IO)

  override val desiredName = "Divider16_RX"

  if (includeDefaultModels) {
    addResource("/vsrc/Divider16_RX.v")
  }
}

package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._
import chisel3.experimental.BundleLiterals._
import freechips.rocketchip.prci._
import org.chipsalliance.cde.config.Parameters
import freechips.rocketchip.regmapper.{RegField, RegWriteFn, RegFieldDesc}
import freechips.rocketchip.tilelink._
import freechips.rocketchip.diplomacy.{SimpleDevice, AddressSet}
import edu.berkeley.cs.uciedigital.phy.macros.clocking.{
  ClockingTile,
  PhyPsijIO,
  PllCfgIO,
  PsijPll,
  PsijRefDiv,
  PsijTracker,
  RstSync
}
import edu.berkeley.cs.uciedigital.phy.macros.{
  PhyZqCalIO,
  RxDataLane,
  ZqCalCfgIO
}
import edu.berkeley.cs.uciedigital.utils.Sync3

/** Clock source controls, on their own clock.
  *
  * These choose where the PHY's clocks come from, so they cannot run on one of
  * them: at power up nothing would run until they are set. They run on the chip
  * clock, which runs before any PHY clock. This is a separate block, not an
  * extra domain in another, because most registers belong on the clock of the
  * logic they control.
  *
  * The selects need no synchronizer: they settle during bring-up while the
  * clocks they steer are quiet.
  */
class UcieClkRegs(
    params: UcieTLParams,
    beatBytes: Int
)(implicit
    p: Parameters
) extends ClockSinkDomain(ClockSinkParameters()) {
  def toRegFieldRw[T <: Data](r: T, name: String): RegField = {
    RegField(
      r.getWidth,
      r.asUInt,
      RegWriteFn((valid, data) => {
        when(valid) {
          r := data.asTypeOf(r)
        }
        true.B
      }),
      Some(RegFieldDesc(name, ""))
    )
  }
  def toRegFieldR[T <: Data](r: T, name: String): RegField = {
    RegField.r(r.getWidth, r.asUInt, RegFieldDesc(name, ""))
  }
  val regionSize = 0x1000
  val device = new SimpleDevice("ucie_clk_control", Seq("ucbbar,ucie-clk"))
  val node = TLRegisterNode(
    Seq(AddressSet(params.address + UcieClkRegs.offset, regionSize - 1)),
    device,
    "reg/control",
    beatBytes = beatBytes
  )

  override lazy val module = new UcieClkRegsImpl
  class UcieClkRegsImpl extends Impl with ImplicitClock with ImplicitReset {
    // Every register here is on the chip clock with an asynchronous chip
    // reset. Most drive the clocking tile (PLL and X2 enables, gates, muxes,
    // dividers) or the UCIe reset, and must hold reset values as soon as chip
    // reset asserts, even before the chip clock runs. Otherwise a PLL enable
    // that powered up on burns power until the chip clock arrives. Chip reset
    // releases in step with the chip clock, so release is clean. The clock
    // meter counters are the exception; see below.
    override protected def implicitClock = clock
    override protected def implicitReset = reset.asAsyncReset

    val io = IO(new Bundle {
      val mainClkSel = Output(UInt(ClockingTile.mainClkSelWidth.W))
      val pll8En = Output(Bool())
      val pll12En = Output(Bool())
      // Each PLL's loop settings and RDAC code, and PLL8's coarse frequency
      // code; see `pll8Cfg`. Each PLL's loop state comes back for reading.
      val pll8Cfg = Output(new PllCfgIO)
      val pll12Cfg = Output(new PllCfgIO)
      val pll8Dcoarse = Output(UInt(ClockingTile.pllDcoarseWidth.W))
      val pll8CodeFull = Input(UInt(20.W))
      val pll8CodeInt = Input(UInt(8.W))
      val pll12CodeFull = Input(UInt(20.W))
      val pll12CodeInt = Input(UInt(8.W))
      val txClkDiv = Output(UInt(ClockingTile.txClkDivWidth.W))
      val txClkPhase = Output(UInt(ClockingTile.txClkPhaseWidth.W))
      val phyTestClkDiv = Output(UInt(ClockingTile.phyTestClkDivWidth.W))
      val phyTestClkSrcSel = Output(UInt(ClockingTile.phyTestClkSrcSelWidth.W))
      val phyTestClkBypassEn = Output(Bool())
      val sbClkDiv = Output(UInt(ClockingTile.sbClkDivWidth.W))
      val sbClkSrcSel = Output(UInt(ClockingTile.sbClkSrcSelWidth.W))
      val sbClkBypassEn = Output(Bool())
      val rxClkFromTxQ = Output(Bool())
      val clkPhaseSel = Output(UInt(ClockingTile.phaseSelWidth.W))
      val clkEn = Output(Bool())
      val clkGateEdgeSel = Output(Bool())
      val rxClkEn = Output(Bool())
      val phyTestClkEn = Output(Bool())
      val sbClkEn = Output(Bool())
      // Divider resets, one per direction. See `txDividerRst`.
      val txDividerRstb = Output(AsyncReset())
      val rxDividerRstb = Output(AsyncReset())
      // The TX clock generator's two dividers alone. See `cfgTxClkGenRst`.
      val txClkGenRstb = Output(AsyncReset())
      // The clocking tile's PHY test and sideband dividers and TX clock gate.
      val clkTileRstb = Output(AsyncReset())
      // The rate link training has negotiated, from the UCIe controller. It is
      // produced on the TX sideband clock, which this block does not run on.
      val freqSel = Input(UInt(4.W))
      // MBINIT.REPAIRCLK's clock-detect request from the UCIe controller, on
      // the TX sideband clock too: the RX on this die's TX clock while high.
      // Answered on `rxClkFromTxQAck` once the switch has settled; see
      // `repairState`.
      val rxClkFromTxQReq = Input(Bool())
      val rxClkFromTxQAck = Output(Bool())
      // The controller owns the lanes, from a flop on the PHY test clock. The
      // request counts only then: until the controller's own reset has run,
      // its flops hold anything.
      val rxClkFromTxQAllowed = Input(Bool())
      // Per-PLL lock out of the clocking tile: PLL8 in bit 0, PLL12 in bit 1.
      val pllLock = Input(UInt(2.W))
      // The UCIe reset: holds the rest of the UCIe block in reset. See
      // `ucieRstReq`.
      val ucieRst = Output(Bool())
      // Clock status for the UCIe controller, on the chip clock: clocks up,
      // and the rate that status is for. See `clksReady`.
      val clksReady = Output(Bool())
      val clksReadyFreqSel = Output(UInt(4.W))
      // The clocks the meters below count, in `UcieClkRegs.meteredClocks`
      // order.
      val meterClocks =
        Input(Vec(UcieClkRegs.meteredClocks.length, Clock()))
      // The PHY's PSIJ tracker and trainer PLL.
      val psij = Flipped(new PhyPsijIO)
      // The termination the UCIe controller gives a lane it terminates: the
      // rate table's code for the rate training settled on, in place of every
      // leg, while `rxTermFromRateTable` is set. See `PhySignalTranslation`.
      val rxTermFromRateTable = Output(Bool())
      val rxTermCode = Output(UInt(RxDataLane.TerminationBits.W))
      // The PHY's ZQ calibration controller, on this block's clock.
      val zqCal = Flipped(new PhyZqCalIO)
    })

    // Reset values describe a part that has been told nothing:
    // - PHY test and TX sideband clocks on their bypass pins and running.
    // - UCIe main clock on the analog bypass pin.
    // - No PLL or X2 multiplier running, no division, no phase.
    // - Main clock and recovered RX forwarded clock both off.
    // A testbench can run this from its own clocks with two register writes,
    // `clkEn` and `rxClkEn`. Every test here starts that way. The PHY test
    // divider is preset to /8, 1 GHz off PLL8.
    //
    // The clocks reset off, and software releases the UCIe reset before
    // turning either on. So every TX and RX divider leaves reset with no
    // clock present, and they start in a fixed phase with each other without
    // a restart.
    val (
      mainClkSel,
      pll8En,
      pll12En,
      txClkDiv,
      txClkPhase,
      phyTestClkDiv,
      phyTestClkBypassEn,
      clkPhaseSel,
      clkEn,
      rxClkEn
    ) =
      (
        RegInit(3.U(ClockingTile.mainClkSelWidth.W)),
        RegInit(false.B),
        RegInit(false.B),
        RegInit(0.U(ClockingTile.txClkDivWidth.W)),
        RegInit(0.U(ClockingTile.txClkPhaseWidth.W)),
        RegInit(4.U(ClockingTile.phyTestClkDivWidth.W)),
        RegInit(true.B),
        RegInit(UcieClkRegs.maxPhaseSel.U(ClockingTile.phaseSelWidth.W)),
        RegInit(false.B),
        RegInit(false.B)
      )

    // Translation table: what to program for each rate the controller can
    // negotiate. Software fills it during bringup. The PHY's clocking is not
    // fixed: a part may use its PLLs or a bypass pin, and which PLL serves
    // which rate depends on the board and bringup, not the RTL.
    val rateCfg = RegInit(
      VecInit(
        Seq.fill(UcieClkRegs.rateCfgs)(0.U.asTypeOf(new ClkRateCfgIO))
      )
    )
    // Low: the direct registers control the clocking, as a testbench or
    // bringup script uses by hand. High: the table controls it, indexed by the
    // rate training settled on. The entry is applied automatically whenever
    // training moves to a new rate; see `autoApply`.
    val freqSelAutoEn = RegInit(false.B)
    // With the table in charge, high has each entry carry the forwarded
    // clock's phase too (`txClkPhase`, `clkPhaseSel`, `clkGateEdgeSel`). Low,
    // out of reset, the table moves only the rate and the phase stays with the
    // direct registers, as PhyTest sets it, so an entry written without a
    // phase changes nothing it did not before.
    val clkPhaseFromTable = RegInit(false.B)
    val phaseFromTable = freqSelAutoEn && clkPhaseFromTable

    // MBINIT.REPAIRCLK's own forwarded clock phase, for the clock-detect
    // switch below. There the RX samples the partner's clock on this die's
    // TX quadrature clock, so this phase places those samples, and the data
    // phase would leave them wherever the two dies' offset puts them. Off
    // out of reset. `repairPhaseLive` is the copy the switch took, so a write
    // mid-switch changes nothing until the next one.
    val repairClkPhase = RegInit(UcieClkRegs.repairClkPhaseReset)
    val repairPhaseLive = RegInit(UcieClkRegs.repairClkPhaseReset)
    // The tile runs `repairPhaseLive`, and the TX gate is held shut to move it
    val repairPhaseOn = RegInit(false.B)
    val repairTxGating = RegInit(false.B)

    // `freqSel` crosses from the sideband clock. It changes only in SPEEDIDLE
    // and is then held, so a word crossing is sound. The bits can skew for a
    // cycle while it settles, and the table is read only after it stops. On
    // the implicit asynchronous reset, as every register here.
    val freqSelSync = Sync3.word(io.freqSel)
    val selected = rateCfg(freqSelSync(2, 0))

    // Lock crosses from the tile's own timing rather than any clock here. Each
    // bit is an independent level that settles once per wake-up, so a per-bit
    // synchronizer is the whole crossing.
    val pllLockSync = Sync3.word(io.pllLock)

    // CLOCK METERS
    //
    // Cycles each PHY clock ran in the last `UcieClkRegs.meterWindowCycles`
    // chip clock cycles. This block always answers, so software can check
    // here whether a clock runs and at what rate. A nonzero `clkMeterPhyTest`
    // means a PhyTest register access will not hang. `clkMeterRxDiv` shows
    // whether the partner's forwarded clock is arriving.
    //
    // Each clock runs its own counter, and its Gray code crosses into this
    // domain, so every sample is a value the counter held. The counters reset
    // only on the chip reset, so they keep counting through the UCIe and
    // datapath resets. The chip reset reaches each counter through a
    // synchronizer on that counter's clock, like every UCIe domain's reset.
    // It asserts at once (so a stopped counter still clears) and releases on
    // the counter's clock (so all bits leave reset on the same edge).
    def grayToBinary(g: UInt): UInt =
      VecInit((0 until g.getWidth).map(i => g(g.getWidth - 1, i).xorR)).asUInt
    val meterWindow = RegInit(0.U(log2Ceil(UcieClkRegs.meterWindowCycles).W))
    meterWindow := meterWindow + 1.U
    val clkMeters =
      io.meterClocks.zip(UcieClkRegs.meteredClocks).map { case (clk, name) =>
        val counterRstSync = Module(new RstSync()(params.includeDefaultModels))
        counterRstSync.suggestName(s"meterRstSync$name")
        counterRstSync.io.clk := clk
        counterRstSync.io.rstbAsync := !reset.asBool
        val counterRst = (!counterRstSync.io.rstbSync).asAsyncReset
        val gray = withClockAndReset(clk, counterRst) {
          val count = RegInit(0.U(UcieClkRegs.meterWidth.W))
          count := count + 1.U
          val gray = RegInit(0.U(UcieClkRegs.meterWidth.W))
          gray := count ^ (count >> 1)
          gray
        }
        val now = grayToBinary(
          freechips.rocketchip.util.SynchronizerShiftReg(gray, 2)
        )
        val last = RegInit(0.U(UcieClkRegs.meterWidth.W))
        val rate = RegInit(0.U(UcieClkRegs.meterWidth.W))
        when(meterWindow === 0.U) {
          rate := now - last
          last := now
        }
        rate
      }

    // Two more selects, held like the rest.
    val (sbClkDiv, sbClkBypassEn, rxClkFromTxQ) =
      (
        RegInit(2.U(ClockingTile.sbClkDivWidth.W)),
        RegInit(true.B),
        RegInit(false.B)
      )
    // What the PHY test and TX sideband dividers each divide (0 PLL8, 1
    // PLL12), held like the rest. Both reset to PLL8, which has no effect
    // until a clock leaves its bypass pin.
    val (phyTestClkSrcSel, sbClkSrcSel) =
      (
        RegInit(0.U(ClockingTile.phyTestClkSrcSelWidth.W)),
        RegInit(0.U(ClockingTile.sbClkSrcSelWidth.W))
      )

    // Which tap of the TX clock gate's data clock chain the TX quadrature
    // clock's flops use; see the tile's `ClkGateEdgeSel`. The right tap
    // depends on the lag from the delay code and coarse phase, so every apply
    // (phase-only included) moves it with them, but writing it starts none.
    // Written before the delay code or phase, it moves in the same apply, so
    // the gate never shuts or opens on one tap at a lag meant for the other.
    // Resets low: the tap that changes as the data clock rises.
    val clkGateEdgeSel = RegInit(false.B)

    // Each PLL's digital loop settings and RDAC code, and PLL8's coarse
    // frequency code. Applied, like the PLL enables, so settings and enable
    // can move together. They reset to the nominal settings in
    // `ClockingTile`. A change under a running PLL can unlock it while
    // the clocks it feeds keep running, so change them with the PLL off.
    val pll8Cfg = RegInit(ClockingTile.pllCfgReset(ClockingTile.pll8Settings))
    val pll12Cfg =
      RegInit(ClockingTile.pllCfgReset(ClockingTile.pll12Settings))
    val pll8Dcoarse = RegInit(
      ClockingTile.pll8Settings.dcoarse.U(ClockingTile.pllDcoarseWidth.W)
    )

    // Software enables for the PHY test and TX sideband clock gates, after
    // each bypass mux. On at reset: the register blocks behind the UCIe reset
    // run on these clocks, which must run for that reset to release.
    //
    // `gatePhyTestOnApply`/`gateSbOnApply`: when on, an apply shuts that
    // clock's gate during the switch only if it changes what the clock
    // depends on (bypass select, or PLL select or ratio while on the
    // divider). A table rate change changes neither clock, so it does not
    // stop the UCIe controller. When off, the apply leaves the gate to
    // software.
    val (phyTestClkEn, sbClkEn, gatePhyTestOnApply, gateSbOnApply) =
      (RegInit(true.B), RegInit(true.B), RegInit(true.B), RegInit(true.B))

    // Manual mode, for sequencing the clocking by hand (e.g. after tapeout, or
    // to work around an FSM bug).
    //
    // Low (default): FSM mode, as described here. The apply sequencer moves
    // the applied fields under a gate, `freqSelAutoEn` hands control to the
    // rate table, and the sequencer tells the controller when its clocks are
    // ready.
    //
    // High: every output follows its own register only and takes effect when
    // written (applied fields, PLL enables, three gate enables). The table and
    // sequencer are idle, and the `manualClks*` registers drive the
    // controller's clock handshake. Clean sequencing is up to software. The
    // divider resets and the UCIe reset behave the same in both modes.
    //
    // Switching mode moves no output. On entry, each register loads its
    // output's current value (e.g. applied fields from their live copies),
    // which software then reads back. In manual mode the live copies follow
    // the registers. On exit the FSM continues from there, and with
    // `freqSelAutoEn` set the rate table applies.
    //
    // `manual` lags `manualReq` by a cycle. The registers load in that cycle,
    // so the outputs switch to registers already holding their values.
    val manualReq = RegInit(false.B)
    val manual = RegNext(manualReq, false.B)
    val enteringManual = manualReq && !manual
    val (manualClksReady, manualClksReadyFreqSel) =
      (RegInit(false.B), RegInit(0.U(4.W)))

    // The copy the tile runs on. The registers above hold what software
    // wrote. Nothing reaches the tile until an apply moves it here, which
    // happens only while the TX clock is gated.
    //
    // Resets to match the shadow registers: analog bypass pin, no PLL. Zero
    // would select PLL8 with that PLL off, a dead UCIe main clock that the
    // PHY test clock domain (on its own bypass pin) would not notice.
    //
    // An entry's termination code is not a clock setting: the live copy
    // holds 0 there, and no apply compares or moves it.
    val live = RegInit(
      (new ClkRateCfgIO).Lit(
        _.rxTermCode -> 0.U,
        _.txClkPhase -> 0.U,
        _.delayTaps -> ClockingTile.phaseSelWidth.U,
        _.clkGateEdgeSel -> false.B,
        _.mainClkSel -> 3.U,
        _.txClkDiv -> 0.U,
        _.pll8En -> false.B,
        _.pll12En -> false.B
      )
    )
    // The PHY test and TX sideband divisions are not in the rate table, so they
    // have live copies of their own, reset to what the shadow registers say.
    val livePhyTestDiv = RegInit(4.U(ClockingTile.phyTestClkDivWidth.W))
    val liveSbDiv = RegInit(2.U(ClockingTile.sbClkDivWidth.W))
    val liveSbBypass = RegInit(true.B)
    val livePhyTestBypass = RegInit(true.B)
    val liveSbSrc = RegInit(0.U(ClockingTile.sbClkSrcSelWidth.W))
    val livePhyTestSrc = RegInit(0.U(ClockingTile.phyTestClkSrcSelWidth.W))
    // So do the TX quadrature clock's coarse phase and the global delay line,
    // which are training results rather than properties of a rate, and the TX
    // gate's edge select that goes with them.
    val liveTxClkPhase = RegInit(0.U(ClockingTile.txClkPhaseWidth.W))
    val liveClkPhaseSel =
      RegInit(UcieClkRegs.maxPhaseSel.U(ClockingTile.phaseSelWidth.W))
    val liveClkGateEdgeSel = RegInit(false.B)
    // And each PLL's loop settings, applied with its enable.
    val livePll8Cfg =
      RegInit(ClockingTile.pllCfgReset(ClockingTile.pll8Settings))
    val livePll12Cfg =
      RegInit(ClockingTile.pllCfgReset(ClockingTile.pll12Settings))
    val livePll8Dcoarse = RegInit(
      ClockingTile.pll8Settings.dcoarse.U(ClockingTile.pllDcoarseWidth.W)
    )

    // The table entry an apply copies: the one for `freqSel` as the apply
    // started, when it had settled. `freqSel` read at the copy, 32 cycles
    // later, could be mid-change. While idle it is the entry an apply would
    // start on, so the gates an apply shuts as it starts are for the rate it
    // moves to, not the last apply's.
    val applyRate = RegInit(0.U(3.W))
    val applyState = RegInit(ClkApplyState.idle)
    val applyEntry = rateCfg(
      Mux(applyState === ClkApplyState.idle, freqSelSync(2, 0), applyRate)
    )
    val pending = Wire(new ClkRateCfgIO)
    pending.mainClkSel := Mux(freqSelAutoEn, applyEntry.mainClkSel, mainClkSel)
    pending.txClkDiv := Mux(freqSelAutoEn, applyEntry.txClkDiv, txClkDiv)
    pending.pll8En := Mux(freqSelAutoEn, applyEntry.pll8En, pll8En)
    pending.pll12En := Mux(freqSelAutoEn, applyEntry.pll12En, pll12En)
    // The phase too: the entry's with the table in charge of it, else the
    // direct registers (the delay line as a tap count, as the table keeps it)
    pending.txClkPhase := Mux(phaseFromTable, applyEntry.txClkPhase, txClkPhase)
    pending.delayTaps :=
      Mux(phaseFromTable, applyEntry.delayTaps, PopCount(clkPhaseSel))
    pending.clkGateEdgeSel :=
      Mux(phaseFromTable, applyEntry.clkGateEdgeSel, clkGateEdgeSel)
    pending.rxTermCode := 0.U

    // Which lock the gate waits on. The tile reports each PLL's lock raw, so
    // the selection is decoded here, with every selector listed. Then a macro
    // that leaves an unselected PLL's pin undriven (or has none on the bypass
    // path) cannot feed a stale value or an X into the wait. Selector 2 (PLL8
    // X2 clock) has no lock and is ready once PLL8 is. Selector 3 (analog
    // bypass pin) has no lock and counts as ready. Ready is also the default,
    // so a selector added to the tile later fails safe instead of indexing
    // past the lock vector.
    val mainClkLocked = MuxLookup(live.mainClkSel, true.B)(
      Seq(
        0.U -> pllLockSync(0),
        1.U -> pllLockSync(1),
        2.U -> pllLockSync(0)
      )
    )

    // What ends the gate once the new configuration is in, and the delay the
    // `delay` source counts out.
    val ungateSrc = RegInit(ClkUngateSrc.pllLock)
    val ungateDelay = RegInit(
      UcieClkRegs.defaultUngateDelay.U(UcieClkRegs.ungateDelayWidth.W)
    )
    // Chip clock cycles the gates stay shut before the configuration moves,
    // and again after they open.
    val gateDwell = RegInit(
      UcieClkRegs.defaultGateDwell.U(UcieClkRegs.ungateDelayWidth.W)
    )
    // Write to release the gate by hand. Works for any source, so software
    // can recover from a condition that never arrives (a PLL that will not
    // lock, a delay set too long) without a hidden timeout in the sequencer.
    // The sequencer clears it once acted on.
    val ungateReq = RegInit(false.B)

    // The UCIe reset. Resets the UCIe block (PHY, PhyTest, the controller, the
    // queue ends and `UcieTLRegs`) but not this register file, which runs on
    // the chip clock and chip reset. Configure the clocking here, then
    // restart everything else on it. `UcieTLRegs` is reset too, so set that
    // block up after this.
    //
    // It is the only reset the UCIe clock domains take; the chip reset stops
    // here. It resets asserted, so the block stays in reset until software
    // sets up the clocking and releases it. Until then the PhyTest and
    // controller register blocks do not answer.
    //
    // Bringup only. An access in flight to `UcieTLRegs`, or mainband traffic,
    // is in this reset's domain and behind the same crossbar, and a response
    // lost to the reset hangs it. `setup_ucie` asserts this first, with both
    // quiet.
    //
    // Set asynchronously by the chip reset, since the UCIe clocks may run
    // before the chip clock and would otherwise start in their power-up state.
    val ucieRstReq = RegInit(true.B)
    io.ucieRst := ucieRstReq

    // Resets one direction's clock dividers: the global one in the PHY and
    // one in each tile, including PhyTest's lanes. A level, not a strobe:
    // assert and release it while that direction's clock is stopped (`clkEn`
    // low for TX, `rxClkEn` low for RX), then turn the clock back on. Every
    // divider then restarts on a common edge.
    //
    // At /2 and /4 this and `ucieRst` also stop TxClk, through
    // `txClkGenRstb`, which freezes the TX gate's synchronizer. So the TX gate
    // must have shut before either is asserted: `clkEn` low for at least
    // `gateDwell`. The generated `reset_dividers` and `reset_ucie` wait for it.
    //
    // These reach the dividers as asynchronous resets, so release is clean
    // only with the divided clocks stopped. They live here on the chip clock,
    // not with the lane controls, so they stay writable while the UCIe main
    // clock and every PHY clock divided from it are stopped. `ucieRst` holds
    // them too, so restarting the block restarts its dividers. Each comes
    // straight off a flop, so the async reset never sees a glitch from an OR
    // of changing inputs.
    val txDividerRst = RegInit(false.B)
    val rxDividerRst = RegInit(false.B)
    io.txDividerRstb :=
      RegNext(!(ucieRstReq || txDividerRst), false.B).asAsyncReset
    // The clock-detect switch below holds the RX dividers too, with the RX
    // clock gated, so a `repairDivRst` that is not yet declared is referenced
    // through a wire.
    val repairDivRstWire = Wire(Bool())
    io.rxDividerRstb :=
      RegNext(
        !(ucieRstReq || rxDividerRst || repairDivRstWire),
        false.B
      ).asAsyncReset

    // Applying a configuration: gate, switch under the gate, ungate. A mux,
    // divider or delay code changed under a running clock glitches the
    // domains behind it. The TX clock gate follows the global delay line and
    // every TX mux and divider, so it covers the TX data and TX quadrature
    // clocks; every apply shuts it. The PHY test and TX sideband clocks have
    // their own gates after their PLL dividers, shut only when an apply
    // changes something under them; see `gatePhyTestOnApply`.
    //
    // With `phaseAutoApply` set, in FSM mode, writing the TX quadrature coarse
    // phase or the global delay line with a value the tile does not run
    // starts an apply by itself. It shuts only the TX gate, moves only those
    // two and `clkGateEdgeSel`, and skips the ungate wait, since no PLL
    // changed. In manual mode they drive their pins directly, like every
    // other field.
    val applyReq = RegInit(false.B)
    val applyBusy = RegInit(false.B)
    // Whether the apply under way is a whole one, as opposed to a phase alone.
    val applyFull = RegInit(false.B)
    val applyCount = RegInit(0.U(UcieClkRegs.ungateDelayWidth.W))
    // `>=` rather than `===`, so that a dwell shortened mid-wait still ends
    // it. A dwell of zero acts as one.
    val gateDwellDone = applyCount +& 1.U >= gateDwell
    val cfgGate = RegInit(false.B)
    val cfgGatePhyTest = RegInit(false.B)
    val cfgGateSb = RegInit(false.B)

    // Meant to hold the main clock dividers (which make the TX clocks from the
    // main clock) in reset during the switch, so they restart together at the
    // requested phase. `main_clk_sel_core` has no reset, so it reaches
    // nothing: the dividers run whenever the main clock does, and TxClkQ's
    // lead is the requested phase give or take whole main clock periods. The
    // lane dividers, past the gate, are not reset and keep their count across
    // an apply.
    //
    // Also asserted by `txDividerRstb`'s sources (software's divider reset
    // and the UCIe reset), so these two restart with the rest.
    val cfgTxClkGenRst = RegInit(false.B)
    io.txClkGenRstb := RegNext(
      !(ucieRstReq || txDividerRst || cfgTxClkGenRst),
      false.B
    ).asAsyncReset

    // Resets the clocking tile's PHY test and sideband dividers and the TX
    // clock gate: held with the chip reset, released one chip clock after it.
    io.clkTileRstb := RegNext(true.B, false.B).asAsyncReset

    // High: writing the coarse phase or the delay code starts an apply by
    // itself (see above). Low (reset): they are applied fields like the rest
    // and wait for `clkCfgApply`.
    val phaseAutoApply = RegInit(false.B)

    // A coarse phase or delay code written that the tile does not run yet.
    val phaseChanges = txClkPhase =/= liveTxClkPhase ||
      clkPhaseSel =/= liveClkPhaseSel

    // What an apply changes in each PLL: its enable, or a setting it runs on.
    val pllEnables = Seq(live.pll8En, live.pll12En)
    val pllChanges = Seq(
      pending.pll8En =/= live.pll8En ||
        pll8Cfg.asUInt =/= livePll8Cfg.asUInt ||
        pll8Dcoarse =/= livePll8Dcoarse,
      pending.pll12En =/= live.pll12En ||
        pll12Cfg.asUInt =/= livePll12Cfg.asUInt
    )
    // Whether a clock on `bypass` and `src` divides PLL `i`.
    def divides(bypass: Bool, src: UInt, i: Int): Bool =
      !bypass && src === i.U

    // What an apply changes under the PHY test and TX sideband clocks: the
    // bypass select, the PLL select or ratio while the clock stays on its
    // divider, or the PLL it divides. On the bypass pin, the rest are behind
    // the mux and do nothing.
    def pllUnder(bypass: Bool, src: UInt): Bool =
      (0 until 2)
        .map(i => divides(bypass, src, i) && pllChanges(i))
        .reduce(_ || _)
    val phyTestChanges = phyTestClkBypassEn =/= livePhyTestBypass ||
      (!phyTestClkBypassEn && (phyTestClkSrcSel =/= livePhyTestSrc ||
        phyTestClkDiv =/= livePhyTestDiv)) ||
      pllUnder(livePhyTestBypass, livePhyTestSrc)
    val sbChanges = sbClkBypassEn =/= liveSbBypass ||
      (!sbClkBypassEn && (sbClkSrcSel =/= liveSbSrc || sbClkDiv =/= liveSbDiv)) ||
      pllUnder(liveSbBypass, liveSbSrc)
    // Whether an apply may move those fields now: their gate is shut, software
    // runs that gate, or they change nothing.
    val phyTestSafe = cfgGatePhyTest || !gatePhyTestOnApply || !phyTestChanges
    val sbSafe = cfgGateSb || !gateSbOnApply || !sbChanges

    // A PHY test or TX sideband clock reopened onto its divider must also
    // wait for the PLL it divides, which this apply may have just turned on.
    // A PLL that is off counts as ready: its clock's gate stays shut (see
    // `phyTestPllOff`), so nothing waits on it.
    def srcLocked(src: UInt): Bool = Mux(
      src(0),
      !pllEnables(1) || pllLockSync(1),
      !pllEnables(0) || pllLockSync(0)
    )
    val phyTestLocked = !cfgGatePhyTest || livePhyTestBypass ||
      srcLocked(livePhyTestSrc)
    val sbLocked = !cfgGateSb || liveSbBypass || srcLocked(liveSbSrc)

    // `>=` rather than `===` so that a delay shortened mid-wait still ends it,
    // and a delay of zero releases the gate the cycle it is reached.
    val ungateOk = ungateReq || MuxLookup(ungateSrc, false.B)(
      Seq(
        ClkUngateSrc.pllLock -> (mainClkLocked && phyTestLocked && sbLocked),
        ClkUngateSrc.delay -> (applyCount >= ungateDelay)
      )
    )

    // After an apply changes the settings of a PLL that stays on, its lock
    // can take a while to drop, if the change upsets it at all. So the wait
    // doesn't end in its first `gateDwell` cycles, and a lock lost in them
    // holds the gates until it returns.
    val pllSettling = RegInit(false.B)
    val pllHolding = applyState === ClkApplyState.ungateWait &&
      !gateDwellDone && pllSettling

    // Whether the tile is running the table's entry for the rate training has
    // settled on: its phase too, unless the phase is the direct registers'.
    val liveIsSelected = {
      val rate = Seq[ClkRateCfgIO => Data](
        _.mainClkSel,
        _.txClkDiv,
        _.pll8En,
        _.pll12En
      )
      val phase = Seq[ClkRateCfgIO => Data](
        _.txClkPhase,
        _.delayTaps,
        _.clkGateEdgeSel
      )
      // Not clocking, so not compared: writing an entry's termination code
      // must never start an apply.
      val notClocking = Seq[ClkRateCfgIO => Data](_.rxTermCode)
      def same(fs: Seq[ClkRateCfgIO => Data]): Bool =
        fs.map(f => f(live).asUInt === f(selected).asUInt).reduce(_ && _)
      require(
        (rate ++ phase ++ notClocking).map(_(live).getWidth).sum ==
          live.getWidth,
        "every ClkRateCfgIO field must be compared, or listed in " +
          "`notClocking` as deliberately left out"
      )
      same(rate) && (!phaseFromTable || same(phase))
    }

    // With the table in charge, the sequencer applies a new rate without
    // software. It starts whenever the live configuration differs from the
    // table's entry for the current rate (after a training rate change,
    // turning `freqSelAutoEn` on, or rewriting the entry in use). `freqSel`
    // crosses as a multi-bit level, so it must first hold steady for a few
    // cycles, or a bit arriving a cycle late could apply the wrong entry.
    val freqSelSettled = {
      val last = RegNext(freqSelSync, 0.U)
      val held = RegInit(0.U(log2Ceil(UcieClkRegs.freqSelSettleCycles + 1).W))
      when(freqSelSync =/= last) {
        held := 0.U
      }.elsewhen(held =/= UcieClkRegs.freqSelSettleCycles.U) {
        held := held + 1.U
      }
      // `held` clears only on the edge after a change, so the change itself
      // must also hold it off
      held === UcieClkRegs.freqSelSettleCycles.U && freqSelSync === last
    }
    val autoApply = freqSelAutoEn && freqSelSettled && !liveIsSelected

    // Manual mode, from the request on: the sequencer is idle with its gates
    // open and nothing pending, and an apply written meanwhile is dropped.
    when(manualReq || manual) {
      applyState := ClkApplyState.idle
      applyBusy := false.B
      applyFull := false.B
      applyReq := false.B
      ungateReq := false.B
      cfgGate := false.B
      cfgGatePhyTest := false.B
      cfgGateSb := false.B
      cfgTxClkGenRst := false.B
      applyCount := 0.U
      pllSettling := false.B
    }.otherwise {
      switch(applyState) {
        is(ClkApplyState.idle) {
          // With the table in charge, a requested apply also waits for
          // `freqSel` to settle, so the entry it latches is a real one.
          when(
            (applyReq && (!freqSelAutoEn || freqSelSettled)) || autoApply
          ) {
            applyBusy := true.B
            applyFull := true.B
            applyRate := freqSelSync(2, 0)
            cfgGate := true.B
            cfgGatePhyTest := gatePhyTestOnApply && phyTestChanges
            cfgGateSb := gateSbOnApply && sbChanges
            // A release written before this apply must not end its wait.
            ungateReq := false.B
            applyCount := 0.U
            applyState := ClkApplyState.gateIn
          }.elsewhen(phaseAutoApply && phaseChanges) {
            applyBusy := true.B
            applyFull := false.B
            cfgGate := true.B
            applyCount := 0.U
            applyState := ClkApplyState.gateIn
          }
        }
        is(ClkApplyState.gateIn) {
          // Long enough for the gate to have taken on the slowest clock the
          // tile can produce before anything moves.
          applyCount := applyCount + 1.U
          when(gateDwellDone) {
            // The phase goes with the entry when the table is in charge of it
            // and this is a whole apply. The direct registers take it too, so
            // a read shows what runs and `clkPhaseAutoApply` sees no change
            // to chase. The live entry's phase fields follow every apply, so
            // a phase moved by hand under the table reads as not the table's
            // and the entry applies again, unless the phase is left to the
            // direct registers (`clkPhaseFromTable` low).
            val tableFull = applyFull && phaseFromTable
            val newTxClkPhase =
              Mux(tableFull, applyEntry.txClkPhase, txClkPhase)
            val newClkPhaseSel = Mux(
              tableFull,
              UcieClkRegs.thermometer(applyEntry.delayTaps),
              clkPhaseSel
            )
            val newClkGateEdgeSel =
              Mux(tableFull, applyEntry.clkGateEdgeSel, clkGateEdgeSel)
            liveTxClkPhase := newTxClkPhase
            liveClkPhaseSel := newClkPhaseSel
            liveClkGateEdgeSel := newClkGateEdgeSel
            live.txClkPhase := newTxClkPhase
            live.delayTaps := PopCount(newClkPhaseSel)
            live.clkGateEdgeSel := newClkGateEdgeSel
            when(tableFull) {
              txClkPhase := newTxClkPhase
              clkPhaseSel := newClkPhaseSel
              clkGateEdgeSel := newClkGateEdgeSel
            }
            when(applyFull) {
              // Taken now, so a request written from here on runs again
              // after this apply, with the shadows as they are then. So does
              // a PHY test or sideband field written after this apply chose
              // which gates to shut: copied now, it would switch that clock
              // with its gate open.
              applyReq := !(phyTestSafe && sbSafe)
              // A PLL under a PHY test or sideband clock whose gate is open
              // can't move either. Then nothing in the rate or the PLLs
              // moves, so the main clock doesn't land on a PLL left behind,
              // and the apply that follows moves it all.
              val pllSafe = (0 until 2)
                .map(i =>
                  (phyTestSafe ||
                    !divides(livePhyTestBypass, livePhyTestSrc, i)) &&
                    (sbSafe || !divides(liveSbBypass, liveSbSrc, i))
                )
                .reduce(_ && _)
              when(pllSafe) {
                live := pending
                livePll8Cfg := pll8Cfg
                livePll12Cfg := pll12Cfg
                livePll8Dcoarse := pll8Dcoarse
                pllSettling := (live.pll8En && pending.pll8En &&
                  (pll8Cfg.asUInt =/= livePll8Cfg.asUInt ||
                    pll8Dcoarse =/= livePll8Dcoarse)) ||
                  (live.pll12En && pending.pll12En &&
                    pll12Cfg.asUInt =/= livePll12Cfg.asUInt)
              }
              when(phyTestSafe) {
                livePhyTestDiv := phyTestClkDiv
                livePhyTestBypass := phyTestClkBypassEn
                livePhyTestSrc := phyTestClkSrcSel
              }
              when(sbSafe) {
                liveSbDiv := sbClkDiv
                liveSbBypass := sbClkBypassEn
                liveSbSrc := sbClkSrcSel
              }
            }
            // Whenever this apply can have upset the main clock dividers: a new
            // source or ratio, or a new coarse phase. A delay code alone is
            // past them.
            cfgTxClkGenRst := applyFull || txClkPhase =/= liveTxClkPhase
            applyCount := 0.U
            applyState := ClkApplyState.ungateWait
          }
        }
        is(ClkApplyState.ungateWait) {
          // A phase alone has no new source to wait out.
          applyCount := applyCount + 1.U
          when(!applyFull || (ungateOk && !pllHolding)) {
            when(applyFull) {
              ungateReq := false.B
            }
            pllSettling := false.B
            cfgTxClkGenRst := false.B
            applyCount := 0.U
            applyState := ClkApplyState.rstOut
          }
        }
        is(ClkApplyState.rstOut) {
          // The main clock dividers' reset released before the gate opens on
          // them.
          applyCount := applyCount + 1.U
          when(applyCount === (UcieClkRegs.clkGenRstDwell - 1).U) {
            cfgGate := false.B
            cfgGatePhyTest := false.B
            cfgGateSb := false.B
            applyCount := 0.U
            applyState := ClkApplyState.gateOut
          }
        }
        is(ClkApplyState.gateOut) {
          // The same dwell on the way out, so the clocks are back before
          // software is told the apply is done.
          applyCount := applyCount + 1.U
          when(gateDwellDone) {
            applyBusy := false.B
            applyState := ClkApplyState.idle
          }
        }
      }
    }

    // What `clkCfgBusy` reads: an apply under way, or a request or phase
    // written that one is about to carry, so a read straight after the write
    // already sees it.
    val busyObserved = applyBusy ||
      (!manual && (applyReq || (phaseAutoApply && phaseChanges)))

    // Stands in for a PHY PLL lock to the UCIe controller. An apply sets it
    // when it ungates, by the `clkCfgUngateSrc` condition, and it holds from
    // then on: no apply in progress and, with the PLL source, that PLL still
    // locked. The delay and software sources are for an untrusted or unwired
    // lock, so for those a finished apply is enough.
    //
    // With the rate table in charge, it also waits until the live
    // configuration is the table's entry for the rate training asked for
    // (`autoApply`), so a rate change holds training until its apply ends.
    // The rate goes out with it, so the controller can tell this reply from
    // one about the previous rate.
    //
    // A phase-only apply leaves it set: rate and lock do not change, and the
    // TX gate shuts briefly, as when software drops `clkEn`.
    val clksStable = !(applyBusy && applyFull) &&
      (ungateSrc =/= ClkUngateSrc.pllLock || mainClkLocked)
    val rateLive = !freqSelAutoEn || liveIsSelected
    val (fsmClksReady, fsmClksReadyFreqSel) =
      (
        RegNext(clksStable && rateLive, false.B),
        RegNext(freqSelSync, 0.U)
      )

    // Each output's FSM-mode value. The gates are software's enable, shut
    // while an apply holds them. The PLL enables are what was applied, even
    // for a PLL the PHY test or TX sideband divider uses. An apply that turns
    // that PLL off shuts that clock's gate while the clock still runs, and the
    // gate stays shut while the PLL is off. A gate takes its enable on the
    // clock it gates, so one left open on a stopped clock would pass the first
    // edges of the PLL starting up again.
    val phyTestPllOff = (0 until 2)
      .map(i => divides(livePhyTestBypass, livePhyTestSrc, i) && !pllEnables(i))
      .reduce(_ || _)
    val sbPllOff = (0 until 2)
      .map(i => divides(liveSbBypass, liveSbSrc, i) && !pllEnables(i))
      .reduce(_ || _)
    val fsmClkEn = clkEn && !cfgGate
    val fsmPhyTestClkEn = phyTestClkEn && !cfgGatePhyTest && !phyTestPllOff
    val fsmSbClkEn = sbClkEn && !cfgGateSb && !sbPllOff

    // Into manual mode: every register takes what its output is, so the
    // outputs do not move when they switch over to the registers.
    when(enteringManual) {
      mainClkSel := live.mainClkSel
      txClkDiv := live.txClkDiv
      txClkPhase := liveTxClkPhase
      clkPhaseSel := liveClkPhaseSel
      clkGateEdgeSel := liveClkGateEdgeSel
      pll8En := live.pll8En
      pll12En := live.pll12En
      pll8Cfg := livePll8Cfg
      pll12Cfg := livePll12Cfg
      pll8Dcoarse := livePll8Dcoarse
      phyTestClkDiv := livePhyTestDiv
      phyTestClkSrcSel := livePhyTestSrc
      phyTestClkBypassEn := livePhyTestBypass
      sbClkDiv := liveSbDiv
      sbClkSrcSel := liveSbSrc
      sbClkBypassEn := liveSbBypass
      clkEn := fsmClkEn
      phyTestClkEn := fsmPhyTestClkEn
      sbClkEn := fsmSbClkEn
      manualClksReady := fsmClksReady
      manualClksReadyFreqSel := fsmClksReadyFreqSel
    }
    // In manual mode: the live copies follow the registers, so the FSM picks
    // up from them when it is handed back the outputs.
    when(manual) {
      live.mainClkSel := mainClkSel
      live.txClkDiv := txClkDiv
      live.txClkPhase := txClkPhase
      live.delayTaps := PopCount(clkPhaseSel)
      live.clkGateEdgeSel := clkGateEdgeSel
      liveTxClkPhase := txClkPhase
      liveClkPhaseSel := clkPhaseSel
      liveClkGateEdgeSel := clkGateEdgeSel
      live.pll8En := pll8En
      live.pll12En := pll12En
      livePll8Cfg := pll8Cfg
      livePll12Cfg := pll12Cfg
      livePll8Dcoarse := pll8Dcoarse
      livePhyTestDiv := phyTestClkDiv
      livePhyTestSrc := phyTestClkSrcSel
      livePhyTestBypass := phyTestClkBypassEn
      liveSbDiv := sbClkDiv
      liveSbSrc := sbClkSrcSel
      liveSbBypass := sbClkBypassEn
    }

    // Every output that picks between the registers and the FSM goes out
    // through a flop, so a mode switch or an apply can't glitch a PLL enable,
    // a clock mux select or a gate enable. Each resets to its source's reset
    // value, asynchronously, like the rest.
    def flop[T <: Data](x: T, init: T): T = RegNext(x, init)
    io.mainClkSel := flop(Mux(manual, mainClkSel, live.mainClkSel), 3.U)
    io.pll8En := flop(Mux(manual, pll8En, live.pll8En), false.B)
    io.pll12En := flop(Mux(manual, pll12En, live.pll12En), false.B)
    io.pll8Cfg := flop(
      Mux(manual, pll8Cfg, livePll8Cfg),
      ClockingTile.pllCfgReset(ClockingTile.pll8Settings)
    )
    io.pll12Cfg := flop(
      Mux(manual, pll12Cfg, livePll12Cfg),
      ClockingTile.pllCfgReset(ClockingTile.pll12Settings)
    )
    io.pll8Dcoarse := flop(
      Mux(manual, pll8Dcoarse, livePll8Dcoarse),
      ClockingTile.pll8Settings.dcoarse.U(ClockingTile.pllDcoarseWidth.W)
    )
    io.txClkDiv := flop(Mux(manual, txClkDiv, live.txClkDiv), 0.U)
    io.txClkPhase := flop(
      Mux(
        repairPhaseOn,
        repairPhaseLive.txClkPhase,
        Mux(manual, txClkPhase, liveTxClkPhase)
      ),
      0.U
    )
    io.phyTestClkDiv :=
      flop(Mux(manual, phyTestClkDiv, livePhyTestDiv), 4.U)
    io.phyTestClkSrcSel :=
      flop(Mux(manual, phyTestClkSrcSel, livePhyTestSrc), 0.U)
    io.phyTestClkBypassEn :=
      flop(Mux(manual, phyTestClkBypassEn, livePhyTestBypass), true.B)
    io.sbClkDiv := flop(Mux(manual, sbClkDiv, liveSbDiv), 2.U)
    io.sbClkSrcSel := flop(Mux(manual, sbClkSrcSel, liveSbSrc), 0.U)
    io.sbClkBypassEn := flop(Mux(manual, sbClkBypassEn, liveSbBypass), true.B)

    // The UCIe controller's clock-detect switch for MBINIT.REPAIRCLK: the RX
    // onto this die's TX clock while the request holds, so the P clock lane
    // samples the forwarded clock as data, and back afterwards.
    //
    // Onto the TX clock, as the generated `set_rx_clk_src` and
    // `reset_dividers` do it: RX clock gated, mux switched with the RX
    // dividers held in reset, reset released, gate reopened, each step held
    // a gate dwell. The TX clock runs throughout, so the gate takes each
    // enable and the dividers restart on a clean edge; the deserializers'
    // first word after the restart is whatever their flops held, and the TX
    // clock flushes it long before the partner's pattern arrives. A dead
    // forwarded clock, which is what REPAIRCLK looks for, gives the gate no
    // edge to shut on; the mux then switches under an open gate, as it does
    // for software, and the TX clock's first edges shut and reopen it.
    //
    // Back onto the forwarded clock, the mux switches with the gate open and
    // the dividers running, and nothing else. The forwarded clock is parked
    // then, and the partner's next burst starts it: a gate shut for the
    // switch could only reopen on that burst's first three edges and would
    // lose its first six UI, and dividers reset for it would hand the
    // burst's first group over inside their flops' stale word. Either leaves
    // the controller's RX aligner locking a group late. Switched live, the
    // deserializers keep the zeros they sampled on the TX clock and the burst
    // arrives whole in the word after them; the one runt the switch can make
    // moves the word boundary, which the aligner finds again on that burst.
    //
    // Software's own `rxClkFromTxQ` stays in force either way. The
    // acknowledge is the applied level once the switch has settled, which
    // the controller compares with its request. In both FSM and manual mode,
    // since neither sequences these.
    // Each synchronized on its own, then combined
    val repairReqSync =
      Sync3(io.rxClkFromTxQReq) && Sync3(io.rxClkFromTxQAllowed)
    val repairApplied = RegInit(false.B)
    val repairGating = RegInit(false.B)
    val repairDivRst = RegInit(false.B)
    val repairAck = RegInit(false.B)
    // The switch's sequencer, a gate dwell per state: 1 gates shutting, 2 RX
    // on the TX clock with its dividers in reset, 3 dividers released, 4
    // gates open, then the acknowledge. On the way back, 6 and 7 restore the
    // data phase under a shut TX gate and 5 drops the acknowledge.
    val repairState = RegInit(0.U(3.W))
    val repairCount = RegInit(0.U(UcieClkRegs.ungateDelayWidth.W))
    val repairDwellDone = repairCount +& 1.U >= gateDwell
    repairCount := Mux(repairState === 0.U, 0.U, repairCount + 1.U)
    // With `repairClkPhase` enabled, the TX gate shuts with the RX gate, the
    // tile takes REPAIRCLK's phase with the mux, and both gates reopen
    // together. The RX is on the TX clock by then, so its dividers restart
    // with that clock stopped. On the way back the TX gate alone shuts again
    // to restore the data phase, and the acknowledge drops only after, so
    // REPAIRVAL's patterns go out on the data phase.
    switch(repairState) {
      is(0.U) {
        when(repairReqSync && !repairApplied) {
          repairGating := true.B
          repairTxGating := repairClkPhase.en
          repairPhaseLive := repairClkPhase
          repairState := 1.U
        }.elsewhen(!repairReqSync && repairApplied) {
          repairApplied := false.B
          repairTxGating := repairPhaseOn
          repairState := Mux(repairPhaseOn, 6.U, 5.U)
        }
      }
      is(1.U) {
        when(repairDwellDone) {
          repairApplied := true.B
          repairDivRst := true.B
          repairPhaseOn := repairPhaseLive.en
          repairCount := 0.U
          repairState := 2.U
        }
      }
      is(2.U) {
        when(repairDwellDone) {
          repairDivRst := false.B
          repairCount := 0.U
          repairState := 3.U
        }
      }
      is(3.U) {
        when(repairDwellDone) {
          repairGating := false.B
          repairTxGating := false.B
          repairCount := 0.U
          repairState := 4.U
        }
      }
      is(4.U) {
        when(repairDwellDone) {
          repairAck := true.B
          repairState := 0.U
        }
      }
      is(5.U) {
        when(repairDwellDone) {
          repairAck := false.B
          repairState := 0.U
        }
      }
      // Back from REPAIRCLK's phase: the TX gate shut, the data phase back
      is(6.U) {
        when(repairDwellDone) {
          repairPhaseOn := false.B
          repairCount := 0.U
          repairState := 7.U
        }
      }
      is(7.U) {
        when(repairDwellDone) {
          repairTxGating := false.B
          repairCount := 0.U
          repairState := 5.U
        }
      }
    }
    // The UCIe reset idles it, so a reset mid-switch leaves the RX on the
    // forwarded clock with its gate open, and the tile on the data phase
    when(ucieRstReq) {
      repairApplied := false.B
      repairGating := false.B
      repairDivRst := false.B
      repairAck := false.B
      repairState := 0.U
      repairPhaseOn := false.B
      repairTxGating := false.B
    }
    io.rxClkFromTxQAck := repairAck
    // Flopped like the selects below: software's bit and the sequencer meet
    // here, and this is the RX clock mux's select
    io.rxClkFromTxQ := flop(rxClkFromTxQ || repairApplied, false.B)
    repairDivRstWire := repairDivRst
    io.clkPhaseSel := flop(
      Mux(
        repairPhaseOn,
        UcieClkRegs.thermometer(repairPhaseLive.delayTaps),
        Mux(manual, clkPhaseSel, liveClkPhaseSel)
      ),
      UcieClkRegs.maxPhaseSel.U(ClockingTile.phaseSelWidth.W)
    )
    io.clkEn := flop(Mux(manual, clkEn, fsmClkEn) && !repairTxGating, false.B)
    io.clkGateEdgeSel := flop(
      Mux(
        repairPhaseOn,
        repairPhaseLive.clkGateEdgeSel,
        Mux(manual, clkGateEdgeSel, liveClkGateEdgeSel)
      ),
      false.B
    )
    io.rxClkEn := flop(rxClkEn && !repairGating, false.B)
    io.phyTestClkEn := flop(Mux(manual, phyTestClkEn, fsmPhyTestClkEn), true.B)
    io.sbClkEn := flop(Mux(manual, sbClkEn, fsmSbClkEn), true.B)
    io.clksReady := flop(Mux(manual, manualClksReady, fsmClksReady), false.B)
    io.clksReadyFreqSel := flop(
      Mux(manual, manualClksReadyFreqSel, fsmClksReadyFreqSel),
      0.U
    )

    // Each PLL's loop state, through two flops per bit. The codes move while
    // the PLL runs, the integer code every reference cycle, so a read can mix
    // the bits of two values into a third, far from both. Software reads
    // until two reads agree (`pll_lock_ungate`).
    def sync2(x: UInt): UInt = {
      val (stage0, stage1) =
        (RegInit(0.U(x.getWidth.W)), RegInit(0.U(x.getWidth.W)))
      stage0 := x
      stage1 := stage0
      stage1
    }
    val (pll8CodeFull, pll8CodeInt, pll12CodeFull, pll12CodeInt) = (
      sync2(io.pll8CodeFull),
      sync2(io.pll8CodeInt),
      sync2(io.pll12CodeFull),
      sync2(io.pll12CodeInt)
    )

    // PSIJ TRACKER AND TRAINER PLL
    //
    // Settings and status of the PHY's PSIJ macros, in a block of their own
    // after the rate table (`UcieClkRegs.psijBase`). Settings go to the macros
    // straight from their registers. A link without a macro keeps its
    // registers' slots and names, but they read 0 and drop writes, so every
    // link has one register layout.
    val hasTracker = params.psijTrackerLane.isDefined
    val hasPll = params.hasPsijPll

    // Tracker. It resets out of the loop, so its lane takes the lane's own
    // delay register; `psijTrackerAutoEn` closes the loop. Its inputs have no
    // synchronizers: change the gain, sign and delay code with the loop open
    // or in reset. `psijTrackerRst` holds the code at 16; the UCIe reset holds
    // it too. Both reach the cell through one flop, so its asynchronous reset
    // never sees a glitch. Release it with the RX clock stopped.
    val psijTrackerRst = RegInit(false.B)
    val psijTrackerAutoEn = RegInit(false.B)
    val psijTrackerGain =
      RegInit(PsijTracker.defaultGain.U(PsijTracker.gainWidth.W))
    val psijTrackerEarlyInvert = RegInit(false.B)
    val psijTrackerDelay = RegInit(0.U(PsijTracker.delayTaps.W))
    if (hasTracker) {
      io.psij.tracker.rst := RegNext(ucieRstReq || psijTrackerRst, true.B)
      io.psij.tracker.autoEn := psijTrackerAutoEn
      io.psij.tracker.gain := psijTrackerGain
      io.psij.tracker.earlyInvert := psijTrackerEarlyInvert
      io.psij.tracker.delay := psijTrackerDelay
    } else {
      io.psij.tracker := 0.U.asTypeOf(io.psij.tracker)
    }
    val (psijTrackerCode, psijTrackerEarly) =
      (sync2(io.psij.trackerStatus.code), sync2(io.psij.trackerStatus.early))

    // The tracker's reference divider. `psijTrackerRefDivRst` holds it, output
    // high; the UCIe reset holds it too, through one flop, so it starts clean
    // and its asynchronous reset never sees a glitch. It may be released with
    // the RX clock running: the divider then starts on the next RX clock edge.
    // `psijTrackerRefDivSel` is its phase, Gray coded (`PsijRefDiv.sel`); the
    // divider synchronizes it. Step it up one phase at a time.
    val psijTrackerRefDivRst = RegInit(false.B)
    val psijTrackerRefDivSel = RegInit(0.U(PsijRefDiv.selWidth.W))
    if (hasTracker) {
      io.psij.trackerRefDiv.rst :=
        RegNext(ucieRstReq || psijTrackerRefDivRst, true.B)
      io.psij.trackerRefDiv.sel := psijTrackerRefDivSel
    } else {
      io.psij.trackerRefDiv := 0.U.asTypeOf(io.psij.trackerRefDiv)
    }

    // Trainer PLL: an enable and loop settings as PLL8's, and the canceller's
    // settings, all at the cell's preferred values out of reset. Change them
    // with the PLL off, or as the canceller's settings allow. The status
    // moves while the PLL runs, so a read can mix two values; `monHold`
    // freezes the learned state for reading.
    val psijPllEn = RegInit(false.B)
    val psijPllCfg = RegInit(
      ClockingTile.pllCfgReset(ClockingTile.pll8Settings)
    )
    val psijPllDcoarse = RegInit(
      ClockingTile.pll8Settings.dcoarse.U(ClockingTile.pllDcoarseWidth.W)
    )
    val psijPllCanceller = RegInit(PsijPll.cancellerReset)
    // Clocks the TX data debug lane from the trainer PLL. Change it with the
    // lane idle and reset the TX dividers after.
    val txDebugClkFromPsijPll = RegInit(false.B)
    if (hasPll) {
      io.psij.pllEn := psijPllEn
      io.psij.pllCfg := psijPllCfg
      io.psij.pllDcoarse := psijPllDcoarse
      io.psij.pllCanceller := psijPllCanceller
      io.psij.txDebugClkFromPll := txDebugClkFromPsijPll
    } else {
      io.psij.pllEn := false.B
      io.psij.pllCfg := 0.U.asTypeOf(io.psij.pllCfg)
      io.psij.pllDcoarse := 0.U
      io.psij.pllCanceller := 0.U.asTypeOf(io.psij.pllCanceller)
      io.psij.txDebugClkFromPll := false.B
    }
    val psijPllStatus = io.psij.pllStatus

    // RX TERMINATION PER RATE
    //
    // With the UCIe controller in charge of the lanes, it terminates a lane
    // with every leg on. With this set, it uses the rate table's code for the
    // rate training settled on instead (`ClkRateCfgIO.rxTermCode`), which
    // software fills: `zq_apply` writes the calibrated code at every rate and
    // then sets this. Low out of reset, since the table's codes reset to no
    // legs at all. `ucieRxTermFromPhyTest` overrides both.
    //
    // The code goes out through a flop that takes the entry only while
    // `freqSel` holds still, so the termination legs never see the table's
    // mux mid-change. It follows a rewrite of the entry in use at once.
    val rxTermFromRateTable = RegInit(false.B)
    val rxTermCode = RegInit(0.U(RxDataLane.TerminationBits.W))
    when(freqSelSettled) {
      rxTermCode := selected.rxTermCode
    }
    io.rxTermFromRateTable := rxTermFromRateTable
    io.rxTermCode := rxTermCode

    // ZQ CALIBRATION
    //
    // The PHY's ZQ calibration controller, in a block of its own after the
    // PSIJ block (`UcieClkRegs.zqBase`). It runs on this block's clock and
    // reset, so its inputs come straight from these registers and its status
    // reads with no synchronizer; it synchronizes `start` and the macro's
    // comparators itself. A link without the macro keeps the registers' slots
    // and names, but they read 0 and drop writes, so every link has one
    // register layout.
    val hasZq = params.hasZqCal
    val zqCfg = RegInit(0.U.asTypeOf(new ZqCalCfgIO))
    io.zqCal.cfg := (if (hasZq) zqCfg else 0.U.asTypeOf(zqCfg))
    val zqStatus = io.zqCal.status

    val regmap: Seq[(Int, Seq[RegField])] = {
      val scalars = Seq(
        toRegFieldRw(mainClkSel, "mainClkSel"),
        toRegFieldRw(pll8En, "pll8En"),
        toRegFieldRw(pll12En, "pll12En"),
        toRegFieldRw(txClkDiv, "txClkDiv"),
        toRegFieldRw(txClkPhase, "txClkPhase"),
        toRegFieldRw(phyTestClkDiv, "phyTestClkDiv"),
        toRegFieldRw(phyTestClkBypassEn, "phyTestClkBypassEn"),
        toRegFieldRw(clkPhaseSel, "clkPhaseSel"),
        toRegFieldRw(clkEn, "clkEn"),
        toRegFieldRw(rxClkEn, "rxClkEn"),
        toRegFieldRw(freqSelAutoEn, "freqSelAutoEn"),
        toRegFieldR(freqSelSync, "freqSelObserved"),
        toRegFieldRw(sbClkDiv, "sbClkDiv"),
        toRegFieldRw(sbClkBypassEn, "sbClkBypassEn"),
        toRegFieldRw(rxClkFromTxQ, "rxClkFromTxQ"),
        toRegFieldRw(applyReq, "clkCfgApply"),
        toRegFieldR(busyObserved, "clkCfgBusy"),
        toRegFieldRw(ungateSrc, "clkCfgUngateSrc"),
        toRegFieldRw(ungateDelay, "clkCfgUngateDelay"),
        toRegFieldRw(ungateReq, "clkCfgUngateReq"),
        toRegFieldRw(ucieRstReq, "ucieRst"),
        // Later additions, after the rest so that no earlier address moves.
        toRegFieldRw(phyTestClkSrcSel, "phyTestClkSrcSel"),
        toRegFieldRw(sbClkSrcSel, "sbClkSrcSel"),
        toRegFieldRw(txDividerRst, "txDividerRst"),
        toRegFieldRw(rxDividerRst, "rxDividerRst"),
        toRegFieldRw(phyTestClkEn, "phyTestClkEn"),
        toRegFieldRw(sbClkEn, "sbClkEn"),
        toRegFieldRw(gatePhyTestOnApply, "clkCfgGatePhyTest"),
        toRegFieldRw(gateSbOnApply, "clkCfgGateSb"),
        toRegFieldRw(manualReq, "clkManualEn"),
        toRegFieldRw(manualClksReady, "manualClksReady"),
        toRegFieldRw(manualClksReadyFreqSel, "manualClksReadyFreqSel")
      ) ++ UcieClkRegs.meteredClocks.zip(clkMeters).map { case (name, rate) =>
        toRegFieldR(rate, s"clkMeter$name")
      } ++ Seq(
        toRegFieldRw(clkGateEdgeSel, "clkGateEdgeSel"),
        toRegFieldRw(phaseAutoApply, "clkPhaseAutoApply")
      ) ++ Seq((pll8Cfg, "pll8"), (pll12Cfg, "pll12")).flatMap {
        case (cfg, pll) =>
          Seq(
            toRegFieldRw(cfg.autoEn, s"${pll}AutoEn"),
            toRegFieldRw(cfg.kp, s"${pll}Kp"),
            toRegFieldRw(cfg.ki, s"${pll}Ki"),
            toRegFieldRw(cfg.codeInit, s"${pll}CodeInit"),
            toRegFieldRw(cfg.codeByp, s"${pll}CodeByp"),
            toRegFieldRw(cfg.dbias, s"${pll}Dbias")
          )
      } ++ Seq(
        toRegFieldRw(pll8Dcoarse, "pll8Dcoarse"),
        toRegFieldR(pll8CodeFull, "pll8CodeFull"),
        toRegFieldR(pll8CodeInt, "pll8CodeInt"),
        toRegFieldR(pll12CodeFull, "pll12CodeFull"),
        toRegFieldR(pll12CodeInt, "pll12CodeInt"),
        toRegFieldRw(gateDwell, "clkCfgGateDwell"),
        // The REPAIRCLK clock-detect switch: bit 0 the controller's request,
        // bit 1 the RX gate shut for it, bit 2 the mux on the TX clock for it,
        // bit 3 the acknowledge, bit 4 the RX dividers held for it, bit 5 the
        // TX gate shut for it, bit 6 the tile on REPAIRCLK's phase.
        toRegFieldR(
          Cat(
            repairPhaseOn,
            repairTxGating,
            repairDivRst,
            repairAck,
            repairApplied,
            repairGating,
            repairReqSync
          ),
          "rxClkDetectStatus"
        ),
        toRegFieldRw(clkPhaseFromTable, "clkPhaseFromTable"),
        toRegFieldRw(repairClkPhase, "repairClkPhase"),
        toRegFieldRw(rxTermFromRateTable, "rxTermFromRateTable")
      )
      // The table is at a fixed slot so adding a scalar does not move every
      // entry. But one scalar too many then silently overlaps `rateCfg_0`.
      // This has happened before, so fail elaboration instead of producing a
      // map with two registers at one address.
      require(
        scalars.length <= UcieClkRegs.rateCfgBase,
        s"UcieClkRegs has ${scalars.length} scalar registers but the rate " +
          s"table starts at slot ${UcieClkRegs.rateCfgBase}; raise " +
          "`rateCfgBase` (and regenerate collateral) or drop a scalar."
      )
      def tracker(f: RegField): RegField =
        if (hasTracker) f
        else RegField.r(f.width, 0.U(f.width.W), f.desc.orNull)
      def pll(f: RegField): RegField =
        if (hasPll) f else RegField.r(f.width, 0.U(f.width.W), f.desc.orNull)
      val (c, st) = (psijPllCanceller, psijPllStatus)
      val psijFields = Seq(
        toRegFieldRw(psijTrackerRst, "psijTrackerRst"),
        toRegFieldRw(psijTrackerAutoEn, "psijTrackerAutoEn"),
        toRegFieldRw(psijTrackerGain, "psijTrackerGain"),
        toRegFieldRw(psijTrackerEarlyInvert, "psijTrackerEarlyInvert"),
        toRegFieldRw(psijTrackerDelay, "psijTrackerDelay"),
        toRegFieldR(psijTrackerCode, "psijTrackerCode"),
        toRegFieldR(psijTrackerEarly, "psijTrackerEarly")
      ).map(tracker) ++ (Seq(
        toRegFieldRw(psijPllEn, "psijPllEn"),
        toRegFieldRw(psijPllCfg.autoEn, "psijPllAutoEn"),
        toRegFieldRw(psijPllCfg.kp, "psijPllKp"),
        toRegFieldRw(psijPllCfg.ki, "psijPllKi"),
        toRegFieldRw(psijPllCfg.codeInit, "psijPllCodeInit"),
        toRegFieldRw(psijPllCfg.codeByp, "psijPllCodeByp"),
        toRegFieldRw(psijPllCfg.dbias, "psijPllDbias"),
        toRegFieldRw(psijPllDcoarse, "psijPllDcoarse"),
        toRegFieldRw(txDebugClkFromPsijPll, "txDebugClkFromPsijPll")
      ) ++ Seq(
        toRegFieldRw(c.lmsEn, "psijPllLmsEn"),
        toRegFieldRw(c.trnAuto, "psijPllTrnAuto"),
        toRegFieldRw(c.w0Manual, "psijPllW0Manual"),
        toRegFieldRw(c.trkEn, "psijPllTrkEn"),
        toRegFieldRw(c.freeze, "psijPllFreeze"),
        toRegFieldRw(c.phisSel, "psijPllPhisSel"),
        toRegFieldRw(c.muSh0, "psijPllMuSh0"),
        toRegFieldRw(c.muSh1, "psijPllMuSh1"),
        toRegFieldRw(c.gearEn, "psijPllGearEn"),
        toRegFieldRw(c.trkSel, "psijPllTrkSel"),
        toRegFieldRw(c.listenSel, "psijPllListenSel"),
        toRegFieldRw(c.thrK, "psijPllThrK"),
        toRegFieldRw(c.monSel, "psijPllMonSel"),
        toRegFieldRw(c.monHold, "psijPllMonHold"),
        toRegFieldR(sync2(st.codeInt), "psijPllCodeInt"),
        toRegFieldR(sync2(st.codeFrac), "psijPllCodeFrac"),
        toRegFieldR(sync2(st.stage), "psijPllStage"),
        toRegFieldR(sync2(st.u), "psijPllU"),
        toRegFieldR(sync2(st.w0), "psijPllW0"),
        toRegFieldR(sync2(st.a), "psijPllA"),
        toRegFieldR(sync2(st.b), "psijPllB"),
        toRegFieldR(sync2(st.mon), "psijPllMon")
      )).map(pll) ++ Seq(
        // The tracker's reference divider, after the PLL's registers so that
        // none of theirs moved when it came in.
        toRegFieldRw(psijTrackerRefDivRst, "psijTrackerRefDivRst"),
        toRegFieldRw(psijTrackerRefDivSel, "psijTrackerRefDivSel")
      ).map(tracker)
      require(
        UcieClkRegs.psijBase >= UcieClkRegs.rateCfgBase + UcieClkRegs.rateCfgs &&
          (UcieClkRegs.psijBase + psijFields.length) * 8 <= regionSize,
        s"UcieClkRegs' ${psijFields.length} PSIJ registers at slot " +
          s"${UcieClkRegs.psijBase} overlap the rate table or leave the block"
      )
      def zq(f: RegField): RegField =
        if (hasZq) f else RegField.r(f.width, 0.U(f.width.W), f.desc.orNull)
      // Software writes `start` 1, waits for `done`, then writes it 0. The
      // manual fields drive the macro while `zqManualEn` is set.
      val zqFields = Seq(
        toRegFieldRw(zqCfg.start, "zqCalStart"),
        toRegFieldR(zqStatus.done, "zqCalDone"),
        toRegFieldR(zqStatus.sat, "zqCalSat"),
        toRegFieldR(zqStatus.resOnCode, "zqCalResOnCode"),
        toRegFieldR(zqStatus.enpCode, "zqCalEnpCode"),
        toRegFieldR(zqStatus.ennCode, "zqCalEnnCode"),
        toRegFieldR(zqStatus.stepEn, "zqCalStepEn"),
        toRegFieldRw(zqCfg.manEn, "zqManualEn"),
        toRegFieldRw(zqCfg.manClk, "zqManualClk"),
        toRegFieldRw(zqCfg.manSwap, "zqManualSwap"),
        toRegFieldRw(zqCfg.manResOnPad, "zqManualResOnPad"),
        toRegFieldRw(zqCfg.manResOnInt, "zqManualResOnInt"),
        toRegFieldRw(zqCfg.manEnp, "zqManualEnp"),
        toRegFieldRw(zqCfg.manEnn, "zqManualEnn"),
        toRegFieldR(zqStatus.cmpOut, "zqCmpOut")
      ).map(zq)
      require(
        UcieClkRegs.zqBase >= UcieClkRegs.psijBase + psijFields.length &&
          (UcieClkRegs.zqBase + zqFields.length) * 8 <= regionSize,
        s"UcieClkRegs' ${zqFields.length} ZQ calibration registers at slot " +
          s"${UcieClkRegs.zqBase} overlap the PSIJ block or leave the block"
      )
      scalars.zipWithIndex.map { case (f, i) => (i * 8) -> Seq(f) } ++
        (0 until UcieClkRegs.rateCfgs).map { r =>
          ((UcieClkRegs.rateCfgBase + r) * 8) -> Seq(
            toRegFieldRw(rateCfg(r), s"rateCfg_$r")
          )
        } ++ psijFields.zipWithIndex.map { case (f, i) =>
          ((UcieClkRegs.psijBase + i) * 8) -> Seq(f)
        } ++ zqFields.zipWithIndex.map { case (f, i) =>
          ((UcieClkRegs.zqBase + i) * 8) -> Seq(f)
        }
    }

    node.regmap(regmap: _*)
  }
}

/** States of a clock configuration apply: shut the gate, switch under it, wait
  * out the new source's wake-up, release the main clock dividers' reset, then
  * let the clocks back out.
  */
object ClkApplyState extends ChiselEnum {
  val idle, gateIn, ungateWait, rstOut, gateOut = Value
}

/** What ends the clock gate at the end of an apply.
  *
  * The gate must stay shut through a newly enabled PLL's wake-up. That is far
  * longer than the few cycles the gate needs, and it depends on the part, so
  * the release is a choice, not a constant.
  */
object ClkUngateSrc extends ChiselEnum {

  /** Lock from whichever PLL `mainClkSel` names. The analog bypass pin has no
    * lock to report and counts as ready the moment it is selected.
    */
  val pllLock = Value(0.U(2.W))

  /** Nothing automatic: the gate stays shut until software writes
    * `clkCfgUngateReq`. For a bringup that wants to look at the clock before
    * the lanes see it.
    */
  val mmio = Value(1.U(2.W))

  /** `clkCfgUngateDelay` cycles of the chip clock, counted from the switch. For
    * a part whose lock is not trustworthy, or not wired.
    */
  val delay = Value(2.U(2.W))
}

/** The forwarded clock's phase for MBINIT.REPAIRCLK's clock check, and whether
  * to use it: the TX quadrature coarse phase, the global delay line as a tap
  * count, and the TX gate's edge select, as a rate table entry holds them.
  * Packed most significant first.
  */
class RepairClkPhaseIO extends Bundle {
  val en = Bool()
  val txClkPhase = UInt(ClockingTile.txClkPhaseWidth.W)
  val delayTaps = UInt(UcieClkRegs.delayTapsWidth.W)
  val clkGateEdgeSel = Bool()
}

/** One rate's analog clocking configuration.
  *
  * Holds everything that sets the lane rate, and the forwarded clock's phase at
  * that rate: the TX quadrature clock's coarse phase, the global delay line as
  * a tap count, and the TX gate's edge select. Training finds the phase per
  * rate (the bring-up guide's table), and a rate change that left the old
  * rate's phase in place would leave the clock off centre. The PHY test and TX
  * sideband clocks have registers of their own, since their rate does not
  * follow the lanes. The PLL enables cover the whole part, so an entry that
  * turns off a PLL one of those clocks divides stops that clock.
  *
  * Also the RX termination code (`RES_ON`) the UCIe controller gives a lane it
  * terminates at that rate, with `rxTermFromRateTable` set. It is not clocking:
  * no apply compares or moves it.
  *
  * Later fields are declared first, so the earlier ones keep the low bit
  * positions software had (`Codegen.rateCfg*Lsb`): the phase fields above the
  * rate fields, and the termination code above them all.
  */
class ClkRateCfgIO extends Bundle {
  val rxTermCode = UInt(RxDataLane.TerminationBits.W)
  val txClkPhase = UInt(ClockingTile.txClkPhaseWidth.W)
  val delayTaps = UInt(UcieClkRegs.delayTapsWidth.W)
  val clkGateEdgeSel = Bool()
  val mainClkSel = UInt(ClockingTile.mainClkSelWidth.W)
  val txClkDiv = UInt(ClockingTile.txClkDivWidth.W)
  val pll8En = Bool()
  val pll12En = Bool()
}

object UcieClkRegs {

  /** The clocks the clock meters count, in register order. */
  val meteredClocks = Seq("PhyTest", "Sb", "TxDiv", "RxDiv")

  /** Chip clock cycles each meter counts over. At a 500 MHz chip clock that is
    * 2.048 us, so a count of N is N / 2.048 MHz.
    */
  val meterWindowCycles = 1024

  /** Width of each meter's count: a clock up to 64x the chip clock. */
  val meterWidth = 16

  /** Rates the translation table holds, one per `SpeedMode` code. */
  val rateCfgs = 8

  /** Width of a table entry's global delay, a tap count from 0 to 64. */
  val delayTapsWidth = 7

  /** `repairClkPhase` out of reset: off, and the direct phase registers' own
    * reset values (coarse phase 0, every tap, edge select 0).
    */
  def repairClkPhaseReset: RepairClkPhaseIO =
    (new RepairClkPhaseIO).Lit(
      _.en -> false.B,
      _.txClkPhase -> 0.U,
      _.delayTaps -> ClockingTile.phaseSelWidth.U,
      _.clkGateEdgeSel -> false.B
    )

  /** The global delay line's thermometer code for `taps` taps on. */
  def thermometer(taps: UInt): UInt = {
    val all = ((BigInt(1) << ClockingTile.phaseSelWidth) - 1).U
    Mux(
      taps >= ClockingTile.phaseSelWidth.U,
      all,
      ((1.U((ClockingTile.phaseSelWidth + 1).W) << taps) - 1.U)(
        ClockingTile.phaseSelWidth - 1,
        0
      )
    )
  }

  /** Reset value of `clkCfgGateDwell`: cycles the gate is held before the
    * configuration moves, and again after ungating. Covers each gate taking a
    * new enable on the slowest clock it can be on. The PHY test and TX sideband
    * gates take theirs through three flops on the falling edge of the gated
    * clock, so they need up to four of its periods: 7.5 ns at /15 of PLL8. 32
    * cycles of a 500 MHz chip clock (64 ns) covers a gated clock down to about
    * 60 MHz. The TX gate needs up to nine TX clock periods, so a TX clock of
    * 140 MHz or more. Raise it for a slower clock or a faster chip clock.
    * Unrelated to PLL wake-up.
    */
  val defaultGateDwell = 32

  /** Cycles between releasing the main clock dividers' reset and the TX gate
    * opening on them. The cell has no reset, so nothing needs them now.
    */
  val clkGenRstDwell = 4

  /** Cycles `freqSel` must hold still, after its synchronizer, before a change
    * starts an apply. Covers bits of one change arriving a cycle apart.
    */
  val freqSelSettleCycles = 3

  /** Width of `clkCfgUngateDelay`, in cycles of the chip clock. */
  val ungateDelayWidth = 16

  /** Reset value of the global delay line: every tap on, the longest code.
    * Training moves it from there.
    */
  val maxPhaseSel = (BigInt(1) << ClockingTile.phaseSelWidth) - 1

  /** Default count for `ClkUngateSrc.delay`. Sized to clear a PLL wake-up with
    * margin at any plausible chip clock.
    */
  val defaultUngateDelay = 1024

  /** Which 8-byte slot the table starts at, clear of the scalar registers.
    * Fixed, not counted, so adding a scalar does not move every table entry.
    */
  val rateCfgBase = 64

  /** Which 8-byte slot the PSIJ tracker's and trainer PLL's registers start at,
    * after the rate table.
    */
  val psijBase = 96

  /** Which 8-byte slot the ZQ calibration's registers start at, after the PSIJ
    * block.
    */
  val zqBase = 160

  /** Where this block sits above `UcieTLParams.address`, clear of the PhyTest
    * and controller register blocks below it.
    */
  val offset = 0x10000
}

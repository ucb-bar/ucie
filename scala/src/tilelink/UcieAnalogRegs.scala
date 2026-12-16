package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._
import chisel3.experimental.BundleLiterals._
import freechips.rocketchip.prci._
import org.chipsalliance.cde.config.Parameters
import freechips.rocketchip.regmapper.{RegField, RegWriteFn, RegFieldDesc}
import freechips.rocketchip.tilelink._
import freechips.rocketchip.diplomacy.{SimpleDevice, AddressSet}
import edu.berkeley.cs.uciedigital.phy.{Phy, PhyRawIO, PhyRstRawPinsIO}
import edu.berkeley.cs.uciedigital.phy.macros._
import edu.berkeley.cs.uciedigital.phy.macros.clocking._
import edu.berkeley.cs.uciedigital.phytest.{PhyTest, PhyTestRawIO}

/** Direct control of the analog macro pins the other blocks reach only through
  * decoding.
  *
  * Most macro pins already come straight from one register bit each (a TX
  * tile's driver segments and delay taps, an RX tile's termination, `VREF` and
  * delay, the global delay line). The rest are decoded from a smaller field
  * (the correctors' switches from a signed code, the pad drivers' segments from
  * a count, the clocking tile's selects from a rate), derived from another pin
  * (the `_b` complements), shared by several pins (every tile's divider reset),
  * tied off (the sideband drivers), or held by logic with no register (the
  * clocking tile's resets). Bring-up may need a setting the decoding can't
  * make, so each such macro has a raw override here: its pins as written, one
  * register bit each, in force while its select bit is set. A `_b` complement
  * still follows its pair; nothing needs a pair apart. The decoded path stays
  * the default, since calibration and the rate table work through it.
  *
  * Each register resets to what the decoded path drives out of reset, so
  * setting a select right after reset changes no pin. After that, load the raw
  * registers with the setting wanted before setting the select: the override
  * takes effect at once, with no apply and no gating, so a clock macro switches
  * as written, glitches and all.
  *
  * On the chip clock with the chip reset, like the clock registers, so it
  * answers with every PHY clock stopped and the UCIe reset held.
  */
class UcieAnalogRegs(
    params: UcieTLParams,
    beatBytes: Int
)(implicit
    p: Parameters
) extends ClockSinkDomain(ClockSinkParameters()) {
  val regionSize = 0x1000
  val device =
    new SimpleDevice("ucie_analog_control", Seq("ucbbar,ucie-analog"))
  val node = TLRegisterNode(
    Seq(AddressSet(params.address + UcieAnalogRegs.offset, regionSize - 1)),
    device,
    "reg/control",
    beatBytes = beatBytes
  )

  override lazy val module = new UcieAnalogRegsImpl
  class UcieAnalogRegsImpl extends Impl with ImplicitClock with ImplicitReset {
    override protected def implicitClock = clock
    override protected def implicitReset = reset.asAsyncReset

    val numLanes = params.numLanes
    val io = IO(new Bundle {
      val phy = Output(new PhyRawIO(numLanes))
      val test = Output(new PhyTestRawIO)
    })

    /** Register fields for bits `lo` to `lo + w - 1` of `r`, 64 at a time:
      * `name` if one field is enough, else `name_0`, `name_1`, ... from the low
      * end.
      */
    def slice(r: UInt, lo: Int, w: Int, name: String): Seq[RegField] = {
      val n = (w + 63) / 64
      (0 until n).map { k =>
        val l = lo + 64 * k
        val h = math.min(lo + w, l + 64) - 1
        val top = r.getWidth - 1
        RegField(
          h - l + 1,
          r(h, l),
          RegWriteFn((valid, data) => {
            when(valid) {
              r := Cat(
                Seq(
                  Option.when(h < top)(r(top, h + 1)),
                  Some(data(h - l, 0)),
                  Option.when(l > 0)(r(l - 1, 0))
                ).flatten
              )
            }
            true.B
          }),
          Some(RegFieldDesc(if (n == 1) name else s"${name}_$k", ""))
        )
      }
    }

    /** A register holding `init`'s bits, read back as `init`'s type. */
    def rawReg[T <: Data](init: T): UInt =
      RegInit(init.litValue.U(init.getWidth.W))

    // SELECTS
    // Bit i of each: that macro's override is on.
    val numTx = numLanes + 6
    val numRxctl = numLanes + 5
    val txDccSel = RegInit(0.U(numTx.W))
    val rxDccSel = RegInit(0.U(numRxctl.W))
    // Debug driver 0, debug driver 1, sideband clock, sideband data
    val driverSel = RegInit(0.U(4.W))
    // PLL8, PLL12, main clock select, TX clock gate, PHY test divider, TX
    // sideband divider
    val clkTileSel = RegInit(0.U(6.W))
    // The PHY's resets, the tester's resets
    val rstSel = RegInit(0.U(2.W))
    // Debug muxes 0 and 1
    val debugMuxSel = RegInit(0.U(PhyTest.NumDebugDrivers.W))

    // THE CLOCKING TILE
    val pll8Reset = (new PllRawPinsIO(coarse = true)).Lit(
      _.loop.reset -> true.B,
      _.loop.auto_en -> ClockingTile.pll8Settings.autoEn.B,
      _.loop.kp -> ClockingTile.pll8Settings.kp.U,
      _.loop.ki -> ClockingTile.pll8Settings.ki.U,
      _.loop.code_init -> ClockingTile.pll8Settings.codeInit.U,
      _.dco.code_byp -> ClockingTile.pll8Settings.codeByp.U,
      _.dco.Dbias -> 0.U,
      _.dco.Dcoarse.get -> ClockingTile.pll8Settings.dcoarse.U
    )
    val pll12Reset = (new PllRawPinsIO(coarse = false)).Lit(
      _.loop.reset -> true.B,
      _.loop.auto_en -> ClockingTile.pll12Settings.autoEn.B,
      _.loop.kp -> ClockingTile.pll12Settings.kp.U,
      _.loop.ki -> ClockingTile.pll12Settings.ki.U,
      _.loop.code_init -> ClockingTile.pll12Settings.codeInit.U,
      _.dco.code_byp -> ClockingTile.pll12Settings.codeByp.U,
      _.dco.Dbias -> 0.U
    )
    // The clock registers' reset values as the tile decodes them: the bypass
    // pin, undivided, no lag; both dividers on their bypass pins and on.
    val mainReset = (new MainClkSelRawPinsIO).Lit(
      _.mainClkSel -> 3.U,
      _.TxClkSel -> 1.U,
      _.TxClkQSel -> 1.U,
      _.TxClkQDiv2PhaseSel -> false.B,
      _.TxClkQDiv2PhaseS2DSel -> true.B,
      _.TxClkQDiv4PhaseSel -> 0.U,
      _.TxClkQDiv4PhaseS2DSel -> true.B
    )
    val gateReset = (new ClkGateRawPinsIO).Lit(
      _.clkEn -> false.B,
      _.clkGateEdgeSel -> false.B,
      _.rst -> false.B
    )
    val phyTestReset = (new PhyTestDivRawPinsIO).Lit(
      _.PLL_sel -> true.B,
      _.sel -> 1.U,
      _.phyTestClkEn -> true.B,
      _.rst -> false.B
    )
    val sbReset = (new SbDivRawPinsIO).Lit(
      _.PLL_sel -> true.B,
      _.sb_sel -> 2.U,
      _.sbClkEn -> true.B,
      _.rst -> false.B
    )
    val pll8 = rawReg(pll8Reset)
    val pll12 = rawReg(pll12Reset)
    val main = rawReg(mainReset)
    val gate = rawReg(gateReset)
    val phyTestDiv = rawReg(phyTestReset)
    val sbDiv = rawReg(sbReset)

    def drive[T <: Data](o: RawOverride[T], sel: Bool, r: UInt): Unit = {
      o.sel := sel
      o.pins := r.asTypeOf(o.pins)
    }
    drive(io.phy.clkTile.pll8, clkTileSel(0), pll8)
    drive(io.phy.clkTile.pll12, clkTileSel(1), pll12)
    drive(io.phy.clkTile.mainClkSel, clkTileSel(2), main)
    drive(io.phy.clkTile.gate, clkTileSel(3), gate)
    drive(io.phy.clkTile.phyTestDiv, clkTileSel(4), phyTestDiv)
    drive(io.phy.clkTile.sbDiv, clkTileSel(5), sbDiv)

    // RESETS, active high, released
    val phyRst = RegInit(0.U((new PhyRstRawPinsIO(numLanes)).getWidth.W))
    drive(io.phy.rst, rstSel(0), phyRst)
    val testRst = RegInit(0.U(3.W))
    drive(io.test.rst, rstSel(1), testRst)

    // PAD DRIVERS: the debug drivers reset off, as their registers do; the
    // sideband drivers full on, as they are tied
    val debugDriver = Seq.fill(PhyTest.NumDebugDrivers)(
      rawReg(PadDriverRawPinsIO.off)
    )
    val sbDriver = Seq.fill(2)(rawReg(PadDriverRawPinsIO.full))
    // DEBUG MUXES: the cell's Gray-coded select, input 0 out of reset
    val debugMux =
      Seq.fill(PhyTest.NumDebugDrivers)(RegInit(0.U(ClkMux.selWidth.W)))
    for (i <- 0 until PhyTest.NumDebugDrivers)
      drive(io.test.debugMux(i), debugMuxSel(i), debugMux(i))
    for (i <- 0 until PhyTest.NumDebugDrivers)
      drive(io.test.debugDriver(i), driverSel(i), debugDriver(i))
    for (i <- 0 until 2)
      drive(
        io.phy.sbDriver(i),
        driverSel(PhyTest.NumDebugDrivers + i),
        sbDriver(i)
      )

    // CORRECTORS, every switch on, in `txctl` and `rxctl` order
    val txDcc = Seq.fill(numTx)(rawReg(DccRawPinsIO.idle))
    for (l <- 0 until numLanes + 4)
      drive(io.phy.txDcc(l), txDccSel(l), txDcc(l))
    drive(io.test.loopbackTxDcc, txDccSel(numLanes + 4), txDcc(numLanes + 4))
    drive(io.test.debugTxDcc, txDccSel(numLanes + 5), txDcc(numLanes + 5))
    val rxDccLanes = (0 until Phy.numRxLanes(numLanes)) :+ (numLanes + 4)
    val rxDcc = rxDccLanes.map(l => l -> rawReg(DccRawPinsIO.idle)).toMap
    for (l <- 0 until Phy.numRxLanes(numLanes))
      drive(io.phy.rxDcc(l), rxDccSel(l), rxDcc(l))
    drive(io.test.loopbackRxDcc, rxDccSel(numLanes + 4), rxDcc(numLanes + 4))

    // REGISTER MAP
    // A bundle's first element sits at its top, so each raw register is
    // carved at its elements' boundaries from the top down: `parts` are
    // (name, width), most significant first.
    def carve(
        r: UInt,
        name: String,
        parts: Seq[(String, Int)]
    ): Seq[RegField] = {
      require(parts.map(_._2).sum == r.getWidth, s"$name: parts don't cover it")
      var hi = r.getWidth
      parts.flatMap { case (n, w) =>
        hi -= w
        slice(r, hi, w, s"${name}_$n")
      }
    }
    def pllFields(r: UInt, name: String, coarse: Boolean): Seq[RegField] = {
      val loop = (new PllLoopPinsIO).getWidth
      carve(r, name, Seq("loop" -> loop, "dco" -> (r.getWidth - loop)))
    }
    val driverParts = Seq(
      "pu" -> PadDriver.DriverSegments,
      "pdB" -> PadDriver.DriverSegments,
      "en" -> 2
    )
    // The corrector's scalars share one field, `misc`
    val dccParts = Seq(
      "enN" -> Dcc.PullDownSwitches,
      "enPB" -> Dcc.PullUpSwitches,
      "misc" -> ((new DccRawPinsIO).getWidth - Dcc.PullDownSwitches -
        Dcc.PullUpSwitches)
    )
    val rstParts = Seq(
      "txTile" -> (numLanes + 4),
      "rxTile" -> Phy.numRxLanes(numLanes),
      "divider" -> 6,
      "rxClkGate" -> 1
    )

    val fields: Seq[RegField] =
      slice(txDccSel, 0, numTx, "txDccRawSel") ++
        slice(rxDccSel, 0, numRxctl, "rxDccRawSel") ++
        slice(driverSel, 0, 4, "driverRawSel") ++
        slice(clkTileSel, 0, 6, "clkTileRawSel") ++
        slice(rstSel, 0, 2, "rstRawSel") ++
        slice(debugMuxSel, 0, PhyTest.NumDebugDrivers, "debugMuxRawSel") ++
        pllFields(pll8, "pll8Raw", coarse = true) ++
        pllFields(pll12, "pll12Raw", coarse = false) ++
        slice(main, 0, main.getWidth, "mainClkSelRaw") ++
        slice(gate, 0, gate.getWidth, "clkGateRaw") ++
        slice(phyTestDiv, 0, phyTestDiv.getWidth, "phyTestDivRaw") ++
        slice(sbDiv, 0, sbDiv.getWidth, "sbDivRaw") ++
        carve(phyRst, "phyRstRaw", rstParts) ++
        slice(testRst, 0, 3, "phyTestRstRaw") ++
        (0 until PhyTest.NumDebugDrivers).flatMap(i =>
          carve(debugDriver(i), s"debugDriverRaw_$i", driverParts)
        ) ++
        (0 until 2).flatMap(i =>
          carve(sbDriver(i), s"sbDriverRaw_$i", driverParts)
        ) ++
        (0 until PhyTest.NumDebugDrivers).flatMap(i =>
          slice(debugMux(i), 0, ClkMux.selWidth, s"debugMuxRaw_$i")
        ) ++
        (0 until numTx).flatMap(l =>
          carve(txDcc(l), s"txDccRaw_$l", dccParts)
        ) ++
        (0 until numRxctl).flatMap { l =>
          rxDcc.get(l) match {
            case Some(r) => carve(r, s"rxDccRaw_$l", dccParts)
            // The N clock bump has no tile: slots that read 0 and ignore
            // writes keep the array's stride
            case None =>
              dccParts.flatMap { case (n, w) =>
                val k = (w + 63) / 64
                (0 until k).map { j =>
                  RegField(
                    math.min(64, w - 64 * j),
                    RegFieldDesc(
                      if (k == 1) s"rxDccRaw_${l}_$n"
                      else s"rxDccRaw_${l}_${n}_$j",
                      "no RX tile, so no corrector"
                    )
                  )
                }
              }
          }
        }

    require(
      fields.size * 8 <= regionSize,
      "the analog override registers outgrew their region"
    )
    val regmap: Seq[(Int, Seq[RegField])] =
      fields.zipWithIndex.map { case (f, i) => (i * 8) -> Seq(f) }
    node.regmap(regmap: _*)
  }
}

object UcieAnalogRegs {

  /** Where this block sits above `UcieTLParams.address`, after the clock
    * registers.
    */
  val offset = 0x11000
}

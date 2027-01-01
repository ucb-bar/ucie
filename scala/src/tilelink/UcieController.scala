package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import edu.berkeley.cs.uciedigital.config.UcieDigitalTopParams
import edu.berkeley.cs.uciedigital.regs.{
  UcieIrqs,
  UcieRegBlock,
  UcieRegDevice,
  UcieSharedRegMapper
}
import edu.berkeley.cs.uciedigital.top.{
  UcieDigitalTop,
  UcieDigitalTopChipIO,
  UcieDigitalTopPhyIO
}
import freechips.rocketchip.diplomacy.AddressSet
import freechips.rocketchip.interrupts.{IntSourceNode, IntSourcePortSimple}
import freechips.rocketchip.prci._
import freechips.rocketchip.regmapper.{RegField, RegFieldDesc}
import freechips.rocketchip.tilelink._
import org.chipsalliance.cde.config.Parameters
import org.chipsalliance.diplomacy.lazymodule._

/** The UCIe controller and its registers (the spec-defined register block and
  * the controls this wrapper adds), on the sideband clock.
  *
  * Its own clock domain, because diplomacy builds every lazy child of
  * [[UcieTL]] on UcieTL's clock, whatever clock the parent asks for.
  */
class UcieController(
    params: UcieTLParams,
    beatBytes: Int,
    digitalParams: UcieDigitalTopParams
)(implicit p: Parameters)
    extends ClockSinkDomain(ClockSinkParameters()) {
  override lazy val desiredName = "UcieController"
  private val regParams = digitalParams.regs
  private val retryW = digitalParams.logPhy.retryW
  val ucieDigital = LazyModule(new UcieDigitalTop(digitalParams))

  // The controller's controls, then the spec registers, at offsets from
  // `UcieTLParams.address`. With the D2D vendor block the spec registers take
  // 32 KB but specBase is 16 KB aligned, so one AddressSet cannot hold them.
  import UcieController.{ctrlBase, specBase}
  val device = new UcieRegDevice(
    "ucie_controller",
    "ucbbar,ucie",
    interrupts = params.includeInterrupts
  )
  val node = TLRegisterNode(
    AddressSet.misaligned(params.address + ctrlBase, specBase - ctrlBase) ++
      AddressSet.misaligned(
        params.address + specBase,
        regParams.allocation.regionSize
      ),
    device,
    "reg/control",
    beatBytes = beatBytes
  )

  // UCIe interrupts, in UcieRegTop's source order. Off by default. They are
  // raised on the sideband clock, so an SoC that connects them crosses them.
  val intNode: Option[IntSourceNode] =
    if (params.includeInterrupts)
      Some(
        IntSourceNode(
          IntSourcePortSimple(
            num = 1,
            sources = UcieIrqs.count,
            resources = device.int
          )
        )
      )
    else None

  override lazy val module = new UcieControllerImpl
  class UcieControllerImpl extends Impl {
    val io = IO(new Bundle {
      val chipFacingIo = new UcieDigitalTopChipIO(digitalParams.protocol)
      // With separateDivClocks set, `clkRst` exists here as it does on
      // UcieDigitalTop. Without it the `<>` below fails on a missing field.
      val phyFacingIo = new UcieDigitalTopPhyIO(
        digitalParams.logPhy.afe,
        digitalParams.logPhy.sideband,
        digitalParams.logPhy.separateDivClocks
      )
      // Tile settings PhyTest keeps under the controller; see
      // `PhySignalTranslation`
      val txEqFromPhyTest = Output(Bool())
      val rxTermFromPhyTest = Output(Bool())
    })
    private val top = ucieDigital.module
    io.chipFacingIo <> top.io.chipFacingIo
    io.phyFacingIo <> top.io.phyFacingIo

    val regmap: Seq[RegField.Map] = withClockAndReset(clock, reset) {
      // pwrGood defaults set so the link can train without sw intervention.
      // linkReset only clears the non-sticky register state.
      val linkReset = RegInit(false.B)
      val pwrGood = RegInit(true.B)
      val retryTrainingAmt = RegInit(0.U(retryW.W))
      top.io.ctrl.linkReset := linkReset
      top.io.ctrl.pwrGood := pwrGood
      top.io.ctrl.retryTrainingAmt := retryTrainingAmt
      // Holds the controller (logical PHY, adapter, protocol layer) in reset,
      // but not these registers or the crossing into them. The controller
      // sees the RX words and the partner's sideband whichever controller
      // owns the lanes. Out of reset while PhyTest or the TL path owns them,
      // it would train against their traffic in the background. Set by the
      // UCIe reset; `setup_ucie_digital` clears it once the controller owns
      // the lanes.
      val controllerRst = RegInit(true.B)
      // Asynchronous, as this domain's reset is, so the controller's flops
      // reset before its clock runs
      val controllerInReset = (reset.asBool || controllerRst).asAsyncReset
      top.reset := controllerInReset

      // MBINIT.REPAIRCLK reports every clock lane as passing without looking,
      // and asks the clock register block for no clock-detect switch, so the
      // RX stays on whatever clock source software set. For a link whose RX
      // software has already moved onto this die's TX clock (`rxClkFromTxQ`,
      // the repair this PHY offers), or a bring-up that wants the switch out
      // of the way. Static: write it with the controller in reset.
      val repairClkBypass = RegInit(false.B)
      top.io.ctrl.repairClkBypass := repairClkBypass

      // Tile settings PhyTest can keep while the controller owns the lanes,
      // each off out of reset, leaving it to the controller. They reach the
      // tiles only, so a write takes effect at once.
      // - Rx termination: PhyTest's `RES_ON` at every rate, in place of the
      //   controller's per-rate table (`rx_term_at_rate`), which sets every
      //   leg on or off.
      // - Tx EQ: PhyTest's EQ segments on every enabled lane, whatever PHY
      //   Control's Tx Eq Enable says.
      // RX word alignment stays the controller's: its training bursts do not
      // keep one word boundary from state to state, so its aligner finds
      // the boundary again on each, which no framing set once can do.
      val rxTermFromPhyTest = RegInit(false.B)
      val txEqFromPhyTest = RegInit(false.B)
      io.rxTermFromPhyTest := rxTermFromPhyTest
      io.txEqFromPhyTest := txEqFromPhyTest

      val regBlockIo = top.io.regBlockIo.get
      val (spec, irqs) =
        UcieRegBlock.build(regBlockIo, reset, regParams, specBase)
      intNode.foreach { n =>
        val (ints, _) = n.out(0)
        ints.zip(irqs.toSeq).foreach { case (i, s) => i := s }
      }
      def control(
          width: Int,
          reg: UInt,
          name: String,
          text: String,
          init: BigInt
      ) = RegField(width, reg, RegFieldDesc(name, text, reset = Some(init)))
      val controls = Seq(
        ctrlBase -> Seq(
          control(
            1,
            linkReset,
            "ucieLinkReset",
            "Clears the registers that aren't sticky while 1. Don't set it " +
              "during a training",
            init = 0
          )
        ),
        (ctrlBase + 8) -> Seq(
          control(
            1,
            pwrGood,
            "uciePwrGood",
            "Power is good. Training waits in RESET while 0",
            init = 1
          )
        ),
        (ctrlBase + 16) -> Seq(
          control(
            retryW,
            retryTrainingAmt,
            "ucieRetryTrainingAmt",
            "How often the hardware starts again after a failed training. " +
              "A write has to cover all 10 bits or it is dropped",
            init = 0
          )
        ),
        (ctrlBase + 24) -> Seq(
          control(
            1,
            controllerRst,
            "ucieControllerRst",
            "Holds the controller in reset. The registers keep their values",
            init = 1
          )
        ),
        (ctrlBase + 32) -> Seq(
          control(
            1,
            repairClkBypass,
            "ucieRepairClkBypass",
            "Reports the clock and Track Lanes as good without a check. " +
              "Write it with the controller in reset",
            init = 0
          )
        ),
        (ctrlBase + 40) -> Seq(
          control(
            1,
            rxTermFromPhyTest,
            "ucieRxTermFromPhyTest",
            "PHY tester sets the Rx termination and not the controller",
            init = 0
          )
        ),
        (ctrlBase + 48) -> Seq(
          control(
            1,
            txEqFromPhyTest,
            "ucieTxEqFromPhyTest",
            "PHY tester sets the Tx equalization and not the controller",
            init = 0
          )
        )
      )
      // Partner reads and writes the spec registers through its mailbox and
      // has to get an answer. The controls above are out of its reach.
      UcieSharedRegMapper.attach(
        node = node,
        target = regBlockIo.sidebandRegTarget,
        legacyMapping = controls,
        ucieMapping = spec,
        ucieMapBase = specBase,
        ucieRegionSize = regParams.allocation.regionSize,
        targetReset = Some(controllerInReset)
      )
      spec ++ controls
    }
  }
}

object UcieController {

  /** Where the controller's own controls sit above `UcieTLParams.address`, just
    * above PhyTest's registers.
    */
  val ctrlBase = 0x3c00

  /** Where the spec-defined registers sit above `UcieTLParams.address`. */
  val specBase = 0x4000
}

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.{SidebandParams, UcieDigitalTopParams}
import edu.berkeley.cs.uciedigital.d2dadapter.D2DAdapter
import edu.berkeley.cs.uciedigital.regs.UcieRegTop
import edu.berkeley.cs.uciedigital.top.UcieRegBridge
import freechips.rocketchip.diplomacy.IdRange
import freechips.rocketchip.prci.{ClockSourceNode, ClockSourceParameters}
import freechips.rocketchip.tilelink.{
  TLClientNode,
  TLMasterParameters,
  TLMasterPortParameters
}
import org.chipsalliance.cde.config.Parameters
import org.chipsalliance.diplomacy.lazymodule._

/** Adapter with the register block, connected as in the top. Software's bus,
  * the interrupts, and the register bridge's sides to the Physical Layer and
  * the Protocol Layer are ports.
  */
class D2DAdapterRegsView(
    params: UcieDigitalTopParams,
    sbParams: SidebandParams,
    separateClocks: Boolean
)(implicit p: Parameters)
    extends LazyModule {
  require(
    !params.regs.includeInterruptNode,
    "The interrupts are pins here, so no node may take them"
  )
  override lazy val desiredName = "D2DAdapterRegsView"

  val regTop = LazyModule(new UcieRegTop(params.regs))
  val busNode = TLClientNode(
    Seq(
      TLMasterPortParameters.v1(
        Seq(TLMasterParameters.v1("software", sourceId = IdRange(0, 1)))
      )
    )
  )
  regTop.node.get := busNode
  val regClock = ClockSourceNode(Seq(ClockSourceParameters()))
  regTop.clockNode := regClock

  override lazy val module = new Impl
  class Impl extends LazyRawModuleImp(this) with DividedClocks {
    def separate = separateClocks

    // Controller reset doesn't change the registers
    override def controllerResets = true

    regClock.out.head._1.clock := clk

    // Bool, as on the chip
    regClock.out.head._1.reset := dom_rst

    def onControllerReset[T](gen: => T): T =
      withClockAndReset(clk, controllerReset.asAsyncReset)(gen)

    val dut = onControllerReset {
      Module(
        new D2DAdapter(
          params.adapter.fdi,
          params.adapter.rdi,
          sbParams,
          params.logPhy.queueDepths,
          regLocators = params.regs.allocation.locators.map {
            case (_, base, size) => (base, size)
          },
          separateDivClocks = separate,
          mbSerializerRatio = params.logPhy.afe.mbSerializerRatio,
          flits = params.adapter.flits,
          packageType = params.regs.packageType
        )
      )
    }
    dut.io.clkRst := clkRst
    val fdi = IO(chiselTypeOf(dut.io.fdi))
    fdi <> dut.io.fdi
    val rdi = IO(chiselTypeOf(dut.io.rdi))
    rdi <> dut.io.rdi
    dut.io.rdi.txLclk := clkRst.txDivClk
    dut.io.rdi.rxLclk := clkRst.rxDivClk

    val bridge = onControllerReset {
      Module(
        new UcieRegBridge(params.regs, params.logPhy.afe, params.logPhy.retryW)
      )
    }
    bridge.io.adapter <> dut.io.regs
    UcieRegBridge.attach(regTop.module.io, bridge.io.regs)

    val bus = IO(Flipped(chiselTypeOf(busNode.out.head._1)))
    busNode.out.head._1 <> bus

    // Link event, link error, training and pl_error
    val irq = IO(Output(Vec(4, Bool())))
    irq := VecInit(
      Seq(
        regTop.module.io.linkEventIrq,
        regTop.module.io.linkErrorIrq,
        regTop.module.io.trainingIrq,
        regTop.module.io.plErrorIrq
      ).map(_.get)
    )
    val ctrl = IO(chiselTypeOf(bridge.io.ctrl))
    ctrl <> bridge.io.ctrl
    val chip = IO(chiselTypeOf(bridge.io.chip))
    chip <> bridge.io.chip
    val phy_ctrl = IO(chiselTypeOf(bridge.io.phyCtrl))
    phy_ctrl <> bridge.io.phyCtrl
    val phy_status = IO(chiselTypeOf(bridge.io.phyStatus))
    phy_status <> bridge.io.phyStatus
    val proto_ctrl = IO(chiselTypeOf(bridge.io.protoCtrl))
    proto_ctrl <> bridge.io.protoCtrl
    val proto_status = IO(chiselTypeOf(bridge.io.protoStatus))
    proto_status <> bridge.io.protoStatus
  }
}

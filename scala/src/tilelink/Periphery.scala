package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import freechips.rocketchip.prci._
import freechips.rocketchip.subsystem.{BaseSubsystem, PBUS, SBUS}
import org.chipsalliance.cde.config.{Parameters, Config}
import freechips.rocketchip.tilelink._
import freechips.rocketchip.diplomacy.AddressSet
import freechips.rocketchip.interrupts.{IntSinkNode, IntSinkPortSimple}
import org.chipsalliance.diplomacy.lazymodule._
import freechips.rocketchip.diplomacy.BundleBridgeSource
import testchipip.soc.{ChipletIO, ChipletLinkWrapper, OffchipSubsystemParams}

trait CanHavePeripheryUcieTL { this: BaseSubsystem =>
  private val pbus = locateTLBusWrapper(PBUS)
  private val sbus = locateTLBusWrapper(SBUS)

  val uciephy = p(UcieTLKey) match {
    case Some(params) => {
      val uciephy =
        params.map(x =>
          LazyModule(
            new UcieTL(
              x,
              Seq(AddressSet(0x0, 0xffffL)),
              pbus.beatBytes,
              pbus.blockBytes
            )(p)
          )
        )

      lazy val uciephy_tlbus =
        params.map(x => locateTLBusWrapper(x.managerWhere))

      for (
        (((ucie, ucie_params), tlbus), n) <- uciephy
          .zip(params)
          .zip(uciephy_tlbus)
          .zipWithIndex
      ) {
        ucie.digitalClockNode := sbus.fixedClockNode
        pbus.coupleTo(s"uciephytest{$n}") {
          ucie.regNode := TLWidthWidget(pbus.beatBytes) := TLBuffer() :=
            TLFragmenter(pbus.beatBytes, pbus.blockBytes) := TLBuffer() := _
        }
      }
      Some(uciephy)
    }
    case None => None
  }
}

// The chiplet-router port for a UCIe link: UcieTL and its bumps, or without a PHY, UcieTLNoPhy
class UcieChipletLink(
    val params: UcieTLParams,
    val sys_params: OffchipSubsystemParams,
    val id: Int
)(implicit p: Parameters)
    extends ChipletLinkWrapper {

  override lazy val desiredName =
    (if (params.phy) "UcieChipletLink" else "UcieNoPhyChipletLink") +
      params.moduleSuffix

  val ucie: LazyModule =
    if (params.phy)
      LazyModule(
        new UcieTL(
          params,
          sys_params.managerRegion,
          sys_params.managerBeatBytes,
          sys_params.managerBlockBytes
        )(p)
      )
    else
      LazyModule(
        new UcieTLNoPhy(
          params,
          sys_params.managerRegion,
          sys_params.managerBeatBytes,
          sys_params.managerBlockBytes
        )(p)
      )

  val ucieTL: Option[UcieTL] = Some(ucie).collect { case u: UcieTL => u }

  val ucieNoPhy: Option[UcieTLNoPhy] =
    Some(ucie).collect { case u: UcieTLNoPhy => u }

  val client_node: TLClientNode =
    ucieTL.map(_.clientNode).getOrElse(ucieNoPhy.get.clientNode)
  val manager_node: TLManagerNode =
    ucieTL.map(_.managerNode).getOrElse(ucieNoPhy.get.managerNode)
  // The router attaches a bare `TLRegisterNode`, but UcieTL's register port
  // is a crossbar in front of three. Attach `regNode` to a control bus
  // yourself.
  val control_manager_node: Option[TLRegisterNode] = None
  val clock_node: Option[ClockNode] = ucieTL.map(_.digitalClockNode)
  val top_IO: BundleBridgeSource[ChipletIO] = BundleBridgeSource(() =>
    if (params.phy)
      new UcieBumpsIO(params.numLanes, params.hasTxDebugLane, params.hasZqCal)
    else new UciePacketIO(ucieNoPhy.get.protocol.frameBits)
  )

  // UcieTL's register port, synchronous to this link's clock
  def regNode: TLInwardNode = {
    require(params.phy, s"UCIe link $id has no PHY, so no register port")
    ucieTL.get.regNode
  }

  override lazy val module = new UcieChipletLinkImpl(this)
}

class UcieChipletLinkImpl(outer: UcieChipletLink) extends LazyModuleImp(outer) {
  val io = outer.top_IO.out(0)._1
  io match {
    case io: UcieBumpsIO  => outer.ucieTL.get.module.io <> io
    case io: UciePacketIO => io <> outer.ucieNoPhy.get.module.io
    case _ => throw new Exception(s"IO unsupported for UCIe: ${io.getClass}")
  }
}

class WithUcieTL(params: Seq[UcieTLParams])
    extends Config((site, here, up) => { case UcieTLKey =>
      Some(params)
    })

class WithUcieTLDefaultModels
    extends Config((site, here, up) => { case UcieTLKey =>
      up(UcieTLKey, site).map(u => u.map(_.copy(includeDefaultModels = true)))
    })

class RTLHarness(ucie: => UcieTL)(implicit p: Parameters) extends LazyModule {
  val clockNode = ClockSourceNode(Seq(ClockSourceParameters()))
  val node = TLClientNode(
    Seq(
      TLMasterPortParameters.v1(
        clients = Seq(
          TLMasterParameters.v1(
            name = "dummy-node"
          )
        )
      )
    )
  )
  val ucieTL = LazyModule(ucie)
  // Counterparts for the mainband ports. Reusing the UcieTL node parameters keeps the negotiated
  // edges identical to a direct `managerNode := clientNode` loopback.
  val mbClientNode = TLClientNode(ucieTL.clientNode.portParams)
  val mbManagerNode = TLManagerNode(ucieTL.managerNode.portParams)

  ucieTL.digitalClockNode := clockNode
  ucieTL.regNode := node
  ucieTL.managerNode := mbClientNode
  mbManagerNode := ucieTL.clientNode
  val irqNode = ucieTL.intNode.map { irqs =>
    val sink = IntSinkNode(IntSinkPortSimple())
    sink := irqs
    sink
  }

  // Bring every diplomatic port out to the top level so that the logic behind them is not
  // optimized out of UcieTL.
  val io_reg = InModuleBody { node.makeIOs() }
  val io_mb_in = InModuleBody { mbClientNode.makeIOs() }
  val io_mb_out = InModuleBody { mbManagerNode.makeIOs() }
  val io_irq = InModuleBody { irqNode.map(_.makeIOs()) }

  lazy val module = new Impl
  class Impl extends LazyModuleImp(this) {
    ucieTL.module.io := DontCare
    dontTouch(ucieTL.module.io)
    for (o <- clockNode.out) {
      o._1.clock := clock
      o._1.reset := reset
    }
    val regmap = ucieTL.module.regmap
  }
}

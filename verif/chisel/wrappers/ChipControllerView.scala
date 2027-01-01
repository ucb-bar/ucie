package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.UcieDigitalTopParams
import edu.berkeley.cs.uciedigital.tilelink.{
  UcieController,
  UcieTL,
  UcieTLParams
}
import freechips.rocketchip.diplomacy.IdRange
import freechips.rocketchip.prci.{ClockSourceNode, ClockSourceParameters}
import freechips.rocketchip.tilelink.{
  TLClientNode,
  TLMasterParameters,
  TLMasterPortParameters
}
import org.chipsalliance.cde.config.Parameters
import org.chipsalliance.diplomacy.lazymodule._

/** Controller as on the chip, with its registers on software's bus. The chip's
  * own controls are on that bus too, and one of them holds the layers in reset.
  */
class ChipControllerView(chip: UcieTLParams, params: UcieDigitalTopParams)(
    implicit p: Parameters
) extends LazyModule {
  override lazy val desiredName = "ChipControllerView"

  val controller = LazyModule(
    new UcieController(chip, UcieTL.regBeatBytes, params)
  )
  val busNode = TLClientNode(
    Seq(
      TLMasterPortParameters.v1(
        Seq(TLMasterParameters.v1("software", sourceId = IdRange(0, 1)))
      )
    )
  )
  val clockNode = ClockSourceNode(Seq(ClockSourceParameters()))
  controller.node := busNode
  controller.clockNode := clockNode

  override lazy val module = new Impl
  class Impl extends LazyRawModuleImp(this) {
    val clk = IO(Input(Clock()))
    val rst = IO(Input(Bool()))
    clockNode.out.head._1.clock := clk

    // Asynchronous, as on the chip
    clockNode.out.head._1.reset := rst.asAsyncReset

    val bus = IO(Flipped(chiselTypeOf(busNode.out.head._1)))
    busNode.out.head._1 <> bus
    private val ends: Bundle = controller.module.io
    val pins = IO(chiselTypeOf(ends))
    pins <> ends
  }
}

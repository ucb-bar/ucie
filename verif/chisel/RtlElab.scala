package edu.berkeley.cs.uciedigital.verif

import chisel3._
import circt.stage.ChiselStage
import edu.berkeley.cs.uciedigital.config.{SettingsText, UcieDigitalTopParams}
import edu.berkeley.cs.uciedigital.tilelink._
import freechips.rocketchip.diplomacy.AddressSet
import freechips.rocketchip.interrupts.{IntSinkNode, IntSinkPortSimple}
import freechips.rocketchip.prci.{ClockSourceNode, ClockSourceParameters}
import freechips.rocketchip.subsystem.WithoutTLMonitors
import freechips.rocketchip.tilelink._
import org.chipsalliance.cde.config.Parameters
import org.chipsalliance.diplomacy.lazymodule._

/** Writes the Verilog that a chip takes, for `make rtl`. The controller follows
  * the build settings. The complete IP comes only with the default settings, as
  * the serializer ratio of this repository's PHY is fixed.
  */
object RtlElab {
  private val firtoolOpts = Array(
    "--disable-all-randomization",
    "--strip-debug-info",
    "--lowering-options=disallowLocalVariables",
    "--disable-layers=Verification"
  )

  /** Controller, with every port brought out to the top. */
  private class ControllerTop(digital: UcieDigitalTopParams)(implicit
      p: Parameters
  ) extends LazyModule {
    override lazy val desiredName = "UcieControllerTop"

    val clockNode = ClockSourceNode(Seq(ClockSourceParameters()))
    val node = TLClientNode(
      Seq(TLMasterPortParameters.v1(Seq(TLMasterParameters.v1("registers"))))
    )
    val controller = LazyModule(
      new UcieController(
        UcieTLParams(includeInterrupts = digital.regs.includeInterruptNode),
        UcieTL.regBeatBytes,

        // UcieController itself has the register port
        digital.copy(regs =
          digital.regs.copy(
            includeRegNode = false,
            includeInterruptNode = false
          )
        )
      )
    )
    controller.clockNode := clockNode
    controller.node := node
    val io_registers = InModuleBody { node.makeIOs() }
    val interruptSink = controller.intNode.map { source =>
      val sink = IntSinkNode(IntSinkPortSimple())
      sink := source
      sink
    }

    lazy val module = new Impl
    class Impl extends LazyModuleImp(this) {
      val io = IO(chiselTypeOf(controller.module.io))
      io <> controller.module.io
      interruptSink.foreach { sink =>
        val lines = sink.in.head._1
        IO(Output(chiselTypeOf(lines))).suggestName("interrupts") := lines
      }
      clockNode.out.foreach { case (source, _) =>
        source.clock := clock

        // Asynchronous, as on the chip
        source.reset := reset.asAsyncReset
      }
    }
  }

  private def emit(out: os.Path, gen: => RawModule): Unit = {
    os.remove.all(out)
    ChiselStage.emitSystemVerilogFile(
      gen,
      args = Array("--target-dir", out.toString),
      firtoolOpts = firtoolOpts ++ Array("--split-verilog", "-o", out.toString)
    )
  }

  def main(args: Array[String]): Unit = {
    val Array(outDir, settings) = args
    val out = os.Path(outDir)
    implicit val p: Parameters = new WithoutTLMonitors
    emit(
      out / "controller",
      LazyModule(
        new ControllerTop(SettingsText.parse(settings).topParams)
      ).module
    )
    if (settings.isEmpty)
      emit(
        out / "ucie_tl",
        LazyModule(
          new RTLHarness(
            new UcieTL(UcieTLParams(), Seq(AddressSet(0x0, 0xffffL)), 32, 32)
          )
        ).module
      )
  }
}

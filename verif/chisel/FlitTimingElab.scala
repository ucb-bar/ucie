package edu.berkeley.cs.uciedigital.verif

import circt.stage.ChiselStage
import edu.berkeley.cs.uciedigital.config.SettingsText

/** Builds the modules for the timing run of the flit formats. */
object FlitTimingElab {
  def main(args: Array[String]): Unit = {
    val Array(outDir, settings) = args
    val s = SettingsText.parse(settings)
    Seq(
      "flit_tx_256b" ->
        (() => new wrappers.FlitTxTimingView(s.afeParams, s.rdiParams)),
      "flit_rx_256b" ->
        (() => new wrappers.Flit256BRxTimingView(s.afeParams, s.rdiParams)),
      "flit_rx_68b" ->
        (() => new wrappers.Flit68BRxTimingView(s.afeParams, s.rdiParams))
    ).foreach { case (name, gen) =>
      ChiselStage.emitSystemVerilogFile(
        gen(),
        args = Array("--target-dir", s"$outDir/$name"),
        firtoolOpts = Array(
          "--disable-all-randomization",
          "--strip-debug-info",
          "--lowering-options=disallowLocalVariables",
          "--disable-layers=Verification"
        )
      )
    }
  }
}

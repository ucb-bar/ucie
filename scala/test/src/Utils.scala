package edu.berkeley.cs.uciedigital

import os.Path
import java.nio.file.Paths
import svsim.verilator.Backend.CompilationSettings
import org.chipsalliance.cde.config.Parameters
import chisel3.RawModule
import circt.stage.ChiselStage
import edu.berkeley.cs.uciedigital.tilelink.SimTop

/** Abstraction level of the analog PHY models a simulation is built against.
  *
  * Each level is a directory under `verilog/models` with a complete set of
  * analog cells, compiled with the level-independent `verilog/common`.
  * `verilog/README.md` describes their shared contract and how they differ.
  * With no level, the behavioral models in `scala/resources/vsrc` are used, as
  * a Verilator build needs.
  */
sealed abstract class AmsLevel(val dirName: String)

object AmsLevel {

  /** Finite driver slew and a reference comparison: the least that puts an eye
    * in front of the receiver, and so the least that can be trained against.
    */
  case object Eye extends AmsLevel("eye")

  /** The front end as it is built, down to the switched-capacitor sampler and
    * the segments of the drivers.
    */
  case object Circuit extends AmsLevel("circuit")
}

object Utils {

  /** Whether the analog runs model lane to lane clock skew.
    *
    * The skew model is a real distribution tree (eighty analog clock nets) and
    * takes several times as long to run as the plain fanout. It is off unless a
    * run tests the per-lane delay trim that corrects the skew. With the fanout
    * every lane's clock is identical, which is right for a digital run and good
    * enough for a sweep that only places the sampling point.
    */
  val clkSkew: Boolean = false

  val root = Path(
    Paths.get(sys.env("MILL_TEST_RESOURCE_DIR")).toAbsolutePath
  ) / os.up / os.up
  val buildRoot = root / "build"
  val verilogSrcDir = root / os.up / "verilog"
  val verilogCommonDir = verilogSrcDir / "common"
  val verilogModelsDir = verilogSrcDir / "models"
  val defaultVsrcDir = root / "resources" / "vsrc"
  val constants = verilogSrcDir / "constants.vams"
  val xceliumDir = root / os.up / "xcelium"
  val controlFile = xceliumDir / "amscf.scs"
  val probeFile = xceliumDir / "probe.tcl"

  // The analog behavioral models trip Verilator lint warnings (for example,
  // the serializer model drives its shift register and divided clock from
  // more than one always block), and warnings are fatal by default. Timing is
  // on so the models' delays apply, as they do in every other simulator.
  val quietVerilatorSettings =
    CompilationSettings.default
      .withDisableFatalExitOnWarnings(true)
      .withTiming(Some(CompilationSettings.Timing.TimingEnabled))

  /** For a design with a lane tile, whose model has delays: Verilator 5 rejects
    * them unless timing is on.
    */
  val timedVerilatorSettings =
    quietVerilatorSettings.withTiming(
      Some(CompilationSettings.Timing.TimingEnabled)
    )

  val verilatorSettings =
    CompilationSettings.default
      .withDisableFatalExitOnWarnings(true)
      .withTiming(Some(CompilationSettings.Timing.TimingEnabled))
      .withTraceStyle(
        Some(
          svsim.verilator.Backend.CompilationSettings
            .TraceStyle(
              svsim.verilator.Backend.CompilationSettings.TraceKind.Vcd,
              traceUnderscore = true,
              maxArraySize = Some(2048),
              maxWidth = Some(2048),
              traceDepth = Some(2048)
            )
        )
      )

  def writeSourceFilesList(path: Path, sourceFiles: Seq[Path]) = {
    os.makeDir.all(path / os.up)
    os.write.over(path, sourceFiles.map(_.toString).mkString("\n"))
  }

  def writeVerilatorSimScript(
      path: Path,
      topModule: String,
      sourceFilesList: Path,
      incDirs: Seq[Path] = Seq.empty
  ) = {
    os.makeDir.all(path / os.up)
    os.write.over(
      path,
      s"""#!/bin/bash
set -ex -o pipefail
verilator \\
  --cc \\
  --exe \\
  --build \\
  --main \\
  -o ../simulation \\
  -j 0 \\
  --top-module ${topModule} \\
  --Mdir verilated-sources \\
  --assert \\
  --trace \\
  --timing \\
  --max-num-width 1048576 \\${incDirs
          .map(dir => s"\n  +incdir+$dir \\")
          .mkString("")}
  --vpi \\
  +define+layer$$Verification$$Assert$$Temporal \\
  +define+layer$$Verification$$Assume$$Temporal \\
  +define+layer$$Verification$$Cover$$Temporal \\
  -Wno-fatal \\
  -CFLAGS "$${CXXFLAGS:- } -std=c++17" \\
  -LDFLAGS "$${LDFLAGS:- }" \\
  -F ${sourceFilesList.toString} > >(tee -a verilator.out) 2> >(tee -a verilator.err >&2)
./simulation > >(tee -a simulation.out) 2> >(tee -a simulation.err >&2)
"""
    )
    path.toIO.setExecutable(true)
  }

  /** VCS with every unreset register and memory starting at X, and
    * X-propagation, so an X reaching a condition propagates instead of picking
    * a branch. A test then fails if it depends on a register with no reset.
    */
  def writeVcsXInitSimScript(
      path: Path,
      topModule: String,
      sourceFilesList: Path,
      incDirs: Seq[Path] = Seq.empty
  ) = writeVcsScript(path, topModule, sourceFilesList, incDirs, xInit = true)

  def writeVcsSimScript(
      path: Path,
      topModule: String,
      sourceFilesList: Path,
      incDirs: Seq[Path] = Seq.empty
  ) = writeVcsScript(path, topModule, sourceFilesList, incDirs, xInit = false)

  private def writeVcsScript(
      path: Path,
      topModule: String,
      sourceFilesList: Path,
      incDirs: Seq[Path],
      xInit: Boolean
  ) = {
    // With X initial values, an assertion on a clock that has an edge at time
    // 0 sees its reset still X, before the driver asserts it. So assertions
    // neither print nor stop at time 0, only. The defines go in a file compiled
    // first: VCS's wrapper script re-evaluates its arguments, which breaks a `$`
    // or a parenthesis.
    val xDefines = path / os.up / "x_init_defines.sv"
    if (xInit) {
      os.makeDir.all(path / os.up)
      os.write.over(
        xDefines,
        "`define STOP_COND ($time > 0)\n`define ASSERT_VERBOSE_COND ($time > 0)\n"
      )
    }
    val xSources = if (xInit) s"$xDefines " else ""
    val initFlags =
      if (xInit) "-xprop=tmerge"
      else
        "+define+RANDOMIZE_MEM_INIT +define+RANDOMIZE_REG_INIT +define+RANDOMIZE_GARBAGE_ASSIGN +define+RANDOMIZE_INVALID_ASSIGN"
    os.makeDir.all(path / os.up)
    // `-Xcflags` passes flags to the C that VCS generates and compiles itself,
    // which `-CFLAGS` does not reach. Its `rmapats.c` calls undeclared runtime
    // functions, an error since GCC 14. This flag makes it a warning again,
    // which VCS's `-w` silences. Older GCCs accept the flag too. `-Xcflags` is
    // undocumented; only `$VCS_HOME/bin/vcs` describes it. `-exitstatus` makes
    // the simulation exit nonzero after `$fatal` or `$error`, so a failed run
    // fails the test.
    os.write.over(
      path,
      s"""#!/bin/bash
set -ex -o pipefail
vcs \\
  -full64 -j16 -fgp \\
  -Xcflags=-Wno-error=implicit-function-declaration \\
  -CFLAGS "$$CXXFLAGS -std=c++17" \\
  -LDFLAGS "$$LDFLAGS" \\
  -notice -line +lint=all,noVCDE,noONGS,noUI -error=PCWM-L -error=noZMMCM \\
  -timescale=1ps/100fs -quiet -q +rad +vcs+lic+wait +vc+list \\
  $xSources-f ${sourceFilesList.toString} -sverilog +systemverilogext+.sv+.svi+.svh+.svt -assert svaext +libext+.sv +v2k +verilog2001ext+.v95+.vt+.vp +libext+.v \\
  -debug_access+all -kdb -lca \\
  -top $topModule \\${incDirs.map(dir => s"\n  +incdir+$dir \\").mkString("")}
  +define+layer$$Verification$$Assert$$Temporal \\
  +define+layer$$Verification$$Assume$$Temporal \\
  +define+layer$$Verification$$Cover$$Temporal \\
  +define+VCS +define+FSDB $initFlags \\
  -o simulation -Mdir=vcs-sources > >(tee -a vcs.out) 2> >(tee -a vcs.err >&2)
lines_before=$$(wc -l < simulation.out 2>/dev/null || echo 0)
./simulation +fsdbfile=waveform.fsdb -exitstatus > >(tee -a simulation.out) 2> >(tee -a simulation.err >&2)
# VCS exits 0 after a `$$fatal` or `$$error`, so fail on its message instead.
# The log is appended to, so only this run's lines count.
if tail -n +$$((lines_before + 1)) simulation.out | grep -qE '^(Fatal|Error): '; then
  echo "the simulation reported an error; see simulation.out" >&2
  exit 1
fi
"""
    )
    path.toIO.setExecutable(true)
  }

  def writeXrunSimScript(
      path: Path,
      topModule: String,
      sourceFilesList: Path,
      incDirs: Seq[Path] = Seq.empty
  ): Unit = writeXrunSimScriptWith(probeFile)(
    path,
    topModule,
    sourceFilesList,
    incDirs
  )

  /** [[writeXrunSimScript]] with `input` as the Tcl the simulator runs.
    * `probe.tcl` dumps every signal and stops at 200 us; a longer test passes
    * its own. `defines` are passed to the compile as `-define`s, `plusargs`
    * (each with its `+`) to the run.
    *
    * xrun exits with 0 when a time limit stops it, so the script fails unless
    * the test reached its `$finish`.
    */
  def writeXrunSimScriptWith(
      input: Path,
      defines: Seq[String] = Seq.empty,
      plusargs: Seq[String] = Seq.empty
  )(
      path: Path,
      topModule: String,
      sourceFilesList: Path,
      incDirs: Seq[Path]
  ): Unit = {
    os.makeDir.all(path / os.up)
    // `-sysv_ext +.v` compiles `.v` files as SystemVerilog, like `-sverilog`
    // for VCS: some behavioral models use SystemVerilog in a `.v` file, such
    // as the `timeunit` in `main_clk_sel_core.v`. Not `-sv`, which would also
    // treat the `.vams` models and their disciplines as SystemVerilog.
    //
    // The console copy of the output drops unprintable bytes; the logs keep
    // them. Xcelium's AMS activity statistics can print raw memory for an
    // instance name, and an escape byte there crashed Mill's log prefixer,
    // which then stopped reading and hung the test after it passed.
    os.write.over(
      path,
      s"""#!/bin/bash
set -ex -o pipefail
printable() { LC_ALL=C sed -u 's/[^[:print:][:blank:]]//g'; }
xrun \\
  -allowredefinition \\
  -dmsaoi \\
  -sv_ms \\
  -sysv_ext +.v \\
  -timescale 1ps/100fs \\
  -spectre_args "+preset=mx +mt=32 -ahdllint=warn" \\
  -access +rwc \\
  -top $topModule \\
  -input ${input.toString} \\${incDirs
          .map(dir => s"\n  -incdir $dir \\")
          .mkString("")}
  -define layer$$Verification$$Assert$$Temporal \\
  -define layer$$Verification$$Assume$$Temporal \\
  -define layer$$Verification$$Cover$$Temporal \\
  -define RANDOMIZE_MEM_INIT -define RANDOMIZE_REG_INIT -define RANDOMIZE_GARBAGE_ASSIGN -define RANDOMIZE_INVALID_ASSIGN \\
${if (clkSkew) "  -define UCIE_CLK_SKEW \\\n" else ""}${defines
          .map(d => s"  -define $d \\\n")
          .mkString}${plusargs
          .map(a => s"  $a \\\n")
          .mkString}  -f ${sourceFilesList.toString} \\
  > >(tee -a xrun.out | printable) 2> >(tee -a xrun.err | printable >&2)
grep -a -q -F 'Simulation complete via $$finish' xrun.log || {
  echo 'the simulation stopped before the test called $$finish' >&2
  exit 1
}
"""
    )
    path.toIO.setExecutable(true)
  }

  /** Finds source files within a given source directory with the given file
    * extensions.
    *
    * Packages come first, since a simulator compiles files in the order given
    * and a package must be compiled before anything that imports it. No other
    * ordering is needed.
    */
  def getSourceFiles(
      sourceDir: Path,
      fileExtensions: Seq[String] = Seq(".v", ".sv", ".cc", ".vams")
  ): Seq[Path] = {
    os
      .walk(sourceDir)
      .filter(os.isFile)
      .filter(path => fileExtensions.exists(ext => path.last.endsWith(ext)))
      .sortBy(path => !path.last.endsWith("_pkg.sv"))
  }

  /** Elaborates `dut`, writes a script that simulates it, and runs it.
    *
    * `amsLevel` selects the analog PHY models to build against. `None` keeps
    * the behavioral models in `scala/resources/vsrc`, the only ones Verilator
    * can build. See `verilog/README.md`.
    *
    * `swapModels` compiles another file in place of a model the design adds,
    * named as in `scala/resources/vsrc`. `extraModels` are compiled ahead of
    * the design, so they may hold packages. Both are empty unless a test asks.
    */
  def simulate[T <: RawModule](
      dut: => T,
      writeSimScript: (Path, String, Path, Seq[Path]) => Unit,
      workDir: Path,
      amsLevel: Option[AmsLevel] = None,
      swapModels: Map[String, Path] = Map.empty,
      extraModels: Seq[Path] = Seq.empty
  )(implicit p: Parameters) = {
    val sourceDir = workDir / "src"
    os.remove.all(sourceDir)
    os.makeDir.all(sourceDir)
    val simDir = workDir / "sim"
    var topModule: String = "SimTop"
    ChiselStage.emitSystemVerilogFile(
      {
        val d = dut
        topModule = d.getClass.getSimpleName
        d
      },
      args = Array(
        "--target-dir",
        sourceDir.toString
      )
    )
    val emitted = getSourceFiles(sourceDir)
    swapModels.keys.foreach { m =>
      require(
        emitted.exists(_.last == m),
        s"`swapModels` names $m, which the design does not add"
      )
    }
    val sourceFiles =
      extraModels ++ emitted.map(f => swapModels.getOrElse(f.last, f)) ++ {
        amsLevel match {
          case Some(level) =>
            val xceliumHome = Path(sys.env("XCELIUM_HOME"))
            val disciplines =
              xceliumHome / "tools.lnx86/spectre/etc/ahdl/disciplines.vams"
            val constants =
              xceliumHome / "tools.lnx86/spectre/etc/ahdl/constants.vams"
            // Behavioral models kept in an AMS build, because `verilog/` has no
            // model of these cells. The rest of `defaultVsrcDir` is left out so
            // the AMS model of each cell is used instead.
            val defaultModels = Seq(
              "ucie_clk_dist_network.sv",
              "clk_sync_gate_rst.v",
              "Divider16_TX.v",
              "Divider16_RX.v",
              "hexadecture_gen_rst.v",
              "mux16to1.v",
              "pll8g_top.v",
              "pll12g_top.v",
              "psij_tracker_top_split.v",
              // Instantiates the shim's `RX_EDIT_DCC` and the tracker above.
              "RX_with_psij_tracker_top.v",
              "psij_pll_top.v",
              "main_clk_sel_core.v",
              "global_delayline_gate.v",
              "global_delayline_v6.v",
              "phytest_div_core.v",
              "sb_div_core.v",
              "clock_receiver_v2.v",
              "sb_rx.v",
              "ucie_rst_sync.v",
              // The lane tiles' duty-cycle corrector, which the shims in
              // `verilog/common` instantiate as the tile models do, and
              // the controller beside each tile.
              "dcc.v",
              "dcc_cal.v",
              // The ZQ calibration macro. Its controller, `zq_cal_ctrl.v`, is
              // RTL that every build takes as it is, so it is not listed.
              "ZQ_CAL.v"
            )
            // A renamed file leaves a dangling entry here that shows up only as
            // `*SE,FILEMIS` when a simulator runs, after compile, scalafmt and
            // every CI step have passed. Fail here instead.
            defaultModels.foreach { m =>
              require(
                os.exists(defaultVsrcDir / m),
                s"`defaultModels` names $m, which is not in $defaultVsrcDir"
              )
            }
            Seq(
              disciplines,
              constants,
              controlFile,
              Utils.constants
            ) ++ getSourceFiles(verilogCommonDir) ++
              getSourceFiles(verilogModelsDir / level.dirName) ++
              defaultModels.map(module => defaultVsrcDir / module)
          case None => Seq.empty
        }
      }

    val sourceFilesList = simDir / "sourceFiles.F"
    val simScript = simDir / "simulate.sh"

    writeSourceFilesList(sourceFilesList, sourceFiles)

    writeSimScript(
      simScript,
      topModule,
      sourceFilesList,
      os.walk(sourceDir).filter(os.isDir) ++ Seq(sourceDir) ++ {
        // `constants.vams` is `\`include`d by the models, so the directory
        // holding it has to be on the include path.
        amsLevel.map(_ => verilogSrcDir).toSeq
      }
    )

    os.proc(
      "/bin/bash",
      simScript
    ).call(stdout = os.Inherit, stderr = os.Inherit, cwd = simDir)
  }

}

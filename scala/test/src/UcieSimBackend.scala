/*
  Description:
    Simulator backend selector for all ChiselSim tests, applied invisibly via
    the per-package `package object`s defined at the bottom of this file, so
    test classes need no modification.

      ./mill test                              -> Verilator (default, fast)
      UCIE_SIM_BACKEND=vcs ./mill test         -> VCS with coverage (-cm ...),
                                                  one simulation.vdb per test under
                                                  build/chiselsim/<Test>/<scenario>/workdir-vcs/

    Merge/view coverage: see verdi_coverage/run_verdi_coverage.sh.
 */

package edu.berkeley.cs.uciedigital

import chisel3.simulator.HasSimulator
import svsim.CommonCompilationSettings
import svsim.CommonCompilationSettings.Timescale

object UcieSimBackend {
  // VCS with coverage, built with `common`.
  private def vcs(common: CommonCompilationSettings): HasSimulator = {
    val cov = svsim.vcs.Backend.CoverageSettings(
      line = true,
      cond = false,
      fsm = true,
      tgl = false,
      branch = true,
      `assert` = true
    )
    HasSimulator.simulators.vcs(
      common,
      svsim.vcs.Backend.CompilationSettings(
        // compile-time -cm: instruments the design
        coverageSettings = cov,
        // run-time -cm: actually records coverage into the vdb testdata
        simulationSettings = svsim.vcs.Backend.SimulationSettings(
          coverageSettings = cov
        ),
        waitForLicenseIfUnavailable = true
      )
    )
  }

  def fromEnv: HasSimulator = {
    sys.env.get("UCIE_SIM_BACKEND") match {
      case Some("vcs") => vcs(CommonCompilationSettings())
      case _           => HasSimulator.default // Verilator
    }
  }

  /** For a test with its own Verilator settings: VCS under
    * `UCIE_SIM_BACKEND=vcs`, as above, and otherwise Verilator with `settings`.
    */
  def orVerilator(
      settings: svsim.verilator.Backend.CompilationSettings
  ): HasSimulator = sys.env.get("UCIE_SIM_BACKEND") match {
    case Some("vcs") => fromEnv
    case _ => HasSimulator.simulators.verilator(verilatorSettings = settings)
  }

  /** Like `orVerilator`, for a design with a delivered lane tile, whose model
    * sets `timeprecision 1fs`. A ChiselSim timestep is the timescale's
    * precision on VCS, but on Verilator the finest precision in the design,
    * which the tile's model makes 1 fs. At svsim's default timescale, 1 ns /
    * 100 ps, a Verilator clock runs 100,000 times faster than a VCS one, and
    * far faster than the tile's delays. So both get a 1 fs precision, with a
    * unit of ten timesteps as in the default: register randomization fires one
    * unit in, inside the reset ChiselSim applies first, which steps the clock
    * by ten timesteps. Step the clock with `timedPeriod`.
    */
  def timed(
      settings: svsim.verilator.Backend.CompilationSettings
  ): HasSimulator = {
    val common = CommonCompilationSettings(
      defaultTimescale = Some(
        Timescale(
          Timescale.Time(Timescale.Magnitude.Ten, Timescale.Unit.fs),
          Timescale.Time(Timescale.Magnitude.One, Timescale.Unit.fs)
        )
      )
    )
    sys.env.get("UCIE_SIM_BACKEND") match {
      case Some("vcs") => vcs(common)
      case _           => HasSimulator.simulators.verilator(common, settings)
    }
  }

  /** A 1 ns clock period in `timed` timesteps, for `clock.step`. */
  val timedPeriod: Int = 1000000
}

package object d2dadapter {
  implicit def ucieSimulator: HasSimulator = UcieSimBackend.fromEnv
}

package object logphy {
  implicit def ucieSimulator: HasSimulator = UcieSimBackend.fromEnv
}

package object phy {
  implicit def ucieSimulator: HasSimulator = UcieSimBackend.fromEnv
}

package object sideband {
  implicit def ucieSimulator: HasSimulator = UcieSimBackend.fromEnv
}

package object utils {
  implicit def ucieSimulator: HasSimulator = UcieSimBackend.fromEnv
}

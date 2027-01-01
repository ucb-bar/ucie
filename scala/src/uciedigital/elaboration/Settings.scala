package edu.berkeley.cs.uciedigital.elaboration

/** Options for firtool, which only change how readable the Verilog is. */
object Settings {
  // No randomization blocks and no source locations
  val stripped: Array[String] = Array(
    "-O=debug",
    "--disable-all-randomization",
    "--strip-debug-info",
    "--lowering-options=disallowLocalVariables"
  )

  // Keeps the source locations, to compare a module with its Scala source
  val withSourceLocations: Array[String] = Array(
    "-O=debug",
    "--lowering-options=disallowLocalVariables",
    "--lowering-options=locationInfoStyle=wrapInAtSquareBracket"
  )

  // `stripped` without `-O=debug`, for the D2D Adapter and the Protocol Layer
  val production: Array[String] = Array(
    "--disable-all-randomization",
    "--strip-debug-info",
    "--lowering-options=disallowLocalVariables"
  )
}

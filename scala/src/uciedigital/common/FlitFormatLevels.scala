package edu.berkeley.cs.uciedigital.common

import chisel3._

/** Flit format in use, one level per format. All low means Raw Format. Formats
  * that aren't built are constant 0, so synthesis removes their logic.
  */
class FlitFormatLevels(val formats: Set[Int]) extends Bundle {
  import FlitFormatNumber._

  val flit68 = Option.when(formats.contains(Flit68B))(Bool())
  val endHeader = Bool()
  val startHeader = Bool()
  val latOpt = Bool()
  val latOptOptional = Bool()

  private def built(format: Int, level: Bool): Bool =
    if (formats.contains(format)) level else false.B

  // Only the formats that are built
  def levels: Seq[(Int, Bool)] = flit68.map(Flit68B -> _).toSeq ++ Seq(
    Std256BEndHeader -> endHeader,
    Std256BStartHeader -> startHeader,
    LatOpt256B -> latOpt,
    LatOpt256BOptionalBytes -> latOptOptional
  ).filter { case (format, _) => formats.contains(format) }

  def isFlit: Bool = levels.map(_._2).foldLeft(false.B)(_ || _)
  def is68B: Bool = flit68.getOrElse(false.B)

  def only256B: FlitFormatLevels = {
    val rest = Wire(new FlitFormatLevels(formats - Flit68B))
    rest.endHeader := endHeader
    rest.startHeader := startHeader
    rest.latOpt := latOpt
    rest.latOptOptional := latOptOptional
    rest
  }

  def headerAtEnd: Bool = built(Std256BEndHeader, endHeader)

  // Each half has its own CRC
  def halvesAlone: Bool =
    built(LatOpt256B, latOpt) || built(LatOpt256BOptionalBytes, latOptOptional)

  // Spec's number, 1 for Raw Format
  def number: UInt = levels.foldLeft(1.U(3.W)) { case (rest, (format, level)) =>
    Mux(level, format.U(3.W), rest)
  }

  def isAny(p: Int => Boolean): Bool =
    levels
      .collect { case (f, level) if p(f) => level }
      .foldLeft(false.B)(_ || _)
}

/** Verdict on a flit that passes to FDI before its CRC is checked. */
class FlitVerdict extends Bundle {
  // Last beat of a flit, or of a half with its own CRC
  val end = Output(Bool())

  // Valid with `end`. The flit or half must not be used.
  val drop = Output(Bool())

  // pl_flit_cancel, `drop` one cycle later. It is missing if the clock stops
  // first.
  val cancel = Output(Bool())
}

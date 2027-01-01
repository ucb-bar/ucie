package edu.berkeley.cs.uciedigital.common

import chisel3._

/** Link speeds, encoded as in Max Link Speeds. */
object SpeedMode extends ChiselEnum {
  val speed4 = Value(0x0.U(4.W))
  val speed8 = Value(0x1.U(4.W))
  val speed12 = Value(0x2.U(4.W))
  val speed16 = Value(0x3.U(4.W))
  val speed24 = Value(0x4.U(4.W))
  val speed32 = Value(0x5.U(4.W))
  val speed48 = Value(0x6.U(4.W))
  val speed64 = Value(0x7.U(4.W))

  // Width of pl_speedmode
  val pinWidth = 3
  def toPin(mode: SpeedMode.Type): UInt = mode.asUInt(pinWidth - 1, 0)

  // Rate of each code
  val gtsPerCode: Seq[Int] = Seq(4, 8, 12, 16, 24, 32, 48, 64)
  require(
    gtsPerCode.length == all.length,
    s"SpeedMode has ${all.length} encodings and Table 9-8 gives " +
      s"${gtsPerCode.length} rates"
  )
}

/** Link widths, encoded as in pl_lnk_cfg. */
object LinkWidth extends ChiselEnum {
  val x4 = Value("b000".U(3.W))
  val x8 = Value("b001".U(3.W))
  val x16 = Value("b010".U(3.W))
  val x32 = Value("b011".U(3.W))
  val x64 = Value("b100".U(3.W))
  val x128 = Value("b101".U(3.W))
  val x256 = Value("b110".U(3.W))
}

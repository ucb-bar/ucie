package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.regs.UciePackageType

/** Bits of {AdvCap.Adapter} that this Adapter uses. */
object AdvCapBit {
  val rawFormat = 0
  val streaming = 4
  val retry = 5
  val stack0Enable = 7
  val retimer = 11

  // Streaming formats
  val format: Map[Int, Int] = FlitFormatNumber.all.zip(23 to 27).toMap
}

/** Selects the flit format from two {AdvCap.Adapter} messages, by the spec's
  * truth table for Streaming.
  */
object FormatNegotiation {
  import FlitFormatNumber._

  // From the bits that both sides set, without Raw Format. At most one line
  // applies, and none means no common format.
  def resolve(common: UInt, formats: Set[Int]): FlitFormatLevels = {
    def both(format: Int): Bool = common(AdvCapBit.format(format))
    val f = Wire(new FlitFormatLevels(formats))
    f.flit68.foreach(
      _ := both(Flit68B) && !both(Std256BEndHeader) &&
        !both(Std256BStartHeader) && !both(LatOpt256BOptionalBytes)
    )
    f.latOptOptional := both(LatOpt256BOptionalBytes)
    f.startHeader :=
      both(Std256BStartHeader) && !both(LatOpt256BOptionalBytes)
    f.endHeader := both(Std256BEndHeader) && !both(Std256BStartHeader) &&
      !both(LatOpt256BOptionalBytes)
    f.latOpt := both(LatOpt256B) && !both(Flit68B) &&
      !both(Std256BEndHeader) && !both(Std256BStartHeader) &&
      !both(LatOpt256BOptionalBytes)
    f
  }

  // Lowest rate with a raw bit error rate above 1E-27
  private def firstNoisyRate(packageType: UciePackageType.Value): Int =
    packageType match {
      case UciePackageType.Standard => 12
      case UciePackageType.Advanced => 16
    }

  // Whether a flit format needs Retry at this rate
  def retryNeeded(speed: UInt, packageType: UciePackageType.Value): Bool =
    SpeedMode.all
      .zip(SpeedMode.gtsPerCode)
      .collect {
        case (mode, gts) if gts >= firstNoisyRate(packageType) =>
          speed === SpeedMode.toPin(mode)
      }
      .reduce(_ || _)
}

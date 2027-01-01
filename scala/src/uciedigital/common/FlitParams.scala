package edu.berkeley.cs.uciedigital.common

/** Spec's numbers of the flit formats, and the word widths that fit them.
  */
object FlitFormatNumber {
  // Also the codes on FDI and in the registers
  val Flit68B = 2
  val Std256BEndHeader = 3
  val Std256BStartHeader = 4
  val LatOpt256B = 5
  val LatOpt256BOptionalBytes = 6

  val all: Seq[Int] = Flit68B to LatOpt256BOptionalBytes

  // 68B format ends at this rate
  val HighestSpeed68BGTs = 32

  // Flit fills whole words, and at most one 68B flit ends in a word
  def allFor(nBytes: Int): Set[Int] = all.filter {
    case Flit68B => nBytes == 64
    case _       => Seq(64, 128, 256).contains(nBytes)
  }.toSet
}

/** Flit formats in addition to Raw Format. */
case class FlitParams(
    // Empty for Raw Format only
    formats: Set[Int] = Set.empty,

    // In FDI words
    retryBufferRows: Int = 64
) {
  import FlitFormatNumber._

  def built: Boolean = formats.nonEmpty
  def has(format: Int): Boolean = formats.contains(format)
  def has68B: Boolean = has(Flit68B)
  def has256B: Boolean = (formats - Flit68B).nonEmpty

  require(
    formats.subsetOf(all.toSet),
    s"A flit format is one of ${all.mkString(", ")}, got " +
      formats.toSeq.sorted.mkString(", ")
  )
  require(
    retryBufferRows >= 16 && Integer.bitCount(retryBufferRows) == 1,
    "The retry buffer has a power of two rows, 16 or more, got " +
      s"$retryBufferRows"
  )

  def validateFor(nBytes: Int): Unit = {
    if (has256B)
      require(
        Seq(64, 128, 256).contains(nBytes),
        s"A flit of 256B can't be carried in transfers of ${nBytes}B"
      )
    if (has68B)
      require(nBytes == 64, s"68B flits need transfers of 64B, got ${nBytes}B")
  }
}

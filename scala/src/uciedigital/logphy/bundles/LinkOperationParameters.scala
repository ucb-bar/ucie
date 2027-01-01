package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._

/** Settings of a Data to Clock test, as sent in its start req. An undefined
  * Data Pattern code selects LFSR.
  */
class LinkOperationParameters extends Bundle {
  val clockPhase = Input(UInt(4.W))

  val dataPattern = Input(UInt(3.W))

  val validPattern = Input(UInt(3.W))

  val patternMode = Input(UInt(1.W))

  val iterationCount = Input(UInt(16.W))
  val idleCount = Input(UInt(16.W))
  val burstCount = Input(UInt(16.W))

  val maxErrorThreshold = Input(UInt(16.W))

  val comparisonMode = Input(UInt(1.W))
}

/** Results of a test. */
class D2CTestResults(numMbLanes: Int) extends Bundle {
  // For either comparison mode
  val lanes = Vec(numMbLanes, UInt(1.W))

  // All Lanes together, valid if the test used the aggregate comparison
  val cumulative = Valid(Bool())

  // Valid Lane, for every test
  val validPass = Bool()
}

/** Creates and decodes the start req of a test, and calculates the pattern
  * length for each side.
  */
object LinkOperationParameters {

  def startReqData(p: LinkOperationParameters): UInt = {
    val data = Cat(
      0.U(4.W), // [63:60] Reserved
      p.comparisonMode, // [59] 0 per Lane, 1 aggregate
      p.iterationCount, // [58:43]
      p.idleCount, // [42:27]
      p.burstCount, // [26:11]
      p.patternMode, // [10] 0 continuous, 1 burst
      p.clockPhase, // [9:6] 0h center, 1h left edge, 2h right edge
      p.validPattern, // [5:3] 0h functional pattern (VALTRAIN)
      p.dataPattern // [2:0] 0h LFSR, 1h Per Lane ID
    )

    // Field that is missing above would shift all fields after it
    require(
      data.getWidth == 64,
      s"Table 7-11 data field is 64 bits, built ${data.getWidth}"
    )
    data
  }

  // From the data field of a start req
  def patternModeFromReq(data: UInt): PatternModeSetup = {
    val mode = Wire(new PatternModeSetup)
    mode.burstMode := data(10)
    mode.burstCount := data(26, 11)
    mode.idleCount := data(42, 27)
    mode.iterationCount := data(58, 43)
    mode
  }

  // Length of a Continuous pattern in UI, as the training states set it
  def burstCountFor(patternType: PatternSelect.Type): UInt =
    MuxLookup(patternType.asUInt, 4096.U(16.W))(
      Seq(
        PatternSelect.VALTRAIN.asUInt -> 1024.U(16.W),
        PatternSelect.PERLANEID.asUInt -> 2048.U(16.W),
        PatternSelect.LFSR.asUInt -> 4096.U(16.W)
      )
    )

  // Whether a burst has whole iterations of its pattern and of Valid
  def wholeBurst(patternType: PatternSelect.Type, burstCount: UInt): Bool = {
    val group = ValidFraming.GroupUI
    val pattern = Mux(
      patternType === PatternSelect.PERLANEID,
      burstCount(log2Ceil(PatternDefs.perLaneIdWidth) - 1, 0) === 0.U,
      burstCount(log2Ceil(group) - 1, 0) === 0.U
    )
    burstCount =/= 0.U && pattern
  }

  // UI of the last word that a burst of this length leaves unused
  def restOfWord(burstCount: UInt, serRatio: Int): UInt =
    0.U - burstCount(log2Ceil(serRatio) - 1, 0)

  // Length of a Continuous pattern in whole Valid frames, two for a Lane ID.
  // Rounded up in the Transmitter and down in the Receiver, so no Receiver
  // waits for UI that never come. Below one frame the state's default length is
  // used.
  private def frameUi(patternType: PatternSelect.Type): UInt =
    Mux(
      patternType === PatternSelect.PERLANEID,
      PatternDefs.perLaneIdWidth.U,
      ValidFraming.GroupUI.U
    )
  private def wholeFrames(patternType: PatternSelect.Type, ui: UInt): UInt =
    ui & ~(frameUi(patternType) - 1.U).pad(ui.getWidth)
  private def holdsFrame(patternType: PatternSelect.Type, named: UInt): Bool =
    named >= frameUi(patternType)

  // Length of a Continuous pattern that a Transmitter sends, in UI
  def sentUi(patternType: PatternSelect.Type, named: UInt): UInt =
    Mux(
      holdsFrame(patternType, named),
      wholeFrames(patternType, named +& (frameUi(patternType) - 1.U)),
      burstCountFor(patternType)
    )

  // UI that a Receiver compares, one burst in Burst mode, or 0 if it can't
  // follow the bursts. It takes one word in each clock, so the idle after a
  // burst has to cover the rest of its last word.
  def patternUi(
      patternType: PatternSelect.Type,
      mode: PatternModeSetup,
      serRatio: Int
  ): UInt = {
    val named = mode.burstCount
    val ui = Mux(
      holdsFrame(patternType, named),
      wholeFrames(patternType, named),
      burstCountFor(patternType)
    )
    val idleFills = mode.idleCount >= restOfWord(named, serRatio)
    val followed = wholeBurst(patternType, named) &&
      (idleFills || mode.iterationCount === 1.U)
    Mux(mode.burstMode, Mux(followed, named, 0.U), ui)
  }

  // Part of the idle between bursts that a Receiver can rely on. A gated
  // clock removes whole groups and a PHY may add some, so only the remainder is
  // certain.
  val idleUiWidth: Int = log2Ceil(ValidFraming.GroupUI)
  def idleUi(mode: PatternModeSetup): UInt =
    mode.idleCount(idleUiWidth - 1, 0)

  // VALTRAIN sends 0h, as the spec has no code for a test without a data
  // pattern
  def dataPatternFor(patternType: PatternSelect.Type): UInt =
    Mux(patternType === PatternSelect.PERLANEID, 1.U(3.W), 0.U(3.W))

  // Remote's start req selects the pattern. The Valid Pattern field has no
  // code for VALTRAIN, so the state determines that test. Reserved codes select
  // LFSR.
  def patternFromReq(
      statePattern: PatternSelect.Type,
      dataPattern: UInt
  ): PatternSelect.Type =
    Mux(
      statePattern === PatternSelect.VALTRAIN,
      PatternSelect.VALTRAIN,
      Mux(dataPattern === 1.U, PatternSelect.PERLANEID, PatternSelect.LFSR)
    )
}

/** How a test counts errors, for each Lane or for all together. In the order of
  * the bit in the start req.
  */
object ComparisonMode extends ChiselEnum {
  val PERLANE, AGGREGATE = Value
}

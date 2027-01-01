package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._

/** Activity of the Lanes, mode of the clock, and words of the clock. */
class MainbandClockWaveformIO(nLanes: Int, serRatio: Int) extends Bundle {
  val txDemand = Input(Bool())

  // Groups of 8 UI in this word for which a burst needs the clock, all of them
  // in Active. The postamble starts after the last one.
  val burstGroups = Input(UInt((serRatio / ValidFraming.GroupUI).W))
  val analogReady = Input(Bool())
  val txLastBit = Input(Vec(nLanes, Bool()))
  val continuous = Input(Bool())
  val quarterRate = Input(Bool())
  val inActive = Input(Bool())

  // In Active, the clock parks low in every pause instead of alternating
  val parkLowOnly = Input(Bool())

  // Whole words of postamble, 0 for the spec's length
  val postambleWords = Input(UInt(MainbandClockWaveform.postambleWordsWidth.W))

  // Burst was canceled with the drivers off, which also drops its postamble
  // and the restart that was requested for it
  val dropBurst = Input(Bool())

  val clkP = Output(UInt(serRatio.W))
  val clkN = Output(UInt(serRatio.W))
  val parkLevel = Output(Vec(nLanes, Bool()))
  val inIdle = Output(Bool())
  val owesPostamble = Output(Bool())
  val predriveWord = Output(Bool())

  // In free running mode or during a recalibration the clock runs for the whole
  // word
  val keepsRunning = Output(Bool())
}

object MainbandClockWaveform {
  // Up to 31 words of postamble
  val postambleWordsWidth = 5
}

/** Creates the forwarded clock with its pauses between bursts.
  *
  *   - After a burst the clock continues for the spec's postamble, or a longer
  *     one from software, and then parks. The park level alternates in Active,
  *     unless `parkLowOnly` is set, and is low outside it. Idle Data Lanes keep
  *     `parkLevel`.
  *   - Restart takes one word that ends with the clock low (`predriveWord`).
  *   - In continuous mode the clock never stops.
  *
  * Time is counted in words that the PHY takes. `quarterRate` may change only
  * while the clock is parked, or a postamble would have the wrong length.
  */
class MainbandClockWaveform(nLanes: Int, serRatio: Int) extends Module {
  val groupUI = ValidFraming.GroupUI
  require(
    serRatio % groupUI == 0,
    "serRatio must be a whole number of 8 UI frames"
  )

  val io = IO(new MainbandClockWaveformIO(nLanes, serRatio))

  val halfRatePostambleUI = 16
  val quarterRatePostambleUI = 32
  val maxPostambleWords = (1 << MainbandClockWaveform.postambleWordsWidth) - 1

  // Spec allows 1 to 8 UI. At most half a word, or a pause of one word
  // would be low throughout and never show its park level.
  val predriveUI = (serRatio / 2).min(8)

  // Software can only extend the postamble, as with short words its value could
  // be below the spec's length
  def wholeWords(ui: Int): Int = (ui + serRatio - 1) / serRatio
  val leastWords = Mux(
    io.quarterRate,
    wholeWords(quarterRatePostambleUI).U,
    wholeWords(halfRatePostambleUI).U
  )
  def lengthInUI(words: UInt): UInt = Mux(
    words =/= 0.U,
    (if (wholeWords(quarterRatePostambleUI) == 1) words
     else words.max(leastWords)) * serRatio.U,
    Mux(io.quarterRate, quarterRatePostambleUI.U, halfRatePostambleUI.U)
  )

  // Kept from the last burst, as a change could restart a parked clock without
  // the low level before it
  val gapPostambleWords =
    RegInit(0.U(MainbandClockWaveform.postambleWordsWidth.W))
  val postambleUI = lengthInUI(gapPostambleWords)
  val groupsPerWord = serRatio / groupUI
  val postambleGroupSpan =
    (quarterRatePostambleUI / groupUI).max(maxPostambleWords * groupsPerWord)

  // Groups since the last burst, up to one word after the longest postamble
  val ctrMax = postambleGroupSpan + groupsPerWord
  val idleGroupCtr = RegInit(ctrMax.U(log2Ceil(ctrMax + 1).W))

  // No pause before the first word, so the clock neither parks nor restarts
  val everTransmitted = RegInit(false.B)

  val predrivePending = RegInit(false.B)
  val canSend = io.txDemand && io.analogReady

  // Recalibration can also restart the parked clock, with the same low level
  val predriveNow = predrivePending && io.analogReady &&
    (io.txDemand || io.continuous)
  val transmitting = canSend && !predriveNow

  // Word after the pre-drive has to toggle. A longer low level, or a rising
  // edge in it, would violate the 1 to 8 UI.
  val restartOwed = RegInit(false.B)
  when(io.analogReady) {
    restartOwed := predriveNow
  }

  // Only words that leave count for a pause. Otherwise a PHY that stalls often
  // would get a pre-drive in each ready cycle, and no data would leave.
  val slot = io.analogReady

  // Pause in Active keeps the choice from its last word. Parking high removes
  // the last edge of the postamble, which isn't possible after that edge.
  val gapParkLowOnly = RegInit(false.B)
  when(transmitting || (!io.inActive && slot)) {
    gapParkLowOnly := io.parkLowOnly
  }
  val parkLow = !io.inActive || gapParkLowOnly

  // Low once a word has left outside Active, so the first idle in Active
  // continues the low level from LINKINIT
  val lastBit = RegInit(VecInit(Seq.fill(nLanes)(false.B)))
  when(!io.inActive && slot) {
    lastBit := VecInit(Seq.fill(nLanes)(false.B))
  }.elsewhen(transmitting) {
    lastBit := io.txLastBit
  }
  val burstHere = Mux(transmitting, io.burstGroups, 0.U)
  when(burstHere.orR) {
    everTransmitted := true.B
    gapPostambleWords := io.postambleWords
  }

  // In Active a clock kept running by a recalibration also stops with a whole
  // postamble. Otherwise a Receiver that counts edges would see an unexpected
  // number in the pause. Training parks low, which adds no edge.
  val keptRunning = (io.continuous || restartOwed) && io.inActive && slot &&
    everTransmitted

  // Same count at the start of each group in this word, and at its end
  val idleGroupsBefore = Seq.tabulate(groupsPerWord + 1) { group =>
    val sinceBurst = (group - 1 to 0 by -1).map { last =>
      burstHere(last) -> (group - 1 - last).U
    }
    MuxCase(idleGroupCtr +& group.U, sinceBurst)
  }

  when(keptRunning) {
    idleGroupCtr := 0.U
  }.elsewhen(slot) {
    val idleGroupsAfter = idleGroupsBefore.last
    idleGroupCtr := Mux(idleGroupsAfter > ctrMax.U, ctrMax.U, idleGroupsAfter)
  }

  // Otherwise the rest would be sent at the start of the next training
  when(io.dropBurst) {
    idleGroupCtr := ctrMax.U
    restartOwed := false.B
  }

  val postambleUiSoFar = idleGroupCtr * groupUI.U

  // Pre-drive word isn't a pause, or it would cause another one. Neither is
  // data that waits for ready.
  val inGap = !io.txDemand && everTransmitted

  val parkHigh = RegInit(false.B)

  // Parking high replaces the last falling edge of the postamble by that of the
  // pre-drive. So a Receiver that counts edges sees the same number with either
  // level.
  val holdLastFall = !parkLow && !parkHigh
  val parkFromUI = postambleUI -
    Mux(holdLastFall, Mux(io.quarterRate, 2.U, 1.U), 0.U)

  // Clock counts as gated from the first parked UI on
  val wordHasParkedUI = !io.continuous && !restartOwed && inGap &&
    ((postambleUiSoFar +& (serRatio - 1).U) >= parkFromUI)

  // Previous word is the last one that left, not the one of the last cycle
  val parkingStart =
    wordHasParkedUI && !RegEnable(wordHasParkedUI, false.B, slot)

  // First parked UI is in this word, so the register alone would be one
  // word late
  val parkHighNow = !parkLow && Mux(parkingStart, !parkHigh, parkHigh)
  when(parkingStart && slot) {
    parkHigh := !parkHigh
    predrivePending := true.B
  }

  // Word outside Active holds the clock low, which counts as the last park
  // level. So the first one in Active is high.
  when(parkLow && slot) {
    parkHigh := false.B
  }

  when(predriveNow) {
    predrivePending := false.B
  }

  def levelPair(high: Bool): (Bool, Bool) =
    ForwardedClock.parkPair(high, io.quarterRate)

  val (parkP, parkN) = levelPair(parkHighNow)
  val (lowP, lowN) = levelPair(false.B)

  val clkPBits = Wire(Vec(serRatio, Bool()))
  val clkNBits = Wire(Vec(serRatio, Bool()))
  for (i <- 0 until serRatio) {
    // Postamble can end within a word. One that begins in this word has the
    // length for its burst and parks low, as such words exist only in training.
    val group = i / groupUI
    val behindBurst = (burstHere & ((1 << group) - 1).U).orR
    val inPostamble =
      (idleGroupsBefore(group) * groupUI.U + (i % groupUI).U) <
        Mux(
          behindBurst,
          lengthInUI(io.postambleWords),
          parkFromUI
        )
    val togglePBit = Mux(
      io.quarterRate,
      ForwardedClock.phase1(i, true).B,
      ForwardedClock.phase1(i, false).B
    )
    val toggleNBit = Mux(
      io.quarterRate,
      ForwardedClock.phase2(i, true).B,
      ForwardedClock.phase2(i, false).B
    )

    when(predriveNow) {
      // Still gated, as the clock restarts with the word of the data
      val low = i >= serRatio - predriveUI
      clkPBits(i) := (if (low) lowP else parkP)
      clkNBits(i) := (if (low) lowN else parkN)
    }.elsewhen(
      // Burst completes a pending restart, so the clock may stop after it
      burstHere(group) || io.continuous || (restartOwed && !behindBurst) ||
        inPostamble
    ) {
      clkPBits(i) := togglePBit
      clkNBits(i) := toggleNBit
    }.otherwise {
      clkPBits(i) := parkP
      clkNBits(i) := parkN
    }
  }

  io.clkP := clkPBits.asUInt
  io.clkN := clkNBits.asUInt

  // Without termination the idle Lanes hold this level, and with termination
  // they toggle from it
  io.parkLevel := lastBit
  io.inIdle := !transmitting
  io.owesPostamble := inGap && (postambleUiSoFar < postambleUI)
  io.predriveWord := predriveNow
  io.keepsRunning := io.continuous && !predriveNow
}

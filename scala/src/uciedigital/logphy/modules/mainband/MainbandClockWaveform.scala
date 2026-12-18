/*
  The forwarded clock and Data Lane park in mainband gaps
 */

package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._

class MainbandClockWaveformIO(nLanes: Int, serRatio: Int) extends Bundle {
  val txDemand = Input(Bool())
  val analogReady = Input(Bool())
  val txLastBit = Input(Vec(nLanes, Bool()))
  val continuous = Input(Bool())
  val quarterRate = Input(Bool())
  val parkLow = Input(Bool())
  // Whole words of postamble in place of the spec's, 0 for the spec's
  val postambleWords = Input(UInt(MainbandClockWaveform.postambleWordsWidth.W))

  val clkP = Output(UInt(serRatio.W))
  val clkN = Output(UInt(serRatio.W))
  val parkLevel = Output(Vec(nLanes, Bool()))
  val inIdle = Output(Bool())
  val owesPostamble = Output(Bool())
  val predriveWord = Output(Bool())
}

object MainbandClockWaveform {
  // Up to 31 words of postamble
  val postambleWordsWidth = 5
}

class MainbandClockWaveform(nLanes: Int, serRatio: Int) extends Module {
  require(serRatio % 8 == 0, "serRatio must be a whole number of 8 UI frames")

  val io = IO(new MainbandClockWaveformIO(nLanes, serRatio))

  val halfRatePostambleUI = 16
  val quarterRatePostambleUI = 32
  val maxPostambleWords = (1 << MainbandClockWaveform.postambleWordsWidth) - 1

  // 8 UI of the allowed 1 to 8, so the gated period stays a multiple of 8 UI
  val predriveUI = 8

  // A gap keeps the length its last word set, so a change can't restart a
  // parked clock without the low before it
  val gapPostambleWords =
    RegInit(0.U(MainbandClockWaveform.postambleWordsWidth.W))
  val postambleUI = Mux(
    gapPostambleWords =/= 0.U,
    gapPostambleWords * serRatio.U,
    Mux(io.quarterRate, quarterRatePostambleUI.U, halfRatePostambleUI.U)
  )
  val postambleWordSpan =
    ((quarterRatePostambleUI + serRatio - 1) / serRatio).max(maxPostambleWords)

  // ===========================================================================
  // Gap tracking
  // ===========================================================================
  // Saturates one word after the longest postamble
  val ctrMax = postambleWordSpan + 1
  val idleWordCtr = RegInit(ctrMax.U(log2Ceil(ctrMax + 1).W))

  // Before the first word there is no gap, so nothing parks or pre-drives
  val everTransmitted = RegInit(false.B)

  val predrivePending = RegInit(false.B)
  val canSend = io.txDemand && io.analogReady
  // Recal turns free running on while the clock may be parked, and the
  // restart owes the same low as a data one, so it goes too
  val predriveNow = predrivePending && io.analogReady &&
    (io.txDemand || io.continuous)
  val transmitting = canSend && !predriveNow

  // Once the pre-drive has left, the clock is low and must toggle on the
  // next word, as a longer low or a rise breaks the 1 to 8 UI low
  val restartOwed = RegInit(false.B)
  when(io.analogReady) {
    restartOwed := predriveNow
  }

  // A word leaves only on a ready cycle, so only those age the gap. Otherwise
  // a stalling PHY spends every ready pulse on a pre-drive and no data leaves.
  val slot = io.analogReady

  // Restarts low once a word leaves outside Active, so idle at Active entry
  // continues the low LINKINIT held
  val lastBit = RegInit(VecInit(Seq.fill(nLanes)(false.B)))
  when(io.parkLow && slot) {
    lastBit := VecInit(Seq.fill(nLanes)(false.B))
  }.elsewhen(transmitting) {
    lastBit := io.txLastBit
  }
  when(transmitting) {
    everTransmitted := true.B
    gapPostambleWords := io.postambleWords
  }

  when(transmitting) {
    idleWordCtr := 0.U
  }.elsewhen(slot && idleWordCtr =/= ctrMax.U) {
    idleWordCtr := idleWordCtr + 1.U
  }

  val postambleUiSoFar = idleWordCtr * serRatio.U

  // No demand, because a pre-drive word must not count as a gap and re-arm.
  // Demand waiting on ready is not a gap either.
  val inGap = !io.txDemand && everTransmitted

  val parkHigh = RegInit(false.B)

  // A high park starts at the postamble's last fall and holds high, and the
  // pre-drive's fall gives that edge back (UCIe sec 5.11, Figure 5-68), so a
  // gap has its postamble's edges at either park level. A rise into the park
  // after a whole postamble would add two edges and move an RX that counts
  // them. Training parks low, and only Active alternates.
  val holdLastFall = !io.parkLow && !parkHigh
  val parkFromUI = postambleUI -
    Mux(holdLastFall, Mux(io.quarterRate, 2.U, 1.U), 0.U)

  // The gating event starts at the first parked UI
  val wordHasParkedUI = !io.continuous && !restartOwed && inGap &&
    ((postambleUiSoFar +& (serRatio - 1).U) >= parkFromUI)
  // The previous word is the last one that left, not the last cycle
  val parkingStart =
    wordHasParkedUI && !RegEnable(wordHasParkedUI, false.B, slot)

  // The first parked UI is in this word, so the register alone is a word late
  val parkHighNow = !io.parkLow && Mux(parkingStart, !parkHigh, parkHigh)
  when(parkingStart && slot) {
    parkHigh := !parkHigh
    predrivePending := true.B
  }
  // A word that leaves outside Active holds the clock low, which counts as
  // the last park, so the first one in Active is high
  when(io.parkLow && slot) {
    parkHigh := false.B
  }

  when(predriveNow) {
    predrivePending := false.B
  }

  // ===========================================================================
  // Clock words
  // ===========================================================================
  def levelPair(high: Bool): (Bool, Bool) =
    ForwardedClock.parkPair(high, io.quarterRate)

  val (parkP, parkN) = levelPair(parkHighNow)
  val (lowP, lowN) = levelPair(false.B)

  val clkPBits = Wire(Vec(serRatio, Bool()))
  val clkNBits = Wire(Vec(serRatio, Bool()))
  for (i <- 0 until serRatio) {
    // A postamble can end inside a word, so the check is per UI
    val inPostamble = (postambleUiSoFar +& i.U) < parkFromUI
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
      // Still gated, so the clock restarts with the data word
      val low = i >= serRatio - predriveUI
      clkPBits(i) := (if (low) lowP else parkP)
      clkNBits(i) := (if (low) lowN else parkN)
    }.elsewhen(transmitting || io.continuous || restartOwed || inPostamble) {
      clkPBits(i) := togglePBit
      clkNBits(i) := toggleNBit
    }.otherwise {
      clkPBits(i) := parkP
      clkNBits(i) := parkN
    }
  }

  io.clkP := clkPBits.asUInt
  io.clkN := clkNBits.asUInt

  // The last bit is a legal park level for both termination cases
  io.parkLevel := lastBit
  io.inIdle := !transmitting
  io.owesPostamble := inGap && (postambleUiSoFar < postambleUI)
  io.predriveWord := predriveNow
}

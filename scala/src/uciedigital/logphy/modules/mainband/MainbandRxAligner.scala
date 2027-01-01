package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.AfeParams

/** What the open test of the pattern reader tells the aligner. */
class RxTestGridIO(serRatio: Int) extends Bundle {
  // Test that may start after the Valid Lane was undriven
  val hunt = Output(Bool())

  // Test has found its pattern at the current alignment
  val held = Output(Bool())

  // Test knows where its pattern has no pause, and is in such a part now
  val continuous = Output(Bool())
  val running = Output(Bool())

  // That part ends with this word, and the next one may start after it
  val ending = Output(Bool())
  val opens = Output(Bool())

  // UI in the first word of a burst, or 0 for a whole word
  val firstWordUi = Output(UInt(log2Ceil(serRatio).W))

  // Pattern is a single group of Valid, so idle can follow it
  val oneGroup = Output(Bool())

  // Valid was driven before the test, and the test knows where its pattern has
  // no pause. High from the edge that starts the test.
  val framed = Output(Bool())

  // Such a test has bursts with this idle between them, see
  // `LinkOperationParameters.idleUi`
  val bursts = Output(Bool())
  val idleUi = Output(UInt(LinkOperationParameters.idleUiWidth.W))

  // `oneComes` means that at least one burst hasn't started yet, and `twoLeft`
  // that at least two are left, including the current one.
  val oneComes = Output(Bool())
  val twoLeft = Output(Bool())
}

/** Words from the PHY, and the aligned groups of 8 UI. */
class MainbandRxAlignerIO(afeParams: AfeParams) extends Bundle {
  val in = Input(
    new MainbandLanes(afeParams.mbLanes, afeParams.mbSerializerRatio)
  )
  val inValid = Input(Bool())
  val active = Input(Bool())
  val test = Flipped(new RxTestGridIO(afeParams.mbSerializerRatio))

  val out = Output(
    new MainbandLanes(afeParams.mbLanes, afeParams.mbSerializerRatio)
  )
  val burstStart = Output(Bool())

  // Word at `out` is the first one of a burst
  val wordStart = Output(Bool())

  // Group from 16 to 9 UI before that burst wasn't idle
  val startCrowded = Output(Bool())

  // Word at `out` doesn't directly follow the one before it
  val wordMoved = Output(Bool())

  val locked = Output(Bool())
  val offset = Output(UInt(log2Ceil(afeParams.mbSerializerRatio).W))
}

/** Aligns the received words with the remote's groups of 8 UI, on the receive
  * word clock. A word of the remote can start at any UI, as the word counter of
  * our Receiver starts with our reset.
  *
  *   - In Active the first burst sets the alignment until Active ends. It needs
  *     two idle groups ahead of it, or it can be missed and its words are lost.
  *     A later burst with another alignment shows as a framing error.
  *   - In training each burst can set a new alignment. `test` shows where
  *     bursts can be, and `startCrowded` tells the reader that the first one
  *     may have been found too late, within the pattern.
  *   - Remote may stop its clock 16 UI after a burst, so each group leaves in
  *     the cycle in which its last UI arrives.
  *   - Clock and Track pass unchanged.
  */
class MainbandRxAligner(afeParams: AfeParams) extends Module {
  val io = IO(new MainbandRxAlignerIO(afeParams))

  val serRatio = afeParams.mbSerializerRatio
  val offsetW = log2Ceil(serRatio)
  val groupHigh = ValidFraming.GroupUI / 2

  // Idle group ends with at least 12 low UI, and a data group with 4, or 7
  // if three of its UI are wrong. So 8 low UI mark a pause.
  val gapUI = ValidFraming.GroupUI

  // Previous word without its first UI, which has always left by then
  val prevW = serRatio - 1
  val prevData = RegInit(VecInit(Seq.fill(afeParams.mbLanes)(0.U(prevW.W))))
  val prevValid = RegInit(0.U(prevW.W))

  // Shift minus one. After reset words pass unchanged until the first
  // burst.
  val shiftReg = RegInit((serRatio - 1).U(offsetW.W))
  val locked = RegInit(false.B)

  // Zero after reset, so a reset that ends within a burst shows no start
  val idleRun = RegInit(0.U(log2Ceil(gapUI + 1).W))
  val inFirstGroup = RegInit(false.B)

  // Burst that starts within a word leaves complete with the next one
  val startWaits = RegInit(false.B)

  val foundBurst = RegInit(false.B)

  // Bit 0 is the first UI
  val word = io.in.valid
  val anyValid = word.orR
  val trailingLow = PriorityEncoder(Reverse(word))

  // There is at most one start in each word, and each bit is a small AND
  val starts = VecInit(Seq.tabulate(serRatio) { i =>
    val lowBefore =
      if (i >= gapUI) !word(i - 1, i - gapUI).orR
      else {
        val lowHere = if (i == 0) true.B else !word(i - 1, 0).orR
        lowHere && idleRun >= (gapUI - i).U
      }
    word(i) && lowBefore
  }).asUInt
  val burstStart = io.inValid && starts.orR

  // ===========================================================================
  // Bursts of a test
  // ===========================================================================
  // One wrong UI can hide or fake a rising edge. So a test that knows its
  // pattern finds its first burst by a whole frame, and later ones by the
  // alignment that the request defines. A word of one group leaves before its
  // frame is complete, so there the first two edges decide.
  val wholeFrames = serRatio > ValidFraming.GroupUI
  val groupW = log2Ceil(ValidFraming.GroupUI)
  val framed = io.test.framed && !io.active
  val findsFirst = framed && (io.test.opens || !foundBurst)
  val byFrame = findsFirst && wholeFrames.B
  val byGrid = framed && !findsFirst && io.test.bursts

  def atLeastTwo(ui: Seq[Bool]): Bool =
    ui.combinations(2).map(_.reduce(_ && _)).reduce(_ || _)

  // Next burst starts at the first aligned group with two of its four high
  // UI, as that is closer to a frame than to idle
  def nextGrid(shift: UInt): UInt =
    shift(groupW - 1, 0) +% 1.U +% io.test.idleUi
  def gridStarts(grid: UInt): UInt = VecInit(Seq.tabulate(serRatio) { i =>
    if (i > serRatio - groupHigh) false.B
    else
      grid === (i % ValidFraming.GroupUI).U &&
      atLeastTwo((i until i + groupHigh).map(word(_)))
  }).asUInt

  // Idle group, a frame and the next rising edge. With fewer UI two
  // neighboring positions could match with at most one wrong UI.
  val frameUi = 2 * ValidFraming.GroupUI + 1

  // First UI of a burst that a PHY can lose if its clock starts late. Only two
  // adjacent wrong UI in the idle look the same. Three lost ones would look
  // like idle with one wrong UI.
  val canBeLost = 2
  case class Wrong(none: Bool, oneAtMost: Bool, onlyLost: Bool) {
    def ++(that: Wrong): Wrong = Wrong(
      none && that.none,
      none && that.oneAtMost || oneAtMost && that.none,
      onlyLost && that.onlyLost
    )
    def isFrame: Bool = oneAtMost || onlyLost
  }
  def wrongIn(ui: Seq[Bool], from: Int): Wrong =
    if (ui.size == 1) {
      val sentHigh = from >= ValidFraming.GroupUI &&
        from % ValidFraming.GroupUI < groupHigh
      val behind = from - ValidFraming.GroupUI
      val isNextRise = behind == ValidFraming.GroupUI
      val isRight =
        if (isNextRise) ui.head || io.test.oneGroup
        else if (sentHigh) ui.head
        else !ui.head
      Wrong(
        isRight,
        true.B,
        if (behind >= 0 && behind < canBeLost) !isRight else isRight
      )
    } else {
      val (left, right) = ui.splitAt(ui.size / 2)
      wrongIn(left, from) ++ wrongIn(right, from + left.size)
    }

  // Last group of the previous word. All ones after reset, as earlier UI
  // are unknown.
  val lastGroup = RegInit(
    ((1 << ValidFraming.GroupUI) - 1).U(ValidFraming.GroupUI.W)
  )
  val history = lastGroup.asBools ++ word.asBools

  // First word of one group that ends with this word has to leave now, or the
  // next one would be lost. So it can't wait for the next rising edge, and
  // needs a clean one of its own.
  val oneGroupFirst = io.test.firstWordUi === ValidFraming.GroupUI.U
  val frameStarts =
    if (!wholeFrames) 0.U(serRatio.W)
    else {
      val lastFrame = serRatio - frameUi + ValidFraming.GroupUI
      VecInit(Seq.tabulate(serRatio) { i =>
        if (i <= lastFrame)
          wrongIn(history.slice(i, i + frameUi), 0).isFrame
        else if (i == lastFrame + 1) {
          val wrong = wrongIn(history.slice(i, i + frameUi - 1), 0)
          val rises = word(i) && !word(i - 1)
          Mux(
            io.test.oneGroup,
            wrong.isFrame,
            oneGroupFirst && rises && wrong.oneAtMost
          )
        } else false.B
      }).asUInt
    }

  // First burst of Active was seen. Its alignment holds, also while the
  // clock is gated.
  val activeRise = RegInit(false.B)

  val hunt = io.test.hunt && !io.active

  // Eight low UI in a continuous part of a pattern are a lost Valid, not a
  // pause. A new alignment would skip them and hide the error.
  val inPattern = io.test.continuous && !io.active && !io.test.opens &&
    (io.test.running || startWaits)

  // UI of this word that the old shift takes
  val oldWindow =
    VecInit(Seq.tabulate(serRatio)(i => i.U <= shiftReg)).asUInt

  // Valid after the last burst isn't part of the test. A detected start that
  // hasn't left yet still counts as one to come.
  val nextComes = Mux(startWaits, io.test.twoLeft, io.test.oneComes)
  val candidates = Mux(
    byGrid,
    gridStarts(nextGrid(shiftReg)) & Fill(serRatio, nextComes),
    Mux(byFrame, frameStarts, starts)
  )
  val usable = Mux(
    inPattern,
    Mux(io.test.ending, candidates & ~oldWindow, 0.U),
    candidates
  )
  val startPos = PriorityEncoder(usable)

  val relock = !(io.active && activeRise)

  // Starts in the last UI of the previous word, too late to be detected there.
  // The first word still leaves with this one. Place n is n UI before the end
  // of that word.
  val latePlaces =
    1 to (if (wholeFrames) ValidFraming.GroupUI else groupHigh - 1)
  val mayStart = RegInit(VecInit(Seq.fill(latePlaces.size)(false.B)))
  val lateStarts = {
    val across = Cat(word, prevValid)
    def ui(place: Int, behind: Int): Bool = across(prevW - place + behind)
    val grid = nextGrid(shiftReg)
    val onGrid = latePlaces.map { n =>
      if (n >= groupHigh) false.B
      else
        grid === (ValidFraming.GroupUI - n).U &&
        atLeastTwo((0 until groupHigh).map(ui(n, _)))
    }
    val framesLate = latePlaces.map { n =>
      if (!wholeFrames) false.B
      else {
        def keep(b: Bool): Bool = RegEnable(b, false.B, io.inValid)
        val seen = ValidFraming.GroupUI + n
        val soFar = wrongIn(history.takeRight(seen), 0)
        val rest = wrongIn((0 until frameUi - seen).map(word(_)), seen)
        val tooLate =
          if (n < ValidFraming.GroupUI) false.B else oneGroupFirst
        (Wrong(keep(soFar.none), keep(soFar.oneAtMost), keep(soFar.onlyLost)) ++
          rest).isFrame && !tooLate
      }
    }
    latePlaces.indices.map { n =>
      mayStart(n) && (byGrid && io.test.oneComes && onGrid(n) ||
        byFrame && framesLate(n))
    }
  }
  val lateStart =
    io.inValid && !io.test.opens && lateStarts.reduce(_ || _)

  // First one, if errors show more than one
  val lateShift = PriorityMux(
    latePlaces.indices.reverse
      .map(n => lateStarts(n) -> (serRatio - 1 - latePlaces(n)).U(offsetW.W))
  )

  val newBurst = io.inValid && usable.orR && relock && !lateStart

  // After a burst of one word, the next one can start in the word with which it
  // leaves
  def behind(shift: UInt): UInt =
    VecInit(Seq.tabulate(serRatio)(i => i.U > shift)).asUInt
  val nextStarts = gridStarts(nextGrid(lateShift)) & behind(lateShift)
  val nextStart = lateStart && io.test.bursts && io.test.ending &&
    io.test.twoLeft && nextStarts.orR

  // Falling edge before the start ends the last burst
  val falls = ~word & Cat(word(serRatio - 2, 0), prevValid(prevW - 1))
  val afterStart = VecInit(Seq.tabulate(serRatio) { i =>
    if (i == 0) false.B else usable(i - 1, 0).orR
  }).asUInt
  val byRise = !byGrid && !(framed && wholeFrames.B)
  val riseStart = newBurst && byRise
  val groupFalls = Mux(riseStart, falls & afterStart, falls)
  val firstFall = PriorityEncoder(groupFalls)

  // Burst found by a frame or by its alignment needs no correction
  val firstGroupEnd = io.inValid && !(framed && wholeFrames.B) &&
    (riseStart || inFirstGroup && !newBurst) && groupFalls.orR

  // Undriven Lane shows false starts and hides the real one. So a test that
  // may follow one also uses later groups until it has found its pattern.
  val followFall =
    io.inValid && hunt && !io.test.held && groupFalls.orR && !firstGroupEnd

  // Burst that starts at UI p needs the shift p, or a full word for 0. A
  // short word comes first and leaves once it is complete, as the clock may
  // stop too early for an incomplete last word.
  val firstUi = Mux(io.active, 0.U, io.test.firstWordUi)
  val firstFits = VecInit(Seq.tabulate(serRatio) { p =>
    if (p == 0) usable(0) && relock
    else
      usable(p) && !afterStart(p) && relock && firstUi =/= 0.U &&
      firstUi <= (serRatio - p).U
  })
  val firstLeaves = firstFits.asUInt.orR && !lateStart

  def shiftFrom(start: UInt): UInt = start -% 1.U
  val fromRise = shiftFrom(startPos)

  // Falling edge is `groupHigh` UI after the start, which can be in the
  // previous word
  val fromFall = Mux(
    firstFall < (groupHigh + 1).U,
    (firstFall + (serRatio - groupHigh - 1).U)(offsetW - 1, 0),
    (firstFall - (groupHigh + 1).U)(offsetW - 1, 0)
  )

  // Any falling edge shows the position within a group, but only the first one
  // of a burst shows which group it is
  val sameGroup =
    if (offsetW > groupW)
      Cat(shiftReg(offsetW - 1, groupW), fromFall(groupW - 1, 0))
    else fromFall

  // With a gated clock the end of the last training burst can arrive in Active.
  // Data starts after its postamble, so anything before the first burst isn't
  // data.
  val awaitFirst = io.active && !activeRise
  val afterRise = VecInit(Seq.tabulate(serRatio) { i =>
    if (i == 0) false.B else starts(i - 1, 0).orR
  }).asUInt
  val liveWord = Mux(awaitFirst, word & (starts | afterRise), word)
  val liveOlder = Mux(awaitFirst, 0.U, prevValid)

  when(io.inValid) {
    prevData := io.in.data.map(_(serRatio - 1, 1))
    prevValid := liveWord(serRatio - 1, 1)
    lastGroup := word(serRatio - 1, serRatio - ValidFraming.GroupUI)
    inFirstGroup :=
      (riseStart || inFirstGroup && !newBurst) && !groupFalls.orR

    // Word has at least `gapUI` UI, so one without Valid completes the pause
    idleRun := Mux(
      anyValid && trailingLow < gapUI.U,
      trailingLow.pad(idleRun.getWidth)(idleRun.getWidth - 1, 0),
      gapUI.U
    )
  }

  when(!io.active) {
    activeRise := false.B
  }.elsewhen(burstStart) {
    activeRise := true.B
  }
  val nextShift = WireInit(shiftReg)
  shiftReg := nextShift
  when(newBurst) {
    nextShift := fromRise
  }

  // In training the first falling edge corrects the shift, so UI lost at the
  // start cost one group, not the test. In Active the first rising edge
  // decides, so they show as a framing error.
  when(firstGroupEnd) {
    when(!io.active) { nextShift := fromFall }
    locked := true.B
  }.elsewhen(followFall) {
    nextShift := sameGroup
    locked := true.B
  }

  // Words after a short first one start where that one ends
  when(io.inValid && Mux(newBurst, firstLeaves, startWaits)) {
    shiftReg := nextShift +% firstUi
  }
  when(lateStart) {
    shiftReg := Mux(
      nextStart,
      shiftFrom(PriorityEncoder(nextStarts)),
      lateShift +% firstUi
    )
  }

  // Where the next word may still find a start in this one. Two starts are at
  // least a word apart, and a burst in progress takes its own UI first.
  when(io.inValid) {
    mayStart := latePlaces.map { n =>
      val taken = Mux(lateStart, lateShift, shiftReg)
      val ends = io.test.ending && (serRatio - n).U > taken
      !newBurst && !nextStart && (!(inPattern || lateStart) || ends)
    }
  }.elsewhen(io.test.opens) {
    mayStart.foreach(_ := false.B)
  }

  foundBurst := framed &&
    (newBurst || lateStart || foundBurst && !io.test.opens)

  // Shows a start that was found too late, within the pattern. At least 16 UI
  // of idle precede a pattern, so the second group before a real start is idle
  // too, with at most one wrong UI.
  val idleSeen = ValidFraming.GroupUI
  val lastUi = RegInit(0.U((ValidFraming.GroupUI - 1).W))
  val groupsHere = {
    val ui = Cat(word, lastUi)
    VecInit(Seq.tabulate(serRatio) { end =>
      PopCount(ui(end + ValidFraming.GroupUI - 1, end)) > 1.U
    }).asUInt
  }

  // Indexed by the last UI of each group, back to the one for the earliest late
  // start
  val groupsBack = idleSeen + 1 + latePlaces.last
  val groupsBefore = RegInit(0.U(groupsBack.W))
  val groupsSeen = Cat(groupsHere, groupsBefore)
  when(io.inValid) {
    lastUi := word(serRatio - 1, serRatio - ValidFraming.GroupUI + 1)
    groupsBefore := groupsSeen(serRatio + groupsBack - 1, serRatio)
  }

  // Group before the idle one isn't idle, for a start at this UI
  def crowdedAhead(start: Int): Bool =
    groupsSeen(groupsBack + start - idleSeen - 1)
  val crowdedNow = Mux(
    lateStart,
    PriorityMux(
      latePlaces.indices.reverse
        .map(n => lateStarts(n) -> crowdedAhead(-latePlaces(n)))
    ),
    (usable & ~afterStart &
      VecInit(Seq.tabulate(serRatio)(crowdedAhead)).asUInt).orR
  )

  // Burst that was detected in one word can leave with the next, which may
  // start another one
  val crowdedHeld = RegEnable(crowdedNow, false.B, newBurst || lateStart)
  io.startCrowded :=
    Mux(startWaits && !io.test.opens, crowdedHeld, crowdedNow)

  // ===========================================================================
  // Realignment
  // ===========================================================================
  // In Active each group leaves with the word in which it ends. Only the rising
  // edges are used here, so no logic of the tests is in this path.
  val groupShift = Mux(
    burstStart && !activeRise,
    shiftFrom(PriorityEncoder(starts)),
    shiftReg
  ) | (serRatio - ValidFraming.GroupUI).U
  val shift = Mux(
    io.active,
    groupShift,
    Mux(lateStart, lateShift, shiftReg)
  )

  // No register, so a word leaves as its last UI arrives. Each stage keeps only
  // the UI that later stages can still select.
  def realign(curr: UInt, older: UInt): UInt =
    (0 until offsetW).foldRight(Cat(curr, older)) { (stage, ui) =>
      val step = 1 << stage
      Mux(
        shift(stage),
        ui(ui.getWidth - 1, step),
        ui(ui.getWidth - step - 1, 0)
      )
    }

  // First word that has arrived completely leaves from its start on, and the
  // pattern reader ignores what follows it. In Active the shift alone is
  // enough.
  val startsAtZero = usable(0)
  val wholeWord = startsAtZero && relock
  def fromStart(curr: UInt): UInt =
    Mux1H(firstFits, Seq.tabulate(serRatio)(p => curr >> p))
  val asItStarts = firstLeaves && !io.active
  def select(curr: UInt, older: UInt): UInt =
    Mux(asItStarts, fromStart(curr), realign(curr, older))

  // In training a start within the window of the old shift makes this word idle
  val startInOldWindow = (usable & oldWindow).orR

  // One shift for all Lanes, as deskew training covers the skew between them
  for (lane <- 0 until afeParams.mbLanes) {
    io.out.data(lane) := select(io.in.data(lane), prevData(lane))
  }
  io.out.valid := Mux(
    asItStarts,
    fromStart(liveWord),
    Mux(
      newBurst && startInOldWindow && !io.active,
      0.U,
      realign(liveWord, liveOlder)
    )
  )

  // Not aligned, as there is no Valid during clock repair
  io.out.clkP := io.in.clkP
  io.out.clkN := io.in.clkN
  io.out.trk := io.in.trk

  io.burstStart := burstStart

  // Words follow each other directly only with the same shift, and bursts if
  // only idle is between them
  val beforeStart = ~(afterStart | usable)
  val overStart = Mux(
    startInOldWindow,
    (word & beforeStart).orR || (prevValid & ~oldWindow(serRatio - 1, 1)).orR,
    (word & beforeStart & ~oldWindow).orR
  )

  // Word that passed unchanged had the full shift, whatever the register
  // shows
  val shiftUsed = Mux(wholeWord, (serRatio - 1).U, shiftReg)
  val wordMoved = RegInit(false.B)
  when(io.inValid) {
    startWaits := newBurst && !firstLeaves || nextStart
    wordMoved := Mux(
      newBurst && !startsAtZero,
      overStart || nextShift =/= fromRise,
      nextShift =/= shiftUsed
    )
  }.elsewhen(io.test.opens) {
    startWaits := false.B
  }
  io.wordMoved := wordMoved || (newBurst && startsAtZero && overStart)

  // Burst that began before the test started doesn't belong to it
  io.wordStart := io.inValid &&
    ((startWaits && !io.test.opens) || lateStart || (newBurst && firstLeaves))

  io.locked := locked

  io.offset := (serRatio - 1).U - shiftReg

  // Status for bring-up, which no logic reads
  dontTouch(io.locked)
  dontTouch(io.offset)
}

package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.AfeParams

/** Test that a training state requests. A named bundle, so that a clock
  * crossing can transfer it.
  */
class PatternReaderReq extends Bundle {
  val patternType = PatternSelect()
  val comparisonMode = ComparisonMode()
  val errorThreshold = UInt(16.W)
  val doConsecutiveCount = Bool()

  // Only Burst mode has pauses, so in Continuous mode a pause means that Valid
  // was lost
  val burstMode = Bool()

  // Guaranteed length of the pattern, or of each burst in Burst mode, so that
  // Valid that is lost at its end is also detected. 0 means unknown.
  val patternUi = UInt(16.W)

  // Number of bursts in Burst mode, used only if their length is known, and the
  // idle between them, see `LinkOperationParameters.idleUi`
  val iterationCount = UInt(16.W)
  val idleUi = UInt(LinkOperationParameters.idleUiWidth.W)
}

/** Result of a test for each Lane and in total. */
class PatternReaderResp(numMbLanes: Int) extends Bundle {
  val perLaneStatusBits = Vec(numMbLanes, Bool())
  val aggregateStatus = Bool()

  // Valid Lane, also in the tests of the Data Lanes
  val validStatus = Bool()
}

/** One request, and its result once the test is over. The Lane code isn't
  * included, as it belongs to the Link.
  */
class PatternReaderClientIO(numMbLanes: Int) extends Bundle {
  val req = Flipped(Decoupled(new PatternReaderReq))
  val done = Input(Bool())
  val resp = Decoupled(new PatternReaderResp(numMbLanes))
  val verdictFinal = Output(Bool())
}

/** Ports of the reader, with the Lanes on which the remote sends. */
class PatternReaderIO(numMbLanes: Int)
    extends PatternReaderClientIO(numMbLanes) {
  val remoteFuncLanes = Input(UInt(3.W))
}

/** Counts the correct iterations in a row over one word. Only a small offset
  * ripples through the logic, which keeps the long count off the critical path
  * of the receive clock.
  */
object PatternIterFold {
  def apply(
      xorWord: UInt,
      segs: Seq[(Int, Int, Boolean)],
      prevDirty: Bool,
      prevCount: UInt,
      target: UInt
  ): (UInt, Bool) = {
    val numCloses = segs.count(_._3)
    val offW = log2Ceil(numCloses + 1) max 1
    val diff = target - prevCount

    var dirty: Bool = prevDirty
    var fromPrev: Bool = true.B
    var offset: UInt = 0.U(offW.W)
    var hit: Bool = diff === 0.U

    for ((lo, hi, closes) <- segs) {
      val running = dirty || xorWord(hi, lo).orR
      if (closes) {
        // Iterations completed so far, so one more fits in offW bits
        val inc = offset +% 1.U
        val reach = Mux(fromPrev, diff === inc, target === inc)
        hit = hit || Mux(running, target === 0.U, reach)
        fromPrev = fromPrev && !running
        offset = Mux(running, 0.U(offW.W), inc)
        dirty = false.B
      } else {
        dirty = running
      }
    }
    val count = Mux(hit, target, Mux(fromPrev, prevCount + offset, offset))
    (count, dirty)
  }
}

/** Compares the received Lanes with a training pattern, on the receive word
  * clock.
  *
  *   - Request starts a test and cancels one that is still open. With
  *     `restartOnRequest` this works in every state, as a parked clock can
  *     leave an old test open.
  *   - Words before the pattern don't count, but Valid lost within it does.
  *   - Every Lane has its own result, including Valid. A masked Lane passes.
  *   - Result is complete with the last word of the pattern and needs no
  *     further edge, as the remote may stop its clock.
  *   - Test fails if it has seen no pattern, detected the start late, or missed
  *     a part, as the wrong UI in that part are unknown. Up to `wordsInPhy`
  *     words may be missing, as the PHY can still hold them, but none once idle
  *     has followed the pattern.
  *
  * Lane map has to hold while a test is open, or the result mixes two widths.
  * `done` may arrive only once the remote has sent the whole pattern, or a good
  * test can fail.
  */
class PatternReader(afeParams: AfeParams, restartOnRequest: Boolean = false)
    extends Module {
  val groupsPerWord = afeParams.mbSerializerRatio / ValidFraming.GroupUI

  val io = IO(new Bundle {
    val interfaceIo = new PatternReaderIO(afeParams.mbLanes)
    val rxLfsrCtrl = new Bundle {
      val increment = Output(Bool())

      // Groups of 8 UI in this word that the remote sent
      val groups = Output(UInt(log2Ceil(groupsPerWord + 1).W))
      val resetLfsr = Output(Bool())
      val pattern =
        Input(Vec(afeParams.mbLanes, UInt(afeParams.mbSerializerRatio.W)))
    }
    val laneMaskRx = Input(UInt(afeParams.mbLanes.W))

    // Words that the PHY can still hold after the remote's clock has stopped
    val wordsInPhy = Input(UInt(AfeParams.wordsInPhyWidth.W))
    val mbRxLaneIo =
      Input(new MainbandLanes(afeParams.mbLanes, afeParams.mbSerializerRatio))
    val mbRxValid = Input(Bool())

    // Valid Lane of this word as received, not aligned
    val mbRxRawValid = Input(UInt(afeParams.mbSerializerRatio.W))

    // This word is the first one of a burst, and the idle before it is too
    // short for the first burst of a test
    val mbRxWordStart = Input(Bool())
    val mbRxStartCrowded = Input(Bool())

    // This word doesn't directly follow the one before it
    val mbRxWordMoved = Input(Bool())
    val testGrid = new RxTestGridIO(afeParams.mbSerializerRatio)
  })

  val serRatio = afeParams.mbSerializerRatio
  require(
    serRatio > 0,
    "PatternReader requires a positive mainband serializer ratio"
  )

  // Count stops one word after its threshold. The additional bit is wide
  // enough for that with any threshold, so no count wraps.
  val thresholdWidth = 16
  val errCountWidth = thresholdWidth + 1
  require(serRatio < (1 << thresholdWidth), "A word has more UI than a count")
  val mismatchCountWidth = log2Ceil(serRatio + 1)
  val numConsecutive = 16 // 16 iterations in a row pass

  // Splits the word of one phase into segments (lo, hi, closes), one for each
  // iteration. A word is `wordWidth` units long and an iteration
  // `patternWidth`, and the first word begins `shift` units into an iteration.
  def iterationSegments(
      patternWidth: Int,
      phase: Int,
      wordWidth: Int = serRatio,
      shift: Int = 0
  ): Seq[(Int, Int, Boolean)] = {
    val segs = scala.collection.mutable.ListBuffer.empty[(Int, Int, Boolean)]
    var lo = 0
    for (b <- 0 until wordWidth) {
      val closesIteration =
        ((phase * wordWidth + b + shift) % patternWidth) == (patternWidth - 1)
      if (closesIteration) {
        segs += ((lo, b, true))
        lo = b + 1
      }
    }
    if (lo <= wordWidth - 1) { segs += ((lo, wordWidth - 1, false)) }
    segs.toSeq
  }

  // Count stops at the target, so a later error can't undo a pass
  def foldWordIterations(
      xorWord: UInt,
      segs: Seq[(Int, Int, Boolean)],
      prevDirty: Bool,
      prevCount: UInt,
      target: UInt
  ): (UInt, Bool) =
    PatternIterFold(xorWord, segs, prevDirty, prevCount, target)

  def consecutiveIterNext(
      patternWidth: Int,
      numPhases: Int,
      phaseReg: UInt,
      xorWord: UInt,
      prevDirty: Bool,
      prevCount: UInt,
      target: UInt
  ): (UInt, Bool) =
    foldByPhase(
      iterationSegments(patternWidth, _),
      numPhases,
      phaseReg,
      xorWord,
      prevDirty,
      prevCount,
      target
    )

  // Only phases that complete an iteration need this logic, which saves area
  def foldByPhase(
      segments: Int => Seq[(Int, Int, Boolean)],
      numPhases: Int,
      phaseReg: UInt,
      xorWord: UInt,
      prevDirty: Bool,
      prevCount: UInt,
      target: UInt
  ): (UInt, Bool) = {
    if (numPhases == 1) {
      foldWordIterations(xorWord, segments(0), prevDirty, prevCount, target)
    } else {
      val closingPhases =
        (0 until numPhases).filter(p => segments(p).exists(_._3))
      val closingFolds = closingPhases.map { p =>
        p -> foldWordIterations(
          xorWord,
          segments(p),
          prevDirty,
          prevCount,
          target
        )
      }
      val nonClosingCount = prevCount
      val nonClosingDirty = prevDirty || xorWord.orR
      val selectedCount = MuxLookup(phaseReg, nonClosingCount)(
        closingFolds.map { case (p, (count, _)) => p.U -> count }
      )
      val selectedDirty = MuxLookup(phaseReg, nonClosingDirty)(
        closingFolds.map { case (p, (_, dirty)) => p.U -> dirty }
      )
      (selectedCount, selectedDirty)
    }
  }

  def selectPatternWord(
      words: Seq[UInt],
      phase: UInt,
      phaseWidth: Int
  ): UInt = {
    require(
      words.nonEmpty,
      "PatternReader pattern lookup must contain at least one word"
    )

    if (words.length == 1) {
      words.head
    } else {
      MuxLookup(phase, words.head)(
        words.zipWithIndex.map { case (word, idx) =>
          idx.U(phaseWidth.W) -> word
        }
      )
    }
  }

  val start =
    if (restartOnRequest) io.interfaceIo.req.valid
    else io.interfaceIo.req.fire

  // Spec has no preamble, so after a stopped clock the remote's first word
  // may arrive with the edge that starts the test. That word already belongs to
  // the test, so the signals that end in E use the request itself on that edge.

  // ===========================================================================
  // Pattern references
  // ===========================================================================
  val valTrainWidth = PatternDefs.valTrainWidth
  val valTrainPattern = PatternDefs.valTrain
  val valTrainPatternWords =
    PatternDefs.repeatedPatternWords(valTrainPattern, valTrainWidth, serRatio)
  val validPhaseWidth = log2Ceil(math.max(2, valTrainPatternWords.length))
  val validPhaseReg = RegInit(0.U(validPhaseWidth.W))
  val validPhaseE = Mux(start, 0.U, validPhaseReg)
  val validPhaseLimit = (valTrainPatternWords.length - 1).U(validPhaseWidth.W)
  val valTrainRefPattern =
    selectPatternWord(valTrainPatternWords, validPhaseE, validPhaseWidth)

  val perLanePatternWidth = PatternDefs.perLaneIdWidth
  val perLaneIdPatternWords = Seq.tabulate(afeParams.mbLanes) { lane =>
    PatternDefs.repeatedPatternWords(
      PatternDefs.perLaneId(lane),
      perLanePatternWidth,
      serRatio
    )
  }
  val perLaneIdPhaseWidth = log2Ceil(
    math.max(2, perLaneIdPatternWords.head.length)
  )
  val perLaneIdPhaseReg = RegInit(0.U(perLaneIdPhaseWidth.W))
  val perLaneIdPhaseE = Mux(start, 0.U, perLaneIdPhaseReg)
  val perLaneIdPhaseLimit =
    (perLaneIdPatternWords.head.length - 1).U(perLaneIdPhaseWidth.W)
  val perLaneIdRefPattern = VecInit(
    perLaneIdPatternWords.map(words =>
      selectPatternWord(words, perLaneIdPhaseE, perLaneIdPhaseWidth)
    )
  )

  // Valid shows where a group starts, but a Lane ID has two groups. If the
  // start of a burst was hidden, an ID may start with either one. So
  // consecutive IDs are counted at both positions, here from the middle of an
  // ID.
  val idGroups = perLanePatternWidth / ValidFraming.GroupUI
  require(idGroups == 2, "PatternReader counts Lane IDs at two places")
  val lateIdRefPattern = VecInit(Seq.tabulate(afeParams.mbLanes) { lane =>
    selectPatternWord(
      PatternDefs.repeatedPatternWords(
        PatternDefs.perLaneIdLate(lane),
        perLanePatternWidth,
        serRatio
      ),
      perLaneIdPhaseE,
      perLaneIdPhaseWidth
    )
  })

  val sIdle :: sDetect :: sResult :: Nil = Enum(3)
  val state = RegInit(sIdle)

  val patternTypeReg = RegInit(PatternSelect.CLKREPAIR)
  val comparisonModeReg = RegInit(ComparisonMode.PERLANE)
  val doConsecutiveCountReg = RegInit(false.B)
  val burstModeReg = RegInit(false.B)
  val patternTypeE =
    Mux(start, io.interfaceIo.req.bits.patternType, patternTypeReg)
  val comparisonModeE =
    Mux(start, io.interfaceIo.req.bits.comparisonMode, comparisonModeReg)
  val burstModeE = Mux(start, io.interfaceIo.req.bits.burstMode, burstModeReg)

  // In consecutive mode, the number of correct iterations for a pass
  val errorThresholdReg = RegInit(0.U(thresholdWidth.W))

  // One slot for each Lane, one for Valid in the tests of the Data Lanes, and
  // one for the aggregate, which counts a wrong UI once for all Lanes
  val validSlot = afeParams.mbLanes
  val aggregateSlot = validSlot + 1
  val numSlots = aggregateSlot + 1

  // Slots that can count consecutive iterations
  val runSlots = validSlot + 1

  // Wrong UI in error count mode, correct iterations in consecutive mode
  val patternCounterReg = RegInit(
    VecInit(Seq.fill(numSlots)(0.U(errCountWidth.W)))
  )

  // Marks an iteration with an error while it spans several cycles
  val iterDirtyReg = RegInit(VecInit(Seq.fill(runSlots)(false.B)))

  // Same two for Lane IDs that start with the second group. A test starts
  // in the middle of such an ID, which can't count.
  val lateCount = RegInit(
    VecInit(Seq.fill(afeParams.mbLanes)(0.U(log2Ceil(numConsecutive + 1).W)))
  )
  val lateDirty = RegInit(VecInit(Seq.fill(afeParams.mbLanes)(true.B)))

  // Gated with mbRxValid, so the first word has phase 0
  val counterEn = (state === sDetect || start) && io.mbRxValid

  val sawBurst = RegInit(false.B)

  val consecutiveE = Mux(
    start,
    io.interfaceIo.req.bits.doConsecutiveCount,
    doConsecutiveCountReg
  )

  // 16 iterations in a row pass at any position, so a length isn't used with
  // them
  val patternUiReg = RegInit(0.U(16.W))
  val patternUiE = Mux(
    start,
    Mux(consecutiveE, 0.U, io.interfaceIo.req.bits.patternUi),
    patternUiReg
  )
  patternUiReg := patternUiE

  val knownLength = patternUiE =/= 0.U

  // Pattern that doesn't consist of whole words has its short word first, as
  // the remote's clock may stop too early for a short last one
  val uiInShortWord = patternUiE(log2Ceil(serRatio) - 1, 0)
  val hasShortWord = uiInShortWord =/= 0.U
  val wordsPerRun = (patternUiE >> log2Ceil(serRatio)) +& hasShortWord

  // Words of the burst that are still to come, without the current one
  val wordsLeft = RegInit(0.U(wordsPerRun.getWidth.W))

  io.interfaceIo.req.ready := state === sIdle
  io.interfaceIo.resp.valid := state === sResult

  val verdictFinal = RegInit(true.B)

  // From a flop, as a Sync3 reads it, and set together with the state, as
  // rxDivClk may have no further edge. MBINIT can't wait for it, as its clock
  // parks.
  io.interfaceIo.verdictFinal := verdictFinal

  switch(state) {
    is(sDetect) {
      when(io.interfaceIo.done) {
        state := sResult
        verdictFinal := true.B
      }
    }
    is(sResult) {
      when(io.interfaceIo.resp.fire) { state := sIdle }
    }
  }
  when(start) {
    state := sDetect
    verdictFinal := false.B
    patternTypeReg := io.interfaceIo.req.bits.patternType
    comparisonModeReg := io.interfaceIo.req.bits.comparisonMode
    doConsecutiveCountReg := io.interfaceIo.req.bits.doConsecutiveCount
    burstModeReg := io.interfaceIo.req.bits.burstMode

    when(io.interfaceIo.req.bits.doConsecutiveCount) {
      errorThresholdReg := numConsecutive.U
    }.otherwise {
      errorThresholdReg := io.interfaceIo.req.bits.errorThreshold
    }
  }

  // Result depends on the Lane map, so the map is held after a test, when
  // the LTSM may change it. During a test it follows the input, as it can cross
  // an edge late.
  val tracking = start || state === sDetect
  val funcLanes = Mux(
    tracking,
    io.interfaceIo.remoteFuncLanes,
    RegEnable(io.interfaceIo.remoteFuncLanes, "b011".U(3.W), tracking)
  )

  // From Training Setup 3, which software may write at any time, so a test
  // keeps the mask from its start
  val laneMask = Mux(
    start,
    io.laneMaskRx,
    RegEnable(io.laneMaskRx, 0.U(afeParams.mbLanes.W), start)
  )
  val laneMap = PatternLaneMap.decodeLaneMap(funcLanes, afeParams.mbLanes)

  val notClkRepair = patternTypeE =/= PatternSelect.CLKREPAIR

  // Tests that compare every word. In MBINIT Valid is undriven before them, so
  // a start can't be told from noise. They pass with 16 in a row at any
  // position, and the aligner follows each group until the pattern is found.
  def countsGroups(consecutive: Bool, pattern: PatternSelect.Type): Bool =
    consecutive && (pattern === PatternSelect.VALTRAIN ||
      pattern === PatternSelect.PERLANEID)
  val groupDetect = countsGroups(doConsecutiveCountReg, patternTypeReg)
  val groupDetectE = Mux(
    start,
    countsGroups(consecutiveE, io.interfaceIo.req.bits.patternType),
    groupDetect
  )
  val hunting = (state === sDetect) && !start && groupDetect

  // All other tests ignore what comes before the first burst. If the remote
  // gates its clock, the last words of the previous test can arrive then.
  val begun = hunting || (sawBurst && !start) || io.mbRxWordStart

  io.testGrid.hunt := hunting
  io.testGrid.continuous := (state === sDetect) && !groupDetect &&
    (!burstModeReg || patternUiReg =/= 0.U)
  val inBurst = sawBurst && (!burstModeReg || wordsLeft =/= 0.U)
  io.testGrid.running := inBurst

  // Only from flops, as the start of a word in the aligner depends on it
  val wordsPerRunReg = RegNext(wordsPerRun, 0.U)
  io.testGrid.ending := burstModeReg && (wordsLeft === 1.U ||
    (wordsLeft === 0.U && wordsPerRunReg === 1.U))
  io.testGrid.opens := start
  io.testGrid.firstWordUi := uiInShortWord
  io.testGrid.oneGroup := patternUiE === ValidFraming.GroupUI.U
  val framed = (start || state === sDetect) && !groupDetectE &&
    notClkRepair && (!burstModeE || knownLength)
  io.testGrid.framed := framed
  io.testGrid.bursts := framed && burstModeE
  io.testGrid.idleUi := RegEnable(io.interfaceIo.req.bits.idleUi, 0.U, start)

  // Burst that never arrives looks like a longer pause, so only the count of
  // the remaining bursts shows it
  val burstsLeft = RegInit(
    0.U(io.interfaceIo.req.bits.iterationCount.getWidth.W)
  )
  val burstBegins =
    io.mbRxWordStart && (start || !sawBurst || burstsLeft =/= 0.U)

  // Current burst is still included in the count
  val twoLeft = burstsLeft > 1.U
  io.testGrid.twoLeft := twoLeft
  io.testGrid.oneComes := Mux(inBurst, twoLeft, burstsLeft =/= 0.U)

  // Valid with only zeros is idle, except for CLKREPAIR, where a parked clock
  // Lane is a failure. With a known length every word outside the pattern is
  // idle, so a wrong UI there doesn't count.
  val validIdle = notClkRepair && Mux(
    knownLength,
    !burstBegins,
    io.mbRxLaneIo.valid === 0.U || !begun
  )

  // Continuous mode and a burst of known length have no pauses. So once
  // started, a word without Valid is compared like any other, and the reference
  // continues.
  val inPattern =
    sawBurst && !start && Mux(knownLength, wordsLeft =/= 0.U, !burstModeE)
  val patternWordSeen = counterEn && (!validIdle || inPattern)

  // Every pattern except CLKREPAIR sends VALTRAIN on the Valid Lane
  val validWord = patternWordSeen && notClkRepair
  when(validWord) {
    validPhaseReg := Mux(
      validPhaseE === validPhaseLimit,
      0.U,
      validPhaseE + 1.U
    )
  }
  val perLaneIdWord =
    patternWordSeen && (patternTypeE === PatternSelect.PERLANEID)
  when(perLaneIdWord) {
    perLaneIdPhaseReg := Mux(
      perLaneIdPhaseE === perLaneIdPhaseLimit,
      0.U,
      perLaneIdPhaseE + 1.U
    )
  }

  // ===========================================================================
  // Comparison, stage 1 of 2
  // ===========================================================================
  // After a degrade each logical Lane keeps its ID and its seed
  val remotePattern = Wire(Vec(afeParams.mbLanes, UInt(serRatio.W)))
  val localPattern = Wire(Vec(afeParams.mbLanes, UInt(serRatio.W)))
  remotePattern.foreach(_ := 0.U)
  localPattern.foreach(_ := 0.U)

  // CLKREPAIR has separate counts
  when(counterEn) {
    switch(patternTypeE) {
      is(PatternSelect.VALTRAIN) {
        remotePattern(0) := io.mbRxLaneIo.valid
        localPattern(0) := valTrainRefPattern
      }
      is(PatternSelect.PERLANEID) {
        remotePattern.zipWithIndex.foreach { case (res, i) =>
          res := Mux(laneMap(i), io.mbRxLaneIo.data(i), 0.U)
        }
        localPattern.zipWithIndex.foreach { case (res, i) =>
          res := Mux(laneMap(i), perLaneIdRefPattern(i), 0.U)
        }
      }
      is(PatternSelect.LFSR) {
        remotePattern.zipWithIndex.foreach { case (res, i) =>
          res := Mux(laneMap(i), io.mbRxLaneIo.data(i), 0.U)
        }
        localPattern.zipWithIndex.foreach { case (res, i) =>
          res := Mux(laneMap(i), io.rxLfsrCtrl.pattern(i), 0.U)
        }
      }
    }
  }

  // Mask selects Data Lanes, so it applies only to PERLANEID and LFSR
  def maskApplies(patternType: PatternSelect.Type): Bool =
    (patternType === PatternSelect.PERLANEID) ||
      (patternType === PatternSelect.LFSR)
  val maskAppliesToSlot = maskApplies(patternTypeReg)
  val maskAppliesE = maskApplies(patternTypeE)

  // A set bit masks a Lane, unlike in the other Lane vectors here
  val laneMasked = VecInit(Seq.tabulate(afeParams.mbLanes) { i =>
    maskAppliesToSlot && laneMask(i)
  })
  val laneMaskedE = VecInit(Seq.tabulate(afeParams.mbLanes) { i =>
    maskAppliesE && laneMask(i)
  })

  // Clock continues after a pattern, so words without Valid follow it. One
  // within the length of the pattern means that the Link lost Valid.
  val nextBurst =
    burstModeReg && sawBurst && wordsLeft === 0.U && burstBegins
  val wordsLeftE = Mux(start || nextBurst, wordsPerRun, wordsLeft)
  val inLength = wordsLeftE =/= 0.U

  // Word on the edge that ends the test arrives too late to be compared
  val inTime = start || !io.interfaceIo.done
  wordsLeft := wordsLeftE - (patternWordSeen && inLength && inTime)

  // Burst counts with its last word. Clock repair has no Valid for that.
  val burstsLeftE = Mux(
    start,
    Mux(
      // Without a length a lost burst wouldn't show. So such a test waits for
      // one more, which never arrives, and fails.
      burstModeE && notClkRepair && !io.interfaceIo.req.bits.doConsecutiveCount,
      Mux(patternUiE =/= 0.U, io.interfaceIo.req.bits.iterationCount, 1.U),
      0.U
    ),
    burstsLeft
  )
  val burstEnds = patternWordSeen && wordsLeftE === 1.U && inTime
  burstsLeft := burstsLeftE - (burstEnds && burstsLeftE =/= 0.U)

  // What follows the UI of a short first word is received again with the next
  // word
  val firstIsShort = hasShortWord && wordsLeftE === wordsPerRun
  val sent = VecInit(Seq.tabulate(serRatio) { i =>
    !firstIsShort || i.U < uiInShortWord
  }).asUInt

  // Masks the XOR, as a masked Lane would otherwise affect the aggregate and
  // the dirty bit
  val xorResult = VecInit(
    Seq.tabulate(afeParams.mbLanes)(i =>
      Mux(
        laneMaskedE(i),
        0.U(serRatio.W),
        (remotePattern(i) ^ localPattern(i)) & sent
      )
    )
  )

  // Wrong groups of the word for an ID that starts with the second group. A
  // group that wasn't sent belongs to no ID.
  val lateWrong = VecInit(Seq.tabulate(afeParams.mbLanes) { i =>
    val diff = (remotePattern(i) ^ lateIdRefPattern(i)) | ~sent
    VecInit(Seq.tabulate(groupsPerWord) { g =>
      diff(ValidFraming.GroupUI * (g + 1) - 1, ValidFraming.GroupUI * g).orR
    }).asUInt
  })

  // Valid frames the Data Lanes in their tests, so it is also compared there
  val validXor = Mux(
    counterEn && maskAppliesE,
    (io.mbRxLaneIo.valid ^ valTrainRefPattern) & sent,
    0.U(serRatio.W)
  )

  // Zero in per Lane mode, so that the PopCount of the aggregate doesn't toggle
  val aggregateOrResult = Wire(UInt(serRatio.W))
  aggregateOrResult := 0.U
  when(comparisonModeE === ComparisonMode.AGGREGATE) {
    aggregateOrResult := VecInit(xorResult :+ validXor).reduceTree(_ | _)
  }

  val popCountResult = Wire(Vec(numSlots, UInt(mismatchCountWidth.W)))
  popCountResult(validSlot) := PopCount(validXor)
  popCountResult(aggregateSlot) := PopCount(aggregateOrResult)
  for (i <- 0 until afeParams.mbLanes) {
    popCountResult(i) := PopCount(xorResult(i))
  }

  def activeLanes(
      patternType: PatternSelect.Type,
      masked: Vec[Bool]
  ) = {
    val active = Wire(Vec(afeParams.mbLanes, Bool()))
    for (i <- 0 until afeParams.mbLanes) {
      active(i) := false.B
      switch(patternType) {
        is(PatternSelect.CLKREPAIR) {
          active(i) := (if (i < 3) true.B else false.B)
        }
        is(PatternSelect.VALTRAIN) {
          active(i) := (if (i == 0) true.B else false.B)
        }
        is(PatternSelect.PERLANEID) {
          active(i) := laneMap(i) && !masked(i)
        }
        is(PatternSelect.LFSR) { active(i) := laneMap(i) && !masked(i) }
      }
    }
    active
  }
  val slotActive = VecInit(
    activeLanes(patternTypeReg, laneMasked) ++ Seq(
      maskAppliesToSlot,
      comparisonModeReg === ComparisonMode.AGGREGATE
    )
  )

  // Two stages to meet timing. `detectPipeValid` marks a valid word, but
  // without a reset a simulation would start with X in the counters.
  val popCountPipe =
    RegNext(popCountResult, 0.U.asTypeOf(chiselTypeOf(popCountResult)))
  val xorPipe = RegNext(
    VecInit(xorResult :+ validXor),
    VecInit(Seq.fill(runSlots)(0.U(serRatio.W)))
  )
  val lateWrongPipe =
    RegNext(lateWrong, 0.U.asTypeOf(chiselTypeOf(lateWrong)))
  val validPhasePipe = RegNext(validPhaseE, 0.U(validPhaseWidth.W))
  val perLaneIdPhasePipe = RegNext(perLaneIdPhaseE, 0.U(perLaneIdPhaseWidth.W))

  val wordMovedPipe =
    RegNext(io.mbRxWordMoved && io.mbRxValid && hunting, false.B)

  // Start within a continuous pattern ends the run, as there is no pause. In
  // Burst mode only the first start does, as the words before it are left over
  // from the previous test.
  val burstStarted = RegInit(false.B)
  when(start) {
    burstStarted := false.B
  }.elsewhen(io.mbRxValid && io.mbRxWordStart) {
    burstStarted := true.B
  }
  val startBreaksRun = io.mbRxWordStart && !(burstModeReg && burstStarted)
  val runBrokenPipe = RegNext(
    io.mbRxValid && hunting && (io.mbRxWordMoved || startBreaksRun),
    false.B
  )

  // Match with a correct Valid confirms the position, as a damaged Lane can
  // also match a few UI off. After that wrong UI are errors and no reason to
  // search again, unless Valid is wrong for the length of 16 iterations.
  val lostWords = math.max(2, numConsecutive * ValidFraming.GroupUI / serRatio)
  val placeHeld = RegInit(false.B)
  val validMissed = RegInit(0.U(log2Ceil(lostWords).W))
  io.testGrid.held := placeHeld

  // Pause is skipped, as the zeros of the XOR would complete iterations that
  // were never sent
  val detectPipeValid = RegNext(patternWordSeen, false.B)

  when(patternWordSeen) {
    sawBurst := true.B
  }

  // ===========================================================================
  // Words that were never compared
  // ===========================================================================
  // Errors on Valid can hide a part of the pattern. Its wrong UI are unknown,
  // so no threshold allows for them, and three conditions detect it.
  //
  // Stopped clock can leave this many words in the PHY until the next
  // pattern. A good test may miss them at its end, if no idle has followed, or
  // see them before its start. Taken at the start, as the last result may still
  // be read then.
  val wordsInPhy =
    RegEnable(io.wordsInPhy, 0.U(AfeParams.wordsInPhyWidth.W), start)

  // First condition is that the pattern was already running before the
  // detected start
  val waiting = framed && (start || !sawBurst)
  val startCrowded = RegInit(false.B)
  when(waiting && io.mbRxValid && io.mbRxWordStart) {
    startCrowded := io.mbRxStartCrowded
  }.elsewhen(start) {
    startCrowded := false.B
  }

  // Second condition is that the pattern had started and paused. Its Valid
  // is high for half of the UI, far more than errors in idle. The word before
  // the start can hold the first UI of the burst, so it doesn't count.
  val looksLikePattern = io.mbRxValid &&
    PopCount(io.mbRxRawValid) >= (3 * serRatio / 8).U

  // For the last word that arrived in time. Holds once the test ends, or the
  // result could still change.
  val lastLooked = RegInit(false.B)
  val wordsAhead = RegInit(0.U((AfeParams.wordsInPhyWidth + 1).W))
  val tooManyAhead = wordsAhead > wordsInPhy
  when(start || state === sDetect && io.mbRxValid && inTime) {
    lastLooked := looksLikePattern
  }
  when(start) {
    wordsAhead := 0.U
  }.elsewhen(
    waiting && io.mbRxValid && !io.mbRxWordStart && lastLooked && !tooManyAhead
  ) {
    wordsAhead := wordsAhead + 1.U
  }

  // Third condition is that part of the length never arrived. The remote
  // asks for the results only after it has sent everything, so only words that
  // a PHY still holds can be missing.
  val cutShort = wordsLeft > wordsInPhy
  val endedEarly = wordsLeft =/= 0.U && !lastLooked
  val allCompared =
    !startCrowded && !tooManyAhead && !cutShort && !endedEarly

  // ===========================================================================
  // Counters, stage 2 of 2
  // ===========================================================================
  def compStatus(count: UInt): Bool =
    Mux(
      doConsecutiveCountReg,
      count === errorThresholdReg,
      count <= errorThresholdReg
    )
  val patternCompStatus = VecInit(patternCounterReg.map(compStatus))

  // Each count after the next edge, with the word in the pipeline. The spec's
  // postamble of 16 UI leaves no edge after the one of the last word, so the
  // result can't wait for the counters.
  val counterNext = WireInit(patternCounterReg)

  // Word that doesn't directly follow skips some UI, so a run that hasn't
  // reached the target restarts with it
  def countInRow(slot: Int): UInt = Mux(
    runBrokenPipe && !patternCompStatus(slot),
    0.U,
    patternCounterReg(slot)
  )

  // After a break the word lacks the first part of an ID that it continues. At
  // each start of a word this holds for one of the two positions.
  val idOpenPipe = perLaneIdPhasePipe =/= 0.U
  def idDirty(lane: Int): Bool =
    iterDirtyReg(lane) || (runBrokenPipe && idOpenPipe)
  def lateIdDirty(lane: Int): Bool =
    lateDirty(lane) || (runBrokenPipe && !idOpenPipe)

  val findsIds = doConsecutiveCountReg &&
    (patternTypeReg === PatternSelect.PERLANEID)
  def lateDone(count: UInt): Bool = count === numConsecutive.U
  val lateNext = WireInit(lateCount)
  when(findsIds && detectPipeValid && (state === sDetect)) {
    for (i <- 0 until afeParams.mbLanes) {
      val (count, dirty) = foldByPhase(
        iterationSegments(idGroups, _, groupsPerWord, shift = 1),
        perLaneIdPatternWords.head.length,
        perLaneIdPhasePipe,
        lateWrongPipe(i),
        lateIdDirty(i),
        Mux(runBrokenPipe && !lateDone(lateCount(i)), 0.U, lateCount(i)),
        numConsecutive.U
      )
      when(slotActive(i)) {
        lateNext(i) := count
        lateDirty(i) := dirty
      }
    }
  }
  lateCount := lateNext

  val laneMatches = VecInit((0 until afeParams.mbLanes).map { i =>
    slotActive(i) &&
    (xorPipe(i) === 0.U || (findsIds && lateWrongPipe(i) === 0.U))
  }).asUInt.orR

  // REPAIRVAL tests Valid itself, in slot 0
  val validRight = Mux(
    patternTypeReg === PatternSelect.VALTRAIN,
    xorPipe(0),
    xorPipe(validSlot)
  ) === 0.U
  when(start || io.mbRxWordStart) {
    // Word in the pipeline is from before the start
    placeHeld := false.B
    validMissed := 0.U
  }.elsewhen(hunting && detectPipeValid) {
    when(laneMatches && validRight) { placeHeld := true.B }

    // Word that doesn't directly follow is the first one at the new position
    val missed = Mux(wordMovedPipe, 0.U, validMissed)
    when(validRight) {
      validMissed := 0.U
    }.elsewhen(missed =/= (lostWords - 1).U) {
      validMissed := missed + 1.U
    }.otherwise {
      validMissed := 0.U
      placeHeld := false.B
    }
  }

  // detectPipeValid is high for one cycle longer than sDetect
  val clkTest = patternTypeReg === PatternSelect.CLKREPAIR
  val valTest =
    doConsecutiveCountReg && (patternTypeReg === PatternSelect.VALTRAIN)
  val countsHere = !clkTest && !valTest
  when(detectPipeValid && (state === sDetect) && countsHere) {
    when(doConsecutiveCountReg) {
      {
        for (i <- 0 until runSlots) {
          val xorWord = xorPipe(i)

          def perLane = consecutiveIterNext(
            perLanePatternWidth,
            perLaneIdPatternWords.head.length,
            perLaneIdPhasePipe,
            xorWord,
            idDirty(i),
            countInRow(i),
            errorThresholdReg
          )
          def valTrainFold = consecutiveIterNext(
            valTrainWidth,
            valTrainPatternWords.length,
            validPhasePipe,
            xorWord,
            iterDirtyReg(i),
            countInRow(i),
            errorThresholdReg
          )
          val (nextCount, nextDirty) =
            if (i == validSlot) valTrainFold else perLane
          when(slotActive(i)) {
            counterNext(i) := nextCount
            iterDirtyReg(i) := nextDirty
          }
        }
      }
    }.otherwise {
      for (i <- 0 until numSlots) {
        when(slotActive(i) && patternCompStatus(i)) {
          counterNext(i) := patternCounterReg(i) + popCountPipe(i)
        }
      }
    }
  }

  patternCounterReg := counterNext

  // ===========================================================================
  // Clock repair
  // ===========================================================================
  // No Valid shows where the clock pattern starts, and any 16 correct
  // iterations in a row have to pass, so none may be used to find it. So each
  // Lane counts for every word at which the pattern can be. A count moves on
  // with the word expected next and needs no phase.
  val clkWordValues = PatternDefs.repeatedPatternValues(
    PatternDefs.clkRepair,
    PatternDefs.clkRepairWidth,
    serRatio
  )
  val clkRxWords =
    Seq(io.mbRxLaneIo.clkP, io.mbRxLaneIo.clkN, io.mbRxLaneIo.trk)

  // Iteration ends only at a multiple of this number of UI
  val clkGroupUi = BigInt(PatternDefs.clkRepairWidth).gcd(serRatio).toInt
  val clkWord =
    patternWordSeen && (patternTypeE === PatternSelect.CLKREPAIR)
  val clkWrongPipe = RegEnable(
    VecInit(clkRxWords.map { word =>
      VecInit(clkWordValues.map { value =>
        val diff = word ^ value.U(serRatio.W)
        VecInit(Seq.tabulate(serRatio / clkGroupUi) { g =>
          diff(clkGroupUi * (g + 1) - 1, clkGroupUi * g).orR
        }).asUInt
      })
    }),
    0.U.asTypeOf(
      Vec(
        clkRxWords.length,
        Vec(clkWordValues.length, UInt((serRatio / clkGroupUi).W))
      )
    ),
    clkWord
  )

  // Test that starts after the start of an iteration has missed part of it
  def clkCountStart = VecInit(clkRxWords.map { _ =>
    VecInit(clkWordValues.map(_ => 0.U(log2Ceil(numConsecutive + 1).W)))
  })
  def clkDirtyStart = VecInit(clkRxWords.map { _ =>
    VecInit(clkWordValues.indices.map(phase => (phase != 0).B))
  })
  val clkCount = RegInit(clkCountStart)
  val clkDirty = RegInit(clkDirtyStart)
  val clkCountNext = WireInit(clkCount)
  when(detectPipeValid && (state === sDetect) && clkTest) {
    for (lane <- clkRxWords.indices; phase <- clkWordValues.indices) {
      val segs = iterationSegments(
        PatternDefs.clkRepairWidth / clkGroupUi,
        phase,
        serRatio / clkGroupUi
      )
      val wrong = clkWrongPipe(lane)(phase)
      val prevCount = clkCount(lane)(phase)
      val prevDirty = clkDirty(lane)(phase)
      val (count, dirty) =
        if (segs.exists(_._3)) {
          foldWordIterations(
            wrong,
            segs,
            prevDirty,
            prevCount,
            numConsecutive.U(prevCount.getWidth.W)
          )
        } else {
          (prevCount, prevDirty || wrong.orR)
        }
      val next = (phase + 1) % clkWordValues.length
      clkCountNext(lane)(next) := count
      clkDirty(lane)(next) := dirty
    }
  }
  clkCount := clkCountNext

  // ===========================================================================
  // Valid repair
  // ===========================================================================
  // Valid is undriven before this test, which can hide where the pattern
  // starts. So 16 iterations in a row are counted in the words as received, for
  // each UI at which one can start.
  val valWord = counterEn && consecutiveE &&
    (patternTypeE === PatternSelect.VALTRAIN)
  val valTail = RegEnable(
    io.mbRxRawValid(serRatio - 1, serRatio - valTrainWidth + 1),
    0.U((valTrainWidth - 1).W),
    valWord
  )

  // Iteration that began before the test isn't complete
  val valFollows = RegInit(false.B)
  valFollows := valWord || (valFollows && !start)
  val valSeen = Cat(io.mbRxRawValid, valTail)
  val valWrong = VecInit(Seq.tabulate(serRatio) { end =>
    val whole =
      if (end >= valTrainWidth - 1) true.B else valFollows && !start
    !whole || valSeen(end + valTrainWidth - 1, end) =/=
      valTrainPattern.U(valTrainWidth.W)
  }).asUInt
  val valWrongPipe = RegEnable(valWrong, 0.U(serRatio.W), valWord)
  val valPipeValid = RegNext(valWord, false.B)

  def valCountStart = VecInit(
    Seq.fill(valTrainWidth)(0.U(log2Ceil(numConsecutive + 1).W))
  )
  val valCount = RegInit(valCountStart)
  val valCountNext = WireInit(valCount)
  when(valPipeValid && (state === sDetect) && valTest) {
    for (place <- 0 until valTrainWidth) {
      val iterations = serRatio / valTrainWidth
      val wrong = VecInit(
        Seq.tabulate(iterations)(i => valWrongPipe(i * valTrainWidth + place))
      ).asUInt
      val (count, _) = foldWordIterations(
        wrong,
        Seq.tabulate(iterations)(i => (i, i, true)),
        false.B,
        valCount(place),
        numConsecutive.U(valCount(place).getWidth.W)
      )
      valCountNext(place) := count
    }
  }
  valCount := valCountNext

  // ===========================================================================
  // Verdict
  // ===========================================================================
  // The last word of the pattern may still be in the pipeline without another
  // edge, so all three terms come from flops
  val validInPipe = detectPipeValid && (state === sDetect)
  val validCounted = RegNext(validInPipe && !start, false.B)
  def passes(counts: Vec[UInt], late: Vec[UInt]): Vec[Bool] =
    VecInit(Seq.tabulate(numSlots) { i =>
      compStatus(counts(i)) ||
      (if (i < afeParams.mbLanes) lateDone(late(i)) else false.B)
    })
  val passNow = passes(patternCounterReg, lateCount)
  val passNext = passes(counterNext, lateNext)

  // In a test of clock or Valid repair, a count that has reached 16 stays there
  // until the next start, so the last word isn't needed
  def ran(counts: Seq[UInt]): Bool =
    counts.map(_ === numConsecutive.U).reduce(_ || _)
  val clkPass = clkCountNext.map(ran(_))
  val valPass = ran(valCountNext)
  val slotPassHeld = RegInit(VecInit(Seq.fill(numSlots)(false.B)))
  when(validCounted) { slotPassHeld := passNow }
  val slotPass = VecInit(Seq.tabulate(numSlots) { i =>
    val countPasses = Mux(
      validInPipe,
      passNext(i),
      Mux(validCounted, passNow(i), slotPassHeld(i))
    )

    // Number of wrong UI in a lost burst is unknown, so no threshold allows
    // for it
    val pass = countPasses && burstsLeft === 0.U && allCompared
    if (i == 0) Mux(clkTest, clkPass(0), Mux(valTest, valPass, pass))
    else if (i < clkPass.length) Mux(clkTest, clkPass(i), pass)
    else pass
  })

  // Masked Lane reports Pass, or REPAIRMB would remove it
  val perLaneResult = VecInit(Seq.tabulate(afeParams.mbLanes) { i =>
    laneMasked(i) || slotPass(i)
  })
  io.interfaceIo.resp.bits.perLaneStatusBits := perLaneResult

  // Covers everything that the test compares. If the aggregate passes, so does
  // every Lane, as its count is the highest.
  io.interfaceIo.resp.bits.aggregateStatus :=
    (perLaneResult ++ Seq(slotPass(validSlot), slotPass(aggregateSlot)))
      .zip(slotActive)
      .map { case (res, active) => !active || res }
      .reduce(_ && _)

  io.interfaceIo.resp.bits.validStatus := MuxCase(
    true.B,
    Seq(
      (patternTypeReg === PatternSelect.VALTRAIN) -> slotPass(0),
      maskAppliesToSlot -> slotPass(validSlot)
    )
  )

  // Pause must not advance this LFSR, or it would be ahead of the remote's.
  // On the edge of a start the receive domain advances it from the seed.
  io.rxLfsrCtrl.increment :=
    patternWordSeen && (patternTypeE === PatternSelect.LFSR)
  io.rxLfsrCtrl.groups := Mux(
    firstIsShort,
    uiInShortWord >> log2Ceil(ValidFraming.GroupUI),
    groupsPerWord.U
  )
  io.rxLfsrCtrl.resetLfsr :=
    start && (io.interfaceIo.req.bits.patternType === PatternSelect.LFSR)

  // Last, so that it has priority over the counters. A word on the edge of the
  // start has already set the phases from 0 above.
  when(start) {
    patternCounterReg.foreach(x => x := 0.U)
    iterDirtyReg.foreach(x => x := false.B)
    lateCount.foreach(x => x := 0.U)
    lateDirty.foreach(x => x := true.B)
    sawBurst := patternWordSeen
    slotPassHeld.foreach(x => x := false.B)
    clkCount := clkCountStart
    clkDirty := clkDirtyStart
    valCount := valCountStart
    when(!validWord) { validPhaseReg := 0.U }
    when(!perLaneIdWord) { perLaneIdPhaseReg := 0.U }
  }
}

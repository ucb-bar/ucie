package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.AfeParams

/** Length of a pattern, as in a start req. Continuous mode sends Burst Count
  * UI, and Burst mode repeats this with Idle Count UI in between.
  */
class PatternModeSetup extends Bundle {
  val burstMode = Bool()
  val burstCount = UInt(16.W)
  val idleCount = UInt(16.W)
  val iterationCount = UInt(16.W)
}

/** For patterns without a start req, whose length the training state defines.
  */
object PatternModeSetup {
  def fixed: PatternModeSetup = 0.U.asTypeOf(new PatternModeSetup)
}

/** Pattern to send and its length. A named bundle, so that a clock crossing can
  * transfer it.
  */
class PatternWriterReq extends Bundle {
  val patternType = PatternSelect()
  val mode = new PatternModeSetup
}

/** One request, and a pulse of `complete` once its pattern has been sent. */
class PatternWriterIO extends Bundle {
  val req = Flipped(Decoupled(new PatternWriterReq))
  val resp = new Bundle {
    val complete = Output(Bool())
  }
}

/** Sends the mainband training patterns, continuous or in bursts, on the
  * transmit word clock.
  *
  *   - One pattern runs at a time, and a request is taken only while none runs.
  *     A burst setting that can't be sent exactly is refused.
  *   - Pattern is sent completely under any back pressure, and `complete`
  *     arrives with its last word.
  *   - `stop` ends it with the next edge, and a request in the same cycle is
  *     lost.
  *   - Continuous length that isn't a whole number of Valid frames or Lane IDs
  *     is rounded up. One that is shorter than a single one is replaced by the
  *     length of the training state.
  *   - `quarterRate` has to hold while a word waits, or that word changes.
  */
class PatternWriter(afeParams: AfeParams) extends Module {
  val io = IO(new Bundle {
    val interfaceIo = new PatternWriterIO
    val mbTxLaneIo = Decoupled(
      new MainbandLanes(afeParams.mbLanes, afeParams.mbSerializerRatio)
    )
    val quarterRate = Input(Bool())
    val patternDrivesValid = Output(Bool())

    // Groups of 8 UI in this word for which a burst needs the clock
    val burstGroups =
      Output(UInt((afeParams.mbSerializerRatio / ValidFraming.GroupUI).W))

    // Ends the run with the next edge. `complete` then follows only if the last
    // word is taken on that edge.
    val stop = Input(Bool())
    val txLfsrCtrl = new Bundle {
      val pattern =
        Input(Vec(afeParams.mbLanes, UInt(afeParams.mbSerializerRatio.W)))
      val increment = Output(Bool())

      // Groups of 8 UI in this word that are sent
      val groups = Output(
        UInt(
          log2Ceil(
            afeParams.mbSerializerRatio / ValidFraming.GroupUI + 1
          ).W
        )
      )
      val resetLfsr = Output(Bool())
      val valid = Output(Bool())
    }
  })

  val serRatio = afeParams.mbSerializerRatio
  require(
    serRatio > 0,
    "PatternWriter requires a positive mainband serializer ratio"
  )
  require(
    Seq(8, 16).contains(afeParams.mbLanes),
    "PatternWriter supports spec-defined 8 or 16 mainband lanes"
  )

  // Counts in UI are divided by the serializer ratio with a shift
  require(
    isPow2(serRatio),
    s"PatternWriter requires a power-of-two serializer ratio, got $serRatio"
  )
  val serRatioLog = log2Ceil(serRatio)

  val numIter = 128 // Iterations of the clock repair pattern

  def exactNumCycles(patternName: String, numBits: Int): Int = {
    // Patterns are sent without padding
    require(
      numBits % serRatio == 0,
      s"PatternWriter $patternName pattern length $numBits must be divisible by serializer ratio $serRatio"
    )
    numBits / serRatio
  }

  // Words until the pattern starts at a word boundary again
  def patternNumPhases(patternWidth: Int): Int =
    patternWidth / BigInt(patternWidth).gcd(BigInt(serRatio)).toInt

  def lcm(a: Int, b: Int): Int = a / BigInt(a).gcd(BigInt(b)).toInt * b

  def selectPatternWord(words: Seq[UInt], phase: UInt): UInt = {
    require(
      words.nonEmpty,
      "PatternWriter pattern look up must contain at least one word"
    )

    if (words.length == 1) {
      words.head
    } else {
      // Index modulo this length stays aligned for every ratio
      MuxLookup(phase, words.head)(
        Seq.tabulate(maxPatternPhases) { idx =>
          idx.U(patternPhaseWidth.W) -> words(idx % words.length)
        }
      )
    }
  }

  // ===========================================================================
  // Pattern references and phase
  // ===========================================================================
  val clkPatternWidth = PatternDefs.clkRepairWidth
  val clkRepairPattern = PatternDefs.clkRepair
  val clkRepairPatternWords =
    PatternDefs.repeatedPatternWords(
      clkRepairPattern,
      clkPatternWidth,
      serRatio
    )
  val clkRepairPatternNumCycles =
    exactNumCycles("CLKREPAIR", numIter * clkPatternWidth)

  val valTrainPattern = PatternDefs.valTrain
  val valTrainWidth = PatternDefs.valTrainWidth
  val valTrainPatternWords =
    PatternDefs.repeatedPatternWords(valTrainPattern, valTrainWidth, serRatio)

  val perLanePatternWidth = PatternDefs.perLaneIdWidth
  val perLaneIdPatternWords = Seq.tabulate(afeParams.mbLanes) { lane =>
    PatternDefs.repeatedPatternWords(
      PatternDefs.perLaneId(lane),
      perLanePatternWidth,
      serRatio
    )
  }

  val fwClkPatternWidth = ForwardedClock.TileUI
  val fwClkPHalfWords =
    PatternDefs.repeatedPatternWords(
      ForwardedClock.clkPTile(false),
      fwClkPatternWidth,
      serRatio
    )
  val fwClkNHalfWords =
    PatternDefs.repeatedPatternWords(
      ForwardedClock.clkNTile(false),
      fwClkPatternWidth,
      serRatio
    )
  val fwClkPQuarterWords =
    PatternDefs.repeatedPatternWords(
      ForwardedClock.clkPTile(true),
      fwClkPatternWidth,
      serRatio
    )
  val fwClkNQuarterWords =
    PatternDefs.repeatedPatternWords(
      ForwardedClock.clkNTile(true),
      fwClkPatternWidth,
      serRatio
    )

  // All fields share one phase counter, so it wraps at the least common
  // multiple of their lengths
  val clkRepairPhases = patternNumPhases(clkPatternWidth)
  val fwClkAndValidPhases =
    lcm(patternNumPhases(valTrainWidth), patternNumPhases(fwClkPatternWidth))
  val valTrainPatternPhases = fwClkAndValidPhases
  val perLanePatternPhases =
    lcm(patternNumPhases(perLanePatternWidth), fwClkAndValidPhases)
  val lfsrPatternPhases = fwClkAndValidPhases

  val maxPatternPhases = Seq(
    clkRepairPhases,
    valTrainPatternPhases,
    perLanePatternPhases,
    lfsrPatternPhases
  ).max
  val patternPhaseWidth = log2Ceil(math.max(2, maxPatternPhases))
  val patternPhase = RegInit(0.U(patternPhaseWidth.W))

  // In words, for the clock repair pattern and the longest Burst Count of 16
  // bits
  val cycleCountWidth =
    math.max(log2Ceil(clkRepairPatternNumCycles), 16 - serRatioLog)
  val cycleCount = RegInit(0.U(cycleCountWidth.W))

  val inProgress = RegInit(false.B)
  val patternTypeReg = RegInit(PatternSelect.CLKREPAIR)

  // Stored with the request, so the comparison for the end of a burst uses a
  // register
  val burstLimit = RegInit(0.U(cycleCountWidth.W))
  val itersLeft = RegInit(0.U(16.W))

  // UI in the last word of a burst, or 0 for a whole word
  val uiInLastWord = RegInit(0.U(serRatioLog.W))

  // Burst can start within a word. Its words are then sent `burstShift` UI
  // later, and the rest is carried into the next one. `idleCount` is without
  // the idle that a short last word contains.
  val idleCount = RegInit(0.U(16.W))

  // Clock may stop only for a multiple of 8 UI and until the start of the
  // next burst. For any other Idle Count it runs throughout the idle.
  val clockRunsOn = RegInit(false.B)
  val burstShift = RegInit(0.U(serRatioLog.W))
  val inIdleSpan = RegInit(false.B)
  val idleWordsLeft = RegInit(0.U((idleCount.getWidth + 1 - serRatioLog).W))
  val carriedData =
    RegInit(VecInit(Seq.fill(afeParams.mbLanes)(0.U(serRatio.W))))
  val carriedValid = RegInit(0.U(serRatio.W))
  val carriedUi = RegInit(0.U(serRatioLog.W))

  // Only the carried end of the last burst is left to send
  val sendingTail = RegInit(false.B)

  val patternPhaseLimit =
    MuxLookup(patternTypeReg, (clkRepairPhases - 1).U(patternPhaseWidth.W))(
      Seq(
        PatternSelect.CLKREPAIR -> (clkRepairPhases - 1).U,
        PatternSelect.VALTRAIN -> (valTrainPatternPhases - 1).U,
        PatternSelect.PERLANEID -> (perLanePatternPhases - 1).U,
        PatternSelect.LFSR -> (lfsrPatternPhases - 1).U
      )
    )

  // ===========================================================================
  // Requests and bursts
  // ===========================================================================
  // The start req has no code for the clock repair pattern, so that pattern has
  // no mode
  val reqPatternType = io.interfaceIo.req.bits.patternType
  val reqMode = io.interfaceIo.req.bits.mode
  val modeApplies = reqPatternType =/= PatternSelect.CLKREPAIR
  val burstSelected = reqMode.burstMode && modeApplies

  val reqUi = Mux(
    burstSelected,
    reqMode.burstCount,
    LinkOperationParameters.sentUi(reqPatternType, reqMode.burstCount)
  )
  val reqRestOfWord =
    LinkOperationParameters.restOfWord(reqMode.burstCount, serRatio)

  val burstCountValid =
    LinkOperationParameters.wholeBurst(reqPatternType, reqMode.burstCount)

  // Pattern delivers one word in each clock, so the next burst can't start
  // within a short last word
  val idleFillsWord = reqMode.idleCount >= reqRestOfWord ||
    reqMode.iterationCount === 1.U

  val burstConfigValid = burstCountValid && idleFillsWord &&
    (reqMode.iterationCount =/= 0.U)

  // Burst that can't be sent exactly is refused, as one with padding would
  // match no reference. The test then waits for the timeout of its state.
  val burstConfigRefused = burstSelected && !burstConfigValid

  io.interfaceIo.req.ready := !inProgress && !burstConfigRefused

  val inBurst = !inIdleSpan && !sendingTail
  val atBurstEnd = cycleCount === burstLimit
  val lastIteration = itersLeft <= 1.U
  val finalPatternWord = atBurstEnd && lastIteration

  val endsShort = atBurstEnd && uiInLastWord =/= 0.U
  val groupUi = ValidFraming.GroupUI
  val groupsPerWord = serRatio / groupUi
  val groupsSent = Mux(
    endsShort,
    uiInLastWord >> log2Ceil(groupUi),
    groupsPerWord.U
  )
  val sent = VecInit(Seq.tabulate(serRatio) { i =>
    !endsShort || i.U < uiInLastWord
  }).asUInt

  // Shift moves part of the last word of a burst into an additional word
  val tailLeft = Mux(
    uiInLastWord === 0.U,
    burstShift =/= 0.U,
    (burstShift +& uiInLastWord) > serRatio.U
  )

  val uiEnd = burstShift +& Mux(endsShort, uiInLastWord, serRatio.U)
  val burstFollows = inIdleSpan || inBurst && !lastIteration
  io.burstGroups := VecInit(Seq.tabulate(groupsPerWord) { group =>
    val start = group * groupUi
    val started = burstShift < (start + groupUi).U || clockRunsOn
    start.U < carriedUi || inBurst && started && start.U < uiEnd ||
    clockRunsOn && burstFollows
  }).asUInt
  when(io.interfaceIo.req.fire) {
    carriedUi := 0.U
  }.elsewhen(io.mbTxLaneIo.fire) {
    carriedUi := Mux(inBurst && uiEnd > serRatio.U, uiEnd - serRatio.U, 0.U)
  }

  // UI from the start of the next word to the next burst
  val nextBurstStart = burstShift +& idleCount
  val nextIdleWords = nextBurstStart >> serRatioLog

  // Phase holds during the idle, as in the remote's reader
  when(io.mbTxLaneIo.fire && inBurst) {
    when(patternPhase === patternPhaseLimit) {
      patternPhase := 0.U
    }.otherwise {
      patternPhase := patternPhase + 1.U
    }
  }

  // These connections come last, so they have priority over the phase above
  when(io.interfaceIo.req.fire) {
    inProgress := true.B
    patternTypeReg := reqPatternType
    burstLimit := Mux(
      modeApplies,
      (reqUi - 1.U) >> serRatioLog,
      (clkRepairPatternNumCycles - 1).U
    )
    uiInLastWord := Mux(modeApplies, reqUi(serRatioLog - 1, 0), 0.U)
    itersLeft := Mux(burstSelected, reqMode.iterationCount, 1.U)
    idleCount := Mux(burstSelected, reqMode.idleCount - reqRestOfWord, 0.U)
    clockRunsOn := burstSelected &&
      reqMode.idleCount(log2Ceil(ValidFraming.GroupUI) - 1, 0) =/= 0.U
    cycleCount := 0.U
    patternPhase := 0.U
    burstShift := 0.U
    inIdleSpan := false.B
    sendingTail := false.B
  }.elsewhen(io.mbTxLaneIo.fire) {
    when(sendingTail) {
      inProgress := false.B
      sendingTail := false.B
    }.elsewhen(inIdleSpan) {
      idleWordsLeft := idleWordsLeft - 1.U
      inIdleSpan := idleWordsLeft =/= 1.U
    }.elsewhen(atBurstEnd) {
      cycleCount := 0.U
      when(lastIteration) {
        sendingTail := tailLeft
        inProgress := tailLeft
      }.otherwise {
        itersLeft := itersLeft - 1.U
        burstShift := nextBurstStart(serRatioLog - 1, 0)
        idleWordsLeft := nextIdleWords
        inIdleSpan := nextIdleWords =/= 0.U
      }
    }.otherwise {
      cycleCount := cycleCount + 1.U
    }
  }

  // Next request sets every counter again
  when(io.stop) {
    inProgress := false.B
  }

  // ===========================================================================
  // Output words
  // ===========================================================================
  val clkRepairWord = selectPatternWord(clkRepairPatternWords, patternPhase)
  val valTrainWord = selectPatternWord(valTrainPatternWords, patternPhase)
  val fwClkPWord = Mux(
    io.quarterRate,
    selectPatternWord(fwClkPQuarterWords, patternPhase),
    selectPatternWord(fwClkPHalfWords, patternPhase)
  )
  val fwClkNWord = Mux(
    io.quarterRate,
    selectPatternWord(fwClkNQuarterWords, patternPhase),
    selectPatternWord(fwClkNHalfWords, patternPhase)
  )

  // Pattern before it is shifted to its position
  val patternData =
    WireDefault(VecInit(Seq.fill(afeParams.mbLanes)(0.U(serRatio.W))))
  val patternValid = WireDefault(0.U(serRatio.W))

  io.mbTxLaneIo.bits := 0.U.asTypeOf(chiselTypeOf(io.mbTxLaneIo.bits))
  io.mbTxLaneIo.valid := inProgress
  io.patternDrivesValid := patternTypeReg =/= PatternSelect.CLKREPAIR

  io.interfaceIo.resp.complete := io.mbTxLaneIo.fire &&
    (sendingTail || inBurst && finalPatternWord && !tailLeft)

  io.txLfsrCtrl.valid := inProgress && (patternTypeReg === PatternSelect.LFSR)
  io.txLfsrCtrl.resetLfsr :=
    io.interfaceIo.req.fire && reqPatternType === PatternSelect.LFSR

  // Holds the LFSR during the idle, as the remote's reader does
  io.txLfsrCtrl.increment :=
    inProgress && patternTypeReg === PatternSelect.LFSR &&
      io.mbTxLaneIo.fire &&
      inBurst && !finalPatternWord
  io.txLfsrCtrl.groups := groupsSent

  switch(patternTypeReg) {
    is(PatternSelect.CLKREPAIR) {
      io.mbTxLaneIo.bits.clkP := clkRepairWord
      io.mbTxLaneIo.bits.clkN := clkRepairWord
      io.mbTxLaneIo.bits.trk := clkRepairWord
    }
    is(PatternSelect.VALTRAIN) {
      patternValid := valTrainWord
      io.mbTxLaneIo.bits.clkP := fwClkPWord
      io.mbTxLaneIo.bits.clkN := fwClkNWord
    }
    is(PatternSelect.PERLANEID) {
      for (lane <- 0 until afeParams.mbLanes) {
        patternData(lane) :=
          selectPatternWord(perLaneIdPatternWords(lane), patternPhase)
      }
      patternValid := valTrainWord
      io.mbTxLaneIo.bits.clkP := fwClkPWord
      io.mbTxLaneIo.bits.clkN := fwClkNWord
    }
    is(PatternSelect.LFSR) {
      for (lane <- 0 until afeParams.mbLanes) {
        patternData(lane) := io.txLfsrCtrl.pattern(lane)
      }
      patternValid := valTrainWord
      io.mbTxLaneIo.bits.clkP := fwClkPWord
      io.mbTxLaneIo.bits.clkN := fwClkNWord
    }
  }

  // Shifts a burst to its start within a word. The clock isn't shifted, and
  // MainbandClockWaveform gates it if the pause is long enough.
  val shiftedOut = ~(Fill(serRatio, 1.U(1.W)) << burstShift)(serRatio - 1, 0)
  def shifted(word: UInt, carried: UInt): UInt = {
    val turned = Mux(inBurst, (word & sent).rotateLeft(burstShift), 0.U)
    when(io.interfaceIo.req.fire) {
      carried := 0.U
    }.elsewhen(io.mbTxLaneIo.fire) {
      carried := turned & shiftedOut
    }
    (turned & ~shiftedOut) | carried
  }
  for (
    (out, (word, carried)) <-
      io.mbTxLaneIo.bits.data.zip(patternData.zip(carriedData))
  ) {
    out := shifted(word, carried)
  }
  io.mbTxLaneIo.bits.valid := shifted(patternValid, carriedValid)
}

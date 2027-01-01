package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.{AfeParams, RdiParams}
import edu.berkeley.cs.uciedigital.utils._

/** Possible sources for the Lanes, and the signals that select one. */
class MainbandTxComposeIO(afeParams: AfeParams) extends Bundle {
  val mainbandActive = Input(Bool())
  val laneReversal = Input(Bool())
  val lfsr =
    Input(Vec(afeParams.mbLanes, UInt(afeParams.mbSerializerRatio.W)))
  val patternSelected = Input(Bool())
  val patternData =
    Input(Vec(afeParams.mbLanes, UInt(afeParams.mbSerializerRatio.W)))
  val parkActive = Input(Bool())
  val parkLevel = Input(Vec(afeParams.mbLanes, Bool()))
  val txLastBit = Output(Vec(afeParams.mbLanes, Bool()))
}

/** Words of the Data Lanes while there is no transfer. */
object MainbandIdle {

  /** UI of an idle word in which a toggling Lane differs from its last bit. It
    * toggles every 2 UI, not more often than scrambled data, and returns to its
    * last bit for the final UI, 8 at most. The spec requires that the Lanes
    * settle for 1 to 8 UI before a burst, and a burst may follow any word. The
    * run before the final UI is 4 UI long, or the level would hold for 10.
    */
  def toggleMask(serRatio: Int): BigInt = {
    val settleUI = (serRatio / 4).min(8)
    val runs = (serRatio - settleUI) / 2
    (0 until runs)
      .filter(r => r % 2 == 0 || r == runs - 1)
      .map(r => BigInt(3) << (2 * r))
      .sum
  }
}

/** Mainband transmit path from RDI to the Lanes, on the transmit word clock. It
  * distributes the bytes of a transfer with scrambling, Lane reversal and the
  * current width, and selects what the Data Lanes send otherwise.
  *
  *   - In Active each transfer is sent scrambled on the Lanes in use, without a
  *     pause while the Adapter continues to offer. It is taken with its last
  *     word, so lp_data has to hold until pl_trdy, or two transfers would mix.
  *   - In training the pattern writer uses the Lanes, and Data and Valid are
  *     low without a pattern.
  *   - PHY gets a word on every edge and has to continue to take them, or not
  *     even the postamble ends.
  *
  * Controls are levels of the control clock, and one that holds for less than
  * three edges can be missed.
  */
class MainbandTxController(afeParams: AfeParams, rdiParams: RdiParams)
    extends Module {
  val io = IO(new Bundle {
    val rdi = new Bundle {
      val lpIrdy = Input(Bool())
      val lpValid = Input(Bool())
      val lpData = Input(UInt((rdiParams.nBytes * 8).W))
      val plTrdy = Output(Bool())
    }
    val lanes = Decoupled(
      new MainbandLanes(afeParams.mbLanes, afeParams.mbSerializerRatio)
    )
    val ctrl = new Bundle {
      val clear = Input(Bool())
      val localTxFunctionalLanes = Input(UInt(3.W))
      val negotiatedBy8 = Input(Bool())
      val txTrackPattern = Input(Bool())
      val txTrackLevel = Input(Bool())
      val quarterRate = Input(Bool())
      val stuckAtLaneMask = Input(UInt(afeParams.mbLanes.W))
      val remoteRxTerminated = Input(Bool())
    }
    val compose = new MainbandTxComposeIO(afeParams)
  })

  val nBytes = rdiParams.nBytes
  val nLanes = afeParams.mbLanes
  val serRatio = afeParams.mbSerializerRatio
  val bytesPerLane = serRatio / 8 // bytes per Lane and word

  require(
    nLanes == 8 || nLanes == 16,
    "only 8- and 16-lane configurations are supported"
  )
  require(serRatio % 8 == 0, "serRatio must be a multiple of 8")
  require(Seq(64, 128, 256, 512).contains(nBytes), "Not a valid RDI nBytes")

  val byteMap = new MainbandByteMap(nLanes, serRatio, nBytes)
  val widthMaps = byteMap.widths
  val beatSelW = byteMap.beatSelW

  val maxPossibleBeats = nBytes / (4 * bytesPerLane)
  val beatCtrW = log2Ceil(maxPossibleBeats + 1)

  val numTxBeats = byteMap.beatsFor(io.ctrl.localTxFunctionalLanes)

  // Not stored, as the Adapter holds lp_data until pl_trdy
  val txBeatCtr = RegInit(0.U(beatCtrW.W))
  val txLastBeat = txBeatCtr === (numTxBeats - 1.U)

  // Valid of a Decoupled source must not depend on the ready of its
  // consumer
  val txWants = !io.ctrl.clear && io.rdi.lpValid && io.rdi.lpIrdy
  val beatFire = txWants && io.lanes.ready

  // Restarts at beat 0, or the next transfer would contain parts of two Flits
  when(io.ctrl.clear || !txWants) {
    txBeatCtr := 0.U
  }.elsewhen(beatFire) {
    txBeatCtr := Mux(txLastBeat, 0.U, txBeatCtr + 1.U)
  }

  // MainbandTxDomain replaces CLKP and CLKN, so these two reach no pin
  val clkPBits = ForwardedClock.clkP(serRatio, io.ctrl.quarterRate)
  val clkNBits = ForwardedClock.clkN(serRatio, io.ctrl.quarterRate)

  val validFrame = ValidFraming.framePattern(serRatio)

  val txBundle = Wire(new MainbandLanes(nLanes, serRatio))
  txBundle.clkP := clkPBits
  txBundle.clkN := clkNBits

  // Track is sent only when the remote requests it
  txBundle.trk :=
    Mux(
      io.ctrl.txTrackPattern,
      ForwardedClock.track(serRatio, io.ctrl.quarterRate),
      ForwardedClock.parkWord(serRatio, io.ctrl.txTrackLevel)
    )
  txBundle.valid := Mux(txWants, validFrame, 0.U)

  // ===========================================================================
  // Data Lanes
  // ===========================================================================
  val lpDataBytes = VecInit(
    Seq.tabulate(nBytes)(i => io.rdi.lpData(i * 8 + 7, i * 8))
  )

  // One selection for each byte, as a chain of multiplexers would add a level
  // for each source
  val srcNone = 0
  val srcRdi = 1
  val srcPattern = 2
  val srcPark = 3

  // Park has priority, as the Lanes stay parked for the whole idle
  val txSrc = Mux(
    io.compose.parkActive,
    srcPark.U(2.W),
    Mux(
      io.compose.mainbandActive,
      srcRdi.U(2.W),
      Mux(io.compose.patternSelected, srcPattern.U(2.W), srcNone.U(2.W))
    )
  )

  // UCIe-S x8 Link reverses within 8 Lanes, but a x16 Link that was degraded
  // to x8 still across 16
  val revSpans = Seq(nLanes, 8).distinct
  val revNone = 0
  def revModeOf(n: Int): Int = revSpans.indexOf(n) + 1
  val revSelW = log2Ceil(revSpans.length + 1)

  val revMode = Mux(
    !io.compose.laneReversal,
    revNone.U(revSelW.W),
    Mux(
      io.ctrl.negotiatedBy8,
      revModeOf(8).U(revSelW.W),
      revModeOf(nLanes).U(revSelW.W)
    )
  )

  // Key comes from registers, so only `txSrc` arrives late, at the final
  // 4:1 multiplexer. `parkActive` must not be registered, or the Lanes would
  // park one word late.
  val rdiSel = Cat(
    io.ctrl.localTxFunctionalLanes,
    if (beatSelW == 0) 0.U(0.W) else txBeatCtr(beatSelW - 1, 0),
    revMode
  )

  def rdiKey(code: Int, beat: Int, mode: Int): UInt =
    ((BigInt(code) << (beatSelW + revSelW)) | (BigInt(beat) << revSelW) |
      mode).U((3 + beatSelW + revSelW).W)

  val txComposed = Wire(Vec(nLanes, UInt(serRatio.W)))
  val txLaneMap =
    PatternLaneMap.decodeLaneMap(io.ctrl.localTxFunctionalLanes, nLanes)

  // At a terminated Receiver an idle Lane may hold its level no longer than the
  // postamble. The Lanes toggle, which the spec allows, as high impedance would
  // need drivers that switch in time with the data.
  val idleToggle = MainbandIdle.toggleMask(serRatio).U(serRatio.W)

  for (lane <- 0 until nLanes) {
    // Indices are constants of the build, so none is dynamic
    def mirrorOf(n: Int): Int = if (lane < n) n - 1 - lane else lane
    def pick(v: Int => UInt): UInt =
      MuxLookup(revMode, v(lane))(
        revSpans.map(n => revModeOf(n).U(revSelW.W) -> v(mirrorOf(n)))
      )
    val maskWord = pick(i => io.compose.lfsr(i))
    val maskLaneOk = pick(i => txLaneMap(i).asUInt).asBool

    val slotBytes = Wire(Vec(bytesPerLane, UInt(8.W)))
    for (slot <- 0 until bytesPerLane) {
      val lo = slot * 8
      val rdiEntries = collection.mutable.ArrayBuffer[(UInt, UInt)]()
      for (w <- widthMaps; beat <- 0 until w.beats) {
        val modes = (revNone, Some(lane)) +:
          revSpans.map(n => (revModeOf(n), w.mirror(n)(lane)))
        for ((mode, src) <- modes) {
          src.flatMap(w.sourceByte(beat, _, slot)).foreach { idx =>
            rdiEntries += rdiKey(w.codeBits, beat, mode) -> lpDataBytes(idx)
          }
        }
      }

      // Lane outside the map has no entry, so it gets the default
      val rdiByte = MuxLookup(rdiSel, 0.U(8.W))(rdiEntries.toSeq)

      // Gating the XOR after the multiplexer would add a late input
      val rdiScrambled = rdiByte ^ Mux(maskLaneOk, maskWord(lo + 7, lo), 0.U)

      val patternByte = pick(i => io.compose.patternData(i))(lo + 7, lo)

      // By physical Lane like `txLastBit`, so each one starts from its own last
      // bit
      val parkByte = Fill(8, io.compose.parkLevel(lane)) ^
        Mux(
          io.ctrl.remoteRxTerminated && maskLaneOk,
          idleToggle(lo + 7, lo),
          0.U
        )

      slotBytes(slot) := MuxLookup(txSrc, 0.U(8.W))(
        Seq(
          srcRdi.U(2.W) -> rdiScrambled,
          srcPattern.U(2.W) -> patternByte,
          srcPark.U(2.W) -> parkByte
        )
      )
    }

    // Last, so the stuck-at fault affects every source. The spec doesn't define
    // its polarity, and this design uses 0.
    txComposed(lane) := Mux(
      io.ctrl.stuckAtLaneMask(lane),
      0.U(serRatio.W),
      slotBytes.asUInt
    )
    txBundle.data(lane) := txComposed(lane)

    // MainbandClockWaveform stores this only for a word that was sent, never
    // while parked
    io.compose.txLastBit(lane) := txComposed(lane)(serRatio - 1)
  }

  // Also high while no word is offered, as the Adapter may wait for it before
  // it offers one. A transfer of several words is still taken with its last
  // one.
  io.rdi.plTrdy := !io.ctrl.clear && (txLastBeat || !txWants) &&
    io.lanes.ready

  io.lanes.valid := txWants
  io.lanes.bits := txBundle
}

/** Controls and status of the transmit path. */
class MainbandTxDomainCtrlIO(afeParams: AfeParams) extends Bundle {
  val mainbandActive = Input(Bool())
  val isActive = Input(Bool())
  val inLinkInit = Input(Bool())
  val inPatternState = Input(Bool())
  val localTxFunctionalLanes = Input(UInt(3.W))
  val negotiatedBy8 = Input(Bool())
  val laneReversal = Input(Bool())
  val txTrackPattern = Input(Bool())
  val continuous = Input(Bool())
  val quarterRate = Input(Bool())

  // Postamble words for Active and `clockModeTraining`, 0 for the spec's length
  val postambleWords =
    Input(UInt(MainbandClockWaveform.postambleWordsWidth.W))

  // MBTRAIN.VALTRAINCENTER to LINKSPEED, where the negotiated clock mode
  // applies to the training bursts
  val clockModeTraining = Input(Bool())

  // Parks the clock low in every pause. This is a fallback that deviates from
  // the spec, which alternates.
  val parkLowOnly = Input(Bool())

  // Largest number of edges that the PHY needs to send a word that it has taken
  val wordsInPhy = Input(UInt(AfeParams.wordsInPhyWidth.W))
  val rxClkCalSendFwClkPattern = Input(Bool())
  val rxClkCalSendTrkPattern = Input(Bool())
  val stuckAtLaneMask = Input(UInt(afeParams.mbLanes.W))

  // Remote's Receiver is terminated at the current rate
  val remoteRxTerminated = Input(Bool())
  val scramblerResetLfsr = Input(Bool())
  val stallDrain = Input(Bool())
  val trdyEnable = Input(Bool())
}

/** Complete transmit path on its word clock. txDivClk doesn't stop with the
  * forwarded clock, as that parks through constant words. Only the PHY may
  * pause it, and only outside Active. All transmit signals of RDI use this
  * clock.
  */
class MainbandTxDomain(
    afeParams: AfeParams,
    rdiParams: RdiParams,
    separateDivClocks: Boolean
) extends Module {
  val io = IO(new Bundle {
    val rdi = new Bundle {
      val lpIrdy = Input(Bool())
      val lpValid = Input(Bool())
      val lpData = Input(UInt((rdiParams.nBytes * 8).W))
      val plTrdy = Output(Bool())
    }
    val analogTx = Decoupled(
      new MainbandLanes(afeParams.mbLanes, afeParams.mbSerializerRatio)
    )
    val ctrl = new MainbandTxDomainCtrlIO(afeParams)

    // `trdyEnable` as this domain sees it. The RDI controller waits for it.
    val trdyOpen = Output(Bool())
    val patternCross = Flipped(new PatternWriterCrossIO)
  })

  val bypass = !separateDivClocks

  // Sync3 needs slow levels, so a value that counts must not be added here
  val mainbandActive = Sync3(io.ctrl.mainbandActive, false.B, bypass)
  val stallDrain = Sync3(io.ctrl.stallDrain, false.B, bypass)
  val trdyEnable = Sync3(io.ctrl.trdyEnable, false.B, bypass)
  io.trdyOpen := trdyEnable
  val isActive = Sync3(io.ctrl.isActive, false.B, bypass)
  val inLinkInit = Sync3(io.ctrl.inLinkInit, false.B, bypass)
  val inPatternState = Sync3(io.ctrl.inPatternState, false.B, bypass)
  val localTxFunctionalLanes =
    Sync3.word(io.ctrl.localTxFunctionalLanes, bypass)
  val negotiatedBy8 = Sync3(io.ctrl.negotiatedBy8, false.B, bypass)
  val laneReversal = Sync3(io.ctrl.laneReversal, false.B, bypass)
  val txTrackPattern = Sync3(io.ctrl.txTrackPattern, false.B, bypass)

  // LTSM changes the stuck-at mask only in a Retrain, so it is constant
  // here
  val stuckAtLaneMask = Sync3.word(io.ctrl.stuckAtLaneMask, bypass)
  val remoteRxTerminated =
    Sync3(io.ctrl.remoteRxTerminated, false.B, bypass)
  val continuous = Sync3(io.ctrl.continuous, false.B, bypass)
  val quarterRate = Sync3(io.ctrl.quarterRate, false.B, bypass)

  // Software changes these before training or while the Link is idle, so they
  // can cross as words
  val postambleWords = Sync3.word(io.ctrl.postambleWords, bypass)
  val wordsInPhy = Sync3.word(io.ctrl.wordsInPhy, bypass)
  val clockModeTraining = Sync3(io.ctrl.clockModeTraining, false.B, bypass)
  val parkLowOnly = Sync3(io.ctrl.parkLowOnly, false.B, bypass)
  val rxClkCalSendFwClkPattern =
    Sync3(io.ctrl.rxClkCalSendFwClkPattern, false.B, bypass)
  val rxClkCalSendTrkPattern =
    Sync3(io.ctrl.rxClkCalSendTrkPattern, false.B, bypass)

  val txController = Module(new MainbandTxController(afeParams, rdiParams))
  val patternWriter = Module(new PatternWriter(afeParams))
  val scrambler = Module(new UcieLFSR(afeParams))
  val clockWaveform = Module(
    new MainbandClockWaveform(afeParams.mbLanes, afeParams.mbSerializerRatio)
  )

  val patternCross = Module(
    new PatternWriterCrossDevice(bypass)
  )
  patternCross.io.cross <> io.patternCross
  patternCross.io.engine <> patternWriter.io.interfaceIo
  patternCross.io.wordsInPhy := wordsInPhy
  patternWriter.io.stop := patternCross.io.stop

  val fwClkPBits =
    ForwardedClock.clkP(afeParams.mbSerializerRatio, quarterRate)
  val fwClkNBits =
    ForwardedClock.clkN(afeParams.mbSerializerRatio, quarterRate)
  val fwTrkBits =
    ForwardedClock.track(afeParams.mbSerializerRatio, quarterRate)

  val rxClkCalOverride =
    rxClkCalSendFwClkPattern && rxClkCalSendTrkPattern
  val patternWriterSelectedForTx =
    inPatternState && !rxClkCalOverride && !isActive

  // Between bursts the engine holds old words, so it is selected only while its
  // valid is high
  val patternPresenting =
    patternWriterSelectedForTx && patternWriter.io.mbTxLaneIo.valid

  // RXCLKCAL needs a free running clock with Data and Valid low
  val rxClkCalTxBits = Wire(
    new MainbandLanes(afeParams.mbLanes, afeParams.mbSerializerRatio)
  )
  rxClkCalTxBits.data.foreach(_ := 0.U)
  rxClkCalTxBits.valid := 0.U
  rxClkCalTxBits.clkP := Mux(rxClkCalSendFwClkPattern, fwClkPBits, 0.U)
  rxClkCalTxBits.clkN := Mux(rxClkCalSendFwClkPattern, fwClkNBits, 0.U)
  rxClkCalTxBits.trk := Mux(rxClkCalSendTrkPattern, fwTrkBits, 0.U)

  val selectedTxBits = Wire(
    new MainbandLanes(afeParams.mbLanes, afeParams.mbSerializerRatio)
  )
  selectedTxBits := 0.U.asTypeOf(chiselTypeOf(selectedTxBits))
  val selectedTxValid = WireDefault(false.B)
  clockWaveform.io.burstGroups :=
    Fill(clockWaveform.io.burstGroups.getWidth, 1.U(1.W))

  when(mainbandActive) {
    selectedTxBits := txController.io.lanes.bits
    selectedTxValid := txController.io.lanes.valid
  }.elsewhen(rxClkCalOverride) {
    selectedTxBits := rxClkCalTxBits
    selectedTxValid := true.B
  }.elsewhen(patternPresenting) {
    selectedTxBits := patternWriter.io.mbTxLaneIo.bits
    selectedTxValid := patternWriter.io.mbTxLaneIo.valid
    clockWaveform.io.burstGroups := patternWriter.io.burstGroups
  }

  // MainbandTxController has already selected the Data Lanes, so this has
  // priority
  selectedTxBits.data := txController.io.lanes.bits.data

  // ===========================================================================
  // Clock waveform
  // ===========================================================================
  // A burst of Valid needs a postamble, and REPAIRCLK has none
  val patternOwesPostamble =
    patternWriterSelectedForTx && patternWriter.io.patternDrivesValid

  // Postamble is always sent completely, even if Active ends before a long
  // one is over
  val composerOwnsClock = mainbandActive || inLinkInit || continuous ||
    clockWaveform.io.owesPostamble ||
    (patternOwesPostamble && selectedTxValid)

  // Parked clock starts with a low word, which would stop the running clock
  // of RXCLKCAL, so these words are used only after the done req
  val rxClkCalOwnsClock = rxClkCalOverride && !mainbandActive

  // Spec holds the clock pair low while it isn't running. The PHY takes a
  // word on every edge, so there is always one with these levels.
  val clkHeldLow = !composerOwnsClock && !selectedTxValid

  // Driver that turned off while these words are still in the PHY would cut
  // them off
  patternCross.io.wordOut := clockWaveform.io.owesPostamble ||
    (patternOwesPostamble && selectedTxValid)

  // Zeros on both would be 0 V at a differential receiver, so the park levels
  // are used
  val (heldP, heldN) = ForwardedClock.parkPair(false.B, quarterRate)

  // `txDemand` must not depend on a ready that `predriveWord` lowers, or this
  // would be a loop
  clockWaveform.io.txDemand :=
    (mainbandActive || inLinkInit || patternOwesPostamble) && selectedTxValid
  clockWaveform.io.analogReady := io.analogTx.ready
  clockWaveform.io.txLastBit := txController.io.compose.txLastBit
  clockWaveform.io.dropBurst := patternCross.io.stop
  clockWaveform.io.continuous := continuous
  clockWaveform.io.quarterRate := quarterRate

  // Park level alternates only in ACTIVE, as the training states define it,
  // and not with `parkLowOnly`
  clockWaveform.io.inActive := mainbandActive
  clockWaveform.io.parkLowOnly := parkLowOnly

  // Also for training bursts in the negotiated clock mode, or in strobe mode
  // the last words of a burst wait in the remote's Receiver. The earlier states
  // use the spec's length.
  clockWaveform.io.postambleWords :=
    Mux(mainbandActive || clockModeTraining, postambleWords, 0.U)

  // Gates both sides of the handshake, so the controller takes a beat only when
  // the Adapter sees pl_trdy
  txController.io.rdi.lpIrdy := io.rdi.lpIrdy && mainbandActive && trdyEnable
  txController.io.rdi.lpValid :=
    io.rdi.lpValid && mainbandActive && trdyEnable
  txController.io.rdi.lpData := io.rdi.lpData

  // In LinkError the drained beats are dropped. The gate also covers these, so
  // pl_trdy falls before RDI leaves the state in which it is allowed.
  io.rdi.plTrdy := (txController.io.rdi.plTrdy || stallDrain) && trdyEnable
  txController.io.ctrl.clear := !mainbandActive
  txController.io.ctrl.localTxFunctionalLanes := localTxFunctionalLanes
  txController.io.ctrl.negotiatedBy8 := negotiatedBy8

  // Sent together with the clock, which may be parked when a recalibration
  // starts
  val trackRuns = txTrackPattern && clockWaveform.io.keepsRunning

  // Against aging, the level between two patterns alternates, also through a
  // Retrain. It changes during the pattern, so Track has no additional edge. A
  // terminated remote sees high impedance there, and then a low level.
  val trackSent = trackRuns && mainbandActive
  val trackWasSent = RegEnable(trackSent, false.B, io.analogTx.ready)
  val trackLevel = RegInit(false.B)
  when(io.analogTx.ready && trackSent && !trackWasSent) {
    trackLevel := !trackLevel
  }
  txController.io.ctrl.txTrackPattern := trackRuns
  txController.io.ctrl.txTrackLevel := trackLevel && !remoteRxTerminated
  txController.io.ctrl.quarterRate := quarterRate
  txController.io.ctrl.stuckAtLaneMask := stuckAtLaneMask
  txController.io.ctrl.remoteRxTerminated := remoteRxTerminated
  txController.io.compose.mainbandActive := mainbandActive
  txController.io.compose.laneReversal := laneReversal
  txController.io.compose.lfsr := scrambler.io.lfsrOutput
  txController.io.compose.patternSelected := patternPresenting
  txController.io.compose.patternData := patternWriter.io.mbTxLaneIo.bits.data

  // Only in ACTIVE, as LINKINIT holds the Lanes low
  txController.io.compose.parkActive :=
    mainbandActive && clockWaveform.io.inIdle
  txController.io.compose.parkLevel := clockWaveform.io.parkLevel

  // ===========================================================================
  // Lane output
  // ===========================================================================
  val composedTxBits = Wire(chiselTypeOf(selectedTxBits))
  composedTxBits := selectedTxBits
  when(composerOwnsClock && !rxClkCalOwnsClock) {
    composedTxBits.clkP := clockWaveform.io.clkP
    composedTxBits.clkN := clockWaveform.io.clkN
    when(clockWaveform.io.inIdle) {
      composedTxBits.valid := 0.U

      // Training holds Data low outside a pattern, and the word of the
      // pre-drive would otherwise show the writer's first word. Track keeps its
      // word, as it doesn't depend on data.
      when(!mainbandActive) {
        composedTxBits.data.foreach(_ := 0.U)
      }
    }
  }.elsewhen(clkHeldLow) {
    composedTxBits.clkP :=
      ForwardedClock.parkWord(afeParams.mbSerializerRatio, heldP)
    composedTxBits.clkN :=
      ForwardedClock.parkWord(afeParams.mbSerializerRatio, heldN)

    // All Lanes are zero, or old words of the engine would put a pattern on
    // Track
    composedTxBits.data.foreach(_ := 0.U)
    composedTxBits.valid := 0.U
    composedTxBits.trk := 0.U
  }

  // Remote ignores a word with Valid low
  io.analogTx.valid := true.B
  io.analogTx.bits := composedTxBits

  // Pre-drive takes one word, so the source waits for that cycle
  txController.io.lanes.ready :=
    io.analogTx.ready && mainbandActive &&
      !clockWaveform.io.predriveWord
  patternWriter.io.mbTxLaneIo.ready :=
    patternWriterSelectedForTx && io.analogTx.ready &&
      !clockWaveform.io.predriveWord

  patternWriter.io.quarterRate := quarterRate
  patternWriter.io.txLfsrCtrl.pattern := scrambler.io.lfsrOutput
  val txTrainingLfsrActive = patternWriter.io.txLfsrCtrl.valid

  // Scrambler doesn't advance for an idle word
  val txRuntimeIncrement =
    mainbandActive && !clockWaveform.io.inIdle
  val scramblerIncrement = Mux(
    txTrainingLfsrActive,
    patternWriter.io.txLfsrCtrl.increment,
    txRuntimeIncrement
  )

  // Only a training burst can end within a word
  scrambler.io.groups := Mux(
    txTrainingLfsrActive,
    patternWriter.io.txLfsrCtrl.groups,
    scrambler.groupsPerWord.U
  )

  // ScramblerResetCrossing already transfers the reset in LINKINIT to this
  // domain
  val scramblerReset =
    io.ctrl.scramblerResetLfsr || patternWriter.io.txLfsrCtrl.resetLfsr
  scrambler.io.increment := VecInit(
    Seq.fill(afeParams.mbLanes)(scramblerIncrement)
  )
  scrambler.io.resetLfsr := VecInit(Seq.fill(afeParams.mbLanes)(scramblerReset))
}

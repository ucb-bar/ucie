package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.{AfeParams, RdiParams}
import edu.berkeley.cs.uciedigital.utils._

/** Mainband receive path from the Lanes to RDI, on the receive word clock. It
  * assembles the groups of a transfer and checks the framing of Valid.
  *
  *   - Transfer reaches RDI in the cycle in which its last UI arrives, wherever
  *     its groups of 8 UI are in the words. There is no back pressure.
  *   - Damaged Valid frame causes pl_error with its word, and pl_valid stays
  *     low from there until LINKINIT.
  *   - Outside Active nothing reaches RDI, and the training patterns go to the
  *     pattern reader.
  *
  * Clock may stop after any burst. So the PHY has to deliver each word with an
  * edge of its own, or the end of a burst waits for the next one.
  */
class MainbandRxController(
    afeParams: AfeParams,
    rdiParams: RdiParams,
    asyncHistoryClear: Boolean = false
) extends Module {
  val io = IO(new Bundle {
    val rdi = new Bundle {
      val plValid = Output(Bool())
      val plData = Output(UInt((rdiParams.nBytes * 8).W))
    }
    val lanes = Flipped(
      Decoupled(
        new MainbandLanes(afeParams.mbLanes, afeParams.mbSerializerRatio)
      )
    )
    val ctrl = new Bundle {
      val clear = Input(Bool())
      val clearFramingHistory = Input(Bool())
      val localRxFunctionalLanes = Input(UInt(3.W))
      val validFramingError = Output(Bool())
      val framingErrorEvent = Output(Bool())
    }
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
  val groupsPerWord = bytesPerLane

  // At most one transfer ends in each word, so one pl_valid is enough
  require(nBytes / nLanes >= groupsPerWord, "a transfer must fill a word")

  val code = io.ctrl.localRxFunctionalLanes
  val maxGroups = widthMaps.map(w => nBytes / w.active).max
  val idxW = log2Ceil(maxGroups + groupsPerWord)
  val numRxGroups = MuxLookup(code, (nBytes / nLanes).U(idxW.W))(
    widthMaps.map(w => w.codeBits.U(3.W) -> (nBytes / w.active).U(idxW.W))
  )

  // Transfer may start or end at any group of 8 UI. So the bytes are placed
  // by data group and not by word, and idle groups don't count.
  val rxGroupCtr = RegInit(0.U(idxW.W))
  val rxDataAccum = Reg(Vec(nBytes, UInt(8.W)))

  val rxWordBad = ValidFraming.isBad(io.lanes.bits.valid, serRatio)
  val rxWordHasData = ValidFraming.hasData(io.lanes.bits.valid, serRatio)
  val rxAccepting =
    !io.ctrl.clear && io.lanes.valid && io.lanes.ready && rxWordHasData

  val rxBundle = io.lanes.bits
  val slotData = VecInit(
    ValidFraming
      .groups(rxBundle.valid, serRatio)
      .map(_ === ValidFraming.DataGroup.U(ValidFraming.GroupUI.W))
  )

  // Position of each group within the transfer, continuing into the next one
  val slotIdx =
    Seq.tabulate(groupsPerWord)(g => rxGroupCtr + PopCount(slotData.take(g)))
  val rxComplete = (0 until groupsPerWord)
    .map(g => slotData(g) && slotIdx(g) === numRxGroups - 1.U)
    .reduce(_ || _)
  val rxGroupNext = rxGroupCtr + PopCount(slotData)

  when(io.ctrl.clear) {
    rxGroupCtr := 0.U
    rxDataAccum.foreach(_ := 0.U)
  }.elsewhen(rxAccepting) {
    rxGroupCtr := Mux(
      rxGroupNext >= numRxGroups,
      rxGroupNext - numRxGroups,
      rxGroupNext
    )
  }

  // Byte i is in group i / active, on active Lane i % active. A group after the
  // end of this transfer goes to the same byte of the next one.
  val currentRxData = Wire(Vec(nBytes, UInt(8.W)))
  for (i <- 0 until nBytes) {
    val srcs = for (w <- widthMaps; g <- 0 until groupsPerWord) yield {
      val grp = i / w.active
      val byte = rxBundle.data(w.firstLane + i % w.active)(g * 8 + 7, g * 8)
      val inWidth = code === w.codeBits.U(3.W) && slotData(g)
      val here = inWidth && slotIdx(g) === grp.U
      val next = inWidth && slotIdx(g) === (grp + nBytes / w.active).U
      (here, here || next, byte)
    }
    currentRxData(i) := PriorityMux(
      srcs.map(_._1) :+ true.B,
      srcs.map(_._3) :+ rxDataAccum(i)
    )
    when(rxAccepting && srcs.map(_._2).reduce(_ || _)) {
      rxDataAccum(i) := PriorityMux(srcs.map(_._2), srcs.map(_._3))
    }
  }

  // Receive data path has no back pressure
  io.lanes.ready := true.B

  // PHY may suppress pl_valid for a damaged word
  io.rdi.plValid := rxAccepting && rxComplete && !rxWordBad
  io.rdi.plData := currentRxData.asUInt

  val currentFramingError = io.lanes.valid && rxWordBad

  // Only the reset in LINKINIT clears this, so it stays set through the Retrain
  // that it causes
  val stickyError =
    if (asyncHistoryClear) {
      // No flit arrives in LINKINIT, so the asynchronous release is safe
      val sticky = withReset(
        (reset.asBool || io.ctrl.clearFramingHistory).asAsyncReset
      )(RegInit(false.B))
      when(currentFramingError) {
        sticky := true.B
      }
      sticky
    } else {
      val sticky = RegInit(false.B)

      // Set has priority, as a damaged word while the Link returns is a new
      // error
      when(currentFramingError) {
        sticky := true.B
      }.elsewhen(io.ctrl.clearFramingHistory) {
        sticky := false.B
      }
      sticky
    }

  // Sync3 needs a source without glitches, so with separate clocks only the
  // flop crosses
  io.ctrl.validFramingError :=
    (if (asyncHistoryClear) stickyError else currentFramingError || stickyError)

  // Not stored, as the error event is the rising edge
  io.ctrl.framingErrorEvent := currentFramingError
}

/** Controls and status of the receive path. */
class MainbandRxDomainCtrlIO(numMbLanes: Int) extends Bundle {
  // From MainbandRxGate, which reads the echo
  val mainbandActive = Input(Bool())
  val activeParked = Input(Bool())
  val activeEcho = Output(Bool())
  val localRxFunctionalLanes = Input(UInt(3.W))
  val laneMaskRx = Input(UInt(numMbLanes.W))
  val linkInitReset = Input(Bool())
  val validFramingError = Output(Bool())
}

/** Complete receive path on its word clock. rxDivClk can stop, so signals that
  * leave this domain are levels. All receive signals of RDI are created here,
  * so pl_error arrives with its data.
  */
class MainbandRxDomain(
    afeParams: AfeParams,
    rdiParams: RdiParams,
    separateDivClocks: Boolean
) extends Module {
  val io = IO(new Bundle {
    val rdi = new Bundle {
      val plValid = Output(Bool())
      val plData = Output(UInt((rdiParams.nBytes * 8).W))
      val plError = Output(Bool())
    }
    val analogRx = Flipped(
      Decoupled(
        new MainbandLanes(afeParams.mbLanes, afeParams.mbSerializerRatio)
      )
    )
    val ctrl = new MainbandRxDomainCtrlIO(afeParams.mbLanes)
    val patternCross = Flipped(new PatternReaderCrossIO(afeParams.mbLanes))
  })

  val bypass = !separateDivClocks

  val gate = MainbandRxGate.device(
    io.ctrl.mainbandActive,
    io.ctrl.activeParked,
    bypass
  )
  val mainbandActive = gate.open
  io.ctrl.activeEcho := gate.echo
  val localRxFunctionalLanes =
    Sync3.word(io.ctrl.localRxFunctionalLanes, bypass)

  // Changes only while the Link is down, so it can cross as a word
  val laneMaskRx = Sync3.word(io.ctrl.laneMaskRx, bypass)

  val rxController = Module(
    new MainbandRxController(afeParams, rdiParams, asyncHistoryClear = !bypass)
  )

  val patternReader =
    Module(new PatternReader(afeParams, restartOnRequest = true))

  // Held at the seed during LINKINIT, so the first edge uses the seed
  val descrambler =
    if (bypass) Module(new MainbandRxDescrambler(afeParams))
    else {
      val hold = reset.asBool || io.ctrl.linkInitReset
      withReset(hold.asAsyncReset)(Module(new MainbandRxDescrambler(afeParams)))
    }

  val patternCross = Module(
    new PatternReaderCrossDevice(afeParams.mbLanes, bypass)
  )
  patternCross.io.cross <> io.patternCross
  patternCross.io.engine <> patternReader.io.interfaceIo

  // No test runs in Active, and a start there would reset the descrambler
  // during data. A request that wasn't served in training can still arrive
  // here.
  patternReader.io.interfaceIo.req.valid :=
    patternCross.io.engine.req.valid && !mainbandActive

  val aligner = Module(new MainbandRxAligner(afeParams))
  aligner.io.in := io.analogRx.bits
  aligner.io.inValid := io.analogRx.valid
  aligner.io.active := mainbandActive
  val rxLaneBits = aligner.io.out

  patternReader.io.laneMaskRx := laneMaskRx
  patternReader.io.wordsInPhy := patternCross.io.wordsInPhy
  patternReader.io.mbRxLaneIo := Mux(
    io.analogRx.valid,
    rxLaneBits,
    0.U.asTypeOf(chiselTypeOf(rxLaneBits))
  )
  patternReader.io.mbRxValid := io.analogRx.valid
  patternReader.io.mbRxRawValid := io.analogRx.bits.valid
  patternReader.io.mbRxWordStart := aligner.io.wordStart
  patternReader.io.mbRxStartCrowded := aligner.io.startCrowded
  patternReader.io.mbRxWordMoved := aligner.io.wordMoved
  aligner.io.test := patternReader.io.testGrid

  // Parked clock can deliver an old word, so nothing counts before a burst
  // starts
  val heldWord =
    if (bypass) false.B
    else {
      val awaitBurst = RegInit(true.B)
      when(!mainbandActive) {
        awaitBurst := true.B
      }.elsewhen(aligner.io.burstStart) {
        awaitBurst := false.B
      }
      awaitBurst && !aligner.io.burstStart
    }

  // Idle groups don't advance it, as the aligned Valid Lane shows
  descrambler.io.in := rxLaneBits
  descrambler.io.advance :=
    io.analogRx.valid && io.analogRx.ready && mainbandActive && !heldWord
  descrambler.io.advanceWord :=
    !mainbandActive && patternReader.io.rxLfsrCtrl.increment
  descrambler.io.wordGroups := patternReader.io.rxLfsrCtrl.groups
  patternReader.io.rxLfsrCtrl.pattern := descrambler.io.lfsrOutput

  // With separate clocks the reset in LINKINIT is the asynchronous hold above
  val readerReset = patternReader.io.rxLfsrCtrl.resetLfsr
  val descramblerReset =
    if (bypass) io.ctrl.linkInitReset || readerReset else readerReset
  descrambler.io.resetLfsr := descramblerReset

  // Without a Lane mask, as the bytes are taken only from Lanes in use
  val descrambledRxBits = descrambler.io.out

  rxController.io.lanes.valid :=
    io.analogRx.valid && mainbandActive && !heldWord
  rxController.io.lanes.bits := descrambledRxBits
  rxController.io.ctrl.clear := !mainbandActive

  rxController.io.ctrl.clearFramingHistory := io.ctrl.linkInitReset
  rxController.io.ctrl.localRxFunctionalLanes := localRxFunctionalLanes
  io.analogRx.ready := Mux(
    mainbandActive,
    rxController.io.lanes.ready,
    true.B
  )
  io.ctrl.validFramingError := rxController.io.ctrl.validFramingError

  val plErrorPulse =
    mainbandActive && rxController.io.ctrl.framingErrorEvent
  val suppressPlValidAfterError =
    if (bypass) {
      val suppress = RegInit(false.B)
      when(plErrorPulse) {
        suppress := true.B
      }.elsewhen(io.ctrl.linkInitReset) {
        suppress := false.B
      }
      suppress
    } else {
      val suppress = withReset(
        (reset.asBool || io.ctrl.linkInitReset).asAsyncReset
      )(RegInit(false.B))
      when(plErrorPulse) {
        suppress := true.B
      }
      suppress
    }

  io.rdi.plError := plErrorPulse

  io.rdi.plValid := Mux(
    mainbandActive && !suppressPlValidAfterError,
    rxController.io.rdi.plValid,
    false.B
  )
  io.rdi.plData := Mux(
    mainbandActive,
    rxController.io.rdi.plData,
    0.U
  )
}

/*
  The mainband receive path from the Lanes to RDI
 */

package edu.berkeley.cs.uciedigital.logphy

import edu.berkeley.cs.uciedigital.rdi._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.utils._
import chisel3._
import chisel3.util._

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
  val bytesPerLane = serRatio / 8 // bytes per Lane per word

  require(
    nLanes == 8 || nLanes == 16,
    "only 8- and 16-lane configurations are supported"
  )
  require(serRatio % 8 == 0, "serRatio must be a multiple of 8")
  require(Seq(64, 128, 256, 512).contains(nBytes), "Not a valid RDI nBytes")

  val byteMap = new MainbandByteMap(nLanes, serRatio, nBytes)
  val widthMaps = byteMap.widths
  val groupsPerWord = bytesPerLane
  // So at most one transfer ends in a word, and pl_valid has one to report
  require(nBytes / nLanes >= groupsPerWord, "a transfer must fill a word")

  val code = io.ctrl.localRxFunctionalLanes
  val maxGroups = widthMaps.map(w => nBytes / w.active).max
  val idxW = log2Ceil(maxGroups + groupsPerWord)
  val numRxGroups = MuxLookup(code, (nBytes / nLanes).U(idxW.W))(
    widthMaps.map(w => w.codeBits.U(3.W) -> (nBytes / w.active).U(idxW.W))
  )

  // ===========================================================================
  // Group gather
  // ===========================================================================
  // A transfer may start or end on any 8-UI group, so bytes are
  // placed by data group, not by word
  val rxGroupCtr = RegInit(0.U(idxW.W))
  val rxDataAccum = Reg(Vec(nBytes, UInt(8.W)))

  // An idle group must not advance the group counter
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
  // Where each group falls in the transfer, counting on into the next one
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

  // Byte i rides group i / active on the (i % active)th active Lane. A group
  // past the end of this transfer goes to the same byte of the next one.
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

  // The receive data path allows no back pressure
  io.lanes.ready := true.B

  // The PHY may squash pl_valid for a corrupt word
  io.rdi.plValid := rxAccepting && rxComplete && !rxWordBad
  io.rdi.plData := currentRxData.asUInt

  // ===========================================================================
  // Framing errors
  // ===========================================================================
  val currentFramingError = io.lanes.valid && rxWordBad

  // Only the LINKINIT reset clears it, so it lasts through its own retrain
  val stickyError =
    if (asyncHistoryClear) {
      // No flit arrives in LINKINIT, so the async release is safe
      val sticky = withReset(
        (reset.asBool || io.ctrl.clearFramingHistory).asAsyncReset
      )(RegInit(false.B))
      when(currentFramingError) {
        sticky := true.B
      }
      sticky
    } else {
      val sticky = RegInit(false.B)

      // Set wins, because a corrupt word as the Link returns is a new error
      when(currentFramingError) {
        sticky := true.B
      }.elsewhen(io.ctrl.clearFramingHistory) {
        sticky := false.B
      }
      sticky
    }

  // Sync3 needs a clean source, so the divided build crosses only the flop
  io.ctrl.validFramingError :=
    (if (asyncHistoryClear) stickyError else currentFramingError || stickyError)

  // The error event is a rising edge, so this is the unlatched error
  io.ctrl.framingErrorEvent := currentFramingError
}

class MainbandRxDomainCtrlIO(numMbLanes: Int) extends Bundle {
  val mainbandActive = Input(Bool())
  val localRxFunctionalLanes = Input(UInt(3.W))
  val laneMaskRx = Input(UInt(numMbLanes.W))
  val linkInitReset = Input(Bool())
  val validFramingError = Output(Bool())
}

// rxDivClk can stop, so signals leaving this domain are levels.
// All RDI receive signals are here, so pl_error arrives with its data.
class MainbandRxDomain(
    afeParams: AfeParams,
    rdiParams: RdiParams,
    separateDivClocks: Boolean = false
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

  // Opens with no rxDivClk edge, because the clock can be parked.
  // While parked it closes with no edge too, since the words that restart
  // the clock are a retrain's patterns.
  val mainbandActive =
    if (bypass) io.ctrl.mainbandActive
    else
      Mux(
        io.patternCross.rxParked,
        io.ctrl.mainbandActive,
        Sync3.setAsync(io.ctrl.mainbandActive)
      )
  val localRxFunctionalLanes =
    Sync3.word(io.ctrl.localRxFunctionalLanes, bypass)

  // Written while the Link is down, so a word crossing is safe
  val laneMaskRx = Sync3.word(io.ctrl.laneMaskRx, bypass)

  // ===========================================================================
  // Modules
  // ===========================================================================
  val rxController = Module(
    new MainbandRxController(afeParams, rdiParams, asyncHistoryClear = !bypass)
  )

  val patternReader =
    Module(new PatternReader(afeParams, restartOnRequest = true))

  // Held at the seed through LINKINIT, so the first edge sees the seed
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

  val aligner = Module(new MainbandRxAligner(afeParams))
  aligner.io.in := io.analogRx.bits
  aligner.io.inValid := io.analogRx.valid
  aligner.io.active := mainbandActive
  val rxLaneBits = aligner.io.out

  // ===========================================================================
  // Receive path
  // ===========================================================================
  patternReader.io.laneMaskRx := laneMaskRx
  patternReader.io.mbRxLaneIo := Mux(
    io.analogRx.valid,
    rxLaneBits,
    0.U.asTypeOf(chiselTypeOf(rxLaneBits))
  )
  patternReader.io.mbRxValid := io.analogRx.valid

  // Wait for a burst start, because a parked clock can deliver a stale word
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

  // Idle groups don't step it, judged on the aligned Valid Lane
  descrambler.io.in := rxLaneBits
  descrambler.io.advance :=
    io.analogRx.valid && io.analogRx.ready && mainbandActive && !heldWord
  descrambler.io.advanceWord :=
    !mainbandActive && patternReader.io.rxLfsrCtrl.increment
  patternReader.io.rxLfsrCtrl.pattern := descrambler.io.lfsrOutput

  // The divided build applies the LINKINIT reset as the async hold above
  val readerReset = patternReader.io.rxLfsrCtrl.resetLfsr
  val descramblerReset =
    if (bypass) io.ctrl.linkInitReset || readerReset else readerReset
  descrambler.io.resetLfsr := descramblerReset

  // No Lane mask, because the byte gather reads only functional Lanes
  val descrambledRxBits = descrambler.io.out

  rxController.io.lanes.valid :=
    io.analogRx.valid && mainbandActive && !heldWord
  rxController.io.lanes.bits := descrambledRxBits
  rxController.io.ctrl.clear := !mainbandActive

  // LINKINIT clears the framing history and the pl_valid squash
  rxController.io.ctrl.clearFramingHistory := io.ctrl.linkInitReset
  rxController.io.ctrl.localRxFunctionalLanes := localRxFunctionalLanes
  io.analogRx.ready := Mux(
    mainbandActive,
    rxController.io.lanes.ready,
    true.B
  )
  io.ctrl.validFramingError := rxController.io.ctrl.validFramingError

  // One pl_error pulse for each corrupt word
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

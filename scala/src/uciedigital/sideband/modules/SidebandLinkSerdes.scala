package edu.berkeley.cs.uciedigital.sideband

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common.PhyTimers
import edu.berkeley.cs.uciedigital.logphy.PatternDefs
import edu.berkeley.cs.uciedigital.utils.Sync3
import freechips.rocketchip.util.{AsyncQueue, AsyncQueueParams}

/** Sends a packet over the sideband link in words of 64 UI, each followed by 32
  * UI without a clock. It takes the next packet once the last bit has left.
  */
class SidebandLinkSerializer(val sbLinkW: Int, val msgW: Int) extends Module {
  val io = IO(new Bundle {
    val ctrl = new Bundle {
      val txMode = Input(SBRxTxMode())

      // Falls once the last bit has left, before the pause
      val sending = Output(Bool())
    }
    val in = Flipped(Decoupled(UInt(msgW.W)))

    val out = new SidebandTxPins(sbLinkW)
  })

  object SerializerState extends ChiselEnum {
    val sIdle, sBitsSend, sBitsWait = Value
  }

  require(sbLinkW == 1, "Sideband link width must be 1 per spec")

  val currentState = RegInit(SerializerState.sIdle)

  // Length of a word and the shortest pause behind it, in UI
  val numBitsToSend = 64
  val numBitsToWait = 32

  val packet = RegInit(0.U(msgW.W))
  val pktOpcode = RegInit(0.U(5.W))
  val pktMode = RegInit(SBRxTxMode.PACKET)
  val outClkEn = Wire(Bool())
  val outBitsCntEn = Wire(Bool())
  val waitBitsCntEn = Wire(Bool())

  val beatCount = RegInit(0.U(4.W))
  val numBeats = Wire(UInt(4.W))
  val doneSending = Wire(Bool())
  val newPacketValid = Wire(Bool())

  doneSending := beatCount === numBeats
  io.ctrl.sending := (currentState =/= SerializerState.sIdle) && !doneSending
  newPacketValid := io.in.valid && (currentState =/= SerializerState.sIdle)

  val (outBitsCount, outBitsDone) = Counter(outBitsCntEn, numBitsToSend)

  val (waitBitsCount, waitBitsDone) = Counter(waitBitsCntEn, numBitsToWait)

  val isWoData =
    SBMsgOpcode.OpsWithoutData.map(_.asUInt === pktOpcode).reduce(_ || _)
  val inputIsWoData =
    SBMsgOpcode.OpsWithoutData.map(_.asUInt === io.in.bits(4, 0)).reduce(_ || _)
  val acceptRaw = io.in.fire && io.ctrl.txMode === SBRxTxMode.RAW
  val acceptPacketNoData =
    io.in.fire && io.ctrl.txMode === SBRxTxMode.PACKET && inputIsWoData
  val acceptPacketWithData =
    io.in.fire && io.ctrl.txMode === SBRxTxMode.PACKET && !inputIsWoData

  when(isWoData || (pktMode === SBRxTxMode.RAW)) {
    numBeats := 1.U
  }.otherwise {
    numBeats := 2.U
  }

  // d0 and d1 carry the same bit for the whole cycle. The forwarded clock is
  // high in the first half of an enabled cycle and low in the second.
  val dataBit = Mux(outClkEn, packet(sbLinkW - 1, 0), 0.U)

  io.out.clk := clock
  io.out.d0 := dataBit
  io.out.d1 := dataBit
  io.out.fwClockD0 := outClkEn
  io.out.fwClockD1 := false.B

  io.in.ready := false.B
  outClkEn := false.B
  outBitsCntEn := false.B
  waitBitsCntEn := false.B

  switch(currentState) {
    is(SerializerState.sIdle) {
      io.in.ready := true.B
      outClkEn := false.B
      outBitsCntEn := false.B
      when(io.in.valid) {
        beatCount := 0.U
        packet := io.in.bits
        pktOpcode := io.in.bits(4, 0)
        pktMode := io.ctrl.txMode
      }
    }
    is(SerializerState.sBitsSend) {
      io.in.ready := false.B
      outClkEn := true.B
      outBitsCntEn := true.B
      waitBitsCntEn := false.B
      packet := packet >> sbLinkW.U

      when(outBitsDone) {
        beatCount := beatCount + 1.U
      }
    }
    is(SerializerState.sBitsWait) {
      io.in.ready := false.B
      outClkEn := false.B
      outBitsCntEn := false.B
      waitBitsCntEn := true.B

      // Saves a cycle between packets
      when(doneSending && newPacketValid) {
        beatCount := 0.U
        io.in.ready := true.B
        packet := io.in.bits
        pktOpcode := io.in.bits(4, 0)
        pktMode := io.ctrl.txMode
      }
    }
  }

  switch(currentState) {
    is(SerializerState.sIdle) {
      when(io.in.valid && io.in.ready) {
        currentState := SerializerState.sBitsSend
      }
    }
    is(SerializerState.sBitsSend) {
      when(outBitsDone) {
        currentState := SerializerState.sBitsWait
      }
    }
    is(SerializerState.sBitsWait) {
      when(waitBitsDone) {
        when(doneSending && !newPacketValid) {
          currentState := SerializerState.sIdle
        }.otherwise {
          currentState := SerializerState.sBitsSend
        }
      }
    }
  }
}

/** Receives the packets of the sideband link on the remote's clock, which stops
  * between words. Only complete packets are passed on.
  *
  *   - If the clock stops within a word, that packet is dropped and the next
  *     word starts a new one.
  *   - After a header with wrong parity or an undefined opcode, which is
  *     reported, only messages without data for the Physical Layer are passed
  *     on, until the next RAW mode.
  *   - Remote can't be stopped and there is room for only two packets, so one
  *     that isn't taken in time is lost.
  */
class SidebandLinkDeserializer(
    val sbLinkW: Int,
    val msgW: Int,

    // Shortest time for which a remote that starts again is silent in RESET. A
    // property of the remote, so our own register can't be used for it.
    val remoteResetCycles: Int,

    // Idle cycles, one UI each, after which the capture restarts at a word
    // boundary. RAW words are 32 UI apart, so a receiver that left reset within
    // a word is aligned in the next pause. In PACKET mode only a cut word
    // restarts it.
    val sbGapCycles: Int = 16
) extends Module {
  val io = IO(new Bundle {
    val ctrl = new Bundle {
      val rxMode = Input(SBRxTxMode())

      // Pulse for each packet whose rest never arrived
      val packetLost = Output(Bool())
    }
    val in = new SidebandRxPins(sbLinkW)
    val flushRegAccess = Input(Bool())
    val out = Decoupled(UInt(msgW.W))
    val outInvalid = Output(Bool())
    val outPacketMode = Output(Bool())

    // Header with a wrong CP, or an opcode that the remote may not send
    val headerCpErrEvent = Output(Bool())
  })

  require(sbLinkW == 1, "Sideband link width must be 1 per spec")
  require(
    remoteResetCycles >= 1024,
    "half of the remote's RESET must be far longer than the gap between words"
  )

  // Activity bit changes in every UI of a word. The restart acts about 6
  // cycles after the count is reached, and has to end before the next word, 32
  // UI after the last one.
  require(
    sbGapCycles >= 8 && sbGapCycles <= 20,
    "sbGapCycles must outlast a late activity sample inside a word and end " +
      "well inside the 32 UI between RAW words, past the synchronizer"
  )

  val asyncQueueDepth = 2

  val negFwClock = (!io.in.fwClock.asBool).asClock
  val regAccessEpoch = RegInit(false.B)
  val flushRegAccessPrev = RegNext(io.flushRegAccess, false.B)
  val flushRegAccessPulse = io.flushRegAccess && !flushRegAccessPrev
  val flushPending = RegInit(false.B)
  val flushObserved = WireDefault(false.B)

  val flushObservedSync = Sync3(flushObserved)
  val headerCpErrToggle = WireDefault(false.B)

  // Few messages are accepted after a wrong header, until the sideband is back
  // in RAW mode. Clears only this mark, as a packet may be arriving. The flop
  // keeps glitches off the asynchronous reset.
  val rxContainedReset =
    (reset.asBool || RegNext(
      io.ctrl.rxMode === SBRxTxMode.RAW,
      true.B
    )).asAsyncReset

  // ===========================================================================
  // Idle detection and re-framing
  // ===========================================================================
  // A pause of the forwarded clock marks where a word starts
  val rxActivity = Wire(UInt(3.W))
  val insideWord = Wire(Bool())
  val lostIfCut = Wire(Bool())
  val restartToggle = Wire(Bool())
  val packetOpen = Wire(Bool())

  // Counts captured bits, as a sampled clock would alias. In Gray code, so each
  // bit can cross separately. A value holds for three edges, enough even for a
  // late synchronizer. So the end of a word that our reset cut short is always
  // seen.
  val activitySync = Sync3.word(rxActivity)
  val activityPrev = RegNext(activitySync, 0.U)

  // Starts at its end value, so only a pause after some activity restarts the
  // capture. The remote may start at any time after a reset.
  val gapCounter = RegInit(sbGapCycles.U(log2Ceil(sbGapCycles + 1).W))
  val linkActive = activitySync =/= activityPrev
  when(linkActive) {
    gapCounter := 0.U
  }.elsewhen(gapCounter =/= sbGapCycles.U) {
    gapCounter := gapCounter + 1.U
  }

  // Word has no pauses. If the clock stops within one, the remote lost power
  // or was reset, and the rest never arrives.
  val gapSeen = gapCounter === (sbGapCycles - 1).U
  val inRaw = io.ctrl.rxMode === SBRxTxMode.RAW
  val stoppedInside = Sync3(insideWord)
  val wordCut = gapSeen && stoppedInside

  // Header's data may come any time later, unless the remote lost power. It
  // is then silent for its time in RESET and sends the pattern of SBINIT, so
  // after half of that time a word with this pattern isn't data. The header has
  // to be complete when the silence begins.
  val openInSilence = RegInit(false.B)
  when(!packetOpen || linkActive) {
    openInSilence := false.B
  }.elsewhen(gapSeen && !stoppedInside) {
    openInSilence := true.B
  }
  val silentCycles = PhyTimers.cyclesWaited(openInSilence)

  // Updated in every pause and held for the next word, which is checked with
  // its last bit
  val mayRestart = RegEnable(
    PhyTimers.expired(silentCycles, (remoteResetCycles / 2).U),
    false.B,
    openInSilence
  )

  // From a flop, so that no glitch reaches the asynchronous resets. RAW mode
  // only starts with our reset, so no header waits for data then.
  val framingPulse = RegNext((gapSeen && inRaw) || wordCut, false.B)
  val rxFramingArm = (reset.asBool || framingPulse).asAsyncReset

  // Remote may pause before the data, so only a packet dropped here is
  // lost. The pattern of SBINIT may stop anywhere.
  val restartSeen = Sync3(restartToggle)
  val restartEvent = restartSeen =/= RegNext(restartSeen, false.B)
  io.ctrl.packetLost :=
    RegNext((wordCut && Sync3(lostIfCut)) || restartEvent, false.B)

  when(flushRegAccessPulse) {
    regAccessEpoch := !regAccessEpoch
  }
  when(io.flushRegAccess) {
    flushPending := true.B
  }.elsewhen(flushObservedSync) {
    flushPending := false.B
  }

  // ===========================================================================
  // Capture domain
  // ===========================================================================
  val rxQueue = Module(
    new AsyncQueue(
      UInt((msgW + 3).W),
      AsyncQueueParams(depth = asyncQueueDepth)
    )
  )
  rxQueue.io.enq_clock := negFwClock
  rxQueue.io.enq_reset := reset.asBool
  rxQueue.io.deq_clock := clock
  rxQueue.io.deq_reset := reset.asBool

  val (idleStatus, rxActivityOut, insideWordOut, lostIfCutOut, restartOut) =
    withClockAndReset(negFwClock, reset.asAsyncReset) {
      val counter = RegInit(0.U(log2Ceil(msgW).W))
      val maxBits = RegInit((msgW - 1).U(log2Ceil(msgW).W))
      val dataReg = RegInit(0.U(msgW.W))
      val packetEpoch = RegInit(false.B)
      val packetInvalid = RegInit(false.B)
      val packetMode = RegInit(false.B)
      val rxContained = withReset(rxContainedReset) { RegInit(false.B) }
      val headerCpErrToggleReg = RegInit(false.B)
      val epochSync = Sync3(regAccessEpoch)

      // flushPending holds until this echo returns
      val flushSync = Sync3(flushPending)
      flushObserved := flushSync

      val isWoData = SBMsgOpcode.OpsWithoutData
        .map(_.asUInt === dataReg(4, 0))
        .reduce(_ || _)

      // Reserved opcode has no known length, so its word ends after 64 UI.
      // This includes management and priority packets, which both sides have to
      // negotiate and this design doesn't support.
      val isUnknown = !SBM.isSupported(dataReg(4, 0))

      // Set asynchronously, as this domain has no clock during the pause
      val framingArmed = withReset(rxFramingArm) { RegInit(true.B) }
      framingArmed := false.B
      val effCounter = Mux(framingArmed, 0.U, counter)

      val recvDone = effCounter === maxBits
      val firstBit = effCounter === 0.U
      headerCpErrToggle := headerCpErrToggleReg

      when(firstBit) {
        packetEpoch := epochSync
        packetInvalid := flushSync
        packetMode := io.ctrl.rxMode === SBRxTxMode.PACKET
      }.elsewhen(flushSync) {
        packetInvalid := true.B
      }

      // Opcode sets the length once its 5 bits have arrived
      when(effCounter === 5.U) {
        maxBits := Mux(
          isWoData || isUnknown || !packetMode || rxContained,
          63.U,
          127.U
        )
      }

      val completeWord = dataReg.bitSet(effCounter, io.in.bits.asBool)
      val completeEpoch = Mux(firstBit, epochSync, packetEpoch)
      val completeMode = Mux(
        firstBit,
        io.ctrl.rxMode === SBRxTxMode.PACKET,
        packetMode
      )
      val completeInvalid = Mux(
        firstBit,
        flushSync,
        packetInvalid || flushSync
      )
      val completePacket = Mux(
        completeMode,
        completeWord,
        completeWord & ((BigInt(1) << 64) - 1).U(msgW.W)
      )

      // This word matches the pattern of SBINIT so far
      val inData = effCounter(6)
      val wordIndex = effCounter(5, 0)
      val fitsPattern = RegInit(false.B)
      val completeFits = (wordIndex === 0.U || fitsPattern) &&
        io.in.bits.asBool === PatternDefs.sbInitClock.U(64.W)(wordIndex)
      fitsPattern := completeFits
      val remoteRestarted =
        recvDone && inData && completeFits && Sync3(mayRestart)
      val restartToggleReg = RegInit(false.B)
      when(remoteRestarted) { restartToggleReg := !restartToggleReg }

      // Packet is lost if the clock stops here, unless this was only the
      // pattern
      val lostIfCutReg = RegInit(false.B)
      lostIfCutReg := completeMode && (inData || !completeFits)

      val headerDone = effCounter === 63.U
      val headerCpBad = completeWord(62) ^ completeWord(61, 0).xorR

      // Remote that trains again while this side is in TRAINERROR sends its
      // SBINIT pattern, which reads as a header with a correct CP and a
      // reserved opcode. It is dropped, and any other such header is an error.
      val opcodeBad = isUnknown && !completeFits
      val newHeaderError = headerDone && completeMode && !rxContained &&
        (headerCpBad || opcodeBad)

      // After this fatal error, the remote's messages that take the Link down
      // still have to arrive. The next word may be the lost header's data, so
      // only messages without data pass. Data that looks like one does no harm,
      // unlike a register write.
      val takenAfterError = !headerCpBad &&
        completeWord(4, 0) === SBMsgOpcode.MessageWithoutData.asUInt &&
        completeWord(58, 56) === Cat(1.U(1.W), LayerId.logPhy.U(2.W))

      when(newHeaderError) {
        headerCpErrToggleReg := !headerCpErrToggleReg
      }

      when(newHeaderError) {
        rxContained := true.B
        counter := 0.U
        maxBits := (msgW - 1).U
        dataReg := 0.U
      }.otherwise {
        dataReg := completeWord
        counter := Mux(recvDone, 0.U, effCounter + 1.U)
      }

      rxQueue.io.enq.valid := recvDone && !newHeaderError && !remoteRestarted &&
        !(completeMode && isUnknown) && (!rxContained || takenAfterError)
      rxQueue.io.enq.bits := Cat(
        completeInvalid,
        completeEpoch,
        completeMode,
        completePacket
      )

      // Johnson counter, 000 001 011 111 110 100. Gray code directly from the
      // flops, so no glitch reaches the synchronizer.
      val activityGray = RegInit(0.U(3.W))
      activityGray := Cat(activityGray(1, 0), !activityGray(2))

      // Includes a word that ends on this edge, as the clock stops after it
      val wordBoundary = recvDone || newHeaderError

      // Flops ahead of the crossing, as the comparisons can glitch
      val idleFlag = withReset(rxFramingArm) { RegInit(true.B) }
      idleFlag := wordBoundary
      val insideWordFlag = RegInit(false.B)
      insideWordFlag := !(wordBoundary || headerDone)

      (idleFlag, activityGray, insideWordFlag, lostIfCutReg, restartToggleReg)
    }
  rxActivity := rxActivityOut
  insideWord := insideWordOut
  lostIfCut := lostIfCutOut
  restartToggle := restartOut

  io.out.valid := rxQueue.io.deq.valid
  io.out.bits := rxQueue.io.deq.bits(msgW - 1, 0)
  rxQueue.io.deq.ready := io.out.ready

  val headerCpErrSync = Sync3(headerCpErrToggle)
  val headerCpErrSyncPrev = RegNext(headerCpErrSync, false.B)
  io.headerCpErrEvent := headerCpErrSync ^ headerCpErrSyncPrev

  val outputInvalidAtIngress = rxQueue.io.deq.bits(msgW + 2)
  val outputEpoch = rxQueue.io.deq.bits(msgW + 1)
  val outputWasPacketMode = rxQueue.io.deq.bits(msgW)
  io.outPacketMode := outputWasPacketMode
  val outputOpcode = io.out.bits(4, 0)
  val outputIsRegRequest = SBM.isRegAccessRequest(outputOpcode)
  val outputIsRegCompletion = SBM.isRegAccessComplete(outputOpcode)
  val outputIsRegAccess = outputIsRegRequest || outputIsRegCompletion
  val outputIsWoData =
    SBMsgOpcode.OpsWithoutData.map(_.asUInt === outputOpcode).reduce(_ || _)
  io.outInvalid := io.out.valid && outputWasPacketMode && outputIsRegAccess &&
    (outputInvalidAtIngress || outputEpoch =/= regAccessEpoch ||
      flushPending || io.flushRegAccess)

  // Starts idle, so no packet is open before the first edge of the forwarded
  // clock
  val idleStatusSync = Sync3(idleStatus, init = true.B)
  packetOpen := !idleStatusSync
}

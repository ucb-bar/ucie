package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.layer.block
import chisel3.layers.Verification
import chisel3.util._
import edu.berkeley.cs.uciedigital.common.PhyTimers
import edu.berkeley.cs.uciedigital.config.{SidebandParams, UcieTiming}
import edu.berkeley.cs.uciedigital.sideband._

/** Adapter's register accesses over the sideband.
  *
  *   - Each request of the remote and of our Protocol Layer gets one
  *     completion, even if it can't be served. The end of the Link drops those
  *     of the remote.
  *   - Software has one request to the remote open at a time. Each ends with a
  *     completion, a timeout or the end of the Link, or without a result if
  *     software resets the Link. A completion counts only if it began after the
  *     request had left, and a tag isn't used again before it is completed. A
  *     register sets how many timeouts in a row lead to LinkError.
  *
  * `rxArrived` and `txPacketLeft` need the same delay, as they show which
  * packet was first on RDI. Otherwise an old completion could end a new access.
  */
class SidebandMailboxController(
    val sbParams: SidebandParams,
    val ncWidth: Int,
    val regLocators: Seq[(BigInt, BigInt)]
) extends Module {
  require(sbParams.sbNodeMsgWidth == 128)
  require(regLocators.size <= 4)
  regLocators.foreach { case (base, size) =>
    // At least 8, so that the limits (size - 8) and (size - 4) aren't negative
    require(base >= 0 && size >= 8 && base + size <= (BigInt(1) << 24))
  }

  val io = IO(new SidebandMailboxControllerIO(sbParams))

  val rxPacket = io.rxBits
  val rxOpcode = rxPacket(4, 0)
  val rxEp = rxPacket(5)
  val rxBe = rxPacket(21, 14)
  val rxTag = rxPacket(26, 22)
  val rxAddr = Cat(rxPacket(55, 40), rxPacket(39, 32))
  val rxStatus = rxPacket(34, 32)
  val rxCr = rxPacket(61)

  // Every request is answered, even one that can't be served
  val rxRemoteRequest = !io.rxFromFdi && SBM.isRegAccessRequest(rxOpcode)
  val rxFdiRequest = io.rxFromFdi && SBM.isRegAccessRequest(rxOpcode)
  val rxCompletion = SBM.isRegAccessComplete(rxOpcode)

  val isMem64 = rxOpcode === SBMsgOpcode.MemoryRead_64b.asUInt ||
    rxOpcode === SBMsgOpcode.MemoryWrite_64b.asUInt
  val isCfg32 = rxOpcode === SBMsgOpcode.ConfigurationRead_32b.asUInt ||
    rxOpcode === SBMsgOpcode.ConfigurationWrite_32b.asUInt
  val isCfg64 = rxOpcode === SBMsgOpcode.ConfigurationRead_64b.asUInt ||
    rxOpcode === SBMsgOpcode.ConfigurationWrite_64b.asUInt
  val rxIs64 = isMem64 || isCfg64
  val rxWrite = rxOpcode === SBMsgOpcode.MemoryWrite_32b.asUInt ||
    rxOpcode === SBMsgOpcode.MemoryWrite_64b.asUInt ||
    rxOpcode === SBMsgOpcode.ConfigurationWrite_32b.asUInt ||
    rxOpcode === SBMsgOpcode.ConfigurationWrite_64b.asUInt

  // Address bits below the access width, the upper byte enables of a 32 bit
  // access and the middle of a configuration address are reserved and ignored
  def usedAddress(addr: UInt, is64: Bool): UInt =
    Cat(addr(23, 3), addr(2) && !is64, 0.U(2.W))
  def usedByteEnables(be: UInt, is64: Bool): UInt =
    Cat(Mux(is64, be(7, 4), 0.U(4.W)), be(3, 0))
  val rxOffset = usedAddress(rxAddr, rxIs64)(19, 0)

  val locatorValid = WireDefault(false.B)
  val locatorBase = WireDefault(0.U(24.W))

  // offset <= size - width needs no adder, as the limit is constant
  val locatorLimit64 = WireDefault(0.U(24.W))
  val locatorLimit32 = WireDefault(0.U(24.W))
  for (((base, size), index) <- regLocators.zipWithIndex) {
    when(rxAddr(23, 20) === index.U) {
      locatorValid := true.B
      locatorBase := base.U
      locatorLimit64 := (size - 8).U
      locatorLimit32 := (size - 4).U
    }
  }
  val memoryAddressValid = locatorValid &&
    (rxOffset <= Mux(rxIs64, locatorLimit64, locatorLimit32))
  val mappedOffset = Mux(
    isCfg32 || isCfg64,
    Cat(0.U(12.W), rxOffset(11, 0)),
    locatorBase + rxOffset
  )
  val requestAddressValid = Mux(
    isCfg32 || isCfg64,
    rxAddr(23, 20) === 0.U,
    memoryAddressValid
  )

  // Remote's Adapter (001b) and Physical Layer (010b) may send requests,
  // with dstid[2] set. On FDI only the Protocol Layer (000b) may.
  val rxSrcid = rxPacket(31, 29)
  val rxDstid = rxPacket(58, 56)
  val requesterValid = Mux(
    rxFdiRequest,
    rxSrcid === 0.U && (rxDstid === 1.U || rxDstid === 2.U),
    (rxSrcid === 1.U || rxSrcid === 2.U) && rxDstid(2)
  )

  // EP makes a request UR. There are no DMS registers.
  val requestValid = requestAddressValid && requesterValid && !rxEp &&
    SBM.isRemoteRegAccessRequest(rxOpcode)

  // ===========================================================================
  // Completer contexts
  // ===========================================================================
  // The remote may have four accesses open. The last context is for the
  // Protocol Layer and doesn't depend on the Link.
  val remoteContexts = 4
  val contextCount = remoteContexts + 1
  val localContext = remoteContexts
  val ctxValid = RegInit(VecInit(Seq.fill(contextCount)(false.B)))
  val ctxMapperPending = RegInit(VecInit(Seq.fill(contextCount)(false.B)))
  val ctxCompletionReady = RegInit(VecInit(Seq.fill(contextCount)(false.B)))
  val ctxWrite = Reg(Vec(contextCount, Bool()))
  val ctxIs64 = Reg(Vec(contextCount, Bool()))
  val ctxOffset = Reg(Vec(contextCount, UInt(24.W)))
  val ctxBe = Reg(Vec(contextCount, UInt(8.W)))
  val ctxWdata = Reg(Vec(contextCount, UInt(64.W)))
  val ctxTag = Reg(Vec(contextCount, UInt(5.W)))
  val ctxHeader = Reg(Vec(contextCount, UInt(64.W)))
  val ctxStatus = Reg(Vec(contextCount, UInt(3.W)))
  val ctxRdata = Reg(Vec(contextCount, UInt(64.W)))

  val freeMask = VecInit(ctxValid.take(remoteContexts).map(v => !v)).asUInt
  val hasFreeContext =
    Mux(rxFdiRequest, !ctxValid(localContext), freeMask.orR)
  val allocateContext =
    Mux(rxFdiRequest, localContext.U, PriorityEncoder(freeMask))
  val rxRequest = rxRemoteRequest || rxFdiRequest
  io.rxReady := !rxRequest || hasFreeContext
  val rxFire = io.rxValid && io.rxReady

  when(rxFire && rxRequest) {
    ctxValid(allocateContext) := true.B
    ctxMapperPending(allocateContext) := requestValid
    ctxCompletionReady(allocateContext) := !requestValid
    ctxWrite(allocateContext) := rxWrite
    ctxIs64(allocateContext) := rxIs64
    ctxOffset(allocateContext) := mappedOffset
    ctxBe(allocateContext) := rxBe
    ctxWdata(allocateContext) := rxPacket(127, 64)
    ctxTag(allocateContext) := rxTag
    ctxHeader(allocateContext) := rxPacket(63, 0)
    ctxStatus(allocateContext) := SBM.UR
    ctxRdata(allocateContext) := 0.U
  }

  // Needs no timeout, as the register block only waits for a queue that is
  // emptied here, and alternates between the bus and this module
  def flushed(i: Int): Bool = (i < remoteContexts).B && io.regCompleterFlush
  val mapperPendingMask = VecInit(
    (0 until contextCount).map(i =>
      ctxValid(i) && ctxMapperPending(i) && !flushed(i)
    )
  ).asUInt

  // Round robin, starting after the last one served
  val mapperNext = RegInit(0.U(log2Ceil(contextCount).W))
  val mapperFromNext = VecInit(
    (0 until contextCount).map(i => mapperPendingMask(i) && i.U >= mapperNext)
  ).asUInt
  val mapperSelect = Mux(
    mapperFromNext.orR,
    PriorityEncoder(mapperFromNext),
    PriorityEncoder(mapperPendingMask)
  )
  val mapperBusy = RegInit(false.B)
  val discardMapperResponse = RegInit(false.B)
  val mapperContext = Reg(UInt(log2Ceil(contextCount).W))

  // Accesses continue through software's link reset, as it can last longer than
  // a requester waits
  io.regTarget.req.valid := mapperPendingMask.orR && !mapperBusy &&
    !discardMapperResponse
  io.regTarget.req.bits.remote := mapperSelect =/= localContext.U
  io.regTarget.req.bits.write := ctxWrite(mapperSelect)
  io.regTarget.req.bits.is64 := ctxIs64(mapperSelect)
  io.regTarget.req.bits.logicalOffset := ctxOffset(mapperSelect)
  io.regTarget.req.bits.be :=
    usedByteEnables(ctxBe(mapperSelect), ctxIs64(mapperSelect))
  io.regTarget.req.bits.wdata := ctxWdata(mapperSelect)
  io.regTarget.resp.ready := mapperBusy || discardMapperResponse

  when(io.regTarget.req.fire) {
    mapperBusy := true.B
    mapperContext := mapperSelect
    mapperNext := Mux(mapperSelect === localContext.U, 0.U, mapperSelect + 1.U)
    ctxMapperPending(mapperSelect) := false.B
  }
  when(io.regTarget.resp.fire) {
    when(mapperBusy) {
      mapperBusy := false.B
      ctxCompletionReady(mapperContext) := true.B
      ctxStatus(mapperContext) := Mux(
        io.regTarget.resp.bits.internalError,
        SBM.CA,
        Mux(io.regTarget.resp.bits.unsupported, SBM.UR, SBM.SC)
      )
      ctxRdata(mapperContext) := io.regTarget.resp.bits.rdata
    }.otherwise {
      discardMapperResponse := false.B
    }
  }

  // Protocol Layer's completion goes first, as it doesn't need the Link
  val completionMask = VecInit(
    (0 until contextCount).map(i =>
      ctxValid(i) && ctxCompletionReady(i) && !flushed(i)
    )
  ).asUInt
  val completionLocal = completionMask(localContext)
  val completionSelect =
    Mux(completionLocal, localContext.U, PriorityEncoder(completionMask))
  val completionStatus = ctxStatus(completionSelect)
  val completionOpcode = Mux(
    completionStatus =/= SBM.SC,
    SBMsgOpcode.CompletionWith64bData.asUInt,
    Mux(
      ctxWrite(completionSelect),
      SBMsgOpcode.CompletionWithoutData.asUInt,
      Mux(
        ctxIs64(completionSelect),
        SBMsgOpcode.CompletionWith64bData.asUInt,
        SBMsgOpcode.CompletionWith32bData.asUInt
      )
    )
  )
  val completionReadData = Mux(
    ctxIs64(completionSelect),
    ctxRdata(completionSelect),
    Cat(0.U(32.W), ctxRdata(completionSelect)(31, 0))
  )
  val completionData = Mux(
    completionStatus =/= SBM.SC,
    ctxHeader(completionSelect),
    completionReadData
  )
  val completionBase = MixedVecInit(
    completionOpcode,
    ctxBe(completionSelect),
    Cat(0.U(5.W), completionStatus)
  )

  // On FDI srcid, dstid and Cr of a completion are reserved. SidebandSwitch
  // sends dstid 0 to the Protocol Layer.
  val completionMessage = SBMsgCreate(
    completionBase,
    Mux(completionLocal, 0.U(3.W), "b001".U(3.W)),
    Mux(completionLocal, 0.U(3.W), "b101".U(3.W)),
    0.U(16.W),
    completionData,
    !completionLocal,
    ctxTag(completionSelect),
    false.B
  )

  // ===========================================================================
  // Requester mailbox
  // ===========================================================================
  val requesterState = RegInit(MailboxRequesterState.idle)
  val requestCanceled = RegInit(false.B)
  val nextTag = RegInit(0.U(5.W))
  val requestOpcode = Reg(UInt(5.W))
  val requestBe = Reg(UInt(8.W))
  val requestAddr = Reg(UInt(24.W))
  val requestWdata = Reg(UInt(64.W))
  val requestTag = Reg(UInt(5.W))
  val requestIs64 = Reg(Bool())
  val requestIsRead = Reg(Bool())
  val responseStatus = Reg(UInt(2.W))
  val responseRdata = Reg(UInt(64.W))
  val responseHeader = Reg(UInt(64.W))
  val responseHeaderValid = RegInit(false.B)

  val mbOpcode = io.mailbox.req.bits.opcode
  val mbIs64 = mbOpcode === SBMsgOpcode.MemoryRead_64b.asUInt ||
    mbOpcode === SBMsgOpcode.MemoryWrite_64b.asUInt ||
    mbOpcode === SBMsgOpcode.ConfigurationRead_64b.asUInt ||
    mbOpcode === SBMsgOpcode.ConfigurationWrite_64b.asUInt
  val mbIsRead = mbOpcode === SBMsgOpcode.MemoryRead_32b.asUInt ||
    mbOpcode === SBMsgOpcode.MemoryRead_64b.asUInt ||
    mbOpcode === SBMsgOpcode.ConfigurationRead_32b.asUInt ||
    mbOpcode === SBMsgOpcode.ConfigurationRead_64b.asUInt
  val mbIsConfig = mbOpcode === SBMsgOpcode.ConfigurationRead_32b.asUInt ||
    mbOpcode === SBMsgOpcode.ConfigurationWrite_32b.asUInt ||
    mbOpcode === SBMsgOpcode.ConfigurationRead_64b.asUInt ||
    mbOpcode === SBMsgOpcode.ConfigurationWrite_64b.asUInt

  // Reserved bits are sent as 0. Only the remote knows which registers it has,
  // so only the opcode is checked here.
  val mbAddr = usedAddress(io.mailbox.req.bits.addr, mbIs64)
  val mbRequestValid = SBM.isRemoteRegAccessRequest(mbOpcode)

  // Delayed like the packets, so that a completion from before the end still
  // counts
  val linkEnds = ShiftRegisters(
    io.clearEngine,
    D2DSidebandModuleIO.pinDelay,
    true.B,
    true.B
  )
  val linkEndPasses = !io.clearEngine && linkEnds.reduce(_ || _)
  val linkEnding = io.clearEngine || linkEndPasses

  io.mailbox.req.ready := requesterState === MailboxRequesterState.idle &&
    !io.linkReset && !io.parityErrEvent && !io.newRdiEpoch && !linkEndPasses
  io.mailbox.resp.valid := requesterState === MailboxRequesterState.response &&
    !io.linkReset
  io.mailbox.resp.bits.status := responseStatus
  io.mailbox.resp.bits.rdata := responseRdata
  io.mailbox.resp.bits.header := responseHeader
  io.mailbox.resp.bits.headerValid := responseHeaderValid

  when(io.mailbox.req.fire) {
    requestCanceled := false.B
    requestOpcode := mbOpcode
    requestBe := usedByteEnables(io.mailbox.req.bits.be, mbIs64)
    requestAddr := Cat(
      mbAddr(23, 20),
      Mux(mbIsConfig, 0.U(8.W), mbAddr(19, 12)),
      mbAddr(11, 0)
    )
    requestWdata := io.mailbox.req.bits.wdata
    requestTag := nextTag
    requestIs64 := mbIs64
    requestIsRead := mbIsRead
    when(mbRequestValid) {
      requesterState := MailboxRequesterState.offer
    }.otherwise {
      responseStatus := 1.U
      responseRdata := 0.U
      responseHeader := 0.U
      responseHeaderValid := false.B
      requesterState := MailboxRequesterState.response
    }
  }
  when(io.mailbox.resp.fire) {
    requesterState := MailboxRequesterState.idle
    requestCanceled := false.B
  }

  val requestBase = MixedVecInit(requestOpcode, requestBe, requestAddr(7, 0))
  val requestPayload = Mux(
    requestIs64,
    requestWdata,
    Cat(0.U(32.W), requestWdata(31, 0))
  )
  val requestMessage = SBMsgCreate(
    requestBase,
    "b001".U,
    "b100".U,
    requestAddr(23, 8),
    requestPayload,
    false.B,
    requestTag,
    false.B
  )
  val requestHeader = Cat(
    Mux(requestIsRead, false.B, requestPayload.xorR),
    requestMessage(61, 0).xorR,
    requestMessage(61, 0)
  )

  // Register, to end two wide XOR trees. UR and CA return this header, so it
  // holds while the request is open.
  val requestHeaderReg = Reg(UInt(64.W))
  val e2eCredits = RegInit(4.U(3.W))

  // Request that timed out in the queue still leaves later and takes a
  // credit, so the next one waits for it
  val requestQueued = RegInit(false.B)

  // In use until the remote completes the request, even after our timeout, or a
  // late completion could be taken for the next one
  val openTags = RegInit(0.U(32.W))
  val tagIsFree = !openTags(requestTag)
  when(requesterState === MailboxRequesterState.offer && !tagIsFree) {
    requestTag := requestTag + 1.U
  }

  val requestCanSend = requesterState === MailboxRequesterState.offer &&
    !requestQueued && tagIsFree && e2eCredits =/= 0.U &&
    io.txCreditAvailable && io.regTrafficEligible

  // Completions have priority. A request must not pass one that is due.
  io.completion.valid := completionMask.orR
  io.completionLocal := completionLocal
  io.completion.bits := completionMessage
  io.request.valid :=
    !io.clearEngine && !completionMask.orR && requestCanSend
  io.request.bits := requestMessage

  when(io.completionFire) {
    ctxValid(completionSelect) := false.B
    ctxCompletionReady(completionSelect) := false.B
  }
  when(io.requestFire) {
    requesterState := MailboxRequesterState.awaitingCommit
  }

  // Only this mailbox sends register requests
  val committedPacket = io.txPacketCommit.bits
  val requestLeaves = io.txPacketCommit.valid &&
    SBM.isRemoteRegAccessRequest(committedPacket(4, 0))
  when(io.clearEngine || requestLeaves) {
    requestQueued := false.B
  }.elsewhen(io.requestFire) {
    requestQueued := true.B
  }

  // Tag distinguishes it from one that timed out before it left
  val requestCommitted = requestLeaves &&
    committedPacket(26, 22) === requestTag &&
    (requesterState === MailboxRequesterState.awaitingCommit ||
      (requesterState === MailboxRequesterState.offer && io.requestFire))

  val timeoutCounter = RegInit(0.U(UcieTiming.timerWidth.W))
  val timeoutStreak = RegInit(0.U(4.W))

  // Request has left on RDI, so the time for its completion starts
  val requestIsOut = RegInit(false.B)

  when(requestCommitted) {
    requesterState := MailboxRequesterState.outstanding
    requestHeaderReg := requestHeader
    nextTag := requestTag + 1.U
    timeoutCounter := 0.U
    requestIsOut := false.B
  }

  // Completion that started before the whole request was on RDI belongs to
  // something else. The beats of a packet are contiguous, so its length gives
  // its start.
  val headerBeats = 64 / ncWidth
  val mostBeats = 2 * headerBeats
  val requestLeft = Wire(Valid(UInt(5.W)))
  requestLeft.valid := io.txPacketLeft.valid &&
    SBM.isRemoteRegAccessRequest(io.txPacketLeft.bits(4, 0))
  requestLeft.bits := io.txPacketLeft.bits(26, 22)

  // Open tags whose request has left
  val tagsOut = RegInit(0.U(32.W))

  // Tags that left one, two and more clocks ago
  val leftTags = RegInit(
    VecInit(Seq.fill(mostBeats - 1)(0.U.asTypeOf(Valid(UInt(5.W)))))
  )
  leftTags := requestLeft +: leftTags.init

  // ===========================================================================
  // Completion matching
  // ===========================================================================
  // Evaluated ahead of the queues, where the order with the leaving request is
  // known. The packet also goes through the queues for its credit.
  val answer = io.rxArrived.bits
  val answerOpcode = answer(4, 0)
  val answerStatus = answer(34, 32)
  val answerSrcid = answer(31, 29)
  val answerBeats = Mux(
    SidebandInterfaceFraming.headerOnly(answerOpcode),
    headerBeats.U,
    mostBeats.U
  )

  // From the remote's Adapter or Physical Layer. The tag identifies the
  // request, whatever dstid says.
  val completerValid = answerSrcid === 1.U || answerSrcid === 2.U
  val answerTag = answer(26, 22)
  val startedBeforeLeft = leftTags.zipWithIndex
    .map { case (tag, i) =>
      tag.valid && tag.bits === answerTag && (i + 1).U < answerBeats
    }
    .reduce(_ || _)
  val completionArrived = io.rxArrived.valid &&
    SBM.isRegAccessComplete(answerOpcode) && completerValid &&
    tagsOut(answerTag) && !startedBeforeLeft

  // Only a Stall leaves the request open
  val requestCompleted = completionArrived && answerStatus =/= SBM.Stall
  val takenTag =
    Mux(requestLeaves, UIntToOH(committedPacket(26, 22), 32), 0.U)
  val completedTag =
    Mux(requestCompleted, UIntToOH(answerTag, 32), 0.U)
  val leftTag = Mux(requestLeft.valid, UIntToOH(requestLeft.bits, 32), 0.U)
  when(io.newRdiEpoch) {
    openTags := 0.U
    tagsOut := 0.U
  }.otherwise {
    openTags := (openTags & ~completedTag) | takenTag

    // Tag of an earlier Link can still show here
    tagsOut := (tagsOut & ~completedTag) | (leftTag & openTags)
  }

  val matchingCompletion = completionArrived &&
    requesterState === MailboxRequesterState.outstanding &&
    answerTag === requestTag &&
    usedByteEnables(answer(21, 14), requestIs64) === requestBe
  val expectedScOpcode = Mux(
    !requestIsRead,
    SBMsgOpcode.CompletionWithoutData.asUInt,
    Mux(
      requestIs64,
      SBMsgOpcode.CompletionWith64bData.asUInt,
      SBMsgOpcode.CompletionWith32bData.asUInt
    )
  )
  val expectedSc = matchingCompletion && answerStatus === SBM.SC &&
    answerOpcode === expectedScOpcode

  // EP marks bad data, so the read ends as an error. Without data EP has no
  // meaning.
  val poisonedCompletion = expectedSc && requestIsRead && answer(5)
  val scCompletion = expectedSc && !poisonedCompletion
  val echoedRequestHeader = answer(127, 64) === requestHeaderReg
  val urCompletion = matchingCompletion && answerStatus === SBM.UR &&
    answerOpcode === SBMsgOpcode.CompletionWith64bData.asUInt &&
    echoedRequestHeader

  // Timeout at the completer gives a UR without data, so there is no header
  // to compare
  val urTimeoutCompletion = matchingCompletion && answerStatus === SBM.UR &&
    answerOpcode === SBMsgOpcode.CompletionWithoutData.asUInt
  val caCompletion = matchingCompletion && answerStatus === SBM.CA &&
    answerOpcode === SBMsgOpcode.CompletionWith64bData.asUInt &&
    echoedRequestHeader

  // Stall asks for more time, with or without data
  val stallCompletion = matchingCompletion && answerStatus === SBM.Stall
  val terminalCompletion =
    scCompletion || poisonedCompletion || urCompletion ||
      urTimeoutCompletion || caCompletion
  val timerHeld =
    requesterState === MailboxRequesterState.outstanding && !requestIsOut
  val timeoutExpired =
    PhyTimers.expired(timeoutCounter, io.timeoutCycles) && !timerHeld
  val requestTimeout = !stallCompletion && timeoutExpired
  val nextTimeoutStreak = Mux(timeoutStreak === 15.U, 15.U, timeoutStreak + 1.U)

  // Request in the skid buffer can wait for a credit, so the timeout also
  // runs here
  val commitStalled = requesterState === MailboxRequesterState.awaitingCommit &&
    !requestCommitted

  // Stalled request must not hold the trigger forever
  val offerStalled = (requesterState === MailboxRequesterState.offer &&
    !(io.requestFire)) || commitStalled

  // Dead remote returns no credits, so an access that never left also times
  // out, except in a Retrain or at the end of the Link
  val timeoutCounts = timeoutExpired && !linkEnding &&
    ((requesterState === MailboxRequesterState.outstanding &&
      !terminalCompletion && !stallCompletion) ||
      (offerStalled && io.regTrafficEligible))
  val timeoutEscalates = timeoutCounts &&
    nextTimeoutStreak >= io.remoteRegAccessThreshold

  // UR below the threshold, an error at or above it
  val timeoutStatus = Mux(timeoutEscalates, 0.U, 1.U)
  io.remoteRegAccessTimeout := timeoutEscalates
  io.linkErrorRequest := timeoutEscalates

  // ===========================================================================
  // Timeouts and responses
  // ===========================================================================
  when(io.mailbox.req.fire) { timeoutCounter := 0.U }
  when(timeoutCounts) { timeoutStreak := nextTimeoutStreak }

  when(offerStalled) {
    when(timeoutExpired) {
      responseStatus := timeoutStatus
      responseRdata := 0.U
      responseHeader := 0.U
      responseHeaderValid := false.B

      // Nobody waits for a canceled access
      requesterState := Mux(
        requestCanceled,
        MailboxRequesterState.idle,
        MailboxRequesterState.response
      )
      requestCanceled := false.B
      timeoutCounter := 0.U
    }.otherwise {
      timeoutCounter := PhyTimers.oneMore(timeoutCounter)
    }
  }

  when(requesterState === MailboxRequesterState.outstanding) {
    when(terminalCompletion) {
      responseStatus := Mux(scCompletion, 3.U, Mux(caCompletion, 0.U, 1.U))
      responseRdata := Mux(
        scCompletion && requestIsRead,
        Mux(requestIs64, answer(127, 64), Cat(0.U(32.W), answer(95, 64))),
        0.U
      )
      responseHeader := Mux(
        urCompletion || caCompletion,
        answer(127, 64),
        0.U
      )
      responseHeaderValid := urCompletion || caCompletion
      requesterState := Mux(
        requestCanceled,
        MailboxRequesterState.idle,
        MailboxRequesterState.response
      )
      requestCanceled := false.B
      timeoutCounter := 0.U
      timeoutStreak := 0.U
    }.elsewhen(stallCompletion) {
      timeoutCounter := 0.U
    }.elsewhen(timeoutExpired) {
      responseStatus := timeoutStatus
      responseRdata := 0.U
      responseHeader := 0.U
      responseHeaderValid := false.B
      requesterState := Mux(
        requestCanceled,
        MailboxRequesterState.idle,
        MailboxRequesterState.response
      )
      requestCanceled := false.B
    }.elsewhen(requestLeft.valid && requestLeft.bits === requestTag) {
      // Request and completion have the same delay here, so this is the time on
      // RDI
      timeoutCounter := 0.U
      requestIsOut := true.B
    }.elsewhen(requestIsOut) {
      timeoutCounter := PhyTimers.oneMore(timeoutCounter)
    }
  }

  val isNopCredit = rxFire && SBMsgCompare(rxPacket, SBM.NOP_CRD) &&
    rxDstid === 5.U && rxSrcid === 1.U
  val nopCount = rxPacket(55, 40)
  val validNopCount = isNopCredit && nopCount >= 1.U && nopCount <= 4.U

  // Cr has no meaning in a packet from FDI
  val regCredit = rxFire && !io.rxFromFdi &&
    (SBM.isRegAccessRequest(rxOpcode) || rxCompletion) && rxCr
  val creditsAdded =
    Mux(validNopCount, nopCount(2, 0), Mux(regCredit, 1.U, 0.U))
  val creditSum = e2eCredits +& creditsAdded
  val netCreditSum = Mux(requestLeaves, creditSum - 1.U, creditSum)
  val cappedCredits = Mux(netCreditSum > 4.U, 4.U, netCreditSum)
  when(io.newRdiEpoch) {
    e2eCredits := 4.U
  }.otherwise {
    e2eCredits := cappedCredits
  }

  // ===========================================================================
  // Clear and link reset
  // ===========================================================================
  // A request that hasn't left ends with the Link
  val awaitsAnswer = requesterState === MailboxRequesterState.outstanding
  val accessEnds =
    Mux(awaitsAnswer, linkEnds.last && !terminalCompletion, io.clearEngine)
  when(accessEnds) {
    val cancelPendingRequest = requesterState === MailboxRequesterState.offer ||
      requesterState === MailboxRequesterState.awaitingCommit ||
      requesterState === MailboxRequesterState.outstanding
    val holdingResponse = requesterState === MailboxRequesterState.response &&
      !io.mailbox.resp.fire
    val preserveResponse = !io.linkReset &&
      (io.mailbox.req.fire ||
        (!requestCanceled && (cancelPendingRequest || holdingResponse)))
    when(preserveResponse) {
      requesterState := MailboxRequesterState.response
      when(cancelPendingRequest || io.mailbox.req.fire) {
        responseStatus := 1.U
        responseRdata := 0.U
        responseHeader := 0.U
        responseHeaderValid := false.B
      }
    }.otherwise {
      requesterState := MailboxRequesterState.idle
    }
    timeoutCounter := 0.U
    timeoutStreak := 0.U
    requestCanceled := false.B
  }

  // Software's link reset doesn't stop an open access, so none is done twice
  when(io.regCompleterFlush) {
    when(mapperBusy && mapperContext =/= localContext.U) {
      when(!io.regTarget.resp.fire) {
        discardMapperResponse := true.B
      }
      mapperBusy := false.B
    }
    for (i <- 0 until remoteContexts) {
      ctxValid(i) := false.B
      ctxMapperPending(i) := false.B
      ctxCompletionReady(i) := false.B
    }
  }

  when(io.linkReset && !accessEnds) {
    switch(requesterState) {
      is(MailboxRequesterState.idle) {
        requestCanceled := false.B
      }
      is(MailboxRequesterState.offer) {
        requesterState := MailboxRequesterState.idle
        requestCanceled := false.B
      }
      is(MailboxRequesterState.awaitingCommit) {
        when(commitStalled && timeoutExpired) {
          requesterState := MailboxRequesterState.idle
          requestCanceled := false.B
        }.otherwise {
          requestCanceled := true.B
        }
      }
      is(MailboxRequesterState.outstanding) {
        when(terminalCompletion || requestTimeout) {
          requesterState := MailboxRequesterState.idle
          requestCanceled := false.B
        }.otherwise {
          requestCanceled := true.B
        }
      }
      is(MailboxRequesterState.response) {
        requesterState := MailboxRequesterState.idle
        requestCanceled := false.B
      }
    }
  }

  block(Verification) {
    assert(
      !io.regTarget.resp.fire || !mapperBusy ||
        (ctxValid(mapperContext) && !ctxCompletionReady(mapperContext)),
      "the register map answered an access that is not open"
    )
    assert(
      !io.regTarget.resp.valid || mapperBusy || discardMapperResponse,
      "the register map answered with no access under way"
    )
  }
}

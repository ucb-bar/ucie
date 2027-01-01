package edu.berkeley.cs.uciedigital.sideband

import chisel3._
import chisel3.layer.block
import chisel3.layers.Verification
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.SidebandPriorityQueueDepths

/** Delay of `rxArrived`, on which other modules depend. */
object SidebandInterfaceNode {
  // Clocks from the last beat of a packet to rxArrived
  val arrivalDelay = 1
}

/** One end of the sideband on FDI or RDI, with queues and credits.
  *
  *   - Messages leave first, then completions, then register requests.
  *   - Every packet except a completion needs a credit. A received packet
  *     returns its credit once, even if it is damaged or dropped.
  *   - Packet with a parity error is reported and not passed on.
  *   - `rxArrived` shows a good packet one clock after its last beat, before
  *     the queues.
  *
  * Sender on the other side must not pause within a packet, or the packet and
  * its credit are lost. It must not send more packets than it has credits, or
  * one is lost and reported. `txHold` only delays the start of a packet.
  */
class SidebandInterfaceNode(
    sbMsgWidth: Int,
    ncWidth: Int,
    numCredits: Int,
    queueDepths: SidebandPriorityQueueDepths,
    rxOnlyCompletions: Boolean = false,
    rxOnlySupported: Boolean = false,
    refuseLocalRegAccess: Boolean = false
) extends Module {
  require(!(rxOnlyCompletions && rxOnlySupported))
  require(
    queueDepths.regAccessCompletion >= 32,
    "Register completion storage must cover the scoped outstanding set"
  )

  val io = IO(new Bundle {
    val txIn = Flipped(Decoupled(UInt(sbMsgWidth.W)))

    val flushRequesterRegAccess = Input(Bool())
    val flushCompleterRegAccess = Input(Bool())

    // Drops messages that wait to be sent. One that has started is completed.
    val flushTxMessages = Input(Bool())

    // Next message to be sent. `txMessageDrop` removes it unsent.
    val txMessageNext = Valid(UInt(64.W))
    val txMessageDrop = Input(Bool())

    // High while the remote can't be reached, until the end of SBINIT. The
    // Adapter's register accesses are answered here meanwhile.
    val urRegAccess = Input(Bool())

    val rxOut = Decoupled(UInt(sbMsgWidth.W))

    val txOut = Valid(UInt(ncWidth.W))

    val txHold = Input(Bool())
    val txPending = Output(Bool())

    val txPacketCommit = Valid(UInt(sbMsgWidth.W))

    // Header of the packet whose last beat is on txOut
    val txPacketLeft = Valid(UInt(64.W))

    val txCreditReturn = Input(Bool())
    val txCreditAvailable = Output(Bool())

    val rxIn = Flipped(Valid(UInt(ncWidth.W)))

    // Good packet, one cycle after its last beat and before the queues
    val rxArrived = Valid(UInt(sbMsgWidth.W))
    val rxCreditReturn = Output(Bool())

    val sbParityErr = Output(Bool())
    val sbParityErrEvent = Output(Bool())
    val rxPriorityQueuesFull = Output(Bool())

    // Packet that isn't accepted here was dropped once its header arrived
    val rxRefused =
      Option.when(rxOnlyCompletions || rxOnlySupported)(Output(Bool()))
  })

  // ===========================================================================
  // Transmit path
  // ===========================================================================
  val serializer = Module(new SidebandInterfaceSerializer(sbMsgWidth, ncWidth))
  val txCreditCounter = RegInit(numCredits.U((log2Ceil(numCredits) + 1).W))
  val isEnoughCredits = txCreditCounter =/= 0.U
  io.txCreditAvailable := isEnoughCredits

  val txDepths = Seq(
    queueDepths.messageRequestOrResponse,
    queueDepths.regAccessCompletion,
    queueDepths.regAccessRequest,
    queueDepths.other
  )
  val txQueues = txDepths.map { depth =>
    Module(new Queue(UInt(sbMsgWidth.W), depth, hasFlush = true))
  }

  // Each flush covers one role in both directions. The requester sends our
  // requests and receives their completions. The completer receives the
  // remote's requests and sends their completions.
  val txFlushes = Seq(
    io.flushTxMessages,
    io.flushCompleterRegAccess,
    io.flushRequesterRegAccess,
    io.flushTxMessages
  )
  txQueues.zip(txFlushes).foreach { case (q, flush) =>
    q.io.flush.foreach(_ := flush)
  }

  val txEnqueue = Module(new EnqueueArbiter(sbMsgWidth, txQueues.length))
  txEnqueue.io.in <> io.txIn
  for (i <- txQueues.indices if i != 1) {
    txQueues(i).io.enq <> txEnqueue.io.out(i)
  }

  // UR created here goes ahead of packets from the switch
  val urEnq = Wire(Decoupled(UInt(sbMsgWidth.W)))
  val txCompletionIn = txEnqueue.io.out(1)
  txQueues(1).io.enq.valid := urEnq.valid || txCompletionIn.valid
  txQueues(1).io.enq.bits := Mux(urEnq.valid, urEnq.bits, txCompletionIn.bits)
  urEnq.ready := txQueues(1).io.enq.ready
  txCompletionIn.ready := txQueues(1).io.enq.ready && !urEnq.valid

  val txDequeue = Module(new Arbiter(UInt(sbMsgWidth.W), txQueues.length))
  val txClassEligible = Seq(
    isEnoughCredits,
    true.B,
    isEnoughCredits,
    isEnoughCredits
  )
  io.txMessageNext.valid := txQueues(0).io.deq.valid
  io.txMessageNext.bits := txQueues(0).io.deq.bits(63, 0)
  val txDrops = Seq(io.txMessageDrop, false.B, false.B, false.B)
  for (i <- txQueues.indices) {
    val mayLeave = txClassEligible(i) && !txFlushes(i) && !txDrops(i)
    txDequeue.io.in(i).valid := txQueues(i).io.deq.valid && mayLeave
    txDequeue.io.in(i).bits := txQueues(i).io.deq.bits
    txQueues(i).io.deq.ready := txDequeue.io.in(i).ready && mayLeave ||
      txDrops(i)
  }

  // Upper half of a 32 bit payload is sent as 0, whatever the link
  // delivered. The parity is set after that.
  val txQueued = txDequeue.io.out.bits
  val txPacket = Mux(
    SBM.has32bData(txQueued(4, 0)),
    Cat(0.U(32.W), txQueued(95, 0)),
    txQueued
  )
  val isRegAccessComplete = SBM.isRegAccessComplete(txPacket(4, 0))

  val newBits = SidebandParity.set(txPacket)

  // Delays only the start of a packet, and credit returns
  serializer.io.in.valid := txDequeue.io.out.valid && !io.txHold
  serializer.io.in.bits := newBits
  txDequeue.io.out.ready := serializer.io.in.ready && !io.txHold
  io.txOut <> serializer.io.out
  io.txPacketCommit.valid := serializer.io.in.fire
  io.txPacketCommit.bits := txPacket
  io.txPacketLeft.valid := serializer.io.outLast
  io.txPacketLeft.bits :=
    RegEnable(txPacket(63, 0), 0.U(64.W), serializer.io.in.fire)

  val consumeCredit = Wire(Bool())
  consumeCredit := serializer.io.in.fire && !isRegAccessComplete

  when(consumeCredit && !io.txCreditReturn) {
    txCreditCounter := txCreditCounter - 1.U
  }.elsewhen(!consumeCredit && io.txCreditReturn) {
    txCreditCounter := txCreditCounter + 1.U
  }

  // ===========================================================================
  // Receive path
  // ===========================================================================
  val rxAccepts: Option[UInt => Bool] =
    if (rxOnlyCompletions) Some(SBM.isRegAccessComplete(_))
    else if (rxOnlySupported) Some(SBM.isSupported(_))
    else None
  val deserializer = Module(
    new SidebandInterfaceDeserializer(sbMsgWidth, ncWidth, rxAccepts)
  )
  io.rxRefused.zip(deserializer.io.headerRefused).foreach { case (o, i) =>
    o := i
  }

  // While the remote can't be reached, its completions may be dropped, as they
  // hold no credit
  val discardCompletions = io.flushRequesterRegAccess || io.urRegAccess
  deserializer.io.flushRegAccessCompletion := discardCompletions
  deserializer.io.flushRegAccessRequest := io.flushCompleterRegAccess
  val priorityQueue = Module(new SidebandPriorityQueue(sbMsgWidth, queueDepths))
  priorityQueue.io.flushRegAccessCompletion := discardCompletions
  priorityQueue.io.flushRegAccessRequest := io.flushCompleterRegAccess

  io.rxIn <> deserializer.io.in

  val parityErrReg = RegInit(false.B)
  val opcode = deserializer.io.out.bits(4, 0)

  val parityErrors = SidebandParity.check(deserializer.io.out.bits)
  val cpError = parityErrors.cp
  val dpError = parityErrors.dp

  // With a wrong CP the opcode can't be trusted, so a packet that looks like a
  // flushed access is still reported
  val parityError = cpError || dpError
  val parityErrorEvent = deserializer.io.headerError ||
    (deserializer.io.out.valid && parityError)

  val gatedDeserializerValid = Wire(Bool())
  gatedDeserializerValid := deserializer.io.out.valid && !parityError &&
    !deserializer.io.outInvalid
  val incomingRegRequest = SBM.isRegAccessRequest(opcode)

  when(parityErrorEvent) {
    parityErrReg := true.B
  }

  priorityQueue.io.enq.bits := deserializer.io.out.bits
  priorityQueue.io.enq.valid := gatedDeserializerValid
  io.rxArrived.valid := gatedDeserializerValid
  io.rxArrived.bits := deserializer.io.out.bits

  val queuedOpcode = priorityQueue.io.deq.bits(4, 0)
  val queuedRegRequest = SBM.isRegAccessRequest(queuedOpcode)
  val queuedRegCompletion = SBM.isRegAccessComplete(queuedOpcode)
  val dropQueuedRegPacket =
    (queuedRegRequest && io.flushCompleterRegAccess) ||
      (queuedRegCompletion && discardCompletions)

  // Every register request needs a completion, so one that can't reach the
  // remote gets a UR here. It contains the request's header, with Cr set to
  // return the Adapter's end to end credit. In a local UR of the Physical Layer
  // srcid, dstid and Cr are reserved.
  val queuedHeader = priorityQueue.io.deq.bits(63, 0)
  val refuseLocal = Option.when(refuseLocalRegAccess)(
    queuedHeader(58, 56) === LayerId.logPhy.U
  )

  // Otherwise only requests for the remote are answered here
  def answersRemote: Bool = refuseLocal.map(!_).getOrElse(true.B)
  val answerAsUr = queuedRegRequest &&
    refuseLocal.foldLeft(queuedHeader(58) && io.urRegAccess)(_ || _) &&
    !dropQueuedRegPacket
  urEnq.valid := priorityQueue.io.deq.valid && answerAsUr
  urEnq.bits := SBMsgCreate(
    MixedVecInit(
      SBMsgOpcode.CompletionWith64bData.asUInt,
      queuedHeader(21, 14),
      Cat(0.U(5.W), SBM.UR)
    ),
    Mux(answersRemote, "b001".U(3.W), 0.U(3.W)),
    Mux(answersRemote, "b101".U(3.W), 0.U(3.W)),
    0.U(16.W),
    queuedHeader,
    answersRemote,
    queuedHeader(26, 22),
    false.B
  )

  io.rxOut.valid := priorityQueue.io.deq.valid && !dropQueuedRegPacket &&
    !answerAsUr
  io.rxOut.bits := priorityQueue.io.deq.bits
  priorityQueue.io.deq.ready := dropQueuedRegPacket ||
    Mux(answerAsUr, urEnq.ready, io.rxOut.ready)
  val queuedPacketTaken = io.rxOut.fire || urEnq.fire

  val requestCountWidth = math.max(
    1,
    log2Ceil(queueDepths.regAccessRequest + 1)
  )
  val creditCountWidth = math.max(1, log2Ceil(numCredits + 1))
  val queuedRegRequestCount = RegInit(0.U(requestCountWidth.W))
  val rxCreditsPending = RegInit(0.U(creditCountWidth.W))
  val requestEnqueued = priorityQueue.io.enq.fire && incomingRegRequest
  val requestDelivered = queuedPacketTaken && queuedRegRequest

  when(io.flushCompleterRegAccess) {
    queuedRegRequestCount := 0.U
  }.elsewhen(requestEnqueued =/= requestDelivered) {
    queuedRegRequestCount := Mux(
      requestEnqueued,
      queuedRegRequestCount + 1.U,
      queuedRegRequestCount - 1.U
    )
  }

  val flushedQueuedRequests = Mux(
    io.flushCompleterRegAccess,
    queuedRegRequestCount,
    0.U
  )
  val droppedIncomingRequest = deserializer.io.invalidatedRequest
  val ordinaryCreditReturn = queuedPacketTaken && !queuedRegCompletion

  // Parity error can change the opcode, so whether the packet used a credit
  // isn't certain. Only one that reads as a completion counts as one without.
  // For a flushed request the deserializer has already returned it.
  val parityCreditReturn = parityErrorEvent &&
    !SBM.isRegAccessComplete(opcode) && !droppedIncomingRequest
  val queueFullDrop = priorityQueue.io.enq.valid &&
    !priorityQueue.io.enq.ready
  val queueFullCreditReturn = queueFullDrop &&
    !SBM.isRegAccessComplete(opcode)

  // Only completions come without a credit, so a packet of an undefined kind
  // has used one. A node that accepts only completions returns none, as nobody
  // waits for it.
  val refusedCreditReturn =
    deserializer.io.headerRefused.filter(_ => rxOnlySupported)
  val takenCreditsOwed = flushedQueuedRequests +&
    droppedIncomingRequest.asUInt +& ordinaryCreditReturn.asUInt +&
    parityCreditReturn.asUInt +& queueFullCreditReturn.asUInt
  val newCreditsOwed =
    refusedCreditReturn.foldLeft(takenCreditsOwed)(_ +& _.asUInt)
  val totalCreditsOwed = rxCreditsPending +& newCreditsOwed
  io.rxCreditReturn := totalCreditsOwed =/= 0.U && !io.txHold
  rxCreditsPending := Mux(
    io.rxCreditReturn,
    totalCreditsOwed - 1.U,
    totalCreditsOwed
  )

  // For the clock request, as txOut.valid rises only with the first beat. A
  // credit that is still due also needs the clock.
  io.txPending := txDequeue.io.out.valid || serializer.io.out.valid ||
    (rxCreditsPending =/= 0.U)

  io.rxPriorityQueuesFull := queueFullDrop
  io.sbParityErr := parityErrReg
  io.sbParityErrEvent := parityErrorEvent

  block(Verification) {
    assert(
      txCreditCounter <= numCredits.U,
      "the peer returned more credits than it was given"
    )
    assert(
      queuedRegRequestCount <= queueDepths.regAccessRequest.U,
      "more register requests are counted than the queue holds"
    )
  }
}

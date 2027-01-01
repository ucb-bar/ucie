package edu.berkeley.cs.uciedigital.sideband

import chisel3._
import chisel3.layer.block
import chisel3.layers.Verification
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.SidebandPriorityQueueDepths
import edu.berkeley.cs.uciedigital.utils.SkidBuffer

/** One end of the sideband link to the remote.
  *
  *   - Packets leave in order, and their parity is set here. While frozen no
  *     more are accepted, and `allPacketsSent` shows when the last one has
  *     left. `phyTxLeft` marks the last bit of each word from the Physical
  *     Layer.
  *   - Received packet with wrong parity is dropped and reported. The others
  *     wait in one queue for each kind. RAW words bypass the queues.
  *
  * Remote can't be stopped. Received packets have to be taken before the queues
  * and the two places ahead of them are full, or one is lost.
  */
class SidebandLinkNode(
    sbMsgWidth: Int,
    sbLinkWidth: Int,
    remoteResetCycles: Int,
    queueDepths: SidebandPriorityQueueDepths
) extends Module {
  require(
    queueDepths.regAccessCompletion >= 32,
    "Register completion storage must cover the scoped outstanding set"
  )

  val io = IO(new Bundle {
    val txIn = Flipped(Decoupled(UInt(sbMsgWidth.W)))
    val flushRegAccess = Input(Bool())

    val rxOut = Decoupled(new SbLinkRxWord(sbMsgWidth))

    val txOut = new SidebandTxPins(sbLinkWidth)
    val rxIn = new SidebandRxPins(sbLinkWidth)

    val err = new Bundle {
      val sbParityErr = Output(Bool())
      val sbParityErrEvent = Output(Bool())
      val rxPriorityQueuesFull = Output(Bool())
      val packetLost = Output(Bool())
    }

    val ctrl = new Bundle {
      val txMode = Input(SBRxTxMode())
      val rxMode = Input(SBRxTxMode())
      val freezeAcceptingPackets = Input(Bool())
      val allPacketsSent = Output(Bool())
      val txIdle = Output(Bool())

      // Pulse once the last bit of a word from the Physical Layer has left
      val phyTxLeft = Output(Bool())
    }
  })

  val serializer = Module(new SidebandLinkSerializer(sbLinkWidth, sbMsgWidth))

  // Breaks the combinational path of the serializer's ready
  val skidBuffer = Module(new SkidBuffer(sbMsgWidth + 1))

  io.ctrl.txIdle := !skidBuffer.io.out.valid && serializer.io.in.ready
  io.ctrl.allPacketsSent := io.ctrl.freezeAcceptingPackets && io.ctrl.txIdle

  skidBuffer.io.in.valid := io.txIn.valid && !io.ctrl.freezeAcceptingPackets
  skidBuffer.io.in.bits := Cat(
    io.ctrl.txMode === SBRxTxMode.PACKET,
    io.txIn.bits
  )
  io.txIn.ready := skidBuffer.io.in.ready && !io.ctrl.freezeAcceptingPackets

  val txPacket = skidBuffer.io.out.bits(sbMsgWidth - 1, 0)
  val txWasPacketMode = skidBuffer.io.out.bits(sbMsgWidth)
  val txOpcode = txPacket(4, 0)
  val txIsRegAccess = SBM.isRegAccessRequest(txOpcode) ||
    SBM.isRegAccessComplete(txOpcode)
  val flushTxPacket = io.flushRegAccess && txWasPacketMode && txIsRegAccess
  skidBuffer.io.out.ready := flushTxPacket || serializer.io.in.ready
  val txAccept = serializer.io.in.fire

  // Every RAW word comes from the Physical Layer
  val txIsFromPhy = !txWasPacketMode ||
    SBMsgField.srcid(txPacket) === SBSourceDestination("PHY", "srcid")
  val sendingFromPhy = serializer.io.ctrl.sending &&
    RegEnable(txIsFromPhy, false.B, txAccept)
  io.ctrl.phyTxLeft := RegNext(sendingFromPhy, false.B) && !sendingFromPhy
  serializer.io.ctrl.txMode := Mux(
    txWasPacketMode,
    SBRxTxMode.PACKET,
    SBRxTxMode.RAW
  )

  val newBits = SidebandParity.set(txPacket)

  serializer.io.in.valid := skidBuffer.io.out.valid && !flushTxPacket
  serializer.io.in.bits := newBits

  io.txOut <> serializer.io.out

  val deserializer = Module(
    new SidebandLinkDeserializer(sbLinkWidth, sbMsgWidth, remoteResetCycles)
  )
  val priorityQueue = Module(
    new SidebandPriorityQueue(sbMsgWidth, queueDepths)
  )

  // Requester and completer aren't distinguished here
  priorityQueue.io.flushRegAccessCompletion := io.flushRegAccess
  priorityQueue.io.flushRegAccessRequest := io.flushRegAccess

  deserializer.io.ctrl.rxMode := io.ctrl.rxMode
  deserializer.io.flushRegAccess := io.flushRegAccess
  deserializer.io.in <> io.rxIn

  io.err.packetLost := deserializer.io.ctrl.packetLost

  val parityErrReg = RegInit(false.B)
  val opcode = deserializer.io.out.bits(4, 0)
  val isPacket = deserializer.io.outPacketMode

  val parityErrors = SidebandParity.check(deserializer.io.out.bits)
  val cpError = parityErrors.cp
  val dpError = parityErrors.dp

  val parityError = (cpError || dpError) && isPacket
  val completedParityErrorEvent = deserializer.io.out.valid &&
    !deserializer.io.outInvalid && parityError
  val parityErrorEvent = completedParityErrorEvent ||
    deserializer.io.headerCpErrEvent
  val gatedDeserializerValid = Wire(Bool())
  gatedDeserializerValid := deserializer.io.out.valid && isPacket &&
    !parityError && !deserializer.io.outInvalid

  when(parityErrorEvent) {
    parityErrReg := true.B
  }

  // RAW words come only in RESET and SBINIT and are taken at once, so they need
  // no queue
  val rawValid = RegInit(false.B)
  val rawData = Reg(UInt(64.W))

  priorityQueue.io.enq.bits := deserializer.io.out.bits
  priorityQueue.io.enq.valid := gatedDeserializerValid

  // Full register stops the deserializer like a full queue. The deserializer
  // has room for two packets, and the remote can't be stopped.
  deserializer.io.out.ready := deserializer.io.outInvalid ||
    completedParityErrorEvent ||
    Mux(isPacket, priorityQueue.io.enq.ready, !rawValid)

  when(deserializer.io.out.fire && !isPacket) {
    rawValid := true.B
    rawData := deserializer.io.out.bits(63, 0)
  }.elsewhen(io.rxOut.ready) {
    rawValid := false.B
  }

  val queuedOpcode = priorityQueue.io.deq.bits(4, 0)
  val queuedRegAccess = SBM.isRegAccessRequest(queuedOpcode) ||
    SBM.isRegAccessComplete(queuedOpcode)
  val dropQueuedRegPacket = io.flushRegAccess && queuedRegAccess

  // RAW words go first, as they are taken at once. Packets go to a different
  // module, so the order doesn't matter.
  io.rxOut.valid := rawValid ||
    (priorityQueue.io.deq.valid && !dropQueuedRegPacket)
  io.rxOut.bits.data := Mux(rawValid, rawData, priorityQueue.io.deq.bits)
  io.rxOut.bits.isRaw := rawValid
  priorityQueue.io.deq.ready := dropQueuedRegPacket ||
    (io.rxOut.ready && !rawValid)

  val queueFullDrop = priorityQueue.io.enq.valid && !priorityQueue.io.enq.ready
  io.err.rxPriorityQueuesFull := queueFullDrop
  io.err.sbParityErr := parityErrReg
  io.err.sbParityErrEvent := parityErrorEvent

  block(Verification) {
    assert(
      !queueFullDrop || !SBM.isRegAccessComplete(opcode),
      "a register completion was dropped, although it needs no credit"
    )
  }
}

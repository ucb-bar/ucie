package edu.berkeley.cs.uciedigital.sideband

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.SidebandPriorityQueueDepths
import edu.berkeley.cs.uciedigital.utils.SkidBuffer

/** Adapter's sideband channel, between FDI and RDI.
  *
  *   - From FDI only register requests are accepted, from RDI only defined
  *     kinds of packet. All others are dropped and reported.
  *   - `rxArrived` shows each good packet from RDI before it enters a queue.
  *   - Flush drops the register accesses or messages that it names, wherever
  *     they wait.
  *   - `txHold` delays the next packet and the credit returns, but never cuts a
  *     packet.
  *
  * Only one request of the Protocol Layer is open at a time, so messages of the
  * remote never wait behind it. Each one needs a `requestDone`, or the next is
  * never served.
  */
class D2DSidebandChannel(
    sbMsgWidth: Int,
    fdiNcWidth: Int,
    rdiNcWidth: Int,
    numCredits: Int,
    queueDepths: SidebandPriorityQueueDepths
) extends Module {
  val io = IO(new Bundle {
    val flushRequesterRegAccess = Input(Bool())
    val flushCompleterRegAccess = Input(Bool())

    // Drops this layer's messages that wait to be sent
    val flushTxMessages = Input(Bool())

    val fdi = new Bundle {
      val in = Flipped(Valid(UInt(fdiNcWidth.W)))
      val out = Valid(UInt(fdiNcWidth.W))
      val txCreditReturn = Input(Bool())
      val rxCreditReturn = Output(Bool())
      val txHold = Input(Bool())

      // Completion of the Protocol Layer's request has been sent
      val requestDone = Input(Bool())
    }

    val layer = new Bundle {
      val in = Flipped(Decoupled(UInt(sbMsgWidth.W)))
      val out = Decoupled(UInt(sbMsgWidth.W))

      val outFromFdi = Output(Bool())
      val status = new Bundle {
        val sbParityErr = Output(Bool())
        val sbParityErrEvent = Output(Bool())
        val fdiRxQueuesFull = Output(Bool())
        val rdiRxQueuesFull = Output(Bool())
        val invalidRouteUpper = Output(Bool())
        val invalidRouteCurr = Output(Bool())
        val invalidRouteLower = Output(Bool())
      }
    }

    val rdi = new Bundle {
      val in = Flipped(Valid(UInt(rdiNcWidth.W)))
      val out = Valid(UInt(rdiNcWidth.W))
      val txPacketCommit = Valid(UInt(sbMsgWidth.W))
      val txPacketLeft = Valid(UInt(64.W))
      val txMessageNext = Valid(UInt(64.W))
      val txMessageDrop = Input(Bool())
      val txCreditReturn = Input(Bool())
      val txCreditAvailable = Output(Bool())
      val rxCreditReturn = Output(Bool())
      val txHold = Input(Bool())

      // Packet for the Adapter as it arrives, before the queues
      val rxArrived = Valid(UInt(sbMsgWidth.W))
    }
  })

  val layerId = LayerId.d2d
  val upperIds = Seq(0) // Protocol(0)
  val lowerIds = Seq(2) // LogPHY(2)

  val fdiIntfNode = Module(
    new SidebandInterfaceNode(
      sbMsgWidth,
      fdiNcWidth,
      numCredits,
      queueDepths,
      rxOnlySupported = true
    )
  )
  val switch = Module(
    new SidebandSwitch(
      layerId,
      upperIds,
      lowerIds,
      sbMsgWidth,
      routeRegAccessToCurrent = true,
      routeUpperRegRequestsToCurrent = true
    )
  )
  val rdiIntfNode = Module(
    new SidebandInterfaceNode(
      sbMsgWidth,
      rdiNcWidth,
      numCredits,
      queueDepths,
      rxOnlySupported = true
    )
  )

  // Register behind layer.out breaks the long receive path. The skid buffer
  // is bypassed when empty, so the transmit path stays combinational.
  val layerInBuffer = Module(new SkidBuffer(sbMsgWidth))
  val layerOutBuffer = Module(
    new Queue(
      new Bundle {
        val packet = UInt(sbMsgWidth.W)
        val fromFdi = Bool()
      },
      2
    )
  )

  io.layer.status.sbParityErr := rdiIntfNode.io.sbParityErr || fdiIntfNode.io.sbParityErr
  io.layer.status.sbParityErrEvent := rdiIntfNode.io.sbParityErrEvent ||
    fdiIntfNode.io.sbParityErrEvent

  // Separate codes in the error log, 011b for FDI and 100b for RDI
  io.layer.status.fdiRxQueuesFull := fdiIntfNode.io.rxPriorityQueuesFull
  io.layer.status.rdiRxQueuesFull := rdiIntfNode.io.rxPriorityQueuesFull

  // Packet of an undefined kind has no destination either
  io.layer.status.invalidRouteUpper := switch.io.err.invalidRouteUpper ||
    fdiIntfNode.io.rxRefused.get
  io.layer.status.invalidRouteCurr := switch.io.err.invalidRouteCurr
  io.layer.status.invalidRouteLower := switch.io.err.invalidRouteLower ||
    rdiIntfNode.io.rxRefused.get

  io.fdi.rxCreditReturn := fdiIntfNode.io.rxCreditReturn

  // pl_cfg, pl_cfg_vld and pl_cfg_crd hold until lp_clk_ack is high
  fdiIntfNode.io.txHold := io.fdi.txHold
  fdiIntfNode.io.txCreditReturn := io.fdi.txCreditReturn
  fdiIntfNode.io.flushRequesterRegAccess := false.B
  fdiIntfNode.io.flushCompleterRegAccess := false.B
  fdiIntfNode.io.flushTxMessages := false.B
  fdiIntfNode.io.txMessageDrop := false.B
  fdiIntfNode.io.urRegAccess := false.B
  fdiIntfNode.io.rxIn <> io.fdi.in
  fdiIntfNode.io.txOut <> io.fdi.out
  fdiIntfNode.io.txIn <> switch.io.upperLayer.to

  layerInBuffer.io.in <> io.layer.in

  // Completion with dstid[2] clear goes to the Protocol Layer and never
  // crosses the Link, so the flush for the remote's requests spares it
  val layerInOpcode = layerInBuffer.io.out.bits(4, 0)
  val flushLayerPacket = layerInBuffer.io.out.bits(58) && MuxCase(
    io.flushTxMessages,
    Seq(
      SBM.isRemoteRegAccessRequest(layerInOpcode) -> io.flushRequesterRegAccess,
      SBM.isRegAccessComplete(layerInOpcode) -> io.flushCompleterRegAccess
    )
  )
  switch.io.currLayer.from.valid := layerInBuffer.io.out.valid &&
    !flushLayerPacket
  switch.io.currLayer.from.bits := layerInBuffer.io.out.bits
  layerInBuffer.io.out.ready := flushLayerPacket ||
    switch.io.currLayer.from.ready
  layerOutBuffer.io.enq.valid := switch.io.currLayer.to.valid
  layerOutBuffer.io.enq.bits.packet := switch.io.currLayer.to.bits
  layerOutBuffer.io.enq.bits.fromFdi := switch.io.currLayer.toFromUpper
  switch.io.currLayer.to.ready := layerOutBuffer.io.enq.ready

  // Flush can be a pulse, but the test below sees only the first entry. So
  // the number of entries is stored and the test holds until they have left, or
  // an old completion could match on the next Link.
  val deqFiring = layerOutBuffer.io.deq.fire
  val queuedAfterThisCycle = Mux(
    deqFiring && layerOutBuffer.io.count =/= 0.U,
    layerOutBuffer.io.count - 1.U,
    layerOutBuffer.io.count
  )

  def flushCoveringQueued(level: Bool): Bool = {
    val pending = RegInit(0.U(layerOutBuffer.io.count.getWidth.W))
    when(level) {
      pending := queuedAfterThisCycle
    }.elsewhen(pending =/= 0.U && deqFiring) {
      pending := pending - 1.U
    }
    level || pending =/= 0.U
  }
  val flushCompleterActive = flushCoveringQueued(io.flushCompleterRegAccess)
  val flushRequesterActive = flushCoveringQueued(io.flushRequesterRegAccess)

  val layerOutPacket = layerOutBuffer.io.deq.bits.packet
  val flushLayerOutPacket =
    (!layerOutBuffer.io.deq.bits.fromFdi &&
      SBM.isRegAccessRequest(layerOutPacket(4, 0)) &&
      flushCompleterActive) ||
      (SBM.isRegAccessComplete(layerOutPacket(4, 0)) &&
        flushRequesterActive)
  io.layer.out.valid := layerOutBuffer.io.deq.valid && !flushLayerOutPacket
  io.layer.out.bits := layerOutPacket
  io.layer.outFromFdi := layerOutBuffer.io.deq.bits.fromFdi
  layerOutBuffer.io.deq.ready := flushLayerOutPacket || io.layer.out.ready

  // Next request of the Protocol Layer waits in FDI's queue until the last
  // one has its completion. A message of the remote would otherwise wait behind
  // it.
  val fdiOut = fdiIntfNode.io.rxOut
  val fdiRequestOpen = RegInit(false.B)
  val fdiHeld = fdiRequestOpen && SBM.isRegAccessRequest(fdiOut.bits(4, 0))
  switch.io.upperLayer.from.valid := fdiOut.valid && !fdiHeld
  switch.io.upperLayer.from.bits := fdiOut.bits
  fdiOut.ready := switch.io.upperLayer.from.ready && !fdiHeld
  when(io.fdi.requestDone) {
    fdiRequestOpen := false.B
  }.elsewhen(fdiOut.fire && switch.io.upperLayer.requestToCurr) {
    fdiRequestOpen := true.B
  }
  switch.io.lowerLayer.from <> rdiIntfNode.io.rxOut

  io.rdi.rxCreditReturn := rdiIntfNode.io.rxCreditReturn
  io.rdi.txPacketCommit := rdiIntfNode.io.txPacketCommit
  io.rdi.txPacketLeft := rdiIntfNode.io.txPacketLeft
  io.rdi.txMessageNext := rdiIntfNode.io.txMessageNext
  rdiIntfNode.io.txMessageDrop := io.rdi.txMessageDrop
  io.rdi.txCreditAvailable := rdiIntfNode.io.txCreditAvailable

  // Switch drops messages from an undefined sender or for another layer, so
  // they must not show here. The mailbox checks completions itself, by their
  // tag.
  val arrivedPacket = rdiIntfNode.io.rxArrived.bits
  val arrivedForUs =
    arrivedPacket(58, 56) === Cat(1.U(1.W), layerId.U(2.W)) &&
      !SidebandSwitch.undefinedRemote(arrivedPacket)
  io.rdi.rxArrived.valid := rdiIntfNode.io.rxArrived.valid &&
    (arrivedForUs || !SBM.isReqRespMessage(arrivedPacket(4, 0)))
  io.rdi.rxArrived.bits := arrivedPacket

  // lp_cfg, lp_cfg_vld and lp_cfg_crd hold until pl_wake_ack is high
  rdiIntfNode.io.txHold := io.rdi.txHold
  rdiIntfNode.io.txCreditReturn := io.rdi.txCreditReturn
  rdiIntfNode.io.flushRequesterRegAccess := io.flushRequesterRegAccess
  rdiIntfNode.io.flushCompleterRegAccess := io.flushCompleterRegAccess
  rdiIntfNode.io.flushTxMessages := io.flushTxMessages
  rdiIntfNode.io.urRegAccess := false.B
  rdiIntfNode.io.rxIn <> io.rdi.in
  rdiIntfNode.io.txOut <> io.rdi.out
  rdiIntfNode.io.txIn <> switch.io.lowerLayer.to
}

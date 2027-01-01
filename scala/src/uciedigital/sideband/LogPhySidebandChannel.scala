package edu.berkeley.cs.uciedigital.sideband

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.SidebandPriorityQueueDepths
import edu.berkeley.cs.uciedigital.utils.SkidBuffer

/** Physical Layer's sideband channel, between RDI and the link.
  *
  *   - While the remote can't be reached, register requests of the Adapter are
  *     answered with UR and its messages are dropped. Both return their credit.
  *   - Register requests of the remote always go to the Adapter, which has the
  *     registers.
  *   - `linkReset` resets only the link's side, as the credits on RDI continue
  *     through a training.
  *
  * `layer.out` has to be taken in time. The remote can't be stopped, so a word
  * is lost if the buffers are full. `activity` requests the clocks before
  * pl_cfg_vld rises, and `txHold` has to stay high until they run, or the
  * Adapter misses the start of a packet.
  */
class LogPhySidebandChannel(
    sbMsgWidth: Int,
    sbLinkWidth: Int,
    rdiNcWidth: Int,
    numCredits: Int,
    remoteResetCycles: Int,
    queueDepths: SidebandPriorityQueueDepths
) extends Module {
  val io = IO(new Bundle {
    val linkReset = Input(Bool())
    val urRegAccess = Input(Bool())

    val rdi = new Bundle {
      val in = Flipped(Valid(UInt(rdiNcWidth.W)))
      val out = Valid(UInt(rdiNcWidth.W))
      val txCreditReturn = Input(Bool())
      val rxCreditReturn = Output(Bool())
      val activity = Output(Bool())
      val txHold = Input(Bool())
    }

    val layer = new Bundle {
      val in = Flipped(Decoupled(UInt(sbMsgWidth.W)))
      val out = Decoupled(new SbLinkRxWord(sbMsgWidth))

      // Pulse once the last bit of a word from `in` has left the die. The
      // words leave in order, with packets of the upper layers between them.
      val txLeft = Output(Bool())
      val status = new Bundle {
        val sbParityErr = Output(Bool())
        val sbParityErrEvent = Output(Bool())
        val rxPriorityQueuesFull = Output(Bool())
        val packetLost = Output(Bool())
        val invalidRouteUpper = Output(Bool())
        val invalidRouteCurr = Output(Bool())
        val invalidRouteLower = Output(Bool())
      }
    }

    val link = new Bundle {
      val in = new SidebandRxPins(sbLinkWidth)
      val out = new SidebandTxPins(sbLinkWidth)
      val ctrl = new Bundle {
        val txMode = Input(SBRxTxMode())
        val rxMode = Input(SBRxTxMode())
        val freezeAcceptingPackets = Input(Bool())
        val allPacketsSent = Output(Bool())
        val txIdle = Output(Bool())
      }
    }
  })

  val layerId = LayerId.logPhy
  val upperIds = Seq(0, 1) // Protocol(0) and D2D(1)
  val lowerIds = Seq()

  val rdiIntfNode = Module(
    new SidebandInterfaceNode(
      sbMsgWidth,
      rdiNcWidth,
      numCredits,
      queueDepths,
      refuseLocalRegAccess = true
    )
  )
  val switch = Module(
    new SidebandSwitch(
      layerId,
      upperIds,
      lowerIds,
      sbMsgWidth,
      routeRemoteRegRequestsToUpper = true
    )
  )

  // RESET of the LTSM resets only the link's side, as RDI's credits are reset
  // only with this domain. Synchronous, so that the forwarded clock ends with a
  // complete UI. In the clock before it acts, the link can only report a fault
  // that was already there.
  val linkSideReset = reset.asBool || io.linkReset

  val linkNode = withReset(linkSideReset) {
    Module(
      new SidebandLinkNode(
        sbMsgWidth,
        sbLinkWidth,
        remoteResetCycles,
        queueDepths
      )
    )
  }

  // Register behind layer.out breaks the long receive path. The skid buffer
  // is bypassed when empty, so the transmit path stays combinational.
  val layerInBuffer = Module(new SkidBuffer(sbMsgWidth))
  val layerOutBuffer = Module(new Queue(new SbLinkRxWord(sbMsgWidth), 2))

  io.layer.status.sbParityErr := rdiIntfNode.io.sbParityErr || linkNode.io.err.sbParityErr
  io.layer.status.sbParityErrEvent := rdiIntfNode.io.sbParityErrEvent ||
    linkNode.io.err.sbParityErrEvent
  io.layer.status.rxPriorityQueuesFull := rdiIntfNode.io.rxPriorityQueuesFull ||
    linkNode.io.err.rxPriorityQueuesFull
  io.layer.status.packetLost := linkNode.io.err.packetLost
  io.layer.status.invalidRouteUpper := switch.io.err.invalidRouteUpper
  io.layer.status.invalidRouteCurr := switch.io.err.invalidRouteCurr
  io.layer.status.invalidRouteLower := switch.io.err.invalidRouteLower

  io.rdi.rxCreditReturn := rdiIntfNode.io.rxCreditReturn

  // Includes a packet that still waits, as the clock request comes before
  // pl_cfg_vld. A packet that arrives also needs the clocks.
  io.rdi.activity := io.rdi.in.valid || rdiIntfNode.io.txPending

  rdiIntfNode.io.txHold := io.rdi.txHold
  rdiIntfNode.io.txCreditReturn := io.rdi.txCreditReturn

  // PHY must not drop a register access. While the remote can't be reached,
  // it answers the Adapter itself.
  rdiIntfNode.io.flushRequesterRegAccess := false.B
  rdiIntfNode.io.flushCompleterRegAccess := false.B
  rdiIntfNode.io.flushTxMessages := false.B
  rdiIntfNode.io.txMessageDrop := false.B
  rdiIntfNode.io.urRegAccess := io.urRegAccess
  rdiIntfNode.io.rxIn <> io.rdi.in
  rdiIntfNode.io.txOut <> io.rdi.out
  rdiIntfNode.io.txIn <> switch.io.upperLayer.to

  // In RESET and SBINIT a message left from the last Link would go into the
  // clock pattern of SBINIT, and means nothing to a remote that starts again.
  // Dropped here, so that the node still returns its credit.
  val fromAdapter = rdiIntfNode.io.rxOut.bits
  val dropMessage = io.urRegAccess && fromAdapter(58) &&
    SBM.isReqRespMessage(fromAdapter(4, 0))
  switch.io.upperLayer.from.valid := rdiIntfNode.io.rxOut.valid && !dropMessage
  switch.io.upperLayer.from.bits := fromAdapter
  rdiIntfNode.io.rxOut.ready := switch.io.upperLayer.from.ready || dropMessage

  layerInBuffer.io.in <> io.layer.in
  switch.io.currLayer.from <> layerInBuffer.io.out

  // Each word carries the mode in which it was received, so a mode change can't
  // send a queued word the wrong way
  val rxIsRaw = linkNode.io.rxOut.valid && linkNode.io.rxOut.bits.isRaw

  // RAW word has no header, so it bypasses the switch
  switch.io.lowerLayer.from.valid := linkNode.io.rxOut.valid && !rxIsRaw
  switch.io.lowerLayer.from.bits := linkNode.io.rxOut.bits.data

  layerOutBuffer.io.enq.valid := Mux(
    rxIsRaw,
    linkNode.io.rxOut.valid,
    switch.io.currLayer.to.valid
  )
  layerOutBuffer.io.enq.bits.data := Mux(
    rxIsRaw,
    linkNode.io.rxOut.bits.data,
    switch.io.currLayer.to.bits
  )

  layerOutBuffer.io.enq.bits.isRaw := rxIsRaw

  switch.io.currLayer.to.ready := layerOutBuffer.io.enq.ready && !rxIsRaw
  linkNode.io.rxOut.ready := Mux(
    rxIsRaw,
    layerOutBuffer.io.enq.ready,
    switch.io.lowerLayer.from.ready
  )
  io.layer.out <> layerOutBuffer.io.deq

  io.link.out <> linkNode.io.txOut
  io.link.ctrl.allPacketsSent := linkNode.io.ctrl.allPacketsSent
  io.link.ctrl.txIdle := linkNode.io.ctrl.txIdle
  io.layer.txLeft := linkNode.io.ctrl.phyTxLeft

  linkNode.io.txIn <> switch.io.lowerLayer.to
  linkNode.io.rxIn <> io.link.in
  linkNode.io.ctrl.txMode := io.link.ctrl.txMode
  linkNode.io.ctrl.rxMode := io.link.ctrl.rxMode

  // Freezes only once the path ahead is empty, so a queued word is still sent
  linkNode.io.ctrl.freezeAcceptingPackets :=
    io.link.ctrl.freezeAcceptingPackets && !layerInBuffer.io.out.valid

  // PHY must not drop register packets on their way to the link
  linkNode.io.flushRegAccess := false.B
}

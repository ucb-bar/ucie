package edu.berkeley.cs.uciedigital.protocollayer

import chisel3._
import edu.berkeley.cs.uciedigital.config.{
  FdiParams,
  SidebandParams,
  SidebandPriorityQueueDepths
}
import edu.berkeley.cs.uciedigital.fdi._
import edu.berkeley.cs.uciedigital.sideband._
import edu.berkeley.cs.uciedigital.utils._

/** Protocol Layer between the chip and FDI, for the Streaming protocol.
  *
  *   - Word to send leaves the chip in the cycle in which FDI takes it, and
  *     none is stored. The chip's valid must not wait for ready.
  *   - Received word reaches the chip in the cycle in which it arrives, and the
  *     chip can't stall it. One with pl_error is dropped and reported. With a
  *     flit format the chip also gets a verdict on each flit, see
  *     docs/flit_formats.md.
  *   - Active is requested once the Link is trained and in a Retrain.
  *     LinkReset, Disabled and LinkError end only on the chip's request. L1 and
  *     L2 are never requested.
  *
  * Transmit words run on txDivClk, received words on rxDivClk and everything
  * else on the control clock. rxDivClk may stop. Without txDivClk a waiting
  * word never leaves, and a stall never gets its lp_stallack.
  */
class ProtocolLayer(
    val fdiParams: FdiParams,
    val sbParams: SidebandParams,
    val queueDepths: SidebandPriorityQueueDepths,
    val separateDivClocks: Boolean
) extends Module {
  val io = IO(new ProtocolLayerIO(fdiParams))

  // With one clock the crossings are wires. Otherwise the resets are
  // asynchronous, to reach a domain whose clock is parked.
  val bypass = !separateDivClocks

  val txClock = if (separateDivClocks) io.clkRst.txDivClk else clock
  val txReset: Reset =
    if (separateDivClocks) io.clkRst.txDivRst.asAsyncReset else reset
  val rxClock = if (separateDivClocks) io.clkRst.rxDivClk else clock
  val rxReset: Reset =
    if (separateDivClocks) io.clkRst.rxDivRst.asAsyncReset else reset

  val stateController = Module(new ProtocolStateController())
  val sidebandChannel = Module(
    new ProtocolSidebandChannel(
      sbMsgWidth = sbParams.sbNodeMsgWidth,
      fdiNcWidth = fdiParams.ncWidth,
      numCredits = sbParams.maxCrd,
      queueDepths = queueDepths
    )
  )

  stateController.io.ctrl <> io.ctrl
  stateController.io.fdi.plStateSts := io.fdi.plStateSts
  stateController.io.fdi.plInbandPres := io.fdi.plInbandPres
  stateController.io.fdi.plRxActiveReq := io.fdi.plRxActiveReq
  stateController.io.fdi.plProtocol := io.fdi.plProtocol
  stateController.io.fdi.plProtocolFlitFmt := io.fdi.plProtocolFlitFmt
  stateController.io.fdi.plProtocolVld := io.fdi.plProtocolVld
  stateController.io.fdi.plClkReq := io.fdi.plClkReq
  stateController.io.fdi.plWakeAck := io.fdi.plWakeAck
  stateController.io.fdi.plPhyInRecenter := io.fdi.plPhyInRecenter
  stateController.io.fdi.plPhyInL1 := io.fdi.plPhyInL1
  stateController.io.fdi.plPhyInL2 := io.fdi.plPhyInL2
  stateController.io.fdi.plSpeedmode := io.fdi.plSpeedmode
  stateController.io.fdi.plMaxSpeedmode := io.fdi.plMaxSpeedmode
  stateController.io.fdi.plLnkCfg := io.fdi.plLnkCfg
  stateController.io.fdi.plCError := io.fdi.plCError
  stateController.io.fdi.plNfError := io.fdi.plNfError
  stateController.io.fdi.plTrainError := io.fdi.plTrainError

  // Only completions may arrive here. Any other packet ends the Link, like a
  // parity error.
  stateController.io.sidebandFatalEvent :=
    sidebandChannel.io.layer.status.sbParityErrEvent ||
      sidebandChannel.io.layer.status.rxRefused

  io.fdi.lpStateReq := stateController.io.fdi.lpStateReq
  io.fdi.lpLinkError := stateController.io.fdi.lpLinkError
  io.fdi.lpWakeReq := stateController.io.fdi.lpWakeReq
  io.fdi.lpClkAck := stateController.io.fdi.lpClkAck
  io.fdi.lpRxActiveSts := stateController.io.fdi.lpRxActiveSts

  // Settled levels, so the control clock knows when the transmit side follows
  val txAllowed = Module(new SettledLevel(bypass = bypass))
  txAllowed.io.desired := stateController.io.txAllowed
  txAllowed.io.dstClock := txClock
  txAllowed.io.dstReset := txReset.asBool
  val stallBlock = Module(new SettledLevel(bypass = bypass))
  stallBlock.io.dstClock := txClock
  stallBlock.io.dstReset := txReset.asBool

  // FDI hasn't taken the last word yet, so a stall keeps offering it
  val presented = withClockAndReset(txClock, txReset) {
    RegNext(io.fdi.lpValid && !io.fdi.plTrdy, false.B)
  }

  // Stall is set and no word is offered. A flop, for the clock crossing.
  val quiescedTx = withClockAndReset(txClock, txReset) {
    RegNext(stallBlock.io.out && !io.fdi.lpValid, false.B)
  }
  val quiescedSync = Sync3(quiescedTx, bypass = bypass)

  // New stall waits until the last one is released, or the old `quiescedTx`
  // would acknowledge it. After Active the release also waits until txLclk has
  // seen `txAllowed` low.
  val teardownHold = !stateController.io.txAllowed &&
    !(txAllowed.io.settled && !txAllowed.io.cmd)
  stallBlock.io.desired := Mux(
    stallBlock.io.cmd,
    io.fdi.plStallReq || teardownHold,
    io.fdi.plStallReq && !quiescedSync
  )

  // Rises once the transmit side has stopped, and falls with the request. A
  // later word of the chip doesn't matter.
  val lpStallAck = stallBlock.io.cmd && quiescedSync
  io.fdi.lpStallAck := lpStallAck
  stateController.io.lpStallAck := lpStallAck

  // Chip holds a word until it is taken. The end of Active withdraws it.
  io.fdi.lpValid := io.mainbandTx.valid && txAllowed.io.out &&
    !(stallBlock.io.out && !presented)
  io.fdi.lpIrdy := io.fdi.lpValid

  // FDI is 0 after reset, and the chip may drive data before valid. Gating with
  // lp_valid instead would add its late logic to every data bit.
  val outOfReset = withClockAndReset(txClock, txReset) {
    RegNext(true.B, false.B)
  }
  io.fdi.lpData := Mux(outOfReset, io.mainbandTx.bits.data, 0.U)
  io.mainbandTx.ready := io.fdi.lpValid && io.fdi.plTrdy

  // Only Stack 0 Streaming exists
  io.fdi.lpStream := StreamId.stack0Streaming

  // Wire with a gate, as FDI can't stall received words. It opens without a
  // clock edge, as a parked rxLclk may bring a word with its first one. This
  // needs a false path, and no word is due then.
  val rxClose =
    if (bypass) stateController.io.rxClose
    else RegNext(stateController.io.rxClose, false.B)
  val rxCloseSync = withClockAndReset(rxClock, rxReset) {
    Sync3(rxClose, bypass = bypass)
  }
  val rxShut = rxClose && rxCloseSync

  // With a flit format the verdict covers errors, and a missing word would
  // shift the flit
  def rxError =
    if (fdiParams.flits)
      io.fdi.plError && FDIFlitFormat.rawFormat ===
        stateController.io.status.negotiatedFlitFormat
    else io.fdi.plError
  io.mainbandRx.valid := io.fdi.plValid && !rxError && !rxShut
  io.mainbandRxFlit.zip(io.fdi.plFlit).foreach { case (user, pin) =>
    user := pin
  }
  io.mainbandRx.bits.data := io.fdi.plData

  // Report must not wait for a parked rxLclk. Two errors close together
  // count as one, which is enough for a log.
  val plErrorCrossing = Module(new EventCrossing(bypass))
  plErrorCrossing.io.srcClock := rxClock
  plErrorCrossing.io.srcReset := rxReset.asBool
  plErrorCrossing.io.event := io.fdi.plError
  stateController.io.plErrorSeen := plErrorCrossing.io.report

  sidebandChannel.io.fdi.in.bits := io.fdi.plCfg
  sidebandChannel.io.fdi.in.valid := io.fdi.plCfgVld
  sidebandChannel.io.fdi.txCreditReturn := io.fdi.plCfgCrd
  sidebandChannel.io.fdi.txHold := !io.fdi.plWakeAck
  io.fdi.lpCfg := sidebandChannel.io.fdi.out.bits
  io.fdi.lpCfgVld := sidebandChannel.io.fdi.out.valid
  io.fdi.lpCfgCrd := sidebandChannel.io.fdi.rxCreditReturn

  sidebandChannel.io.layer.in.bits := 0.U
  sidebandChannel.io.layer.in.valid := false.B
  sidebandChannel.io.layer.out.ready := true.B

  io.status.linkState := stateController.io.status.linkState
  io.status.negotiatedProtocolValid :=
    stateController.io.status.negotiatedProtocolValid
  io.status.negotiatedProtocol := stateController.io.status.negotiatedProtocol
  io.status.negotiatedFlitFormat :=
    stateController.io.status.negotiatedFlitFormat
  io.status.stalled := stateController.io.status.stalled
  io.status.phyInRecenter := stateController.io.status.phyInRecenter
  io.status.phyInL1 := stateController.io.status.phyInL1
  io.status.phyInL2 := stateController.io.status.phyInL2
  io.status.speedmode := stateController.io.status.speedmode
  io.status.maxSpeedmode := stateController.io.status.maxSpeedmode
  io.status.lnkCfg := stateController.io.status.lnkCfg
  io.status.errCorrectable := stateController.io.status.errCorrectable
  io.status.errUncorrectable := stateController.io.status.errUncorrectable
  io.status.fdiNonFatalError := stateController.io.status.fdiNonFatalError
  io.status.fdiFatalError := stateController.io.status.fdiFatalError
}

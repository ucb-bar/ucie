package edu.berkeley.cs.uciedigital.sideband

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.SidebandPriorityQueueDepths
import edu.berkeley.cs.uciedigital.utils.SkidBuffer

/** Protocol Layer's sideband channel on FDI. The Adapter may only send
  * completions. Any other packet is dropped and shows on `rxRefused` or as a
  * parity error. No credit is ever returned, as completions don't use one.
  * `txHold` delays the next packet, as lp_cfg may only change while pl_wake_ack
  * is high.
  */
class ProtocolSidebandChannel(
    sbMsgWidth: Int,
    fdiNcWidth: Int,
    numCredits: Int,
    queueDepths: SidebandPriorityQueueDepths
) extends Module {
  val io = IO(new Bundle {
    val layer = new Bundle {
      val in = Flipped(Decoupled(UInt(sbMsgWidth.W)))
      val out = Decoupled(UInt(sbMsgWidth.W))
      val status = new Bundle {
        val sbParityErr = Output(Bool())
        val sbParityErrEvent = Output(Bool())
        val rxPriorityQueuesFull = Output(Bool())
        val invalidRouteUpper = Output(Bool())
        val invalidRouteCurr = Output(Bool())
        val rxRefused = Output(Bool())
      }
    }

    val fdi = new Bundle {
      val in = Flipped(Valid(UInt(fdiNcWidth.W)))
      val out = Valid(UInt(fdiNcWidth.W))
      val txCreditReturn = Input(Bool())
      val rxCreditReturn = Output(Bool())
      val txHold = Input(Bool())
    }
  })

  val layerId = LayerId.protocol
  val upperIds = Seq()
  val lowerIds = Seq(1, 2) // D2D(1), LogPHY(2)

  val switch = Module(
    new SidebandSwitch(
      layerId,
      upperIds,
      lowerIds,
      sbMsgWidth,
      onlyCompletionsFromLower = true
    )
  )
  val fdiIntfNode = Module(
    new SidebandInterfaceNode(
      sbMsgWidth,
      fdiNcWidth,
      numCredits,
      queueDepths,
      rxOnlyCompletions = true
    )
  )
  val layerInBuffer = Module(new SkidBuffer(sbMsgWidth))
  val layerOutBuffer = Module(new SkidBuffer(sbMsgWidth))

  io.layer.status.sbParityErr := fdiIntfNode.io.sbParityErr
  io.layer.status.sbParityErrEvent := fdiIntfNode.io.sbParityErrEvent
  io.layer.status.rxPriorityQueuesFull := fdiIntfNode.io.rxPriorityQueuesFull
  io.layer.status.invalidRouteUpper := switch.io.err.invalidRouteUpper
  io.layer.status.invalidRouteCurr := switch.io.err.invalidRouteCurr
  io.layer.status.rxRefused := fdiIntfNode.io.rxRefused.get

  // Completions don't use a credit. A damaged header can look like a request,
  // and must not return one either.
  io.fdi.rxCreditReturn := false.B

  // lp_cfg, lp_cfg_vld and lp_cfg_crd hold until pl_wake_ack is high
  fdiIntfNode.io.txHold := io.fdi.txHold
  fdiIntfNode.io.txCreditReturn := io.fdi.txCreditReturn
  fdiIntfNode.io.flushRequesterRegAccess := false.B
  fdiIntfNode.io.flushCompleterRegAccess := false.B
  fdiIntfNode.io.flushTxMessages := false.B
  fdiIntfNode.io.txMessageDrop := false.B
  fdiIntfNode.io.urRegAccess := false.B
  fdiIntfNode.io.rxIn <> io.fdi.in
  fdiIntfNode.io.txOut <> io.fdi.out
  fdiIntfNode.io.txIn <> switch.io.lowerLayer.to

  layerInBuffer.io.in <> io.layer.in
  switch.io.currLayer.from <> layerInBuffer.io.out
  switch.io.currLayer.to <> layerOutBuffer.io.in
  io.layer.out <> layerOutBuffer.io.out
  switch.io.lowerLayer.from <> fdiIntfNode.io.rxOut
  switch.io.upperLayer.from.valid := false.B
  switch.io.upperLayer.from.bits := 0.U
  switch.io.upperLayer.to.ready := true.B
}

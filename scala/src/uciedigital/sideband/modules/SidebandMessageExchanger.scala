package edu.berkeley.cs.uciedigital.sideband

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.SidebandParams
import edu.berkeley.cs.uciedigital.sideband._

/** Sends one sideband message and waits for one from the remote, in either
  * order.
  *
  *   - `req` has to stay high until the message is sent, or it may never leave.
  *   - `exchDone` is high from the end of both until `clear`.
  *   - Reply is valid for one cycle and has to be read then.
  *   - Only the expected message is taken from the sideband. All others stay
  *     for other modules.
  *
  * Parameters remove the ports for the reply and for the two halves of the
  * exchange where they aren't used.
  */
class SidebandMessageExchanger(
    sbParams: SidebandParams,
    readsReply: Boolean = true,
    readsSent: Boolean = true,
    readsReceived: Boolean = true
) extends Module {
  val io = IO(new Bundle {
    val req = Flipped(Valid(UInt(sbParams.sbNodeMsgWidth.W)))
    val rxRefBitPattern =
      Flipped(Valid(MixedVec(UInt(5.W), UInt(8.W), UInt(8.W))))
    val resp =
      Option.when(readsReply)(Valid(UInt(sbParams.sbNodeMsgWidth.W)))
    val msgSent = Option.when(readsSent)(Output(Bool()))
    val msgReceived = Option.when(readsReceived)(Output(Bool()))
    val exchDone = Output(Bool())
    val clear = Input(Bool())
    val sbLaneIo = new SidebandLaneIO(sbParams)
  })

  // Reply is valid for one cycle. The other two stay high until `clear`.
  def reply: Valid[UInt] = io.resp.get
  def sent: Bool = io.msgSent.get
  def received: Bool = io.msgReceived.get

  val msgSent = RegInit(false.B)
  val msgReceived = RegInit(false.B)

  io.resp.foreach { resp =>
    resp.bits := io.sbLaneIo.rx.bits.data
    resp.valid := false.B
  }

  io.sbLaneIo.tx.valid := !msgSent && io.req.valid
  io.sbLaneIo.tx.bits.data := io.req.bits
  io.sbLaneIo.rx.ready := false.B

  when((!msgSent && io.req.valid) && io.sbLaneIo.tx.ready) {
    msgSent := true.B
  }

  when(
    !msgReceived && io.sbLaneIo.rx.valid && io.rxRefBitPattern.valid &&
      SBMsgCompare(io.sbLaneIo.rx.bits.data, io.rxRefBitPattern.bits)
  ) {
    io.sbLaneIo.rx.ready := true.B
    msgReceived := true.B

    // Long path from sbLaneIo.rx.bits.data. If it fails timing, register the
    // reference first.
    io.resp.foreach(_.valid := true.B)
  }

  when(io.clear) {
    msgSent := false.B
    msgReceived := false.B
  }

  io.msgSent.foreach(_ := msgSent)
  io.msgReceived.foreach(_ := msgReceived)

  io.exchDone := msgSent && msgReceived
}

/** Default inputs for an exchanger that isn't in use. */
object SidebandMessageExchanger {
  // State that uses the exchanger overrides these. The reference takes its
  // widths from the port, so they always match.
  def tieOff(x: SidebandMessageExchanger): Unit = {
    x.io.req.valid := false.B
    x.io.req.bits := 0.U
    x.io.rxRefBitPattern.valid := false.B
    x.io.rxRefBitPattern.bits := 0.U.asTypeOf(
      chiselTypeOf(x.io.rxRefBitPattern.bits)
    )
  }
}

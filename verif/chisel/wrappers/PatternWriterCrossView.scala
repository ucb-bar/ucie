package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.AfeParams
import edu.berkeley.cs.uciedigital.logphy.{
  PatternModeSetup,
  PatternSelect,
  PatternWriterCrossDevice,
  PatternWriterCrossHost
}

/** Both halves of the writer's crossing, the host on `clk` and the device on
  * `tx_clk`. The checker drives the writer's side.
  */
class PatternWriterCrossView(afe: AfeParams) extends RawModule {
  override def desiredName = "PatternWriterCrossView"

  val clk = IO(Input(Clock()))
  val tx_clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // Control side
  val req_valid = IO(Input(Bool()))
  val req_ready = IO(Output(Bool()))
  val req_type = IO(Input(UInt(2.W)))
  val req_mode = IO(Input(UInt((new PatternModeSetup).getWidth.W)))
  val complete = IO(Output(Bool()))
  val ltsm_in_reset = IO(Input(Bool()))
  val stopping = IO(Output(Bool()))
  val sending = IO(Output(Bool()))

  // Writer's side
  val tx_start = IO(Output(Bool()))
  val tx_type = IO(Output(UInt(2.W)))
  val tx_mode = IO(Output(UInt((new PatternModeSetup).getWidth.W)))
  val tx_ready = IO(Input(Bool()))
  val tx_complete = IO(Input(Bool()))
  val tx_stop = IO(Output(Bool()))
  val tx_word_out = IO(Input(Bool()))
  val words_in_phy = IO(Input(UInt(AfeParams.wordsInPhyWidth.W)))

  val host = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new PatternWriterCrossHost)
  }
  val device = withClockAndReset(tx_clk, rst.asAsyncReset) {
    Module(new PatternWriterCrossDevice)
  }
  device.io.wordsInPhy := words_in_phy
  device.io.cross <> host.io.cross

  // Crossing's toggles, type and stop, for the host's rules on them, which
  // the TX domain assumes
  val cross_arm = IO(Output(Bool()))
  val cross_type = IO(Output(UInt(2.W)))
  val cross_mode = IO(Output(UInt((new PatternModeSetup).getWidth.W)))
  val cross_complete = IO(Output(Bool()))
  val cross_ack = IO(Output(Bool()))
  val cross_stop = IO(Output(Bool()))
  val cross_stopped = IO(Output(Bool()))
  val cross_sending = IO(Output(Bool()))
  cross_arm := host.io.cross.armToggle
  cross_type := host.io.cross.reqBits.patternType.asUInt
  cross_mode := host.io.cross.reqBits.mode.asUInt
  cross_complete := device.io.cross.completeToggle
  cross_ack := host.io.cross.completeAckToggle
  cross_stop := host.io.cross.stop
  cross_stopped := device.io.cross.stopped
  host.io.ltsmInReset := ltsm_in_reset
  cross_sending := device.io.cross.sending
  stopping := host.io.stopping
  sending := host.io.sending

  host.io.engine.req.valid := req_valid
  req_ready := host.io.engine.req.ready
  host.io.engine.req.bits.patternType := PatternSelect(req_type)
  host.io.engine.req.bits.mode := req_mode.asTypeOf(new PatternModeSetup)
  complete := host.io.engine.resp.complete

  tx_start := device.io.engine.req.valid
  tx_type := device.io.engine.req.bits.patternType.asUInt
  tx_mode := device.io.engine.req.bits.mode.asUInt
  device.io.engine.req.ready := tx_ready
  device.io.engine.resp.complete := tx_complete
  tx_stop := device.io.stop
  device.io.wordOut := tx_word_out
}

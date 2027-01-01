package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.sideband.{
  SBRxTxMode,
  SidebandLinkDeserializer
}

/** Deserializer of the sideband link, with a remote on its own clock. The two
  * dies leave reset at different times, so the remote's wire has no reset and
  * ours can end at any point of what the remote sends.
  */
class SidebandLinkDeserializerView(remoteResetCycles: Int) extends RawModule {
  override def desiredName = "SidebandLinkDeserializerView"

  val clk = IO(Input(Clock()))
  val rx_clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // Next UI from the remote. Its strobe is rx_clk gated by rx_en, so it
  // rises with the data and falls in the middle of the UI, where we sample.
  val rx_en_in = IO(Input(Bool()))
  val rx_data_in = IO(Input(Bool()))
  val rx_en = IO(Output(Bool()))
  val rx_data = IO(Output(Bool()))

  // Controls are flops on clk, as in LogicalPhy. The mode has no reset, so
  // a run can start in either one.
  val rx_packet_in = IO(Input(Bool()))
  val flush_in = IO(Input(Bool()))
  val rx_packet = IO(Output(Bool()))
  val flush = IO(Output(Bool()))

  val rx_valid = IO(Output(Bool()))
  val rx_ready = IO(Input(Bool()))
  val rx_bits = IO(Output(UInt(128.W)))
  val rx_invalid = IO(Output(Bool()))
  val rx_out_packet = IO(Output(Bool()))
  val rx_cp_err = IO(Output(Bool()))
  val rx_packet_lost = IO(Output(Bool()))

  // Selects the word that the checker follows
  val pick = IO(Input(Bool()))

  withClock(rx_clk) {
    rx_en := RegNext(rx_en_in)
    rx_data := RegNext(rx_data_in)
  }

  val des = withClockAndReset(clk, rst.asAsyncReset) {
    rx_packet := RegNext(rx_packet_in)
    flush := RegNext(flush_in, false.B)
    Module(new SidebandLinkDeserializer(1, 128, remoteResetCycles))
  }
  des.io.in.bits := rx_data
  des.io.in.fwClock := (rx_clk.asBool && rx_en).asUInt
  des.io.ctrl.rxMode := Mux(rx_packet, SBRxTxMode.PACKET, SBRxTxMode.RAW)
  des.io.flushRegAccess := flush
  rx_valid := des.io.out.valid
  des.io.out.ready := rx_ready
  rx_bits := des.io.out.bits
  rx_invalid := des.io.outInvalid
  rx_out_packet := des.io.outPacketMode
  rx_cp_err := des.io.headerCpErrEvent
  rx_packet_lost := des.io.ctrl.packetLost
}

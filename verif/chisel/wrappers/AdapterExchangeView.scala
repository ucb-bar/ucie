package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.{SidebandParams, UcieTiming}
import edu.berkeley.cs.uciedigital.d2dadapter._
import edu.berkeley.cs.uciedigital.regs.UciePackageType

/** Part of the Adapter that exchanges the capabilities and settles on a flit
  * format, with every pin free. The rate decides whether Retry is needed, as in
  * the Adapter, for both package types.
  */
class AdapterExchangeView(sbParams: SidebandParams, flits: FlitParams)
    extends RawModule {
  override def desiredName = "AdapterExchangeView"

  private val packet = sbParams.sbNodeMsgWidth

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val timeout_cycles = IO(Input(UInt(UcieTiming.timerWidth.W)))
  val rdi_inband_pres = IO(Input(Bool()))
  val rdi_active = IO(Input(Bool()))
  val rdi_up = IO(Input(Bool()))
  val fdi_clocks_on = IO(Input(Bool()))
  val fdi_active = IO(Input(Bool()))
  val to_active = IO(Input(Bool()))
  val restart = IO(Input(Bool()))
  val goes_down = IO(Input(Bool()))
  val remote_down = IO(Input(Bool()))
  val speed = IO(Input(UInt(3.W)))
  val advanced_package = IO(Input(Bool()))

  val own_caps = IO(Input(UInt(64.W)))
  val rx_valid = IO(Input(Bool()))
  val rx_packet = IO(Input(UInt(packet.W)))
  val tx_valid = IO(Output(Bool()))
  val tx_packet = IO(Output(UInt(packet.W)))
  val tx_ready = IO(Input(Bool()))
  val tx_left = IO(Input(Bool()))
  val tx_left_header = IO(Input(UInt(64.W)))
  val tx_dropped = IO(Input(Bool()))

  val format_ready = IO(Input(Bool()))
  val all_shut = IO(Input(Bool()))
  val retry = IO(Output(Bool()))
  val format = IO(Output(UInt(FormatPins.width.W)))
  val success = IO(Output(Bool()))
  val invalid = IO(Output(Bool()))
  val timed_out = IO(Output(Bool()))
  val fdi_inband_pres = IO(Output(Bool()))

  withClockAndReset(clk, rst.asAsyncReset) {
    val dut = Module(new AdapterInitSM(sbParams, flits))
    dut.io.timeoutCycles := timeout_cycles
    dut.io.rdiPlInbandPres := rdi_inband_pres
    dut.io.rdiActive := rdi_active
    dut.io.rdiUp := rdi_up
    dut.io.fdiClocksOn := fdi_clocks_on
    dut.io.transitionToActive := to_active
    dut.io.peerReqActive := false.B
    dut.io.fdiActive := fdi_active
    dut.io.rx.valid := rx_valid
    dut.io.rx.bits := rx_packet
    tx_valid := dut.io.tx.valid
    tx_packet := dut.io.tx.bits
    dut.io.tx.rdy := tx_ready
    dut.io.tx.left.valid := tx_left
    dut.io.tx.left.bits := tx_left_header
    dut.io.tx.dropped := tx_dropped
    dut.io.tx.next.valid := false.B
    dut.io.tx.next.bits := 0.U
    dut.io.txAllowed := true.B
    dut.io.advCapPayload := own_caps
    dut.io.restart := restart
    dut.io.hold := false.B
    dut.io.goesDown := goes_down
    dut.io.remoteDown := remote_down

    // L2 is never entered, so there is no exit from it
    dut.io.resumeFdiBringup := false.B

    val flit = dut.io.flit.get
    flit.retryNeeded := Mux(
      advanced_package,
      FormatNegotiation.retryNeeded(speed, UciePackageType.Advanced),
      FormatNegotiation.retryNeeded(speed, UciePackageType.Standard)
    )
    flit.ready := format_ready
    flit.allShut := all_shut
    retry := flit.retry
    format := FormatPins.from(flit.format)
    success := dut.io.paramExchSuccess
    invalid := dut.io.invalidParamExchange
    timed_out := dut.io.paramExchTimeout
    fdi_inband_pres := dut.io.fdiPlInbandPres
  }
}

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.AfeParams
import edu.berkeley.cs.uciedigital.logphy.{
  PatternReaderCrossDevice,
  PatternReaderCrossHost
}
import edu.berkeley.cs.uciedigital.utils.{ClockWatch, MainbandRxGate}

/** Gate's half on the receive clock. It is a module of its own, so that the
  * flow finds its synchronizer and can let it be a cycle late.
  */
class MainbandRxGateDevice extends Module {
  val io = IO(new Bundle {
    val active = Input(Bool())
    val parked = Input(Bool())
    val open = Output(Bool())
    val echo = Output(Bool())
  })
  val gate = MainbandRxGate.device(io.active, io.parked, bypass = false)
  io.open := gate.open
  io.echo := gate.echo
}

/** Both halves of the receive gate, with the module that watches `rx_clk` for
  * it. This is the reader crossing in the Physical Layer and a ClockWatch in
  * the Adapter.
  */
class MainbandRxGateView(afe: AfeParams, inAdapter: Boolean) extends RawModule {
  override def desiredName = "MainbandRxGateView"

  val clk = IO(Input(Clock()))
  val rx_clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  // Control side computes the `_in` ports. The flops behind them make them
  // change only on clk.
  val want_in = IO(Input(Bool()))
  val want = IO(Output(Bool()))
  val shut = IO(Output(Bool()))
  val active = IO(Output(Bool()))
  val parked = IO(Output(Bool()))
  val reader_parked = IO(Output(Bool()))
  val rx_open = IO(Output(Bool()))
  val rx_echo = IO(Output(Bool()))

  // Whether rx_clk is running or parked, only for the checker
  val rx_run_in = IO(Input(Bool()))
  val rx_run = IO(Output(Bool()))

  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new MainbandRxGate)
  }

  if (inAdapter) {
    val watch = withClockAndReset(clk, rst.asAsyncReset) {
      Module(new ClockWatch(quietMax = 3 * afe.mbSerializerRatio))
    }
    watch.io.watchedClock := rx_clk
    watch.io.watchedReset := rst
    reader_parked := watch.io.parked
    dut.io.clockAlive := watch.io.alive
  } else {
    val host = withClockAndReset(clk, rst.asAsyncReset) {
      Module(new PatternReaderCrossHost(afe))
    }
    val device = withClockAndReset(rx_clk, rst.asAsyncReset) {
      Module(new PatternReaderCrossDevice(afe.mbLanes))
    }

    // No pattern runs in Active, so only the watch on rx_clk is used
    device.io.cross <> host.io.cross
    host.io.ltsmInReset := false.B
    host.io.clockMoves := false.B
    host.io.wordsInPhy := 0.U
    host.io.engine.req.valid := false.B
    host.io.engine.req.bits := 0.U.asTypeOf(host.io.engine.req.bits)
    host.io.engine.done := false.B
    host.io.engine.resp.ready := true.B
    host.io.engine.remoteFuncLanes := 0.U
    device.io.engine.req.ready := true.B
    device.io.engine.resp.valid := false.B
    device.io.engine.resp.bits := 0.U.asTypeOf(device.io.engine.resp.bits)
    device.io.engine.verdictFinal := true.B
    reader_parked := host.io.rxParked
    dut.io.clockAlive := host.io.rxAlive
  }

  withClockAndReset(clk, rst.asAsyncReset) {
    want := RegNext(want_in, false.B)
    rx_run := RegNext(rx_run_in, false.B)
  }
  dut.io.want := want
  dut.io.clockParked := reader_parked
  shut := dut.io.shut
  active := dut.io.active
  parked := dut.io.parked

  val gate = withClockAndReset(rx_clk, rst.asAsyncReset) {
    Module(new MainbandRxGateDevice)
  }
  gate.io.active := dut.io.active
  gate.io.parked := dut.io.parked
  dut.io.echo := gate.io.echo
  rx_open := gate.io.open
  rx_echo := gate.io.echo
}

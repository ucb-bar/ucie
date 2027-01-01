package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.AfeParams
import edu.berkeley.cs.uciedigital.logphy.{
  PatternSelect,
  PatternWriter,
  ValidFraming
}

/** PatternWriter with every port free. */
class PatternWriterView(afe: AfeParams) extends RawModule {
  override def desiredName = "PatternWriterView"

  val nLanes = afe.mbLanes
  val ser = afe.mbSerializerRatio

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))
  val req_valid = IO(Input(Bool()))
  val req_ready = IO(Output(Bool()))

  // CLKREPAIR 0, VALTRAIN 1, PERLANEID 2, LFSR 3
  val req_type = IO(Input(UInt(2.W)))
  val burst_enable = IO(Input(Bool()))
  val burst_count = IO(Input(UInt(16.W)))
  val idle_count = IO(Input(UInt(16.W)))
  val iteration_count = IO(Input(UInt(16.W)))
  val quarter_rate = IO(Input(Bool()))
  val complete = IO(Output(Bool()))
  val stop = IO(Input(Bool()))

  // Lane 0 is in the low bits, with SER_RATIO bits for each Lane
  val out_valid = IO(Output(Bool()))
  val out_ready = IO(Input(Bool()))
  val out_data = IO(Output(UInt((nLanes * ser).W)))
  val out_vld = IO(Output(UInt(ser.W)))
  val out_clkp = IO(Output(UInt(ser.W)))
  val out_clkn = IO(Output(UInt(ser.W)))
  val out_trk = IO(Output(UInt(ser.W)))
  val drives_valid = IO(Output(Bool()))
  val burst_groups = IO(Output(UInt((ser / ValidFraming.GroupUI).W)))

  val lfsr_pattern = IO(Input(UInt((nLanes * ser).W)))
  val lfsr_increment = IO(Output(Bool()))
  val lfsr_groups =
    IO(Output(UInt(chisel3.util.log2Ceil(ser / ValidFraming.GroupUI + 1).W)))
  val lfsr_reset = IO(Output(Bool()))
  val lfsr_active = IO(Output(Bool()))

  val dut = withClockAndReset(clk, rst.asAsyncReset) {
    Module(new PatternWriter(afe))
  }
  dut.io.interfaceIo.req.valid := req_valid
  req_ready := dut.io.interfaceIo.req.ready
  val mode = dut.io.interfaceIo.req.bits.mode
  dut.io.interfaceIo.req.bits.patternType := PatternSelect(req_type)
  mode.burstMode := burst_enable
  mode.burstCount := burst_count
  mode.idleCount := idle_count
  mode.iterationCount := iteration_count
  complete := dut.io.interfaceIo.resp.complete
  dut.io.stop := stop
  dut.io.quarterRate := quarter_rate

  out_valid := dut.io.mbTxLaneIo.valid
  dut.io.mbTxLaneIo.ready := out_ready
  out_data := dut.io.mbTxLaneIo.bits.data.asUInt
  out_vld := dut.io.mbTxLaneIo.bits.valid
  out_clkp := dut.io.mbTxLaneIo.bits.clkP
  out_clkn := dut.io.mbTxLaneIo.bits.clkN
  out_trk := dut.io.mbTxLaneIo.bits.trk
  drives_valid := dut.io.patternDrivesValid
  burst_groups := dut.io.burstGroups

  dut.io.txLfsrCtrl.pattern :=
    VecInit(Seq.tabulate(nLanes)(l => lfsr_pattern(l * ser + ser - 1, l * ser)))
  lfsr_increment := dut.io.txLfsrCtrl.increment
  lfsr_groups := dut.io.txLfsrCtrl.groups
  lfsr_reset := dut.io.txLfsrCtrl.resetLfsr
  lfsr_active := dut.io.txLfsrCtrl.valid
}

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.{
  FdiParams,
  SidebandParams,
  SidebandPriorityQueueDepths
}
import edu.berkeley.cs.uciedigital.protocollayer.ProtocolLayer

/** ProtocolLayer with every port free. */
class ProtocolLayerView(
    fdiParams: FdiParams,
    sbParams: SidebandParams,
    queueDepths: SidebandPriorityQueueDepths,
    val separate: Boolean
) extends RawModule
    with DividedClocks {
  override def desiredName = "ProtocolLayerView"

  val dut = onChipReset {
    Module(new ProtocolLayer(fdiParams, sbParams, queueDepths, separate))
  }
  dut.io.clkRst := clkRst

  val fdi = IO(chiselTypeOf(dut.io.fdi))
  fdi <> dut.io.fdi
  dut.io.fdi.txLclk := clkRst.txDivClk
  dut.io.fdi.rxLclk := clkRst.rxDivClk

  val ctrl = IO(chiselTypeOf(dut.io.ctrl))
  ctrl <> dut.io.ctrl
  val status = IO(chiselTypeOf(dut.io.status))
  status <> dut.io.status
  val mainbandTx = IO(chiselTypeOf(dut.io.mainbandTx))
  mainbandTx <> dut.io.mainbandTx
  val mainbandRx = IO(chiselTypeOf(dut.io.mainbandRx))
  mainbandRx <> dut.io.mainbandRx
  val mainbandRxFlit = dut.io.mainbandRxFlit.map(p => IO(chiselTypeOf(p)))
  mainbandRxFlit.zip(dut.io.mainbandRxFlit).foreach { case (io, p) => io <> p }
}

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.common.FlitParams
import edu.berkeley.cs.uciedigital.config.{
  FdiParams,
  RdiParams,
  SidebandParams,
  SidebandPriorityQueueDepths
}
import edu.berkeley.cs.uciedigital.d2dadapter.D2DAdapter
import edu.berkeley.cs.uciedigital.regs.{UciePackageType, UcieRegMap}

/** D2DAdapter with every port free. */
class D2DAdapterView(
    fdiParams: FdiParams,
    rdiParams: RdiParams,
    sbParams: SidebandParams,
    queueDepths: SidebandPriorityQueueDepths,
    serRatio: Int,
    val separate: Boolean,
    flits: FlitParams
) extends RawModule
    with DividedClocks {
  override def desiredName = "D2DAdapterView"

  val dut = onChipReset {
    Module(
      new D2DAdapter(
        fdiParams,
        rdiParams,
        sbParams,
        queueDepths,

        // PHY register block alone
        regLocators = Seq(UcieRegMap.DvsecPageSize -> UcieRegMap.D2dPhySize),
        separateDivClocks = separate,
        mbSerializerRatio = serRatio,
        flits = flits,
        packageType = UciePackageType.Standard
      )
    )
  }
  dut.io.clkRst := clkRst

  val fdi = IO(chiselTypeOf(dut.io.fdi))
  fdi <> dut.io.fdi
  val rdi = IO(chiselTypeOf(dut.io.rdi))
  rdi <> dut.io.rdi
  dut.io.rdi.txLclk := clkRst.txDivClk
  dut.io.rdi.rxLclk := clkRst.rxDivClk

  val regs = IO(chiselTypeOf(dut.io.regs))
  regs <> dut.io.regs
}

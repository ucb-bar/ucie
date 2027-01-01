package edu.berkeley.cs.uciedigital.fdi

import chisel3._
import edu.berkeley.cs.uciedigital.common.{FlitVerdict, LinkWidth, SpeedMode}
import edu.berkeley.cs.uciedigital.config.FdiParams

/** Pins of FDI, with directions as the Protocol Layer sees them. Transmit words
  * use txLclk, received words rxLclk and everything else the control clock.
  * With one clock all three are the same.
  */
class Fdi(params: FdiParams) extends Bundle {
  val txLclk = Input(Clock())
  val rxLclk = Input(Clock())

  val lpIrdy = Output(Bool())
  val lpValid = Output(Bool())
  val lpData = Output(UInt((params.nBytes * 8).W))
  val lpStream = Output(StreamId())
  val plTrdy = Input(Bool())

  val plValid = Input(Bool())
  val plData = Input(UInt((params.nBytes * 8).W))
  val plStream = Input(StreamId())

  // pl_flit_cancel, and two pins of our own with the verdict one cycle earlier
  val plFlit = if (params.flits) Some(Flipped(new FlitVerdict)) else None

  val lpStateReq = Output(FDIStateReq())
  val lpLinkError = Output(Bool())
  val plStateSts = Input(FDIState())
  val plInbandPres = Input(Bool())
  val plRxActiveReq = Input(Bool())
  val lpRxActiveSts = Output(Bool())

  val plError = Input(Bool())
  val plCError = Input(Bool())
  val plNfError = Input(Bool())
  val plTrainError = Input(Bool())

  val plPhyInRecenter = Input(Bool())
  val plPhyInL1 = Input(Bool())
  val plPhyInL2 = Input(Bool())

  val plProtocol = Input(FDIProtocol())
  val plProtocolFlitFmt = Input(FDIFlitFormat())
  val plProtocolVld = Input(Bool())

  val plStallReq = Input(Bool())
  val lpStallAck = Output(Bool())

  val plSpeedmode = Input(UInt(SpeedMode.pinWidth.W))
  val plMaxSpeedmode = Input(Bool())
  val plLnkCfg = Input(LinkWidth())

  val plClkReq = Input(Bool())
  val lpClkAck = Output(Bool())
  val lpWakeReq = Output(Bool())
  val plWakeAck = Input(Bool())

  val plCfg = Input(UInt(params.ncWidth.W))
  val plCfgVld = Input(Bool())
  val plCfgCrd = Input(Bool())
  val lpCfg = Output(UInt(params.ncWidth.W))
  val lpCfgVld = Output(Bool())
  val lpCfgCrd = Output(Bool())
}

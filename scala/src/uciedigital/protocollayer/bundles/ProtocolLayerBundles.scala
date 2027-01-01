package edu.berkeley.cs.uciedigital.protocollayer

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common.{FlitVerdict, MainbandClkRstIO}
import edu.berkeley.cs.uciedigital.config.FdiParams
import edu.berkeley.cs.uciedigital.fdi._

/** One word of FDI in Raw Format. */
class ProtocolRawBeat(nBytes: Int) extends Bundle {
  val data = UInt((8 * nBytes).W)
}

/** Word clocks, FDI and the ports to the chip. */
class ProtocolLayerIO(val fdiParams: FdiParams) extends Bundle {
  val clkRst = new MainbandClkRstIO
  val fdi = new Fdi(fdiParams)

  val ctrl = new ProtocolLayerCtrlIO()
  val status = new ProtocolLayerStatusIO()

  val mainbandTx = Flipped(Decoupled(new ProtocolRawBeat(fdiParams.nBytes)))
  val mainbandRx = Valid(new ProtocolRawBeat(fdiParams.nBytes))

  // Marks the last word of each flit, and whether it counts. A flit without a
  // verdict at the end of the Link doesn't count.
  val mainbandRxFlit = if (fdiParams.flits) Some(new FlitVerdict) else None
}

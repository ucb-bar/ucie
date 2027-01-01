package edu.berkeley.cs.uciedigital.regs

import chisel3._
import chisel3.util.Valid
import edu.berkeley.cs.uciedigital.common._

/** Fields of Header Log 2. */
class HeaderLog2Fields extends Bundle {
  val timeoutEnc = UInt(4.W)
  val rxOverflowEnc = UInt(3.W)
  val lsmResponse = UInt(3.W)
  val lsmId = Bool()
  val paramExchSuccess = Bool()
  val flitFormat = UInt(4.W)
}

/** Adapter's errors, and the information for the header logs. */
class AdapterToRegs(flits: FlitParams = FlitParams()) extends Bundle {
  val uncorrErrSet = Vec(6, Bool())
  val corrErrSet = Vec(5, Bool())

  val headerLog1 = Valid(UInt(64.W))
  val headerLog1Rearm = Bool()
  val headerLog2 = new HeaderLog2Fields

  val advCapAdapter = Valid(UInt(64.W))
  val finCapAdapter = Valid(UInt(64.W))

  val crcInjectionBusy = Option.when(flits.built)(Bool())
  val linkParity = Option.when(flits.built)(new LinkParityStatus)
}

/** Masks, severities and the limit of consecutive timeouts. */
class RegsToAdapter(flits: FlitParams = FlitParams()) extends Bundle {
  val uncorrMask = UInt(6.W)
  val uncorrSeverity = UInt(6.W)
  val corrMask = UInt(5.W)
  val remoteRegAccessThreshold = UInt(4.W)
  val crcInjection = Option.when(flits.built)(new CrcInjectionRegs)
  val linkParity = Option.when(flits.built)(new LinkParityRegs)
}

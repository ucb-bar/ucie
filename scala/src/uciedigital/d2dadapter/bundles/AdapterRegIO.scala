package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util.Valid
import edu.berkeley.cs.uciedigital.common.{
  FlitFormatNumber,
  FlitParams,
  LinkParityRegs,
  LinkParityStatus,
  RetryRegs
}
import edu.berkeley.cs.uciedigital.config.UcieTiming
import edu.berkeley.cs.uciedigital.fdi.FDIState
import edu.berkeley.cs.uciedigital.rdi.RDIState
import edu.berkeley.cs.uciedigital.regs.{MailboxToSideband, SidebandRegTargetIO}

/** Remote's errors and messages, for the logs. */
class AdapterSidebandStatusIO extends Bundle {
  val parityErrEvent = Output(Bool())
  val fdiRxQueuesFull = Output(Bool())
  val rdiRxQueuesFull = Output(Bool())
  val invalidRoute = Output(Bool())
  val errMsgFatal = Output(Bool())
  val errMsgNonFatal = Output(Bool())
  val errMsgCorrectable = Output(Bool())
  val advCapAdapter = Valid(UInt(64.W))
}

/** Registers that only a build with flit formats has. */
class AdapterFlitRegIO(flits: FlitParams) extends Bundle {
  // Bit 0 is Format 2
  val formatEnable = Input(UInt(FlitFormatNumber.all.length.W))

  // Flit is lost for good
  val lostFlit = Output(Bool())

  // With Retry, a pulse for each error
  val crcError = Output(Bool())

  // Retry has recovered from the error, or is about to
  val retryCorrected = Output(Bool())

  // Remote broke a rule of Retry, or the retry buffer failed
  val retryBroken = Output(Bool())

  val retry = Input(new RetryRegs(flits.has68B))
  val injection = new CrcInjectionIO
  val parity = Input(new LinkParityRegs)
  val parityStatus = Output(new LinkParityStatus)
}

/** Adapter's connection to the registers. Status and errors go out to be
  * logged. Controls, limits and masked errors come in.
  */
class AdapterRegIO(flits: FlitParams = FlitParams()) extends Bundle {
  val linkState = Output(FDIState())
  val rdiState = Output(RDIState())
  val paramExchSuccess = Output(Bool())
  val sideband = new AdapterSidebandStatusIO()
  val mailboxSideband = Flipped(new MailboxToSideband)
  val sidebandRegTarget = Flipped(new SidebandRegTargetIO)

  // Timeout for the remote and for FDI, 0 for no limit
  val timeoutCycles = Input(UInt(UcieTiming.timerWidth.W))

  val remoteRegAccessThreshold = Input(UInt(4.W))
  val linkReset = Input(Bool())
  val swRetrain = Input(Bool())
  val rawFormatEnable = Input(Bool())

  val invalidParamExchange = Output(Bool())
  val remoteRegAccessTimeout = Output(Bool())
  val adapterTimeout = Output(Valid(new AdapterTimeoutFields))
  val phyFatalError = Output(Bool())
  val phyCorrError = Output(Bool())
  val phyNonFatalError = Output(Bool())

  val internalCorrError = Input(Bool())
  val internalNonFatalError = Input(Bool())
  val internalFatalError = Input(Bool())
  val linkDownError = Input(Bool())
  val flit = if (flits.built) Some(new AdapterFlitRegIO(flits)) else None
}

package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.UcieTiming

/** Controls of the mainband path for the flit formats. A new `format` is taken
  * once all gates are shut, and no gate may open before `ready`.
  */
class D2DMainbandFlitIO(formats: Set[Int]) extends Bundle {
  val format = Input(new FlitFormatLevels(formats))
  val ready = Output(Bool())

  // Pulse for each flit that is lost for good
  val error = Output(Bool())

  val retry = new D2DMainbandRetryIO(formats.contains(FlitFormatNumber.Flit68B))

  // Link has ended, so a flit may stay without its end
  val mayCut = Input(Bool())

  // Limit for the rest of a flit behind a shut gate, 0 for none
  val timeoutCycles = Input(UInt(UcieTiming.timerWidth.W))

  // Raw Format was negotiated, which has no CRC
  val isRaw = Input(Bool())

  val injection = new CrcInjectionIO
  val parity = new LinkParityMainbandIO
}

/** Parity in the data path. */
class LinkParityMainbandIO extends Bundle {
  val control = new LinkParityControlIO

  // Pulse for each wrong RDI byte, by its number modulo the size of a log
  val errors = Output(UInt(LinkParity.logBytes.W))
}

/** CRC errors that software injects. */
class CrcInjectionIO extends Bundle {
  val regs = Input(new CrcInjectionRegs)
  val busy = Output(Bool())
}

/** Controls of Retry in the data path. */
class D2DMainbandRetryIO(has68B: Boolean = false) extends Bundle {
  // Taken together with the format
  val on = Input(Bool())

  // Resets the sequence numbers between two Links, while all gates are shut
  val clear = Input(Bool())

  val settings = Input(new RetrySettings(has68B))

  // Payload needs this and the open gate, the Adapter's own flits only the gate
  val payloadOpen = Input(Bool())

  // Low while our flits may only answer those of the remote
  val mayStart = Input(Bool())

  // All payload is acknowledged, and no more is accepted
  val quiet = Output(Bool())

  val waitsForAck = Output(Bool())

  // Pulse for each event
  val events = Output(new RetryEvents)
  val crcError = Output(Bool())
  val lostPlace = Output(Bool())

  // The rest of a flit is missing behind the shut gate, as the clock is at rest
  // or the time is over. Only a Retrain ends this, as RDI has to leave Active.
  val lostWord = Output(Bool())
  val badNumber = Output(Bool())
}

/** Controls and status of the mainband path, as levels on the Adapter's clock.
  * Once `Settled` is high, `Cmd` shows whether that gate is open.
  */
class D2DMainbandStateIO(flits: FlitParams = FlitParams()) extends Bundle {
  val txGate = Input(Bool())
  val txSink = Input(Bool())
  val rxWanted = Input(Bool())

  // Asks after a stall whether RDI takes words again
  val txAsk = Input(Bool())
  val rdiActive = Input(Bool())

  val txGateCmd = Output(Bool())
  val txGateSettled = Output(Bool())
  val txSinkCmd = Output(Bool())
  val txSinkSettled = Output(Bool())
  val txAnswered = Output(Bool())
  val txAskShut = Output(Bool())

  // No word reaches FDI until `rxWanted` rises again
  val rxShut = Output(Bool())

  val flit =
    if (flits.built) Some(new D2DMainbandFlitIO(flits.formats)) else None
}

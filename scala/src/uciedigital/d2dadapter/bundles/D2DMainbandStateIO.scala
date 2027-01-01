package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._

/** Controls and status of the mainband path, as levels on the Adapter's clock.
  * Once `Settled` is high, `Cmd` shows whether that gate is open.
  */
class D2DMainbandStateIO extends Bundle {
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
}

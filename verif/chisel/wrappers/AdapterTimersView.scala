package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import edu.berkeley.cs.uciedigital.config.SidebandParams
import edu.berkeley.cs.uciedigital.d2dadapter.{
  AdapterLSMRequester,
  AdapterLSMResponder
}
import edu.berkeley.cs.uciedigital.fdi.FdiStateMachine

/** The three parts of the Adapter that wait for a time from the spec, each on
  * its own with free inputs. They have the chip's times here, which the
  * Adapter's own targets shorten.
  */
class AdapterTimersView(sb: SidebandParams) extends RawModule {
  override def desiredName = "AdapterTimersView"

  val clk = IO(Input(Clock()))
  val rst = IO(Input(Bool()))

  private def part[T <: Module](gen: => T): T =
    withClockAndReset(clk, rst.asAsyncReset)(Module(gen))

  val requester = part(new AdapterLSMRequester(sb))
  val responder = part(new AdapterLSMResponder(sb))
  val state = part(new FdiStateMachine(sb))

  val req = IO(chiselTypeOf(requester.io))
  val rsp = IO(chiselTypeOf(responder.io))
  val fdi = IO(chiselTypeOf(state.io))
  req <> requester.io
  rsp <> responder.io
  fdi <> state.io
}

package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util.Valid
import edu.berkeley.cs.uciedigital.common._

/** Requests each new rate from the PHY and waits until its lock refers to that
  * rate. Only one change is open at a time, and the PHY may take as long as it
  * needs. Its acknowledge has to rise and fall for each request, or no later
  * rate is requested.
  */
class RateRequester extends Module {
  val io = IO(new Bundle {
    val set = Input(Valid(SpeedMode()))

    // Rate that was set last. The PHY gets it once an open change is
    // complete.
    val wanted = Output(SpeedMode())

    // To the PHY. The rate holds from its request until the acknowledge has
    // fallen.
    val rate = Output(SpeedMode())
    val req = Output(Bool())
    val ack = Input(Bool())

    // PHY's lock refers to the wanted rate, and the acknowledge has fallen,
    // so the next change can start at once
    val taken = Output(Bool())
  })

  val wanted = RegInit(SpeedMode.speed4)
  val rate = RegInit(SpeedMode.speed4)
  val req = RegInit(false.B)

  // Reset returns this side to 4 GT/s but doesn't change the PHY, so the
  // first request is sent for any rate
  val asked = RegInit(false.B)

  val wantedNext = Mux(io.set.valid, io.set.bits, wanted)
  wanted := wantedNext

  when(req) {
    req := !io.ack
  }.elsewhen(!io.ack && (!asked || wantedNext =/= rate)) {
    rate := wantedNext
    req := true.B
    asked := true.B
  }

  io.wanted := wanted
  io.rate := rate
  io.req := req
  io.taken := asked && !req && !io.ack && rate === wanted
}

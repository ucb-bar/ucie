package edu.berkeley.cs.uciedigital.fdi

import chisel3._

/** Pins of the handshake, and its connections in the Adapter. */
class FdiRxActiveRequesterIO extends Bundle {
  val enable = Input(Bool())
  val stateAllowsAssert = Input(Bool())
  val plRxActiveReq = Output(Bool())
  val lpRxActiveSts = Input(Bool())
  val rxActive = Output(Bool())
  val rxDeactive = Output(Bool())

  // Receive path to FDI, and whether it is shut
  val pathWanted = Output(Bool())
  val pathShut = Input(Bool())
}

/** Adapter's side of the handshake that opens the Protocol Layer's receiver.
  *
  *   - pl_rx_active_req rises only in an allowed state while lp_rx_active_sts
  *     is low. It falls once the receive path is shut, so no word comes without
  *     it.
  *   - `rxDeactive` is high once both pins are low, which every exit from
  *     Active except LinkError waits for.
  *
  * If `pathShut` or lp_rx_active_sts doesn't follow, FDI can't enter Active, or
  * leaves it only for LinkError.
  */
class FdiRxActiveRequester extends Module {
  val io = IO(new FdiRxActiveRequesterIO())

  val reqReg = RegInit(false.B)
  io.plRxActiveReq := reqReg

  // Path shuts before pl_rx_active_req falls, and opens again only with the
  // next handshake
  val closingReg = RegInit(false.B)
  val closing = closingReg || !io.enable
  io.pathWanted := reqReg && io.lpRxActiveSts && !closing

  when(!reqReg) {
    closingReg := false.B

    // Allowed only in Reset, Retrain or Active while lp_rx_active_sts is low
    when(io.enable && !io.lpRxActiveSts && io.stateAllowsAssert) {
      reqReg := true.B
    }
  }.otherwise {
    when(closing) {
      closingReg := true.B
    }
    when(closing && io.pathShut && io.lpRxActiveSts) {
      reqReg := false.B
    }
  }

  io.rxActive := reqReg && io.lpRxActiveSts && !closingReg

  io.rxDeactive := !reqReg && !io.lpRxActiveSts
}

package edu.berkeley.cs.uciedigital.fdi

import chisel3._
import edu.berkeley.cs.uciedigital.fdi._

/** Chip's requests, FDI's state and the resulting lp_state_req. */
class ProtocolStateRequestSMIO extends Bundle {
  val ctrl = new ProtocolLayerCtrlIO()
  val plStateSts = Input(FDIState())
  val plInbandPres = Input(Bool())
  val negotiatedValid = Input(Bool())
  val negotiatedFlitFormat = Input(FDIFlitFormat())
  val lpStateReq = Output(FDIStateReq())
}

/** Turns the chip's requests into lp_state_req.
  *
  *   - Disabled has priority over LinkReset, Retrain and Active. NOP comes
  *     first in Reset and at the end of a Retrain.
  *   - Active is requested without the chip once the Link is trained, and held
  *     while FDI is in Active. LinkReset, Disabled and LinkError end only on
  *     the chip's request.
  *   - L1 and L2 are never requested.
  *
  * Chip has to hold a request until the state shows it, or the request may be
  * gone before the Adapter acts on it.
  */
class ProtocolStateRequestSM extends Module {
  val io = IO(new ProtocolStateRequestSMIO())

  // Flop, so the Adapter sees the change from NOP to Active
  val reqReg = RegInit(FDIStateReq.nop)
  io.lpStateReq := reqReg

  val inReset = io.plStateSts === FDIState.reset
  val inActive = io.plStateSts === FDIState.active
  val inPmNak = io.plStateSts === FDIState.activePmNak
  val inRetrain = io.plStateSts === FDIState.retrain
  val inLinkReset = io.plStateSts === FDIState.linkReset
  val inLinkError = io.plStateSts === FDIState.linkError
  val inDisabled = io.plStateSts === FDIState.disabled

  // Active.PMNAK follows the rules of Active
  val inActiveColumn = inActive || inPmNak

  val prevStatusReg = RegNext(io.plStateSts, FDIState.reset)
  val nopPresentedReg = RegNext(reqReg === FDIStateReq.nop, true.B)
  val statusStable = io.plStateSts === prevStatusReg

  // Only requests that the state allows, or a stuck one would block the others.
  // In Reset, Active may come before pl_inband_pres, as nothing else starts a
  // training after the end of a Link.
  val activeLegal = inReset || inRetrain || inLinkReset || inDisabled ||
    inLinkError

  // Spec allows a Retrain request only in Raw Format
  val retrainLegal = inActiveColumn && io.negotiatedValid &&
    io.negotiatedFlitFormat === FDIFlitFormat.rawFormat

  // LinkReset and Disabled may stay on the pin once they are reached
  val linkResetLegal = inReset || inActiveColumn || inRetrain || inLinkReset
  val disableLegal = inReset || inActiveColumn || inRetrain || inLinkReset ||
    inDisabled

  // Stays requested, also to leave Active.PMNAK
  val holdActive = inActiveColumn

  // Retrain ends at once, as nothing here needs the delay that the spec
  // allows. In Reset pl_inband_pres is the trigger.
  val wantActive = io.ctrl.requestActive || (inReset && io.plInbandPres) ||
    inRetrain || holdActive

  // Active is last, so it never hides LinkReset or Disabled
  val desiredState = WireDefault(FDIStateReq.nop)
  when(io.ctrl.requestDisable && disableLegal) {
    desiredState := FDIStateReq.disabled
  }.elsewhen(io.ctrl.requestLinkReset && linkResetLegal) {
    desiredState := FDIStateReq.linkReset
  }.elsewhen(io.ctrl.requestRetrain && retrainLegal) {
    desiredState := FDIStateReq.retrain
  }.elsewhen(wantActive && (activeLegal || holdActive)) {
    desiredState := FDIStateReq.active
  }

  // New request needs NOP before it. One that is already on the pin stays.
  val needsNopFirst = inReset ||
    (inRetrain && (desiredState === FDIStateReq.active))

  // NOP now and in the last cycle, as the register alone is one cycle late
  val nopFirstDone =
    (reqReg === FDIStateReq.nop) && nopPresentedReg && statusStable
  val blockedOnNop = (desiredState =/= reqReg) && !nopFirstDone

  // Change of the state ends the old request, so a Retrain ends with a new
  // change from NOP to Active
  val forceNop = needsNopFirst && (blockedOnNop || !statusStable)
  val requestedState = Mux(forceNop, FDIStateReq.nop, desiredState)

  reqReg := requestedState
}

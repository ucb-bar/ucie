package edu.berkeley.cs.uciedigital.fdi

import chisel3._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.fdi._

/** Control pins of FDI, the chip's requests, and the word path's status. */
class ProtocolStateControllerIO() extends Bundle {
  val ctrl = new ProtocolLayerCtrlIO()
  val fdi = new Bundle {
    val plStateSts = Input(FDIState())
    val plInbandPres = Input(Bool())
    val plRxActiveReq = Input(Bool())
    val plProtocol = Input(FDIProtocol())
    val plProtocolFlitFmt = Input(FDIFlitFormat())
    val plProtocolVld = Input(Bool())
    val plClkReq = Input(Bool())
    val plWakeAck = Input(Bool())
    val plPhyInRecenter = Input(Bool())
    val plPhyInL1 = Input(Bool())
    val plPhyInL2 = Input(Bool())
    val plSpeedmode = Input(UInt(SpeedMode.pinWidth.W))
    val plMaxSpeedmode = Input(Bool())
    val plLnkCfg = Input(LinkWidth())
    val plCError = Input(Bool())
    val plNfError = Input(Bool())
    val plTrainError = Input(Bool())

    val lpStateReq = Output(FDIStateReq())
    val lpLinkError = Output(Bool())
    val lpWakeReq = Output(Bool())
    val lpClkAck = Output(Bool())
    val lpRxActiveSts = Output(Bool())
  }

  val plErrorSeen = Input(Bool())
  val lpStallAck = Input(Bool())
  val sidebandFatalEvent = Input(Bool())
  val txAllowed = Output(Bool())
  val rxClose = Output(Bool())
  val status = new ProtocolLayerStatusIO()
}

/** Protocol Layer's side of FDI, without the words and the stall.
  *
  *   - Negotiated protocol holds until FDI is in Reset and the Link is gone.
  *   - lp_clk_ack and lp_rx_active_sts follow the Adapter's requests even
  *     without a Link.
  *   - lp_linkerror is high while the chip asks for it, and after a bad
  *     sideband packet until FDI is in LinkError.
  *   - `txAllowed` is high while words may be sent, `rxClose` while received
  *     words no longer count.
  *
  * All ports are on the control clock, so events of the words have to be
  * synchronized first.
  */
class ProtocolStateController() extends Module {
  val io = IO(new ProtocolStateControllerIO())

  val stateRequest = Module(new ProtocolStateRequestSM())
  val rxActive = Module(new FdiRxActiveResponder())
  val clkHandshake = Module(new ReqAckResponder())
  val wakeHandshake = Module(new ReqAckRequester())

  val negotiatedProtocolReg =
    RegInit(FDIProtocol.streamingNoManagementTransport)
  val negotiatedFlitFormatReg = RegInit(FDIFlitFormat.rawFormat)
  val negotiatedValidReg = RegInit(false.B)

  // pl_inband_pres alone already falls in LinkReset, Disabled and LinkError
  when((io.fdi.plStateSts === FDIState.reset) && !io.fdi.plInbandPres) {
    negotiatedValidReg := false.B
  }.elsewhen(
    (io.fdi.plStateSts === FDIState.reset) &&
      io.fdi.plInbandPres &&
      io.fdi.plProtocolVld
  ) {
    negotiatedProtocolReg := io.fdi.plProtocol
    negotiatedFlitFormatReg := io.fdi.plProtocolFlitFmt
    negotiatedValidReg := true.B
  }

  stateRequest.io.ctrl := io.ctrl
  stateRequest.io.plStateSts := io.fdi.plStateSts
  stateRequest.io.plInbandPres := io.fdi.plInbandPres
  stateRequest.io.negotiatedValid := negotiatedValidReg
  stateRequest.io.negotiatedFlitFormat := negotiatedFlitFormatReg
  io.fdi.lpStateReq := stateRequest.io.lpStateReq

  val sidebandLinkErrorReg = RegInit(false.B)

  // Flop, to keep the parity trees off lp_linkerror. An event, as the parity
  // status bit never clears.
  val sidebandFatalReg = RegNext(io.sidebandFatalEvent, false.B)

  when(io.fdi.plStateSts === FDIState.linkError) {
    sidebandLinkErrorReg := false.B
  }.elsewhen(sidebandFatalReg) {
    sidebandLinkErrorReg := true.B
  }

  // Level, as the Adapter stays in LinkError "as long as lp_linkerror=1"
  val requestLinkErrorReg = RegNext(io.ctrl.requestLinkError, false.B)
  io.fdi.lpLinkError := sidebandLinkErrorReg || sidebandFatalReg ||
    requestLinkErrorReg

  rxActive.io.fdi.plRxActiveReq := io.fdi.plRxActiveReq

  // Chip always takes received words
  rxActive.io.ctrl.receiverReady := true.B
  io.fdi.lpRxActiveSts := rxActive.io.fdi.lpRxActiveSts

  clkHandshake.io.req := io.fdi.plClkReq
  clkHandshake.io.ctrl.clocksUngatedAndStable := true.B
  io.fdi.lpClkAck := clkHandshake.io.ack

  wakeHandshake.io.ack := io.fdi.plWakeAck
  wakeHandshake.io.ctrl.startHandshake := true.B
  wakeHandshake.io.ctrl.releaseReq := false.B
  io.fdi.lpWakeReq := wakeHandshake.io.req

  val inActive = io.fdi.plStateSts === FDIState.active
  val inPmNak = io.fdi.plStateSts === FDIState.activePmNak
  val inTeardown = (io.fdi.plStateSts === FDIState.linkReset) ||
    (io.fdi.plStateSts === FDIState.disabled) ||
    (io.fdi.plStateSts === FDIState.linkError)

  // pl_trdy still decides about each word
  io.txAllowed := inActive || inPmNak

  // Open in Reset, Retrain and Active too, as an open signal couldn't cross a
  // parked rxDivClk in time
  io.rxClose := inTeardown

  // Spec requires pl_error OR pl_cerror for the correctable log.
  // `plErrorSeen` is pl_error, synchronized.
  io.status.errCorrectable :=
    (io.plErrorSeen || io.fdi.plCError) && io.ctrl.corrProtoReport

  // Without Retry a dropped word is also an uncorrectable error
  io.status.errUncorrectable := io.plErrorSeen

  // Adapter has already logged these
  io.status.fdiNonFatalError := io.fdi.plNfError && io.ctrl.nonFatalProtoReport

  // Level, as pl_trainerror holds until FDI leaves LinkError
  io.status.fdiFatalError := io.fdi.plTrainError && io.ctrl.fatalProtoReport

  // For the chip's Link Training bit
  val phyInRecenterReg = RegNext(io.fdi.plPhyInRecenter, false.B)
  io.status.phyInRecenter := phyInRecenterReg

  io.status.phyInL1 := io.fdi.plPhyInL1
  io.status.phyInL2 := io.fdi.plPhyInL2
  io.status.speedmode := io.fdi.plSpeedmode
  io.status.maxSpeedmode := io.fdi.plMaxSpeedmode
  io.status.lnkCfg := io.fdi.plLnkCfg
  io.status.linkState := io.fdi.plStateSts
  io.status.negotiatedProtocolValid := negotiatedValidReg
  io.status.negotiatedProtocol := negotiatedProtocolReg
  io.status.negotiatedFlitFormat := negotiatedFlitFormatReg
  io.status.stalled := io.lpStallAck
}

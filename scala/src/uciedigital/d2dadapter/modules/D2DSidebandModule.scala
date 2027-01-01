package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.{
  FdiParams,
  SidebandParams,
  SidebandPriorityQueueDepths,
  UcieTiming
}
import edu.berkeley.cs.uciedigital.rdi._
import edu.berkeley.cs.uciedigital.regs._
import edu.berkeley.cs.uciedigital.sideband._

/** Adapter's sideband path, for link management and register accesses.
  *
  *   - Messages of the state machine go first, then completions, then
  *     software's requests. Received messages reach the state machine ahead of
  *     all queues.
  *   - Remote's register requests are served whenever there is a Link, also
  *     during training. Nothing that waited for one Link is sent on the next.
  *   - Packet with a parity error, without a valid destination or with an
  *     undefined message leads to LinkError.
  *   - No packet starts without pl_wake_ack on RDI or lp_clk_ack on FDI.
  */
class D2DSidebandModule(
    val fdiParams: FdiParams,
    val sbParams: SidebandParams,
    val queueDepths: SidebandPriorityQueueDepths,
    val regLocators: Seq[(BigInt, BigInt)]
) extends Module {
  require(sbParams.sbNodeMsgWidth == 128)
  require(regLocators.size <= 4)
  regLocators.foreach { case (base, size) =>
    // At least 8, so that the limits (size - 8) and (size - 4) aren't negative
    require(base >= 0 && size >= 8 && base + size <= (BigInt(1) << 24))
  }

  val io = IO(new Bundle {
    val sb = new D2DSidebandModuleIO(sbParams)
    val regs = new AdapterSidebandStatusIO
    val mailbox = Flipped(new MailboxToSideband)
    val regTarget = Flipped(new SidebandRegTargetIO)

    val timeoutCycles = Input(UInt(UcieTiming.timerWidth.W))
    val remoteRegAccessThreshold = Input(UInt(4.W))
    val linkReset = Input(Bool())

    val linkErrorOut = Input(Bool())
    val rdiState = Input(RDIState())
    val rdiInbandPres = Input(Bool())
    val rdiPhyInRecenter = Input(Bool())

    val remoteRegAccessTimeout = Output(Bool())
    val linkErrorRequest = Output(Bool())

    val rdi = new Bundle {
      val plCfg = Input(UInt(fdiParams.ncWidth.W))
      val plCfgVld = Input(Bool())
      val plCfgCrd = Input(Bool())
      val lpCfg = Output(UInt(fdiParams.ncWidth.W))
      val lpCfgVld = Output(Bool())
      val lpCfgCrd = Output(Bool())
      val plWakeAck = Input(Bool())
    }

    val fdi = new Bundle {
      val plCfg = Output(UInt(fdiParams.ncWidth.W))
      val plCfgVld = Output(Bool())
      val plCfgCrd = Output(Bool())
      val lpCfg = Input(UInt(fdiParams.ncWidth.W))
      val lpCfgVld = Input(Bool())
      val lpCfgCrd = Input(Bool())
      val lpClkAck = Input(Bool())
    }
  })

  val sidebandChannel = Module(
    new D2DSidebandChannel(
      sbMsgWidth = sbParams.sbNodeMsgWidth,
      fdiNcWidth = fdiParams.ncWidth,
      rdiNcWidth = fdiParams.ncWidth,
      numCredits = sbParams.maxCrd,
      queueDepths = queueDepths
    )
  )
  val mailbox = Module(
    new SidebandMailboxController(sbParams, fdiParams.ncWidth, regLocators)
  )

  sidebandChannel.io.fdi.in.bits := io.fdi.lpCfg
  sidebandChannel.io.fdi.in.valid := io.fdi.lpCfgVld
  io.fdi.plCfgCrd := sidebandChannel.io.fdi.rxCreditReturn
  io.fdi.plCfg := sidebandChannel.io.fdi.out.bits
  io.fdi.plCfgVld := sidebandChannel.io.fdi.out.valid
  sidebandChannel.io.fdi.txCreditReturn := io.fdi.lpCfgCrd
  sidebandChannel.io.fdi.txHold := !io.fdi.lpClkAck

  sidebandChannel.io.rdi.in.bits := io.rdi.plCfg
  sidebandChannel.io.rdi.in.valid := io.rdi.plCfgVld
  io.rdi.lpCfgCrd := sidebandChannel.io.rdi.rxCreditReturn
  io.rdi.lpCfg := sidebandChannel.io.rdi.out.bits
  io.rdi.lpCfgVld := sidebandChannel.io.rdi.out.valid
  sidebandChannel.io.rdi.txCreditReturn := io.rdi.plCfgCrd
  sidebandChannel.io.rdi.txHold := !io.rdi.plWakeAck

  io.regs.parityErrEvent := sidebandChannel.io.layer.status.sbParityErrEvent
  io.regs.fdiRxQueuesFull := sidebandChannel.io.layer.status.fdiRxQueuesFull
  io.regs.rdiRxQueuesFull := sidebandChannel.io.layer.status.rdiRxQueuesFull

  // Its meaning can't be guessed, so it counts as an error
  val undefinedMessage =
    io.sb.rcvValid && AdapterMessages.isUndefined(io.sb.rcvBits)
  io.regs.invalidRoute := sidebandChannel.io.layer.status.invalidRouteUpper ||
    sidebandChannel.io.layer.status.invalidRouteCurr ||
    sidebandChannel.io.layer.status.invalidRouteLower || undefinedMessage

  val rdiStatePrev = RegNext(io.rdiState, RDIState.reset)
  val newRdiEpoch =
    rdiStatePrev === RDIState.reset && io.rdiState === RDIState.active

  // Only RDI's state ends the Link, as a response can still arrive after our
  // own lp_linkerror
  val linkInvalid = io.rdiState === RDIState.reset ||
    io.rdiState === RDIState.linkReset ||
    io.rdiState === RDIState.disabled ||
    io.rdiState === RDIState.linkError
  val clearEngine = linkInvalid || newRdiEpoch
  val rdiActive = io.rdiState === RDIState.active ||
    io.rdiState === RDIState.activePmNak

  // Remote may ask from the end of SBINIT on and waits only 8 ms, so
  // requests are served during training too. Without a Link nobody waits for
  // the answer, and the request is dropped.
  val linkPresent = io.rdiInbandPres || io.rdiPhyInRecenter
  val enteredLinkError =
    io.rdiState === RDIState.linkError && rdiStatePrev =/= RDIState.linkError

  val regCompleterFlush = !linkPresent || enteredLinkError

  // No new request leaves once LinkError is requested
  val regTrafficEligible = rdiActive && !io.linkReset && !io.linkErrorOut
  sidebandChannel.io.flushRequesterRegAccess := clearEngine
  sidebandChannel.io.flushCompleterRegAccess := regCompleterFlush

  // Low between two Links, so a message that still waits is dropped
  sidebandChannel.io.flushTxMessages := !io.rdiInbandPres

  val rxPacket = sidebandChannel.io.layer.out.bits
  mailbox.io.mailbox <> io.mailbox
  mailbox.io.regTarget <> io.regTarget
  mailbox.io.timeoutCycles := io.timeoutCycles
  mailbox.io.remoteRegAccessThreshold := io.remoteRegAccessThreshold
  mailbox.io.linkReset := io.linkReset
  mailbox.io.parityErrEvent := io.regs.parityErrEvent
  mailbox.io.clearEngine := clearEngine
  mailbox.io.regCompleterFlush := regCompleterFlush
  mailbox.io.newRdiEpoch := newRdiEpoch
  mailbox.io.regTrafficEligible := regTrafficEligible
  mailbox.io.rxValid := sidebandChannel.io.layer.out.valid
  mailbox.io.rxBits := rxPacket
  mailbox.io.rxFromFdi := sidebandChannel.io.layer.outFromFdi
  sidebandChannel.io.layer.out.ready := mailbox.io.rxReady
  mailbox.io.txCreditAvailable := sidebandChannel.io.rdi.txCreditAvailable
  mailbox.io.txPacketCommit := sidebandChannel.io.rdi.txPacketCommit
  mailbox.io.txPacketLeft := io.sb.left
  mailbox.io.rxArrived.valid := io.sb.rcvValid
  mailbox.io.rxArrived.bits := io.sb.rcvBits
  io.remoteRegAccessTimeout := mailbox.io.remoteRegAccessTimeout
  io.linkErrorRequest := mailbox.io.linkErrorRequest

  // Messages of the LSM must not wait behind register accesses
  val linkMessageValid = io.sb.sntValid
  val linkMessage = io.sb.sntBits
  val localCreditAvailable = sidebandChannel.io.rdi.txCreditAvailable
  val selectLink = linkMessageValid && localCreditAvailable
  val selectCompletion = !selectLink && mailbox.io.completion.valid
  val selectRequest =
    !selectLink && !selectCompletion && mailbox.io.request.valid

  sidebandChannel.io.layer.in.valid :=
    selectLink || selectCompletion || selectRequest
  sidebandChannel.io.layer.in.bits := Mux(
    selectLink,
    linkMessage,
    Mux(selectCompletion, mailbox.io.completion.bits, mailbox.io.request.bits)
  )
  io.sb.rdy := selectLink && sidebandChannel.io.layer.in.ready
  mailbox.io.completionFire :=
    selectCompletion && sidebandChannel.io.layer.in.ready
  sidebandChannel.io.fdi.requestDone :=
    mailbox.io.completionFire && mailbox.io.completionLocal
  mailbox.io.requestFire :=
    selectRequest && sidebandChannel.io.layer.in.ready

  // LSM needs the order on RDI, so it gets each packet ahead of the queues
  val arrived = sidebandChannel.io.rdi.rxArrived
  val arrivedShown =
    Pipe(arrived.valid, arrived.bits, D2DSidebandModuleIO.arrivalRegisters)
  io.sb.rcvValid := arrivedShown.valid
  io.sb.rcvBits := arrivedShown.bits
  val left = sidebandChannel.io.rdi.txPacketLeft
  io.sb.left.valid :=
    ShiftRegister(left.valid, D2DSidebandModuleIO.pinDelay, false.B, true.B)
  io.sb.left.bits := ShiftRegister(left.bits, D2DSidebandModuleIO.pinDelay)
  io.sb.next := sidebandChannel.io.rdi.txMessageNext
  sidebandChannel.io.rdi.txMessageDrop := io.sb.drop

  io.regs.errMsgFatal := false.B
  io.regs.errMsgNonFatal := false.B
  io.regs.errMsgCorrectable := false.B
  io.regs.advCapAdapter.valid := false.B
  io.regs.advCapAdapter.bits := io.sb.rcvBits(127, 64)

  when(io.sb.rcvValid) {
    val message = io.sb.rcvBits
    io.regs.errMsgFatal := SBMsgCompare(message, SBM.ERRMSG_FATAL)
    io.regs.errMsgNonFatal := SBMsgCompare(message, SBM.ERRMSG_NONFATAL)

    // MsgInfo is reserved in all {ErrMsg} messages, so the origin can't be
    // checked
    io.regs.errMsgCorrectable := SBMsgCompare(message, SBM.ERRMSG_CORRECTABLE)
    io.regs.advCapAdapter.valid := SBMsgCompare(message, SBM.ADVCAP_ADAPTER)
  }
}

package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common.PhyTimers
import edu.berkeley.cs.uciedigital.config.{SidebandParams, UcieTiming}
import edu.berkeley.cs.uciedigital.sideband._

/** Sends our state requests to the remote's Adapter.
  *
  *   - One request is open at a time. Disabled goes before LinkReset, and
  *     LinkReset before Active.
  *   - Response counts only while its request is open, which begins once `left`
  *     reports it.
  *   - Timeout starts when a request is offered, and again when it leaves or a
  *     Stall arrives. So a request that can't leave also times out.
  */
class AdapterLSMRequester(val sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val timeoutCycles = Input(UInt(UcieTiming.timerWidth.W))
    val rx = new AdapterSbRxIO(sbParams)
    val tx = new AdapterSbTxIO(sbParams)
    val activeAllowed = Input(Bool())
    val downAllowed = Input(Bool())
    val clearActive = Input(Bool())

    // RDI isn't up, so no response to Active can come
    val activeLost = Input(Bool())

    val lsmDown = Input(Bool())

    // LSM is down, or a down state is agreed
    val goesDown = Input(Bool())

    val clearDown = Input(Bool())
    val retrainStarts = Input(Bool())

    val reqActive = Input(Bool())
    val reqLinkReset = Input(Bool())
    val reqDisable = Input(Bool())
    val reqL1 = Input(Bool())
    val reqL2 = Input(Bool())
    val peerAskedPm = Input(Bool())
    val clearPm = Input(Bool())

    val sentReqActive = Output(Bool())
    val leftReqActive = Output(Bool())
    val sentReqLinkReset = Output(Bool())
    val sentReqDisable = Output(Bool())
    val downRequestOut = Output(Bool())
    val rcvdRspActive = Output(Bool())
    val rcvdRspLinkReset = Output(Bool())
    val rcvdRspDisable = Output(Bool())

    // Remote's response to LinkReset or Disabled arrives
    val rspDownComes = Output(Bool())

    val sentReqPm = Output(Bool())
    val rcvdPmNak = Output(Bool())
    val rcvdRspPm = Output(Bool())
    val outstanding = Output(AdapterLSMRequest())
    val timeout = Output(Bool())
  })

  val sentReqActive = RegInit(false.B)
  val sentReqLinkReset = RegInit(false.B)
  val sentReqDisable = RegInit(false.B)
  val rcvdRspActive = RegInit(false.B)
  val rcvdRspLinkReset = RegInit(false.B)
  val rcvdRspDisable = RegInit(false.B)
  val sentReqPm = RegInit(false.B)
  val sentReqL2 = RegInit(false.B)

  // Retrain or a down state ends the handshake, so a queued request is
  // dropped
  val queuedActive = new QueuedLinkMessage(
    io.tx,
    SBM.LINKMGMT_ADAPTER0_REQ_ACTIVE,
    io.retrainStarts || io.lsmDown
  )
  io.tx.drop := queuedActive.drop
  val queuedLinkReset =
    new QueuedLinkMessage(io.tx, SBM.LINKMGMT_ADAPTER0_REQ_LINKRESET)
  val queuedDisable =
    new QueuedLinkMessage(io.tx, SBM.LINKMGMT_ADAPTER0_REQ_DISABLE)
  val queuedL1 = new QueuedLinkMessage(io.tx, SBM.LINKMGMT_ADAPTER0_REQ_L1)
  val queuedL2 = new QueuedLinkMessage(io.tx, SBM.LINKMGMT_ADAPTER0_REQ_L2)

  // Request has left on RDI, so it can get a response
  val leftReqActive = RegInit(false.B)
  val leftReqLinkReset = RegInit(false.B)
  val leftReqDisable = RegInit(false.B)
  val leftReqPm = RegInit(false.B)

  // After a Retrain the remote still owes a response to a request that has
  // left. The next request waits for it, as only one may be open, but it
  // doesn't count for the next entry.
  val rspActiveComes = io.rx.valid &&
    AdapterLinkMsg.isRegular(io.rx.bits, SBM.LINKMGMT_ADAPTER0_RSP_ACTIVE)
  val openReqActive = RegInit(false.B)
  when(io.activeLost) {
    openReqActive := false.B
  }.elsewhen(queuedActive.left) {
    openReqActive := true.B
  }.elsewhen(rspActiveComes) {
    openReqActive := false.B
  }

  // Spec asks for 2 us between a PMNAK and the next request. The register
  // breaks a long path.
  val retryWidth = math.max(1, log2Ceil(sbParams.pmRetryFloorCycles))
  val retryLeft = RegInit(0.U(retryWidth.W))
  val retryHeld = RegInit(false.B)

  // ===========================================================================
  // Request priority and transmit
  // ===========================================================================
  // The sent flags stay set, so a lower request still follows a higher one
  val wantDisable =
    io.reqDisable && !sentReqDisable && !queuedDisable.waiting
  val wantLinkReset =
    io.reqLinkReset && !sentReqLinkReset && !queuedLinkReset.waiting

  val wantActive = io.reqActive && !io.goesDown && !sentReqActive &&
    !queuedActive.waiting
  val wantPm = (io.reqL1 || io.reqL2) && !sentReqPm && !retryHeld &&
    !Mux(io.reqL2, queuedL2.waiting, queuedL1.waiting)

  val awaitingDisable = sentReqDisable && !rcvdRspDisable
  val awaitingLinkReset = sentReqLinkReset && !rcvdRspLinkReset
  val awaitingActive = sentReqActive && !rcvdRspActive

  // Queued Active request can leave at any time
  val activeOut = awaitingActive || openReqActive || queuedActive.waiting
  val busy = awaitingDisable || awaitingLinkReset || activeOut || sentReqPm

  val kind = WireDefault(AdapterLSMRequest.none)
  val message = WireDefault(0.U(sbParams.sbNodeMsgWidth.W))
  when(wantDisable) {
    kind := AdapterLSMRequest.disable
    message := AdapterLinkMsg.create(SBM.LINKMGMT_ADAPTER0_REQ_DISABLE)
  }.elsewhen(wantLinkReset) {
    kind := AdapterLSMRequest.linkReset
    message := AdapterLinkMsg.create(SBM.LINKMGMT_ADAPTER0_REQ_LINKRESET)
  }.elsewhen(wantActive) {
    kind := AdapterLSMRequest.active
    message := AdapterLinkMsg.create(SBM.LINKMGMT_ADAPTER0_REQ_ACTIVE)
  }.elsewhen(wantPm) {
    kind := Mux(io.reqL2, AdapterLSMRequest.l2, AdapterLSMRequest.l1)
    message := Mux(
      io.reqL2,
      AdapterLinkMsg.create(SBM.LINKMGMT_ADAPTER0_REQ_L2),
      AdapterLinkMsg.create(SBM.LINKMGMT_ADAPTER0_REQ_L1)
    )
  }

  val allowed = Mux(
    kind === AdapterLSMRequest.linkReset || kind === AdapterLSMRequest.disable,
    io.downAllowed,
    io.activeAllowed
  )
  io.tx.valid := (kind =/= AdapterLSMRequest.none) && !busy && allowed
  io.tx.bits := message
  val accepted = io.tx.valid && io.tx.rdy

  // LSM stays in LinkReset or Disabled until this request has its response,
  // as only one may be open
  io.downRequestOut := awaitingDisable || awaitingLinkReset ||
    (io.tx.valid && (kind === AdapterLSMRequest.linkReset ||
      kind === AdapterLSMRequest.disable))

  when(accepted) {
    switch(kind) {
      is(AdapterLSMRequest.disable) { sentReqDisable := true.B }
      is(AdapterLSMRequest.linkReset) { sentReqLinkReset := true.B }
      is(AdapterLSMRequest.active) { sentReqActive := true.B }
      is(AdapterLSMRequest.l1) { sentReqPm := true.B; sentReqL2 := false.B }
      is(AdapterLSMRequest.l2) { sentReqPm := true.B; sentReqL2 := true.B }
    }
  }

  val activeLeaves = sentReqActive && queuedActive.left
  val linkResetLeaves = sentReqLinkReset && queuedLinkReset.left
  val disableLeaves = sentReqDisable && queuedDisable.left
  val pmLeaves = sentReqPm && Mux(sentReqL2, queuedL2.left, queuedL1.left)
  val requestLeaves =
    queuedActive.left || linkResetLeaves || disableLeaves || pmLeaves
  when(activeLeaves) { leftReqActive := true.B }
  when(linkResetLeaves) { leftReqLinkReset := true.B }
  when(disableLeaves) { leftReqDisable := true.B }
  when(pmLeaves) { leftReqPm := true.B }

  // ===========================================================================
  // Responses
  // ===========================================================================
  val rx = io.rx.bits
  val pmNak = io.rx.valid && leftReqPm &&
    AdapterLinkMsg.isRegular(rx, SBM.LINKMGMT_ADAPTER0_RSP_PMNAK)
  val pmRsp = io.rx.valid && leftReqPm && Mux(
    sentReqL2,
    AdapterLinkMsg.isRegular(rx, SBM.LINKMGMT_ADAPTER0_RSP_L2),
    AdapterLinkMsg.isRegular(rx, SBM.LINKMGMT_ADAPTER0_RSP_L1)
  )

  when(pmNak || pmRsp) {
    sentReqPm := false.B
    leftReqPm := false.B
  }

  // Request of the remote for power management ends the wait
  when(pmNak) {
    retryLeft := (sbParams.pmRetryFloorCycles - 1).U
    retryHeld := true.B
  }.elsewhen(io.peerAskedPm) {
    retryLeft := 0.U
    retryHeld := false.B
  }.elsewhen(retryLeft =/= 0.U) {
    retryLeft := retryLeft - 1.U
  }.otherwise {
    retryHeld := false.B
  }

  // Counts only while its request is open. An unexpected response says nothing
  // about the remote's receiver.
  val rspLinkResetComes = io.rx.valid && leftReqLinkReset &&
    AdapterLinkMsg.isRegular(rx, SBM.LINKMGMT_ADAPTER0_RSP_LINKRESET)
  val rspDisableComes = io.rx.valid && leftReqDisable &&
    AdapterLinkMsg.isRegular(rx, SBM.LINKMGMT_ADAPTER0_RSP_DISABLE)
  when(leftReqActive && rspActiveComes) {
    rcvdRspActive := true.B
  }
  when(rspLinkResetComes) {
    rcvdRspLinkReset := true.B
  }
  when(rspDisableComes) {
    rcvdRspDisable := true.B
  }
  io.rspDownComes := rspLinkResetComes || rspDisableComes

  // Only a Stall for the open request restarts the timeout, or the remote could
  // prevent it forever
  val stallSeen = io.rx.valid && (
    openReqActive &&
      AdapterLinkMsg.isStall(rx, SBM.LINKMGMT_ADAPTER0_RSP_ACTIVE) ||
      leftReqLinkReset && awaitingLinkReset &&
      AdapterLinkMsg.isStall(rx, SBM.LINKMGMT_ADAPTER0_RSP_LINKRESET) ||
      leftReqDisable && awaitingDisable &&
      AdapterLinkMsg.isStall(rx, SBM.LINKMGMT_ADAPTER0_RSP_DISABLE) ||
      leftReqPm && (
        AdapterLinkMsg.isStall(rx, SBM.LINKMGMT_ADAPTER0_RSP_PMNAK) ||
          Mux(
            sentReqL2,
            AdapterLinkMsg.isStall(rx, SBM.LINKMGMT_ADAPTER0_RSP_L2),
            AdapterLinkMsg.isStall(rx, SBM.LINKMGMT_ADAPTER0_RSP_L1)
          )
      )
  )

  // 8 ms from the offer, and again from when the request leaves. A Stall in the
  // last cycle still counts, and a Retrain doesn't stop the time. Once a down
  // state is agreed, a missing response to Active must not lead to LinkError.
  val clearsOutstanding = (activeOut && (io.activeLost || io.goesDown)) ||
    (io.clearActive && awaitingActive && !openReqActive) ||
    (io.clearDown && (awaitingLinkReset || awaitingDisable)) ||
    (io.clearPm && sentReqPm)

  // Next request can follow directly and has its own timeout
  val offered = io.tx.valid && !RegNext(busy, false.B)
  val requestWaiting = (busy || offered) && !requestLeaves && !stallSeen &&
    !clearsOutstanding
  val requestTimer = PhyTimers.cyclesWaited(requestWaiting)
  io.timeout := requestWaiting &&
    PhyTimers.expired(requestTimer, io.timeoutCycles)

  when(io.clearActive) {
    sentReqActive := false.B
    leftReqActive := false.B
    rcvdRspActive := false.B
  }
  when(io.clearDown) {
    sentReqLinkReset := false.B
    sentReqDisable := false.B
    leftReqLinkReset := false.B
    leftReqDisable := false.B
    rcvdRspLinkReset := false.B
    rcvdRspDisable := false.B
  }
  when(io.clearPm) {
    sentReqPm := false.B
    leftReqPm := false.B
  }

  io.sentReqActive := sentReqActive
  io.leftReqActive := leftReqActive
  io.sentReqLinkReset := sentReqLinkReset
  io.sentReqDisable := sentReqDisable
  io.rcvdRspActive := rcvdRspActive
  io.rcvdRspLinkReset := rcvdRspLinkReset
  io.rcvdRspDisable := rcvdRspDisable
  io.sentReqPm := sentReqPm
  io.rcvdPmNak := pmNak
  io.rcvdRspPm := pmRsp
  io.outstanding := Mux(
    awaitingDisable,
    AdapterLSMRequest.disable,
    Mux(
      awaitingLinkReset,
      AdapterLSMRequest.linkReset,
      Mux(
        activeOut,
        AdapterLSMRequest.active,
        Mux(
          sentReqPm,
          Mux(sentReqL2, AdapterLSMRequest.l2, AdapterLSMRequest.l1),
          Mux(io.tx.valid, kind, AdapterLSMRequest.none)
        )
      )
    )
  )
}

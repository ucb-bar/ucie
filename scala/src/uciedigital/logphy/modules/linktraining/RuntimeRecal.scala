package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common.PhyTimers
import edu.berkeley.cs.uciedigital.config.{SidebandParams, UcieTiming}
import edu.berkeley.cs.uciedigital.sideband._

/** Status codes of an answer to a Tx adjustment. */
object RuntimeRecalStatus {
  // MsgInfo of 0 would send the Status encoding 00b, which is reserved
  def driftNotCompensated = 2.U(2.W)
  def stall = 3.U(2.W)
}

/** Answers the recalibrations that the remote starts in ACTIVE, and sends Track
  * for its Receiver.
  *
  *   - Requests are answered in every state in which the sideband is up, as the
  *     remote can be in ACTIVE for about the time of one message while this die
  *     isn't.
  *   - Track is sent only in ACTIVE, from when our answer has left the die
  *     until the remote is done. `sidebandTxCount` has to count every word of
  *     ours that the sideband takes, or Track could start before that answer.
  */
class RuntimeRecalResponder(sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val inActive = Input(Bool())

    // Sideband transfers packets. Until then every word belongs to the
    // LTSM.
    val sidebandUp = Input(Bool())
    val sidebandTxCount = Input(new SidebandTxCount)
    val recalInProgress = Output(Bool())
    val patternSbLaneIo = new SidebandLaneIO(sbParams)
    val adjustSbLaneIo = new SidebandLaneIO(sbParams)
  })

  // Remote may finish before it has our init resp, so each message has its
  // own exchanger
  val initExch = Module(
    new SidebandMessageExchanger(
      sbParams,
      readsReply = false,
      readsSent = false
    )
  )
  val doneExch = Module(
    new SidebandMessageExchanger(
      sbParams,
      readsReply = false,
      readsSent = false
    )
  )
  val adjustExch = Module(
    new SidebandMessageExchanger(
      sbParams,
      readsReply = false,
      readsSent = false
    )
  )
  adjustExch.io.sbLaneIo <> io.adjustSbLaneIo

  // The two never send at the same time, as the init resp has to leave first
  val patternExchs = Seq(initExch, doneExch)
  patternExchs.foreach { x =>
    x.io.sbLaneIo.rx.valid := io.patternSbLaneIo.rx.valid
    x.io.sbLaneIo.rx.bits := io.patternSbLaneIo.rx.bits
    x.io.sbLaneIo.tx.ready := io.patternSbLaneIo.tx.ready
  }
  io.patternSbLaneIo.rx.ready := patternExchs
    .map(_.io.sbLaneIo.rx.ready)
    .reduce(_ || _)
  io.patternSbLaneIo.tx.valid := patternExchs
    .map(_.io.sbLaneIo.tx.valid)
    .reduce(_ || _)
  io.patternSbLaneIo.tx.bits := Mux(
    initExch.io.sbLaneIo.tx.valid,
    initExch.io.sbLaneIo.tx.bits,
    doneExch.io.sbLaneIo.tx.bits
  )

  // From our init resp until the done req is answered or ACTIVE ends
  val tracking = RegInit(false.B)
  when(!io.inActive || doneExch.io.exchDone) {
    tracking := false.B
  }.elsewhen(initExch.io.exchDone) {
    tracking := true.B
  }

  // Init resp still has to pass a queue and the link after it is taken here
  val respOnTheWay =
    io.sidebandTxCount.onTheWay(initExch.io.sbLaneIo.tx.fire)
  val respSent = RegInit(false.B)
  respSent := tracking && (respSent || !respOnTheWay)

  // Pattern stops with the done req, before the done resp is sent
  io.recalInProgress := tracking && respSent && !doneExch.received

  initExch.io.rxRefBitPattern.valid := io.sidebandUp
  initExch.io.rxRefBitPattern.bits := SBM.RECAL_TRACK_PATTERN_INIT_REQ
  initExch.io.req.valid := initExch.received && io.sidebandUp
  initExch.io.req.bits := PhyLinkMsg.create(SBM.RECAL_TRACK_PATTERN_INIT_RESP)
  initExch.io.clear := initExch.io.exchDone || !io.sidebandUp

  doneExch.io.rxRefBitPattern.valid := io.sidebandUp
  doneExch.io.rxRefBitPattern.bits := SBM.RECAL_TRACK_PATTERN_DONE_REQ
  doneExch.io.req.valid := doneExch.received &&
    !initExch.received && io.sidebandUp
  doneExch.io.req.bits := PhyLinkMsg.create(SBM.RECAL_TRACK_PATTERN_DONE_RESP)
  doneExch.io.clear := doneExch.io.exchDone || !io.sidebandUp

  // This design can't adjust its Transmitter, but the remote needs an answer,
  // so Drift not Compensated is sent at once. After the done req this answer is
  // no longer allowed.
  adjustExch.io.rxRefBitPattern.valid := io.sidebandUp
  adjustExch.io.rxRefBitPattern.bits := SBM.RECAL_TRACK_TX_ADJUST_REQ
  adjustExch.io.req.valid := adjustExch.received &&
    !doneExch.received && io.sidebandUp
  adjustExch.io.req.bits := PhyLinkMsg.create(
    SBM.RECAL_TRACK_TX_ADJUST_RESP,
    msgInfo = RuntimeRecalStatus.driftNotCompensated.pad(16)
  )
  adjustExch.io.clear := adjustExch.io.exchDone ||
    doneExch.received || !io.sidebandUp
}

/** Software's control of the recalibration of our Receiver. The vendor enable
  * gates it, and start, adjust and finish are pulses of one cycle.
  */
class RxRecalCtrl extends Bundle {
  val enable = Bool()
  val start = Bool()

  // [8] direction, [7:0] delay in 1/64 UI, as in the adjust req
  val adjust = Valid(UInt(9.W))
  val finish = Bool()
}

/** Progress of the recalibration, and the remote's last answer to an
  * adjustment.
  */
class RxRecalStatus extends Bundle {
  val busy = Bool()

  // Remote sends the pattern, so software may calibrate
  val tracking = Bool()
  val adjustPending = Bool()
  val lastStatus = UInt(2.W)
  val timedOut = Bool()
}

/** Inputs for a build without recalibration by software. */
object RxRecalCtrl {
  def tieOff(c: RxRecalCtrl): Unit = c := 0.U.asTypeOf(c)
}

/** Steps of a recalibration of our Receiver. */
object RuntimeRecalReqState extends ChiselEnum {
  val sIDLE, sINIT, sTRACK, sADJUST, sDONE = Value
}

/** Recalibrates our Receiver in ACTIVE with the remote's Track Lane.
  *
  * Software starts and finishes each recalibration, one at a time, and can
  * request Tx adjustments if TARR was negotiated. It also finishes when ACTIVE
  * ends. A request for the pattern without an answer in time is a fatal error.
  */
class RuntimeRecalRequester(sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val inActive = Input(Bool())
    val tarr = Input(Bool())
    val ctrl = Input(new RxRecalCtrl)
    val status = Output(new RxRecalStatus)

    // Remote's time for each answer, from when the last bit of our request
    // has left, 0 for no limit
    val handshakeTimeout = Input(UInt(UcieTiming.timerWidth.W))
    val sidebandTxCount = Input(new SidebandTxCount)

    // Request for the pattern had no answer in time, which is a fatal error
    val patternTimedOut = Output(Bool())
    val patternSbLaneIo = new SidebandLaneIO(sbParams)
    val adjustSbLaneIo = new SidebandLaneIO(sbParams)
  })

  // Adjust messages can arrive later than those of the pattern, so there
  // are two exchangers
  val patternExch = Module(
    new SidebandMessageExchanger(
      sbParams,
      readsReply = false
    )
  )
  val adjustExch = Module(
    new SidebandMessageExchanger(
      sbParams,
      readsSent = false,
      readsReceived = false
    )
  )
  SidebandMessageExchanger.tieOff(patternExch)
  SidebandMessageExchanger.tieOff(adjustExch)
  patternExch.io.sbLaneIo <> io.patternSbLaneIo
  adjustExch.io.sbLaneIo <> io.adjustSbLaneIo

  val currentState = RegInit(RuntimeRecalReqState.sIDLE)
  val nextState = WireInit(currentState)
  currentState := nextState
  patternExch.io.clear := currentState =/= nextState

  val wasActive = RegNext(io.inActive, false.B)
  val leftActive = wasActive && !io.inActive

  // Init and done resps have no Stall encoding, so they have to arrive in
  // time. If they don't, the Link goes down, which also ends the recalibration.
  // Only the adjust req may stay without an answer.
  val patternWaiting =
    patternExch.sent && !patternExch.received
  val patternOnTheWay =
    io.sidebandTxCount.onTheWay(patternExch.io.sbLaneIo.tx.fire)
  val patternWait = PhyTimers.cyclesWaited(patternWaiting && !patternOnTheWay)
  io.patternTimedOut := patternWaiting &&
    PhyTimers.expired(patternWait, io.handshakeTimeout)

  // Sent once. A Stall only restarts the wait for the answer.
  val adjustBits = RegInit(0.U(9.W))
  val adjustSent = RegInit(false.B)
  val adjustOnTheWay =
    io.sidebandTxCount.onTheWay(adjustExch.io.sbLaneIo.tx.fire)
  val lastStatus = RegInit(0.U(2.W))
  val timedOut = RegInit(false.B)
  val adjustAge = RegInit(0.U(UcieTiming.timerWidth.W))
  val adjustClear = WireDefault(false.B)
  adjustExch.io.clear := adjustClear

  io.status.busy := currentState =/= RuntimeRecalReqState.sIDLE
  io.status.tracking := currentState === RuntimeRecalReqState.sTRACK ||
    currentState === RuntimeRecalReqState.sADJUST
  io.status.adjustPending := currentState === RuntimeRecalReqState.sADJUST
  io.status.lastStatus := lastStatus
  io.status.timedOut := timedOut

  // Taken in sADJUST and in sDONE, where the spec ignores it
  val adjustResp = adjustExch.reply.valid
  val adjustStatus = adjustExch.reply.bits(41, 40)
  when(adjustResp) {
    lastStatus := adjustStatus
  }

  switch(currentState) {
    is(RuntimeRecalReqState.sIDLE) {
      // Track Receiver is on throughout ACTIVE
      when(io.ctrl.enable && io.ctrl.start && io.inActive) {
        timedOut := false.B
        nextState := RuntimeRecalReqState.sINIT
      }
    }
    is(RuntimeRecalReqState.sINIT) {
      patternExch.io.req.valid := io.inActive
      patternExch.io.req.bits := PhyLinkMsg.create(
        SBM.RECAL_TRACK_PATTERN_INIT_REQ
      )
      patternExch.io.rxRefBitPattern.valid := true.B
      patternExch.io.rxRefBitPattern.bits := SBM.RECAL_TRACK_PATTERN_INIT_RESP

      when(patternExch.io.exchDone) {
        nextState := RuntimeRecalReqState.sTRACK
      }

      // Once the request has left, the remote may send the pattern, so the
      // recalibration has to be finished
      when(leftActive) {
        nextState := Mux(
          patternExch.sent,
          RuntimeRecalReqState.sDONE,
          RuntimeRecalReqState.sIDLE
        )
      }
    }
    is(RuntimeRecalReqState.sTRACK) {
      when(leftActive || io.ctrl.finish) {
        nextState := RuntimeRecalReqState.sDONE
      }.elsewhen(io.ctrl.adjust.valid && io.tarr && io.inActive) {
        adjustBits := io.ctrl.adjust.bits
        adjustSent := false.B
        adjustClear := true.B
        nextState := RuntimeRecalReqState.sADJUST
      }
    }
    is(RuntimeRecalReqState.sADJUST) {
      adjustExch.io.req.valid := !adjustSent
      adjustExch.io.req.bits := PhyLinkMsg.create(
        SBM.RECAL_TRACK_TX_ADJUST_REQ,
        msgInfo = adjustBits.pad(16)
      )
      adjustExch.io.rxRefBitPattern.valid := true.B
      adjustExch.io.rxRefBitPattern.bits := SBM.RECAL_TRACK_TX_ADJUST_RESP

      when(adjustExch.io.sbLaneIo.tx.fire) {
        adjustSent := true.B
        adjustAge := 0.U
      }.elsewhen(adjustSent && !adjustOnTheWay && !adjustAge.andR) {
        adjustAge := adjustAge + 1.U
      }

      when(adjustResp) {
        adjustAge := 0.U
        adjustClear := true.B
        when(adjustStatus =/= RuntimeRecalStatus.stall) {
          nextState := RuntimeRecalReqState.sDONE
        }
      }.elsewhen(
        adjustSent && PhyTimers.expired(adjustAge, io.handshakeTimeout)
      ) {
        // Timeout here isn't an error and only ends the recalibration
        timedOut := true.B
        nextState := RuntimeRecalReqState.sDONE
      }
      when(leftActive || io.ctrl.finish) {
        nextState := RuntimeRecalReqState.sDONE
      }
    }
    is(RuntimeRecalReqState.sDONE) {
      patternExch.io.req.valid := true.B
      patternExch.io.req.bits := PhyLinkMsg.create(
        SBM.RECAL_TRACK_PATTERN_DONE_REQ
      )
      patternExch.io.rxRefBitPattern.valid := true.B
      patternExch.io.rxRefBitPattern.bits := SBM.RECAL_TRACK_PATTERN_DONE_RESP

      // Messages from before the done resp are taken and ignored. This includes
      // the init resp, if ACTIVE ended before it arrived.
      when(
        io.patternSbLaneIo.rx.valid && SBMsgCompare(
          io.patternSbLaneIo.rx.bits.data,
          SBM.RECAL_TRACK_PATTERN_INIT_RESP
        )
      ) {
        io.patternSbLaneIo.rx.ready := true.B
      }
      adjustExch.io.rxRefBitPattern.valid := true.B
      adjustExch.io.rxRefBitPattern.bits := SBM.RECAL_TRACK_TX_ADJUST_RESP
      adjustClear := adjustResp

      // New ACTIVE follows only from a Retrain, which also ends this
      // recalibration in the remote's responder
      when(patternExch.io.exchDone || !wasActive && io.inActive) {
        nextState := RuntimeRecalReqState.sIDLE
      }
    }
  }

  when(currentState =/= nextState) {
    patternExch.io.req.valid := false.B
    adjustExch.io.req.valid := false.B
  }
}

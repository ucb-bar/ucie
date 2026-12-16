/*
  Runtime Recalibration. The responder sends the Track pattern, and the
  requester asks the remote for it so our Receiver can recalibrate
 */

package edu.berkeley.cs.uciedigital.logphy

import edu.berkeley.cs.uciedigital.sideband._
import edu.berkeley.cs.uciedigital.common.UcieTiming
import chisel3._
import chisel3.util._

object RuntimeRecalState extends ChiselEnum {
  val sIDLE, sTRACKING, sFINISH = Value
}

object RuntimeRecalStatus {
  // A MsgInfo of 0 would send the reserved Status encoding 00b
  def driftNotCompensated = 2.U(2.W)
  def stall = 3.U(2.W)
}

class RuntimeRecalResponder(sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val inActive = Input(Bool())
    val recalInProgress = Output(Bool())
    val patternSbLaneIo = new SidebandLaneIO(sbParams)
    val adjustSbLaneIo = new SidebandLaneIO(sbParams)
  })

  // sTRACKING waits for both a done req and an adjust req, so two exchangers
  val patternExch = Module(new SidebandMessageExchanger(sbParams))
  val adjustExch = Module(new SidebandMessageExchanger(sbParams))

  val currentState = RegInit(RuntimeRecalState.sIDLE)
  val nextState = WireInit(currentState)
  currentState := nextState

  patternExch.io.req.bits := 0.U
  patternExch.io.req.valid := false.B
  patternExch.io.rxRefBitPattern.bits := VecInit(0.U(5.W), 0.U(8.W), 0.U(8.W))
  patternExch.io.rxRefBitPattern.valid := false.B

  // sFINISH waits for the same done req, so keep one taken in the exit cycle
  val keepRef = (currentState === RuntimeRecalState.sTRACKING) &&
    (nextState === RuntimeRecalState.sFINISH)
  patternExch.io.clear := (currentState =/= nextState) && !keepRef
  patternExch.io.sbLaneIo <> io.patternSbLaneIo

  adjustExch.io.req.bits := 0.U
  adjustExch.io.req.valid := false.B
  adjustExch.io.rxRefBitPattern.bits := VecInit(0.U(5.W), 0.U(8.W), 0.U(8.W))
  adjustExch.io.rxRefBitPattern.valid := false.B

  // Clear on completion too, so a second adjust req gets an answer
  adjustExch.io.clear := (currentState =/= nextState) || adjustExch.io.exchDone
  adjustExch.io.sbLaneIo <> io.adjustSbLaneIo

  // The pattern stops on the done req, before the done resp goes out
  io.recalInProgress := (currentState === RuntimeRecalState.sTRACKING) &&
    !patternExch.io.msgReceived

  switch(currentState) {
    is(RuntimeRecalState.sIDLE) {
      // Arm through ACTIVE, as an unarmed message is dropped at once
      patternExch.io.rxRefBitPattern.valid := io.inActive
      patternExch.io.rxRefBitPattern.bits := SBM.RECAL_TRACK_PATTERN_INIT_REQ

      // The pattern starts only once the resp is out
      patternExch.io.req.valid := patternExch.io.msgReceived
      patternExch.io.req.bits := PhyLinkMsg.create(
        SBM.RECAL_TRACK_PATTERN_INIT_RESP
      )

      when(patternExch.io.exchDone) {
        nextState := RuntimeRecalState.sTRACKING
      }
    }
    is(RuntimeRecalState.sTRACKING) {
      patternExch.io.rxRefBitPattern.valid := true.B
      patternExch.io.rxRefBitPattern.bits := SBM.RECAL_TRACK_PATTERN_DONE_REQ

      patternExch.io.req.valid := patternExch.io.msgReceived
      patternExch.io.req.bits := PhyLinkMsg.create(
        SBM.RECAL_TRACK_PATTERN_DONE_RESP
      )

      adjustExch.io.rxRefBitPattern.valid := true.B
      adjustExch.io.rxRefBitPattern.bits := SBM.RECAL_TRACK_TX_ADJUST_REQ

      // We can't adjust our Tx, but the remote needs an answer, so send Drift
      // not Compensated at once
      adjustExch.io.req.valid := adjustExch.io.msgReceived && !patternExch.io.msgReceived
      adjustExch.io.req.bits := PhyLinkMsg.create(
        SBM.RECAL_TRACK_TX_ADJUST_RESP,
        msgInfo = RuntimeRecalStatus.driftNotCompensated.pad(16)
      )

      when(patternExch.io.exchDone) {
        nextState := RuntimeRecalState.sIDLE
      }
    }
    is(RuntimeRecalState.sFINISH) {
      // The done handshake has no ACTIVE condition, so finish it out here
      patternExch.io.rxRefBitPattern.valid := true.B
      patternExch.io.rxRefBitPattern.bits := SBM.RECAL_TRACK_PATTERN_DONE_REQ

      patternExch.io.req.valid := patternExch.io.msgReceived
      patternExch.io.req.bits := PhyLinkMsg.create(
        SBM.RECAL_TRACK_PATTERN_DONE_RESP
      )

      // The sub-state reset also ends it, as the sideband is RAW in RESET
      when(patternExch.io.exchDone || io.inActive) {
        nextState := RuntimeRecalState.sIDLE
      }
    }
  }

  // Use the exit edge, so sFINISH runs once. This last connect wins.
  val wasActive = RegNext(io.inActive, false.B)
  when(wasActive && !io.inActive) {
    nextState := RuntimeRecalState.sFINISH
  }

  when(currentState =/= nextState) {
    patternExch.io.req.valid := false.B
    adjustExch.io.req.valid := false.B
  }
}

// Software's control of a flow our Receiver starts, behind the vendor
// enable. start, adjust and finish are one cycle pulses.
class RxRecalCtrl extends Bundle {
  val enable = Bool()
  val start = Bool()
  // [8] direction, [7:0] delay in 1/64 UI, as the adjust req sends them
  val adjust = Valid(UInt(9.W))
  val finish = Bool()
}

class RxRecalStatus extends Bundle {
  val busy = Bool()
  // The remote sends the pattern, so software may calibrate
  val tracking = Bool()
  val adjustPending = Bool()
  val lastStatus = UInt(2.W)
  val timedOut = Bool()
}

object RxRecalCtrl {
  def tieOff(c: RxRecalCtrl): Unit = c := 0.U.asTypeOf(c)
}

object RuntimeRecalReqState extends ChiselEnum {
  val sIDLE, sINIT, sTRACK, sADJUST, sDONE = Value
}

// Software starts each flow, may ask for Tx adjustments when TARR was
// negotiated, and finishes it
class RuntimeRecalRequester(
    sbParams: SidebandParams,
    timeoutCycles: Int = UcieTiming.trainingTimeoutCycles
) extends Module {
  val io = IO(new Bundle {
    val inActive = Input(Bool())
    val tarr = Input(Bool())
    val ctrl = Input(new RxRecalCtrl)
    val status = Output(new RxRecalStatus)
    val patternSbLaneIo = new SidebandLaneIO(sbParams)
    val adjustSbLaneIo = new SidebandLaneIO(sbParams)
  })

  // The adjust lane can trail the pattern lane, so two exchangers
  val patternExch = Module(new SidebandMessageExchanger(sbParams))
  val adjustExch = Module(new SidebandMessageExchanger(sbParams))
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

  // The adjust req goes out once, and a Stall rearms only the receive
  val adjustBits = RegInit(0.U(9.W))
  val adjustSent = RegInit(false.B)
  val lastStatus = RegInit(0.U(2.W))
  val timedOut = RegInit(false.B)
  val timeoutWidth = log2Ceil(timeoutCycles + 1)
  val adjustAge = RegInit(0.U(timeoutWidth.W))
  val adjustClear = WireDefault(false.B)
  adjustExch.io.clear := adjustClear

  io.status.busy := currentState =/= RuntimeRecalReqState.sIDLE
  io.status.tracking := currentState === RuntimeRecalReqState.sTRACK ||
    currentState === RuntimeRecalReqState.sADJUST
  io.status.adjustPending := currentState === RuntimeRecalReqState.sADJUST
  io.status.lastStatus := lastStatus
  io.status.timedOut := timedOut

  // Taken in sADJUST and, as the spec ignores it, in sDONE
  val adjustResp = adjustExch.io.resp.valid
  val adjustStatus = adjustExch.io.resp.bits(41, 40)
  when(adjustResp) {
    lastStatus := adjustStatus
  }

  switch(currentState) {
    is(RuntimeRecalReqState.sIDLE) {
      // The Track Receiver is on throughout ACTIVE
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
      // Once the req is out the remote may send the pattern, so finish it
      when(leftActive) {
        nextState := Mux(
          patternExch.io.msgSent,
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
      }.elsewhen(adjustSent && adjustAge =/= timeoutCycles.U) {
        adjustAge := adjustAge + 1.U
      }

      when(adjustResp) {
        adjustAge := 0.U
        adjustClear := true.B
        when(adjustStatus =/= RuntimeRecalStatus.stall) {
          nextState := RuntimeRecalReqState.sDONE
        }
      }.elsewhen(adjustSent && adjustAge === timeoutCycles.U) {
        // Timing out here is no error, it only ends the flow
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

      // An adjust resp the remote sent first is taken and ignored
      adjustExch.io.rxRefBitPattern.valid := true.B
      adjustExch.io.rxRefBitPattern.bits := SBM.RECAL_TRACK_TX_ADJUST_RESP
      adjustClear := adjustResp

      // A new ACTIVE comes only through a retrain, which the remote's
      // responder also ends this flow in.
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

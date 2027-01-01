package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.SidebandParams
import edu.berkeley.cs.uciedigital.sideband._

/** Initializes the sideband for a Standard Package.
  *
  *   - Requester sends the clock pattern, 1 ms on and 1 ms off, until it
  *     detects the remote's pattern, and then four more patterns. After that it
  *     sends Out of Reset until both sides have received it, and then the done
  *     req.
  *   - These words don't pass the sideband switch, so parity, source and
  *     destination are checked here, and a bad word is ignored.
  *   - `txWordStarts` and `txIdle` have to describe the link itself, or the
  *     four patterns and the pause are counted wrong.
  *   - There is no timeout here, so the LTSM has to end an attempt without an
  *     answer.
  */
class SBInitSM(sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val fsmCtrl = new SubFsmControlIO()
    val parityError = Output(Bool())
    val routeError = Output(Bool())
    val txWordStarts = Input(Bool())
    val txIdle = Input(Bool())
    val requesterSbLaneIo = new SidebandLaneIO(sbParams)
    val responderSbLaneIo = new SidebandLaneIO(sbParams)
  })

  val requester = Module(new SBInitRequester(sbParams))
  val responder = Module(new SBInitResponder(sbParams))

  requester.io.start := io.fsmCtrl.start
  requester.io.txWordStarts := io.txWordStarts
  requester.io.txIdle := io.txIdle
  responder.io.start := requester.io.outOfReset

  // Wrong parity, or an invalid source or destination, is a fatal error (UIE)
  io.parityError := requester.io.parityError || responder.io.parityError
  io.routeError := requester.io.routeError || responder.io.routeError
  io.requesterSbLaneIo <> requester.io.sbLaneIo
  io.responderSbLaneIo <> responder.io.sbLaneIo

  // SBINIT has no sub-states and no Stall, and a timeout is its only error
  io.fsmCtrl.substateTransitioning := false.B
  io.fsmCtrl.error := false.B
  io.fsmCtrl.stallReceived := false.B
  io.fsmCtrl.done := requester.io.done && responder.io.done
}

/** Steps of the requester in their order. */
object SBInitStateRequester extends ChiselEnum {
  val sPATTERN, sOUT_OF_RESET, sSBINIT_DONE_MSG = Value
}

/** Sends the pattern, Out of Reset and the done req. */
class SBInitRequester(sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val start = Input(Bool())
    val done = Output(Bool())
    val parityError = Output(Bool())
    val routeError = Output(Bool())
    val txWordStarts = Input(Bool())
    val txIdle = Input(Bool())
    val sbLaneIo = new SidebandLaneIO(sbParams)
    val outOfReset = Output(Bool())
  })

  val sbInitClkPattern =
    PatternDefs.sbInitClock.U(64.W)

  // Sent for 1 ms and paused for 1 ms until the timeout
  val oneMsCycles = sbParams.sbInitPhaseCycles

  // Counted in cycles, as 1 ms is a fixed time while a RAW word takes 96 UI
  val sendPatternCounter = RegInit(0.U(log2Ceil(oneMsCycles).W))

  // Patterns that were passed on but haven't started on the link. From the
  // detection on, this counts all that start after it. Those already waiting
  // are part of the four that the spec requires.
  val patternsToCome = RegInit(0.U(3.W))
  val isSendingPattern = RegInit(true.B)
  val detectPatternCounter = RegInit(0.U(2.W))
  val patternDetected = Wire(Bool())

  patternDetected := detectPatternCounter === 2.U

  // Patterns that were passed on earlier continue into the 1 ms pause, so the
  // pause is measured from when the link is low
  val halfRuns = isSendingPattern || io.txIdle
  val halfEnds = halfRuns && sendPatternCounter === (oneMsCycles - 1).U
  isSendingPattern := (halfEnds ^ isSendingPattern) || patternDetected

  val outOfResetDetected = WireInit(false.B)

  // Remote sends Out of Reset until it receives ours, so at least one is
  // sent even after the remote's has arrived
  val outOfResetSeen = RegInit(false.B)
  val outOfResetSent = RegInit(false.B)

  val msgSent = RegInit(false.B)
  val msgReceived = RegInit(false.B)

  val currentState = RegInit(SBInitStateRequester.sPATTERN)
  val nextState = WireInit(currentState)

  io.sbLaneIo.rx.ready := false.B
  io.sbLaneIo.tx.valid := false.B
  io.sbLaneIo.tx.bits.data := 0.U

  // In RAW mode the receiver checks neither parity nor destination
  val rxParityOk = !SidebandParity.check(io.sbLaneIo.rx.bits.data).any
  val rxRouteOk = !SidebandSwitch.misroutedRaw(io.sbLaneIo.rx.bits.data)
  val rxOk = rxParityOk && rxRouteOk
  val rxOutOfReset = io.sbLaneIo.rx.valid &&
    SBMsgCompare(io.sbLaneIo.rx.bits.data, SBM.SBINIT_OUT_OF_RESET)
  val rxDoneResp = io.sbLaneIo.rx.valid &&
    SBMsgCompare(io.sbLaneIo.rx.bits.data, SBM.SBINIT_DONE_RESP) &&
    SBMsgField.msgInfo(io.sbLaneIo.rx.bits.data) === 0.U

  // After the detection every word except the pattern is a packet, whatever its
  // codes are, as CP has to detect a wrong MsgCode
  val rxPacket = io.sbLaneIo.rx.valid &&
    (io.sbLaneIo.rx.bits.data(63, 0) =/= sbInitClkPattern) &&
    (patternDetected || currentState =/= SBInitStateRequester.sPATTERN)
  io.parityError := rxPacket && !rxParityOk
  io.routeError := rxPacket && rxParityOk && !rxRouteOk

  io.outOfReset := currentState === SBInitStateRequester.sSBINIT_DONE_MSG

  io.done := msgSent && msgReceived

  currentState := nextState
  switch(currentState) {
    is(SBInitStateRequester.sPATTERN) {
      when(io.start) {
        io.sbLaneIo.rx.ready := true.B

        // Detection needs 128 UI of the pattern, which are two matching RAW
        // words in a row
        when(io.sbLaneIo.rx.valid && !patternDetected) {
          when(io.sbLaneIo.rx.bits.data(63, 0) === sbInitClkPattern) {
            when(detectPatternCounter =/= 2.U) {
              detectPatternCounter := detectPatternCounter + 1.U
            }
          }.otherwise {
            detectPatternCounter := 0.U
          }
        }

        // State changes a cycle late, so the count prevents a fifth word
        io.sbLaneIo.tx.valid := isSendingPattern && (patternsToCome =/= 4.U)
        io.sbLaneIo.tx.bits.data := Cat(0.U(64.W), sbInitClkPattern)

        when(!patternDetected) {
          sendPatternCounter :=
            Mux(halfRuns && !halfEnds, sendPatternCounter + 1.U, 0.U)
        }

        val oneStarts =
          io.txWordStarts && !patternDetected && patternsToCome =/= 0.U
        patternsToCome := patternsToCome + io.sbLaneIo.tx.fire - oneStarts

        when(patternDetected && patternsToCome === 4.U) {
          nextState := SBInitStateRequester.sOUT_OF_RESET
        }
      }
    }
    is(SBInitStateRequester.sOUT_OF_RESET) {
      io.sbLaneIo.rx.ready := true.B
      when(rxOutOfReset && rxOk) { outOfResetDetected := true.B }

      when(outOfResetDetected) { outOfResetSeen := true.B }
      val stop = (outOfResetSeen || outOfResetDetected) && outOfResetSent

      // One at a time, or those in the queue would still be sent after the
      // remote's message has arrived
      io.sbLaneIo.tx.valid := !stop && io.txIdle
      when(io.sbLaneIo.tx.ready) {
        // Standard Package has one pair of sideband Lanes, so a completed
        // detection means that CKSB sampled DATASB, which is Result 0001b
        io.sbLaneIo.tx.bits.data :=
          PhyLinkMsg.create(SBM.SBINIT_OUT_OF_RESET, msgInfo = 1.U(16.W))
      }
      when(io.sbLaneIo.tx.fire) { outOfResetSent := true.B }

      when(stop) {
        nextState := SBInitStateRequester.sSBINIT_DONE_MSG
      }
    }
    is(SBInitStateRequester.sSBINIT_DONE_MSG) {
      io.sbLaneIo.tx.valid := !msgSent
      when(!msgSent && io.sbLaneIo.tx.ready) {
        io.sbLaneIo.tx.bits.data := PhyLinkMsg.create(SBM.SBINIT_DONE_REQ)
        msgSent := true.B
      }

      when(!msgReceived && rxDoneResp) {
        io.sbLaneIo.rx.ready := rxOk
        msgReceived := rxOk
      }
    }
  }
}

/** Answers the done req. */
class SBInitResponder(sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val start = Input(Bool())
    val done = Output(Bool())
    val parityError = Output(Bool())
    val routeError = Output(Bool())
    val sbLaneIo = new SidebandLaneIO(sbParams)
  })

  val msgSent = RegInit(false.B)
  val msgReceived = RegInit(false.B)

  val rxParityOk = !SidebandParity.check(io.sbLaneIo.rx.bits.data).any
  val rxRouteOk = !SidebandSwitch.misroutedRaw(io.sbLaneIo.rx.bits.data)
  val rxOk = rxParityOk && rxRouteOk
  val rxDoneReq =
    SBMsgCompare(io.sbLaneIo.rx.bits.data, SBM.SBINIT_DONE_REQ) &&
      SBMsgField.msgInfo(io.sbLaneIo.rx.bits.data) === 0.U
  val rxOutOfReset =
    SBMsgCompare(io.sbLaneIo.rx.bits.data, SBM.SBINIT_OUT_OF_RESET)
  io.parityError := false.B
  io.routeError := false.B

  io.done := msgSent
  io.sbLaneIo.rx.ready := false.B
  io.sbLaneIo.tx.valid := false.B
  io.sbLaneIo.tx.bits.data := 0.U

  when(io.start) {
    // Remote repeats Out of Reset, so it is also taken here
    when(!msgReceived && io.sbLaneIo.rx.valid) {
      io.sbLaneIo.rx.ready := (rxDoneReq || rxOutOfReset) && rxOk
      msgReceived := rxDoneReq && rxOk
      io.parityError := (rxDoneReq || rxOutOfReset) && !rxParityOk
      io.routeError := (rxDoneReq || rxOutOfReset) && rxParityOk && !rxRouteOk
    }

    io.sbLaneIo.tx.valid := msgReceived && !msgSent
    when(msgReceived && io.sbLaneIo.tx.ready) {
      io.sbLaneIo.tx.bits.data := PhyLinkMsg.create(SBM.SBINIT_DONE_RESP)
      msgSent := true.B
    }
  }
}

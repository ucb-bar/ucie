package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.{AfeParams, SidebandParams}
import edu.berkeley.cs.uciedigital.sideband._

/** Ports of the requester. */
class RxInitPtTestRequesterInterfaceIO(afeParams: AfeParams) extends Bundle {
  val done = Input(Bool())
  val ptTestResults = Flipped(Valid(new D2CTestResults(afeParams.mbLanes)))

  val start = Output(Bool())
  val linkTrainingParameters = Flipped(new LinkOperationParameters)
  val patternType = Output(PatternSelect())
}

/** Requester of the Receiver initiated point test, for our Receiver. A rising
  * edge of `start` starts the test with the pattern and the settings of that
  * cycle. The pattern reader starts before the remote may send.
  */
class RxD2CPointTestRequester(afeParams: AfeParams, sbParams: SidebandParams)
    extends Module {
  val io = IO(new Bundle {
    val start = Input(Bool())
    val done = Output(Bool())
    val sbLaneIo = new SidebandLaneIO(sbParams)
    val patternType = Input(PatternSelect())
    val patternReaderIo = Flipped(new PatternReaderClientIO(afeParams.mbLanes))
    val usingPatternReader = Output(Bool())
    val linkTrainingParameters = new LinkOperationParameters
    val rxInitPtTestLocalResults =
      Output(Valid(new D2CTestResults(afeParams.mbLanes)))
    val rxHold = Output(Bool())
  })

  val sbMsgExchanger = Module(
    new SidebandMessageExchanger(
      sbParams,
      readsReply = false,
      readsSent = false
    )
  )

  val patternTypeReg = RegInit(PatternSelect.VALTRAIN)
  val comparisonModeReg = RegInit(0.U(1.W))
  val maxErrorThresholdReg = RegInit(0.U(16.W))
  val burstModeReg = RegInit(false.B)
  val patternUiReg = RegInit(0.U(16.W))
  val idleUiReg = RegInit(0.U(LinkOperationParameters.idleUiWidth.W))
  val iterationCountReg = RegInit(0.U(16.W))

  val numStates = 4
  val currentState = RegInit(0.U(log2Ceil(numStates).W))
  val nextState = WireInit(currentState)

  SidebandMessageExchanger.tieOff(sbMsgExchanger)
  sbMsgExchanger.io.clear := currentState =/= nextState
  sbMsgExchanger.io.sbLaneIo <> io.sbLaneIo

  val rxInitPtTestLocalResults = WireInit(
    0.U.asTypeOf(new D2CTestResults(afeParams.mbLanes))
  )
  rxInitPtTestLocalResults.validPass :=
    io.patternReaderIo.resp.bits.validStatus
  rxInitPtTestLocalResults.cumulative.valid := comparisonModeReg.asBool
  rxInitPtTestLocalResults.cumulative.bits :=
    io.patternReaderIo.resp.bits.aggregateStatus
  for (i <- 0 until afeParams.mbLanes) {
    rxInitPtTestLocalResults.lanes(i) :=
      io.patternReaderIo.resp.bits.perLaneStatusBits(i)
  }

  val resultValid = RegInit(false.B)
  val resultReg = RegInit(0.U.asTypeOf(new D2CTestResults(afeParams.mbLanes)))

  io.rxInitPtTestLocalResults.valid := resultValid
  io.rxInitPtTestLocalResults.bits := resultReg

  io.patternReaderIo.req.valid := false.B
  io.patternReaderIo.req.bits.patternType := patternTypeReg
  io.patternReaderIo.req.bits.comparisonMode := comparisonModeReg.asTypeOf(
    ComparisonMode()
  )
  io.patternReaderIo.req.bits.errorThreshold := maxErrorThresholdReg

  // Only MBINIT counts consecutive iterations
  io.patternReaderIo.req.bits.doConsecutiveCount := false.B
  io.patternReaderIo.req.bits.burstMode := burstModeReg
  io.patternReaderIo.req.bits.patternUi := patternUiReg
  io.patternReaderIo.req.bits.idleUi := idleUiReg
  io.patternReaderIo.req.bits.iterationCount := iterationCountReg
  io.patternReaderIo.done := false.B
  io.patternReaderIo.resp.ready := false.B

  io.done := false.B

  val inProgress = RegInit(false.B)

  // Stored, so that the start req and this test use the same settings
  val startReqData = RegInit(0.U(64.W))

  // `start` can be a pulse or a level, so its edge is stored
  val startArmed = RegInit(false.B)
  val startPrev = RegNext(io.start, false.B)
  when(io.start && !startPrev && !inProgress) {
    startArmed := true.B

    // MBTrainSM drives patternType for about a cycle, so it is stored
    patternTypeReg := io.patternType
    val reqData =
      LinkOperationParameters.startReqData(io.linkTrainingParameters)
    startReqData := reqData
    comparisonModeReg := io.linkTrainingParameters.comparisonMode
    maxErrorThresholdReg := io.linkTrainingParameters.maxErrorThreshold
    burstModeReg := io.linkTrainingParameters.patternMode.asBool
    val patternMode = LinkOperationParameters.patternModeFromReq(reqData)
    patternUiReg := LinkOperationParameters.patternUi(
      io.patternType,
      patternMode,
      afeParams.mbSerializerRatio
    )
    iterationCountReg := patternMode.iterationCount
    idleUiReg := LinkOperationParameters.idleUi(patternMode)
  }
  io.usingPatternReader := inProgress

  val readerArmed = RegInit(false.B)
  when(currentState =/= nextState) {
    readerArmed := false.B
  }

  // ===========================================================================
  // State machine
  // ===========================================================================
  // High from the start req to the End resp, so that the tuner doesn't change
  // our Rx settings during the test
  io.rxHold := (currentState === 0.U && startArmed) ||
    (currentState =/= 0.U &&
      !(currentState === 3.U && sbMsgExchanger.io.exchDone))

  currentState := nextState
  switch(currentState) {
    is(0.U) {
      when(startArmed) {
        resultValid := false.B
        sbMsgExchanger.io.req.valid := true.B
        sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
          SBM.START_RX_INIT_D2C_POINT_TEST_REQ,
          msgInfo = maxErrorThresholdReg,
          data = startReqData
        )
        sbMsgExchanger.io.rxRefBitPattern.valid := true.B
        sbMsgExchanger.io.rxRefBitPattern.bits := SBM.START_RX_INIT_D2C_POINT_TEST_RESP

        when(sbMsgExchanger.io.exchDone) {
          nextState := 1.U
          inProgress := true.B
          startArmed := false.B
        }
      }
    }
    is(1.U) {
      sbMsgExchanger.io.rxRefBitPattern.valid := true.B
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.LFSR_CLEAR_ERROR_REQ

      // Reader's clock, rxDivClk, starts only with the remote's pattern. So
      // the request enters the crossing before the response is sent, and the
      // reader takes it on the first edges.
      io.patternReaderIo.req.valid :=
        sbMsgExchanger.received && !readerArmed
      when(io.patternReaderIo.req.fire) {
        readerArmed := true.B
      }

      sbMsgExchanger.io.req.valid := readerArmed
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(SBM.LFSR_CLEAR_ERROR_RESP)

      when(sbMsgExchanger.io.exchDone) {
        nextState := 2.U
      }
    }
    is(2.U) {
      sbMsgExchanger.io.rxRefBitPattern.valid := true.B
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.RX_INIT_D2C_TX_COUNT_DONE_REQ

      io.patternReaderIo.done := sbMsgExchanger.received

      // Last words may still be in the crossing, so the done req waits for
      // the final result
      sbMsgExchanger.io.req.valid :=
        io.patternReaderIo.resp.valid && io.patternReaderIo.verdictFinal
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
        SBM.RX_INIT_D2C_TX_COUNT_DONE_RESP
      )

      when(io.patternReaderIo.resp.valid && io.patternReaderIo.verdictFinal) {
        resultValid := true.B
        resultReg := rxInitPtTestLocalResults
      }
      io.rxInitPtTestLocalResults.valid := resultValid

      when(sbMsgExchanger.io.exchDone) {
        io.patternReaderIo.resp.ready := true.B
        nextState := 3.U
      }
    }
    is(3.U) {
      sbMsgExchanger.io.req.valid := true.B
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
        SBM.END_RX_INIT_D2C_POINT_TEST_REQ
      )
      sbMsgExchanger.io.rxRefBitPattern.valid := true.B
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.END_RX_INIT_D2C_POINT_TEST_RESP

      when(sbMsgExchanger.io.exchDone) {
        nextState := 0.U
        io.done := true.B
        inProgress := false.B
        resultValid := false.B
      }
    }
  }

  when(currentState =/= nextState) {
    sbMsgExchanger.io.req.valid := false.B
  }
}

/** Ports of the responder. */
class RxInitPtTestResponderInterfaceIO extends Bundle {
  val start = Output(Bool())
  val patternType = Output(PatternSelect())
}

/** Responder of the Receiver initiated point test, which sends the pattern for
  * the remote's Receiver. It answers the request only once the tuner has set
  * the clock phase that the remote requested, and has the eye center set again
  * at the end.
  */
class RxD2CPointTestResponder(sbParams: SidebandParams) extends Module {
  val io = IO(new Bundle {
    val start = Input(Bool())
    val done = Output(Bool())
    val sbLaneIo = new SidebandLaneIO(sbParams)
    val patternType = Input(PatternSelect())
    val patternWriterIo = Flipped(new PatternWriterIO)
    val usingPatternWriter = Output(Bool())
    val txClockPhase = new TxClockPhaseControlIO
    val txHold = Output(Bool())
  })

  val sbMsgExchanger = Module(
    new SidebandMessageExchanger(
      sbParams,
      readsSent = false
    )
  )

  val patternTypeReg = RegInit(PatternSelect.VALTRAIN)

  // Pattern is for the remote's Receiver, so its start req sets the length
  val patternModeReg = RegInit(PatternModeSetup.fixed)
  val phaseRequest = RegInit(TxClockPhase.Center)
  val phaseRequestValid = RegInit(false.B)
  val phaseApplied = RegInit(false.B)

  val numStates = 4
  val currentState = RegInit(0.U(log2Ceil(numStates).W))
  val nextState = WireInit(currentState)

  SidebandMessageExchanger.tieOff(sbMsgExchanger)
  sbMsgExchanger.io.clear := currentState =/= nextState
  sbMsgExchanger.io.sbLaneIo <> io.sbLaneIo

  io.patternWriterIo.req.bits.patternType := patternTypeReg
  io.patternWriterIo.req.bits.mode := patternModeReg
  io.patternWriterIo.req.valid := false.B
  io.done := false.B

  // Holds until the tuner reports that the phase has settled
  io.txClockPhase.req.valid := phaseRequestValid
  io.txClockPhase.req.bits := phaseRequest
  when(phaseRequestValid && io.txClockPhase.done) {
    phaseRequestValid := false.B
    phaseApplied := true.B
  }

  val inProgress = RegInit(false.B)
  io.usingPatternWriter := inProgress

  when(currentState === 0.U && !io.start) {
    phaseRequestValid := false.B
    phaseApplied := false.B
  }

  // ===========================================================================
  // State machine
  // ===========================================================================
  // High from the requested phase to the End req, except while the tuner
  // changes the phase
  io.txHold := (currentState === 0.U && phaseApplied) ||
    currentState === 1.U || currentState === 2.U ||
    (currentState === 3.U && !sbMsgExchanger.received)

  currentState := nextState
  switch(currentState) {
    is(0.U) {
      when(io.start) {
        sbMsgExchanger.io.rxRefBitPattern.valid := true.B
        sbMsgExchanger.io.rxRefBitPattern.bits := SBM.START_RX_INIT_D2C_POINT_TEST_REQ

        // Local setting applies until the remote's start req arrives
        when(!sbMsgExchanger.received) {
          patternTypeReg := io.patternType
        }
        when(sbMsgExchanger.reply.valid) {
          patternTypeReg := LinkOperationParameters.patternFromReq(
            io.patternType,
            SBMsgField.data(sbMsgExchanger.reply.bits)(2, 0)
          )
          patternModeReg := LinkOperationParameters.patternModeFromReq(
            SBMsgField.data(sbMsgExchanger.reply.bits)
          )
        }

        when(
          sbMsgExchanger.reply.valid && !phaseRequestValid && !phaseApplied
        ) {
          val encodedPhase = sbMsgExchanger.reply.bits(73, 70)
          when(encodedPhase === 0.U) {
            phaseRequest := TxClockPhase.Center
            phaseRequestValid := true.B
          }.elsewhen(encodedPhase === 1.U) {
            phaseRequest := TxClockPhase.LeftEdge
            phaseRequestValid := true.B
          }.elsewhen(encodedPhase === 2.U) {
            phaseRequest := TxClockPhase.RightEdge
            phaseRequestValid := true.B
          }.otherwise {
            // Codes 3h to Fh are undefined. The eye center is the safest
            // point, and a Link that fails there would not have trained in any
            // case.
            phaseRequest := TxClockPhase.Center
            phaseRequestValid := true.B
          }
        }
        when(phaseApplied) {
          sbMsgExchanger.io.req.valid := true.B
          sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
            SBM.START_RX_INIT_D2C_POINT_TEST_RESP
          )
        }
        when(sbMsgExchanger.io.exchDone) {
          nextState := 1.U
          inProgress := true.B
          phaseApplied := false.B
        }
      }
    }
    is(1.U) {
      sbMsgExchanger.io.req.valid := true.B
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(SBM.LFSR_CLEAR_ERROR_REQ)
      sbMsgExchanger.io.rxRefBitPattern.valid := true.B
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.LFSR_CLEAR_ERROR_RESP

      io.patternWriterIo.req.valid := sbMsgExchanger.io.exchDone && io.patternWriterIo.req.ready

      when(io.patternWriterIo.resp.complete) {
        nextState := 2.U
      }
    }
    is(2.U) {
      sbMsgExchanger.io.req.valid := true.B
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
        SBM.RX_INIT_D2C_TX_COUNT_DONE_REQ
      )
      sbMsgExchanger.io.rxRefBitPattern.valid := true.B
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.RX_INIT_D2C_TX_COUNT_DONE_RESP

      when(sbMsgExchanger.io.exchDone) {
        nextState := 3.U
      }
    }
    is(3.U) {
      sbMsgExchanger.io.rxRefBitPattern.valid := true.B
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.END_RX_INIT_D2C_POINT_TEST_REQ

      when(
        sbMsgExchanger.reply.valid && !phaseRequestValid && !phaseApplied
      ) {
        phaseRequest := TxClockPhase.Center
        phaseRequestValid := true.B
      }

      sbMsgExchanger.io.req.valid := sbMsgExchanger.received && phaseApplied
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
        SBM.END_RX_INIT_D2C_POINT_TEST_RESP
      )

      when(sbMsgExchanger.io.exchDone) {
        nextState := 0.U
        io.done := true.B
        inProgress := false.B
        phaseApplied := false.B
      }
    }
  }

  when(currentState =/= nextState) {
    sbMsgExchanger.io.req.valid := false.B
  }
}

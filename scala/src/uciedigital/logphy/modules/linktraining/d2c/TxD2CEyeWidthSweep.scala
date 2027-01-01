package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.{AfeParams, SidebandParams}
import edu.berkeley.cs.uciedigital.sideband._

/** Ports of the requester. */
class TxInitEyeWidthSweepRequesterInterfaceIO(afeParams: AfeParams)
    extends Bundle {
  val done = Input(Bool())
  val eyeSweepTestResults = Flipped(
    Valid(new D2CTestResults(afeParams.mbLanes))
  )

  val start = Output(Bool())
  val linkTrainingParameters = Flipped(new LinkOperationParameters)
  val patternType = Output(PatternSelect())
}

/** Requester of the Transmitter initiated eye width sweep, for our Transmitter.
  *
  * It gets the remote's result for each step and then waits for the tuner,
  * which moves the phase and decides to repeat or to finish. While `txHold` is
  * high, the tuner must not change the timing of our Transmitter, or a step
  * would mix two settings.
  */
class TxD2CEyeWidthSweepRequester(
    afeParams: AfeParams,
    sbParams: SidebandParams
) extends Module {
  val io = IO(new Bundle {
    val start = Input(Bool())
    val patternType = Input(PatternSelect())
    val done = Output(Bool())
    val sbLaneIo = new SidebandLaneIO(sbParams)
    val patternWriterIo = Flipped(new PatternWriterIO)
    val usingPatternWriter = Output(Bool())
    val linkTrainingParameters = new LinkOperationParameters
    val txInitEyeWidthSweepResults =
      Valid(new D2CTestResults(afeParams.mbLanes))
    val decision = Flipped(Decoupled(PhyEyeDecisionKind()))
    val txHold = Output(Bool())
  })

  val sbMsgExchanger = Module(
    new SidebandMessageExchanger(
      sbParams,
      readsSent = false,
      readsReceived = false
    )
  )

  val patternTypeReg = RegInit(PatternSelect.VALTRAIN)
  val comparisonModeReg = RegInit(ComparisonMode.PERLANE)

  val numStates = 4
  val currentState = RegInit(0.U(log2Ceil(numStates).W))
  val nextState = WireInit(currentState)

  SidebandMessageExchanger.tieOff(sbMsgExchanger)
  sbMsgExchanger.io.clear := currentState =/= nextState
  sbMsgExchanger.io.sbLaneIo <> io.sbLaneIo

  val txInitEyeWidthSweepResults = WireInit(
    0.U.asTypeOf(new D2CTestResults(afeParams.mbLanes))
  )

  // MsgInfo[5] is the result of the Valid Lane, MsgInfo[4] that of all Lanes
  // together
  txInitEyeWidthSweepResults.validPass :=
    SBMsgField.msgInfo(sbMsgExchanger.reply.bits)(5)
  txInitEyeWidthSweepResults.cumulative.valid :=
    comparisonModeReg === ComparisonMode.AGGREGATE
  txInitEyeWidthSweepResults.cumulative.bits :=
    SBMsgField.msgInfo(sbMsgExchanger.reply.bits)(4)
  for (i <- 0 until afeParams.mbLanes) {
    txInitEyeWidthSweepResults.lanes(i) :=
      SBMsgField.data(sbMsgExchanger.reply.bits)(i)
  }

  val resultValid = RegInit(false.B)
  val resultsReg = RegInit(0.U.asTypeOf(new D2CTestResults(afeParams.mbLanes)))

  io.txInitEyeWidthSweepResults.valid := resultValid
  io.txInitEyeWidthSweepResults.bits := resultsReg

  val inProgress = RegInit(false.B)

  // Stored, so that the start req and this test use the same settings
  val startReqData = RegInit(0.U(64.W))
  val startReqThreshold = RegInit(0.U(16.W))

  // `start` can be a pulse or a level, so its edge is stored
  val startArmed = RegInit(false.B)
  val startPrev = RegNext(io.start, false.B)
  when(io.start && !startPrev && !inProgress) {
    startArmed := true.B

    // MBTrainSM drives patternType for about a cycle, so it is stored
    patternTypeReg := io.patternType
    startReqData := LinkOperationParameters.startReqData(
      io.linkTrainingParameters
    )
    comparisonModeReg := io.linkTrainingParameters.comparisonMode.asTypeOf(
      ComparisonMode()
    )
    startReqThreshold := io.linkTrainingParameters.maxErrorThreshold
  }

  io.done := false.B
  io.patternWriterIo.req.valid := false.B
  io.patternWriterIo.req.bits.patternType := patternTypeReg
  io.patternWriterIo.req.bits.mode :=
    LinkOperationParameters.patternModeFromReq(startReqData)
  io.usingPatternWriter := inProgress

  io.decision.ready := false.B

  // ===========================================================================
  // State machine
  // ===========================================================================
  // Low from the results resp to the decision, as the tuner then moves the
  // phase
  io.txHold := (currentState === 0.U && startArmed) || currentState === 1.U ||
    (currentState === 2.U && !sbMsgExchanger.io.exchDone)

  currentState := nextState
  switch(currentState) {
    is(0.U) {
      resultValid := false.B
      when(startArmed) {
        sbMsgExchanger.io.req.valid := true.B
        sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
          SBM.START_TX_INIT_D2C_EYE_SWEEP_REQ,
          msgInfo = startReqThreshold,
          data = startReqData
        )
        sbMsgExchanger.io.rxRefBitPattern.valid := true.B
        sbMsgExchanger.io.rxRefBitPattern.bits := SBM.START_TX_INIT_D2C_EYE_SWEEP_RESP

        when(sbMsgExchanger.io.exchDone) {
          nextState := 1.U
          inProgress := true.B
          startArmed := false.B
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
        SBM.TX_INIT_D2C_RESULTS_REQ
      )
      sbMsgExchanger.io.rxRefBitPattern.valid := true.B
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.TX_INIT_D2C_RESULTS_RESP

      when(sbMsgExchanger.reply.valid) {
        resultValid := true.B
        resultsReg := txInitEyeWidthSweepResults
      }

      when(sbMsgExchanger.io.exchDone) {
        io.decision.ready := true.B
        when(io.decision.fire) {
          nextState := Mux(
            io.decision.bits === PhyEyeDecisionKind.Finish,
            3.U,
            1.U
          )
          resultValid := false.B
        }
      }
    }
    is(3.U) {
      sbMsgExchanger.io.req.valid := true.B
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
        SBM.END_TX_INIT_D2C_EYE_SWEEP_REQ
      )
      sbMsgExchanger.io.rxRefBitPattern.valid := true.B
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.END_TX_INIT_D2C_EYE_SWEEP_RESP

      when(sbMsgExchanger.io.exchDone) {
        nextState := 0.U
        io.done := true.B
        inProgress := false.B
      }
    }
  }
}

/** Ports of the responder. */
class TxInitEyeWidthSweepResponderInterfaceIO extends Bundle {
  val start = Output(Bool())
  val patternType = Output(PatternSelect())
}

/** Responder of the Transmitter initiated eye width sweep, which compares the
  * remote's pattern at each step and sends only the final result. While
  * `rxHold` is high, the tuner must not change the timing of our Receiver, or a
  * step would mix two settings.
  */
class TxD2CEyeWidthSweepResponder(
    afeParams: AfeParams,
    sbParams: SidebandParams
) extends Module {
  val io = IO(new Bundle {
    val start = Input(Bool())
    val done = Output(Bool())
    val sbLaneIo = new SidebandLaneIO(sbParams)
    val patternType = Input(PatternSelect())
    val rxLaneMask = Input(UInt(afeParams.mbLanes.W))
    val patternReaderIo = Flipped(new PatternReaderClientIO(afeParams.mbLanes))
    val usingPatternReader = Output(Bool())
    val rxHold = Output(Bool())
  })

  val sbMsgExchanger = Module(new SidebandMessageExchanger(sbParams))

  val numStates = 5
  val currentState = RegInit(0.U(log2Ceil(numStates).W))
  val nextState = WireInit(currentState)

  // State 3 has already taken the LFSR_CLEAR_ERROR_REQ of the next step, so
  // state 1 answers without waiting
  val gotLFSRClearReq = RegInit(
    false.B
  )

  val patternTypeReg = RegInit(PatternSelect.VALTRAIN)
  val comparisonModeReg = RegInit(ComparisonMode.PERLANE)
  val maxErrorThresholdReg = RegInit(0.U(16.W))
  val burstModeReg = RegInit(false.B)
  val patternUiReg = RegInit(0.U(16.W))
  val idleUiReg = RegInit(0.U(LinkOperationParameters.idleUiWidth.W))
  val iterationCountReg = RegInit(0.U(16.W))

  SidebandMessageExchanger.tieOff(sbMsgExchanger)
  sbMsgExchanger.io.clear := currentState =/= nextState
  sbMsgExchanger.io.sbLaneIo.tx <> io.sbLaneIo.tx
  sbMsgExchanger.io.sbLaneIo.rx.valid := io.sbLaneIo.rx.valid
  sbMsgExchanger.io.sbLaneIo.rx.bits.data := io.sbLaneIo.rx.bits.data

  // State 3 waits for one of two messages, so it drives rx.ready itself
  when(currentState === 3.U) {
    io.sbLaneIo.rx.ready := false.B
  }.otherwise {
    io.sbLaneIo.rx.ready := sbMsgExchanger.io.sbLaneIo.rx.ready
  }

  io.done := false.B

  val inProgress = RegInit(false.B)
  io.usingPatternReader := inProgress

  val readerArmed = RegInit(false.B)
  when(currentState =/= nextState) {
    readerArmed := false.B
  }

  io.patternReaderIo.req.valid := false.B
  io.patternReaderIo.req.bits.patternType := patternTypeReg
  io.patternReaderIo.req.bits.comparisonMode := comparisonModeReg
  io.patternReaderIo.req.bits.errorThreshold := maxErrorThresholdReg

  // Only MBINIT counts consecutive iterations
  io.patternReaderIo.req.bits.doConsecutiveCount := false.B
  io.patternReaderIo.req.bits.burstMode := burstModeReg
  io.patternReaderIo.req.bits.patternUi := patternUiReg
  io.patternReaderIo.req.bits.idleUi := idleUiReg
  io.patternReaderIo.req.bits.iterationCount := iterationCountReg
  io.patternReaderIo.done := false.B
  io.patternReaderIo.resp.ready := false.B

  val dataField = Wire(UInt(64.W))
  val msgInfoField = Wire(UInt(16.W))

  val valTrain = patternTypeReg === PatternSelect.VALTRAIN
  val laneBits = io.patternReaderIo.resp.bits.perLaneStatusBits.asUInt

  // Lane whose Receiver is off has received nothing, so it fails
  dataField := Cat(
    0.U((64 - afeParams.mbLanes).W),
    (laneBits | Fill(afeParams.mbLanes, valTrain)) & io.rxLaneMask
  )
  msgInfoField := Cat(
    0.U(10.W),
    io.patternReaderIo.resp.bits.validStatus,
    io.patternReaderIo.resp.bits.aggregateStatus.asUInt,
    0.U(4.W)
  )

  // ===========================================================================
  // State machine
  // ===========================================================================
  // High from our start resp to our End resp, as only the remote's clock
  // changes between steps
  val startTaken =
    currentState === 0.U && io.start && sbMsgExchanger.received
  io.rxHold := startTaken ||
    (currentState =/= 0.U &&
      !(currentState === 4.U && sbMsgExchanger.sent))

  currentState := nextState
  switch(currentState) {
    is(0.U) {
      when(io.start) {
        // Local setting applies until the remote's start req arrives
        when(!sbMsgExchanger.received) {
          patternTypeReg := io.patternType
        }
        when(sbMsgExchanger.reply.valid) {
          patternTypeReg := LinkOperationParameters.patternFromReq(
            io.patternType,
            SBMsgField.data(sbMsgExchanger.reply.bits)(2, 0)
          )
        }
        gotLFSRClearReq := false.B

        sbMsgExchanger.io.rxRefBitPattern.valid := true.B
        sbMsgExchanger.io.rxRefBitPattern.bits := SBM.START_TX_INIT_D2C_EYE_SWEEP_REQ

        when(sbMsgExchanger.reply.valid) {
          maxErrorThresholdReg := SBMsgField.msgInfo(
            sbMsgExchanger.reply.bits
          )

          comparisonModeReg := SBMsgField
            .data(sbMsgExchanger.reply.bits)(59)
            .asTypeOf(ComparisonMode())

          val reqData = SBMsgField.data(sbMsgExchanger.reply.bits)
          burstModeReg := reqData(10)
          val patternMode = LinkOperationParameters.patternModeFromReq(reqData)
          patternUiReg := LinkOperationParameters.patternUi(
            LinkOperationParameters
              .patternFromReq(io.patternType, reqData(2, 0)),
            patternMode,
            afeParams.mbSerializerRatio
          )
          iterationCountReg := patternMode.iterationCount
          idleUiReg := LinkOperationParameters.idleUi(patternMode)
        }
        sbMsgExchanger.io.req.valid := sbMsgExchanger.received
        sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
          SBM.START_TX_INIT_D2C_EYE_SWEEP_RESP
        )
        when(sbMsgExchanger.io.exchDone) {
          nextState := 1.U
          inProgress := true.B
        }
      }
    }
    is(1.U) {
      when(!gotLFSRClearReq) {
        sbMsgExchanger.io.rxRefBitPattern.valid := true.B
        sbMsgExchanger.io.rxRefBitPattern.bits := SBM.LFSR_CLEAR_ERROR_REQ
      }

      // Reader's clock, rxDivClk, starts only with the remote's pattern. So
      // the request enters the crossing before the response is sent, and the
      // reader takes it on the first edges.
      io.patternReaderIo.req.valid :=
        (sbMsgExchanger.received || gotLFSRClearReq) && !readerArmed
      when(io.patternReaderIo.req.fire) {
        readerArmed := true.B
      }

      sbMsgExchanger.io.req.valid := readerArmed
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(SBM.LFSR_CLEAR_ERROR_RESP)

      when(sbMsgExchanger.sent) {
        gotLFSRClearReq := false.B
        nextState := 2.U
      }
    }
    is(2.U) {
      sbMsgExchanger.io.rxRefBitPattern.valid := true.B
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.TX_INIT_D2C_RESULTS_REQ

      io.patternReaderIo.done := sbMsgExchanger.received

      // Last words may still be in the crossing, so the results req waits
      // for the final result
      sbMsgExchanger.io.req.valid :=
        io.patternReaderIo.resp.valid && io.patternReaderIo.verdictFinal
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
        SBM.TX_INIT_D2C_RESULTS_RESP,
        msgInfo = msgInfoField,
        data = dataField
      )

      when(sbMsgExchanger.io.exchDone) {
        io.patternReaderIo.resp.ready := true.B
        nextState := 3.U
      }
    }
    is(3.U) {
      when(io.sbLaneIo.rx.valid) {
        when(SBMsgCompare(io.sbLaneIo.rx.bits.data, SBM.LFSR_CLEAR_ERROR_REQ)) {
          io.sbLaneIo.rx.ready := true.B
          gotLFSRClearReq := true.B
          nextState := 1.U
        }.elsewhen(
          // Only the End req of the sweep ends it. The one of the point test
          // goes to that test's responder.
          SBMsgCompare(
            io.sbLaneIo.rx.bits.data,
            SBM.END_TX_INIT_D2C_EYE_SWEEP_REQ
          )
        ) {
          io.sbLaneIo.rx.ready := true.B
          nextState := 4.U
        }
      }
    }
    is(4.U) {
      sbMsgExchanger.io.req.valid := true.B
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
        SBM.END_TX_INIT_D2C_EYE_SWEEP_RESP
      )
      when(sbMsgExchanger.sent) {
        nextState := 0.U
        io.done := true.B
        inProgress := false.B
      }
    }
  }
}

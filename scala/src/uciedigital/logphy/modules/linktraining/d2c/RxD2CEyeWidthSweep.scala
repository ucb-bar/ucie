package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.{AfeParams, SidebandParams}
import edu.berkeley.cs.uciedigital.sideband._

/** Ports of the requester. */
class RxInitEyeWidthSweepRequesterInterfaceIO(afeParams: AfeParams)
    extends Bundle {
  val done = Input(Bool())
  val eyeSweepTestResults = Flipped(
    Valid(new D2CTestResults(afeParams.mbLanes))
  )

  val start = Output(Bool())
  val linkTrainingParameters = Flipped(new LinkOperationParameters)
  val patternType = Output(PatternSelect())
}

/** Requester of the Receiver initiated eye width sweep, for our Receiver.
  *
  * Remote sweeps its clock phase while this module compares the pattern at each
  * step. A Lane passes if it passes at any step. At the end the remote's eye
  * edges are output for one cycle. While `rxHold` is high, the tuner must not
  * change the timing of our Receiver, or a step would mix two settings.
  */
class RxD2CEyeWidthSweepRequester(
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
    val linkTrainingParameters = new LinkOperationParameters
    val rxInitEyeWidthSweepResults =
      Output(Valid(new D2CTestResults(afeParams.mbLanes)))
    val remoteEyeEdges = Output(Valid(new EyeEdges))
    val rxHold = Output(Bool())
  })

  val sbMsgExchanger = Module(
    new SidebandMessageExchanger(
      sbParams,
      readsReply = false
    )
  )

  val numStates = 5
  val currentState = RegInit(0.U(log2Ceil(numStates).W))
  val nextState = WireInit(currentState)
  val gotLFSRClearReq = RegInit(false.B)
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

  val rxInitEyeWidthSweepResults = WireInit(
    0.U.asTypeOf(new D2CTestResults(afeParams.mbLanes))
  )
  rxInitEyeWidthSweepResults.validPass :=
    io.patternReaderIo.resp.bits.validStatus
  rxInitEyeWidthSweepResults.cumulative.valid :=
    comparisonModeReg === ComparisonMode.AGGREGATE
  rxInitEyeWidthSweepResults.cumulative.bits :=
    io.patternReaderIo.resp.bits.aggregateStatus
  for (i <- 0 until afeParams.mbLanes) {
    rxInitEyeWidthSweepResults.lanes(i) :=
      io.patternReaderIo.resp.bits.perLaneStatusBits(i)
  }

  val resultValid = RegInit(false.B)
  val resultsReg = RegInit(0.U.asTypeOf(new D2CTestResults(afeParams.mbLanes)))

  io.rxInitEyeWidthSweepResults.valid := resultValid
  io.rxInitEyeWidthSweepResults.bits := resultsReg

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
    comparisonModeReg := io.linkTrainingParameters.comparisonMode.asTypeOf(
      ComparisonMode()
    )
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

  io.patternReaderIo.req.valid := false.B
  io.patternReaderIo.req.bits.patternType := patternTypeReg
  io.patternReaderIo.req.bits.comparisonMode := comparisonModeReg

  // Our own threshold, as our Receiver initiated the test
  io.patternReaderIo.req.bits.errorThreshold := maxErrorThresholdReg

  // Only MBINIT counts consecutive iterations
  io.patternReaderIo.req.bits.doConsecutiveCount := false.B
  io.patternReaderIo.req.bits.burstMode := burstModeReg
  io.patternReaderIo.req.bits.patternUi := patternUiReg
  io.patternReaderIo.req.bits.idleUi := idleUiReg
  io.patternReaderIo.req.bits.iterationCount := iterationCountReg
  io.patternReaderIo.done := false.B
  io.patternReaderIo.resp.ready := false.B

  io.remoteEyeEdges.valid := false.B
  io.remoteEyeEdges.bits.left := 0.U
  io.remoteEyeEdges.bits.right := 0.U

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
  // High from the start req to the End resp, as only the remote's clock changes
  // between steps
  io.rxHold := (currentState === 0.U && startArmed) ||
    (currentState =/= 0.U &&
      !(currentState === 4.U && sbMsgExchanger.io.exchDone))

  currentState := nextState
  switch(currentState) {
    is(0.U) {
      resultValid := false.B
      when(startArmed) {
        gotLFSRClearReq := false.B

        sbMsgExchanger.io.req.valid := true.B
        sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
          SBM.START_RX_INIT_D2C_EYE_SWEEP_REQ,
          msgInfo = maxErrorThresholdReg,
          data = startReqData
        )
        sbMsgExchanger.io.rxRefBitPattern.valid := true.B
        sbMsgExchanger.io.rxRefBitPattern.bits := SBM.START_RX_INIT_D2C_EYE_SWEEP_RESP
        when(sbMsgExchanger.io.exchDone) {
          nextState := 1.U
          inProgress := true.B
          startArmed := false.B

          // Starts as failed. State 2 adds each step that passes.
          resultsReg := 0.U.asTypeOf(resultsReg)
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
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.RX_INIT_D2C_RESULTS_REQ

      io.patternReaderIo.done := sbMsgExchanger.received

      // Last words may still be in the crossing, so the results req waits
      // for the final result
      sbMsgExchanger.io.req.valid :=
        io.patternReaderIo.resp.valid && io.patternReaderIo.verdictFinal
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
        SBM.RX_INIT_D2C_RESULTS_RESP,
        msgInfo = msgInfoField,
        data = dataField
      )

      when(sbMsgExchanger.io.exchDone) {
        io.patternReaderIo.resp.ready := true.B

        // Passes if it passes at any phase, also for the combined result
        for (i <- 0 until afeParams.mbLanes) {
          resultsReg.lanes(i) :=
            resultsReg.lanes(i) | rxInitEyeWidthSweepResults.lanes(i)
        }
        resultsReg.cumulative.valid :=
          rxInitEyeWidthSweepResults.cumulative.valid
        resultsReg.cumulative.bits := resultsReg.cumulative.bits ||
          rxInitEyeWidthSweepResults.cumulative.bits
        resultsReg.validPass :=
          resultsReg.validPass || rxInitEyeWidthSweepResults.validPass
        nextState := 3.U
      }
    }
    is(3.U) {
      when(io.sbLaneIo.rx.valid) {
        when(SBMsgCompare(io.sbLaneIo.rx.bits.data, SBM.LFSR_CLEAR_ERROR_REQ)) {
          io.sbLaneIo.rx.ready := true.B
          gotLFSRClearReq := true.B
          nextState := 1.U
          resultValid := false.B
        }.elsewhen(
          SBMsgCompare(
            io.sbLaneIo.rx.bits.data,
            SBM.RX_INIT_D2C_SWEEP_DONE_WITH_RESULTS
          )
        ) {
          io.remoteEyeEdges.valid := true.B
          io.remoteEyeEdges.bits.right :=
            SBMsgField.data(io.sbLaneIo.rx.bits.data)(15, 8)
          io.remoteEyeEdges.bits.left :=
            SBMsgField.data(io.sbLaneIo.rx.bits.data)(7, 0)
          io.sbLaneIo.rx.ready := true.B
          nextState := 4.U
          resultValid := true.B
        }
      }
    }
    is(4.U) {
      sbMsgExchanger.io.req.valid := true.B
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
        SBM.END_RX_INIT_D2C_EYE_SWEEP_REQ
      )
      sbMsgExchanger.io.rxRefBitPattern.valid := true.B
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.END_RX_INIT_D2C_EYE_SWEEP_RESP

      when(sbMsgExchanger.io.exchDone) {
        nextState := 0.U
        io.done := true.B
        inProgress := false.B
        resultValid := false.B
      }
    }
  }
}

/** Ports of the responder. */
class RxInitEyeWidthSweepResponderInterfaceIO(afeParams: AfeParams)
    extends Bundle {
  val remoteEyeSweepTestResults = Flipped(
    Valid(new D2CTestResults(afeParams.mbLanes))
  )

  val start = Output(Bool())
  val patternType = Output(PatternSelect())
}

/** Responder of the Receiver initiated eye width sweep, for the remote's
  * Receiver.
  *
  * It sends the pattern and passes each result to the tuner, which moves the
  * phase and decides to repeat or to finish. At the end it sends the tuner's
  * eye edges. While `txHold` is high, the tuner must not change the timing of
  * our Transmitter, or a step would mix two settings.
  */
class RxD2CEyeWidthSweepResponder(
    afeParams: AfeParams,
    sbParams: SidebandParams
) extends Module {
  val io = IO(new Bundle {
    val start = Input(Bool())
    val done = Output(Bool())
    val sbLaneIo = new SidebandLaneIO(sbParams)
    val patternType = Input(PatternSelect())
    val patternWriterIo = Flipped(new PatternWriterIO)
    val usingPatternWriter = Output(Bool())
    val decision = Flipped(Decoupled(PhyEyeDecisionKind()))
    val localEyeEdges = Input(new EyeEdges)
    val rxEyeWidthSweepRemoteResults =
      Output(Valid(new D2CTestResults(afeParams.mbLanes)))
    val txHold = Output(Bool())
  })

  val sbMsgExchanger = Module(new SidebandMessageExchanger(sbParams))

  val patternTypeReg = RegInit(PatternSelect.VALTRAIN)

  // Pattern is for the remote's Receiver, so its start req sets the length
  val patternModeReg = RegInit(PatternModeSetup.fixed)
  val comparisonModeReg = RegInit(ComparisonMode.PERLANE)

  val numStates = 5
  val currentState = RegInit(0.U(log2Ceil(numStates).W))
  val nextState = WireInit(currentState)

  SidebandMessageExchanger.tieOff(sbMsgExchanger)
  sbMsgExchanger.io.clear := currentState =/= nextState
  sbMsgExchanger.io.sbLaneIo <> io.sbLaneIo

  io.patternWriterIo.req.bits.patternType := patternTypeReg
  io.patternWriterIo.req.bits.mode := patternModeReg
  io.patternWriterIo.req.valid := false.B
  io.done := false.B

  val rxInitEyeWidthSweepRemoteResults = WireInit(
    0.U.asTypeOf(new D2CTestResults(afeParams.mbLanes))
  )

  // MsgInfo[5] is the result of the Valid Lane, MsgInfo[4] that of all Lanes
  // together
  rxInitEyeWidthSweepRemoteResults.validPass :=
    SBMsgField.msgInfo(sbMsgExchanger.reply.bits)(5)
  rxInitEyeWidthSweepRemoteResults.cumulative.valid :=
    comparisonModeReg === ComparisonMode.AGGREGATE
  rxInitEyeWidthSweepRemoteResults.cumulative.bits :=
    SBMsgField.msgInfo(sbMsgExchanger.reply.bits)(4)
  for (i <- 0 until afeParams.mbLanes) {
    rxInitEyeWidthSweepRemoteResults.lanes(i) :=
      SBMsgField.data(sbMsgExchanger.reply.bits)(i)
  }

  val resultValid = RegInit(false.B)
  val resultsReg = RegInit(0.U.asTypeOf(new D2CTestResults(afeParams.mbLanes)))

  io.rxEyeWidthSweepRemoteResults.valid := resultValid
  io.rxEyeWidthSweepRemoteResults.bits := resultsReg

  val inProgress = RegInit(false.B)
  io.usingPatternWriter := inProgress

  io.decision.ready := false.B

  // ===========================================================================
  // State machine
  // ===========================================================================
  // Low from the results resp to the decision, as the tuner then moves the
  // phase
  val startTaken =
    currentState === 0.U && io.start && sbMsgExchanger.received
  io.txHold := startTaken ||
    currentState === 1.U ||
    (currentState === 2.U && !sbMsgExchanger.io.exchDone)

  currentState := nextState
  switch(currentState) {
    is(0.U) {
      when(io.start) {
        resultValid := false.B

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
        sbMsgExchanger.io.rxRefBitPattern.valid := true.B
        sbMsgExchanger.io.rxRefBitPattern.bits := SBM.START_RX_INIT_D2C_EYE_SWEEP_REQ

        when(sbMsgExchanger.reply.valid) {
          comparisonModeReg := SBMsgField
            .data(sbMsgExchanger.reply.bits)(59)
            .asTypeOf(ComparisonMode())
        }
        sbMsgExchanger.io.req.valid := sbMsgExchanger.received
        sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
          SBM.START_RX_INIT_D2C_EYE_SWEEP_RESP
        )

        when(sbMsgExchanger.io.exchDone) {
          nextState := 1.U
          inProgress := true.B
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
        SBM.RX_INIT_D2C_RESULTS_REQ
      )
      sbMsgExchanger.io.rxRefBitPattern.valid := true.B
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.RX_INIT_D2C_RESULTS_RESP

      when(sbMsgExchanger.reply.valid) {
        resultValid := true.B
        resultsReg := rxInitEyeWidthSweepRemoteResults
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

      // Tuner's eye edges, or zeros if it has none
      val sweepEdges = Cat(io.localEyeEdges.right, io.localEyeEdges.left)
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
        SBM.RX_INIT_D2C_SWEEP_DONE_WITH_RESULTS,
        data = Cat(0.U(48.W), sweepEdges)
      )
      when(sbMsgExchanger.sent) {
        nextState := 4.U
      }
    }
    is(4.U) {
      sbMsgExchanger.io.req.valid := sbMsgExchanger.received
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
        SBM.END_RX_INIT_D2C_EYE_SWEEP_RESP
      )
      sbMsgExchanger.io.rxRefBitPattern.valid := true.B
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.END_RX_INIT_D2C_EYE_SWEEP_REQ

      when(sbMsgExchanger.io.exchDone) {
        nextState := 0.U
        io.done := true.B
        inProgress := false.B
        resultValid := false.B
      }
    }
  }
}

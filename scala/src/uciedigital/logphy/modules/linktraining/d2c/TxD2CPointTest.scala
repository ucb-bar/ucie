package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.{AfeParams, SidebandParams}
import edu.berkeley.cs.uciedigital.sideband._

/** Ports of the requester. */
class TxInitPtTestRequesterInterfaceIO(afeParams: AfeParams) extends Bundle {
  val done = Input(Bool())
  val ptTestResults = Flipped(Valid(new D2CTestResults(afeParams.mbLanes)))

  val start = Output(Bool())
  val linkTrainingParameters = Flipped(new LinkOperationParameters)
  val patternType = Output(PatternSelect())
}

/** Requester of the Transmitter initiated point test, for our Transmitter. A
  * rising edge of `start` starts the test with the pattern and the settings of
  * that cycle. The results are valid with `done`.
  */
class TxD2CPointTestRequester(afeParams: AfeParams, sbParams: SidebandParams)
    extends Module {
  val io = IO(new Bundle {
    val start = Input(Bool())
    val patternType = Input(PatternSelect())
    val done = Output(Bool())
    val sbLaneIo = new SidebandLaneIO(sbParams)
    val patternWriterIo = Flipped(new PatternWriterIO())
    val usingPatternWriter = Output(Bool())
    val linkTrainingParameters = new LinkOperationParameters()
    val txInitPtTestResults = Valid(new D2CTestResults(afeParams.mbLanes))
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
  val comparisonModeReg = RegInit(0.U(1.W))

  val numStates = 4
  val currentState = RegInit(0.U(log2Ceil(numStates).W))
  val nextState = WireInit(currentState)

  SidebandMessageExchanger.tieOff(sbMsgExchanger)
  sbMsgExchanger.io.clear := currentState =/= nextState
  sbMsgExchanger.io.sbLaneIo <> io.sbLaneIo

  val txInitPtTestResults = WireInit(
    0.U.asTypeOf(new D2CTestResults(afeParams.mbLanes))
  )

  // MsgInfo[5] is the result of the Valid Lane, MsgInfo[4] that of all Lanes
  // together
  txInitPtTestResults.validPass :=
    SBMsgField.msgInfo(sbMsgExchanger.reply.bits)(5)
  txInitPtTestResults.cumulative.valid := comparisonModeReg.asBool
  txInitPtTestResults.cumulative.bits :=
    SBMsgField.msgInfo(sbMsgExchanger.reply.bits)(4)
  for (i <- 0 until afeParams.mbLanes) {
    txInitPtTestResults.lanes(i) :=
      SBMsgField.data(sbMsgExchanger.reply.bits)(i)
  }

  val resultValid = RegInit(false.B)
  val resultReg = RegInit(0.U.asTypeOf(new D2CTestResults(afeParams.mbLanes)))

  io.txInitPtTestResults.valid := resultValid
  io.txInitPtTestResults.bits := resultReg

  io.patternWriterIo.req.bits.patternType := patternTypeReg
  io.patternWriterIo.req.valid := false.B
  io.done := false.B

  val inProgress = RegInit(false.B)

  // Stored, so that the start req and this test use the same settings
  val startReqData = RegInit(0.U(64.W))
  val startReqThreshold = RegInit(0.U(16.W))
  io.patternWriterIo.req.bits.mode :=
    LinkOperationParameters.patternModeFromReq(startReqData)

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
    comparisonModeReg := io.linkTrainingParameters.comparisonMode
    startReqThreshold := io.linkTrainingParameters.maxErrorThreshold
  }
  io.usingPatternWriter := inProgress

  // ===========================================================================
  // State machine
  // ===========================================================================
  // High from the start req to the End resp, so that the tuner doesn't change
  // our Tx timing during the test
  io.txHold := (currentState === 0.U && startArmed) ||
    (currentState =/= 0.U &&
      !(currentState === 3.U && sbMsgExchanger.io.exchDone))

  currentState := nextState
  switch(currentState) {
    is(0.U) {
      resultValid := false.B
      when(startArmed) {
        sbMsgExchanger.io.req.valid := true.B
        sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
          SBM.START_TX_INIT_D2C_POINT_TEST_REQ,
          msgInfo = startReqThreshold,
          data = startReqData
        )
        sbMsgExchanger.io.rxRefBitPattern.valid := true.B
        sbMsgExchanger.io.rxRefBitPattern.bits := SBM.START_TX_INIT_D2C_POINT_TEST_RESP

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
        resultReg := txInitPtTestResults
      }

      when(sbMsgExchanger.io.exchDone) {
        nextState := 3.U
        resultValid := false.B
      }
    }
    is(3.U) {
      sbMsgExchanger.io.req.valid := true.B
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
        SBM.END_TX_INIT_D2C_POINT_TEST_REQ
      )
      sbMsgExchanger.io.rxRefBitPattern.valid := true.B
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.END_TX_INIT_D2C_POINT_TEST_RESP

      when(sbMsgExchanger.io.exchDone) {
        nextState := 0.U
        io.done := true.B
        inProgress := false.B
      }
    }
  }
}

/** Ports of the responder. */
class TxInitPtTestResponderInterfaceIO extends Bundle {
  val done = Input(Bool())

  val start = Output(Bool())
  val patternType = Output(PatternSelect())

  // Lane passes with 16 correct iterations in a row instead of by the error
  // threshold
  val detectIterations = Output(Bool())
}

/** Responder of the Transmitter initiated point test, which compares the
  * remote's pattern with the settings from its request. Only the final result
  * is sent.
  *
  *   - Lane whose Receiver is off fails.
  *   - In REPAIRMB a Lane passes with 16 correct Lane IDs in a row, whatever
  *     the request says.
  *   - Falling `start` cancels an open test.
  */
class TxD2CPointTestResponder(afeParams: AfeParams, sbParams: SidebandParams)
    extends Module {
  val io = IO(new Bundle {
    val start = Input(Bool())
    val done = Output(Bool())
    val sbLaneIo = new SidebandLaneIO(sbParams)
    val patternType = Input(PatternSelect())
    val rxLaneMask = Input(UInt(afeParams.mbLanes.W))
    val detectIterations = Input(Bool())
    val patternReaderIo = Flipped(new PatternReaderClientIO(afeParams.mbLanes))
    val usingPatternReader = Output(Bool())
    val rxHold = Output(Bool())
  })

  val sbMsgExchanger = Module(new SidebandMessageExchanger(sbParams))

  val numStates = 4
  val currentState = RegInit(0.U(log2Ceil(numStates).W))
  val nextState = WireInit(currentState)

  val patternTypeReg = RegInit(PatternSelect.VALTRAIN)
  val comparisonModeReg = RegInit(ComparisonMode.PERLANE)
  val maxErrorThresholdReg = RegInit(0.U(16.W))
  val burstModeReg = RegInit(false.B)
  val patternUiReg = RegInit(0.U(16.W))
  val idleUiReg = RegInit(0.U(LinkOperationParameters.idleUiWidth.W))
  val iterationCountReg = RegInit(0.U(16.W))

  SidebandMessageExchanger.tieOff(sbMsgExchanger)
  sbMsgExchanger.io.clear := currentState =/= nextState || !io.start
  sbMsgExchanger.io.sbLaneIo <> io.sbLaneIo

  io.done := false.B

  val readerArmed = RegInit(false.B)
  when(currentState =/= nextState) {
    readerArmed := false.B
  }

  io.patternReaderIo.req.valid := false.B
  io.patternReaderIo.req.bits.patternType := patternTypeReg

  // In MBINIT.REPAIRMB 16 correct iterations in a row count, whatever threshold
  // the remote sends, and the comparison is always per Lane
  val detectIterations =
    io.detectIterations && patternTypeReg === PatternSelect.PERLANEID
  io.patternReaderIo.req.bits.comparisonMode :=
    Mux(detectIterations, ComparisonMode.PERLANE, comparisonModeReg)
  io.patternReaderIo.req.bits.errorThreshold := maxErrorThresholdReg
  io.patternReaderIo.req.bits.doConsecutiveCount := detectIterations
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

  val inProgress = RegInit(false.B)
  io.usingPatternReader := inProgress

  // ===========================================================================
  // State machine
  // ===========================================================================
  // High from our start resp to our End resp, while the remote may send its
  // pattern
  val startTaken =
    currentState === 0.U && io.start && sbMsgExchanger.received
  io.rxHold := startTaken ||
    (currentState =/= 0.U &&
      !(currentState === 3.U && sbMsgExchanger.sent))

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
        sbMsgExchanger.io.rxRefBitPattern.valid := true.B
        sbMsgExchanger.io.rxRefBitPattern.bits := SBM.START_TX_INIT_D2C_POINT_TEST_REQ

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
          SBM.START_TX_INIT_D2C_POINT_TEST_RESP
        )
        when(sbMsgExchanger.io.exchDone) {
          nextState := 1.U
          inProgress := true.B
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
      sbMsgExchanger.io.rxRefBitPattern.valid := true.B
      sbMsgExchanger.io.rxRefBitPattern.bits := SBM.END_TX_INIT_D2C_POINT_TEST_REQ

      sbMsgExchanger.io.req.valid := sbMsgExchanger.received
      sbMsgExchanger.io.req.bits := PhyLinkMsg.create(
        SBM.END_TX_INIT_D2C_POINT_TEST_RESP
      )
      when(sbMsgExchanger.io.exchDone) {
        nextState := 0.U
        io.done := true.B
        inProgress := false.B
      }
    }
  }

  // In LINKSPEED the remote may leave for PHYRETRAIN before its test is
  // complete. This cancels the test, or the next one would find it still open.
  // A pulse of `done` ends the reader's window.
  when(currentState =/= 0.U && !io.start) {
    nextState := 0.U
    io.done := false.B
    inProgress := false.B
    sbMsgExchanger.io.req.valid := false.B
    sbMsgExchanger.io.rxRefBitPattern.valid := false.B
    io.patternReaderIo.req.valid := false.B
    io.patternReaderIo.done := currentState === 2.U || readerArmed
    io.patternReaderIo.resp.ready := false.B
  }
}

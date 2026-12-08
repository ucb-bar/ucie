/*
  Transmitter-initiated Data to Clock point test, requester and responder
 */

package edu.berkeley.cs.uciedigital.logphy

import edu.berkeley.cs.uciedigital.sideband._
import chisel3._
import chisel3.util._

// Directions are from the module that uses the requester
class TxInitPtTestRequesterInterfaceIO(afeParams: AfeParams) extends Bundle {
  val done = Input(Bool())
  val ptTestResults = Flipped(Valid(Vec(afeParams.mbLanes, UInt(1.W))))

  val start = Output(Bool())
  val linkTrainingParameters = Flipped(new LinkOperationParameters)
  val patternType = Output(PatternSelect())
}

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
    val txInitPtTestResults = Valid(Vec(afeParams.mbLanes, UInt(1.W)))
    val txHold = Output(Bool())
  })

  // ===========================================================================
  // State and sideband
  // ===========================================================================
  val sbMsgExchanger = Module(new SidebandMessageExchanger(sbParams))

  val patternTypeReg = RegInit(PatternSelect.VALTRAIN)
  val comparisonModeReg = RegInit(0.U(1.W))

  val numStates = 4
  val currentState = RegInit(0.U(log2Ceil(numStates).W))
  val nextState = WireInit(currentState)

  SidebandMessageExchanger.tieOff(sbMsgExchanger)
  sbMsgExchanger.io.clear := currentState =/= nextState
  sbMsgExchanger.io.sbLaneIo <> io.sbLaneIo

  // ===========================================================================
  // Results
  // ===========================================================================
  val txInitPtTestResults = WireInit(
    VecInit(Seq.fill(afeParams.mbLanes)(0.U(1.W)))
  )
  switch(comparisonModeReg) {
    is(1.U) {
      // MsgInfo[4] is the aggregate result
      txInitPtTestResults(0) := SBMsgField.msgInfo(sbMsgExchanger.io.resp.bits)(
        4
      )
    }
    is(0.U) {
      switch(patternTypeReg) {
        is(PatternSelect.VALTRAIN) {
          // MsgInfo[5] is the Valid Lane result
          txInitPtTestResults(0) := SBMsgField.msgInfo(
            sbMsgExchanger.io.resp.bits
          )(5)
        }
        is(PatternSelect.LFSR, PatternSelect.PERLANEID) {
          for (i <- 0 until afeParams.mbLanes) {
            txInitPtTestResults(i) := SBMsgField.data(
              sbMsgExchanger.io.resp.bits
            )(i)
          }
        }
      }
    }
  }

  val resultValid = RegInit(false.B)
  val resultReg = RegInit(VecInit(Seq.fill(afeParams.mbLanes)(0.U(1.W))))

  io.txInitPtTestResults.valid := resultValid
  io.txInitPtTestResults.bits := resultReg

  // ===========================================================================
  // Start and pattern writer
  // ===========================================================================
  io.patternWriterIo.req.bits.patternType := patternTypeReg
  io.patternWriterIo.req.valid := false.B
  io.done := false.B

  val inProgress = RegInit(false.B)

  // Latched at start with patternType, so the start req and this test use
  // the same params.
  val startReqData = RegInit(0.U(64.W))
  val startReqThreshold = RegInit(0.U(16.W))

  // Callers hold or pulse start, so latch its edge
  val startArmed = RegInit(false.B)
  val startPrev = RegNext(io.start, false.B)
  when(io.start && !startPrev && !inProgress) {
    startArmed := true.B

    // MBTrainSM drives patternType for about a cycle, so sample it here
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
  // Held from the start req to the End resp, so the tuner leaves our Tx
  // timing alone while the remote compares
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

      when(sbMsgExchanger.io.resp.valid) {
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

class TxInitPtTestResponderInterfaceIO extends Bundle {
  val done = Input(Bool())

  val start = Output(Bool())
  val patternType = Output(PatternSelect())
}

class TxD2CPointTestResponder(afeParams: AfeParams, sbParams: SidebandParams)
    extends Module {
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

  // ===========================================================================
  // State and sideband
  // ===========================================================================
  val sbMsgExchanger = Module(new SidebandMessageExchanger(sbParams))

  val numStates = 4
  val currentState = RegInit(0.U(log2Ceil(numStates).W))
  val nextState = WireInit(currentState)

  val patternTypeReg = RegInit(PatternSelect.VALTRAIN)
  val comparisonModeReg = RegInit(ComparisonMode.PERLANE)
  val maxErrorThresholdReg = RegInit(0.U(16.W))

  SidebandMessageExchanger.tieOff(sbMsgExchanger)
  sbMsgExchanger.io.clear := currentState =/= nextState
  sbMsgExchanger.io.sbLaneIo <> io.sbLaneIo

  io.done := false.B

  // ===========================================================================
  // Pattern reader
  // ===========================================================================
  val readerArmed = RegInit(false.B)
  when(currentState =/= nextState) {
    readerArmed := false.B
  }

  io.patternReaderIo.req.valid := false.B
  io.patternReaderIo.req.bits.patternType := patternTypeReg
  io.patternReaderIo.req.bits.comparisonMode := comparisonModeReg
  io.patternReaderIo.req.bits.errorThreshold := maxErrorThresholdReg

  // Link operations never use the consecutive count
  io.patternReaderIo.req.bits.doConsecutiveCount := false.B
  io.patternReaderIo.done := false.B
  io.patternReaderIo.resp.ready := false.B

  // ===========================================================================
  // Message fields
  // ===========================================================================
  val dataField = Wire(UInt(64.W))
  val msgInfoField = Wire(UInt(16.W))

  val valTrain = patternTypeReg === PatternSelect.VALTRAIN
  val laneBits = io.patternReaderIo.resp.bits.perLaneStatusBits.asUInt

  // A Lane with its Receiver off saw nothing, so it fails
  dataField := Cat(
    0.U((64 - afeParams.mbLanes).W),
    (laneBits & io.rxLaneMask) | Fill(afeParams.mbLanes, valTrain)
  )
  msgInfoField := Cat(
    0.U(10.W),
    !valTrain || laneBits(0), // Valid Lane
    io.patternReaderIo.resp.bits.aggregateStatus.asUInt,
    0.U(4.W)
  )

  val inProgress = RegInit(false.B)
  io.usingPatternReader := inProgress

  // ===========================================================================
  // State machine
  // ===========================================================================
  // Held from our start resp to our End resp, while the remote's pattern
  // may be on our Receiver
  val startTaken =
    currentState === 0.U && io.start && sbMsgExchanger.io.msgReceived
  io.rxHold := startTaken ||
    (currentState =/= 0.U &&
      !(currentState === 3.U && sbMsgExchanger.io.msgSent))

  currentState := nextState
  switch(currentState) {
    is(0.U) {
      when(io.start) {
        patternTypeReg := io.patternType
        sbMsgExchanger.io.rxRefBitPattern.valid := true.B
        sbMsgExchanger.io.rxRefBitPattern.bits := SBM.START_TX_INIT_D2C_POINT_TEST_REQ

        when(sbMsgExchanger.io.resp.valid) {
          maxErrorThresholdReg := SBMsgField.msgInfo(
            sbMsgExchanger.io.resp.bits
          )

          // Comparison Mode is data bit 59
          comparisonModeReg := SBMsgField
            .data(sbMsgExchanger.io.resp.bits)(59)
            .asTypeOf(ComparisonMode())
        }
        sbMsgExchanger.io.req.valid := sbMsgExchanger.io.msgReceived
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

      // The reader runs on rxDivClk, which starts only once the remote sends
      // its pattern, so we can't wait for the reader. Send the req into the
      // crossing before the resp, and the reader takes it on the first edges
      io.patternReaderIo.req.valid :=
        sbMsgExchanger.io.msgReceived && !readerArmed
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

      io.patternReaderIo.done := sbMsgExchanger.io.msgReceived

      // The results req can beat the last words through the crossing, so
      // wait for the final verdict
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

      sbMsgExchanger.io.req.valid := sbMsgExchanger.io.msgReceived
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
}

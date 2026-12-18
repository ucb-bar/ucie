package edu.berkeley.cs.uciedigital.loopback

import chisel3._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.logphy._
import edu.berkeley.cs.uciedigital.phy.macros.SbDriver
import edu.berkeley.cs.uciedigital.rdi._
import edu.berkeley.cs.uciedigital.sideband._

/** What a PHY with no analog model does for one die of a loopback: the mainband
  * words cross unchanged, one every cycle, and the sideband pair goes through
  * its bump driver. LogicalPhy reads the PLL lock, tied high, and asks for
  * REPAIRCLK's clock-detect switch, which this answers a cycle later. While the
  * switch holds, the RX clock lanes carry the partner's clock words, as the P
  * clock lane does when the RX runs on this die's TX clock. Otherwise they read
  * 0, so a REPAIRCLK that never asks fails.
  */
object LoopbackPhy {
  def connect(
      me: LogicalPhyAnalogIO,
      peer: LogicalPhyAnalogIO,
      repairClkSwitched: Bool
  ): Unit =
    connect(
      me.mainband,
      me.sidebandLink,
      me.phy,
      Some((peer.mainband, peer.sidebandLink)),
      repairClkSwitched
    )

  /** With no peer, nothing arrives: no sideband edges and all-zero words. */
  def connect(
      mb: MainbandLaneIO,
      sb: SidebandPhyLinkIO,
      phy: AnalogSignalIO,
      peer: Option[(MainbandLaneIO, SidebandPhyLinkIO)],
      repairClkSwitched: Bool
  ): Unit = {
    peer match {
      case Some((peerMb, peerSbLink)) =>
        val peerSb = peerSbLink.out
        sb.in.bits :=
          SbDriver.bump(
            peerSb.clk,
            peerSb.d0.asBool,
            peerSb.d1.asBool,
            includeDefaultModels = true
          )
        sb.in.fwClock :=
          SbDriver.bump(
            peerSb.clk,
            peerSb.fwClockD0.asBool,
            peerSb.fwClockD1.asBool,
            includeDefaultModels = true
          )
        mb.rx.bits := peerMb.tx.bits
        mb.rx.bits.clkP := Mux(phy.rxClkFromTxQAck, peerMb.tx.bits.clkP, 0.U)
        mb.rx.bits.clkN := Mux(phy.rxClkFromTxQAck, peerMb.tx.bits.clkN, 0.U)
      case None =>
        sb.in.bits := 0.U
        sb.in.fwClock := 0.U
        mb.rx.bits := 0.U.asTypeOf(mb.rx.bits)
    }

    // The PHY takes a word every edge and delivers one every edge. sec
    // 10.1.2 allows no back pressure on the receive path.
    mb.tx.ready := true.B
    mb.rx.valid := true.B
    assert(
      mb.rx.ready,
      "the mainband receive path must never back pressure the PHY"
    )

    phy.pllLock := true.B
    val ack = RegNext(phy.rxClkFromTxQReq, false.B)
    phy.rxClkFromTxQAck := ack
    val switched = RegInit(false.B)
    when(phy.rxClkFromTxQReq && ack) { switched := true.B }
    repairClkSwitched := switched
  }

  val sbFaultNames: Seq[String] = Seq(
    "parity",
    "rxQueuesFull",
    "deserTimeout",
    "badRouteUpper",
    "badRouteCurr",
    "badRouteLower",
    "unhandledMsg"
  )

  def sbFaults(sb: LogicalPhySidebandStatusIO): UInt =
    VecInit(
      Seq(
        sb.sbParityErrSeen,
        sb.sbRxPriorityQueuesFullSeen,
        sb.sbDeserializerTimedoutSeen,
        sb.sbInvalidRouteUpperSeen,
        sb.sbInvalidRouteCurrSeen,
        sb.sbInvalidRouteLowerSeen,
        sb.sbUnhandledCurrentLayerMsgSeen
      )
    ).asUInt

  /** The names of the faults set in `bits`, for a failure message. */
  def describeSbFaults(bits: BigInt): String =
    sbFaultNames.zipWithIndex
      .collect { case (n, b) if bits.testBit(b) => n }
      .mkString(", ")

  /** The controls software leaves at their reset values on a PHY with fixed
    * codes, as UcieRegBridge drives them: the hardware tuner at 4 GT/s, x16, no
    * override, no retries. Both dies advertise the same parameters, so PARAM
    * interoperates and SPEEDIDLE changes no rate.
    */
  def tieCtrl(c: LogicalPhyCtrlIO): Unit = {
    c.retryTrainingAmt := 0.U
    c.repairClkBypass := false.B
    c.remoteLinkErrorLogged := false.B
    c.phyInitControl := 0.U
    c.resumeTrainingPending := false.B
    c.linkOpParamOverride := false.B
    c.maxErrorThresholdPerLane := 0.U
    c.rxCompareLaneMask := 0.U
    c.remoteRxTerminated := false.B
    c.remoteRxPostambleWords := 0.U
    c.txClkParkLow := false.B
    c.targetWidthCode := "b011".U
    c.txEqEnable := false.B
    c.rxTermEnable := false.B
    c.changeInRuntimeLinkCtrlRegsDetected := false.B
    c.runtimeLinkCtrlBusyBit := false.B
    c.runtimeRequestForRepair := false.B
    c.runtimeLaneRepairId := 0.U
    c.injectStuckAt := false.B
    VendorTrainerCtrl.tieOff(c.trainerCtrl)
    RxRecalCtrl.tieOff(c.rxRecalCtrl)

    c.localPhyParamSettings.valid := true.B
    c.localPhyParamSettings.bits := 0.U.asTypeOf(c.localPhyParamSettings.bits)
    c.linkTrainingParameters := 0.U.asTypeOf(c.linkTrainingParameters)
  }
}

// Two LogicalPhy instances cross-wired at the analog boundary, so every
// training exchange travels the real digital path. Sideband bits and their
// forwarded clock are wired together with no added skew, and mainband lanes go
// straight across, so REVERSALMB resolves to no reversal. Both are the
// single-clock build, so the divided clocks are this clock.
//
// Above the RDI the harness is a quiet adapter, built from the Adapter's own
// handshake blocks: it holds its wake request, answers the clock and stall
// handshakes, and drives lp_state_req from the testbench. It sends no
// sideband, so the PHY never waits on a partner that is not part of this test.
//
// @param dataPath
//   exposes the RDI mainband data ports. Leaving them tied off lets the
//   simulator drop the lane packing and unpacking logic, which every test pays
//   for across the 3.2M-cycle reset wait, so only the data test turns it on.
class LogPhyLoopbackHarness(
    val afeParams: AfeParams = new AfeParams(),
    val sbParams: SidebandParams = new SidebandParams(),
    val rdiParams: RdiParams = RdiParams(64, 32),
    val dataPath: Boolean = false
) extends Module {
  private val rdiWordBits = rdiParams.nBytes * 8

  val io = IO(new Bundle {
    val lpStateReq = Input(Vec(2, RDIStateReq()))
    val swStartLinkTraining = Input(Vec(2, Bool()))
    val pwrGood = Input(Vec(2, Bool()))

    // Coarse LTSM state, and the debug state that names the substate inside it.
    val ltState = Output(Vec(2, LTState()))
    val ltsmState = Output(Vec(2, LTSMState()))

    val trainingTimedout = Output(Vec(2, Bool()))
    // The LTSM clears its timeout flag on entering TRAINERROR, so a test that
    // steps in chunks reads this latch of it
    val timedOutSeen = Output(Vec(2, Bool()))
    val negotiatedParamsValid = Output(Vec(2, Bool()))
    val plStateSts = Output(Vec(2, RDIState()))
    val plInbandPres = Output(Vec(2, Bool()))
    val plTrainError = Output(Vec(2, Bool()))
    val plPhyInRecenter = Output(Vec(2, Bool()))
    val plSpeedmode = Output(Vec(2, SpeedMode()))
    // The latched sideband faults, in LoopbackPhy.sbFaultNames order
    val sbFaults = Output(Vec(2, UInt(LoopbackPhy.sbFaultNames.length.W)))
    // The header of the first faulting packet, or 0
    val sbFirstFault = Output(Vec(2, UInt(64.W)))
    // REPAIRCLK asked for the clock-detect switch and the PHY answered
    val repairClkSwitched = Output(Vec(2, Bool()))

    // RDI mainband data. One RDI word is one mainband beat at x16, so a
    // transfer completes in the cycle plTrdy is high, and the receive side
    // pulses plValid once per word, some cycles later.
    val lpData = Option.when(dataPath)(Input(Vec(2, UInt(rdiWordBits.W))))
    val lpValid = Option.when(dataPath)(Input(Vec(2, Bool())))
    val lpIrdy = Option.when(dataPath)(Input(Vec(2, Bool())))
    val plTrdy = Output(Vec(2, Bool()))
    val plValid = Output(Vec(2, Bool()))
    val plError = Output(Vec(2, Bool()))
    val plData = Option.when(dataPath)(Output(Vec(2, UInt(rdiWordBits.W))))
  })

  val duts = Seq.fill(2)(
    Module(
      new LogicalPhy(
        afeParams = afeParams,
        sbParams = sbParams,
        rdiParams = rdiParams
      )
    )
  )

  for (i <- 0 until 2) {
    val dut = duts(i).io

    LoopbackPhy.connect(
      dut.analog,
      duts(1 - i).io.analog,
      io.repairClkSwitched(i)
    )

    val tuner = Module(new DefaultTuner(afeParams))
    dut.hwTuner <> tuner.io

    dut.clkRst.txDivClk := clock
    dut.clkRst.rxDivClk := clock
    dut.clkRst.txDivRst := reset.asBool
    dut.clkRst.rxDivRst := reset.asBool

    LoopbackPhy.tieCtrl(dut.ctrl)
    dut.ctrl.pwrGood := io.pwrGood(i)
    dut.ctrl.swStartLinkTraining := io.swStartLinkTraining(i)

    // The Adapter's halves of the RDI handshakes
    val clkResponder = Module(new ReqAckResponder)
    clkResponder.io.ctrl.clocksUngatedAndStable := true.B
    clkResponder.io.req := dut.rdi.plClkReq
    dut.rdi.lpClkAck := clkResponder.io.ack

    val wakeRequester = Module(new ReqAckRequester)
    wakeRequester.io.ctrl.startHandshake := true.B
    wakeRequester.io.ctrl.releaseReq := false.B
    wakeRequester.io.ack := dut.rdi.plWakeAck
    dut.rdi.lpWakeReq := wakeRequester.io.req

    val lpValid = io.lpValid.map(_(i)).getOrElse(false.B)
    val stallResponder = Module(new RdiStallResponder)
    stallResponder.io.plStallReq := dut.rdi.plStallReq
    stallResponder.io.mainbandStallDone := !lpValid
    dut.rdi.lpStallAck := stallResponder.io.lpStallAck

    dut.rdi.lpStateReq := io.lpStateReq(i)
    dut.rdi.lpLinkError := false.B
    dut.rdi.lpCfg := 0.U
    dut.rdi.lpCfgVld := false.B
    dut.rdi.lpCfgCrd := false.B
    dut.rdi.lpData := io.lpData.map(_(i)).getOrElse(0.U)
    dut.rdi.lpValid := lpValid
    dut.rdi.lpIrdy := io.lpIrdy.map(_(i)).getOrElse(false.B)

    io.ltState(i) := dut.status.ltState
    io.ltsmState(i) := dut.status.currentState
    io.trainingTimedout(i) := dut.status.trainingTimedout
    val timedOutSeen = RegInit(false.B)
    when(dut.status.trainingTimedout) { timedOutSeen := true.B }
    io.timedOutSeen(i) := timedOutSeen
    io.negotiatedParamsValid(i) := dut.status.negotiatedPhyParamSettings.valid
    io.plStateSts(i) := dut.rdi.plStateSts
    io.plInbandPres(i) := dut.rdi.plInbandPres
    io.plTrainError(i) := dut.rdi.plTrainError
    io.plPhyInRecenter(i) := dut.rdi.plPhyInRecenter
    io.plSpeedmode(i) := dut.rdi.plSpeedmode
    io.plTrdy(i) := dut.rdi.plTrdy
    io.plValid(i) := dut.rdi.plValid
    io.plError(i) := dut.rdi.plError
    io.plData.foreach(_(i) := dut.rdi.plData)

    io.sbFaults(i) := LoopbackPhy.sbFaults(dut.status.sideband)
    io.sbFirstFault(i) := Mux(
      dut.status.sideband.sbFirstFaultValid,
      dut.status.sideband.sbFirstFaultHeader,
      0.U
    )
  }
}

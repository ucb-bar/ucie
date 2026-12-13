package edu.berkeley.cs.uciedigital.loopback

import chisel3._
import chisel3.util.experimental.BoringUtils
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.d2dadapter.{D2DAdapter, LinkInitState}
import edu.berkeley.cs.uciedigital.fdi._
import edu.berkeley.cs.uciedigital.logphy._
import edu.berkeley.cs.uciedigital.protocollayer._
import edu.berkeley.cs.uciedigital.rdi._
import edu.berkeley.cs.uciedigital.sideband._

/** Bit positions in the packed observation word.
  *
  * One wide UInt rather than one port per signal: registering many scopes makes
  * the generated Verilator model fault at time zero on this toolchain.
  */
object DieFlag {
  // RDI, between the adapter and the PHY.
  val rdiInbandPres = 0
  val rdiLpReqActive = 1
  val rdiStallReq = 2
  val rdiStallAck = 3
  val rdiPlTrdy = 4
  val rdiPlValid = 5
  val rdiPlWakeAck = 6
  val phyParamsVld = 7
  val phyRecenter = 8
  val phyTrainError = 9
  val phyTimedout = 10
  val rdiPlError = 11

  // Latched sideband faults, one bit each.
  val sbParityErr = 12
  val sbRxQueuesFull = 13
  val sbDeserTimedout = 14
  val sbBadRouteUpper = 15
  val sbBadRouteCurr = 16
  val sbBadRouteLower = 17
  val sbUnhandledMsg = 18

  // FDI, between the protocol layer and the adapter.
  val fdiInbandPres = 19
  val fdiRxActiveReq = 20
  val fdiRxActiveSts = 21
  val fdiProtocolVld = 22
  val fdiStallReq = 23
  val fdiStallAck = 24
  val fdiLpReqActive = 25
  val fdiPlTrdy = 26
  val fdiPlValid = 27
  val fdiLpValid = 28

  // Protocol layer and the chip-facing interface. FDI has no receive buffer,
  // so a received beat is lost only to pl_error, which the layer logs.
  val negotiatedProto = 29
  val protoStalled = 30
  val protoRxError = 31
  val chipTxReady = 32
  val chipRxValid = 33

  // Adapter LSM link-init probes, zero when exposeAdapterProbes is false.
  val advCapSent = 34
  val advCapRcvd = 35
  val actReqSent = 36
  val actReqRcvd = 37
  val actRspSent = 38
  val actRspRcvd = 39
  val activeEntryDone = 40

  // REPAIRCLK asked for the clock-detect switch and the PHY answered
  val repairClkSwitched = 41

  val width = 64

  val sbFaults: Seq[(Int, String)] = Seq(
    sbParityErr -> "parity",
    sbRxQueuesFull -> "rxQueuesFull",
    sbDeserTimedout -> "deserTimeout",
    sbBadRouteUpper -> "badRouteUpper",
    sbBadRouteCurr -> "badRouteCurr",
    sbBadRouteLower -> "badRouteLower",
    sbUnhandledMsg -> "unhandledMsg"
  )
}

/** Bit positions in the protocol-layer control word driven by the testbench. */
object ProtoCtrl {
  val active = 0
  val retrain = 1
  val linkReset = 2
  val disable = 3

  def word(
      reqActive: Boolean = false,
      reqRetrain: Boolean = false,
      reqLinkReset: Boolean = false,
      reqDisable: Boolean = false
  ): BigInt =
    (if (reqActive) BigInt(1) << active else BigInt(0)) |
      (if (reqRetrain) BigInt(1) << retrain else BigInt(0)) |
      (if (reqLinkReset) BigInt(1) << linkReset else BigInt(0)) |
      (if (reqDisable) BigInt(1) << disable else BigInt(0))
}

/** Two full {ProtocolLayer, D2DAdapter, LogicalPhy} stacks cross-wired at the
  * analog boundary, each built and wired as UcieDigitalTop builds it in the
  * single-clock build. The adapter is real, so the RDI handshakes the LogPhy
  * harness stands in for are driven by hardware here.
  *
  * The analog side is [[LoopbackPhy]]. The register block is not built: the PHY
  * controls sit at their reset values, the adapter advertises Raw Format as
  * software sets it before training, and its mailbox and register target are
  * idle.
  *
  * @param exposeDataPath
  *   exposes the chip-facing data ports. Leaving them tied off lets the
  *   simulator drop the beat packing, which every test pays for across the
  *   reset wait, so only the data tests turn it on.
  * @param exposeAdapterProbes
  *   taps Adapter LSM registers through BoringUtils. The taps register extra
  *   scopes in the Verilator model, so this is an escape hatch: turn it off and
  *   read the same registers from a waveform.
  */
class UcieDigitalLoopbackHarness(
    val afeParams: AfeParams = new AfeParams(),
    val sbParams: SidebandParams = new SidebandParams(),
    val rdiParams: RdiParams = RdiParams(64, 32),
    val fdiParams: FdiParams = FdiParams(64, 32),
    val exposeDataPath: Boolean = false,
    val exposeAdapterProbes: Boolean = true
) extends Module {
  val beatBits = fdiParams.nBytes * 8

  val io = IO(new Bundle {
    val swStartLinkTraining = Input(Vec(2, Bool()))
    val pwrGood = Input(Vec(2, Bool()))
    val protoCtrl = Input(Vec(2, UInt(4.W)))

    val ltState = Output(Vec(2, LTState()))
    val ltsmState = Output(Vec(2, LTSMState()))
    val rdiState = Output(Vec(2, RDIState()))
    val fdiState = Output(Vec(2, FDIState()))
    val adapterLinkInit = Output(Vec(2, LinkInitState()))
    val flags = Output(Vec(2, UInt(DieFlag.width.W)))

    val txValid = Option.when(exposeDataPath)(Input(Vec(2, Bool())))
    val txData = Option.when(exposeDataPath)(Input(Vec(2, UInt(beatBits.W))))
    val rxData = Option.when(exposeDataPath)(Output(Vec(2, UInt(beatBits.W))))
  })

  val phys = Seq.fill(2)(
    Module(
      new LogicalPhy(
        afeParams = afeParams,
        sbParams = sbParams,
        rdiParams = rdiParams
      )
    )
  )
  val adapters =
    Seq.fill(2)(Module(new D2DAdapter(fdiParams, rdiParams, sbParams)))
  val protocols = Seq.fill(2)(
    Module(new ProtocolLayer(fdiParams = fdiParams, sbParams = sbParams))
  )

  for (i <- 0 until 2) {
    val phy = phys(i).io
    val adapter = adapters(i).io
    val proto = protocols(i).io

    val repairClkSwitched = Wire(Bool())
    LoopbackPhy.connect(phy.analog, phys(1 - i).io.analog, repairClkSwitched)
    val tuner = Module(new DefaultTuner(afeParams))
    phy.hwTuner <> tuner.io

    // The single-clock build: both divided domains are this clock
    val mainbandResets = Module(new MainbandResets(false))
    phy.clkRst := mainbandResets.io.out
    adapter.clkRst := mainbandResets.io.out
    proto.clkRst := mainbandResets.io.out

    // The whole stack in two lines, as UcieDigitalTop wires it. Driving any FDI
    // signal here as well would win by last connect and make the protocol layer
    // a decoration.
    proto.fdi <> adapter.fdi
    adapter.rdi <> phy.rdi

    // Error reporting is enabled by these, so tying them low would gate FDI
    // error reporting off rather than leave it at its default.
    proto.ctrl.corrProtoReport := true.B
    proto.ctrl.nonFatalProtoReport := true.B
    proto.ctrl.fatalProtoReport := true.B

    // The adapter's register side. Raw Format resets to 0, and software sets
    // it before training, or {AdvCap.Adapter} resolves to no protocol.
    adapter.regs.rawFormatEnable := true.B
    adapter.regs.swRetrain := io.protoCtrl(i)(ProtoCtrl.retrain)
    adapter.regs.linkReset := false.B
    adapter.regs.remoteRegAccessThreshold := 0.U
    adapter.regs.internalCorrError := false.B
    adapter.regs.internalNonFatalError := false.B
    adapter.regs.internalFatalError := false.B
    adapter.regs.linkDownError := false.B
    adapter.regs.mailboxSideband.req.valid := false.B
    adapter.regs.mailboxSideband.req.bits :=
      0.U.asTypeOf(adapter.regs.mailboxSideband.req.bits)
    adapter.regs.mailboxSideband.resp.ready := true.B
    // As UcieController ties it, with no register block behind it
    adapter.regs.sidebandRegTarget.req.ready := false.B
    adapter.regs.sidebandRegTarget.resp.valid := false.B
    adapter.regs.sidebandRegTarget.resp.bits :=
      0.U.asTypeOf(adapter.regs.sidebandRegTarget.resp.bits)

    // Identical parameters on both dies so PARAM interoperates, and no retries
    // because a retry costs another full timeout.
    LoopbackPhy.tieCtrl(phy.ctrl)
    phy.ctrl.pwrGood := io.pwrGood(i)
    phy.ctrl.swStartLinkTraining := io.swStartLinkTraining(i)

    // In Reset the protocol layer asks for Active on pl_inband_pres by
    // itself. The software request goes with Start Link Training, as the
    // register bridge drives it.
    proto.ctrl.requestActive := io.protoCtrl(i)(ProtoCtrl.active)
    proto.ctrl.requestRetrain := io.protoCtrl(i)(ProtoCtrl.retrain)
    proto.ctrl.requestLinkReset := io.protoCtrl(i)(ProtoCtrl.linkReset)
    proto.ctrl.requestDisable := io.protoCtrl(i)(ProtoCtrl.disable)
    proto.ctrl.requestLinkError := false.B

    proto.mainbandTx.valid := io.txValid.map(_(i)).getOrElse(false.B)
    proto.mainbandTx.bits.data := io.txData.map(_(i)).getOrElse(0.U)
    io.rxData.foreach(_(i) := proto.mainbandRx.bits.data)

    io.ltState(i) := phy.status.ltState
    io.ltsmState(i) := phy.status.currentState
    io.rdiState(i) := phy.rdi.plStateSts
    io.fdiState(i) := adapter.fdi.plStateSts

    val f = Wire(Vec(DieFlag.width, Bool()))
    f.foreach(_ := false.B)

    f(DieFlag.rdiInbandPres) := phy.rdi.plInbandPres
    f(DieFlag.rdiLpReqActive) := adapter.rdi.lpStateReq === RDIStateReq.active
    f(DieFlag.rdiStallReq) := phy.rdi.plStallReq
    f(DieFlag.rdiStallAck) := adapter.rdi.lpStallAck
    f(DieFlag.rdiPlTrdy) := phy.rdi.plTrdy
    f(DieFlag.rdiPlValid) := phy.rdi.plValid
    f(DieFlag.rdiPlWakeAck) := phy.rdi.plWakeAck
    f(DieFlag.phyParamsVld) := phy.status.negotiatedPhyParamSettings.valid
    f(DieFlag.phyRecenter) := phy.rdi.plPhyInRecenter
    f(DieFlag.phyTrainError) := phy.rdi.plTrainError
    f(DieFlag.phyTimedout) := phy.status.trainingTimedout
    f(DieFlag.rdiPlError) := phy.rdi.plError

    f(DieFlag.sbParityErr) := phy.status.sideband.sbParityErrSeen
    f(DieFlag.sbRxQueuesFull) := phy.status.sideband.sbRxPriorityQueuesFullSeen
    f(DieFlag.sbDeserTimedout) := phy.status.sideband.sbDeserializerTimedoutSeen
    f(DieFlag.sbBadRouteUpper) := phy.status.sideband.sbInvalidRouteUpperSeen
    f(DieFlag.sbBadRouteCurr) := phy.status.sideband.sbInvalidRouteCurrSeen
    f(DieFlag.sbBadRouteLower) := phy.status.sideband.sbInvalidRouteLowerSeen
    f(
      DieFlag.sbUnhandledMsg
    ) := phy.status.sideband.sbUnhandledCurrentLayerMsgSeen

    f(DieFlag.fdiInbandPres) := adapter.fdi.plInbandPres
    f(DieFlag.fdiRxActiveReq) := adapter.fdi.plRxActiveReq
    f(DieFlag.fdiRxActiveSts) := proto.fdi.lpRxActiveSts
    f(DieFlag.fdiProtocolVld) := adapter.fdi.plProtocolVld
    f(DieFlag.fdiStallReq) := adapter.fdi.plStallReq
    f(DieFlag.fdiStallAck) := proto.fdi.lpStallAck
    f(DieFlag.fdiLpReqActive) := proto.fdi.lpStateReq === FDIStateReq.active
    f(DieFlag.fdiPlTrdy) := adapter.fdi.plTrdy
    f(DieFlag.fdiPlValid) := adapter.fdi.plValid
    f(DieFlag.fdiLpValid) := proto.fdi.lpValid

    f(DieFlag.negotiatedProto) := proto.status.negotiatedProtocolValid
    f(DieFlag.protoStalled) := proto.status.stalled
    // A level, because a dropped beat is a one-cycle event
    val rxErrorSeen = RegInit(false.B)
    when(proto.status.errUncorrectable) { rxErrorSeen := true.B }
    f(DieFlag.protoRxError) := rxErrorSeen
    f(DieFlag.chipTxReady) := proto.mainbandTx.ready
    f(DieFlag.chipRxValid) := proto.mainbandRx.valid
    f(DieFlag.repairClkSwitched) := repairClkSwitched

    // advCapSent and advCapRcvd stay set once the link is up, until the LSM
    // goes down
    if (exposeAdapterProbes) {
      val lsm = adapters(i).linkManager
      io.adapterLinkInit(i) := BoringUtils.tapAndRead(lsm.initSM.stateReg)
      f(DieFlag.advCapSent) := BoringUtils.tapAndRead(lsm.initSM.advCapSentFlag)
      f(DieFlag.advCapRcvd) := BoringUtils.tapAndRead(lsm.initSM.advCapRcvdFlag)
      f(DieFlag.actReqSent) :=
        BoringUtils.tapAndRead(lsm.requester.io.sentReqActive)
      f(DieFlag.actReqRcvd) :=
        BoringUtils.tapAndRead(lsm.responder.io.peerReqActive)
      f(DieFlag.actRspSent) :=
        BoringUtils.tapAndRead(lsm.responder.io.sentRspActive)
      f(DieFlag.actRspRcvd) :=
        BoringUtils.tapAndRead(lsm.requester.io.rcvdRspActive)
      f(DieFlag.activeEntryDone) := BoringUtils.tapAndRead(lsm.activeEntryDone)
    } else {
      io.adapterLinkInit(i) := LinkInitState.INIT_START
    }

    io.flags(i) := f.asUInt
  }
}

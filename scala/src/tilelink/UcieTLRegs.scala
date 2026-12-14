package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._
import freechips.rocketchip.prci._
import org.chipsalliance.cde.config.Parameters
import freechips.rocketchip.regmapper.{RegField, RegWriteFn, RegFieldDesc}
import freechips.rocketchip.tilelink._
import edu.berkeley.cs.uciedigital.phy._
import edu.berkeley.cs.uciedigital.phytest._
import freechips.rocketchip.diplomacy.{SimpleDevice, AddressSet}
import edu.berkeley.cs.uciedigital.phy.macros.{
  Dcc,
  DccCalParams,
  DccController,
  DccMode,
  DccPinsIO,
  PadDriverCtlIO,
  RxDataLane,
  TxLaneCtlIO
}
import edu.berkeley.cs.uciedigital.utils.Sync3

/** Which controller drives the link. */
object ControllerSel extends ChiselEnum {

  /** PhyTest owns both bands. `BandMode` then picks, per band, whether PhyTest
    * drives it itself or TileLink frames do.
    */
  val phytest = Value(0.U(1.W))

  /** The UCIe digital stack (`UcieDigitalTop`) owns both bands. */
  val ucie = Value(1.U(1.W))
}

class UcieTLRegsIO(
    bufferDepthPerLane: Int = 11,
    numLanes: Int = 16,
    bitCounterWidth: Int = 64,
    addrWidth: Int = 64
) extends Bundle {
  val test = Flipped(
    new PhyTestRegsIO(bufferDepthPerLane, numLanes, bitCounterWidth)
  )
  val phy = Flipped(new PhyRegsIO(numLanes))
  val controllerSel = Output(ControllerSel())
  val mainbandMode = Output(BandMode())
  val sidebandMode = Output(BandMode())
  val creditFlowEnable = Output(Bool())
  val lastSeenTLReq = Input(UInt(addrWidth.W))
  val sbTlRxOverflow = Input(Bool())
  // Drives `txClkP`/`txClkN` on the forwarded-clock lanes from the registers
  // instead of the selected controller's TX queue, for either controller.
  // The clock then keeps running through an empty queue or a datapath reset.
  // Overrides any clock gating by the controller.
  val txClkDirect = Output(Bool())
  // Sticky flags for PhyTest's mainband crossings, each in the clock domain of
  // its PHY end. TX: the TX queue ran empty while PhyTest was feeding it. RX:
  // the RX queue got a word it had no room for. Either means the PHY test
  // clock is slower than the packet rate and words were lost. Cleared by the
  // TX or RX datapath reset.
  val txTestFifoUnderflow = Input(Bool())
  val rxTestFifoOverflow = Input(Bool())
  // The same for the TL path's RX queue, while `mainbandMode` is `tl`. The
  // cause is a packet clock faster than the chip clock that drains it.
  val tlRxFifoOverflow = Input(Bool())
  // Caps how many words PhyTest keeps in its TX queue; zero leaves it
  // uncapped. See `txQueueLimit` in the register map.
  val txQueueLimit = Output(UInt(UcieTLRegs.txQueueLimitWidth.W))
}

object UcieTLRegs {

  /** Cycles the `txDatapathRst` and `rxDatapathRst` strobes are held for after
    * a register write, counted in the PhyTest clock the register block and
    * PhyTest share.
    */
  val rstStrobeCycles = 8

  /** Bytes this block's registers span, from `UcieTLParams.address` up to the
    * UCIe controller's controls.
    */
  val regionSize = UcieController.ctrlBase

  /** Width of `txQueueLimit`, enough to name any occupancy of the TX queue. */
  val txQueueLimitWidth = 6

  /** `txQueueLimit` reset value: half the TX queue. It works for any PHY test
    * clock down to the packet clock (where 10 is the minimum that works), and
    * keeps a word's wait in the queue to about half that of a full queue.
    */
  val txQueueLimitReset = 16
}

/** PhyTest's registers, and the lane controls and modes around it, on the
  * PhyTest clock.
  */
class UcieTLRegs(
    params: UcieTLParams,
    beatBytes: Int
)(implicit
    p: Parameters
) extends ClockSinkDomain(ClockSinkParameters()) {
  def toRegFieldRw[T <: Data](r: T, name: String): RegField = {
    RegField(
      r.getWidth,
      r.asUInt,
      RegWriteFn((valid, data) => {
        when(valid) {
          r := data.asTypeOf(r)
        }
        true.B
      }),
      Some(RegFieldDesc(name, ""))
    )
  }
  def toRegFieldR[T <: Data](r: T, name: String): RegField = {
    RegField.r(r.getWidth, r.asUInt, RegFieldDesc(name, ""))
  }

  /** A slot kept so a per-lane array keeps one stride, for a field that lane
    * does not have: it reads 0 and ignores writes, and nothing backs it.
    */
  def inertField(width: Int, name: String, why: String): RegField =
    RegField(width, RegFieldDesc(name, why))
  val device = new SimpleDevice("ucie_control", Seq("ucbbar,ucie"))
  val node = TLRegisterNode(
    AddressSet.misaligned(params.address, UcieTLRegs.regionSize),
    device,
    "reg/control",
    beatBytes = beatBytes
  )

  override lazy val module = new UcieTLRegsImpl
  class UcieTLRegsImpl extends Impl {
    val io = IO(
      new UcieTLRegsIO(
        params.bufferDepthPerLane,
        params.numLanes,
        params.bitCounterWidth
      )
    )

    val regmap = withClockAndReset(clock, reset) {
      // MMIO registers.
      val testTarget = RegInit(TestTarget.mainband)
      val txTestMode = RegInit(TxTestMode.manual)
      val txDataMode = RegInit(DataMode.finite)
      // A different seed per lane out of reset, so that a run started
      // without writing any still has every lane on its own stream.
      val txLfsrSeed = RegInit(
        VecInit(
          (0 until PhyTest.numTestLanes(params.numLanes)).map(lane =>
            PhyTest.defaultLfsrSeed(lane).U(io.test.txLfsrSeed(0).getWidth.W)
          )
        )
      )
      val txDatapathRst = Wire(DecoupledIO(UInt(1.W)))
      val txFsmRst = Wire(DecoupledIO(UInt(1.W)))
      val txExecute = Wire(DecoupledIO(UInt(1.W)))
      val txWriteChunk = Wire(DecoupledIO(UInt(1.W)))
      val txManualRepeatPeriod =
        RegInit(0.U(io.test.txManualRepeatPeriod.getWidth.W))
      val txPacketsToSend =
        RegInit(0.U(io.test.txPacketsToSend.getWidth.W))
      // A running forwarded clock out of reset, so that `TxClkGater` and
      // `txClkDirect` clock the link before anything is written.
      val txClkP = RegInit(Codegen.defaultClkP.U(32.W))
      val txClkN = RegInit(Codegen.defaultClkN.U(32.W))
      val txValid = RegInit(0.U(32.W))
      val txDataLaneGroup =
        RegInit(0.U(io.test.txDataLaneGroup.getWidth.W))
      val txDataOffset = RegInit(0.U(io.test.txDataOffset.getWidth.W))
      val txDataChunkIn0 = RegInit(0.U(64.W))
      val txDataChunkIn1 = RegInit(0.U(64.W))
      val rxDataMode = RegInit(DataMode.infinite)
      val rxLfsrSeed = RegInit(
        VecInit(
          (0 until PhyTest.numTestLanes(params.numLanes)).map(lane =>
            PhyTest.defaultLfsrSeed(lane).U(io.test.rxLfsrSeed(0).getWidth.W)
          )
        )
      )
      val rxValid = RegInit(0.U(32.W))
      val rxDatapathRst = Wire(DecoupledIO(UInt(1.W)))
      val rxFsmRst = Wire(DecoupledIO(UInt(1.W)))
      val rxPacketsToReceive =
        RegInit(0.U(io.test.rxPacketsToReceive.getWidth.W))
      val rxPauseCounters = RegInit(0.U(1.W))
      val rxDataLane = RegInit(0.U(io.test.rxDataLane.getWidth.W))
      val rxDataOffset = RegInit(0.U(io.test.rxDataOffset.getWidth.W))

      // Physical lane carrying the valid signal in each direction. Reset to the
      // dedicated valid lane; see `PhyRegsIO` for the other select codes.
      val txValidLaneSel = RegInit(
        Phy
          .defaultValidLaneSel(params.numLanes)
          .U(Phy.validLaneSelWidth(params.numLanes).W)
      )
      val rxValidLaneSel = RegInit(
        Phy
          .defaultValidLaneSel(params.numLanes)
          .U(Phy.validLaneSelWidth(params.numLanes).W)
      )
      val txctl = RegInit(VecInit(Seq.fill(params.numLanes + 5)({
        val w = Wire(new TxLaneDigitalCtlIO)
        // Every driver segment off out of reset, so a lane stays quiet until
        // software brings it up.
        w.tile := TxLaneCtlIO.off
        // The lane already sends its word bit 0 first, so the identity puts it
        // on the wire in plain bit order. Software can program any other
        // mapping.
        for (i <- 0 until 32) {
          w.shuffler(i) := i.U(5.W)
        }
        w.sample_negedge := false.B
        // Driven by the DCC controller; see `dcc` below.
        w.dcc := DccPinsIO.idle
        w
      })))
      val rxctl = RegInit(VecInit(Seq.fill(params.numLanes + 5)({
        val w = Wire(new RxLaneDigitalCtlIO)
        // Unterminated, the front end's DAC at mid-scale, no added clock
        // delay; software trims from here.
        w.tile.Dctrl := 0.U
        w.tile.RES_ON := 0.U
        w.tile.VREF := RxDataLane.VrefMid.U
        // The lane already hands over its word in arrival order, so the
        // identity reads it in wire order. Software can program any other
        // mapping.
        for (i <- 0 until 32) {
          w.shuffler(i) := i.U(5.W)
        }
        w.sample_negedge := false.B
        // Driven by the DCC controller; see `dcc` below.
        w.dcc := DccPinsIO.idle
        w
      })))
      // DEBUG CIRCUITRY
      // Everything below drives the tester's debug hardware rather than the
      // link: the observation bumps and the TX data debug lane.
      //
      // Pad drivers for the observation bumps, `mux0` then `mux1`.
      val debugDriverctl = RegInit(VecInit(Seq.fill(PhyTest.NumDebugDrivers)({
        val w = Wire(new PadDriverCtlIO)
        w.pu_ctl := 0.U
        w.pd_ctl := 0.U
        w.en := false.B
        w.en_b := true.B
        w
      })))
      // What each observation bump watches, `mux0` then `mux1`: independent
      // indices into `PhyTest.DebugMuxInputs`.
      val debugMuxSel = RegInit(
        VecInit(
          Seq.fill(PhyTest.NumDebugDrivers)(
            0.U(io.test.debugMuxSel.head.getWidth.W)
          )
        )
      )
      val debugTxctl = RegInit({
        val w = Wire(new TxLaneDigitalCtlIO)
        // Every driver segment off out of reset, so a lane stays quiet until
        // software brings it up.
        w.tile := TxLaneCtlIO.off
        // Plain bit order, as on the other TX lanes.
        for (i <- 0 until 32) {
          w.shuffler(i) := i.U(5.W)
        }
        w.sample_negedge := false.B
        w.dcc := DccPinsIO.idle
        w
      })

      // DUTY-CYCLE CORRECTORS
      // Every TX and RX tile has one, the P forwarded-clock RX tile included.
      // One `DccController` drives them all: open loop (each lane's
      // `txDcc`/`rxDcc` register straight to its pins), or calibrating the
      // lanes in the masks, once or continuously. `txDcc`, its results and
      // `dccCalTxMask` are indexed like `txctl`, with the TX debug lane last;
      // `rxDcc`, its results and `dccCalRxMask` like `rxctl` (the N clock
      // bump's entries do nothing: it has no tile).
      val numTxDcc = params.numLanes + 6
      val numRxctl = params.numLanes + 5
      val txDcc = RegInit(VecInit(Seq.fill(numTxDcc)(DccPinsIO.idle)))
      val rxDcc = RegInit(VecInit(Seq.fill(numRxctl)(DccPinsIO.idle)))
      val dccMode = RegInit(DccMode.OpenLoop.U(DccMode.Width.W))
      // Load band for every corrector: 0 16 GHz, 1 12 GHz, 2 8 GHz, matching
      // the main clock. Out of reset, PLL8.
      val dccBand = RegInit(2.U(Dcc.BandWidth.W))
      val dccCalParams = RegInit(DccCalParams.default)
      val dccCalTxMask = RegInit(((BigInt(1) << numTxDcc) - 1).U(numTxDcc.W))
      val dccCalRxMask = RegInit(((BigInt(1) << numRxctl) - 1).U(numRxctl.W))
      val dccCalStart = Wire(DecoupledIO(UInt(1.W)))
      dccCalStart.ready := true.B
      // The controller's lanes: every TX tile in `txDcc` order, then the RX
      // tiles in `rxctl` order. The PHY's RX lanes are clocked by the RX clock
      // (group 1); the TX tiles, and the loopback receiver, which samples with
      // a TX clock, by the TX clock (group 0).
      val rxDccLanes =
        (0 until Phy.numRxLanes(params.numLanes)) :+ (params.numLanes + 4)
      val dcc = Module(
        new DccController(
          Seq.fill(numTxDcc)(0) ++ rxDccLanes.map(l =>
            if (l == params.numLanes + 4) 0 else 1
          )
        )
      )
      dcc.io.mode := dccMode
      dcc.io.start := dccCalStart.valid
      dcc.io.laneMask := Cat(
        VecInit(rxDccLanes.map(dccCalRxMask(_))).asUInt,
        dccCalTxMask
      )
      dcc.io.params := dccCalParams
      dcc.io.band := dccBand
      dcc.io.openLoop := VecInit(txDcc ++ rxDccLanes.map(rxDcc(_)))
      dcc.io.cmpQ := VecInit(
        io.phy.txDccCmpQ ++
          Seq(io.test.loopbackTxDccCmpQ, io.test.txDebugDccCmpQ) ++
          io.phy.rxDccCmpQ :+ io.test.loopbackRxDccCmpQ
      )
      dcc.io.groupToggle := VecInit(io.phy.txDivToggle, io.phy.rxDivToggle)
      def txDccPins(l: Int): DccPinsIO = dcc.io.pins(l)
      def rxDccPins(l: Int): DccPinsIO =
        dcc.io.pins(numTxDcc + rxDccLanes.indexOf(l))
      // Each lane's result: code, RDAC, whether it has a calibration, and its
      // comparator's live decision, synchronized.
      def dccResult(i: Int): UInt = Cat(
        dcc.io.resultCode(i).asUInt,
        dcc.io.resultRdac(i),
        dcc.io.calibrated(i),
        dcc.io.cmpQSync(i)
      )

      val debugTxTestMode = RegInit(TxTestMode.manual)
      val debugTxDataMode = RegInit(DataMode.finite)
      val debugTxLfsrSeed = RegInit(1.U(64.W))
      val debugTxFsmRst = Wire(DecoupledIO(UInt(1.W)))
      val debugTxExecute = Wire(DecoupledIO(UInt(1.W)))
      debugTxFsmRst.ready := true.B
      debugTxExecute.ready := true.B
      val debugTxManualRepeatPeriod = RegInit(0.U(6.W))
      val debugTxPacketsToSend = RegInit(0.U(params.bitCounterWidth.W))
      val debugData = RegInit(VecInit(Seq.fill(16)(0.U(64.W))))

      // Sideband tester: stages one 64-bit packet each way over the
      // single-bit sideband. See `SidebandTestRegsIO`.
      val sbTxPacket = RegInit(0.U(io.test.sb.txPacket.getWidth.W))
      val sbTxSend = Wire(DecoupledIO(UInt(1.W)))
      val sbRxPop = Wire(DecoupledIO(UInt(1.W)))
      val sbRxRst = Wire(DecoupledIO(UInt(1.W)))
      sbTxSend.ready := true.B
      sbRxPop.ready := true.B
      sbRxRst.ready := true.B

      val controllerSel = RegInit(ControllerSel.phytest)
      val mainbandMode = RegInit(BandMode.manual)
      val sidebandMode = RegInit(BandMode.manual)
      io.controllerSel := controllerSel
      io.mainbandMode := mainbandMode
      io.sidebandMode := sidebandMode

      val creditFlowEnable = RegInit(true.B)
      io.creditFlowEnable := creditFlowEnable

      val lastSeenTLReq = RegInit(0.U)
      lastSeenTLReq := io.lastSeenTLReq

      // The flag is sticky and set in the digital clock domain, which is
      // asynchronous to the PhyTest clock of the registers. It goes through the
      // shared helper, so every crossing in the design is greppable.
      val sbTlRxOverflow = Sync3(io.sbTlRxOverflow)

      // Controls added on top of the original test modes. Each resets to the
      // value that leaves those modes unchanged. See `PhyTestRegsIO`.
      val rxStartMode = RegInit(RxStartMode.valid)
      val rxBurstMode = RegInit(false.B)
      val rxValidStartThreshold = RegInit(
        PhyTest.rxValidStartThresholdReset.U(
          log2Ceil(Phy.SerdesRatio + 1).W
        )
      )
      val rxSelfSync = RegInit(false.B)
      val rxAutoSeed = RegInit(false.B)
      val rxManualCheck = RegInit(false.B)
      val rxMonitor = RegInit(false.B)
      val rxCaptureMode = RegInit(CaptureMode.first)
      // Half the SRAM after the trigger, so it is centered in what is kept.
      val rxCapturePostTrigger = RegInit(
        (1 << (params.bufferDepthPerLane - 5 - 1))
          .U(io.test.rxCapturePostTrigger.getWidth.W)
      )
      val rxTriggerLaneMask = RegInit(
        ((BigInt(1) << PhyTest.numTestLanes(params.numLanes)) - 1)
          .U(io.test.rxTriggerLaneMask.getWidth.W)
      )
      val txBurstPackets = RegInit(0.U(io.test.txBurstPackets.getWidth.W))
      val txIdlePackets = RegInit(0.U(io.test.txIdlePackets.getWidth.W))
      val txClkGate = RegInit(false.B)
      // No preamble, as UCIe sends, and a packet of postamble: twice what
      // UCIe asks for, but a whole packet keeps the RX word boundary in place.
      // See `PhyTestRegsIO.txClkGate`.
      val txClkPreamble = RegInit(0.U(io.test.txClkPreamble.getWidth.W))
      val txClkPostamble = RegInit(
        (32 / PhyTest.ClkPostambleUi).U(io.test.txClkPostamble.getWidth.W)
      )
      val txClkParkAlternate = RegInit(true.B)
      val txTrackClk = RegInit(false.B)
      // A clock, as the forwarded-clock lanes carry it.
      val txTrackWord = RegInit(BigInt("55555555", 16).U(32.W))
      val rxCaptureStart = RegInit(0.U(io.test.rxCaptureStart.getWidth.W))
      val txInjectError = Wire(DecoupledIO(UInt(1.W)))
      txInjectError.ready := true.B
      val txInjectLane = RegInit(0.U(io.test.txInjectLane.getWidth.W))
      val trackCntRst = Wire(DecoupledIO(UInt(1.W)))
      trackCntRst.ready := true.B
      val trackCntHold = RegInit(false.B)
      val txClkDirect = RegInit(false.B)
      io.txClkDirect := txClkDirect
      val txClkPFromSram = RegInit(false.B)
      // 2-FF syncs, like `sbTlRxOverflow`: each flag is sticky and set on a
      // packet clock.
      val txTestFifoUnderflow =
        RegNext(RegNext(io.txTestFifoUnderflow, false.B), false.B)
      val rxTestFifoOverflow =
        RegNext(RegNext(io.rxTestFifoOverflow, false.B), false.B)
      val tlRxFifoOverflow =
        RegNext(RegNext(io.tlRxFifoOverflow, false.B), false.B)
      val txLaneFixed = RegInit(0.U(io.test.txLaneFixed.getWidth.W))
      val txLaneInvert = RegInit(0.U(io.test.txLaneInvert.getWidth.W))
      val txFixedWord = RegInit(0.U(io.test.txFixedWord.getWidth.W))
      val rxLaneFixed = RegInit(0.U(io.test.rxLaneFixed.getWidth.W))
      val rxLaneInvert = RegInit(0.U(io.test.rxLaneInvert.getWidth.W))
      val rxFixedWord = RegInit(0.U(io.test.rxFixedWord.getWidth.W))
      val rxErrPosLane = RegInit(0.U(io.test.rxErrPosLane.getWidth.W))
      val rxErrClassLane = RegInit(0.U(io.test.rxErrClassLane.getWidth.W))
      // Caps the words PhyTest keeps in its TX queue, for low latency from its
      // TX to the wire. Zero lets the queue fill, which costs its whole depth.
      // A cap smaller than the queue's synchronizer lag runs it empty, which
      // `txTestFifoUnderflow` reports. The closer the PHY test clock is to the
      // packet clock, the larger the cap must be. At 16 GT/s, 8 works with an
      // 800 MHz PHY test clock and 10 with 500 MHz, the slowest that keeps up.
      // See `UcieTLRegs.txQueueLimitReset`.
      val txQueueLimit =
        RegInit(UcieTLRegs.txQueueLimitReset.U(UcieTLRegs.txQueueLimitWidth.W))
      io.txQueueLimit := txQueueLimit
      // See `PhyRegsIO.txUiDelay` and `rxUiDelay`.
      val txUiDelay = RegInit(
        VecInit(
          Seq.fill(Phy.numTxLanes(params.numLanes))(
            0.U(Phy.uiDelayWidth.W)
          )
        )
      )
      val rxUiDelay = RegInit(
        VecInit(
          Seq.fill(Phy.numRxDataLanes(params.numLanes))(
            0.U(Phy.uiDelayWidth.W)
          )
        )
      )

      txDatapathRst.ready := true.B
      txFsmRst.ready := true.B
      txExecute.ready := true.B
      txWriteChunk.ready := true.B
      rxDatapathRst.ready := true.B
      rxFsmRst.ready := true.B

      // Stretches a one-cycle register write to `UcieTLRegs.rstStrobeCycles`
      // cycles, for the datapath resets. The FSM resets stay one cycle: they
      // clear logic on this clock, and a longer one would swallow a
      // `txExecute` or `txInjectError` written just after.
      def stretched(pulse: Bool): Bool = {
        val remaining =
          RegInit(0.U(log2Ceil(UcieTLRegs.rstStrobeCycles).W))
        when(pulse) {
          remaining := (UcieTLRegs.rstStrobeCycles - 1).U
        }.elsewhen(remaining =/= 0.U) {
          remaining := remaining - 1.U
        }
        pulse || remaining =/= 0.U
      }

      def applyShift[T <: Data](data: T, cycles: Int = 0): T = {
        if (cycles > 0) {
          ShiftRegister(data, cycles, true.B)
        } else {
          data
        }
      }

      io.test.txDataChunkIn.bits := applyShift(
        Cat(txDataChunkIn1, txDataChunkIn0)
      )
      io.test.txDataChunkIn.valid := applyShift(
        txWriteChunk.valid
      )
      io.test.txDataLaneGroup := applyShift(txDataLaneGroup)
      io.test.txDataOffset := applyShift(txDataOffset)

      io.test.testTarget := applyShift(testTarget)
      io.test.mainbandMode := applyShift(mainbandMode)
      io.test.sidebandMode := applyShift(sidebandMode)
      io.test.txTestMode := applyShift(txTestMode)
      io.test.txDataMode := applyShift(txDataMode)
      io.test.txLfsrSeed := applyShift(txLfsrSeed)
      // Registered: each drives an async reset synchronizer's input, where a
      // glitch from the write decode or counter compare would reset the
      // datapath mid-run.
      io.test.txDatapathRst :=
        applyShift(RegNext(stretched(txDatapathRst.valid), false.B))
      io.test.txFsmRst := applyShift(txFsmRst.valid)
      io.test.txExecute := applyShift(txExecute.valid)
      io.test.txManualRepeatPeriod := applyShift(txManualRepeatPeriod)
      io.test.txPacketsToSend := applyShift(txPacketsToSend)
      io.test.txClkP := applyShift(txClkP)
      io.test.txClkN := applyShift(txClkN)
      io.test.txValid := applyShift(txValid)
      io.test.rxDataMode := applyShift(rxDataMode)
      io.test.rxLfsrSeed := applyShift(rxLfsrSeed)
      io.test.rxValid := applyShift(rxValid)
      io.test.rxDatapathRst :=
        applyShift(RegNext(stretched(rxDatapathRst.valid), false.B))
      io.test.rxFsmRst := applyShift(rxFsmRst.valid)
      io.test.rxPacketsToReceive := applyShift(rxPacketsToReceive)
      io.test.rxPauseCounters := applyShift(rxPauseCounters)
      io.test.rxDataLane := applyShift(rxDataLane)
      io.test.rxDataOffset := applyShift(rxDataOffset)
      io.test.sb.txPacket := applyShift(sbTxPacket)
      io.test.sb.txSend := applyShift(sbTxSend.valid)
      io.test.sb.rxPop := applyShift(sbRxPop.valid)
      io.test.sb.rxRst := applyShift(sbRxRst.valid)
      // Moving valid onto another lane is a test function, not a UCIe spec
      // feature, so these go to PhyTest, not the PHY.
      io.test.txValidLaneSel := applyShift(txValidLaneSel)
      io.test.rxValidLaneSel := applyShift(rxValidLaneSel)
      // Each lane's control, with its corrector's pins from the controller.
      def withTxDcc(c: TxLaneDigitalCtlIO, l: Int): TxLaneDigitalCtlIO = {
        val w = WireDefault(c)
        w.dcc := txDccPins(l)
        w
      }
      def withRxDcc(c: RxLaneDigitalCtlIO, l: Int): RxLaneDigitalCtlIO = {
        val w = WireDefault(c)
        w.dcc := (if (rxDccLanes.contains(l)) rxDccPins(l) else DccPinsIO.idle)
        w
      }
      io.phy.txctl := applyShift(
        VecInit((0 until params.numLanes + 4).map(l => withTxDcc(txctl(l), l)))
      )
      io.phy.rxctl := applyShift(
        VecInit((0 until params.numLanes + 4).map(l => withRxDcc(rxctl(l), l)))
      )
      io.phy.txUiDelay := applyShift(txUiDelay)
      io.phy.rxUiDelay := applyShift(rxUiDelay)
      io.test.rxUiDelay := applyShift(rxUiDelay)
      // The last lane control slot belongs to the tester's loopback pair, which
      // lives in PhyTest rather than in the PHY.
      io.test.loopbackTxctl := applyShift(
        withTxDcc(txctl(params.numLanes + 4), params.numLanes + 4)
      )
      io.test.loopbackRxctl := applyShift(
        withRxDcc(rxctl(params.numLanes + 4), params.numLanes + 4)
      )

      // Debug circuitry: the observation bump drivers and the TX data debug
      // lane, all owned by PhyTest.
      io.test.driverctl := applyShift(debugDriverctl)
      io.test.debugMuxSel := applyShift(debugMuxSel)
      io.test.txctl := applyShift(withTxDcc(debugTxctl, params.numLanes + 5))
      io.test.txDebugTestMode := applyShift(debugTxTestMode)
      io.test.txDebugDataMode := applyShift(debugTxDataMode)
      io.test.txDebugLfsrSeed := applyShift(debugTxLfsrSeed)
      io.test.txDebugFsmRst := applyShift(debugTxFsmRst.valid)
      io.test.txDebugExecute := applyShift(debugTxExecute.valid)
      io.test.txDebugManualRepeatPeriod := applyShift(
        debugTxManualRepeatPeriod
      )
      io.test.txDebugPacketsToSend := applyShift(debugTxPacketsToSend)
      io.test.txDebugData := applyShift(debugData)

      io.test.rxStartMode := applyShift(rxStartMode)
      io.test.rxBurstMode := applyShift(rxBurstMode)
      io.test.rxValidStartThreshold := applyShift(rxValidStartThreshold)
      io.test.rxSelfSync := applyShift(rxSelfSync)
      io.test.rxAutoSeed := applyShift(rxAutoSeed)
      io.test.rxManualCheck := applyShift(rxManualCheck)
      io.test.rxMonitor := applyShift(rxMonitor)
      io.test.rxCaptureMode := applyShift(rxCaptureMode)
      io.test.rxCapturePostTrigger := applyShift(rxCapturePostTrigger)
      io.test.rxTriggerLaneMask := applyShift(rxTriggerLaneMask)
      io.test.txBurstPackets := applyShift(txBurstPackets)
      io.test.txIdlePackets := applyShift(txIdlePackets)
      io.test.txClkGate := applyShift(txClkGate)
      io.test.txClkPreamble := applyShift(txClkPreamble)
      io.test.txClkPostamble := applyShift(txClkPostamble)
      io.test.txClkParkAlternate := applyShift(txClkParkAlternate)
      io.test.txTrackClk := applyShift(txTrackClk)
      io.test.txClkPFromSram := applyShift(txClkPFromSram)
      io.test.txTrackWord := applyShift(txTrackWord)
      io.test.rxCaptureStart := applyShift(rxCaptureStart)
      io.test.txInjectError := applyShift(txInjectError.valid)
      io.test.txInjectLane := applyShift(txInjectLane)
      io.test.trackCntRst := applyShift(trackCntRst.valid)
      io.test.trackCntHold := applyShift(trackCntHold)
      io.test.txLaneFixed := applyShift(txLaneFixed)
      io.test.txLaneInvert := applyShift(txLaneInvert)
      io.test.txFixedWord := applyShift(txFixedWord)
      io.test.rxLaneFixed := applyShift(rxLaneFixed)
      io.test.rxLaneInvert := applyShift(rxLaneInvert)
      io.test.rxFixedWord := applyShift(rxFixedWord)
      io.test.rxErrPosLane := applyShift(rxErrPosLane)
      io.test.rxErrClassLane := applyShift(rxErrClassLane)
      // A link without the TX data debug lane keeps that lane's register slots
      // and names, so every link has one register layout, but backs them with
      // nothing: each reads 0 and drops writes.
      def txDebugField(f: RegField): RegField =
        if (params.hasTxDebugLane) f
        else RegField.r(f.width, 0.U(f.width.W), f.desc.orNull)
      if (!params.hasTxDebugLane) {
        Seq(debugTxFsmRst, debugTxExecute).foreach { strobe =>
          strobe.valid := false.B
          strobe.bits := 0.U
        }
      }

      // String name should always be camel case with an underscore to separate indices.
      // Adjacent indices should be contiguous in memory. Increasing index should correspond to increasing memory address.
      val mmioRegs = Seq(
        toRegFieldRw(testTarget, "testTarget"),
        toRegFieldRw(txTestMode, "txTestMode"),
        toRegFieldRw(txDataMode, "txDataMode")
      ) ++ (0 until PhyTest.numTestLanes(params.numLanes)).map((i: Int) => {
        toRegFieldRw(txLfsrSeed(i), s"txLfsrSeed_$i")
      }) ++ Seq(
        RegField.w(1, txDatapathRst, RegFieldDesc("txDatapathRst", "")),
        RegField.w(1, txFsmRst, RegFieldDesc("txFsmRst", "")),
        RegField.w(1, txExecute, RegFieldDesc("txExecute", "")),
        RegField.w(1, txWriteChunk, RegFieldDesc("txWriteChunk", "")),
        toRegFieldR(
          applyShift(io.test.txPacketsSent),
          "txPacketsSent"
        ),
        toRegFieldRw(txManualRepeatPeriod, "txManualRepeatPeriod"),
        toRegFieldRw(txPacketsToSend, "txPacketsToSend"),
        toRegFieldRw(txClkP, "txClkP"),
        toRegFieldRw(txClkN, "txClkN"),
        toRegFieldRw(txDataLaneGroup, "txDataLaneGroup"),
        toRegFieldRw(txDataOffset, "txDataOffset"),
        toRegFieldRw(txDataChunkIn0, "txDataChunkIn0"),
        toRegFieldRw(txDataChunkIn1, "txDataChunkIn1"),
        toRegFieldR(
          applyShift(io.test.txDataChunkOut(63, 0)),
          "txDataChunkOut0"
        ),
        toRegFieldR(
          applyShift(io.test.txDataChunkOut(127, 64)),
          "txDataChunkOut1"
        )
      ) ++ Seq(
        toRegFieldR(
          applyShift(io.test.txTestState),
          "txTestState"
        ),
        toRegFieldRw(rxDataMode, s"rxDataMode")
      ) ++ (0 until PhyTest.numTestLanes(params.numLanes)).map((i: Int) => {
        toRegFieldRw(rxLfsrSeed(i), s"rxLfsrSeed_$i")
      }) ++ (0 until PhyTest.numTestLanes(params.numLanes)).map((i: Int) => {
        toRegFieldR(
          applyShift(io.test.rxBitErrors(i)),
          s"rxBitErrors_$i"
        )
      }) ++ (0 until PhyTest.numTestLanes(params.numLanes)).map((i: Int) => {
        toRegFieldR(
          applyShift(io.test.rxBitErrorsEarly(i)),
          s"rxBitErrorsEarly_$i"
        )
      }) ++ (0 until PhyTest.numTestLanes(params.numLanes)).map((i: Int) => {
        toRegFieldR(
          applyShift(io.test.rxBitErrorsLate(i)),
          s"rxBitErrorsLate_$i"
        )
      }) ++ Seq(
        RegField.w(1, rxDatapathRst, RegFieldDesc("rxDatapathRst", "")),
        RegField.w(1, rxFsmRst, RegFieldDesc("rxFsmRst", "")),
        toRegFieldRw(rxPacketsToReceive, "rxPacketsToReceive"),
        toRegFieldRw(rxPauseCounters, "rxPauseCounters"),
        toRegFieldR(
          applyShift(io.test.rxPacketsReceived),
          "rxPacketsReceived"
        ),
        toRegFieldR(
          applyShift(io.test.rxSignature),
          "rxSignature"
        ),
        toRegFieldR(
          applyShift(io.test.rxIdleWordsObserved),
          "rxIdleWordsObserved"
        ),
        toRegFieldRw(rxDataLane, "rxDataLane"),
        toRegFieldRw(rxDataOffset, "rxDataOffset"),
        toRegFieldR(
          applyShift(io.test.rxDataChunk),
          "rxDataChunk"
        )
      ) ++ (0 until params.numLanes + 5).flatMap((i: Int) => {
        Seq(
          toRegFieldRw(txctl(i).tile, s"txctl_${i}_tile")
        ) ++ (0 until 32).map((j: Int) =>
          toRegFieldRw(txctl(i).shuffler(j), s"txctl_${i}_shuffler_$j")
        ) ++ Seq(
          toRegFieldRw(txctl(i).sample_negedge, s"txctl_${i}_sampleNegedge")
        )
      }) ++ (0 until params.numLanes + 5).flatMap((i: Int) => {
        // The N clock bump has only its termination, no receiver, so of its
        // entry only `resOn` does anything
        val noRx = i == Phy.clkNLane(params.numLanes)
        def rw[D <: Data](r: D, name: String): RegField =
          if (noRx) inertField(r.getWidth, name, "N clock bump: no receiver")
          else toRegFieldRw(r, name)
        Seq(
          toRegFieldRw(rxctl(i).tile.RES_ON, s"rxctl_${i}_resOn"),
          rw(rxctl(i).tile.VREF, s"rxctl_${i}_vref")
        ) ++ (0 until 32).map((j: Int) =>
          rw(rxctl(i).shuffler(j), s"rxctl_${i}_shuffler_$j")
        ) ++ Seq(
          rw(rxctl(i).sample_negedge, s"rxctl_${i}_sampleNegedge"),
          // Where `rxDelay` was, a field nothing read, so no RX address
          // moves.
          rw(rxctl(i).tile.Dctrl, s"rxctl_${i}_dctrl")
        )
      }) ++ Seq(
        toRegFieldRw(debugTxTestMode, "debugTxTestMode"),
        toRegFieldRw(debugTxDataMode, "debugTxDataMode"),
        toRegFieldRw(debugTxLfsrSeed, s"debugTxLfsrSeed"),
        RegField.w(1, debugTxFsmRst, RegFieldDesc("debugTxFsmRst", "")),
        RegField.w(1, debugTxExecute, RegFieldDesc("debugTxExecute", "")),
        toRegFieldRw(debugTxManualRepeatPeriod, "debugTxManualRepeatPeriod"),
        toRegFieldRw(debugTxPacketsToSend, "debugTxPacketsToSend")
      ).map(txDebugField) ++ (0 until 16).map((i: Int) => {
        txDebugField(toRegFieldRw(debugData(i), s"debugData_${i}"))
      }) ++ (0 until debugDriverctl.length).map((i: Int) => {
        toRegFieldRw(debugDriverctl(i), s"debugDriverctl_${i}")
      }) ++ (Seq(
        toRegFieldRw(debugTxctl.tile, s"debugTxctlTile")
      ) ++ (0 until 32).map((j: Int) =>
        toRegFieldRw(debugTxctl.shuffler(j), s"debugTxctlShuffler_$j")
      ) ++ Seq(
        toRegFieldR(
          applyShift(io.test.txDebugState),
          "debugTxTestState"
        ),
        toRegFieldR(
          applyShift(io.test.txDebugPacketsEnqueued),
          "debugTxPacketsSent"
        )
      )).map(txDebugField) ++ (0 until debugMuxSel.length).map((i: Int) =>
        toRegFieldRw(debugMuxSel(i), s"debugMuxSel_${i}")
      ) ++ Seq(
        toRegFieldRw(txValid, "txValid"),
        toRegFieldRw(rxValid, "rxValid"),
        toRegFieldRw(controllerSel, "controllerSel"),
        toRegFieldRw(mainbandMode, "mainbandMode"),
        toRegFieldRw(sidebandMode, "sidebandMode"),
        toRegFieldRw(creditFlowEnable, "creditFlowEnable"),
        toRegFieldRw(txValidLaneSel, "txValidLaneSel"),
        toRegFieldRw(rxValidLaneSel, "rxValidLaneSel"),
        RegField.r(64, lastSeenTLReq, RegFieldDesc("lastSeenTLReq", "")),
        toRegFieldRw(sbTxPacket, "sbTxPacket"),
        RegField.w(1, sbTxSend, RegFieldDesc("sbTxSend", "")),
        toRegFieldR(applyShift(io.test.sb.txBusy), "sbTxBusy"),
        toRegFieldR(applyShift(io.test.sb.rxPacket), "sbRxPacket"),
        toRegFieldR(applyShift(io.test.sb.rxValid), "sbRxValid"),
        RegField.w(1, sbRxPop, RegFieldDesc("sbRxPop", "")),
        toRegFieldR(applyShift(io.test.sb.rxOverflow), "sbRxOverflow"),
        RegField.w(1, sbRxRst, RegFieldDesc("sbRxRst", "")),
        toRegFieldR(sbTlRxOverflow, "sbTlRxOverflow")
      ) ++ Seq(
        // Everything from here on was added after the original test modes, and
        // goes at the end so that no earlier address moves.
        toRegFieldRw(rxStartMode, "rxStartMode"),
        toRegFieldRw(rxBurstMode, "rxBurstMode"),
        toRegFieldRw(rxSelfSync, "rxSelfSync"),
        toRegFieldRw(rxMonitor, "rxMonitor"),
        toRegFieldRw(rxCaptureMode, "rxCaptureMode"),
        toRegFieldRw(rxCapturePostTrigger, "rxCapturePostTrigger"),
        toRegFieldRw(rxTriggerLaneMask, "rxTriggerLaneMask"),
        toRegFieldR(
          applyShift(io.test.rxCaptureTriggered),
          "rxCaptureTriggered"
        ),
        toRegFieldR(
          applyShift(io.test.rxCaptureTriggerPacket),
          "rxCaptureTriggerPacket"
        ),
        toRegFieldRw(txBurstPackets, "txBurstPackets"),
        toRegFieldRw(txIdlePackets, "txIdlePackets"),
        toRegFieldRw(txClkGate, "txClkGate"),
        toRegFieldRw(txClkPreamble, "txClkPreamble"),
        toRegFieldRw(txClkPostamble, "txClkPostamble"),
        toRegFieldRw(txTrackClk, "txTrackClk"),
        RegField.w(1, txInjectError, RegFieldDesc("txInjectError", "")),
        toRegFieldRw(txInjectLane, "txInjectLane"),
        toRegFieldR(applyShift(io.test.trackOnes), "trackOnes"),
        toRegFieldR(applyShift(io.test.trackZeros), "trackZeros"),
        RegField.w(1, trackCntRst, RegFieldDesc("trackCntRst", "")),
        toRegFieldRw(trackCntHold, "trackCntHold"),
        toRegFieldRw(txClkDirect, "txClkDirect"),
        toRegFieldR(txTestFifoUnderflow, "txTestFifoUnderflow"),
        toRegFieldR(rxTestFifoOverflow, "rxTestFifoOverflow"),
        toRegFieldR(
          applyShift(io.test.loopbackRxOverflow),
          "loopbackRxFifoOverflow"
        ),
        toRegFieldRw(txTrackWord, "txTrackWord"),
        toRegFieldRw(rxCaptureStart, "rxCaptureStart"),
        toRegFieldR(
          applyShift(io.test.loopbackTxUnderflow),
          "loopbackTxFifoUnderflow"
        ),
        toRegFieldR(
          applyShift(io.test.txDebugUnderflow),
          "txDebugFifoUnderflow"
        ),
        toRegFieldR(applyShift(io.test.trackOnesEven), "trackOnesEven"),
        toRegFieldRw(rxManualCheck, "rxManualCheck"),
        toRegFieldRw(txLaneFixed, "txLaneFixed"),
        toRegFieldRw(txLaneInvert, "txLaneInvert"),
        toRegFieldRw(txFixedWord, "txFixedWord"),
        toRegFieldRw(rxLaneFixed, "rxLaneFixed"),
        toRegFieldRw(rxLaneInvert, "rxLaneInvert"),
        toRegFieldRw(rxFixedWord, "rxFixedWord"),
        toRegFieldR(applyShift(io.test.rxLaneErrored), "rxLaneErrored"),
        toRegFieldRw(rxErrPosLane, "rxErrPosLane"),
        toRegFieldR(applyShift(io.test.rxErrPosMask), "rxErrPosMask"),
        toRegFieldRw(rxErrClassLane, "rxErrClassLane"),
        toRegFieldR(applyShift(io.test.rxErrRiseOne), "rxErrRiseOne"),
        toRegFieldR(applyShift(io.test.rxErrRiseZero), "rxErrRiseZero"),
        toRegFieldR(applyShift(io.test.rxErrFallOne), "rxErrFallOne"),
        toRegFieldR(applyShift(io.test.rxErrFallZero), "rxErrFallZero"),
        toRegFieldRw(txQueueLimit, "txQueueLimit"),
        // At the end, out of place, so that no register before them moves.
        toRegFieldRw(txClkParkAlternate, "txClkParkAlternate"),
        toRegFieldR(applyShift(io.test.rxFrameOffset), "rxFrameOffset")
      ) ++ txUiDelay.zipWithIndex.map { case (d, i) =>
        toRegFieldRw(d, s"txUiDelay_$i")
      } ++ rxUiDelay.zipWithIndex.map { case (d, i) =>
        toRegFieldRw(d, s"rxUiDelay_$i")
      } ++ Seq(
        toRegFieldRw(rxValidStartThreshold, "rxValidStartThreshold"),
        txDebugField(
          toRegFieldRw(debugTxctl.sample_negedge, "debugTxctlSampleNegedge")
        ),
        toRegFieldRw(rxAutoSeed, "rxAutoSeed"),
        toRegFieldR(tlRxFifoOverflow, "tlRxFifoOverflow"),
        // The duty-cycle correctors.
        toRegFieldRw(dccMode, "dccMode"),
        toRegFieldRw(dccBand, "dccBand"),
        toRegFieldRw(dccCalParams.search, "dccCalSearch"),
        toRegFieldRw(dccCalParams.timing, "dccCalTiming"),
        toRegFieldRw(dccCalTxMask, "dccCalTxMask"),
        toRegFieldRw(dccCalRxMask, "dccCalRxMask"),
        RegField.w(1, dccCalStart, RegFieldDesc("dccCalStart", "")),
        toRegFieldR(dcc.io.busy, "dccCalBusy"),
        toRegFieldR(dcc.io.lane, "dccCalLane"),
        toRegFieldR(dcc.io.groupActive.asUInt, "dccClkActive")
      ) ++ txDcc.zipWithIndex.map { case (d, i) =>
        toRegFieldRw(d, s"txDcc_$i")
      } ++ rxDcc.zipWithIndex.map { case (d, i) =>
        if (rxDccLanes.contains(i)) toRegFieldRw(d, s"rxDcc_$i")
        else inertField(d.getWidth, s"rxDcc_$i", "no RX tile, so no corrector")
      } ++ (0 until numTxDcc).map(i =>
        toRegFieldR(dccResult(i), s"txDccResult_$i")
      ) ++ (0 until numRxctl).map(i =>
        toRegFieldR(
          if (rxDccLanes.contains(i))
            dccResult(numTxDcc + rxDccLanes.indexOf(i))
          else 0.U(dccResult(0).getWidth.W),
          s"rxDccResult_$i"
        )
      ) ++ Seq(
        // The P clock lane's last two words and its pattern SRAM select;
        // see `PhyTestRegsIO`. At the end, so that no register before them
        // moves.
        toRegFieldR(applyShift(io.test.rxClkPWords), "rxClkPWords"),
        toRegFieldRw(txClkPFromSram, "txClkPFromSram")
      )

      require(
        mmioRegs.size * 8 <= UcieTLRegs.regionSize,
        "PhyTest's registers have grown into the UCIe controller's"
      )
      mmioRegs.zipWithIndex.map({
        case (f, i) => {
          i * 8 -> Seq(f)
        }
      })
    }
    node.regmap(regmap: _*)
  }
}

package edu.berkeley.cs.uciedigital.phytest

import chisel3._
import edu.berkeley.cs.uciedigital.phy.macros.SbDriver
import edu.berkeley.cs.uciedigital.phy.macros.{
  DccCtlIO,
  RxDataLane,
  TxLaneCtlIO
}
import chisel3.util._
import chisel3.simulator.HasSimulator
import chisel3.simulator.scalatest.ChiselSim

import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.UcieSimBackend
import edu.berkeley.cs.uciedigital.Utils
import edu.berkeley.cs.uciedigital.phy.Phy

/** Runs the tester's loopback pair -- a TX lane wired straight into an RX lane
  * -- off a clock derived from the main one, the way
  * [[PhyTestDebugLaneHarness]] does for the TX data debug lane.
  */
class PhyTestLoopbackHarness(numLanes: Int = 2, bufferDepthPerLane: Int = 10)
    extends Module {
  val io = IO(new Bundle {
    // Active low hold on the lane serdes, driven onto the datapath resets.
    val serdesRstb = Input(Bool())
    val fsmRst = Input(Bool())
    val execute = Input(Bool())
    val repeatPeriod = Input(UInt((bufferDepthPerLane - 5 + 1).W))
    val writeChunk = Input(Bool())
    val chunkIn = Input(UInt(128.W))
    val txDataLaneGroup = Input(UInt(log2Ceil((numLanes + 2) / 4 + 1).W))
    val txDataOffset = Input(UInt((bufferDepthPerLane - 5).W))
    val rxDataLane = Input(UInt(log2Ceil(numLanes + 3).W))
    val rxDataOffset = Input(UInt((bufferDepthPerLane - 5).W))
    val rxDataChunk = Output(UInt(32.W))
    // The loopback pair's backup handoff phase, one bit per direction.
    val txSampleNegedge = Input(Bool())
    val rxSampleNegedge = Input(Bool())
    // An LFSR run instead of the manual pattern, with the loopback lane's TX
    // and RX both seeded from `seed`.
    val lfsr = Input(Bool())
    val seed = Input(UInt(PhyTest.LfsrWidth.W))
    // Seeds the RX LFSR from the stream instead of `seed`.
    val autoSeed = Input(Bool())
    // Words on the mainband RX meanwhile, changing every cycle.
    val mainbandJunk = Input(Bool())
    val rxBitErrors = Output(UInt(64.W))
    val rxBitErrorsEarly = Output(UInt(64.W))
    val rxBitErrorsLate = Output(UInt(64.W))
    val rxPacketsReceived = Output(UInt(64.W))
    val txPacketsSent = Output(UInt(64.W))
    val state = Output(TxTestState())
    val rxSignature = Output(UInt(32.W))
    // Every other lane's errors, at all three framings, added up.
    val rxOtherLaneErrors = Output(UInt(64.W))
  })

  // PhyTest resets asynchronously, as it does in the full block.
  val dut = withReset(reset.asAsyncReset) {
    Module(new PhyTest(bufferDepthPerLane, numLanes)(true))
  }
  dut.io.regs := DontCare
  // As out of reset. The loopback lane frames on its first set bit whatever
  // this says, and the pattern below has bit 0 set without three more after
  // it.
  dut.io.regs.rxValidStartThreshold := PhyTest.rxValidStartThresholdReset.U
  // In the full block the divider resets come from the clock register
  // block; the harness reset stands in for it here.
  dut.io.txDividerRstb := (!reset.asBool).asAsyncReset
  // Every raw override off: the registers' decoded pins
  dut.io.raw := 0.U.asTypeOf(dut.io.raw)
  dut.io.rxDividerRstb := (!reset.asBool).asAsyncReset

  val laneClk = RegInit(false.B)
  laneClk := !laneClk
  dut.io.debug.testTxLaneClk.foreach(_ := laneClk.asClock)
  // The tile no longer brings out its own divided clock, so the harness
  // supplies the one the tester hands words over on. Like the PHY's global TX
  // divider it is held by the same reset as the lane serdes, so the two come up
  // in a fixed relative phase. The tile takes a word every 16 `txClk` periods,
  // and `laneClk` is half the main clock, so that is every 16 main cycles.
  val laneDivClk = withReset(!io.serdesRstb) {
    val ctr = RegInit(0.U(4.W))
    val div = RegInit(false.B)
    ctr := ctr + 1.U
    when(ctr === 15.U) { div := !div }
    div
  }
  dut.io.debug.txDivClk := laneDivClk.asClock
  Seq(
    dut.io.debug.sbTxClkD0,
    dut.io.debug.sbTxClkD1,
    dut.io.debug.sbTxDataD0,
    dut.io.debug.sbTxDataD1
  ).foreach(_ := false.B)
  dut.io.debug.rxDivClk := false.B.asClock
  dut.io.debug.phyTestClk := clock
  Seq(
    dut.io.debug.txClkQDiv16,
    dut.io.debug.psijPllDiv16,
    dut.io.debug.digitalBypassClk,
    dut.io.debug.sidebandBypassClk,
    dut.io.debug.refClk,
    dut.io.debug.txClkDiv256,
    dut.io.debug.rxClkDiv256
  ).flatten.foreach(_ := false.B.asClock)
  dut.io.debug.rxDataLsb := false.B
  dut.io.debug.txDataLsb := false.B
  // The correctors stay in bypass, which ignores it.
  dut.io.debug.txDccVinGated := false.B
  // The sideband tester stays in reset below, so its serializer's clock is the
  // main one.
  dut.io.sbTxClock := clock
  dut.io.sbTxReset := reset.asBool

  // The mainband FSMs have to be live for the loopback target to run; the
  // sideband tester stays in reset.
  dut.io.regs.mainbandMode := BandMode.manual
  dut.io.regs.sidebandMode := BandMode.tl
  dut.io.regs.testTarget := TestTarget.loopback
  dut.io.regs.txValidLaneSel := Phy.defaultValidLaneSel(numLanes).U
  dut.io.regs.rxValidLaneSel := Phy.defaultValidLaneSel(numLanes).U
  dut.io.regs.txTestMode := Mux(io.lfsr, TxTestMode.lfsr, TxTestMode.manual)
  dut.io.regs.txLfsrSeed.foreach(_ := io.seed)
  dut.io.regs.rxLfsrSeed.foreach(_ := io.seed)
  dut.io.regs.txLaneFixed := 0.U
  dut.io.regs.txLaneInvert := 0.U
  dut.io.regs.rxLaneFixed := 0.U
  dut.io.regs.rxLaneInvert := 0.U
  dut.io.regs.rxSelfSync := false.B
  dut.io.regs.rxAutoSeed := io.autoSeed
  dut.io.regs.rxManualCheck := false.B
  dut.io.regs.rxBurstMode := false.B
  dut.io.regs.rxStartMode := RxStartMode.valid
  dut.io.regs.txDataMode := DataMode.infinite
  dut.io.regs.rxDataMode := DataMode.infinite
  dut.io.regs.txManualRepeatPeriod := io.repeatPeriod
  dut.io.regs.txPacketsToSend := 0.U
  dut.io.regs.rxPacketsToReceive := 0.U
  dut.io.regs.txDatapathRst := io.fsmRst || !io.serdesRstb
  dut.io.regs.rxDatapathRst := io.fsmRst || !io.serdesRstb
  // The FSM resets too, which load the LFSR seeds, as `reset_fsms` does.
  dut.io.regs.txFsmRst := io.fsmRst
  dut.io.regs.rxFsmRst := io.fsmRst
  dut.io.regs.txExecute := io.execute
  dut.io.regs.rxPauseCounters := false.B
  dut.io.regs.txDataChunkIn.valid := io.writeChunk
  dut.io.regs.txDataChunkIn.bits := io.chunkIn
  dut.io.regs.txDataLaneGroup := io.txDataLaneGroup
  dut.io.regs.txDataOffset := io.txDataOffset
  dut.io.regs.rxDataLane := io.rxDataLane
  dut.io.regs.rxDataOffset := io.rxDataOffset
  dut.io.regs.txDebugFsmRst := true.B
  dut.io.regs.txDebugExecute := false.B
  dut.io.regs.sb.txSend := false.B
  dut.io.regs.sb.rxPop := false.B
  dut.io.regs.sb.rxRst := false.B

  // Identity shufflers, as the register file's reset values, and an enabled
  // driver on the loopback transmitter, so a word comes back in the order it
  // went out.
  dut.io.regs.loopbackTxctl.tile := TxLaneCtlIO.full
  for (i <- 0 until Phy.SerdesRatio) {
    dut.io.regs.loopbackTxctl.shuffler(i) := i.U
    dut.io.regs.loopbackRxctl.shuffler(i) := i.U
  }
  dut.io.regs.loopbackTxctl.sample_negedge := io.txSampleNegedge
  dut.io.regs.loopbackRxctl.sample_negedge := io.rxSampleNegedge
  dut.io.regs.loopbackRxctl.tile.Dctrl := 0.U
  dut.io.regs.loopbackRxctl.tile.RES_ON := 0.U
  dut.io.regs.loopbackRxctl.tile.VREF := RxDataLane.VrefReset.U
  // Every corrector at its reset value: bypass at code 0.
  dut.io.regs.loopbackTxctl.dcc := DccCtlIO.bypass
  dut.io.regs.loopbackRxctl.dcc := DccCtlIO.bypass
  dut.io.regs.txctl.dcc := DccCtlIO.bypass
  // The debug lane stays off so it cannot disturb the loopback pair.
  dut.io.regs.txctl.tile := TxLaneCtlIO.off

  dut.io.tx.ready := true.B
  val junk = RegInit("h12345678".U(32.W))
  junk := Cat(junk(30, 0), junk(31) ^ junk(21) ^ junk(1) ^ junk(0))
  dut.io.rx.valid := io.mainbandJunk
  dut.io.rx.bits := DontCare
  when(io.mainbandJunk) {
    dut.io.rx.bits.data.zipWithIndex.foreach { case (d, i) =>
      d := junk ^ (i * 0x01010101).U
    }
    dut.io.rx.bits.valid := ~junk
    dut.io.rx.bits.track := junk.rotateLeft(7)
  }
  // Loop back through real bump drivers, so the 2:1 is exercised too.
  dut.io.sb.rxClk := SbDriver
    .bump(
      dut.io.sb.txClk.clk,
      dut.io.sb.txClk.d0,
      dut.io.sb.txClk.d1,
      includeDefaultModels = true
    )
    .asClock
  dut.io.sb.rxData :=
    SbDriver.bump(
      dut.io.sb.txData.clk,
      dut.io.sb.txData.d0,
      dut.io.sb.txData.d1,
      includeDefaultModels = true
    )

  io.rxDataChunk := dut.io.regs.rxDataChunk
  io.rxBitErrors := dut.io.regs.rxBitErrors(numLanes + 2)
  io.rxBitErrorsEarly := dut.io.regs.rxBitErrorsEarly(numLanes + 2)
  io.rxBitErrorsLate := dut.io.regs.rxBitErrorsLate(numLanes + 2)
  io.rxPacketsReceived := dut.io.regs.rxPacketsReceived
  io.txPacketsSent := dut.io.regs.txPacketsSent
  io.state := dut.io.regs.txTestState
  io.rxSignature := dut.io.regs.rxSignature
  io.rxOtherLaneErrors := Seq(
    dut.io.regs.rxBitErrors,
    dut.io.regs.rxBitErrorsEarly,
    dut.io.regs.rxBitErrorsLate
  ).flatMap(_.take(numLanes + 2)).reduce(_ +& _)
}

class PhyTestLoopbackSpec extends AnyFunSpec with ChiselSim {
  implicit val sim: HasSimulator =
    UcieSimBackend.timed(Utils.timedVerilatorSettings)
  // The main clock's period, 1 ns, which the tile models' delays fit inside.
  val period = UcieSimBackend.timedPeriod

  val numLanes = 2
  val loopbackLane = numLanes + 2
  val divCycle = 2 * 16

  // Distinct words so that a captured run can only line up with the pattern one
  // way. Bit 0 of the first word is set, so the RX -- which starts capturing at
  // the first one it sees, and sees zeros until the pattern starts -- lands
  // exactly on a word boundary rather than part way into one.
  val words = Seq(
    BigInt("cafe0001", 16),
    BigInt("deadbeef", 16),
    BigInt("12345679", 16),
    BigInt("a5a5a5a5", 16)
  )

  describe("PhyTest loopback lane") {
    // The pattern comes back whichever handoff phase each end is on: an end on
    // the backup phase delays its word by a divided cycle, and the RX starts
    // capturing on the first word it sees that is not zero either way.
    def checkLoopback(txNeg: Boolean, rxNeg: Boolean): Unit =
      simulate(new PhyTestLoopbackHarness(numLanes)) { c =>
        c.io.txSampleNegedge.poke(txNeg.B)
        c.io.rxSampleNegedge.poke(rxNeg.B)
        c.io.lfsr.poke(false.B)
        c.io.seed.poke(0.U)
        c.io.autoSeed.poke(false.B)
        c.io.serdesRstb.poke(false.B)
        c.io.fsmRst.poke(false.B)
        c.io.execute.poke(false.B)
        c.io.writeChunk.poke(false.B)
        c.io.chunkIn.poke(0.U)
        c.io.txDataLaneGroup.poke(0.U)
        c.io.txDataOffset.poke(0.U)
        c.io.rxDataLane.poke(0.U)
        c.io.rxDataOffset.poke(0.U)
        c.io.repeatPeriod.poke(words.length.U)
        c.clock.step(4, period)
        c.io.serdesRstb.poke(true.B)
        c.clock.step(4, period)

        // The loopback lane sits in the last group, at the lane's own slot
        // within it.
        c.io.txDataLaneGroup.poke((loopbackLane >> 2).U)
        for ((word, offset) <- words.zipWithIndex) {
          c.io.txDataOffset.poke(offset.U)
          c.io.chunkIn.poke((word << (32 * (loopbackLane % 4))).U)
          c.io.writeChunk.poke(true.B)
          c.clock.step(1, period)
          c.io.writeChunk.poke(false.B)
          c.clock.step(1, period)
        }

        c.io.fsmRst.poke(true.B)
        c.clock.step(1, period)
        c.io.fsmRst.poke(false.B)
        c.clock.step(4, period)

        c.io.execute.poke(true.B)
        c.clock.step(1, period)
        c.io.execute.poke(false.B)

        // Both async queues have to carry their far sides out of reset before
        // anything moves, and each lane word takes a full divided cycle.
        c.clock.step(64 * divCycle, period)

        assert(
          c.io.state.peek() == TxTestState.run,
          "an infinite run should still be going"
        )
        val sent = c.io.txPacketsSent.peek().litValue
        assert(
          sent >= words.length,
          s"the TX FSM should have enqueued onto the loopback lane, got $sent"
        )
        val received = c.io.rxPacketsReceived.peek().litValue
        assert(
          received >= words.length,
          s"loopback RX should have captured whole packets, got $received"
        )

        // Read the capture SRAM back on the loopback lane.
        c.io.rxDataLane.poke(loopbackLane.U)
        val captured = (0 until words.length).map { offset =>
          c.io.rxDataOffset.poke(offset.U)
          c.clock.step(2, period)
          c.io.rxDataChunk.peek().litValue
        }

        // Bit 0 of the first word is set, so capture starts on that word and
        // the readback has to match the pattern offset for offset.
        assert(
          captured == words,
          s"captured ${captured.map(_.toString(16))} does not match " +
            s"${words.map(_.toString(16))}"
        )
      }

    it("should carry the manual pattern from the TX lane to the RX lane") {
      checkLoopback(txNeg = false, rxNeg = false)
    }

    it("should carry it with the TX lane on the backup handoff phase") {
      checkLoopback(txNeg = true, rxNeg = false)
    }

    it("should carry it with the RX lane on the backup handoff phase") {
      checkLoopback(txNeg = false, rxNeg = true)
    }

    it("should carry it with both ends on the backup handoff phase") {
      checkLoopback(txNeg = true, rxNeg = true)
    }

    /** What a loopback LFSR run ends with: the packets received, the loopback
      * lane's bit errors at the nominal, early and late framings, the
      * signature, and every other lane's errors added up.
      */
    case class LfsrRun(
        received: BigInt,
        errors: Seq[BigInt],
        signature: BigInt,
        otherLaneErrors: BigInt
    )

    // A seeded LFSR run, TX and RX on the same seed. The RX frames on the
    // first 1, and the stream's first UI is the seed's bit 63.
    def runLfsr(
        seed: BigInt,
        autoSeed: Boolean = false,
        mainbandJunk: Boolean = false
    ): LfsrRun = {
      var result = LfsrRun(0, Nil, 0, 0)
      simulate(new PhyTestLoopbackHarness(numLanes)) { c =>
        c.io.txSampleNegedge.poke(false.B)
        c.io.rxSampleNegedge.poke(false.B)
        c.io.lfsr.poke(true.B)
        c.io.seed.poke(seed.U)
        c.io.autoSeed.poke(autoSeed.B)
        c.io.mainbandJunk.poke(mainbandJunk.B)
        c.io.serdesRstb.poke(false.B)
        c.io.fsmRst.poke(false.B)
        c.io.execute.poke(false.B)
        c.io.writeChunk.poke(false.B)
        c.io.chunkIn.poke(0.U)
        c.io.txDataLaneGroup.poke(0.U)
        c.io.txDataOffset.poke(0.U)
        c.io.rxDataLane.poke(0.U)
        c.io.rxDataOffset.poke(0.U)
        c.io.repeatPeriod.poke(0.U)
        c.clock.step(4, period)
        c.io.serdesRstb.poke(true.B)
        c.clock.step(4, period)
        c.io.fsmRst.poke(true.B)
        c.clock.step(1, period)
        c.io.fsmRst.poke(false.B)
        c.clock.step(4, period)
        c.io.execute.poke(true.B)
        c.clock.step(1, period)
        c.io.execute.poke(false.B)
        c.clock.step(64 * divCycle, period)
        result = LfsrRun(
          c.io.rxPacketsReceived.peek().litValue,
          Seq(c.io.rxBitErrors, c.io.rxBitErrorsEarly, c.io.rxBitErrorsLate)
            .map(_.peek().litValue),
          c.io.rxSignature.peek().litValue,
          c.io.rxOtherLaneErrors.peek().litValue
        )
      }
      result
    }

    it("should frame a seeded LFSR run exactly with the default seed") {
      val seed = PhyTest.defaultLfsrSeed(loopbackLane)
      assert(seed.testBit(PhyTest.LfsrWidth - 1))
      val LfsrRun(received, errors, _, _) = runLfsr(seed)
      assert(received >= 16, s"only $received packets received")
      assert(
        errors.head == 0,
        s"${errors.head} bit errors over $received packets"
      )
    }

    it("should score the loopback lane alone, whatever the mainband carries") {
      // The signature folds in every lane, so it matches a quiet run only if
      // the mainband lanes read zero. No other lane may count errors.
      val seed = PhyTest.defaultLfsrSeed(loopbackLane)
      val quiet = runLfsr(seed)
      val noisy = runLfsr(seed, mainbandJunk = true)
      assert(noisy.received >= 16, s"only ${noisy.received} packets received")
      assert(noisy.errors == quiet.errors && noisy.errors.head == 0)
      assert(noisy.received == quiet.received)
      assert(
        noisy.signature == quiet.signature,
        "the mainband reached the signature"
      )
      assert(quiet.otherLaneErrors == 0 && noisy.otherLaneErrors == 0)
    }

    it("should misframe a seeded LFSR run whose seed starts with zeros") {
      // The old default. The stream starts with 7 zeros, so the RX frames 7
      // UI late, past what the early and late framings cover.
      val seed = BigInt("0123456789abcdef", 16) + loopbackLane * 0x1111
      val LfsrRun(received, errors, _, _) = runLfsr(seed)
      assert(received >= 16, s"only $received packets received")
      assert(
        errors.forall(_ > 0),
        s"a frame 7 UI late should score errors at every framing: $errors"
      )
    }

    it("should score that run clean under rxAutoSeed") {
      val seed = BigInt("0123456789abcdef", 16) + loopbackLane * 0x1111
      val LfsrRun(received, errors, _, _) = runLfsr(seed, autoSeed = true)
      assert(received >= 16, s"only $received packets received")
      assert(
        errors.head == 0,
        s"${errors.head} bit errors over $received packets"
      )
    }
  }
}

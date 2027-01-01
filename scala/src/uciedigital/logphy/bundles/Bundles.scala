package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.AfeParams
import edu.berkeley.cs.uciedigital.sideband._

/** Training's control of the sideband, and the status of its own words. */
class SidebandCtrlIO extends Bundle {
  val txEn = Output(Bool())
  val rxEn = Output(Bool())
  val rxTxMode = Output(SBRxTxMode())
  val sbReset = Output(Bool())
  val freezeAcceptingPackets = Output(Bool())

  // Every word of ours has left. `allPacketsSent` is high only while the
  // sideband is frozen, so no other word can follow.
  val allPacketsSent = Input(Bool())
  val txIdle = Input(Bool())

  // Shows when a particular word has left, whatever follows it
  val txCount = Input(new SidebandTxCount)

  // First UI of a word is on the link
  val txWordStarts = Input(Bool())
}

/** Mainband drivers and receivers that the training enables. */
class MainbandLaneCtrlIO(afeParams: AfeParams) extends Bundle {
  val txDataEn = Output(Vec(afeParams.mbLanes, Bool()))
  val txClkEn = Output(Bool())
  val txValidEn = Output(Bool())
  val txTrackEn = Output(Bool())
  val txTrackPattern = Output(Bool())
  val rxDataEn = Output(Vec(afeParams.mbLanes, Bool()))
  val rxClkEn = Output(Bool())
  val rxValidEn = Output(Bool())
  val rxTrackEn = Output(Bool())
}

/** Training's requests to the PHY for the rate, the electrical idle and the
  * source of the Rx clock.
  */
class PhyCtrlIO extends Bundle {
  val pllLock = Input(Bool())

  // `freqReq` rises with each new `freqSel`. The PHY raises `freqAck` once
  // `pllLock` refers to the new rate, even without a lock, and lowers it after
  // the request has fallen. The first request after a reset can be for any
  // rate.
  val freqSel = Output(SpeedMode())
  val freqReq = Output(Bool())
  val freqAck = Input(Bool())
  val doElectricalIdleRx = Output(Bool())
  val doElectricalIdleTx = Output(Bool())

  // In MBINIT.REPAIRCLK the receiver samples the forwarded clock as data with
  // this die's Tx clock. The PHY sets `rxClkFromTxQAck` equal to the request
  // once its clock source has changed, and the request holds until then. After
  // a reset it must not acknowledge an earlier request.
  val rxClkFromTxQReq = Output(Bool())
  val rxClkFromTxQAck = Input(Bool())
}

/** One word of every Lane. Bit 0 is the first UI. */
class MainbandLanes(mbNumLanes: Int, mbSerializerRatio: Int) extends Bundle {
  val data = Vec(mbNumLanes, Bits(mbSerializerRatio.W))
  val valid = Bits(mbSerializerRatio.W)
  val clkP = Bits(mbSerializerRatio.W)
  val clkN = Bits(mbSerializerRatio.W)
  val trk = Bits(mbSerializerRatio.W)
}

/** Words to and from the PHY. */
class MainbandLaneIO(afeParams: AfeParams) extends Bundle {
  val tx = Decoupled(
    new MainbandLanes(afeParams.mbLanes, afeParams.mbSerializerRatio)
  )
  val rx = Flipped(
    Decoupled(new MainbandLanes(afeParams.mbLanes, afeParams.mbSerializerRatio))
  )
}

/** Enables of all mainband and sideband drivers and receivers. */
class PhyLaneEnableIO(afeParams: AfeParams) extends Bundle {
  val mbTxDataEn = Vec(afeParams.mbLanes, Bool())
  val mbTxClkEn = Bool()
  val mbTxValidEn = Bool()
  val mbTxTrackEn = Bool()
  val mbRxDataEn = Vec(afeParams.mbLanes, Bool())
  val mbRxClkEn = Bool()
  val mbRxValidEn = Bool()
  val mbRxTrackEn = Bool()

  val sbTxDataEn = Bool()
  val sbTxClkEn = Bool()
  val sbRxDataEn = Bool()
  val sbRxClkEn = Bool()
}

/** Controls to the PHY. The state of the training or a setting of the spec
  * determines each one. Tuning codes and resets aren't included.
  */
class AnalogSignalIO(afeParams: AfeParams) extends Bundle {
  val lanes = Output(new PhyLaneEnableIO(afeParams))

  // Each new rate comes with a request, see `PhyCtrlIO`
  val freqSel = Output(SpeedMode())
  val freqReq = Output(Bool())
  val doElectricalIdleTx = Output(Bool())
  val doElectricalIdleRx = Output(Bool())
  val txEqEnable = Output(Bool())
  val rxTermEnable = Output(Bool())

  // Clock source for MBINIT.REPAIRCLK, see `PhyCtrlIO`
  val rxClkFromTxQReq = Output(Bool())

  val pllLock = Input(Bool())
  val freqAck = Input(Bool())
  val rxClkFromTxQAck = Input(Bool())
}

/** Connects LinkTrainingSM to the state machine of one state. */
class SubFsmControlIO extends Bundle {
  val start = Input(Bool())
  val substateTransitioning = Output(Bool())
  val error = Output(Bool())
  val done = Output(Bool())
  val stallReceived = Output(Bool())
}

/** Parameters that both sides exchange in MBINIT.PARAM. */
class PHYParamExchangeIO extends Bundle {
  val voltageSwing = Output(UInt(5.W))
  val maxDataRate = Output(UInt(4.W))
  val clockMode = Output(UInt(1.W))
  val clockPhase = Output(UInt(1.W))
  val ucieSx8 = Output(UInt(1.W))
  val sbFeatExt = Output(UInt(1.W))
  val txAdjRuntime = Output(UInt(1.W))
  val moduleId = Output(UInt(2.W))
}

package edu.berkeley.cs.uciedigital.regs

import chisel3._
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.config.{AfeParams, UcieTiming}
import edu.berkeley.cs.uciedigital.logphy.{
  MainbandClockWaveform,
  RxRecalCtrl,
  RxRecalStatus,
  VendorTrainerCtrl,
  VendorTrainerStatus
}

/** Software's settings for the training and the timers. */
class VendorToPhy(slots: PhySlots, flits: FlitParams) extends Bundle {
  val tsOverrideEnable = Bool()

  // Whether the remote's Receiver is terminated at all, and at each rate as in
  // `rxTermAtRate`
  val remoteRxTerminated = Bool()
  val remoteRxTermAtRate = UInt(SpeedMode.all.length.W)

  // Postamble words after each burst in strobe mode, see
  // `PhyVendorRegBlock.linkRows`
  val remoteRxPostambleWords =
    UInt(MainbandClockWaveform.postambleWordsWidth.W)

  // Parks our forwarded clock low in every pause
  val txClkParkLow = Bool()

  // Words that our PHY can hold in each direction
  val txWordsInPhy = UInt(AfeParams.wordsInPhyWidth.W)
  val rxWordsInPhy = UInt(AfeParams.wordsInPhyWidth.W)

  // Rx termination at each rate, bit i for SpeedMode code i
  val rxTermAtRate = UInt(SpeedMode.all.length.W)

  val trainer = new VendorTrainerCtrl
  val rxRecal = new RxRecalCtrl
  val timers = new PhyTimers

  // Adapter's timeout, 0 for none
  val adapterTimeout = UInt(UcieTiming.timerWidth.W)
  val retry = if (flits.built) Some(new RetryRegs(flits.has68B)) else None
}

/** Faults on the PHY's sideband since the last reset. Error Log 1 has one bit
  * for all of them, and these show which one it was.
  */
class SidebandFaults extends Bundle {
  // Messages without a valid destination, by their source
  val routeFromAdapter = Bool()
  val routeFromPhy = Bool()
  val routeFromRemote = Bool()

  val unhandledMessage = Bool()
  val rxQueueFull = Bool()
  val parity = Bool()
  val packetLost = Bool()
}

/** Status of the Physical Layer for training software. */
class PhyToVendor(slots: PhySlots) extends Bundle {
  val trainer = new VendorTrainerStatus(slots)
  val rxRecal = new RxRecalStatus
  val sidebandFaults = new SidebandFaults
}

/** Software's requests to the Adapter. Vendor bits, as Link Control has none
  * for LinkReset, Disabled or LinkError.
  */
class VendorToD2d extends Bundle {
  val protoLinkReset = Bool()
  val protoDisable = Bool()
  val protoLinkError = Bool()
}

/** Reports of the Adapter to its vendor registers. */
class D2dToVendor(flits: FlitParams = FlitParams()) extends Bundle {
  val plErrorReceived = Bool()

  // Parity is sent and checked since the last Retrain
  val parityTxRuns = Option.when(flits.built)(Bool())
  val parityRxRuns = Option.when(flits.built)(Bool())
}

/*
  The IO between the vendor register blocks and their datapaths
 */

package edu.berkeley.cs.uciedigital.regs

import chisel3._
import chisel3.util.Valid
import edu.berkeley.cs.uciedigital.common._
import edu.berkeley.cs.uciedigital.logphy.{
  AfeParams,
  MainbandClockWaveform,
  RxRecalCtrl,
  RxRecalStatus,
  VendorTrainerCtrl,
  VendorTrainerStatus
}

class VendorToPhy(slots: PhySlots = PhySlots(16)) extends Bundle {
  val tsOverrideEnable = Bool()
  val remoteRxTerminated = Bool()
  // Postamble words our TX sends in Active; see `PhyVendorRegBlock.linkRows`
  val remoteRxPostambleWords =
    UInt(MainbandClockWaveform.postambleWordsWidth.W)
  // Park our forwarded clock low in every gap; see `PhyVendorRegBlock`
  val txClkParkLow = Bool()
  // Rx termination per rate, bit i for SpeedMode code i; see
  // `PhyVendorRegBlock.linkRows`
  val rxTermAtRate = UInt(SpeedMode.all.length.W)
  val trainer = new VendorTrainerCtrl(AfeParams(mbLanes = slots.numDataLanes))
  val rxRecal = new RxRecalCtrl
}

class PhyToVendor(slots: PhySlots = PhySlots(16)) extends Bundle {
  val trainer = new VendorTrainerStatus(
    AfeParams(mbLanes = slots.numDataLanes)
  )
  val rxRecal = new RxRecalStatus
}

// Link Control has no LinkReset, Disable or LinkError bit, so vendor bits do
class VendorToD2d extends Bundle {
  val protoLinkReset = Bool()
  val protoDisable = Bool()
  val protoLinkError = Bool()
}

class D2dToVendor extends Bundle {
  val plErrorReceived = Bool()
}

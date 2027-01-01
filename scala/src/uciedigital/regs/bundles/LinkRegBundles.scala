package edu.berkeley.cs.uciedigital.regs

import chisel3._
import edu.berkeley.cs.uciedigital.common._

/** State of the Link and its events. */
class LinkToRegs extends Bundle {
  val linkStatusUp = Bool()

  // `linkTraining` is high while the Physical Layer, RDI or FDI trains or
  // retrains, `phyTraining` only for the Physical Layer
  val linkTraining = Bool()
  val phyTraining = Bool()

  val rawFormatEnabled = Bool()
  val x32AdvPkgEnabled = Bool()
  val linkWidthEnabled = UInt(4.W)
  val linkSpeedEnabled = UInt(4.W)
  val flitFormat = UInt(4.W)

  // Hardware selected another width or speed. `bwChanged` is high once the
  // Retrain is over. `bwChanging` can be high in any training and counts only
  // when the Link goes down.
  val bwChanged = Bool()
  val bwChanging = Bool()

  val corrErr = Bool()
  val uncorrNonFatal = Bool()
  val uncorrFatal = Bool()

  val trainingDone = Bool()
  val retrainDone = Bool()
}

/** Software's requests to the Link, and its targets. */
class RegsToLink(flits: FlitParams = FlitParams()) extends Bundle {
  val rawFormatEnable = Bool()
  val spmw = Bool()
  val targetWidth = UInt(4.W)
  val targetSpeed = UInt(4.W)
  val startTrainingPending = Bool()
  val retrainPending = Bool()
  val corrProtoReport = Bool()
  val nonFatalProtoReport = Bool()
  val fatalProtoReport = Bool()

  // Formats that may be advertised, with Format 2 in bit 0
  val flitFormatEnable =
    if (flits.built) Some(UInt(FlitFormatNumber.all.length.W)) else None
}

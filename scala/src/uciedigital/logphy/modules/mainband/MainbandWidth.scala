package edu.berkeley.cs.uciedigital.logphy

import chisel3._

/** New width codes, with one valid for each direction, as REPAIRMB may change
  * only one.
  */
class MainbandWidthWrite extends Bundle {
  val txValid = Bool()
  val txCode = UInt(3.W)
  val rxValid = Bool()
  val rxCode = UInt(3.W)
}

/** Stores the width code of each mainband direction. All Lanes are in use until
  * a repair changes it.
  */
class MainbandWidth extends Module {
  val io = IO(new Bundle {
    val resetWidth = Input(Bool())
    val hw = Input(new MainbandWidthWrite)
    val txCode = Output(UInt(3.W))
    val rxCode = Output(UInt(3.W))
  })

  // Training starts with all Lanes that PARAM negotiated. A Target Link Width
  // of x8 is applied in REPAIRMB, so that the remote is informed, and a degrade
  // by software in REPAIR.
  val fullWidth = "b011".U(3.W)

  val txCode = RegInit(fullWidth)
  val rxCode = RegInit(fullWidth)

  when(io.resetWidth) {
    txCode := fullWidth
    rxCode := fullWidth
  }.otherwise {
    when(io.hw.txValid) { txCode := io.hw.txCode }
    when(io.hw.rxValid) { rxCode := io.hw.rxCode }
  }

  io.txCode := txCode
  io.rxCode := rxCode
}

/** Width codes that both sides agreed on, with a single valid, as the apply
  * degrade resp follows both.
  */
class MainbandWidthApply extends Bundle {
  val valid = Bool()
  val txCode = UInt(3.W)
  val rxCode = UInt(3.W)
}

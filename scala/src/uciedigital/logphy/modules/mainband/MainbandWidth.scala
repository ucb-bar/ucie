/*
  The Lane width code of each mainband direction
 */

package edu.berkeley.cs.uciedigital.logphy

import chisel3._

// One valid per direction, because REPAIRMB may change only one
class MainbandWidthWrite extends Bundle {
  val txValid = Bool()
  val txCode = UInt(3.W)
  val rxValid = Bool()
  val rxCode = UInt(3.W)
}

class MainbandWidth extends Module {
  val io = IO(new Bundle {
    val resetWidth = Input(Bool())
    val hw = Input(new MainbandWidthWrite)
    val txCode = Output(UInt(3.W))
    val rxCode = Output(UInt(3.W))
  })

  // Training starts at every Lane PARAM negotiates, and a x8 Target Link
  // Width is applied in REPAIRMB so the remote hears it
  val fullWidth = "b011".U(3.W)

  val txCode = RegInit(fullWidth)
  val rxCode = RegInit(fullWidth)

  // A software degrade arrives through REPAIR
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

// One valid, because the apply degrade resp follows both
class MainbandWidthApply extends Bundle {
  val valid = Bool()
  val txCode = UInt(3.W)
  val rxCode = UInt(3.W)
}

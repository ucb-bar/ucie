package edu.berkeley.cs.uciedigital.logphy

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.common.LinkWidth

/** Lanes that a width code selects on a module with 16 or 8 Lanes, and the code
  * that remains after a fault.
  */
object PatternLaneMap {

  case class LaneSpan(code: String, active: Int, firstLane: Int) {
    def codeBits: Int = Integer.parseInt(code.drop(1), 2)

    def mask: BigInt = ((BigInt(1) << active) - 1) << firstLane
  }

  def spans(nLanes: Int): Seq[LaneSpan] = Seq(
    LaneSpan("b000", 0, 0),
    LaneSpan("b001", 8, 0),
    LaneSpan("b010", 8, 8),
    LaneSpan("b011", nLanes, 0),
    LaneSpan("b100", 4, 0),
    LaneSpan("b101", 4, 4)
  )

  def span(code: String, nLanes: Int): LaneSpan =
    spans(nLanes)
      .find(_.code == code)
      .getOrElse(
        throw new IllegalArgumentException(
          s"$code is not a Table 4-9 encoding"
        )
      )

  // 011b means all Lanes of the module, so for UCIe-S x8 it is converted to
  // 001b. Only the datapath uses this, and the messages keep 011b.
  def datapathCode(code: UInt, ucieSx8: Bool): UInt =
    Mux(ucieSx8 && code === "b011".U, "b001".U(3.W), code)

  // Lanes 0 to 7 are all Lanes of UCIe-S x8, so the remote may send 001b or
  // 011b. Both are converted to 011b, or a change between them would look like
  // a change of the width.
  def remoteCode(wireCode: UInt, ucieSx8: Bool): UInt =
    Mux(ucieSx8 && wireCode === "b001".U, "b011".U(3.W), wireCode)

  // Code from `remoteCode` that this module can have, so not 000b, an
  // undefined code or one of the other module size
  def isWidth(code: UInt, ucieSx8: Bool): Bool =
    code === "b011".U || Mux(
      ucieSx8,
      code === "b100".U || code === "b101".U,
      code === "b001".U || code === "b010".U
    )

  def decodeLaneMap(code: UInt, nLanes: Int): UInt = {
    require(nLanes <= 16, "PatternLaneMap only supports up to 16 lanes")

    val fullMask = MuxLookup(code, 0.U(16.W))(
      spans(nLanes).map(w => w.code.U -> w.mask.U(16.W))
    )

    fullMask(nLanes - 1, 0)
  }

  // Reserved codes result in x4, as a width that is too large would lose data
  def linkWidth(code: UInt, ucieSx8: Bool): LinkWidth.Type = {
    val width = WireDefault(LinkWidth.x4)
    switch(code) {
      is("b001".U) { width := LinkWidth.x8 }
      is("b010".U) { width := LinkWidth.x8 }
      is("b100".U) { width := LinkWidth.x4 }
      is("b101".U) { width := LinkWidth.x4 }
      is("b011".U) {
        width := Mux(ucieSx8, LinkWidth.x8, LinkWidth.x16)
      }
    }
    width
  }

  // If the remote sends 011b, our Receiver uses the code of our Transmitter
  def receiverLaneMap(remoteCode: UInt, localTxCode: UInt): UInt =
    Mux(followsTransmitter(remoteCode), localTxCode, remoteCode)
  def followsTransmitter(remoteCode: UInt): Bool = remoteCode === "b011".U

  // Remote's Receiver uses the Lanes that we sent it or, for 011b, those of
  // its Transmitter, which are also our Receiver's. A Lane that is off can't be
  // used, whatever result it reports.
  def usableResults(
      txCode: UInt,
      rxCode: UInt,
      perLaneResults: Seq[Bool],
      nLanes: Int,
      ucieSx8: Bool
  ): Seq[Bool] = {
    val remoteRx = decodeLaneMap(
      datapathCode(receiverLaneMap(txCode, rxCode), ucieSx8),
      nLanes
    )
    perLaneResults.zipWithIndex.map { case (pass, i) => pass && remoteRx(i) }
  }

  // ID outside the module isn't relevant, so there is no repair
  case class LaneHalf(relevant: Bool, lower: Bool, upper: Bool)

  def laneHalf(laneId: UInt, ucieSx8: Bool, nLanes: Int): LaneHalf = {
    val lanes = Mux(ucieSx8, 8.U, nLanes.U)
    val half = Mux(ucieSx8, 4.U, (nLanes / 2).U)
    val relevant = laneId < lanes
    LaneHalf(
      relevant = relevant,
      lower = relevant && (laneId < half),
      upper = relevant && (laneId >= half)
    )
  }

  // Only one step, from x16 to x8 or from x8 to x4, otherwise 000b
  def degradeTarget(
      code: UInt,
      faultLower: Bool,
      faultUpper: Bool,
      ucieSx8: Bool
  ): UInt = {
    // Without a fault the code stays. Lanes in high impedance weren't tested.
    val target = WireDefault(code)
    switch(code) {
      is("b011".U) {
        when(faultLower && faultUpper) {
          target := "b000".U
        }.elsewhen(faultUpper) {
          target := Mux(ucieSx8, "b100".U, "b001".U)
        }.elsewhen(faultLower) {
          target := Mux(ucieSx8, "b101".U, "b010".U)
        }
      }

      is("b001".U) { when(faultLower) { target := "b000".U } }
      is("b100".U) { when(faultLower) { target := "b000".U } }
      is("b010".U) { when(faultUpper) { target := "b000".U } }
      is("b101".U) { when(faultUpper) { target := "b000".U } }
    }
    target
  }

  // Only the Lanes in use count, as the others are in high impedance
  def faultHalves(
      code: UInt,
      perLaneResults: Seq[Bool],
      nLanes: Int,
      ucieSx8: Bool
  ): (Bool, Bool) = {
    val kept = decodeLaneMap(datapathCode(code, ucieSx8), nLanes)

    // UCIe-S x8 Link uses Lanes 0 to 7, so its halves are 0 to 3 and 4 to 7
    val half = Mux(ucieSx8, 4.U, (nLanes / 2).U)
    def failIn(inRange: Int => Bool): Bool =
      perLaneResults.zipWithIndex
        .map { case (pass, i) => kept(i) && inRange(i) && !pass }
        .reduce(_ || _)

    val whole = code === "b011".U
    val anyKeptFail = failIn(_ => true.B)

    val isUpperHalfCode = (code === "b010".U) || (code === "b101".U)

    val lower =
      Mux(whole, failIn(i => i.U < half), anyKeptFail && !isUpperHalfCode)
    val upper =
      Mux(whole, failIn(i => i.U >= half), anyKeptFail && isUpperHalfCode)
    (lower, upper)
  }
}

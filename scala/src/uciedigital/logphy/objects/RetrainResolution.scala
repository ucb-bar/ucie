package edu.berkeley.cs.uciedigital.logphy

import chisel3._

/** Our request in PHYRETRAIN, and the state that results from the requests of
  * both sides.
  */
object RetrainResolution {

  // In a Standard Package a repair is a width degrade
  def localEncoding(
      busyBit: Bool,
      repairNeeded: Bool,
      repairResourcesAvailable: Bool
  ): UInt =
    Mux(
      busyBit && repairNeeded,
      Mux(
        repairResourcesAvailable,
        RetrainEncoding.REPAIR,
        RetrainEncoding.SPEEDIDLE
      ),
      RetrainEncoding.TXSELFCAL
    )

  // Pair without a row keeps the local encoding
  def rows: Seq[((UInt, UInt), UInt)] = Seq(
    (RetrainEncoding.TXSELFCAL, RetrainEncoding.TXSELFCAL) ->
      RetrainEncoding.TXSELFCAL,
    (RetrainEncoding.TXSELFCAL, RetrainEncoding.REPAIR) ->
      RetrainEncoding.REPAIR,
    (RetrainEncoding.TXSELFCAL, RetrainEncoding.SPEEDIDLE) ->
      RetrainEncoding.SPEEDIDLE,
    (RetrainEncoding.REPAIR, RetrainEncoding.TXSELFCAL) ->
      RetrainEncoding.REPAIR,
    (RetrainEncoding.REPAIR, RetrainEncoding.REPAIR) ->
      RetrainEncoding.REPAIR,
    (RetrainEncoding.REPAIR, RetrainEncoding.SPEEDIDLE) ->
      RetrainEncoding.SPEEDIDLE,
    (RetrainEncoding.SPEEDIDLE, RetrainEncoding.TXSELFCAL) ->
      RetrainEncoding.SPEEDIDLE,
    (RetrainEncoding.SPEEDIDLE, RetrainEncoding.REPAIR) ->
      RetrainEncoding.SPEEDIDLE,
    (RetrainEncoding.SPEEDIDLE, RetrainEncoding.SPEEDIDLE) ->
      RetrainEncoding.SPEEDIDLE
  )

  def resolve(local: UInt, remote: UInt): UInt = {
    val out = WireDefault(local)
    for (((loc, rem), res) <- rows) {
      when(local === loc && remote === rem) { out := res }
    }
    out
  }
}

/** Encodings of the Retrain requests. */
object RetrainEncoding {
  val TXSELFCAL = "b001".U(3.W)
  val SPEEDIDLE = "b010".U(3.W)
  val REPAIR = "b100".U(3.W)
}

/*
  A Galois LFSR that gives `dataWidth` output bits per cycle with an XOR tree.
  The polynomial omits the leading term, so pass X^3 + X^2 + 1 as 0x5.
 */

package edu.berkeley.cs.uciedigital.utils

import chisel3._

class ParallelGaloisLFSR(
    seed: Int,
    lfsrWidth: Int,
    dataWidth: Int,
    polynomial: Int
) extends Module {
  val io = IO(new Bundle {
    val resetLfsr = Input(Bool())
    val increment = Input(Bool())
    val lfsrOutput = Output(UInt(dataWidth.W))
    val state = Output(UInt(lfsrWidth.W))
  })

  require(seed > 0, "Seed needs to be positive")
  require(dataWidth > 0, "Dath width needs to be positive")

  // ===========================================================================
  // Matrices from the serial model
  // ===========================================================================
  var stateUpdateMatrix: Array[Array[Int]] =
    Array.ofDim[Int](lfsrWidth, lfsrWidth)

  var dataOutMatrix: Array[Array[Int]] = Array.ofDim[Int](lfsrWidth, dataWidth)

  val serialGalois =
    new SerialGaloisLFSR(initSeed = seed, poly = polynomial, width = lfsrWidth)

  // Step the serial model from each one-hot state to fill both matrices
  for (i <- 0 until lfsrWidth) {
    val oneHot = 1 << i
    serialGalois.reseed(oneHot)
    val (state, outputs) = serialGalois.doCycleOutput(dataWidth)

    for (j <- 0 until lfsrWidth) {
      stateUpdateMatrix(i)(j) = if (state(j) == '1') 1 else 0
    }

    for (j <- 0 until dataWidth) {
      dataOutMatrix(i)(j) = if (outputs(j) == '1') 1 else 0
    }
  }

  // ===========================================================================
  // State and outputs
  // ===========================================================================
  // The seed is the reset value, so an asynchronous reset loads it with no
  // clock edge. LINKINIT needs that while rxDivClk is parked.
  val stateReg = RegInit(seed.U(lfsrWidth.W))

  val stateUpdateWire = WireInit(VecInit(Seq.fill(lfsrWidth)(0.U)))
  val dataOutputWire = WireInit(VecInit(Seq.fill(dataWidth)(0.U)))

  for (j <- 0 until lfsrWidth) {
    val terms = scala.collection.mutable.ArrayBuffer[Bool]()
    for (i <- 0 until lfsrWidth) {
      val doXor = stateUpdateMatrix(i)(j)
      if (doXor == 1) {
        terms += stateReg(i)
      }
    }
    stateUpdateWire(lfsrWidth - 1 - j) := terms.reduce(_ ^ _)
  }

  for (j <- 0 until dataWidth) {
    val terms = scala.collection.mutable.ArrayBuffer[Bool]()
    for (i <- 0 until lfsrWidth) {
      val doXor = dataOutMatrix(i)(j)
      if (doXor == 1) {
        terms += stateReg(i)
      }
    }
    dataOutputWire(dataWidth - 1 - j) := terms.reduce(_ ^ _)
  }

  when(io.resetLfsr) {
    stateReg := seed.U
  }.elsewhen(io.increment) {
    stateReg := stateUpdateWire.asUInt
  }

  io.state := stateReg
  io.lfsrOutput := dataOutputWire.asUInt
}

class SerialGaloisLFSR(initSeed: Int, poly: Int, width: Int) {
  val polynomial: Int = poly
  var state: Int = initSeed
  val mask: Int = (1 << width) - 1

  def getStateBitStr(): String =
    state.toBinaryString.reverse.padTo(width, '0').reverse

  def reseed(newSeed: Int): Unit = {
    state = newSeed
  }

  def increment(): Int = {
    val msb = (state >> (width - 1)) & 1

    state = (state << 1) & mask
    if (msb == 1) {
      state = state ^ polynomial
    }
    msb
  }

  def doCycleOutput(numCycles: Int): (String, String) = {
    var bitStr = ""
    for (i <- 0 until numCycles) {
      val msb = increment()
      bitStr += msb.toBinaryString
    }
    (getStateBitStr(), bitStr.reverse)
  }
}

// Steps 0 to maxGroups groups per cycle. lfsrOutput covers all of them.
class GroupSteppedLFSR(
    seed: Int,
    lfsrWidth: Int,
    groupWidth: Int,
    maxGroups: Int,
    polynomial: Int
) extends Module {
  val io = IO(new Bundle {
    val resetLfsr = Input(Bool())
    val steps = Input(UInt(chisel3.util.log2Ceil(maxGroups + 1).W))
    val lfsrOutput = Output(UInt((groupWidth * maxGroups).W))
  })

  require(seed > 0, "Seed needs to be positive")

  val stateReg = RegInit(seed.U(lfsrWidth.W))

  private val model = new SerialGaloisLFSR(seed, polynomial, lfsrWidth)

  // Both maps are linear, so the one-hot columns are the whole map
  private def columns(uis: Int): Seq[(Int, BigInt)] =
    Seq.tabulate(lfsrWidth) { i =>
      model.reseed(1 << i)
      val out = (0 until uis).foldLeft(BigInt(0)) { (bits, ui) =>
        if (model.increment() == 1) bits.setBit(ui) else bits
      }
      (model.state, out)
    }

  private def xorOf(uses: Int => Boolean): Bool = {
    val terms = (0 until lfsrWidth).filter(uses).map(stateReg(_))
    if (terms.isEmpty) false.B else terms.reduce(_ ^ _)
  }

  private val outCols = columns(groupWidth * maxGroups)
  io.lfsrOutput := VecInit(Seq.tabulate(groupWidth * maxGroups) { ui =>
    xorOf(i => outCols(i)._2.testBit(ui))
  }).asUInt

  private val nextState = VecInit(Seq.tabulate(maxGroups + 1) { n =>
    if (n == 0) stateReg
    else {
      val cols = columns(groupWidth * n)
      VecInit(Seq.tabulate(lfsrWidth) { bit =>
        xorOf(i => ((cols(i)._1 >> bit) & 1) == 1)
      }).asUInt
    }
  })

  when(io.resetLfsr) {
    stateReg := seed.U
  }.otherwise {
    stateReg := nextState(io.steps)
  }
}

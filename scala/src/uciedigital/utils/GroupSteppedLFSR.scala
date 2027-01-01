package edu.berkeley.cs.uciedigital.utils

import chisel3._

/** Serial model, used only during elaboration. */
class SerialGaloisLFSR(initSeed: Int, poly: Int, width: Int) {
  val polynomial: Int = poly
  var state: Int = initSeed
  val mask: Int = (1 << width) - 1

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
}

/** LFSR that steps by 0 to `maxGroups` groups per cycle. `lfsrOutput` always
  * covers all of them. With `seedAtOnce` it shows the seed's word already in
  * the cycle of the reset. The polynomial omits the leading term. For example,
  * 0x5 is x^3 + x^2 + 1.
  */
class GroupSteppedLFSR(
    seed: Int,
    lfsrWidth: Int,
    groupWidth: Int,
    maxGroups: Int,
    polynomial: Int,
    seedAtOnce: Boolean = true
) extends Module {
  val io = IO(new Bundle {
    val resetLfsr = Input(Bool())
    val steps = Input(UInt(chisel3.util.log2Ceil(maxGroups + 1).W))
    val lfsrOutput = Output(UInt((groupWidth * maxGroups).W))
  })

  require(seed > 0, "Seed needs to be positive")

  // Seed is the reset value, so that an asynchronous reset loads it without
  // a clock edge
  val stateReg = RegInit(seed.U(lfsrWidth.W))

  private val model = new SerialGaloisLFSR(seed, polynomial, lfsrWidth)

  // Both maps are linear, so one-hot states define them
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
  private val stateOut = VecInit(Seq.tabulate(groupWidth * maxGroups) { ui =>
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

  // Remote's first word may arrive on the edge that starts the window, so
  // the seed's word shows at once. As a constant it only adds a mux.
  private val seedOut = {
    model.reseed(seed)
    (0 until groupWidth * maxGroups).foldLeft(BigInt(0)) { (bits, ui) =>
      if (model.increment() == 1) bits.setBit(ui) else bits
    }
  }
  private val seedNext = VecInit(Seq.tabulate(maxGroups + 1) { n =>
    model.reseed(seed)
    (0 until groupWidth * n).foreach(_ => model.increment())
    model.state.U(lfsrWidth.W)
  })
  io.lfsrOutput := Mux(
    io.resetLfsr && seedAtOnce.B,
    seedOut.U((groupWidth * maxGroups).W),
    stateOut
  )

  when(io.resetLfsr) {
    stateReg := (if (seedAtOnce) seedNext(io.steps) else seed.U)
  }.otherwise {
    stateReg := nextState(io.steps)
  }
}

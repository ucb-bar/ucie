package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.simulator.HasSimulator
import chisel3.simulator.scalatest.ChiselSim

import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.UcieSimBackend
import edu.berkeley.cs.uciedigital.Utils

class CreditCounterSpec extends AnyFunSpec with ChiselSim {
  implicit val sim: HasSimulator =
    UcieSimBackend.orVerilator(Utils.quietVerilatorSettings)

  val depth = 4

  def start(c: CreditCounter): Unit = {
    c.io.used.poke(false.B)
    c.io.ret.valid.poke(false.B)
    c.io.ret.bits.poke(0.U)
    c.io.mode.poke(true.B)
    c.reset.poke(true.B)
    c.clock.step()
    c.reset.poke(false.B)
  }

  def use(c: CreditCounter, n: Int): Unit = {
    c.io.used.poke(true.B)
    c.clock.step(n)
    c.io.used.poke(false.B)
  }

  // Uses until `avail` drops, so a full buffer's worth reads `depth`
  def usesLeft(c: CreditCounter): Int = {
    var n = 0
    while (c.io.avail.peek().litToBoolean && n <= 2 * depth) {
      use(c, 1)
      n += 1
    }
    n
  }

  describe("CreditCounter") {
    it("should run out after a full buffer and recover with returns") {
      simulate(new CreditCounter(8, depth)) { c =>
        start(c)
        assert(usesLeft(c) == depth)
        c.io.ret.valid.poke(true.B)
        c.io.ret.bits.poke(2.U)
        c.clock.step()
        c.io.ret.valid.poke(false.B)
        assert(usesLeft(c) == 2)
      }
    }

    it("should restart a stuck count when credit flow is turned off and on") {
      simulate(new CreditCounter(8, depth)) { c =>
        start(c)
        // A lost credit return: nothing left to send, nothing coming back
        use(c, depth)
        assert(!c.io.avail.peek().litToBoolean)
        c.io.mode.poke(false.B)
        c.clock.step()
        assert(c.io.avail.peek().litToBoolean, "off, credit flow is disabled")
        c.io.mode.poke(true.B)
        assert(usesLeft(c) == depth)
      }
    }

    it("should not count while credit flow is off") {
      simulate(new CreditCounter(8, depth)) { c =>
        start(c)
        c.io.mode.poke(false.B)
        use(c, 3 * depth)
        c.io.ret.valid.poke(true.B)
        c.io.ret.bits.poke(3.U)
        c.clock.step()
        c.io.ret.valid.poke(false.B)
        assert(c.io.avail.peek().litToBoolean)
        c.io.mode.poke(true.B)
        assert(usesLeft(c) == depth)
      }
    }
  }
}

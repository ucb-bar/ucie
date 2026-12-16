package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._
import chisel3.simulator.HasSimulator
import chisel3.simulator.scalatest.ChiselSim
import org.chipsalliance.cde.config.Parameters
import org.chipsalliance.diplomacy.lazymodule._
import freechips.rocketchip.devices.tilelink.{DevNullParams, TLError}
import freechips.rocketchip.diplomacy.{AddressSet, IdRange, SimpleDevice}
import freechips.rocketchip.tilelink._
import org.scalatest.funspec.AnyFunSpec

// The DMA protocol with its frames looped back, a RAM and an error device on
// its client port, and a test master that reaches the RAM and the registers
class UcieDmaTest(rxBufferDepth: Int)(implicit p: Parameters)
    extends LazyModule {
  val params = UcieTLParams()
  val dma = LazyModule(new UcieDma(params, UcieDmaTest.regBase, rxBufferDepth))

  val master = TLClientNode(
    Seq(
      TLMasterPortParameters.v1(
        Seq(TLMasterParameters.v1("test", sourceId = IdRange(0, 1)))
      )
    )
  )
  val clientNode = TLClientNode(Seq(UcieTL.clientPortParams(params)))
  val managerNode = TLManagerNode( // The remote window, unused in DMA mode
    Seq(
      UcieTL.managerPortParams(
        Seq(AddressSet(0x100000, 0xfff)),
        new SimpleDevice("remote", Nil),
        32,
        64
      )
    )
  )
  val ram = LazyModule(
    new TLRAM(UcieDmaTest.ram, cacheable = false, beatBytes = 32)
  )
  val error = LazyModule(
    new TLError(
      DevNullParams(Seq(UcieDmaTest.error), maxAtomic = 1, maxTransfer = 64),
      beatBytes = 32
    )
  )

  val xbar = TLXbar()
  xbar := master
  xbar := clientNode
  ram.node := TLFragmenter(32, 64) := xbar
  error.node := xbar
  dma.node := TLFragmenter(8, 32) := TLWidthWidget(32) := xbar
  managerNode := TLSourceShrinker(1 << 8) := xbar // As the router does

  lazy val module = new Impl
  class Impl extends LazyModuleImp(this) {
    val io = IO(new Bundle {
      val req = Flipped(Decoupled(new Bundle {
        val addr = UInt(64.W)
        val write = Bool()
        val data = UInt(64.W)
      }))
      val resp = Valid(new Bundle {
        val data = UInt(64.W)
        val denied = Bool()
      })
      val inject = Flipped(
        Valid(UInt(dma.packetBits.W))
      ) // Received frames besides the loopback
      val txValid = Output(UInt(32.W))
    })

    val imp = dma.module
    UcieTLPortIO.connect(imp.io.tl, managerNode.in(0)._1, clientNode.out(0)._1)
    imp.io.creditFlowEnable := true.B
    imp.io.creditRetEnable := true.B
    imp.io.tx.ready := true.B
    val looped = RegNext(imp.io.tx.valid, false.B)
    val loopedBits = RegNext(imp.io.tx.bits)
    imp.io.rx.valid := looped || io.inject.valid
    imp.io.rx.bits := Mux(io.inject.valid, io.inject.bits, loopedBits)
    io.txValid := imp.io.txValid

    // One 8-byte access at a time
    val (out, edge) = master.out(0)
    val busy = RegInit(false.B)
    val lane = io.req.bits.addr(4, 3)
    val laneReg = Reg(UInt(2.W))
    val data = (io.req.bits.data.pad(256) << Cat(lane, 0.U(6.W)))(255, 0)
    out.a.valid := io.req.valid && !busy
    out.a.bits := Mux(
      io.req.bits.write,
      edge.Put(0.U, io.req.bits.addr, 3.U, data)._2,
      edge.Get(0.U, io.req.bits.addr, 3.U)._2
    )
    io.req.ready := out.a.ready && !busy
    when(out.a.fire) {
      busy := true.B
      laneReg := lane
    }
    // Held until the next request, since a register answers in the request's cycle
    out.d.ready := true.B
    val respValid = RegInit(false.B)
    val respData = Reg(UInt(64.W))
    val respDenied = Reg(Bool())
    when(out.a.fire) { respValid := false.B }
    when(out.d.fire) {
      busy := false.B
      respValid := true.B
      respData := (out.d.bits.data >> Cat(
        Mux(out.a.fire, lane, laneReg),
        0.U(6.W)
      ))(63, 0)
      respDenied := out.d.bits.denied
    }
    io.resp.valid := respValid
    io.resp.bits.data := respData
    io.resp.bits.denied := respDenied
  }
}

object UcieDmaTest {
  val regBase = BigInt(0x1000)
  val ram = AddressSet(0x10000, 0xffff)
  val error = AddressSet(0x20000, 0xfff)
  val src = BigInt(0x10000)
  val dst = BigInt(0x18000)
  def reg(name: String): BigInt = regBase + UcieDma.offset(name)

  // Word j of test packet i; its low byte is i, for the match filter
  def word(i: Int, j: Int): BigInt =
    BigInt(i) | (BigInt(j) << 8) | (BigInt(0x5ac3) << 16) | (BigInt(
      i * 8 + j
    ) << 40)
  val sentinel = BigInt("deadbeefcafef00d", 16)
}

class UcieDmaSpec extends AnyFunSpec with ChiselSim {
  import UcieDmaTest._

  implicit val simulator: HasSimulator = HasSimulator.simulators.vcs(
    svsim.CommonCompilationSettings(),
    svsim.vcs.Backend.CompilationSettings(waitForLicenseIfUnavailable = true)
  )

  class Driver(val c: UcieDmaTest#Impl) {
    def op(
        addr: BigInt,
        write: Boolean,
        data: BigInt = 0
    ): (BigInt, Boolean) = {
      c.io.req.valid.poke(true.B)
      c.io.req.bits.addr.poke(addr.U)
      c.io.req.bits.write.poke(write.B)
      c.io.req.bits.data.poke(data.U)
      var n = 0
      while (!c.io.req.ready.peek().litToBoolean) {
        c.clock.step(); n += 1; assert(n < 1000, "request stuck")
      }
      c.clock.step()
      c.io.req.valid.poke(false.B)
      n = 0
      while (!c.io.resp.valid.peek().litToBoolean) {
        c.clock.step(); n += 1; assert(n < 1000, "no response")
      }
      val r = (
        c.io.resp.bits.data.peek().litValue,
        c.io.resp.bits.denied.peek().litToBoolean
      )
      c.clock.step()
      r
    }
    def write(addr: BigInt, data: BigInt): Unit =
      assert(!op(addr, write = true, data)._2, f"write to $addr%x denied")
    def read(addr: BigInt): BigInt = op(addr, write = false)._1
    def set(name: String, value: BigInt): Unit = write(reg(name), value)
    def get(name: String): BigInt = read(reg(name))

    def fill(base: BigInt, bytes: Int, value: BigInt): Unit =
      for (k <- 0 until bytes / 8) write(base + k * 8, value)
    def loadPackets(n: Int): Unit =
      for (i <- 0 until n; j <- 0 until 8)
        write(src + i * 64 + j * 8, word(i, j))

    def armRx(
        size: BigInt,
        bytes: Int = 64,
        stride: Int = 64,
        ring: Boolean = false
    ): Unit = {
      set("dmaRxBase", dst)
      set("dmaRxSize", size)
      set("dmaRxBytesPerPacket", bytes)
      set("dmaRxStride", stride)
      set("dmaRxRing", if (ring) 1 else 0)
      set("dmaRxEnable", 0)
      set("dmaRxEnable", 1)
    }
    def send(n: Int, base: BigInt = src): Unit = {
      set("dmaTxBase", base)
      set("dmaTxCount", n)
      set("dmaTxGo", 1)
      var k = 0
      while (get("dmaTxBusy") != 0) {
        k += 1; assert(k < 1000, "send never finished")
      }
      c.clock.step(200) // The last packet's write
    }
    def checkRecord(at: BigInt, i: Int, words: Int = 8): Unit =
      for (j <- 0 until words)
        assert(
          read(at + j * 8) == word(i, j),
          f"record at $at%x word $j: expected packet $i"
        )
  }

  def run(rxBufferDepth: Int = 8)(test: Driver => Unit): Unit =
    simulate(
      LazyModule(new UcieDmaTest(rxBufferDepth)(Parameters.empty)).module
    ) { c =>
      c.io.inject.valid.poke(false.B)
      c.io.req.valid.poke(false.B)
      c.reset.poke(true.B)
      c.clock.step(5)
      c.reset.poke(false.B)
      test(new Driver(c))
    }

  describe("UcieDma") {
    it("copies packets from one buffer to another through the link") {
      run() { d =>
        d.loadPackets(4)
        d.armRx(size = 0x1000)
        d.send(4)
        assert(d.get("dmaTxSent") == 4)
        assert(d.get("dmaRxCount") == 4)
        assert(d.get("dmaRxDropped") == 0)
        for (i <- 0 until 4) d.checkRecord(dst + i * 64, i)
      }
    }

    it("keeps packets in order through more sends than it has slots") {
      run() { d =>
        d.loadPackets(16)
        d.armRx(size = 0x1000)
        d.send(16)
        assert(d.get("dmaTxSent") == 16)
        assert(d.get("dmaRxCount") == 16)
        for (i <- 0 until 16) d.checkRecord(dst + i * 64, i)
      }
    }

    it("stops at a denied read, drains, and sends again") {
      run() { d =>
        val nearEnd =
          ram.base + ram.mask + 1 - 3 * 64 // Three packets, then the error device
        for (i <- 0 until 3; j <- 0 until 8)
          d.write(nearEnd + i * 64 + j * 8, word(i, j))
        d.armRx(size = 0x1000)
        d.send(6, base = nearEnd)
        assert(d.get("dmaTxBusError") == 1)
        assert(d.get("dmaTxSent") == 3)
        for (i <- 0 until 3) d.checkRecord(dst + i * 64, i)
        d.loadPackets(2)
        d.armRx(size = 0x1000)
        d.send(2)
        assert(d.get("dmaTxBusError") == 0)
        assert(d.get("dmaRxCount") == 2)
        for (i <- 0 until 2) d.checkRecord(dst + i * 64, i)
      }
    }

    it("stops at dmaRxSize and sets dmaRxDone") {
      run() { d =>
        d.loadPackets(4)
        d.fill(dst, 4 * 64, sentinel)
        d.armRx(size = 2 * 64 + 16)
        d.send(4)
        assert(d.get("dmaRxCount") == 2)
        assert(d.get("dmaRxDone") == 1)
        assert(d.get("dmaRxDropped") == 2)
        assert(d.get("dmaRxOverflow") == 1)
        for (i <- 0 until 2) d.checkRecord(dst + i * 64, i)
        for (k <- 0 until 16)
          assert(d.read(dst + 128 + k * 8) == sentinel, "wrote past dmaRxSize")
      }
    }

    it("wraps in ring mode") {
      run() { d =>
        d.loadPackets(3)
        d.armRx(size = 2 * 64, ring = true)
        d.send(3)
        assert(d.get("dmaRxCount") == 3)
        assert(d.get("dmaRxDone") == 0)
        d.checkRecord(dst, 2)
        d.checkRecord(dst + 64, 1)
      }
    }

    it("stores only packets that pass the match filter") {
      run() { d =>
        d.loadPackets(4)
        d.set("dmaRxMatchMask", 0xff)
        d.set("dmaRxMatchPattern", 2)
        d.armRx(size = 0x1000)
        d.send(4)
        assert(d.get("dmaRxCount") == 1)
        assert(d.get("dmaRxDropped") == 0)
        d.checkRecord(dst, 2)
      }
    }

    it("stores the low 16 bytes of each packet at a 32-byte stride") {
      run() { d =>
        d.loadPackets(4)
        d.fill(dst, 4 * 32, sentinel)
        d.armRx(size = 0x1000, bytes = 16, stride = 32)
        d.send(4)
        assert(d.get("dmaRxCount") == 4)
        for (i <- 0 until 4) {
          d.checkRecord(dst + i * 32, i, words = 2)
          for (k <- 2 until 4)
            assert(
              d.read(dst + i * 32 + k * 8) == sentinel,
              "wrote past the record"
            )
        }
      }
    }

    it("stores the low 8 bytes of each packet back to back") {
      run() { d =>
        d.loadPackets(6)
        d.armRx(size = 0x1000, bytes = 8, stride = 8)
        d.send(6)
        assert(d.get("dmaRxCount") == 6)
        for (i <- 0 until 6) d.checkRecord(dst + i * 8, i, words = 1)
      }
    }

    it("drops and counts packets when its buffer is full") {
      run(rxBufferDepth = 2) { d =>
        d.armRx(size = 0x10000)
        val dut = d.c
        for (i <- 0 until 16) {
          dut.io.inject.valid.poke(true.B)
          dut.io.inject.bits.poke((BigInt(i) << 448 | i).U)
          dut.clock.step()
        }
        dut.io.inject.valid.poke(false.B)
        dut.clock.step(500)
        val written = d.get("dmaRxCount")
        val dropped = d.get("dmaRxDropped")
        assert(dropped > 0, "expected drops")
        assert(
          written + dropped == 16,
          s"$written written + $dropped dropped != 16"
        )
        assert(d.get("dmaRxOverflow") == 1)
      }
    }

    it("flags denied writes and reads") {
      run() { d =>
        d.loadPackets(1)
        d.set("dmaRxBase", error.base)
        d.set("dmaRxSize", 0x1000)
        d.set("dmaRxEnable", 0)
        d.set("dmaRxEnable", 1)
        d.send(1)
        assert(d.get("dmaRxBusError") == 1)
        assert(d.get("dmaRxCount") == 0)
        d.send(2, base = error.base)
        assert(d.get("dmaTxBusError") == 1)
        assert(d.get("dmaTxSent") == 0)
      }
    }

    it("drives its TX valid pattern") {
      run() { d =>
        d.c.io.txValid.expect(0x0000ffff.U)
        d.set("dmaTxValidPattern", 0x00ff00ff)
        d.c.io.txValid.expect(0x00ff00ff.U)
      }
    }

    it("clears its counts when dmaRxEnable is cleared") {
      run() { d =>
        d.loadPackets(2)
        d.armRx(size = 0x1000)
        d.send(2)
        assert(d.get("dmaRxCount") == 2)
        d.set("dmaRxEnable", 0)
        assert(d.get("dmaRxCount") == 0)
      }
    }
  }
}

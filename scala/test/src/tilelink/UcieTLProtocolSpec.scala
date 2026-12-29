package edu.berkeley.cs.uciedigital.tilelink

import scala.util.Random

import chisel3._
import chisel3.util._
import chisel3.util.random.LFSR
import chisel3.util.experimental.BoringUtils
import chisel3.simulator.HasSimulator
import chisel3.simulator.scalatest.ChiselSim
import org.chipsalliance.cde.config.Parameters
import org.chipsalliance.diplomacy.lazymodule._
import freechips.rocketchip.diplomacy.{
  AddressSet,
  IdRange,
  RegionType,
  TransferSizes
}
import freechips.rocketchip.tilelink._
import org.scalatest.funspec.AnyFunSpec

/** One die's half of a PHY-less UCIe TL link: the same manager and client nodes
  * as `UcieTL`, with a `UcieTLProtocol` between them and its frame interface
  * brought out, so two of these can be wired back to back.
  */
class UcieTLProtocolDie(
    params: UcieTLParams,
    region: AddressSet,
    beatBytes: Int
)(implicit p: Parameters)
    extends LazyModule {
  // Requests from this die to the partner.
  val managerNode = TLManagerNode(
    Seq(
      TLSlavePortParameters.v1(
        managers = Seq(
          TLSlaveParameters.v1(
            address = Seq(region),
            regionType = RegionType.UNCACHED,
            supportsGet = TransferSizes(1, beatBytes),
            supportsPutFull = TransferSizes(1, beatBytes),
            supportsPutPartial = TransferSizes(1, beatBytes),
            fifoId = Some(0)
          )
        ),
        beatBytes = beatBytes
      )
    )
  )
  // The partner's requests, issued on this die.
  val clientNode = TLClientNode(
    Seq(
      TLMasterPortParameters.v1(
        Seq(
          TLMasterParameters.v1(
            name = "ucie-client",
            sourceId = IdRange(0, 1 << params.clientIdBits)
          )
        )
      )
    )
  )

  val protocol = LazyModule(new UcieTLProtocol(params))

  lazy val module = new Impl
  class Impl extends LazyModuleImp(this) {
    val (managerTl, _) = managerNode.in(0)
    val (clientTl, _) = clientNode.out(0)
    val protocolImp = protocol.module
    val io = IO(new Bundle {
      val tx = Decoupled(UInt(protocol.frameBits.W))
      val rx = Flipped(Valid(UInt(protocol.frameBits.W)))
      val creditRetEnable = Input(Bool())
    })
    UcieTLPortIO.connect(protocolImp.io.tl, managerTl, clientTl)
    io.tx <> protocolImp.io.tx
    protocolImp.io.rx := io.rx
    protocolImp.io.creditFlowEnable := true.B
    protocolImp.io.creditRetEnable := io.creditRetEnable
  }
}

/** When to hold a channel off.
  *
  * @param percent
  *   chance, in percent, that any one cycle is stalled
  * @param windows
  *   `(start, length)` cycle ranges that are stalled outright
  */
case class Stalls(percent: Int = 0, windows: Seq[(Int, Int)] = Nil) {
  require(percent >= 0 && percent < 100)

  /** High on cycles the channel may move. */
  def allow(cycle: UInt, seed: Int): Bool = {
    val random =
      if (percent == 0) true.B
      else {
        val lfsr = LFSR(16, seed = Some((seed % 65535) + 1))
        lfsr(6, 0) >= (percent * 128 / 100).U
      }
    val inWindow = windows
      .map { case (start, len) =>
        cycle >= start.U && cycle < (start + len).U
      }
      .foldLeft(false.B)(_ || _)
    random && !inWindow
  }
}

/** Passes TL traffic through, holding A and D off on cycles they are not
  * allowed to move.
  */
class TLThrottle(implicit p: Parameters) extends LazyModule {
  val node = TLAdapterNode()

  lazy val module = new Impl
  class Impl extends LazyModuleImp(this) {
    val io = IO(new Bundle {
      val allowA = Input(Bool())
      val allowD = Input(Bool())
    })
    (node.in zip node.out).foreach { case ((in, _), (out, _)) =>
      out <> in
      out.a.valid := in.a.valid && io.allowA
      in.a.ready := out.a.ready && io.allowA
      in.d.valid := out.d.valid && io.allowD
      out.d.ready := in.d.ready && io.allowD
    }
  }
}

/** One scripted request, with the data a Get must return. */
case class UcieTLRequest(
    address: BigInt,
    isWrite: Boolean,
    data: BigInt
)

object UcieTLRequest {

  /** A random script against `region`, over a small set of lines so reads see
    * earlier writes. Every Get targets a line already written, since the RAM
    * starts out random.
    */
  def script(
      n: Int,
      seed: Int,
      region: AddressSet,
      beatBytes: Int
  ): Seq[UcieTLRequest] = {
    val rand = new Random(seed)
    val lines = Seq.tabulate(32)(i => region.base + i * beatBytes)
    val mem = scala.collection.mutable.Map[BigInt, BigInt]()
    Seq.fill(n) {
      val addr = lines(rand.nextInt(lines.size))
      if (mem.contains(addr) && rand.nextBoolean()) {
        UcieTLRequest(addr, isWrite = false, data = mem(addr))
      } else {
        val data = BigInt(beatBytes * 8, rand)
        mem(addr) = data
        UcieTLRequest(addr, isWrite = true, data = data)
      }
    }
  }
}

/** Issues a script of single-beat Puts and Gets, up to `nSources` at a time,
  * and scoreboards every response against it.
  *
  * Like testchipip's `OffchipRouterTestDriver`, but with many requests in
  * flight, so the link's credits actually run out.
  */
class UcieTLTrafficDriver(
    name: String,
    reqs: Seq[UcieTLRequest],
    nSources: Int,
    beatBytes: Int,
    // Gives it a `pause` input, which holds off new requests while high
    pausable: Boolean = false
)(implicit p: Parameters)
    extends LazyModule {
  val node = TLClientNode(
    Seq(
      TLMasterPortParameters.v1(
        Seq(
          TLMasterParameters.v1(
            name = name,
            sourceId = IdRange(0, nSources)
          )
        )
      )
    )
  )

  lazy val module = new Impl
  class Impl extends LazyModuleImp(this) {
    val io = IO(new Bundle {
      val start = Input(Bool())
      val dReady = Input(Bool())
      val finished = Output(Bool())
      val error = Output(Bool())

      /** Index of the request whose response was wrong. */
      val errorReq = Output(UInt(32.W))

      /** Responses so far. */
      val responses = Output(UInt(32.W))

      val pause = Option.when(pausable)(Input(Bool()))
    })

    val (tl, edge) = node.out(0)
    val nReqs = reqs.size
    val idxBits = log2Ceil(nReqs + 1)
    val lgSize = log2Ceil(beatBytes)

    // Padded by one so the index of "past the end" is still in range.
    val padded = reqs :+ UcieTLRequest(0, isWrite = false, data = 0)
    val addrs = VecInit(padded.map(_.address.U(edge.bundle.addressBits.W)))
    val writes = VecInit(padded.map(_.isWrite.B))
    val datas = VecInit(padded.map(_.data.U(edge.bundle.dataBits.W)))

    val reqIdx = RegInit(0.U(idxBits.W))
    val respCount = RegInit(0.U(idxBits.W))
    val busy = RegInit(0.U(nSources.W))
    val inflight = Reg(Vec(nSources, UInt(idxBits.W)))
    val started = RegInit(false.B)
    when(io.start) { started := true.B }

    val freeSource = PriorityEncoder(~busy)
    val haveFree = !busy.andR

    tl.a.valid := started && reqIdx < nReqs.U && haveFree &&
      !io.pause.getOrElse(false.B)
    tl.a.bits := Mux(
      writes(reqIdx),
      edge.Put(freeSource, addrs(reqIdx), lgSize.U, datas(reqIdx))._2,
      edge.Get(freeSource, addrs(reqIdx), lgSize.U)._2
    )

    val aSet = WireDefault(0.U(nSources.W))
    when(tl.a.fire) {
      inflight(freeSource) := reqIdx
      aSet := UIntToOH(freeSource, nSources)
      reqIdx := reqIdx + 1.U
    }

    // Scoreboard: every response must answer a request in flight on its
    // source, with the right opcode, and a Get's data must be what the script
    // says was last written there.
    tl.d.ready := io.dReady
    val error = RegInit(false.B)
    val errorReq = RegInit(0.U(32.W))
    val dClear = WireDefault(0.U(nSources.W))
    when(tl.d.fire) {
      val src = tl.d.bits.source
      val idx = inflight(src)
      val known = busy(src)
      val wantData = !writes(idx)
      val opOk = Mux(
        wantData,
        tl.d.bits.opcode === TLMessages.AccessAckData,
        tl.d.bits.opcode === TLMessages.AccessAck
      )
      val dataOk = !wantData || tl.d.bits.data === datas(idx)
      val ok = known && opOk && dataOk && !tl.d.bits.denied
      when(!ok && !error) {
        error := true.B
        errorReq := idx
      }
      dClear := UIntToOH(src, nSources)
      respCount := respCount + 1.U
    }
    busy := (busy | aSet) & ~dClear

    io.finished := respCount === nReqs.U
    io.error := error
    io.errorReq := errorReq
    io.responses := respCount
  }
}

/** How one test run stresses the link. */
case class UcieTLScenario(
    nReqsAtoB: Int = 200,
    nReqsBtoA: Int = 0,
    nSources: Int = 128,
    linkLatency: Int = 4,
    // Backpressure on each die's RAM, i.e. on the partner's requests arriving.
    sinkStallsA: Stalls = Stalls(),
    sinkStallsB: Stalls = Stalls(),
    // Backpressure on each driver taking its responses.
    respStallsA: Stalls = Stalls(),
    respStallsB: Stalls = Stalls(),
    // Cycles each die's TX can't put a frame on the link.
    linkStalls: Stalls = Stalls(),
    // Whether `creditRetEnable` follows `tx.ready`, or is held high the way
    // `UcieTL` drives it. Either must work.
    creditRetFollowsTxReady: Boolean = true,
    seed: Int = 1
)

/** What a run found. */
class UcieTLCheckIO extends Bundle {
  val done = Output(Bool())
  val driverErrorA = Output(Bool())
  val driverErrorB = Output(Bool())
  val driverErrorReqA = Output(UInt(32.W))
  val driverErrorReqB = Output(UInt(32.W))
  // A frame arrived at a full RX buffer and was dropped. Per die, A then D.
  val overflow = Output(Vec(2, Vec(2, Bool())))
  // A die held more credits than the partner has buffer slots. Per die,
  // A then D.
  val overCredit = Output(Vec(2, Vec(2, Bool())))
  // Credits held per die and channel. Once the link has gone quiet, with every
  // buffer drained and every return delivered, this is `tlBufferDepth`.
  val credits = Output(Vec(2, Vec(2, UInt(8.W))))
  val firstErrorCycle = Output(UInt(32.W))
}

/** Two dies joined by their frame links, each with a driver issuing requests to
  * the partner and a RAM answering the partner's requests. The monitors tap the
  * credit counters and RX buffers inside each `UcieTLProtocol`.
  */
class UcieTLProtocolTest(val scenario: UcieTLScenario)(implicit p: Parameters)
    extends LazyModule {
  val params = UcieTLParams()
  val beatBytes = UcieTLFrame.dataBits / 8
  val region = AddressSet(0x10000, 0xffff)

  def script(n: Int, seed: Int): Seq[UcieTLRequest] =
    UcieTLRequest.script(n, seed, region, beatBytes)

  val dies =
    Seq.fill(2)(LazyModule(new UcieTLProtocolDie(params, region, beatBytes)))
  val drivers = Seq(
    (scenario.nReqsAtoB, "driverA"),
    (scenario.nReqsBtoA, "driverB")
  ).zipWithIndex.map { case ((n, name), i) =>
    LazyModule(
      new UcieTLTrafficDriver(
        name,
        script(n, scenario.seed + i),
        scenario.nSources,
        beatBytes
      )
    )
  }
  val throttles = Seq.fill(2)(LazyModule(new TLThrottle))
  val rams = Seq.fill(2)(
    LazyModule(new TLRAM(region, cacheable = false, beatBytes = beatBytes))
  )

  for (i <- 0 until 2) {
    dies(i).managerNode := drivers(i).node
    rams(i).node := throttles(i).node := dies(i).clientNode
  }

  lazy val module = new Impl
  class Impl extends LazyModuleImp(this) {
    val io = IO(new UcieTLCheckIO)
    val s = scenario

    val cycle = RegInit(0.U(32.W))
    cycle := cycle + 1.U

    drivers.foreach(_.module.io.start := true.B)
    drivers(0).module.io.dReady := s.respStallsA.allow(cycle, s.seed * 10 + 1)
    drivers(1).module.io.dReady := s.respStallsB.allow(cycle, s.seed * 10 + 2)
    throttles(0).module.io.allowA := s.sinkStallsA.allow(cycle, s.seed * 10 + 3)
    throttles(1).module.io.allowA := s.sinkStallsB.allow(cycle, s.seed * 10 + 4)
    throttles.foreach(_.module.io.allowD := true.B)

    // The link: each die's frames reach the other `linkLatency` cycles later.
    for (i <- 0 until 2) {
      val from = dies(i).module
      val to = dies(1 - i).module
      val ready = s.linkStalls.allow(cycle, s.seed * 10 + 5 + i)
      from.io.tx.ready := ready
      from.io.creditRetEnable :=
        (if (s.creditRetFollowsTxReady) ready else true.B)
      val sent = Wire(Valid(UInt(dies(i).protocol.frameBits.W)))
      sent.valid := from.io.tx.fire
      sent.bits := from.io.tx.bits
      to.io.rx := ShiftRegister(
        sent,
        s.linkLatency,
        0.U.asTypeOf(sent),
        true.B
      )
    }

    // Monitors.
    val depth = params.tlBufferDepth
    val counterBits = log2Up(params.creditCounterSize)
    def held(counter: CreditCounter): UInt = {
      val gnt = BoringUtils.tapAndRead(counter.cred_gnt)
      val used = BoringUtils.tapAndRead(counter.cred_used)
      (gnt - used)(counterBits - 1, 0)
    }
    def dropped(buffer: Queue[_ <: Data]): Bool =
      BoringUtils.tapAndRead(buffer.io.enq.valid) &&
        !BoringUtils.tapAndRead(buffer.io.enq.ready)

    val anyError = WireDefault(false.B)
    for (i <- 0 until 2) {
      val engine = dies(i).protocol.module.engine
      val heldNow = engine.creditCounters.map(held)
      val droppedNow = engine.rxBuffers.map(dropped)
      for (ch <- 0 until 2) {
        val over = RegInit(false.B)
        when(heldNow(ch) > depth.U) { over := true.B }
        io.overCredit(i)(ch) := over
        val ovf = RegInit(false.B)
        when(droppedNow(ch)) { ovf := true.B }
        io.overflow(i)(ch) := ovf
        io.credits(i)(ch) := heldNow(ch)
        when(over || ovf) { anyError := true.B }
      }
    }

    io.driverErrorA := drivers(0).module.io.error
    io.driverErrorB := drivers(1).module.io.error
    io.driverErrorReqA := drivers(0).module.io.errorReq
    io.driverErrorReqB := drivers(1).module.io.errorReq
    when(io.driverErrorA || io.driverErrorB) { anyError := true.B }
    val sawError = RegInit(false.B)
    val firstErrorCycle = RegInit(0.U(32.W))
    when(anyError && !sawError) {
      sawError := true.B
      firstErrorCycle := cycle
    }
    io.firstErrorCycle := firstErrorCycle

    // Done once both scripts have completed and the link has been quiet long
    // enough for every owed credit to go back (the return timer fires every
    // 2^creditRetTimerWidth cycles).
    val quiet = 4 * (1 << params.creditRetTimerWidth) + 4 * s.linkLatency
    val finished = drivers.map(_.module.io.finished).reduce(_ && _)
    val quietCycles = RegInit(0.U(32.W))
    when(finished) { quietCycles := quietCycles + 1.U }
    io.done := quietCycles >= quiet.U
  }
}

/** Credit flow in `UcieTLProtocol`, end to end.
  *
  * Two dies' protocols are joined by a delayed frame link, and real TL traffic
  * runs over it: a scripted driver with a scoreboard on each die's manager
  * side, and a `TLRAM` behind a throttle on each die's client side, so every
  * read must return what was written. Monitors inside each protocol check that
  * no RX buffer drops a frame, that no die ever holds more credits than the
  * partner has buffer slots, and that once the link goes quiet each die holds
  * exactly `tlBufferDepth` credits per channel.
  *
  * Waveforms land in
  * `build/chiselsim/UcieTLProtocolSpec/<describe>/<it>/workdir-vcs/trace.fsdb`.
  */
class UcieTLProtocolSpec extends AnyFunSpec with ChiselSim {
  implicit val simulator: HasSimulator = HasSimulator.simulators.vcs(
    svsim.CommonCompilationSettings(),
    svsim.vcs.Backend.CompilationSettings(
      // FSDB, for Verdi. The Verdi release has to match VCS's (`current` is
      // V-2023.12-SP1-1); set VERDI_HOME to use another.
      traceSettings = svsim.vcs.Backend.CompilationSettings.TraceSettings(
        fsdbSettings = Some(
          svsim.vcs.Backend.CompilationSettings.TraceSettings.FsdbSettings(
            sys.env.getOrElse(
              "VERDI_HOME",
              "/ecad/tools/synopsys/verdi/V-2023.12-SP1-1"
            )
          )
        )
      ),
      waitForLicenseIfUnavailable = true
    )
  )

  val depth = UcieTLParams().tlBufferDepth

  def run(scenario: UcieTLScenario, timeout: Int = 50000): Unit = {
    implicit val p: Parameters = Parameters.empty
    // Applied outside `simulate`, so a failed simulation can't leave an
    // unapplied LazyModule in the global scope (see TileLinkSpec).
    val dut = LazyModule(new UcieTLProtocolTest(scenario))
    simulate(dut.module) { c =>
      enableWaves()
      c.reset.poke(true.B)
      c.clock.step(5)
      c.reset.poke(false.B)

      var cycles = 0
      while (!c.io.done.peek().litToBoolean && cycles < timeout) {
        c.clock.step(16)
        cycles += 16
      }

      val dies = Seq("A", "B")
      val chans = Seq("A", "D")
      val done = c.io.done.peek().litToBoolean
      val problems = scala.collection.mutable.ArrayBuffer[String]()
      if (!done) {
        problems += s"traffic did not complete within $timeout cycles"
      }
      if (c.io.driverErrorA.peek().litToBoolean) {
        problems += "driver A got a wrong response to request " +
          c.io.driverErrorReqA.peek().litValue
      }
      if (c.io.driverErrorB.peek().litToBoolean) {
        problems += "driver B got a wrong response to request " +
          c.io.driverErrorReqB.peek().litValue
      }
      for (i <- 0 until 2; ch <- 0 until 2) {
        val where = s"die ${dies(i)} ${chans(ch)} channel"
        if (c.io.overflow(i)(ch).peek().litToBoolean) {
          problems += s"$where: RX buffer dropped a frame"
        }
        if (c.io.overCredit(i)(ch).peek().litToBoolean) {
          problems += s"$where: held more than $depth credits"
        }
        if (done) {
          val credits = c.io.credits(i)(ch).peek().litValue
          if (credits != depth) {
            problems += s"$where: holds $credits credits at rest, expected $depth"
          }
        }
      }
      if (problems.nonEmpty && c.io.firstErrorCycle.peek().litValue != 0) {
        problems += s"first error at cycle ${c.io.firstErrorCycle.peek().litValue}"
      }
      assert(problems.isEmpty, problems.mkString("\n  ", "\n  ", ""))
    }
  }

  describe("UcieTLProtocol") {
    it("carries one-way traffic with no backpressure") {
      run(UcieTLScenario())
    }

    it("carries two-way traffic with no backpressure") {
      run(UcieTLScenario(nReqsBtoA = 200))
    }

    it("carries two-way traffic over a long link") {
      run(UcieTLScenario(nReqsBtoA = 200, linkLatency = 40))
    }

    it("survives random backpressure on the receiving RAMs") {
      // Frames carrying returned credits wait in the RX buffer behind requests
      // the RAM is holding off (CREDIT_STATUS.md bug 1).
      run(
        UcieTLScenario(
          nReqsBtoA = 200,
          sinkStallsA = Stalls(percent = 50),
          sinkStallsB = Stalls(percent = 50)
        )
      )
    }

    it(
      "survives a receiving RAM stalling until the sender runs out of credits"
    ) {
      // A fills B's RX A buffer while B's RAM is stalled. A's driver also
      // stops taking responses for a while, so the ones B sent before the
      // stall wait in A's RX D buffer. Once they drain, A owes B D credits
      // but, out of A credits and with nothing to answer, can only return them
      // in a credit-only frame, which lands in the full buffer
      // (CREDIT_STATUS.md bug 3). While bug 1 is there it trips first: the
      // responses waiting in A's RX D buffer over-credit A, which then sends
      // B more A beats than B has room for.
      run(
        UcieTLScenario(
          nReqsAtoB = 400,
          linkLatency = 40,
          sinkStallsB = Stalls(windows = Seq((300, 2000))),
          respStallsA = Stalls(windows = Seq((300, 300)))
        )
      )
    }

    it("survives random backpressure on the responses") {
      run(
        UcieTLScenario(
          nReqsBtoA = 200,
          respStallsA = Stalls(percent = 50),
          respStallsB = Stalls(percent = 50)
        )
      )
    }

    it("survives link stalls when credit returns wait for the link") {
      run(UcieTLScenario(nReqsBtoA = 200, linkStalls = Stalls(percent = 30)))
    }

    it(
      "survives link stalls with credit returns enabled as on UcieTL's mainband"
    ) {
      // Returns offered while the link can't take them must stay owed
      // (CREDIT_STATUS.md bug 4).
      run(
        UcieTLScenario(
          nReqsBtoA = 200,
          linkStalls = Stalls(percent = 30),
          creditRetFollowsTxReady = false
        )
      )
    }
  }
}

/** Two `UcieStreamEngine`s joined back to back by a delayed frame link, each
  * sending `n` numbered beats on every channel. Each receiver checks that a
  * channel's beats arrive in order with their payload intact. With credits
  * every beat must arrive; without, beats may be dropped but never reordered,
  * and received plus dropped must add up to sent.
  */
class UcieStreamEngineTest(
    mkPools: () => Seq[UcieCreditPool],
    flowControl: UcieFlowControl,
    n: Int,
    linkLatency: Int,
    sinkPct: Int,
    linkPct: Int,
    seed: Int,
    format: UcieFrameFormat
) extends Module {
  val params = UcieTLParams()
  val engines =
    Seq.fill(2)(
      Module(
        new UcieStreamEngine(
          params,
          mkPools(),
          flowControl,
          format,
          params.tlBufferDepth
        )
      )
    )
  val layout = engines.head.layout
  val nCh = layout.nChannels

  val io = IO(new Bundle {
    val done = Output(Bool())
    val error = Output(Bool())
    val sent = Output(Vec(2, UInt(32.W)))
    val received = Output(Vec(2, UInt(32.W)))
    val dropped = Output(Vec(2, UInt(32.W)))
    val overflow = Output(Vec(2, Bool()))
    // Credits held per die and pool (0 without credits).
    val credits = Output(Vec(2, Vec(layout.nPools, UInt(8.W))))
  })

  var s = seed
  def chance(pct: Int): Bool = {
    s += 1
    LFSR(16, seed = Some((s * 7919) % 65535 + 1))(6, 0) < (pct * 128 / 100).U
  }

  val cycle = RegInit(0.U(32.W))
  cycle := cycle + 1.U
  val error = RegInit(false.B)
  val counterBits = log2Up(params.creditCounterSize)

  for (i <- 0 until 2) {
    val from = engines(i)
    val to = engines(1 - i)
    from.io.creditFlowEnable := true.B
    from.io.creditRetEnable := true.B
    from.io.tx.ready := chance(linkPct)
    val sent = Wire(Valid(UInt(engines.head.frameBits.W)))
    sent.valid := from.io.tx.fire
    sent.bits := from.io.tx.bits
    to.io.rx := ShiftRegister(sent, linkLatency, 0.U.asTypeOf(sent), true.B)

    val sentCounts = (0 until nCh).map { c =>
      val beat = from.io.txBeats(c)
      val count = RegInit(0.U(32.W))
      val pending = RegInit(false.B)
      beat.valid := count < n.U && (pending || chance(50))
      pending := beat.valid && !beat.ready
      beat.bits := count.pad(layout.payloadBits(c)).asTypeOf(beat.bits)
      when(beat.fire) { count := count + 1.U }
      count
    }
    val recvCounts = (0 until nCh).map { c =>
      val beat = to.io.rxBeats(c)
      val count = RegInit(0.U(32.W))
      val next = RegInit(0.U(32.W))
      beat.ready := chance(sinkPct)
      when(beat.fire) {
        val got = beat.bits.asUInt.pad(32)
        val ok =
          if (layout.credits) got === next else got >= next
        when(!ok) { error := true.B }
        next := got + 1.U
        count := count + 1.U
      }
      count
    }
    io.sent(i) := sentCounts.reduce(_ + _)
    io.received(1 - i) := recvCounts.reduce(_ + _)
    io.dropped(i) := from.io.status.rxDropped
    io.overflow(i) := from.io.status.rxOverflow
    for (p <- 0 until layout.nPools) {
      io.credits(i)(p) :=
        (if (layout.credits) {
           val counter = from.creditCounters(p)
           (BoringUtils.tapAndRead(counter.cred_gnt) -
             BoringUtils.tapAndRead(counter.cred_used))(counterBits - 1, 0)
         } else 0.U)
    }
  }
  if (layout.credits) {
    when(io.overflow.asUInt.orR) { error := true.B }
  }
  io.error := error

  // Done once every beat is accounted for (received or dropped) and the link
  // has been quiet long enough for owed credits to go back.
  val total = (n * nCh).U
  val accounted = (0 until 2)
    .map { i =>
      io.sent(i) === total && io.received(1 - i) + io.dropped(1 - i) === total
    }
    .reduce(_ && _)
  val quiet = RegInit(0.U(32.W))
  when(accounted) { quiet := quiet + 1.U }
  io.done :=
    quiet >= (4 * (1 << params.creditRetTimerWidth) + 4 * linkLatency).U
}

/** The engine on channel sets TileLink does not use: several channels in one
  * credit pool, priorities across three channels, and no flow control.
  */
class UcieStreamEngineSpec extends AnyFunSpec with ChiselSim {
  implicit val simulator: HasSimulator = HasSimulator.simulators.vcs(
    svsim.CommonCompilationSettings(),
    svsim.vcs.Backend.CompilationSettings(waitForLicenseIfUnavailable = true)
  )

  val depth = UcieTLParams().tlBufferDepth

  // Two channels sharing pool 0 (different widths and priorities), one in
  // pool 1 with the highest priority.
  def threeChannels(): Seq[UcieCreditPool] = Seq(
    UcieCreditPool(
      UcieStreamChannel("req0", UInt(40.W)),
      UcieStreamChannel("req1", UInt(100.W), priority = 1)
    ),
    UcieCreditPool(UcieStreamChannel("resp", UInt(17.W), priority = 2))
  )
  // One raw channel filling the mainband word, as DMA mode will.
  def oneRaw(): Seq[UcieCreditPool] =
    Seq(UcieCreditPool(UcieStreamChannel("raw", UInt(512.W))))

  def run(
      mkPools: () => Seq[UcieCreditPool],
      flowControl: UcieFlowControl,
      n: Int = 300,
      linkLatency: Int = 10,
      sinkPct: Int = 50,
      linkPct: Int = 80,
      timeout: Int = 100000,
      format: UcieFrameFormat = UcieFrameFormat.default
  )(check: (UcieStreamEngineTest, Seq[BigInt]) => Unit): Unit = {
    simulate(
      new UcieStreamEngineTest(
        mkPools,
        flowControl,
        n,
        linkLatency,
        sinkPct,
        linkPct,
        seed = 7,
        format
      )
    ) { c =>
      c.reset.poke(true.B)
      c.clock.step(5)
      c.reset.poke(false.B)
      var cycles = 0
      while (
        !c.io.done.peek().litToBoolean && !c.io.error.peek().litToBoolean &&
        cycles < timeout
      ) {
        c.clock.step(16)
        cycles += 16
      }
      assert(
        !c.io.error.peek().litToBoolean,
        "a beat arrived out of order or corrupted"
      )
      assert(
        c.io.done.peek().litToBoolean,
        s"traffic did not finish within $timeout cycles"
      )
      check(c, (0 until 2).map(i => c.io.dropped(i).peek().litValue))
    }
  }

  describe("UcieStreamEngine") {
    it("lays out a one-channel protocol without credits as the bare payload") {
      val l = UcieStreamLayout(
        oneRaw(),
        UcieFlowControl.NoCredits,
        UcieTLParams().creditBits
      )
      val f = UcieFrameFormat.default
      assert(
        f.resolve(l, 0) == Seq(UcieFrameField.Payload(512)) && f.frameBits(
          l
        ) == 512
      )
    }

    it("delivers every beat in order with shared pools and slow sinks") {
      run(threeChannels, UcieFlowControl.Credits, sinkPct = 20) {
        (c, dropped) =>
          assert(dropped.forall(_ == 0), s"dropped $dropped")
          for (i <- 0 until 2; p <- 0 until 2) {
            val held = c.io.credits(i)(p).peek().litValue
            assert(held == depth, s"die $i pool $p holds $held credits at rest")
          }
      }
    }

    it("delivers every beat in order over a long link") {
      run(
        threeChannels,
        UcieFlowControl.Credits,
        linkLatency = 40,
        sinkPct = 90
      ) { (_, dropped) =>
        assert(dropped.forall(_ == 0), s"dropped $dropped")
      }
    }

    it("delivers every beat without credits when the sinks keep up") {
      run(oneRaw, UcieFlowControl.NoCredits, sinkPct = 100) { (c, dropped) =>
        assert(dropped.forall(_ == 0), s"dropped $dropped")
        assert(!c.io.overflow.peek().exists(_.litToBoolean))
      }
    }

    it("drops and counts beats without credits when the sinks fall behind") {
      run(oneRaw, UcieFlowControl.NoCredits, sinkPct = 10) { (c, dropped) =>
        assert(dropped.forall(_ > 0), s"expected drops, got $dropped")
        assert(c.io.overflow.peek().forall(_.litToBoolean))
      }
    }

    it("delivers every beat in order with a custom frame format") {
      run(
        threeChannels,
        UcieFlowControl.Credits,
        sinkPct = 20,
        format = UcieTestFrameFormats.fixedSlot
      ) { (c, dropped) =>
        assert(dropped.forall(_ == 0), s"dropped $dropped")
        for (i <- 0 until 2; p <- 0 until 2) {
          val held = c.io.credits(i)(p).peek().litValue
          assert(held == depth, s"die $i pool $p holds $held credits at rest")
        }
      }
    }
  }

  // Pokes channel A's fields and checks each lands where `ranges` says
  def checkRanges(format: UcieFrameFormat): Unit =
    simulate(new UcieFrameRangesTest(format)) { c =>
      val rand = new Random(5)
      val l = c.layout
      val wire = UcieWireBundle.ranges(new UcieTLBundleA)
      for (_ <- 0 until 200) {
        val header = Map[UcieFrameField, BigInt](
          UcieFrameField.BeatValid -> BigInt(1, rand),
          UcieFrameField.CreditValid -> BigInt(1, rand)
        ) ++ (0 until 2).map(p =>
          (UcieFrameField.Credit(p, 0): UcieFrameField) -> BigInt(
            l.creditBits,
            rand
          )
        )
        val fields = wire.map { case (n, hi, lo) =>
          n -> BigInt(hi - lo + 1, rand)
        }.toMap
        c.io.beatValid.poke(header(UcieFrameField.BeatValid) == 1)
        c.io.creditValid.poke(header(UcieFrameField.CreditValid) == 1)
        for (p <- 0 until 2)
          c.io.credits(p).poke(header(UcieFrameField.Credit(p, 0)).U)
        for ((n, v) <- fields) c.io.a.elements(n).asInstanceOf[UInt].poke(v.U)
        val packed = c.io.packed.peek().litValue
        def bits(hi: Int, lo: Int) =
          (packed >> lo) & ((BigInt(1) << (hi - lo + 1)) - 1)
        for ((f, hi, lo) <- format.ranges(l, 0)) f match {
          case UcieFrameField.Credit(p, _) =>
            assert(
              bits(hi, lo) == header(UcieFrameField.Credit(p, 0)),
              s"credit$p"
            )
          case UcieFrameField.Payload(_) =>
            for ((n, fhi, flo) <- wire)
              assert(bits(lo + fhi, lo + flo) == fields(n), n)
          case UcieFrameField.Tag(_) | UcieFrameField.Pad(_) =>
            assert(bits(hi, lo) == 0, s"$f")
          case _ => assert(bits(hi, lo) == header(f), s"$f")
        }
      }
    }

  describe("UcieFrameFormat") {
    it("places every field where it reports, default format") {
      checkRanges(UcieFrameFormat.default)
    }

    it("places every field where it reports, header below the payload") {
      checkRanges(UcieTestFrameFormats.headerLow)
    }

    it("packs TL frames bit for bit as UcieTLFrame did, and unpacks them") {
      simulate(new UcieTLFrameGoldenTest) { c =>
        val rand = new Random(3)
        val l = c.layout
        for (_ <- 0 until 2000) {
          val ch = rand.nextInt(2)
          val payload = BigInt(l.payloadBits(ch), rand)
          val credits = Seq.fill(2)(BigInt(l.creditBits, rand))
          val beatValid = rand.nextBoolean()
          val creditValid = rand.nextBoolean()
          c.io.in.channel.poke(ch.U)
          c.io.in.beatValid.poke(beatValid.B)
          c.io.in.creditValid.poke(creditValid.B)
          c.io.in.credits.zip(credits).foreach { case (f, v) => f.poke(v.U) }
          c.io.in.payload.poke(payload.U)
          assert(c.io.packed.peek().litValue == c.io.golden.peek().litValue)
          val back = c.io.back
          assert(back.channel.peek().litValue == ch)
          assert(back.beatValid.peek().litToBoolean == beatValid)
          assert(back.creditValid.peek().litToBoolean == creditValid)
          assert(back.credits.map(_.peek().litValue) == credits)
          assert(back.payload.peek().litValue == payload)
        }
      }
    }
  }
}

// The original framing's A and D payloads. A frame is one of them with a 1-bit
// tag (1 for D) in bit 0.
class UcieTXA(creditBits: Int) extends Bundle {
  val tl_valid = Bool()
  val credit_valid = Bool()
  val credit_a = UInt(creditBits.W)
  val credit_d = UInt(creditBits.W)
  val tl = new UcieTLBundleA
}

class UcieTXD(creditBits: Int) extends Bundle {
  val tl_valid = Bool()
  val credit_valid = Bool()
  val credit_a = UInt(creditBits.W)
  val credit_d = UInt(creditBits.W)
  val tl = new UcieTLBundleD
}

// The default TL frame next to the original framing, plus the default unpack of it
class UcieTLFrameGoldenTest extends Module {
  val params = UcieTLParams()
  val layout = UcieStreamLayout(
    UcieTLProtocol.pools,
    UcieFlowControl.Credits,
    params.creditBits
  )
  val frameBits = UcieFrameFormat.default.frameBits(layout)
  val io = IO(new Bundle {
    val in = Input(new UcieFrameContents(layout))
    val packed = Output(UInt(frameBits.W))
    val golden = Output(UInt(frameBits.W))
    val back = Output(new UcieFrameContents(layout))
  })
  require(
    frameBits == math.max(
      new UcieTXA(params.creditBits).getWidth,
      new UcieTXD(params.creditBits).getWidth
    ) + 1
  )

  val a = Wire(new UcieTXA(params.creditBits))
  val d = Wire(new UcieTXD(params.creditBits))
  a.tl_valid := io.in.beatValid
  a.credit_valid := io.in.creditValid
  a.credit_a := io.in.credits(0)
  a.credit_d := io.in.credits(1)
  d.tl_valid := io.in.beatValid
  d.credit_valid := io.in.creditValid
  d.credit_a := io.in.credits(0)
  d.credit_d := io.in.credits(1)
  a.tl := io.in.payload.asTypeOf(new UcieTLBundleA)
  d.tl := io.in.payload(d.tl.getWidth - 1, 0).asTypeOf(new UcieTLBundleD)
  io.golden := Mux(io.in.channel(0), Cat(d.asUInt, 1.U), Cat(a.asUInt, 0.U))
    .pad(frameBits)
  io.packed := UcieFrameFormat.default.pack(layout, io.in)
  io.back := UcieFrameFormat.default.unpack(layout, io.packed)
}

// One TL A frame packed with `format`, payload from a UcieTLBundleA
class UcieFrameRangesTest(format: UcieFrameFormat) extends Module {
  val params = UcieTLParams()
  val layout = UcieStreamLayout(
    UcieTLProtocol.pools,
    UcieFlowControl.Credits,
    params.creditBits
  )
  val io = IO(new Bundle {
    val a = Input(new UcieTLBundleA)
    val beatValid = Input(Bool())
    val creditValid = Input(Bool())
    val credits = Input(Vec(2, UInt(params.creditBits.W)))
    val packed = Output(UInt(format.frameBits(layout).W))
  })
  val x = Wire(new UcieFrameContents(layout))
  x.channel := 0.U
  x.beatValid := io.beatValid
  x.creditValid := io.creditValid
  x.credits := io.credits
  x.payload := io.a.asUInt
  io.packed := format.pack(layout, x)
}

object UcieTestFrameFormats {
  import UcieFrameField._

  // Tag on top at a fixed width, credits in byte slots, payload padded to 100 bits
  val fixedSlot = UcieFrameFormat(
    BeatValid,
    CreditValid,
    Pad(2),
    Tag(4),
    Credit(1, 8),
    Credit(0, 8),
    Payload(padTo = 100)
  )

  // Header below the payload, tag at the bottom
  val headerLow =
    UcieFrameFormat(Payload(), Credits, CreditValid, BeatValid, Tag())
}

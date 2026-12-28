package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.reflect.DataMirror
import circt.stage.ChiselStage
import freechips.rocketchip.diplomacy.AddressSet
import freechips.rocketchip.regmapper.RegFieldAccessType
import org.chipsalliance.diplomacy.lazymodule.LazyModule
import org.chipsalliance.cde.config.Parameters
import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.Utils

import edu.berkeley.cs.uciedigital.phy.macros._
import edu.berkeley.cs.uciedigital.phy.macros.clocking._

/** Whether software can set every control pin of every analog macro, each on
  * its own.
  *
  * Bring-up may find that a macro's default settings are wrong, or want a
  * setting the digital never uses; either needs the pin reachable from a
  * register without going through logic that narrows what it can be. So the
  * test asks, of every input bit of every analog macro instance that is not a
  * clock or data: is there a register bit that moves that pin bit, and nothing
  * else? One such bit per pin bit means every combination the macro's pins can
  * take is reachable. A `_b` complement counts with its pair (one bit moving
  * exactly the two), and must read as its pair's complement throughout.
  *
  * How: a monitor is bound to every macro type, generated from its blackbox's
  * ports, so every instance and every pin is watched without listing paths.
  * Software then flips each bit of every analog control register in turn,
  * through the real register path, and puts it back; the monitors log every pin
  * change. Off chip, each register bit is credited with the pin bits that moved
  * while it was flipped. A pin bit nothing moves is stuck; one moved only by
  * register bits that also move other pins is decoded or ganged. The test
  * writes the whole map, register bit to pins, next to the log.
  *
  * The link under test has the PSIJ tracker and trainer PLL, and the ZQ
  * calibration, so their pins are checked with the rest. The ZQ macro's pins
  * are software's in manual mode (`zqManualEn`), which the test holds on.
  *
  * The pin list is only as complete as the blackboxes: a pin a macro has but
  * its blackbox leaves out is invisible here. Every blackbox the design
  * instantiates must be in [[ControlPins.macros]] or [[ControlPins.notAnalog]],
  * so a new macro can't be missed.
  */
object ControlPins {

  /** An analog macro: its module name, its blackbox, and the inputs that carry
    * data rather than a setting. Clock-typed inputs are never controls; every
    * other input is one.
    */
  case class Macro(
      name: String,
      gen: () => BlackBox,
      data: Set[String] = Set.empty
  )

  // The blackboxes alone, for their ports
  private implicit val noModels: Boolean = false

  /** The link under test: the default, with the PSIJ tracker and trainer PLL,
    * and the ZQ calibration, as the simulated harness has.
    */
  val params: UcieTLParams =
    Codegen.ucieParams.copy(
      psijTrackerLane = Some(4),
      hasPsijPll = true,
      hasZqCal = true
    )

  /** Its register map. A link without the PSIJ macros or the ZQ calibration has
    * the same layout, but their fields there are read-only, so the flips come
    * from this one.
    */
  lazy val regmap = Codegen.regmapFor(params)

  val macros: Seq[Macro] = Seq(
    Macro("TX_EDIT4_DCC", () => new VerilogTxLane, Set("O_ST5", "E_ST5")),
    Macro("RX_EDIT_DCC", () => new VerilogRxDataLane, Set("D2D_RX")),
    Macro("RX_CKP", () => new VerilogRxClkLane, Set("D2D_RX")),
    Macro("RX_CKN", () => new RxTermination, Set("D2D_RX")),
    Macro("pll8g_top", () => new Pll8g),
    Macro("pll12g_top", () => new Pll12g),
    Macro("main_clk_sel_core", () => new MainClkSelCore),
    Macro("global_delayline_v6", () => new GlobalDelayline),
    Macro("global_delayline_gate", () => new GlobalDelaylineGate),
    Macro("phytest_div_core", () => new PhyTestDivCore),
    Macro("sb_div_core", () => new SbDivCore),
    Macro("mux16to1", () => new ClkMux, Set("Q")),
    Macro("Divider16_TX", () => new Divider16Tx),
    Macro("Divider16_RX", () => new Divider16Rx),
    Macro("hexadecture_gen_rst", () => new PsijRefDiv),
    Macro(
      "RX_with_psij_tracker_top",
      () => new VerilogRxPsijLane,
      Set("D2D_RX")
    ),
    Macro("psij_pll_top", () => new PsijPll),
    Macro("SIDEBAND_TX", () => new VerilogSbDriver, Set("EVEN", "ODD")),
    // `IO_signal` is the ZQ bump, with the board's resistor on it
    Macro("ZQ_CAL", () => new VerilogZqCal, Set("IO_signal")),
    Macro("sb_rx", () => new SbReceiver, Set("D2D_RX")),
    Macro("High_Speed_Driver", () => new VerilogPadDriver, Set("IN")),
    Macro("clock_receiver_v2", () => new ClkRx(ClkRxKind.HighSpeed)),
    Macro(
      ClkDistLayout.Behavioral.moduleName,
      () => new VerilogClkDistNetwork(ClkDistLayout.Behavioral)
    )
  )

  /** Blackboxes that are not analog macros, and why. */
  val notAnalog: Map[String, String] = Map(
    "ucie_rst_sync" -> "a reset synchronizer: its only input past its clock is the UCIe reset",
    "dcc_cal" -> "a corrector's controller, digital; the tile pins it drives are checked",
    "zq_cal_ctrl" -> "the ZQ calibration's controller, digital; the macro pins it drives are checked",
    "plusarg_reader" -> "a simulation utility"
  )

  case class Port(name: String, width: Int)

  /** A macro's control pins, read off its blackbox. */
  def controls(m: Macro): Seq[Port] = {
    var ports = Seq.empty[Port]
    ChiselStage.emitCHIRRTL(new RawModule {
      val bb = Module(m.gen())
      val io = bb.getClass.getMethod("io").invoke(bb).asInstanceOf[Record]
      ports = io.elements.toSeq.collect {
        case (n, d)
            if DataMirror.directionOf(d) == ActualDirection.Input &&
              !d.isInstanceOf[Clock] && !m.data(n) =>
          Port(n, d.getWidth)
      }
    })
    ports
  }

  /** A monitor bound to every instance of each macro with a control pin. Each
    * prints a pin's value at time zero and on every change, with the macro's
    * name and the monitor's path (the instance's, plus `.cpmon`).
    */
  def monitorSv(ms: Seq[(Macro, Seq[Port])]): String =
    "`timescale 1ps/100fs\n\n" + ms
      .filter(_._2.nonEmpty)
      .map { case (m, ps) =>
        val decl = ps.map(p => s"  input [${p.width - 1}:0] ${p.name}")
        val show = ps.map { p =>
          s"""$$display("cpmon %0t ${m.name} %m ${p.name} %h", $$time, ${p.name});"""
        }
        s"""module cpmon_${m.name}(
${decl.mkString(",\n")}
);
  initial begin
    #1;
${show.map("    " + _).mkString("\n")}
  end
${ps.zip(show)
            .map { case (p, s) => s"  always @(${p.name}) $s" }
            .mkString("\n")}
endmodule
bind ${m.name} cpmon_${m.name} cpmon(.*);
"""
      }
      .mkString("\n")

  /** The registers whose bits are flipped: every read-write field that sets an
    * analog pin, by name. Shufflers and the PhyTest pattern logic are digital
    * and left alone, as are the mode bits the test holds.
    */
  val flipFields: Seq[scala.util.matching.Regex] = Seq(
    "txctl_\\d+_(tile|sampleNegedge)",
    "rxctl_\\d+_(resOn|vref|dctrl|sampleNegedge)",
    "txDcc_\\d+",
    "rxDcc_\\d+",
    "debugTxctl(Tile|SampleNegedge)",
    "debugMuxSel_\\d+",
    "mainClkSel|txClkDiv|txClkPhase|clkPhaseSel|clkEn|clkGateEdgeSel",
    "rxClkEn|rxClkFromTxQ|txDividerRst|rxDividerRst",
    "phyTestClk(Div|BypassEn|SrcSel|En)|sbClk(Div|BypassEn|SrcSel|En)",
    "pll(8|12)(En|AutoEn|Kp|Ki|CodeInit|CodeByp|Dbias|Dcoarse)",
    "psijTracker(Rst|AutoEn|Gain|EarlyInvert|Delay|RefDivRst|RefDivSel)",
    "psijPll(En|AutoEn|Kp|Ki|CodeInit|CodeByp|Dbias|Dcoarse)",
    "psijPll(LmsEn|TrnAuto|W0Manual|TrkEn|Freeze|PhisSel|MuSh0|MuSh1)",
    "psijPll(GearEn|TrkSel|ListenSel|ThrK|MonSel|MonHold)|txDebugClkFromPsijPll",
    // The ZQ macro in manual mode, which the test holds
    "zqManual(Clk|Swap|ResOnPad|ResOnInt|Enp|Enn)",
    // The raw overrides (`UcieAnalogRegs`)
    "(tx|rx)DccRaw_\\d+_(enN|enPB|misc)(_\\d+)?",
    "debugMuxRaw_\\d+",
    "pll(8|12)Raw_(loop|dco)|mainClkSelRaw|clkGateRaw|phyTestDivRaw|sbDivRaw",
    "phyRstRaw_(txTile|rxTile|divider|rxClkGate)|phyTestRstRaw",
    "psijPllRaw_(reset|dbias|debugDivRst)|psijCodeRaw"
  ).map(r => s"^($r)$$".r)

  /** Every raw override's select, each a field of select bits. */
  def rawSelects: Seq[(BigInt, Int)] =
    regmap.flatMap { case (offset, fields) =>
      fields
        .filter(_.desc.exists(_.name.endsWith("RawSel")))
        .map(f => (BigInt(offset), f.width))
    }

  /** One register bit to flip: its field, its bit in the field, and where it
    * sits (the 64-bit word's offset and the bit in it).
    */
  case class Flip(field: String, bit: Int, addr: BigInt, wordBit: Int) {
    def label: String = s"$field[$bit]"
  }

  def flips: Seq[Flip] =
    regmap.flatMap { case (offset, fields) =>
      var pos = 0
      fields.flatMap { f =>
        val here = pos
        pos += f.width
        f.desc.toSeq
          .filter(d =>
            d.access == RegFieldAccessType.RW &&
              flipFields.exists(_.findFirstIn(d.name).isDefined)
          )
          .flatMap(d =>
            (0 until f.width).map { b =>
              val at = here + b
              Flip(d.name, b, BigInt(offset) + (at / 64) * 8, at % 64)
            }
          )
      }
    }

  /** The SV array literal of `xs`, wrapped. */
  def svArray(xs: Seq[String]): String =
    xs.grouped(16).map(_.mkString(", ")).mkString("'{\n    ", ",\n    ", "}")

  /** A pin bit of one instance. */
  case class PinBit(inst: String, macroName: String, port: String, bit: Int) {
    def label: String = s"$inst.$port[$bit]"
  }

  /** Complement pins, by macro, each with its pair. Nothing needs a pair apart,
    * so both paths drive the `_b` from its pair, and one register bit moving
    * exactly the two counts as each one's own.
    */
  val complements: Map[(String, String), String] = {
    val dcc = Seq(
      "cap_sel_b" -> "cap_sel",
      "sense_en_b" -> "sense_en",
      "cmp_swap_b" -> "cmp_swap"
    )
    (Seq(
      "TX_EDIT4_DCC",
      "RX_EDIT_DCC",
      "RX_CKP",
      "RX_with_psij_tracker_top"
    ).flatMap(m => dcc.map { case (b, a) => (m, b) -> a }) ++ Seq(
      ("pll8g_top", "Dcoarseb") -> "Dcoarse",
      ("psij_pll_top", "Dcoarseb") -> "Dcoarse",
      (
        "main_clk_sel_core",
        "TxClkQDiv2PhaseS2DSel_B"
      ) -> "TxClkQDiv2PhaseS2DSel",
      (
        "main_clk_sel_core",
        "TxClkQDiv4PhaseS2DSel_B"
      ) -> "TxClkQDiv4PhaseS2DSel"
    )).toMap
  }

  /** `p`'s pair, if it is half of a complement pair. */
  def pairOf(p: PinBit): Option[PinBit] =
    complements
      .get((p.macroName, p.port))
      .orElse(complements.collectFirst {
        case ((m, b), a) if m == p.macroName && a == p.port => b
      })
      .map(q => p.copy(port = q))

  case class Result(
      pins: Seq[PinBit],
      movedBy: Map[PinBit, Seq[Int]],
      moves: IndexedSeq[Set[PinBit]],
      notRestored: IndexedSeq[Set[PinBit]],
      // Complement pin bits that read equal to their pair at some point
      apart: Set[PinBit]
  ) {
    def isPrivate(p: PinBit): Boolean =
      movedBy
        .getOrElse(p, Nil)
        .exists(i =>
          moves(i) == Set(p) || pairOf(p).exists(q => moves(i) == Set(p, q))
        )
    def stuck: Seq[PinBit] = pins.filter(p => movedBy.getOrElse(p, Nil).isEmpty)
    def shared: Seq[PinBit] =
      pins.filter(p => movedBy.getOrElse(p, Nil).nonEmpty && !isPrivate(p))
  }

  /** Credits each flipped register bit with the pin bits that moved while it
    * was flipped. Instances inside another monitored instance (a model built
    * from another macro's model) are left out: their pins are the outer
    * instance's.
    */
  def analyze(log: os.Path, ports: Map[String, Seq[Port]], n: Int): Result = {
    val mon = """cpmon (\d+) (\S+) (\S+) (\S+) (\S+)""".r.unanchored
    val flip = """cpflip (\d+) (\d+) (set|restore)""".r.unanchored
    val end = """cpend (\d+)""".r.unanchored
    val timeline = scala.collection.mutable
      .Map[(String, String, String), scala.collection.mutable.ArrayBuffer[
        (Long, Option[BigInt])
      ]]()
    val setAt = Array.fill(n)(-1L)
    val restoreAt = Array.fill(n)(-1L)
    var endAt = Long.MaxValue
    for (l <- os.read.lines(log)) l match {
      case mon(t, m, path, port, v) =>
        val inst = path.stripSuffix(".cpmon")
        val value =
          if (v.exists(c => "xXzZ".contains(c))) None
          else Some(BigInt(v, 16))
        timeline
          .getOrElseUpdate(
            (inst, m, port),
            scala.collection.mutable.ArrayBuffer()
          )
          .append((t.toLong, value))
      case flip(t, i, "set")     => setAt(i.toInt) = t.toLong
      case flip(t, i, "restore") => restoreAt(i.toInt) = t.toLong
      case end(t)                => endAt = t.toLong
      case _                     =>
    }
    assert(setAt.forall(_ >= 0), "the run ended before every flip")
    val insts = timeline.keys.map(_._1).toSet
    val outer =
      insts.filter(i => !insts.exists(o => o != i && i.startsWith(o + ".")))
    def at(tl: Seq[(Long, Option[BigInt])], t: Long): Option[BigInt] =
      tl.takeWhile(_._1 <= t).lastOption.flatMap(_._2)
    val pins = for {
      ((inst, m, port), _) <- timeline.toSeq.sortBy(_._1)
      if outer(inst)
      w = ports(m).find(_.name == port).get.width
      b <- 0 until w
    } yield PinBit(inst, m, port, b)
    val moves = Array.fill(n)(Set.empty[PinBit])
    val notRestored = Array.fill(n)(Set.empty[PinBit])
    for (((inst, m, port), tl) <- timeline if outer(inst)) {
      val w = ports(m).find(_.name == port).get.width
      for (i <- 0 until n) {
        val next = if (i + 1 < n) setAt(i + 1) else endAt
        val before = at(tl.toSeq, setAt(i))
        val during = at(tl.toSeq, restoreAt(i))
        val after = at(tl.toSeq, next)
        def bits(a: Option[BigInt], b: Option[BigInt]): Seq[Int] =
          (a, b) match {
            case (Some(x), Some(y)) =>
              (0 until w).filter(k => (x ^ y).testBit(k))
            case (None, None) => Nil
            case _            => 0 until w
          }
        val moved = bits(before, during).map(PinBit(inst, m, port, _))
        if (moved.nonEmpty) moves(i) = moves(i) ++ moved
        val stayed = bits(before, after).map(PinBit(inst, m, port, _))
        if (stayed.nonEmpty) notRestored(i) = notRestored(i) ++ stayed
      }
    }
    val movedBy = (0 until n)
      .flatMap(i => moves(i).toSeq.map(_ -> i))
      .groupMap(_._1)(_._2)
    // Every complement against its pair, before and during each flip
    val apart = (for {
      ((inst, m, port), tl) <- timeline.toSeq
      if outer(inst)
      pair <- complements.get((m, port)).toSeq
      ptl <- timeline.get((inst, m, pair)).toSeq
      w = ports(m).find(_.name == port).get.width
      i <- 0 until n
      t <- Seq(setAt(i), restoreAt(i))
      (Some(b), Some(a)) <- Seq((at(tl.toSeq, t), at(ptl.toSeq, t)))
      k <- 0 until w
      if b.testBit(k) == a.testBit(k)
    } yield PinBit(inst, m, port, k)).toSet
    Result(pins, movedBy, moves.toIndexedSeq, notRestored.toIndexedSeq, apart)
  }

  /** Every blackbox the UCIe block instantiates, by module name, read off its
    * elaborated circuit. The link has the PSIJ macros, as the test's does, so
    * theirs are checked too.
    */
  def designBlackboxes: Set[String] = {
    implicit val p: Parameters = Parameters.empty
    val chirrtl = ChiselStage.emitCHIRRTL(
      LazyModule(
        new RTLHarness(
          new UcieTL(
            params,
            Seq(AddressSet(0x0, 0xffffL)),
            32,
            32
          )
        )
      ).module
    )
    "defname = (\\w+)".r.findAllMatchIn(chirrtl).map(_.group(1)).toSet
  }
}

/** Flips every bit in `flips`, one at a time, through the real register path,
  * and puts it back, with a marker before each write for the monitors' log.
  */
class ControlPinTestDriver(
    flips: Seq[ControlPins.Flip],
    monitors: String,
    raw: Boolean
) extends SVTestDriver {
  override def timeoutCycles: Int = 4000000
  override def dumpWaves: Boolean = false
  private val probe = ControlPins.flips
    .find(f => f.field == "rxctl_0_vref" && f.bit == 0)
  setInline("ControlPinMonitors.sv", monitors)
  setStimulus(
    "ControlPinTestDriver",
    s"""
begin : control_pins
  localparam int N = ${flips.length};
  longint unsigned addr[N] = ${ControlPins.svArray(
        flips.map(f => s"64'h${f.addr.toString(16)}")
      )};
  int wbit[N] = ${ControlPins.svArray(flips.map(_.wordBit.toString))};
  reg [63:0] w;

  // The flip list's addresses are register offsets, as the header's are
  if (64'h${probe.get.addr.toString(16)} != `RXCTL + `RXCTL_VREF_OFS)
    $$fatal(1, "the flip list's register offsets don't match the header's");

  setup_ucie();
  // Every clock output straight from its register: no apply, no rate table
  `WRITE_UCIE(regDrv, `CLK_MANUAL_EN, 64'h1);
  // The ZQ macro driven from its manual registers, not the controller's search
  `WRITE_UCIE(regDrv, `ZQ_MANUAL_EN, 64'h1);
${
        if (raw)
          ControlPins.rawSelects
            .map { case (a, w) =>
              s"  `WRITE_UCIE(regDrv, 64'h${a
                  .toString(16)}, 64'h${((BigInt(1) << w) - 1).toString(16)});"
            }
            .mkString("  // Every raw override on\n", "\n", "")
        else "  // Every raw override off: the decoded pins"
      }
  #100000;
  $$display("cpstart %0t", $$time);
  for (int i = 0; i < N; i++) begin
    `READ_UCIE(regDrv, addr[i], w);
    $$display("cpflip %0t %0d set", $$time, i);
    `WRITE_UCIE(regDrv, addr[i], w ^ (64'h1 << wbit[i]));
    #50000;
    $$display("cpflip %0t %0d restore", $$time, i);
    `WRITE_UCIE(regDrv, addr[i], w);
    #50000;
  end
  $$display("cpend %0t", $$time);
  $$display("TEST PASSED");
end
""".trim
  )
}

class ControlPinSpec extends AnyFunSpec {
  import ControlPins._

  /** Runs the flips with every raw override on (`raw`) or off, and writes the
    * map and a per-pin summary into the run's directory.
    */
  def run(raw: Boolean): (Result, Seq[Flip], os.Path) = {
    implicit val p = Parameters.empty
    val unknown = designBlackboxes -- macros.map(_.name) -- notAnalog.keys
    assert(unknown.isEmpty, s"blackboxes not in ControlPins.macros: $unknown")
    val ports = macros.map(m => m -> controls(m))
    val portsByName = ports.map { case (m, ps) => m.name -> ps }.toMap
    val fl = flips
    println(
      s"control pins: ${ports.map(_._2.map(_.width).sum).sum} bits over " +
        s"${ports.count(_._2.nonEmpty)} macro types; ${fl.length} register bits to flip in " +
        s"${fl.map(_.field).distinct.length} fields"
    )

    val workDir =
      Utils.buildRoot / (if (raw) "ControlPins_raw" else "ControlPins_decoded")
    val probe = workDir / "probe.tcl"
    os.makeDir.all(workDir)
    os.write.over(probe, s"run ${fl.length * 200 + 2000}ns\n")
    Utils.simulate(
      new SimTop(
        new ControlPinTestDriver(fl, monitorSv(ports), raw),
        psij = true
      ),
      // The sweep passes through settings the macros' models reject; they
      // report them instead of stopping
      Utils.writeXrunSimScriptWith(probe, Seq("UCIE_PIN_SWEEP")),
      workDir
    )
    val r = analyze(
      // This run's log: `xrun.out` keeps every run's output
      workDir / "sim" / "xrun.log",
      portsByName,
      fl.length
    )

    // The map, both ways, for bring-up and for review
    os.write.over(
      workDir / "register_to_pins.csv",
      "register_bit,pins\n" + fl.indices
        .map(i =>
          s"${fl(i).label},${r.moves(i).toSeq.map(_.label).sorted.mkString(" ")}"
        )
        .mkString("\n") + "\n"
    )
    os.write.over(
      workDir / "pin_control.csv",
      "macro,instance,pin,status,register_bits\n" + r.pins
        .map { pb =>
          val by = r.movedBy.getOrElse(pb, Nil)
          val status =
            if (by.isEmpty) "stuck"
            else if (r.isPrivate(pb)) "own bit"
            else "shared"
          s"${pb.macroName},${pb.inst},${pb.port}[${pb.bit}],$status,${by.map(fl(_).label).mkString(" ")}"
        }
        .mkString("\n") + "\n"
    )

    // Per macro and pin: how many instance bits have their own register bit
    val summary = r.pins
      .groupBy(pb => (pb.macroName, pb.port))
      .toSeq
      .sortBy(_._1)
      .map { case ((m, port), pbs) =>
        val own = pbs.count(r.isPrivate)
        val stuck = pbs.count(pb => r.movedBy.getOrElse(pb, Nil).isEmpty)
        val example = pbs
          .find(pb => !r.isPrivate(pb))
          .map { pb =>
            val by = r.movedBy.getOrElse(pb, Nil)
            if (by.isEmpty) s"e.g. ${pb.label}: nothing moves it"
            else
              s"e.g. ${pb.label}: moved by ${fl(by.head).label}, which moves ${r.moves(by.head).size} pin bits"
          }
          .getOrElse("")
        f"$m%-22s $port%-24s ${pbs.length}%5d bits ${own}%5d own ${pbs.length - own - stuck}%5d shared $stuck%5d stuck  $example"
      }
    os.write.over(workDir / "summary.txt", summary.mkString("\n") + "\n")
    summary.foreach(println)
    fl.indices.filter(i => r.notRestored(i).nonEmpty).take(10).foreach { i =>
      println(
        s"not put back after ${fl(i).label}: ${r.notRestored(i).take(4).map(_.label).mkString(", ")}"
      )
    }
    (r, fl, workDir)
  }

  describe("Analog macro control pins") {
    it(
      "should map each analog control register bit to the macro pins it moves through the decoded paths, using Xcelium"
    ) {
      // A map for bring-up, not a check: with the overrides off, the
      // decoded paths narrow what some pins can be, as `UcieAnalogRegs` says
      val (r, _, _) = run(raw = false)
      assert(r.pins.nonEmpty && r.moves.exists(_.nonEmpty))
    }

    it(
      "should give every control pin bit of every analog macro a register bit of its own with the raw overrides on, using Xcelium"
    ) {
      val (r, _, workDir) = run(raw = true)
      assert(
        r.stuck.isEmpty && r.shared.isEmpty,
        s"${r.stuck.length} control pin bits no register moves, ${r.shared.length} with no register bit of their own: see ${workDir / "summary.txt"}"
      )
      assert(
        r.apart.isEmpty,
        s"${r.apart.size} complement pin bits read equal to their pair, e.g. ${r.apart.take(3).map(_.label).mkString(", ")}"
      )
    }
  }
}

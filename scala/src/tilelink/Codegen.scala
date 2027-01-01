package edu.berkeley.cs.uciedigital.tilelink

import scala.collection.mutable

import freechips.rocketchip.regmapper.RegField
import freechips.rocketchip.diplomacy.AddressSet
import org.chipsalliance.cde.config.Parameters
import chisel3._
import chisel3.experimental.BundleLiterals._
import org.chipsalliance.diplomacy.lazymodule._
import chisel3.stage.DesignAnnotation
import edu.berkeley.cs.chippy.{
  TLTesterParams,
  TLTester,
  TLTesterIO,
  TLTesterReq,
  TLTesterResp,
  TLRequestDescriptor
}
import freechips.rocketchip.prci.{ClockSourceNode, ClockSourceParameters}

import edu.berkeley.cs.uciedigital.phytest.{
  BandMode,
  CaptureMode,
  PhyTest,
  RxStartMode,
  TestTarget,
  TxTestMode,
  DataMode,
  TxTestState
}
import edu.berkeley.cs.uciedigital.phy.macros.{
  Dcc,
  DccCtlIO,
  DccMode,
  DccStatusIO,
  RxDataLane,
  TxLane,
  TxLaneCtlIO,
  ZqCal
}
import edu.berkeley.cs.uciedigital.phy.Phy
import edu.berkeley.cs.uciedigital.phy.macros.clocking.{
  ClockingTile,
  PsijRefDiv
}
import edu.berkeley.cs.uciedigital.common.LTSMState
import edu.berkeley.cs.uciedigital.config.LogicalPhyTopParams
import edu.berkeley.cs.uciedigital.logphy.{
  LogPhyTrainerParams,
  MainbandClockWaveform,
  PatternDefs
}

/** Backend code formatter used by `Codegen`. Each method emits a snippet in the
  * target language (SystemVerilog, C, etc.). Each implementation does its own
  * language setup. For example, `CFormatter` adds an implicit `base` parameter
  * to every function so register writes can compute absolute addresses.
  */
trait Formatter {
  def formatFn(name: String, body: String, args: Seq[Arg] = Seq.empty): String

  /** A function of its arguments alone (no register access, so no `base` in C)
    * returning the 64-bit value `body` leaves in `result`, which `body`
    * declares. Called as an expression.
    */
  def formatPureFn(
      name: String,
      body: String,
      args: Seq[Arg],
      result: String
  ): String
  def formatFnCall(name: String, args: Seq[String] = Seq.empty): String
  def formatForLoop(loopVar: String, length: Int, body: String): String
  def formatWhileLoop(condition: String, body: String): String
  def formatIfStmt(condition: String, body: String): String

  /** `body` in a scope of its own, so it can declare a local partway through a
    * function: SystemVerilog only takes declarations at the top of a block.
    */
  def formatBlock(body: String): String
  def formatPrintStmt(msg: String): String

  /** Prints `msg` and then each of `values` (64-bit expressions) in decimal,
    * space separated, on one line. Measurement helpers report through it, so
    * software on silicon and a testbench log print the same line.
    */
  def formatPrintValues(msg: String, values: Seq[String]): String

  /** Declares a 64-bit variable. SystemVerilog takes declarations only at the
    * start of a block, so open one with `formatBlock` and declare first.
    */
  def formatDeclare(name: String): String
  def formatAssign(name: String, value: String): String

  /** Sets a function's output argument (`Datatype.LongOut`). */
  def formatAssignOut(name: String, value: String): String

  /** A variable passed as a called function's output argument. */
  def formatOutArg(name: String): String
  def breakStmt(): String
  def formatWaitCycles(n: Int): String
  def formatBool(bool: Boolean): String
  def formatConstantRef(name: String): String
  def formatWrite(drv: String, addr: String, value: String): String
  def formatWriteReg(drv: String, addr: String, value: String): String
  def formatRead(
      drv: String,
      outputName: String,
      addr: String,
      declareVar: Boolean = true
  ): String
  def formatReadReg(
      drv: String,
      outputName: String,
      addr: String,
      declareVar: Boolean = true
  ): String
  def formatAssertEq(
      drv: String,
      addr: String,
      value: String,
      msg: Option[String] = None
  ): String
  def formatUcieAssertEq(
      drv: String,
      addr: String,
      value: String,
      msg: Option[String] = None
  ): String
  def formatLong(value: Long): String
  def formatDefine(name: String, value: String): String
}

sealed trait Datatype
object Datatype {
  case object Long extends Datatype

  /** A 64-bit result the function hands back: an SV `output`, a C pointer. */
  case object LongOut extends Datatype
}

case class Arg(name: String, datatype: Datatype)

class SystemVerilogFormatter extends Formatter {
  def getConstantName(name: String): String = {
    name
      // insert underscore between lowercase or number and uppercase
      .replaceAll("([a-z0-9])([A-Z])", "$1_$2")
      // insert underscore between consecutive uppercase letters followed by lowercase (for acronyms)
      .replaceAll("([A-Z]+)([A-Z][a-z])", "$1_$2")
      .toUpperCase
  }
  def formatFn(
      name: String,
      body: String,
      args: Seq[Arg] = Seq.empty
  ): String = {
    s"""task $name(${args
        .map {
          case Arg(name, datatype) => {
            val datatypeString = datatype match {
              case Datatype.Long    => "input [63:0]"
              case Datatype.LongOut => "output [63:0]"
            }
            s"$datatypeString $name"
          }
        }
        .mkString(", ")});
  begin
${Codegen.indent(body)}
  end
endtask
"""
  }
  def formatPureFn(
      name: String,
      body: String,
      args: Seq[Arg],
      result: String
  ): String =
    s"""function automatic [63:0] $name(${args
        .map { case Arg(n, Datatype.Long) => s"input [63:0] $n" }
        .mkString(", ")});
${Codegen.indent(body)}
  return $result;
endfunction
"""
  def formatFnCall(name: String, args: Seq[String] = Seq.empty): String = {
    s"$name(${args.mkString(", ")});\n"
  }
  def formatForLoop(loopVar: String, length: Int, body: String): String = {
    s"""for (int $loopVar = 0; $loopVar < $length; $loopVar++) begin
${Codegen.indent(body)}
end
"""
  }
  def formatWhileLoop(condition: String, body: String): String = {
    s"""while ($condition) begin
${Codegen.indent(body)}
end
"""
  }
  def formatIfStmt(condition: String, body: String): String = {
    s"""if ($condition) begin
${Codegen.indent(body)}
end
"""
  }
  def formatBlock(body: String): String = {
    s"""begin
${Codegen.indent(body)}
end
"""
  }
  def formatPrintStmt(msg: String): String = {
    s"$$display(\"${Codegen.escapeString(msg)}\");\n"
  }
  def formatPrintValues(msg: String, values: Seq[String]): String = {
    val fmt =
      (Codegen.escapeString(msg) +: values.map(_ => "%0d")).mkString(" ")
    s"$$display(\"$fmt\"${values.map(v => s", $v").mkString});\n"
  }
  def formatDeclare(name: String): String = s"reg [63:0] $name;\n"
  def formatAssign(name: String, value: String): String = s"$name = $value;\n"
  def formatAssignOut(name: String, value: String): String =
    formatAssign(name, value)
  def formatOutArg(name: String): String = name
  def breakStmt(): String = {
    "break;\n"
  }
  def formatWaitCycles(n: Int): String = {
    s"repeat($n) @(posedge digitalClock);\n"
  }
  def formatBool(bool: Boolean): String = {
    if (bool) { "1'b1" }
    else { "1'b0" }
  }
  def formatConstantRef(name: String): String = {
    s"`${getConstantName(name)}"
  }
  def formatWrite(drv: String, addr: String, value: String) = {
    s"`WRITE($drv, $addr, $value);\n"
  }
  def formatWriteReg(drv: String, addr: String, value: String) = {
    s"`WRITE_UCIE($drv, $addr, $value);\n"
  }
  def formatRead(
      drv: String,
      outputName: String,
      addr: String,
      declareVar: Boolean = true
  ): String = {
    val sb = new StringBuilder
    if (declareVar) {
      sb.append(s"reg [63:0] $outputName;\n")

    }
    sb.append(s"`READ($drv, $addr, $outputName);\n")
    sb.toString
  }
  def formatReadReg(
      drv: String,
      outputName: String,
      addr: String,
      declareVar: Boolean = true
  ): String = {
    val sb = new StringBuilder
    if (declareVar) {
      sb.append(s"reg [63:0] $outputName;\n")

    }
    sb.append(s"`READ_UCIE($drv, $addr, $outputName);\n")
    sb.toString
  }
  def formatAssertEq(
      drv: String,
      addr: String,
      value: String,
      msg: Option[String] = None
  ): String = {
    msg match {
      case Some(msg) =>
        f"`EXPECT_MSG($drv, $addr, $value, \"${Codegen.escapeString(msg)}\");\n"
      case None => f"`EXPECT($drv, $addr, $value);\n"
    }
  }
  def formatUcieAssertEq(
      drv: String,
      addr: String,
      value: String,
      msg: Option[String] = None
  ): String = {
    msg match {
      case Some(msg) =>
        f"`EXPECT_UCIE_MSG($drv, $addr, $value, \"${Codegen.escapeString(msg)}\");\n"
      case None => f"`EXPECT_UCIE($drv, $addr, $value);\n"
    }
  }
  def formatLong(value: Long): String = {
    f"64'h$value%X"
  }
  def formatDefine(name: String, value: String): String = {
    f"`define ${getConstantName(name)} $value\n"
  }
}

object Codegen {

  /** Returns `defines` unchanged, or fails if it defines a name twice. Two
    * fields can map to one name (in C, `rst` and `ucieRst` both become
    * `UCIE_RST`), and a compiler only warns about a redefined macro.
    */
  def requireUniqueDefines(defines: String): String = {
    val define = "^\\s*[#`]define\\s+(\\S+)".r
    val names = defines.linesIterator.flatMap { line =>
      define.findFirstMatchIn(line).map(_.group(1))
    }.toSeq
    val repeated = names.diff(names.distinct).distinct.sorted
    require(
      repeated.isEmpty,
      s"generated names defined more than once: ${repeated.mkString(", ")}"
    )
    defines
  }

  def indent(content: String, n: Int = 1): String = {
    content.split("\n").map(line => s"${"  " * n}$line").mkString("\n")
  }
  def escapeString(s: String): String =
    s.flatMap {
      case '\n'             => "\\n"
      case '\t'             => "\\t"
      case '\r'             => "\\r"
      case '\"'             => "\\\""
      case '\\'             => "\\\\"
      case c if c.isControl => f"\\u${c.toInt}%04x"
      case c                => c.toString
    }

  val defaultClkP: BigInt = BigInt(0x55555555L)
  val defaultClkN: BigInt = BigInt(0xaaaaaaaaL)
  val defaultValid: BigInt = BigInt(0x0f0f0f0fL)
  val defaultTrack: BigInt = BigInt(0x55555555L)

  // TX tile at full driver strength with the equalizer branch off and no added
  // clock delay, which is enough to get a lane transmitting during bring-up.
  val enableTxCtl: BigInt = TxLaneCtlIO.full.litValue

  // Every RX termination leg (`RES_ON`) on, for `setup_ucie`: about 42 ohm.
  // Which legs the channel wants is an analog question, which ZQ calibration
  // answers (`zq_apply`, about 50 ohm); this terminates, so an undriven line
  // reads 0 rather than floating.
  val rxTermination: BigInt = (BigInt(1) << RxDataLane.TerminationBits) - 1

  /** `VREF` for a terminated lane, which `set_rx_termination` writes with the
    * legs: the middle of the eye, about 0xC0. A higher code is a lower
    * threshold: the front end's DAC spans the core supply in 256 codes, counted
    * down from the top. Every leg on is about 42 ohm to VSS against the TX
    * driver's about 22 ohm at full strength (9 of 9 segments), so the bump
    * swings from VSS to about 2/3 of the driver's supply. After ZQ calibration,
    * typically near 6 of 9 segments (about 30 ohm) against about 50 ohm, it is
    * about 5/8. That supply is below the core supply, so either way the eye's
    * middle sits low on the DAC, near 0xC0.
    */
  val rxVrefTerminated: BigInt = BigInt(RxDataLane.VrefTerminated)

  /** `VREF` for an unterminated lane, the reset value: about 0xA8. The bump
    * swings from VSS to the TX driver's supply, below the core supply the DAC
    * spans, so the eye's middle is higher than the terminated one but still
    * below half the core supply: a code between 0xC0 and mid-scale.
    */
  val rxVrefUnterminated: BigInt = BigInt(RxDataLane.VrefUnterminated)

  /** Position of `name`'s lowest control bit in the packed `TxLaneCtlIO` word,
    * from `one`, which sets only that bit. Read off the Chisel type so a new
    * control bit cannot silently move it.
    */
  private def txCtlLsb(name: String, one: TxLaneCtlIO): BigInt = {
    val bit = one.litValue
    require(
      bit.bitCount == 1,
      s"one bit of `$name` should set exactly one bit of the word, got 0x${bit.toString(16)}"
    )
    BigInt(bit.lowestSetBit)
  }

  /** Bit position of `Dctrl` inside the packed `TxLaneCtlIO` word.
    *
    * A training sweep needs one control word per delay tap. With this position
    * it builds each word at run time from [[enableTxCtl]], with no constant per
    * tap.
    */
  val txCtlDelayLsb: BigInt =
    txCtlLsb("Dctrl", TxLaneCtlIO.raw(0, 0, 0, 0, 1))

  /** Every bit of `Dctrl` inside the packed `TxLaneCtlIO` word, so a delay can
    * be changed without touching the driver and equalizer fields around it.
    */
  val txCtlDelayMask: BigInt =
    ((BigInt(1) << TxLane.DelayTaps) - 1) << txCtlDelayLsb.toInt

  /** Positions of the driver's control bits in the packed `TxLaneCtlIO` word,
    * so software can set each segment on its own. All are active high except
    * `ENP_EQ`: a high impedance driver is all zeros with `ENP_EQ` all ones.
    */
  val txCtlEnpLsb: BigInt = txCtlLsb("ENP", TxLaneCtlIO.raw(1, 0, 0, 0, 0))
  val txCtlEnnLsb: BigInt = txCtlLsb("ENN", TxLaneCtlIO.raw(0, 1, 0, 0, 0))
  val txCtlEnpEqLsb: BigInt =
    txCtlLsb("ENP_EQ", TxLaneCtlIO.raw(0, 0, 1, 0, 0))
  val txCtlEnnEqLsb: BigInt =
    txCtlLsb("ENN_EQ", TxLaneCtlIO.raw(0, 0, 0, 1, 0))

  /** Every bit of `ENP` and of `ENN` in the packed `TxLaneCtlIO` word, so
    * `zq_apply` can set the driver's impedance and leave the rest.
    */
  val txCtlEnpMask: BigInt =
    ((BigInt(1) << TxLane.DriverSegments) - 1) << txCtlEnpLsb.toInt
  val txCtlEnnMask: BigInt =
    ((BigInt(1) << TxLane.DriverSegments) - 1) << txCtlEnnLsb.toInt

  /** Positions of the fields of `txDcc_N`/`rxDcc_N` and of their status, each
    * from a word with only that field's lowest bit set, so a new field cannot
    * silently move one.
    */
  private def dccCtlLsb(
      ovrCmpClk: Boolean = false,
      ovrCmpSwap: Boolean = false,
      ovrSenseEn: Boolean = false,
      rdacCodeIn: Int = 0,
      mode: Int = 0,
      band: Int = 0,
      codeIn: Int = 0
  ): BigInt =
    BigInt(
      (new DccCtlIO)
        .Lit(
          _.ovrCmpClk -> ovrCmpClk.B,
          _.ovrCmpSwap -> ovrCmpSwap.B,
          _.ovrSenseEn -> ovrSenseEn.B,
          _.rdacCodeIn -> rdacCodeIn.U,
          _.mode -> mode.U,
          _.band -> band.U,
          _.codeIn -> codeIn.S(8.W)
        )
        .litValue
        .lowestSetBit
    )
  private def dccStatusLsb(
      cmpDec: Boolean = false,
      cal: Boolean = false,
      track: Boolean = false,
      code: Int = 0
  ): BigInt =
    BigInt(
      (new DccStatusIO)
        .Lit(
          _.cmpDec -> cmpDec.B,
          _.calibrating -> cal.B,
          _.tracking -> track.B,
          _.code -> code.S(8.W)
        )
        .litValue
        .lowestSetBit
    )
  val dccCtlOvrCmpClkLsb: BigInt = dccCtlLsb(ovrCmpClk = true)
  val dccCtlOvrCmpSwapLsb: BigInt = dccCtlLsb(ovrCmpSwap = true)
  val dccCtlOvrSenseEnLsb: BigInt = dccCtlLsb(ovrSenseEn = true)
  val dccCtlRdacCodeInLsb: BigInt = dccCtlLsb(rdacCodeIn = 1)
  val dccCtlModeLsb: BigInt = dccCtlLsb(mode = 1)
  val dccCtlBandLsb: BigInt = dccCtlLsb(band = 1)
  val dccCtlCodeInLsb: BigInt = dccCtlLsb(codeIn = 1)

  /** `cmpBusy`, which the register block puts above the controller's status. */
  val dccStatusCmpBusyLsb: BigInt = BigInt((new DccStatusIO).getWidth)
  val dccStatusCmpDecLsb: BigInt = dccStatusLsb(cmpDec = true)
  val dccStatusCalibratingLsb: BigInt = dccStatusLsb(cal = true)
  val dccStatusTrackingLsb: BigInt = dccStatusLsb(track = true)
  val dccStatusCodeLsb: BigInt = dccStatusLsb(code = 1)

  /** The centred global delay on the quadrature clock in simulation, set with
    * [[digitalClkGateEdgeSel]]: the forwarded clock samples each UI half a UI
    * in, and the first edge after a park samples a burst's first UI. Tests set
    * both before gating the clock or handing the link to the UCIe controller;
    * on silicon, bring-up uses the code it trained.
    *
    * Sized for the reset clocking: main clock on the 8 GHz bypass pin, TX
    * division /1, so a 125 ps period and a 62.5 ps UI. The behavioral delay
    * line is 825 ps plus 1.6 ps per tap and inverts, which adds half a period,
    * so at 34 taps TxClkQ trails TxClk by 66.8 ps, modulo the period. With the
    * edge select, each forwarded clock edge then leaves 58.2 ps ahead of its
    * UI. The P clock lane's `RX_CKP` passes the clock on 19 ps after its bump,
    * and the RX tile clocks its samplers 70 ps after its clock pin (its delay
    * line at 0 taps, then its clock buffers), so the edge samples the UI 31 ps
    * in, as `ControllerTwoDieSpec`'s data check measures. A part brought up at
    * a different rate needs its own value.
    *
    * The lag is only 4.3 ps over half a period, below which the edge select no
    * longer makes the clock lead. At 30 taps, or with a TX clock period 1 ps
    * longer, the clock trails each burst by the lag instead, and under the UCIe
    * controller every MBINIT burst loses its first two UI and REPAIRMB fails at
    * most RX word boundaries (`ControllerResetClockingSpec`).
    *
    * A value for the behavioral model only. On silicon the line's fixed delay
    * moves the lag anywhere in the period, so bring-up finds the taps and edge
    * select with the gated-clock check (`gate_check_*`, `gate_check_pick`;
    * bring-up guide, step 11). `GatedClockAlignSpec` does so with the fixed
    * delay moved.
    */
  val digitalGlobalDelayTaps: Int = 34

  /** `clkGateEdgeSel` for [[digitalGlobalDelayTaps]]. With TxClkQ over half a
    * period behind TxClk, 1 starts each TxClkQ pulse with the TxClk pulse after
    * it rather than the one before. At 0 the forwarded clock trails the data by
    * 86 ps, and the first edge after a park samples a burst's third UI. The
    * behavioral gate has no races, so the bring-up guide's rule for picking
    * this on silicon (section 1.2) does not apply here. A model value too: on
    * silicon the gated-clock check picks it with the taps.
    */
  val digitalClkGateEdgeSel: Int = 1

  /** Seed for both ends of a training run's LFSRs.
    *
    * Any nonzero value works. The RX scores what it receives against its own
    * LFSR run from the same seed, so the two ends only have to agree.
    */
  val trainLfsrSeed: BigInt = PhyTest.DefaultLfsrSeed

  /** Data lanes a training run sweeps: all of them.
    *
    * Each lane has its own delay and reference codes and its own bit error
    * counter, so one sweep trains every lane. Each point programs every lane to
    * the same code and reads one result per lane. Each lane then keeps the code
    * with its best score. The clock tree gives each lane a different arrival
    * time, so the lanes' best codes can differ.
    */
  def trainDataLanes(numLanes: Int): Int = numLanes

  /** The valid lane, swept with the data lanes.
    *
    * The receiver frames every lane's comparison on the edge it sees on valid.
    * A valid code off by a UI therefore shifts the framing of every lane, not
    * just one. `rxBitErrorsEarly` and `rxBitErrorsLate` score the same capture
    * framed one UI either side. Scoring all three lets a sweep tell "this
    * lane's data is wrong" from "the whole capture was framed a UI late", which
    * is recoverable.
    */
  def trainValidLane(numLanes: Int): Int = PhyTest.validLane(numLanes)

  /** Lanes a training run scores: the data lanes, then valid. Track and the
    * forwarded-clock lanes keep their `setup_ucie` settings. The mainband reads
    * nothing on track, and moving a clock lane's codes removes the sampling
    * clock from every lane at once.
    */
  def trainScoreLanes(numLanes: Int): Int = trainDataLanes(numLanes) + 1

  /** Where each field sits in a rate table entry.
    *
    * Chisel packs a bundle's first field into the most significant bits, so
    * these follow `ClkRateCfgIO`'s declaration order from the top: the RX
    * termination code, the TX quadrature coarse phase, the global delay tap
    * count, the TX gate edge select, the UCIe main clock select, TX division,
    * then the PLL8 and PLL12 enables in the two low bits. The X2 multiplier has
    * no enable: it runs whenever PLL8 does.
    */
  val rateCfgTxClkDivLsb: Int = 2
  val rateCfgMainClkSelLsb: Int =
    rateCfgTxClkDivLsb + ClockingTile.txClkDivWidth
  val rateCfgClkGateEdgeSelLsb: Int =
    rateCfgMainClkSelLsb + ClockingTile.mainClkSelWidth
  val rateCfgDelayTapsLsb: Int = rateCfgClkGateEdgeSelLsb + 1
  val rateCfgTxClkPhaseLsb: Int =
    rateCfgDelayTapsLsb + UcieClkRegs.delayTapsWidth

  /** Where an entry's RX termination code sits, read off the Chisel type: the
    * position of its lowest bit in an entry holding only that bit.
    */
  val rateCfgRxTermCodeLsb: Int =
    (new ClkRateCfgIO)
      .Lit(
        _.rxTermCode -> 1.U,
        _.txClkPhase -> 0.U,
        _.delayTaps -> 0.U,
        _.clkGateEdgeSel -> false.B,
        _.mainClkSel -> 0.U,
        _.txClkDiv -> 0.U,
        _.pll8En -> false.B,
        _.pll12En -> false.B
      )
      .litValue
      .lowestSetBit
  require(
    rateCfgRxTermCodeLsb ==
      rateCfgTxClkPhaseLsb + ClockingTile.txClkPhaseWidth,
    "the rate table's termination code must sit above every other field, so " +
      "they keep their positions"
  )

  /** Every bit of an entry's RX termination code. */
  val rateCfgRxTermCodeMask: BigInt =
    ((BigInt(1) << RxDataLane.TerminationBits) - 1) << rateCfgRxTermCodeLsb

  /** Where an entry's PLL8 and PLL12 enables sit (`pll_lock_ungate` reads
    * them).
    */
  val rateCfgPll8EnLsb: Int = 1
  val rateCfgPll12EnLsb: Int = 0
  require(
    Seq(rateCfgPll8EnLsb -> true, rateCfgPll12EnLsb -> false).forall {
      case (lsb, pll8) =>
        (new ClkRateCfgIO)
          .Lit(
            _.rxTermCode -> 0.U,
            _.txClkPhase -> 0.U,
            _.delayTaps -> 0.U,
            _.clkGateEdgeSel -> false.B,
            _.mainClkSel -> 0.U,
            _.txClkDiv -> 0.U,
            _.pll8En -> pll8.B,
            _.pll12En -> (!pll8).B
          )
          .litValue == (BigInt(1) << lsb)
    },
    "the rate table's PLL enables have moved"
  )

  /** Where each field sits in `repairClkPhase` (`RepairClkPhaseIO`, packed most
    * significant first): the edge select in bit 0, then the delay taps, the
    * coarse phase and the enable.
    */
  val repairClkPhaseDelayTapsLsb: Int = 1
  val repairClkPhaseTxClkPhaseLsb: Int =
    repairClkPhaseDelayTapsLsb + UcieClkRegs.delayTapsWidth
  val repairClkPhaseEnLsb: Int =
    repairClkPhaseTxClkPhaseLsb + ClockingTile.txClkPhaseWidth

  /** Fine steps within one coarse phase position, and taps between them.
    *
    * A coarse position is half a main clock period (62.5 ps at 8 GHz). The
    * global delay line covers it in 64 taps of 1 ps. Four steps of 16 taps give
    * 16 ps resolution: coarse against a UI, but enough to see an eye open and
    * close, and cheap enough to repeat at every rate.
    */
  val trainEyeFinePoints: Int = 4
  val trainEyeFineStep: Int = 16

  /** TX division codes an eye sweep visits: /1, /2 and /4, every ratio the TX
    * divider has.
    *
    * Off an 8 GHz main clock those are 16, 8 and 4 GT/s.
    */
  val trainEyeDivs: Int = 3

  /** Points in the coarse sweep, and taps between them, on the global delay
    * line.
    *
    * The global line delays the quadrature clock. The forwarded clock lanes
    * send that clock and the far side samples with it, so the line moves the
    * sampling point of every lane at once. Its 64 taps span more than a UI at
    * 16 GT/s, so a full sweep sees a whole eye. A 4-tap step gives 16 points a
    * few ps apart, fine against an eye tens of ps wide.
    */
  val trainGlobalCodes: Int = 16
  val trainGlobalStep: Int = 4

  /** Points in the per-lane trim sweep, and taps between them, on a lane's own
    * delay line.
    *
    * Each line is 32 taps of `DCDL_DELAY_STEP`, a fraction of a UI in total.
    * That covers the lane-to-lane spread from the clock tree, but by design
    * cannot move a lane across a UI; the global line does that. A 2-tap step
    * covers the range in 16 points.
    */
  val trainLocalCodes: Int = 16
  val trainLocalStep: Int = 2

  /** Front-end DAC codes to sweep: `trainVrefCodes` steps of `trainVrefStep`
    * down `rxctl_<lane>_vref` from `trainVrefTop`, its top code, over its whole
    * range. A higher code is a lower threshold, so the first step, the top
    * code, slices just under VSS and each later one a step higher. Terminated,
    * the clean codes then end inside the sweep at both rails, so their middle
    * is the eye's. Unterminated, on the tile, whose front end's highest
    * threshold (which the low codes all give) sits just under the top of the
    * swing, the run may reach the sweep's last step; the models' ladders are
    * linear to code 0, and there it ends inside the sweep.
    */
  val trainVrefCodes: Int = 16
  val trainVrefStep: Int = 16
  val trainVrefTop: Int = (1 << RxDataLane.VrefBits) - 1

  /** `screen_class` results (bring-up guide, step 8). */
  val screenClean: Int = 0
  val screenSlipped: Int = 1
  val screenMisstart: Int = 2
  val screenBroken: Int = 3
  val screenMargin: Int = 4

  /** Packets per point of a training sweep. Long enough that a sampling point
    * that has slipped a UI shows up as errors on about half the bits, short
    * enough that a sweep is not the whole simulation.
    */
  val trainPackets: Int = 16

  /** How far below the nominal count a re-framed error count must fall for the
    * capture to count as a slipped UI rather than broken data.
    *
    * A slipped lane usually samples near the edge it slipped across, so it also
    * has truly corrupted bits and the right framing does not reach zero. One
    * tap either side of the boundary, it measured about a tenth of the nominal
    * count, against about half for a wrong framing. Four separates the two with
    * margin.
    */
  val trainSlipRatio: Int = 4

  /** Most reads of the packet count by `run_lfsr`. It returns once every packet
    * is in, or once the count has stopped for `packetStallReads` reads after it
    * started to climb. So this bound only ends a run that receives nothing, as
    * at every code outside the eye. Same as the testbenches'
    * `wait_for_packets`.
    */
  val trainPollTries: Int = 1024

  /** Reads the packet count may stay unchanged, after packets start arriving,
    * before `run_lfsr` decides the receiver has stopped. Unlike a fixed total
    * of reads, this works at every rate: a burst at /4 takes four times as long
    * as at /1.
    */
  val packetStallReads: Int = 32

  /** Reads `setup_ucie_digital*` wait for the link to come up: a few seconds on
    * a core, less than the retries last (`trainingRetries`).
    */
  val linkUpPollTries: Int = 1 << 24

  /** Training retries `setup_ucie_digital*` allow (`ucieRetryTrainingAmt`), the
    * register's most. Out of reset it allows none, so a die whose SBINIT times
    * out before its partner starts ends in a fatal TRAINERROR, where it ignores
    * the partner's SBINIT pattern, and the partner then fails the same way.
    * Each retry is the 4 ms RESET and an 8 ms SBINIT, so this lets the two dies
    * start some 12 s apart.
    */
  val trainingRetries: Long =
    (1L << LogicalPhyTopParams.retryW) - 1

  /** Reads of `zqCalDone` `zq_calibrate` makes before giving up. A calibration
    * is at most about 170 decisions of 79 controller cycles, some 13,500 chip
    * clock cycles, and each read takes at least one, so this covers it however
    * fast the reads are.
    */
  val zqPollTries: Int = 1 << 16

  /** Register reads `zq_calibrate_manual` waits between changing the macro's
    * inputs and strobing its comparators. C has no timer, and each read takes
    * at least a chip clock cycle, so this is at least the controller's own
    * settle time (`ZqCal.SettleCycles`, 150 ns at 500 MHz) with a third more as
    * margin. Like the controller, it relies on a chip clock of 500 MHz or
    * slower.
    */
  val zqSettleReads: Int = ZqCal.SettleCycles + 25

  /** Register reads for the controller's synchronizers, which pass `start` and
    * the comparators' outputs on three chip clock cycles after they change.
    */
  val zqSyncReads: Int = 4

  /** Comparator decisions one pass of `zq_calibrate_manual`'s search can take:
    * every termination code once, then one past the end.
    */
  val zqMaxDecisions: Int = (1 << ZqCal.TermBits) + 1

  /** `zq_bad_steps`: the least termination code and the fewest driver segments
    * a calibration with the resistor fitted can give. A pad with nothing on it
    * floats, and if it floats above the references every search can end one
    * code above 0 with no step saturated. A fitted resistor puts each code near
    * the top of its range: in the model (`ZQ_CAL.v`) these edges pass units
    * down to about 60% (termination) and 40% (driver) of its resistance.
    */
  val zqMinTermCode: Int = 1 << (ZqCal.TermBits - 1)
  val zqMinSegments: Int = 3

  /** `pll_lock_ungate`: reads of each PLL's loop code per window, windows a
    * code must hold still for, windows before it gives up, the most a locked
    * loop's integer code may move over those windows, and the code's top rail
    * (its bottom is 0): the loop clamps its integer code to 0..143, though the
    * register is 8 bits wide. A locked loop's code dithers over about 5 (PLL8
    * at 8 GHz; PLL12 at 12 GHz with the model's phase noise on). Settling,
    * PLL12's code swings 10 to 20 codes with a period of about 8 us, for up to
    * about 55 us in the model, and passes a short run near each turn. So the
    * run has to outlast a swing at the quickest reads: 4 ns a read in the
    * two-die bench, where 48 windows of 32 reads were about 6 us (16 let PLL12
    * through mid-swing). Each sample takes at least two reads (`pllCodeReads`),
    * so the run is at least twice that. On a core at about 80 ns a read it is
    * at least 250 us.
    */
  val pllLockSamples: Int = 16
  val pllLockStableWindows: Int = 48
  val pllLockWindows: Int = 128
  val pllLockDitherCodes: Int = 8
  val pllCodeIntMax: Int = 143

  /** Reads `pll_lock_ungate` makes of a PLL's loop code for two in a row to
    * agree; a sample with no two in a row the same is dropped. The code's bits
    * cross to the register clock one by one, and the code changes every
    * reference cycle as the loop's phase detector flips, so a single read can
    * mix the bits of two codes into a third, far off. Two reads agree on a torn
    * value only if both tear the same way.
    */
  val pllCodeReads: Int = 16

  /** `pll_code_state` results: a loop code that held within the dither and
    * moved, one still moving, one held at its bottom or top rail (a PLL whose
    * target is out of its range), and one that held a single code off both
    * rails. A loop that runs always moves: each flip of its phase detector
    * steps the code by twice the proportional gain (`pll*Kp`, a code is 4096),
    * at least one code at the reset gains. One that holds a single code is not
    * running: no reference clock, or the PLL is off or open loop.
    */
  val pllStateLocked: Int = 0
  val pllStateMoving: Int = 1
  val pllStateRailedLow: Int = 2
  val pllStateRailedHigh: Int = 3
  val pllStateStill: Int = 4

  /** Reads of `clkCfgBusy` after `pll_lock_ungate` within which an apply it
    * released ends (its divider reset and gate dwells are a few tens of chip
    * clock cycles).
    */
  val pllUngateSettleReads: Int = 64

  /** Calls of `pll_lock_ungate` `set_main_clk_locked` and `abandon_rate_change`
    * make before they give up.
    */
  val pllLockRetries: Int = 16

  /** Reads of `clkCfgBusy` an apply is given to finish. Has to cover the ungate
    * wait, which is a PLL wake-up rather than a handful of cycles.
    */
  val applyPollTries: Int = 1 << 16

  /** `psij_bring_up`: the code it holds the loop open at, mid-range, and the
    * reference divider's phases it looks at before it gives up: all of them,
    * each half an RX clock period after the one before. Every 16 in a row span
    * the 8 RX clock periods between the replica's divided clock's edges, so one
    * of any 16 has an edge in reach when the reference line is longer than half
    * an RX clock period.
    */
  val psijMidCode: Int = 16
  val psijRefPhases: Int = PsijRefDiv.phases

  /** Reads `psij_read_code` makes for two in a row to agree. Its five bits
    * cross to the register clock one by one, so a read during a change can mix
    * two codes; a locked loop dithers by a code.
    */
  val psijCodeReads: Int = 16

  /** Chip clock cycles `psij_bring_up` waits after moving the reference delay,
    * after stepping the reference divider's phase and after closing the loop,
    * in a testbench. A phase step settles in about three periods of the
    * divider's output (two to synchronize, one to swallow an RX clock pulse),
    * about 50 RX clock periods; 64 cycles of a 500 MHz chip clock cover that
    * and a detector update down to a 1 GHz RX clock. C waits on its reads
    * alone: after a phase step, `Codegen.psijPhaseSettleReads` reads of
    * `psijTrackerEarly`, thrown away, before the look's own.
    */
  val psijSettleCycles: Int = 16
  val psijPhaseSettleCycles: Int = 64
  val psijLockCycles: Int = 256

  /** Reads `psij_bring_up` throws away after each phase step, so that C, which
    * does not wait, gives the step time to settle: about 70 RX clock periods
    * with the detector's next update and its synchronizer, 35 ns at 4 GT/s.
    * Eight register reads take longer than that on any path to the registers.
    */
  val psijPhaseSettleReads: Int = 8

  /** Words the RX must have handled after a datapath reset before transmission
    * starts.
    *
    * A fixed delay does not fit. `rxDatapathRst` is released through a
    * synchronizer on the RX divided clock, so the release takes a fixed number
    * of *those* cycles, longer at each division. Counting the words the RX has
    * handled works at every rate and waits no longer than needed.
    */
  val rxSettleWords: Int = 4

  /** Packets `align_rx_words` runs to measure the RX word boundary. The RX
    * frames on the first, so a few is plenty.
    */
  val alignRxPackets: Int = 4

  /** Forwarded clock postamble that `setup_ucie_digital` leaves set for PhyTest
    * runs after the hand-over. The controller makes its own clock and does not
    * read it (`strobePostambleWords`). Three packets deliver a burst's last
    * word at any RX word alignment (`ucie/docs/phytest_bringup.md`, section
    * 8.2).
    */
  val controllerClkPostambleUi: Int = 3 * Phy.SerdesRatio

  /** The gated-clock check's bursts (`gate_check_tx_send`): packets per burst
    * and idle packets between, whole packets as UCIe's gaps are. Each burst
    * starts from a parked clock, so each tests the first edge after a park.
    */
  val gateCheckBurstPackets: Int = 2
  val gateCheckIdlePackets: Int = 4

  /** Packets in one gated-clock check: four bursts. */
  val gateCheckPackets: Int = 4 * gateCheckBurstPackets

  /** Reads of the packet count `gate_check_report` makes. It runs after the
    * partner's `gate_check_tx_send` has finished, so the last burst is in
    * flight at most.
    */
  val gateCheckReportReads: Int = 64

  /** Fields of `gate_check_pick`'s result: the global delay taps to program,
    * the edge select, the run's width in taps (first passing point to last),
    * what bounds each end of the run (`gatePickEnd*`), and whether any point
    * passed.
    */
  val gatePickTapsLsb: Int = 0
  val gatePickEdgeBit: Int = 8
  val gatePickWidthLsb: Int = 16
  val gatePickLowEndLsb: Int = 24
  val gatePickHighEndLsb: Int = 26
  val gatePickFoundBit: Int = 31

  /** What bounds an end of a passing run: the end of the line, a point that
    * also fails with the clock running (the sample is on a data edge), or one
    * that is clean with the clock running but not gated, where the TX gate's
    * pulse choice flips: that edge select's race.
    */
  val gatePickEndLine: Int = 0
  val gatePickEndData: Int = 1
  val gatePickEndRace: Int = 2

  /** The controller's TX postamble in strobe mode (Active, and MBTRAIN from
    * VALTRAINCENTER through LINKSPEED) that `set_strobe_in_active` callers pass
    * for a partner of this design, in words: what the partner's RX tile and
    * receive pipeline need to hand on a burst's last word, plus margin
    * (`ucie/docs/phytest_bringup.md`, section 8.3). `ControllerTwoDieSpec`
    * found 4 words enough and 3 too few, at 16 and 4 GT/s on either RX handoff,
    * after `align_rx_words`, and 3 enough without it. One word more covers the
    * RX backup handoff, which in silicon takes each word a word later than RTL
    * simulation shows.
    */
  val strobePostambleWords: Int = 9

  /** Words `strobePostambleWords` keeps above the least that carried traffic in
    * `ControllerTwoDieSpec`'s sweeps: one for another RX word alignment, two
    * for `rxUiDelay` up to its 64 UI, and one spare.
    */
  val strobeMarginWords: Int = 4

  // remote_rx_postamble_words within the PHY vendor block's LINK_INTEGRATION,
  // after remote_rx_terminated (`PhyVendorRegBlock`). The pair's upper half
  // is LINK_TERMINATION.
  val remoteRxPostambleWordsLsb: Int = 1

  // tx_clk_park_low, the bit above remote_rx_postamble_words
  val txClkParkLowBit: Int =
    remoteRxPostambleWordsLsb + MainbandClockWaveform.postambleWordsWidth

  // Rx Clock Mode Support is [12:11] of PART_CAPABILITY (`PhyVendorRegBlock`),
  // as in PHY Capability. Rx Clock Mode Select is bit 5 of PHY Control, the
  // upper half of the pair at PHY Capability (`LogPhyRegsGlobal`).
  val rxClockModeCapLsb: Int = 11
  val rxClockModeCapMask: Long = 0x3L
  val rxClkModeSelBit: Int = 32 + 5

  /** Polls allowed while waiting for `rxSettleWords`. Generous: a division the
    * part does not otherwise exercise should still clear it.
    */
  val rxSettleTries: Int = 4096

  /** MBINIT.REPAIRCLK's clock repair pattern, as the `repairclk_*` helpers send
    * it under PhyTest: iterations each TX sends, and the iterations in a row an
    * RX must see on a lane (UCIe).
    */
  val repairClkIterations: Int = 128
  val repairClkDetect: Int = 16

  /** The pattern as rows of the TX pattern SRAM, UI 0 in bit 0 of the first:
    * whole iterations in as few 32-bit rows as hold them (two in three).
    */
  val repairClkRows: Seq[BigInt] = {
    val width = PatternDefs.clkRepairWidth
    val ser = Phy.SerdesRatio
    def gcd(a: Int, b: Int): Int = if (b == 0) a else gcd(b, a % b)
    val rows = width / gcd(width, ser)
    (0 until rows).map { r =>
      (0 until ser).foldLeft(BigInt(0)) { (w, j) =>
        if (PatternDefs.clkRepair.testBit((r * ser + j) % width)) w.setBit(j)
        else w
      }
    }
  }

  // Bits of the DVSEC LinkControl word (UcieLinkDvsecRegs.scala) to set for
  // digital-controller bring-up: raw_format_enable (bit 0, the only flit
  // format this stack implements) and start_link_training (bit 10,
  // auto-clearing). LinkControl also holds target_link_width/
  // target_link_speed, which reset to this chip's max, so setup_ucie_digital
  // ORs this mask in with a read-modify-write.
  val linkControlBringupMask: BigInt = (BigInt(1) << 0) | (BigInt(1) << 10)

  // target_link_speed within LinkControl: after raw_format_enable,
  // multi_protocol_enable and the 4-bit target_link_width.
  val linkControlTargetSpeedLsb: Int = 6
  val linkControlTargetSpeedMask: Long = 0xfL

  // max_link_speed within the pair at the DVSEC header 2 (`dvsecId`), whose
  // upper half is Link Capability: after raw_format and the 3-bit
  // max_link_width (`UcieLinkDvsecRegs`).
  val linkCapMaxSpeedLsb: Int = 32 + 4

  // train_hw_full_rate within the PHY vendor block's TRAIN_MODE, after
  // train_sw_jobs_en, train_auto_finish_en and train_irq_en
  // (`PhyVendorRegBlock`).
  val trainHwFullRateBit: Int = 3
  val trainSwJobsEnBit: Int = 0

  // The PHY vendor block's software training registers (`PhyVendorRegBlock`),
  // as bits of the 64-bit pairs software reads: TRAIN_CTRL with TRAIN_STS
  // above it, RECAL_STATUS with TRAIN_JOB above it, TRAIN_RESULT_LO with
  // TRAIN_RESULT_HI above it, and CAL_CTRL with CAL_STATUS above it.
  private val substateWidth: Int = LTSMState().getWidth
  private val fifoLevelWidth: Int =
    chisel3.util.log2Ceil(LogPhyTrainerParams.resultDepth + 1)
  val trainCtrlFinishBit: Int = 0
  val trainCtrlPopBit: Int = 2
  val trainCtrlPhaseDoneBit: Int = 6
  val trainStsWaitingBit: Int = 32 + 1
  val trainStsSubstateLsb: Int = 32 + 6 + fifoLevelWidth
  val trainStsSubstateMask: Long = (1L << substateWidth) - 1
  val trainStsPhaseReqBit: Int = trainStsSubstateLsb + substateWidth + 3
  val trainStsSweepWaitingBit: Int = trainStsPhaseReqBit + 3
  val trainJobSubstateLsb: Int = 32 + 3
  val trainJobGoBit: Int = 32 + 31
  val trainResultAggregateBit: Int = 32 + 13
  val trainResultIsRemoteBit: Int = 32 + 14
  val trainResultValidBit: Int = 32 + 16
  val calPendingBit: Int = 32

  /** The sub-states `setup_ucie_digital_sw_trained`'s trainer centres the
    * forwarded clock in: the Transmitter-initiated data sweep, which runs at
    * the trained rate, on every data lane and Valid.
    */
  val trainSwCenterState: Int =
    LTSMState.sMBTRAIN_DATATRAINCENTER1.litValue.toInt

  /** Global delay taps between the software trainer's points. 1.6 ps a tap, so
    * 32 points of 3.2 ps cover the line's 102 ps: three UI at 32 GT/s, more
    * than one at 16 GT/s, and at 8 GT/s and below the middle of an eye wider
    * than the line.
    */
  val trainSwDelayStep: Int = 2
  val trainSwDelayPoints: Int = 64 / trainSwDelayStep

  /** Polls of TRAIN_RESULT allowed for one point test's result. A point test
    * takes a few microseconds of sideband exchanges, and a poll about 0.2.
    */
  val trainSwResultPolls: Int = 4096

  // Bit index of link_status (link-up) within the packed DVSEC LinkStatus
  // word (UcieLinkDvsecRegs.scala), counting from the start of that word's
  // first field (raw_format_enabled, bit 0): raw_format_enabled(1) +
  // multi_protocol_enabled(1) + enhanced_multi_proto_enabled(1) +
  // x32_adv_pkg_enabled(1) + rsvd(3) + link_width_enabled(4) +
  // link_speed_enabled(4) = 15.
  val linkStatusLinkUpBit: Int = 15

  // LinkStatus sits in the upper half of the 8-byte pair that starts at
  // LinkControl, which is where a 64-bit access must read it: the spec
  // registers are 4 bytes apart, and a 64-bit access at LinkStatus's own
  // address is misaligned (the TileLink tester rejects it; a RISC-V core
  // traps and has it emulated).
  val linkStatusWordShift: Int = 32

  val ucieParams: UcieTLParams = UcieTLParams()

  /** Elaborates UcieTL with `params` and returns its register map.
    *
    * The layout depends on the parameters (for example, the per-lane register
    * arrays are sized from `numLanes`). To generate collateral for a specific
    * chip, pass that chip's parameters, not the defaults below.
    */
  def regmapFor(params: UcieTLParams): Seq[(Int, Seq[RegField])] = {
    implicit val p = Parameters.empty
    val ucie_dut = new RTLHarness(
      new UcieTL(params, Seq(AddressSet(0x0, 0xffffL)), 32, 32)
    )
    val ucie = (new chisel3.stage.phases.Elaborate)
      .transform(Seq(chisel3.stage.ChiselGeneratorAnnotation { () =>
        LazyModule(ucie_dut).module
      }))
      .collectFirst { case a: DesignAnnotation[ucie_dut.Impl] => a.design }
      .get
    ucie.regmap
  }

  // Elaborate UcieTL once; share the regmap between formatRegs and regAddrMap.
  lazy val ucieRegmap: Seq[(Int, Seq[RegField])] = regmapFor(ucieParams)

  lazy val regAddrMap: Map[String, BigInt] =
    ucieRegmap.flatMap { case (offset, fields) =>
      fields.flatMap(
        _.desc.map(d => (d.name, ucieParams.address + BigInt(offset)))
      )
    }.toMap

  /** MMIO setup for a TL loopback test: brings up the PHY, then puts the named
    * band into `tl` mode. The controller stays on PhyTest, which keeps the
    * other band under test control.
    */
  def tlRegReqs(
      mainbandMode: BigInt,
      sidebandMode: BigInt
  ): Seq[TLRequestDescriptor] = {
    def write(name: String, value: BigInt): TLRequestDescriptor =
      TLRequestDescriptor(regAddrMap(name), isWrite = true, data = value)

    val reqs = scala.collection.mutable.Buffer[TLRequestDescriptor]()

    // The block is held in the UCIe reset out of chip reset; the clocking
    // defaults are what a testbench drives, so it can come straight out.
    reqs += write("ucieRst", 0)

    for (lane <- 0 until ucieParams.numLanes + 4) {
      reqs += write(s"txctl_${lane}_tile", enableTxCtl)
      reqs += write(s"rxctl_${lane}_resOn", rxTermination)
    }

    reqs += write("txClkP", defaultClkP)
    reqs += write("txClkN", defaultClkN)
    reqs += write("txValid", defaultValid)
    reqs += write("rxValid", defaultValid)

    reqs += write("debugTxctlTile", enableTxCtl)

    // The UCIe main clock and RX forwarded clock are off out of reset. The
    // dividers left the UCIe reset (released above) with no clock, so they are
    // already in phase and only need the clocks turned on.
    reqs += write("clkEn", 1)
    reqs += write("rxClkEn", 1)

    // The selects, then the datapath reset a change of select needs.
    reqs += write("controllerSel", ControllerSel.phytest.litValue)
    reqs += write("mainbandMode", mainbandMode)
    reqs += write("sidebandMode", sidebandMode)

    reqs += write("txDatapathRst", 1)
    reqs += write("rxDatapathRst", 1)
    reqs += write("debugTxFsmRst", 1)

    reqs.toSeq
  }

  lazy val tlSimpleRegReqs: Seq[TLRequestDescriptor] =
    tlRegReqs(BandMode.tl.litValue, BandMode.manual.litValue)

  lazy val tlSidebandRegReqs: Seq[TLRequestDescriptor] =
    tlRegReqs(BandMode.manual.litValue, BandMode.tl.litValue)

  lazy val tlSimpleMbReqs: Seq[TLRequestDescriptor] = Seq(
    TLRequestDescriptor(0, isWrite = true, data = BigInt(0xdeadbeefL)),
    TLRequestDescriptor(0, isWrite = false, data = BigInt(0xdeadbeefL))
  )

  lazy val tlLongMbReqs: Seq[TLRequestDescriptor] = {
    val pattern: BigInt = BigInt(0x0100010001000100L)
    val writes = (0 until 32).map { i =>
      TLRequestDescriptor(
        BigInt(i) * 8,
        isWrite = true,
        data = BigInt(i) * pattern
      )
    }
    val reads = (0 until 32).map { i =>
      TLRequestDescriptor(
        BigInt(i) * 8,
        isWrite = false,
        data = BigInt(i) * pattern
      )
    }
    writes ++ reads
  }
}

/** Emits C source for the same UCIe MMIO programming sequences as
  * `SystemVerilogFormatter`. Conventions:
  *   - `getConstantName` prepends `UCIE_` so all `#define`s share a namespace.
  *   - Every function takes an implicit `uintptr_t base` first parameter.
  *     Register writes expand to `reg_write64(base + ofs, v)`, so the same
  *     `Codegen.format*Fn` bodies work unchanged.
  *   - Asserts become plain `assert(...)`; the optional message is dropped
  *     (revisit if richer reporting is wanted).
  */
class CFormatter extends Formatter {
  def getConstantName(name: String): String = {
    val snake = name
      .replaceAll("([a-z0-9])([A-Z])", "$1_$2")
      .replaceAll("([A-Z]+)([A-Z][a-z])", "$1_$2")
      .toUpperCase
    // A name that already starts with the prefix (`ucieRst`) keeps one copy.
    if (snake.startsWith("UCIE_")) snake else "UCIE_" + snake
  }

  private def renderArg(arg: Arg): String = {
    val ty = arg.datatype match {
      case Datatype.Long    => "uint64_t "
      case Datatype.LongOut => "uint64_t *"
    }
    s"$ty${arg.name}"
  }

  def formatFn(
      name: String,
      body: String,
      args: Seq[Arg] = Seq.empty
  ): String = {
    val argStr = ("uintptr_t base" +: args.map(renderArg)).mkString(", ")
    s"""static inline void $name($argStr) {
${Codegen.indent(body)}
}
"""
  }

  def formatPureFn(
      name: String,
      body: String,
      args: Seq[Arg],
      result: String
  ): String =
    s"""static inline uint64_t $name(${args.map(renderArg).mkString(", ")}) {
${Codegen.indent(body)}
  return $result;
}
"""
  def formatFnCall(name: String, args: Seq[String] = Seq.empty): String = {
    val argStr = ("base" +: args).mkString(", ")
    s"$name($argStr);\n"
  }

  def formatForLoop(loopVar: String, length: Int, body: String): String =
    s"""for (int $loopVar = 0; $loopVar < $length; $loopVar++) {
${Codegen.indent(body)}
}
"""

  def formatWhileLoop(condition: String, body: String): String =
    s"""while ($condition) {
${Codegen.indent(body)}
}
"""

  def formatIfStmt(condition: String, body: String): String =
    s"""if ($condition) {
${Codegen.indent(body)}
}
"""

  def formatBlock(body: String): String =
    s"""{
${Codegen.indent(body)}
}
"""

  def formatPrintStmt(msg: String): String =
    s"""printf("${Codegen.escapeString(msg)}\\n");\n"""

  // `PRIu64` (inttypes.h) rather than `%llu`: a small printf can leave out
  // long long.
  def formatPrintValues(msg: String, values: Seq[String]): String = {
    val fmt =
      Codegen.escapeString(msg) + values.map(_ => " %\" PRIu64 \"").mkString
    val args = values.map(v => s", (uint64_t)($v)").mkString
    s"""printf("$fmt\\n"$args);\n"""
  }

  def formatDeclare(name: String): String = s"uint64_t $name;\n"

  def formatAssign(name: String, value: String): String = s"$name = $value;\n"

  def formatAssignOut(name: String, value: String): String =
    s"*$name = $value;\n"

  def formatOutArg(name: String): String = s"&$name"

  def breakStmt(): String = "break;\n"

  def formatWaitCycles(n: Int): String =
    s"// (wait $n cycles — no-op in C)\n"

  def formatBool(bool: Boolean): String = if (bool) "1" else "0"

  def formatConstantRef(name: String): String = getConstantName(name)

  def formatWrite(drv: String, addr: String, value: String): String =
    s"reg_write64(base + $addr, $value);\n"

  def formatWriteReg(drv: String, addr: String, value: String): String =
    s"reg_write64(base + $addr, $value);\n"

  def formatRead(
      drv: String,
      outputName: String,
      addr: String,
      declareVar: Boolean = true
  ): String = {
    val sb = new StringBuilder
    if (declareVar) {
      sb.append(s"uint64_t $outputName;\n")
    }
    sb.append(s"$outputName = reg_read64(base + $addr);\n")
    sb.toString
  }

  def formatReadReg(
      drv: String,
      outputName: String,
      addr: String,
      declareVar: Boolean = true
  ): String = formatRead(drv, outputName, addr, declareVar)

  def formatAssertEq(
      drv: String,
      addr: String,
      value: String,
      msg: Option[String] = None
  ): String =
    s"assert(reg_read64(base + $addr) == ($value));\n"

  def formatUcieAssertEq(
      drv: String,
      addr: String,
      value: String,
      msg: Option[String] = None
  ): String = formatAssertEq(drv, addr, value, msg)

  def formatLong(value: Long): String = f"0x$value%xULL"

  def formatDefine(name: String, value: String): String =
    s"#define ${getConstantName(name)} $value\n"
}

class Codegen(f: Formatter, params: UcieTLParams = Codegen.ucieParams) {
  // Elaborated once per Codegen, from this instance's parameters.
  private lazy val ucieRegmap: Seq[(Int, Seq[RegField])] =
    Codegen.regmapFor(params)

  def formatWriteNamedReg(
      addrConst: String,
      value: String
  ): String = {
    f.formatWriteReg("regDrv", f.formatConstantRef(addrConst), value)
  }
  def formatRegs(): String = {
    val sb = new StringBuilder

    // Maps the variable name to the first encountered index string.
    val varToIdx0 = mutable.Map[Seq[String], String]()
    // Maps the variable name to the address of its first entry.
    val varMapIdx0 = mutable.Map[Seq[String], Int]()
    // Maps the variable name to the address of its second entry.
    val varMapIdx1 = mutable.Map[Seq[String], Int]()

    def isNumber(s: String): Boolean = s.forall(_.isDigit)
    for (case (addr, reg) <- ucieRegmap) {
      val name = reg(0).desc.get.name
      val nameInd = name.split('_').map(_.capitalize)

      // Coalesces indices and names (end result is a Seq of alternating name, idx)
      val nameIndCoalesced = nameInd.foldLeft(Seq.empty[String]) {
        (acc, elem) =>
          acc match {
            case init :+ last =>
              if (isNumber(elem) && isNumber(last))
                init :+ (last + elem) // merge numbers
              else if (!isNumber(elem) && !isNumber(last))
                init :+ (last + elem) // merge non-numbers
              else acc :+ elem // start new group
            case _ => acc :+ elem
          }
      }

      // Should always start with a name
      require(!isNumber(nameIndCoalesced(0)))

      var i = 0;
      val varName = mutable.Buffer[String]()
      while (i < nameIndCoalesced.length) {
        varName += nameIndCoalesced(i)
        val idx =
          if (i + 1 < nameIndCoalesced.length) {
            nameIndCoalesced(i + 1)
          } else {
            "0"
          }
          val varNameSeq = varName.toSeq
        val idx0 = varToIdx0.getOrElseUpdate(varNameSeq, idx)
        if (idx == idx0) {
          if (!varMapIdx0.contains(varNameSeq)) {
            varMapIdx0(varNameSeq) = addr
            if (varNameSeq.length == 1) {
              sb.append(f.formatDefine(varNameSeq.mkString, f.formatLong(addr)))
            } else {
              sb.append(
                f.formatDefine(
                  s"${varNameSeq.mkString}Ofs",
                  f.formatLong(addr - varMapIdx0(varNameSeq.init))
                )
              )
            }
          }
        } else {
          if (!varMapIdx1.contains(varNameSeq)) {
            varMapIdx1(varNameSeq) = addr
            sb.append(
              f.formatDefine(
                s"${varNameSeq.mkString}Width",
                f.formatLong(addr - varMapIdx0(varNameSeq))
              )
            )
          }
        }
        i += 2
      }
    }
    sb.toString
  }

  def formatConstants(): String = {
    val sb = new StringBuilder
    for (
      case (name, value) <- Seq(
        ("txTestStateIdle", TxTestState.idle.litValue),
        ("txTestStateRun", TxTestState.run.litValue),
        ("txTestStateDone", TxTestState.done.litValue),
        ("txTestModeManual", TxTestMode.manual.litValue),
        ("txTestModeLfsr", TxTestMode.lfsr.litValue),
        ("dataModeFinite", DataMode.finite.litValue),
        ("dataModeInfinite", DataMode.infinite.litValue),
        ("testTargetMainband", TestTarget.mainband.litValue),
        ("testTargetLoopback", TestTarget.loopback.litValue),
        ("controllerSelPhytest", ControllerSel.phytest.litValue),
        ("controllerSelUcie", ControllerSel.ucie.litValue),
        ("bandModeManual", BandMode.manual.litValue),
        ("bandModeTl", BandMode.tl.litValue),
        ("rxStartModeValid", RxStartMode.valid.litValue),
        ("rxStartModeImmediate", RxStartMode.immediate.litValue),
        ("rxStartModeClkRepair", RxStartMode.clkRepair.litValue),
        // The `repairclk_*` helpers' pattern: iterations sent, and the
        // iterations in a row that pass a lane.
        ("repairClkIterations", BigInt(Codegen.repairClkIterations)),
        ("repairClkDetect", BigInt(Codegen.repairClkDetect)),
        ("captureModeFirst", CaptureMode.first.litValue),
        ("captureModeError", CaptureMode.error.litValue),
        ("defaultClkP", Codegen.defaultClkP),
        ("defaultClkN", Codegen.defaultClkN),
        ("defaultValid", Codegen.defaultValid),
        ("defaultTrack", Codegen.defaultTrack),
        ("enableTxCtl", Codegen.enableTxCtl),
        ("rxTermination", Codegen.rxTermination),
        ("rxVrefTerminated", Codegen.rxVrefTerminated),
        ("rxVrefUnterminated", Codegen.rxVrefUnterminated),
        ("pllLockSamples", BigInt(Codegen.pllLockSamples)),
        ("pllLockStableWindows", BigInt(Codegen.pllLockStableWindows)),
        ("pllLockWindows", BigInt(Codegen.pllLockWindows)),
        ("pllLockDitherCodes", BigInt(Codegen.pllLockDitherCodes)),
        ("pllCodeIntMax", BigInt(Codegen.pllCodeIntMax)),
        ("pllStateLocked", BigInt(Codegen.pllStateLocked)),
        ("pllStateMoving", BigInt(Codegen.pllStateMoving)),
        ("pllStateRailedLow", BigInt(Codegen.pllStateRailedLow)),
        ("pllStateRailedHigh", BigInt(Codegen.pllStateRailedHigh)),
        ("pllStateStill", BigInt(Codegen.pllStateStill)),
        ("pllCodeReads", BigInt(Codegen.pllCodeReads)),
        ("pllLockRetries", BigInt(Codegen.pllLockRetries)),
        ("psijRefPhases", BigInt(Codegen.psijRefPhases)),
        ("psijCodeReads", BigInt(Codegen.psijCodeReads)),
        ("disableTxCtl", TxLaneCtlIO.off.litValue),
        ("txCtlDelayMask", Codegen.txCtlDelayMask),
        ("txCtlDelayLsb", Codegen.txCtlDelayLsb),
        ("txCtlEnpLsb", Codegen.txCtlEnpLsb),
        ("txCtlEnnLsb", Codegen.txCtlEnnLsb),
        ("txCtlEnpEqLsb", Codegen.txCtlEnpEqLsb),
        ("txCtlEnnEqLsb", Codegen.txCtlEnnEqLsb),
        ("txCtlEnpMask", Codegen.txCtlEnpMask),
        ("txCtlEnnMask", Codegen.txCtlEnnMask),
        ("trainLfsrSeed", Codegen.trainLfsrSeed),
        // Lane `i`'s seed out of reset, and from `seed_lfsrs`, is
        // `trainLfsrSeed + i * lfsrSeedLaneStep`.
        ("lfsrSeedLaneStep", PhyTest.LfsrSeedLaneStep),
        ("trainDataLanes", BigInt(Codegen.trainDataLanes(params.numLanes))),
        ("trainValidLane", BigInt(Codegen.trainValidLane(params.numLanes))),
        ("trainScoreLanes", BigInt(Codegen.trainScoreLanes(params.numLanes))),
        // The layout of every per-lane PhyTest vector (seeds, error counts,
        // `txInjectLane`, `rxDataLane`): the data lanes, then valid, track
        // and the loopback lane. Then the P clock lane's slot in the pattern
        // and capture SRAMs (`txDataLaneGroup`, `rxDataLane`).
        ("numTestLanes", BigInt(PhyTest.numTestLanes(params.numLanes))),
        ("validLane", BigInt(PhyTest.validLane(params.numLanes))),
        ("trackLane", BigInt(PhyTest.trackLane(params.numLanes))),
        ("loopbackLane", BigInt(PhyTest.loopbackLane(params.numLanes))),
        (
          "clkPSramLane",
          BigInt(PhyTest.clkPSramLane(params.numLanes))
        ),
        // `txValidLaneSel`/`rxValidLaneSel` codes for valid where it belongs
        // and for valid moved onto track.
        (
          "defaultValidLaneSel",
          BigInt(Phy.defaultValidLaneSel(params.numLanes))
        ),
        ("trackValidLaneSel", BigInt(Phy.trackValidLaneSel(params.numLanes))),
        // Packets per lane in the TX pattern SRAM and the RX capture SRAM.
        ("sramPackets", BigInt(1) << (params.bufferDepthPerLane - 5)),
        ("clkPostambleUi", BigInt(PhyTest.ClkPostambleUi)),
        // `set_strobe_in_active`'s postamble for a partner of this design.
        ("strobePostambleWords", BigInt(Codegen.strobePostambleWords)),
        // Chip clock cycles each `clkMeter*` register counts over.
        ("clkMeterWindowCycles", BigInt(UcieClkRegs.meterWindowCycles)),
        ("rateCfgMainClkSelLsb", BigInt(Codegen.rateCfgMainClkSelLsb)),
        ("rateCfgTxClkDivLsb", BigInt(Codegen.rateCfgTxClkDivLsb)),
        ("rateCfgClkGateEdgeSelLsb", BigInt(Codegen.rateCfgClkGateEdgeSelLsb)),
        ("rateCfgDelayTapsLsb", BigInt(Codegen.rateCfgDelayTapsLsb)),
        ("rateCfgTxClkPhaseLsb", BigInt(Codegen.rateCfgTxClkPhaseLsb)),
        ("rateCfgRxTermCodeLsb", BigInt(Codegen.rateCfgRxTermCodeLsb)),
        ("rateCfgRxTermCodeMask", Codegen.rateCfgRxTermCodeMask),
        (
          "repairClkPhaseDelayTapsLsb",
          BigInt(Codegen.repairClkPhaseDelayTapsLsb)
        ),
        (
          "repairClkPhaseTxClkPhaseLsb",
          BigInt(Codegen.repairClkPhaseTxClkPhaseLsb)
        ),
        ("repairClkPhaseEnLsb", BigInt(Codegen.repairClkPhaseEnLsb)),
        ("trainEyeFinePoints", BigInt(Codegen.trainEyeFinePoints)),
        ("trainEyeFineStep", BigInt(Codegen.trainEyeFineStep)),
        ("trainEyeDivs", BigInt(Codegen.trainEyeDivs)),
        ("trainGlobalCodes", BigInt(Codegen.trainGlobalCodes)),
        ("trainGlobalStep", BigInt(Codegen.trainGlobalStep)),
        ("trainLocalCodes", BigInt(Codegen.trainLocalCodes)),
        ("trainLocalStep", BigInt(Codegen.trainLocalStep)),
        ("trainVrefCodes", BigInt(Codegen.trainVrefCodes)),
        ("trainVrefStep", BigInt(Codegen.trainVrefStep)),
        ("trainVrefTop", BigInt(Codegen.trainVrefTop)),
        ("linkUpPollTries", BigInt(Codegen.linkUpPollTries)),
        ("screenClean", BigInt(Codegen.screenClean)),
        ("screenSlipped", BigInt(Codegen.screenSlipped)),
        ("screenMisstart", BigInt(Codegen.screenMisstart)),
        ("screenBroken", BigInt(Codegen.screenBroken)),
        ("screenMargin", BigInt(Codegen.screenMargin)),
        // `gate_check_*` and `gate_check_pick` (bring-up guide, step 11)
        ("gateCheckPackets", BigInt(Codegen.gateCheckPackets)),
        ("gatePickTapsLsb", BigInt(Codegen.gatePickTapsLsb)),
        ("gatePickEdgeBit", BigInt(Codegen.gatePickEdgeBit)),
        ("gatePickWidthLsb", BigInt(Codegen.gatePickWidthLsb)),
        ("gatePickLowEndLsb", BigInt(Codegen.gatePickLowEndLsb)),
        ("gatePickHighEndLsb", BigInt(Codegen.gatePickHighEndLsb)),
        ("gatePickFoundBit", BigInt(Codegen.gatePickFoundBit)),
        ("gatePickEndLine", BigInt(Codegen.gatePickEndLine)),
        ("gatePickEndData", BigInt(Codegen.gatePickEndData)),
        ("gatePickEndRace", BigInt(Codegen.gatePickEndRace)),
        ("trainPackets", BigInt(Codegen.trainPackets)),
        ("alignRxPackets", BigInt(Codegen.alignRxPackets)),
        ("trainSlipRatio", BigInt(Codegen.trainSlipRatio)),
        ("clkUngateSrcPllLock", ClkUngateSrc.pllLock.litValue),
        ("clkUngateSrcMmio", ClkUngateSrc.mmio.litValue),
        ("clkUngateSrcDelay", ClkUngateSrc.delay.litValue),
        // `txDcc_N`/`rxDcc_N`: the mode codes, and where each field starts.
        ("dccModeBypass", BigInt(DccMode.Bypass)),
        ("dccModeHold", BigInt(DccMode.Hold)),
        ("dccModeTrack", BigInt(DccMode.Track)),
        ("dccModeTrackGated", BigInt(DccMode.TrackGated)),
        ("dccModeOverride", BigInt(DccMode.Override)),
        // `rdacCodeIn`'s mid-scale: the target for a 50% duty cycle.
        ("dccRdacMid", BigInt(Dcc.RdacMid)),
        ("dccCtlOvrCmpClkLsb", Codegen.dccCtlOvrCmpClkLsb),
        ("dccCtlOvrCmpSwapLsb", Codegen.dccCtlOvrCmpSwapLsb),
        ("dccCtlOvrSenseEnLsb", Codegen.dccCtlOvrSenseEnLsb),
        ("dccCtlRdacCodeInLsb", Codegen.dccCtlRdacCodeInLsb),
        ("dccCtlModeLsb", Codegen.dccCtlModeLsb),
        ("dccCtlBandLsb", Codegen.dccCtlBandLsb),
        ("dccCtlCodeInLsb", Codegen.dccCtlCodeInLsb),
        // `txDccStatus_N`/`rxDccStatus_N`: where each field starts.
        ("dccStatusCmpBusyLsb", Codegen.dccStatusCmpBusyLsb),
        ("dccStatusCmpDecLsb", Codegen.dccStatusCmpDecLsb),
        ("dccStatusCalibratingLsb", Codegen.dccStatusCalibratingLsb),
        ("dccStatusTrackingLsb", Codegen.dccStatusTrackingLsb),
        ("dccStatusCodeLsb", Codegen.dccStatusCodeLsb),
        // ZQ calibration: the steps' bits in `zqCalSat`, `zqCalStepEn` and
        // `zqCmpOut`, and the largest termination and driver codes.
        ("zqStepTerm", BigInt(ZqCal.TermStep)),
        ("zqStepPullUp", BigInt(ZqCal.PullUpStep)),
        ("zqStepPullDown", BigInt(ZqCal.PullDownStep)),
        ("zqTermMaxCode", (BigInt(1) << ZqCal.TermBits) - 1),
        ("zqSegments", BigInt(ZqCal.Segments)),
        ("zqMinTermCode", BigInt(Codegen.zqMinTermCode)),
        ("zqMinSegments", BigInt(Codegen.zqMinSegments)),
        ("zqSettleReads", BigInt(Codegen.zqSettleReads)),
        ("zqSyncReads", BigInt(Codegen.zqSyncReads))
      ) ++ PhyTest.DebugMuxInputs.zipWithIndex.map { case (input, i) =>
        // `debugMuxSel` codes, one per observation mux input.
        (s"debugMux${input.capitalize}", BigInt(i))
      }
    ) {
      sb.append(
        f.formatDefine(
          name,
          f.formatLong(value.toLong)
        )
      )
    }
    sb.toString
  }

  /** Flushes the serdes handoff and the mainband's async queues, both ends.
    *
    * Required after every change to `controllerSel`, `mainbandMode` or
    * `sidebandMode`. The queues' PHY ends do not synchronize the selects: they
    * are always drained and fed, and the TL path's ends are gated by a select
    * from another clock. This reset makes the newly selected controller start
    * from empty queues with consistent pointers.
    */
  def formatResetDatapathFn(): String = {
    val body = new StringBuilder
    body.append(formatWriteNamedReg("txDatapathRst", f.formatLong(1)))
    body.append(formatWriteNamedReg("rxDatapathRst", f.formatLong(1)))
    f.formatFn("reset_datapath", body.toString)
  }

  def formatResetFsmsFn(): String = {
    val body = new StringBuilder
    // The TX FSM first, so it stops queuing words before the datapath reset
    // empties the queue and clears the underflow flag. The RX FSM last, so it
    // starts on words that arrived after the datapath reset.
    body.append(
      formatWriteNamedReg("txFsmRst", f.formatLong(1))
    )
    body.append(f.formatFnCall("reset_datapath"))
    body.append(
      formatWriteNamedReg("rxFsmRst", f.formatLong(1))
    )
    body.append(
      formatWriteNamedReg("debugTxFsmRst", f.formatLong(1))
    )
    body.append(
      f.formatUcieAssertEq(
        "regDrv",
        f.formatConstantRef("txTestState"),
        f.formatConstantRef("txTestStateIdle"),
        msg = Some("TX test state is not idle after reset")
      )
    )
    body.append(
      f.formatUcieAssertEq(
        "regDrv",
        f.formatConstantRef("txPacketsSent"),
        f.formatLong(0),
        msg = Some("TX packets sent is not 0 after reset")
      )
    )
    body.append(
      f.formatUcieAssertEq(
        "regDrv",
        f.formatConstantRef("rxPacketsReceived"),
        f.formatLong(0),
        msg = Some("RX packets received is not 0 after reset")
      )
    )
    f.formatFn("reset_fsms", body.toString)
  }

  def formatWriteTxctlFn(): String = {
    val sb = new StringBuilder
    val body = new StringBuilder
    body.append(
      f.formatWriteReg(
        "regDrv",
        s"${f.formatConstantRef("txctl")} + lane * ${f.formatConstantRef("txctlWidth")} + ofs",
        "v"
      )
    )
    sb.append(
      f.formatFn(
        "write_txctl",
        body.toString,
        args = Seq(
          Arg("lane", Datatype.Long),
          Arg("ofs", Datatype.Long),
          Arg("v", Datatype.Long)
        )
      )
    )
    sb.toString
  }

  def formatWriteRxctlFn(): String = {
    val sb = new StringBuilder
    val body = new StringBuilder
    body.append(
      f.formatWriteReg(
        "regDrv",
        s"${f.formatConstantRef("rxctl")} + lane * ${f.formatConstantRef("rxctlWidth")} + ofs",
        "v"
      )
    )
    sb.append(
      f.formatFn(
        "write_rxctl",
        body.toString,
        args = Seq(
          Arg("lane", Datatype.Long),
          Arg("ofs", Datatype.Long),
          Arg("v", Datatype.Long)
        )
      )
    )
    sb.toString
  }

  /** Sets `taps` of a TX lane's delay line, which sets the lane's sampling
    * point. Leaves its driver and equalizer settings as they were. The lane
    * must already be enabled (`setup_ucie` enables every lane).
    *
    * The delay line is on the tile's high speed clock, so it moves when the
    * lane drives each bit. With the forwarded clock fixed, that moves where in
    * the UI the far receiver samples. `Dctrl` is thermometer coded.
    *
    * Only with the clock gated: see `set_clk_en`.
    */
  def formatSetTxDelayFn(): String = {
    val body = new StringBuilder
    val tileAddr = s"${f.formatConstantRef("txctl")} + lane * " +
      s"${f.formatConstantRef("txctlWidth")} + ${f.formatConstantRef("txctlTileOfs")}"
    val tile = new StringBuilder
    tile.append(f.formatReadReg("regDrv", "tile", tileAddr, declareVar = true))
    val mask = f.formatConstantRef("txCtlDelayMask")
    // `taps` of 64 or more is every tap; a 64-bit shift by 64 is undefined
    // in C.
    val delayCode =
      s"((tile & ~$mask) | ((((taps >= 64) ? ~${f.formatLong(0)} : " +
        s"((${f.formatLong(1)} << taps) - ${f.formatLong(1)})) << " +
        s"${f.formatConstantRef("txCtlDelayLsb")}) & $mask))"
    tile.append(
      f.formatFnCall(
        "write_txctl",
        args = Seq("lane", f.formatConstantRef("txctlTileOfs"), delayCode)
      )
    )
    body.append(f.formatBlock(tile.toString))
    f.formatFn(
      "set_tx_delay",
      body.toString,
      args = Seq(Arg("lane", Datatype.Long), Arg("taps", Datatype.Long))
    )
  }

  /** Stops or starts the UCIe main clock, and with it the TX data and TX
    * quadrature clocks of the TX lanes. Off out of reset, so every sequence
    * that uses the lanes turns it on.
    *
    * Change a delay code only with this off. The tile's divider counts the
    * edges leaving the line, and shortening the line by several taps at once
    * loses an edge in flight. The divider is then a count behind, so its word
    * boundary is a UI off the valid lane it is framed against. Only a divider
    * reset recovers this.
    */
  def formatSetClkEnFn(): String = {
    val body = new StringBuilder
    body.append(formatWriteNamedReg("clkEn", "en"))
    f.formatFn(
      "set_clk_en",
      body.toString,
      args = Seq(Arg("en", Datatype.Long))
    )
  }

  /** Waits until the TX clock gate has taken a new `clkEn`.
    *
    * The gate takes its enable through flops on TxClk, so a change lands only
    * after TX clock edges. `ucieRst` and `txDividerRst` stop TxClk at /2 and
    * /4. If one lands while a shut is still on its way, the gate stays open.
    * TxClk then restarts through it just as the lane dividers leave reset, and
    * the lanes can end up a UI apart. So the reset helpers shut the gate and
    * wait here first.
    *
    * Waits `clkCfgGateDwell` chip cycles, as an apply does. C has no timer, so
    * it reads a register that many times. Each read takes at least a chip
    * cycle.
    */
  def formatWaitTxGateFn(): String = {
    val body = new StringBuilder
    body.append(f.formatDeclare("dwell"))
    body.append(f.formatDeclare("i"))
    val dwellReg = f.formatConstantRef("clkCfgGateDwell")
    body.append(
      f.formatReadReg("regDrv", "dwell", dwellReg, declareVar = false)
    )
    body.append(f.formatAssign("i", f.formatLong(0)))
    val loop = new StringBuilder
    loop.append(
      f.formatReadReg("regDrv", "dwell", dwellReg, declareVar = false)
    )
    loop.append(f.formatAssign("i", s"i + ${f.formatLong(1)}"))
    body.append(f.formatWhileLoop("i < dwell", loop.toString))
    f.formatFn("wait_tx_gate", body.toString)
  }

  /** Restarts every clock divider, global and per tile, in both directions, but
    * for the PSIJ tracker's reference divider, which keeps its phase with the
    * replica's.
    *
    * `txDividerRst` and `rxDividerRst` are separate registers so each direction
    * can be retimed alone; this resets both.
    *
    * The reset is a level, not a strobe, because it is meant to be held while
    * both clocks are off: `clkEn` low for TX and `rxClkEn` low for RX. (The RX
    * dividers run on the RX forwarded clock, which this die's TX gate stops
    * only in loopback.) The tile dividers take the reset with no clock, then
    * all restart on the first edge after the clocks return. That puts them in a
    * known phase with each other.
    *
    * It shuts the TX gate and waits for it first (see `wait_tx_gate`), then
    * puts `clkEn` back as it was.
    */
  def formatResetDividersFn(): String = {
    val body = new StringBuilder
    body.append(f.formatDeclare("en"))
    body.append(
      f.formatReadReg(
        "regDrv",
        "en",
        f.formatConstantRef("clkEn"),
        declareVar = false
      )
    )
    body.append(f.formatFnCall("set_clk_en", args = Seq(f.formatLong(0))))
    body.append(f.formatFnCall("wait_tx_gate"))
    body.append(formatWriteNamedReg("txDividerRst", f.formatLong(1)))
    body.append(formatWriteNamedReg("rxDividerRst", f.formatLong(1)))
    body.append(formatWriteNamedReg("txDividerRst", f.formatLong(0)))
    body.append(formatWriteNamedReg("rxDividerRst", f.formatLong(0)))
    body.append(f.formatFnCall("set_clk_en", args = Seq("en")))
    f.formatFn("reset_dividers", body.toString)
  }

  /** Writes rate table entry `rate` with the clocking fields `packed` and the
    * entry's RX termination code as it was, by read-modify-write. The code is
    * not clocking, and once `zq_apply` has set `rxTermFromRateTable` the UCIe
    * controller terminates with it, so a clocking write that zeroed it would
    * leave that rate unterminated.
    */
  private def formatWriteRateCfgKeepingTermCode(packed: String): String = {
    val addr = s"${f.formatConstantRef("rateCfg")} + rate * " +
      f.formatConstantRef("rateCfgWidth")
    val mask = f.formatConstantRef("rateCfgRxTermCodeMask")
    f.formatDeclare("v") +
      f.formatReadReg("regDrv", "v", addr, declareVar = false) +
      f.formatWriteReg(
        "regDrv",
        addr,
        s"(v & $mask) | ($packed & ~$mask)"
      )
  }

  /** Fills one entry of the rate translation table.
    *
    * The table maps the rate link training negotiates to the analog controls
    * for that rate. Software fills it because a part's clocking is a bring-up
    * choice (which PLL serves which rate, or a bypass pin instead), not fixed
    * in the RTL. An entry left at zero selects PLL8 with no PLL enabled: a rate
    * the part has not been told how to reach.
    *
    * The PHY test and TX sideband clocks are not in the table; they keep the
    * rate their own registers set, whatever training picks. The PLL enables
    * apply to the whole part. An entry that turns off a PLL either of those
    * clocks divides stops that clock, behind its gate.
    *
    * Fields are packed as the bundle declares them, most significant first:
    * UCIe main clock select, TX division, then the PLL8 and PLL12 enables
    * (`pll_en` bit 1 PLL8, bit 0 PLL12). The entry's phase fields, above them,
    * are left at zero; they apply only with `clkPhaseFromTable` (see
    * `set_rate_cfg_with_phase`). The entry's RX termination code, which is not
    * clocking, keeps what it held (`zq_apply` fills it).
    */
  def formatSetRateCfgFn(): String = {
    val body = new StringBuilder
    val packed =
      s"((main_sel << ${f.formatConstantRef("rateCfgMainClkSelLsb")}) | " +
        s"(tx_div << ${f.formatConstantRef("rateCfgTxClkDivLsb")}) | " +
        s"pll_en)"
    body.append(formatWriteRateCfgKeepingTermCode(packed))
    f.formatFn(
      "set_rate_cfg",
      body.toString,
      args = Seq(
        Arg("rate", Datatype.Long),
        Arg("main_sel", Datatype.Long),
        Arg("tx_div", Datatype.Long),
        Arg("pll_en", Datatype.Long)
      )
    )
  }

  /** Like `set_rate_cfg`, with the forwarded clock's phase for that rate, which
    * training finds per rate (the bring-up guide's table): `tx_phase` is the TX
    * quadrature coarse phase, `delay_taps` the global delay line's taps (0 to
    * 64, as `set_global_delay` takes them) and `edge_sel` the TX gate's edge
    * select.
    *
    * The phase applies only with `clkPhaseFromTable` set. An apply from the
    * table then moves it with the rate, and the direct registers (`txClkPhase`,
    * `clkPhaseSel`, `clkGateEdgeSel`) read what was applied. With it clear, out
    * of reset, the table moves only the rate and these three are ignored.
    *
    * Packed most significant first: coarse phase, delay taps, edge select, then
    * the fields `set_rate_cfg` writes. The RX termination code above them keeps
    * what it held, as in `set_rate_cfg`.
    */
  def formatSetRateCfgWithPhaseFn(): String = {
    val body = new StringBuilder
    val packed =
      s"((tx_phase << ${f.formatConstantRef("rateCfgTxClkPhaseLsb")}) | " +
        s"(delay_taps << ${f.formatConstantRef("rateCfgDelayTapsLsb")}) | " +
        s"(edge_sel << ${f.formatConstantRef("rateCfgClkGateEdgeSelLsb")}) | " +
        s"(main_sel << ${f.formatConstantRef("rateCfgMainClkSelLsb")}) | " +
        s"(tx_div << ${f.formatConstantRef("rateCfgTxClkDivLsb")}) | " +
        s"pll_en)"
    body.append(formatWriteRateCfgKeepingTermCode(packed))
    f.formatFn(
      "set_rate_cfg_with_phase",
      body.toString,
      args = Seq(
        Arg("rate", Datatype.Long),
        Arg("main_sel", Datatype.Long),
        Arg("tx_div", Datatype.Long),
        Arg("pll_en", Datatype.Long),
        Arg("tx_phase", Datatype.Long),
        Arg("delay_taps", Datatype.Long),
        Arg("edge_sel", Datatype.Long)
      )
    )
  }

  /** Sets the forwarded clock's phase for MBINIT.REPAIRCLK's clock check.
    *
    * In REPAIRCLK the UCIe controller's RX samples the partner's clock repair
    * pattern on this die's own TX quadrature clock, so where those samples land
    * depends on the two dies' clock offset, which nothing controls. With `en`
    * set, the clock-detect switch moves the TX quadrature clock to this phase
    * (`tx_phase` coarse, `delay_taps` of the global delay line as
    * `set_global_delay` takes them, `edge_sel` the TX gate's edge select) while
    * it holds, under the TX gate, and back to the data phase before REPAIRVAL.
    * The TX quadrature clock is also the forwarded clock, so this moves the
    * partner's samples of this die's pattern the other way: only the difference
    * between the two dies' phases moves anything. Write it with the controller
    * in reset.
    */
  def formatSetRepairClkPhaseFn(): String = {
    val body = new StringBuilder
    val packed =
      s"((en << ${f.formatConstantRef("repairClkPhaseEnLsb")}) | " +
        s"(tx_phase << ${f.formatConstantRef("repairClkPhaseTxClkPhaseLsb")}) | " +
        s"(delay_taps << ${f.formatConstantRef("repairClkPhaseDelayTapsLsb")}) | " +
        s"edge_sel)"
    body.append(formatWriteNamedReg("repairClkPhase", packed))
    f.formatFn(
      "set_repair_clk_phase",
      body.toString,
      args = Seq(
        Arg("en", Datatype.Long),
        Arg("tx_phase", Datatype.Long),
        Arg("delay_taps", Datatype.Long),
        Arg("edge_sel", Datatype.Long)
      )
    )
  }

  /** Gives the analog clocking to the rate table, or takes it back.
    *
    * Low: the direct registers control the clocking, as when a testbench drives
    * it by hand. High: the table entry for the rate training settled on
    * controls it. The clock register block applies the entry by itself each
    * time that rate changes, and for the current rate as soon as this is set.
    * Fill the table first.
    */
  def formatSetFreqSelAutoFn(): String = {
    val body = new StringBuilder
    body.append(formatWriteNamedReg("freqSelAutoEn", "en"))
    f.formatFn(
      "set_freq_sel_auto",
      body.toString,
      args = Seq(Arg("en", Datatype.Long))
    )
  }

  /** Puts the clocking in manual mode, or hands it back to the FSM.
    *
    * In manual mode each clock control is its own register and takes effect
    * when written. There is no apply, no rate table, no PLL kept on for a
    * divider, and no UCIe reset on the dividers. The UCIe controller's clock
    * handshake comes from `manualClksReady` and `manualClksReadyFreqSel`.
    * Software sequences each change: gate the clock, switch, wait for PLL lock,
    * ungate. Entering or leaving manual mode changes no clock: the registers
    * take what is already driven, and the FSM resumes from what software left.
    */
  def formatSetClkManualFn(): String = {
    val body = new StringBuilder
    body.append(formatWriteNamedReg("clkManualEn", "en"))
    f.formatFn(
      "set_clk_manual",
      body.toString,
      args = Seq(Arg("en", Datatype.Long))
    )
  }

  /** Sends the written configuration to the clocking tile.
    *
    * The registers are a shadow copy; nothing reaches the tile until this runs.
    * The sequencer closes the clock gate, switches, waits for the new source to
    * wake up, and opens the gate. The caller does not gate or wait by hand.
    *
    * Polls `clkCfgBusy` instead of counting, because the wait lasts as long as
    * the selected PLL takes to lock.
    */
  def formatApplyClkCfgFn(): String = {
    val body = new StringBuilder
    body.append(formatWriteNamedReg("clkCfgApply", f.formatLong(1)))
    body.append(
      formatWaitClkCfg(
        "apply_clk_cfg: the apply never finished; a PLL it waits on may " +
          "not be running (see clkMeter*)"
      )
    )
    f.formatFn("apply_clk_cfg", body.toString)
  }

  /** Polls `clkCfgBusy` until the apply under way finishes, printing `stuck` if
    * it never does.
    */
  private def formatWaitClkCfg(stuck: String): String = {
    val wait = new StringBuilder
    wait.append(f.formatDeclare("busy"))
    wait.append(f.formatAssign("busy", f.formatLong(1)))
    val pollBody = new StringBuilder
    pollBody.append(
      f.formatReadReg(
        "regDrv",
        "busy",
        f.formatConstantRef("clkCfgBusy"),
        declareVar = false
      )
    )
    pollBody.append(f.formatIfStmt("busy == 0", f.breakStmt()))
    wait.append(f.formatForLoop("w", Codegen.applyPollTries, pollBody.toString))
    wait.append(f.formatIfStmt("busy != 0", f.formatPrintStmt(stuck)))
    f.formatBlock(wait.toString)
  }

  /** Picks what opens the clock gate at the end of an apply.
    *
    *   - `clkUngateSrcPllLock`: when the PLL `mainClkSel` names reports lock.
    *     The X2 multiplier has no lock of its own and uses PLL8's. The analog
    *     bypass pin has no lock, so the gate opens at once.
    *   - `clkUngateSrcDelay`: after `delay` chip clock cycles, for a part whose
    *     lock is untrustworthy or not wired.
    *   - `clkUngateSrcMmio`: when `release_clk_gate` is called.
    *
    * Only `clkUngateSrcDelay` uses `delay`.
    */
  def formatSetUngateSrcFn(): String = {
    val body = new StringBuilder
    body.append(formatWriteNamedReg("clkCfgUngateSrc", "src"))
    body.append(formatWriteNamedReg("clkCfgUngateDelay", "delay"))
    f.formatFn(
      "set_ungate_src",
      body.toString,
      args = Seq(Arg("src", Datatype.Long), Arg("delay", Datatype.Long))
    )
  }

  /** Resets everything in the UCIe block except the clocking registers.
    *
    * The clocking registers run on the chip clock and reset, so they survive
    * this and can be set up first. The UCIe reset is asserted out of chip
    * reset, so the rest of the block stays in reset until the clocking is set
    * and this releases it.
    *
    * It also resets everything in `UcieTLRegs`, so call it before configuring
    * that block, not after.
    *
    * It shuts the TX gate and waits for it before the reset (see
    * `wait_tx_gate`). After it, it resets the TX dividers again behind the shut
    * gate, then puts `clkEn` back as it was.
    */
  def formatResetUcieFn(): String = {
    val body = new StringBuilder
    body.append(f.formatDeclare("en"))
    body.append(
      f.formatReadReg(
        "regDrv",
        "en",
        f.formatConstantRef("clkEn"),
        declareVar = false
      )
    )
    body.append(f.formatFnCall("set_clk_en", args = Seq(f.formatLong(0))))
    body.append(f.formatFnCall("wait_tx_gate"))
    body.append(formatWriteNamedReg("ucieRst", f.formatLong(1)))
    body.append(formatWriteNamedReg("ucieRst", f.formatLong(0)))
    body.append(f.formatFnCall("wait_tx_gate"))
    body.append(formatWriteNamedReg("txDividerRst", f.formatLong(1)))
    body.append(formatWriteNamedReg("txDividerRst", f.formatLong(0)))
    body.append(f.formatFnCall("set_clk_en", args = Seq("en")))
    f.formatFn("reset_ucie", body.toString)
  }

  /** Opens the clock gate by hand, ending an apply that is still waiting.
    *
    * Meant for `clkUngateSrcMmio`, but works with any source. It recovers from
    * a PLL that will not lock or a delay set too long, so the sequencer needs
    * no hidden timeout.
    */
  def formatReleaseClkGateFn(): String = {
    val body = new StringBuilder
    body.append(formatWriteNamedReg("clkCfgUngateReq", f.formatLong(1)))
    f.formatFn("release_clk_gate", body.toString)
  }

  /** Points the UCIe main clock at a source and sets the TX division.
    *
    * The lane rate follows the division, so a sweep uses this to step through
    * the part's rates. The apply gates the clock during the change, because the
    * divider and phase shifter both move and a lane divider may miscount an
    * edge in flight. The gate stays shut until the new source settles. `clkEn`
    * is left as it is: the clock runs after this only if it was on.
    *
    * Turns on the PLL the source needs (PLL8 for PLL8 and its X2 clock, PLL12
    * for PLL12) in the same apply, which then waits for its lock. No other PLL
    * is touched.
    */
  def formatSetMainClkFn(): String = {
    val body = new StringBuilder
    body.append(
      f.formatIfStmt(
        "src == 0 || src == 2",
        formatWriteNamedReg("pll8En", f.formatLong(1))
      )
    )
    body.append(
      f.formatIfStmt(
        "src == 1",
        formatWriteNamedReg("pll12En", f.formatLong(1))
      )
    )
    body.append(formatWriteNamedReg("mainClkSel", "src"))
    body.append(formatWriteNamedReg("txClkDiv", "div"))
    body.append(f.formatFnCall("apply_clk_cfg"))
    f.formatFn(
      "set_main_clk",
      body.toString,
      args = Seq(Arg("src", Datatype.Long), Arg("div", Datatype.Long))
    )
  }

  /** Sets the TX quadrature clock's coarse phase, in UCIe main clock half
    * cycles.
    *
    * With the global delay line this reaches any phase. The coarse step is half
    * a main clock period, within the line's range at every PLL rate, so the two
    * cover a whole UI with no gap. Below 16 GT/s the line alone cannot, which
    * is why the shifter exists. Below about 7.2 GHz main clock a step is longer
    * than the line, so get a low rate from a larger division, not a slower main
    * clock.
    *
    * Then applies, which closes the TX clock gate, moves the phase, and opens
    * the gate. In manual mode the phase takes effect at once, and the caller
    * must gate the clock around it.
    *
    * The main clock dividers have no reset, so the lead is the code give or
    * take whole main clock periods, and changing the code's low bit can slip it
    * one more. To sweep, visit the even codes, then the odd.
    */
  def formatSetTxPhaseFn(): String = {
    val body = new StringBuilder
    body.append(formatWriteNamedReg("txClkPhase", "half_cycles"))
    body.append(f.formatFnCall("apply_clk_cfg"))
    f.formatFn(
      "set_tx_phase",
      body.toString,
      args = Seq(Arg("half_cycles", Datatype.Long))
    )
  }

  /** Points the PHY test clock at PLL8 (`phytest_src` 0) or PLL12 (1), divided,
    * and turns on the PLL it divides. No other PLL is touched, so a clock on
    * another PLL needs that PLL enabled by its own write.
    *
    * One apply sets the PLL, source, ratio and switch. It keeps the PHY test
    * clock gated until that PLL locks, so the PHY test domain sees one clean
    * stop and restart.
    */
  def formatUseInternalClkFn(): String = {
    val body = new StringBuilder
    body.append(
      f.formatIfStmt(
        "phytest_src == 0",
        formatWriteNamedReg("pll8En", f.formatLong(1))
      )
    )
    body.append(
      f.formatIfStmt(
        "phytest_src == 1",
        formatWriteNamedReg("pll12En", f.formatLong(1))
      )
    )
    body.append(formatWriteNamedReg("phyTestClkSrcSel", "phytest_src"))
    body.append(formatWriteNamedReg("phyTestClkDiv", "phytest_div"))
    body.append(formatWriteNamedReg("phyTestClkBypassEn", f.formatLong(0)))
    body.append(f.formatFnCall("apply_clk_cfg"))
    f.formatFn(
      "use_internal_clk",
      body.toString,
      args = Seq(
        Arg("phytest_src", Datatype.Long),
        Arg("phytest_div", Datatype.Long)
      )
    )
  }

  /** Stops or starts the RX clock at the RX clock gate. Off out of reset, like
    * `clkEn`, so every sequence that receives turns it on.
    *
    * The gate is after the RX clock mux, before the RX clock tree, so turning
    * it off stops the clock to every RX lane. Everything on the RX divided
    * clock also stops, including the reset synchronizer and the PHY side of the
    * async queue. The receiver should be idle, not mid-burst, while it is off.
    */
  def formatSetRxClkEnFn(): String = {
    val body = new StringBuilder
    body.append(formatWriteNamedReg("rxClkEn", "en"))
    f.formatFn(
      "set_rx_clk_en",
      body.toString,
      args = Seq(Arg("en", Datatype.Long))
    )
  }

  /** Sets the global delay line, thermometer coded over `clkPhaseSel`.
    *
    * This is the coarse control. It delays the TX quadrature clock, which the
    * forwarded clock lanes send, so it moves where in the UI the far side
    * samples every lane. Each lane's own line only trims around it.
    *
    * Like `set_tx_phase`, it then applies under the TX clock gate.
    */
  def formatSetGlobalDelayFn(): String = {
    val body = new StringBuilder
    // `taps` = 64 is every tap; shifting a 64-bit one by 64 is undefined in
    // C and comes out as no taps on RV64.
    body.append(
      formatWriteNamedReg(
        "clkPhaseSel",
        s"((taps >= 64) ? ~${f.formatLong(0)} : " +
          s"((${f.formatLong(1)} << taps) - ${f.formatLong(1)}))"
      )
    )
    body.append(f.formatFnCall("apply_clk_cfg"))
    f.formatFn(
      "set_global_delay",
      body.toString,
      args = Seq(Arg("taps", Datatype.Long))
    )
  }

  /** Sets the forwarded clock's phase, coarse and fine, in one apply:
    * `txClkPhase` = `coarse` (as `set_tx_phase`) and the global delay to `taps`
    * (as `set_global_delay`). For a sweep that steps both.
    *
    * Changing the coarse code's low bit can slip the quadrature clock a main
    * clock period, half a UI at /4 (`set_tx_phase`). A sweep over coarse codes
    * visits them in `phase_sweep_code` order and places each code's points from
    * the error curve (bring-up guide section 9).
    */
  def formatSetTxPhaseAndDelayFn(): String = {
    val body = new StringBuilder
    body.append(formatWriteNamedReg("txClkPhase", "coarse"))
    body.append(
      formatWriteNamedReg(
        "clkPhaseSel",
        s"((taps >= 64) ? ~${f.formatLong(0)} : " +
          s"((${f.formatLong(1)} << taps) - ${f.formatLong(1)}))"
      )
    )
    body.append(f.formatFnCall("apply_clk_cfg"))
    f.formatFn(
      "set_tx_phase_and_delay",
      body.toString,
      args = Seq(Arg("coarse", Datatype.Long), Arg("taps", Datatype.Long))
    )
  }

  /** The coarse code for the `i`-th segment a stitched phase sweep visits, of
    * `segments` at TX division `div` (`txClkDiv`). Segment s puts the forwarded
    * clock s half main clock periods later than code 0. The code is a lead, so
    * it is -s modulo the 2 << div codes. The segments with even codes come
    * first, then the odd ones, so the code's low bit changes once. No register
    * access.
    */
  def formatPhaseSweepCodeFn(): String = {
    val body = new StringBuilder
    for (v <- Seq("n", "ne", "s", "code")) body.append(f.formatDeclare(v))
    body.append(f.formatAssign("n", s"${f.formatLong(2)} << div"))
    body.append(f.formatAssign("ne", s"(segments + ${f.formatLong(1)}) >> 1"))
    body.append(
      f.formatAssign(
        "s",
        s"(i < ne) ? (i << 1) : (((i - ne) << 1) + ${f.formatLong(1)})"
      )
    )
    body.append(f.formatAssign("code", s"(n - s) & (n - ${f.formatLong(1)})"))
    f.formatPureFn(
      "phase_sweep_code",
      body.toString,
      Seq("i", "segments", "div").map(Arg(_, Datatype.Long)),
      "code"
    )
  }

  /** Sets one RX lane's sampling point: `taps` of the delay line on its
    * sampling clock enabled.
    *
    * The RX counterpart of `set_tx_delay`. The delay line is on the tile's
    * clock, after the lane's arm of the RX clock tree, so it moves this lane's
    * sampling point in the UI and no other lane's. More taps delay the clock,
    * so the lane samples later in the UI. `Dctrl` is thermometer coded. On the
    * P clock lane it moves only that lane's own deserializer, not the clock it
    * taps for the other lanes. On the PSIJ tracker's lane, with the tracker's
    * loop open, the count (up to 31) is the tracker's code, which the line
    * takes at the tracker's next update, so only while the RX clock runs.
    */
  def formatSetRxDelayFn(): String = {
    val body = new StringBuilder
    body.append(
      f.formatFnCall(
        "write_rxctl",
        args = Seq(
          "lane",
          f.formatConstantRef("rxctlDctrlOfs"),
          s"((taps >= 64) ? ~${f.formatLong(0)} : " +
            s"((${f.formatLong(1)} << taps) - ${f.formatLong(1)}))"
        )
      )
    )
    f.formatFn(
      "set_rx_delay",
      body.toString,
      args = Seq(Arg("lane", Datatype.Long), Arg("taps", Datatype.Long))
    )
  }

  /** Sets one lane's front-end DAC code (`VREF`). */
  def formatSetRxVrefFn(): String = {
    val body = new StringBuilder
    body.append(
      f.formatFnCall(
        "write_rxctl",
        args = Seq("lane", f.formatConstantRef("rxctlVrefOfs"), "code")
      )
    )
    f.formatFn(
      "set_rx_vref",
      body.toString,
      args = Seq(Arg("lane", Datatype.Long), Arg("code", Datatype.Long))
    )
  }

  /** Sets one lane's termination legs (`RES_ON`) and moves its `VREF` to the
    * middle of the eye they leave: `rxVrefTerminated` with any leg on,
    * `rxVrefUnterminated` with none. Software that turns termination on or off
    * should use this, not `write_rxctl`, so the threshold follows. Lane 19, the
    * N clock bump, has no `VREF`; the write is ignored there.
    */
  def formatSetRxTerminationFn(): String = {
    val body = new StringBuilder
    body.append(
      f.formatFnCall(
        "write_rxctl",
        args = Seq("lane", f.formatConstantRef("rxctlResOnOfs"), "legs")
      )
    )
    body.append(
      f.formatFnCall(
        "set_rx_vref",
        args = Seq(
          "lane",
          s"(legs != ${f.formatLong(0)}) ? " +
            s"${f.formatConstantRef("rxVrefTerminated")} : " +
            f.formatConstantRef("rxVrefUnterminated")
        )
      )
    )
    f.formatFn(
      "set_rx_termination",
      body.toString,
      args = Seq(Arg("lane", Datatype.Long), Arg("legs", Datatype.Long))
    )
  }

  /** Puts every lane's TX and RX seed back to its reset value, a different one
    * per lane (`PhyTest.defaultLfsrSeed`). Both dies of a link then agree on
    * every lane, and no two lanes send the same stream. The receiver scores
    * what it gets against the pattern it expects and counts the bits that
    * differ.
    *
    * Every lane is seeded, not just the one under test: the receiver frames on
    * the valid waveform, so the other lanes must stay readable for it to keep
    * framing. The seed registers keep their value across `reset_fsms`, which
    * reseeds from them, so a sweep seeds once and reruns as often as needed.
    */
  def formatSeedLfsrsFn(): String = {
    val seedLoop = new StringBuilder
    val seed = s"(${f.formatConstantRef("trainLfsrSeed")} + i * " +
      s"${f.formatConstantRef("lfsrSeedLaneStep")})"
    seedLoop.append(
      f.formatWriteReg(
        "regDrv",
        s"${f.formatConstantRef("txLfsrSeed")} + i * ${f.formatConstantRef("txLfsrSeedWidth")}",
        seed
      )
    )
    seedLoop.append(
      f.formatWriteReg(
        "regDrv",
        s"${f.formatConstantRef("rxLfsrSeed")} + i * ${f.formatConstantRef("rxLfsrSeedWidth")}",
        seed
      )
    )
    f.formatFn(
      "seed_lfsrs",
      f.formatForLoop(
        "i",
        PhyTest.numTestLanes(params.numLanes),
        seedLoop.toString
      )
    )
  }

  /** Runs `packets` packets of the LFSR pattern across the mainband and waits
    * for the receiver to score them. Call `seed_lfsrs` first.
    *
    * The wait is bounded, not a spin on `rxPacketsReceived`. A training sweep
    * visits codes where the lane receives nothing, and a spin would hang on the
    * first one instead of scoring it.
    */
  /** Waits, bounded, until the RX has handed over `Codegen.rxSettleWords` idle
    * words: its datapath reset has released. See `run_lfsr`. `who` names the
    * caller in the message printed if it never does. Idle words also stop
    * counting once the RX starts recording, so if it has packets already, a set
    * bit on an idle valid lane started it before the partner sent, and the
    * message says so rather than blaming the clock. `early` and `none` say what
    * to check in each case.
    */
  private def formatRxSettle(
      who: String,
      early: String = "a set bit on idle valid (see rxValidStartThreshold)",
      none: String = "no forwarded clock is arriving (see clkMeterRxDiv)"
  ): String = {
    val settle = new StringBuilder
    locally {
      settle.append(f.formatDeclare("settle_w"))
      settle.append(f.formatDeclare("settle_p"))
      settle.append(f.formatAssign("settle_w", f.formatLong(0)))
      val poll = new StringBuilder
      poll.append(
        f.formatReadReg(
          "regDrv",
          "settle_w",
          f.formatConstantRef("rxIdleWordsObserved"),
          declareVar = false
        )
      )
      poll.append(
        f.formatIfStmt(s"settle_w >= ${Codegen.rxSettleWords}", f.breakStmt())
      )
      settle.append(f.formatForLoop("s", Codegen.rxSettleTries, poll.toString))
      val stuck = new StringBuilder
      stuck.append(
        f.formatReadReg(
          "regDrv",
          "settle_p",
          f.formatConstantRef("rxPacketsReceived"),
          declareVar = false
        )
      )
      stuck.append(
        f.formatIfStmt(
          s"settle_p != ${f.formatLong(0)}",
          f.formatPrintStmt(
            s"$who: the RX started recording before the partner sent: $early"
          )
        )
      )
      stuck.append(
        f.formatIfStmt(
          s"settle_p == ${f.formatLong(0)}",
          f.formatPrintStmt(
            s"$who: the RX is handing over no words; $none"
          )
        )
      )
      settle.append(
        f.formatIfStmt(s"settle_w < ${Codegen.rxSettleWords}", stuck.toString)
      )
    }
    f.formatBlock(settle.toString)
  }

  /** Waits, bounded, while `rxPacketsReceived` climbs towards `packets` (a
    * variable or argument of the caller). See `Codegen.packetStallReads`.
    */
  private def formatWaitPackets(who: String): String = {
    // Wait while packets are still arriving rather than for a fixed number of
    // reads: see `Codegen.packetStallReads`.
    val wait = new StringBuilder
    locally {
      wait.append(f.formatDeclare("r"))
      wait.append(f.formatDeclare("prev"))
      wait.append(f.formatDeclare("stalls"))
      wait.append(f.formatAssign("r", f.formatLong(0)))
      wait.append(f.formatAssign("prev", s"~${f.formatLong(0)}"))
      wait.append(f.formatAssign("stalls", f.formatLong(0)))
      val pollBody = new StringBuilder
      pollBody.append(
        f.formatReadReg(
          "regDrv",
          "r",
          f.formatConstantRef("rxPacketsReceived"),
          declareVar = false
        )
      )
      pollBody.append(f.formatIfStmt("r >= packets", f.breakStmt()))
      pollBody.append(
        f.formatIfStmt(
          "r != prev || r == 0",
          f.formatAssign("stalls", f.formatLong(0))
        )
      )
      pollBody.append(
        f.formatIfStmt(
          "r == prev && r != 0",
          f.formatAssign("stalls", s"stalls + ${f.formatLong(1)}")
        )
      )
      pollBody.append(f.formatAssign("prev", "r"))
      pollBody.append(
        f.formatIfStmt(s"stalls >= ${Codegen.packetStallReads}", f.breakStmt())
      )
      wait.append(
        f.formatForLoop("w", Codegen.trainPollTries, pollBody.toString)
      )
      wait.append(
        f.formatIfStmt(
          "r < packets",
          f.formatPrintStmt(
            s"$who: the receiver stopped short of the packets asked for"
          )
        )
      )
    }
    f.formatBlock(wait.toString)
  }

  /** Prints `phy_test_clock_slow <who> <PHY test meter> <divided meter>` if the
    * PHY test clock is not at least about 3 % faster than the divided clock
    * `meter` names (bring-up guide 1.3): PhyTest then loses words, which read
    * as bit errors. A sending die's lost words show only in its own
    * `txTestFifoUnderflow`, which the partner's report can't see, so each die
    * checks its own clock before a run. Both meters are in the clock register
    * block, which always answers. A stopped divided clock passes here; the wait
    * that follows reports it.
    */
  private def formatPhyTestClockCheck(who: String, meter: String): String = {
    val sb = new StringBuilder
    sb.append(f.formatDeclare("ck_pt"))
    sb.append(f.formatDeclare("ck_div"))
    sb.append(
      f.formatReadReg(
        "regDrv",
        "ck_pt",
        f.formatConstantRef("clkMeterPhyTest"),
        declareVar = false
      )
    )
    sb.append(
      f.formatReadReg(
        "regDrv",
        "ck_div",
        f.formatConstantRef(meter),
        declareVar = false
      )
    )
    sb.append(
      f.formatIfStmt(
        s"ck_pt * ${f.formatLong(32)} <= ck_div * ${f.formatLong(33)}",
        f.formatPrintValues(s"phy_test_clock_slow $who", Seq("ck_pt", "ck_div"))
      )
    )
    f.formatBlock(sb.toString)
  }

  def formatRunLfsrFn(): String = {
    val body = new StringBuilder
    body.append(formatPhyTestClockCheck("run_lfsr", "clkMeterTxDiv"))
    // The target and modes before `reset_fsms`, whose datapath reset a target
    // change needs.
    body.append(
      formatWriteNamedReg(
        "testTarget",
        f.formatConstantRef("testTargetMainband")
      )
    )
    body.append(
      formatWriteNamedReg("txTestMode", f.formatConstantRef("txTestModeLfsr"))
    )
    body.append(
      formatWriteNamedReg("txDataMode", f.formatConstantRef("dataModeFinite"))
    )
    // The receiver also stops at `packets`. Otherwise it would keep scoring
    // the idle zeros sent after the TX finishes against its own LFSR, and
    // every sweep point would show the same few errors whatever its code.
    body.append(
      formatWriteNamedReg("rxDataMode", f.formatConstantRef("dataModeFinite"))
    )
    body.append(formatWriteNamedReg("rxPacketsToReceive", "packets"))
    body.append(formatWriteNamedReg("txPacketsToSend", "packets"))
    body.append(f.formatFnCall("reset_fsms"))
    // Wait for the RX datapath to leave reset before the TX starts.
    //
    // `rxDatapathRst` is released through a synchronizer on the RX divided
    // clock, so the release takes twice as long at /2 and four times at /4.
    // The register writes before `tx_execute` take a fixed time, so at divided
    // rates the burst can start before the RX hands over any words. The RX
    // then misses the idle-to-valid transition, aligns on a mid-pattern word,
    // and every lane reads errors at every phase. Waiting on idle words works
    // at every rate.
    body.append(formatRxSettle("run_lfsr"))
    body.append(formatWriteNamedReg("txExecute", f.formatLong(1)))

    body.append(formatWaitPackets("run_lfsr"))

    f.formatFn(
      "run_lfsr",
      body.toString,
      args = Seq(Arg("packets", Datatype.Long))
    )
  }

  /** The receiving die's half of an LFSR run between two dies (bring-up guide
    * step 7, topology B): mainband target, `packets` packets to score (0 scores
    * until stopped), the RX datapath and FSM reset, then waits until the RX
    * hands over words. Call `seed_lfsrs` on both dies first, then this on the
    * receiver before `tx_send_lfsr` on the transmitter.
    */
  def formatRxArmLfsrFn(): String = {
    val body = new StringBuilder
    body.append(formatPhyTestClockCheck("rx_arm_lfsr", "clkMeterRxDiv"))
    body.append(
      formatWriteNamedReg(
        "testTarget",
        f.formatConstantRef("testTargetMainband")
      )
    )
    body.append(
      formatWriteNamedReg(
        "rxDataMode",
        s"(packets == ${f.formatLong(0)}) ? " +
          s"${f.formatConstantRef("dataModeInfinite")} : " +
          f.formatConstantRef("dataModeFinite")
      )
    )
    body.append(formatWriteNamedReg("rxPacketsToReceive", "packets"))
    body.append(formatWriteNamedReg("rxDatapathRst", f.formatLong(1)))
    body.append(formatWriteNamedReg("rxFsmRst", f.formatLong(1)))
    body.append(formatRxSettle("rx_arm_lfsr"))
    f.formatFn(
      "rx_arm_lfsr",
      body.toString,
      args = Seq(Arg("packets", Datatype.Long))
    )
  }

  /** The transmitting die's half: `packets` packets of each lane's LFSR (0
    * sends until `txFsmRst`). Arm the receiver with `rx_arm_lfsr` first.
    */
  def formatTxSendLfsrFn(): String = {
    val body = new StringBuilder
    body.append(formatPhyTestClockCheck("tx_send_lfsr", "clkMeterTxDiv"))
    body.append(
      formatWriteNamedReg(
        "testTarget",
        f.formatConstantRef("testTargetMainband")
      )
    )
    body.append(
      formatWriteNamedReg("txTestMode", f.formatConstantRef("txTestModeLfsr"))
    )
    body.append(
      formatWriteNamedReg(
        "txDataMode",
        s"(packets == ${f.formatLong(0)}) ? " +
          s"${f.formatConstantRef("dataModeInfinite")} : " +
          f.formatConstantRef("dataModeFinite")
      )
    )
    body.append(formatWriteNamedReg("txPacketsToSend", "packets"))
    body.append(formatWriteNamedReg("txFsmRst", f.formatLong(1)))
    body.append(formatWriteNamedReg("txExecute", f.formatLong(1)))
    f.formatFn(
      "tx_send_lfsr",
      body.toString,
      args = Seq(Arg("packets", Datatype.Long))
    )
  }

  /** Waits, bounded, until the receiver has scored `packets` packets or they
    * stop arriving.
    */
  def formatRxWaitPacketsFn(): String =
    f.formatFn(
      "rx_wait_packets",
      formatWaitPackets("rx_wait_packets"),
      args = Seq(Arg("packets", Datatype.Long))
    )

  /** Waits until the receiver has scored `packets` packets or they stop
    * arriving, however long the run takes. `rx_wait_packets` reads the count at
    * most `trainPollTries` times (about 14 us at a 500 MHz chip clock), which
    * cuts a long run short at /2 and /4. This one bounds the reads only until
    * the first packet arrives, then waits while the count climbs.
    */
  def formatRxWaitRunFn(): String = {
    val body = new StringBuilder
    for (v <- Seq("r", "prev", "stalls", "w")) body.append(f.formatDeclare(v))
    for (v <- Seq("r", "prev", "stalls", "w"))
      body.append(f.formatAssign(v, f.formatLong(0)))
    val poll = new StringBuilder
    poll.append(
      f.formatReadReg(
        "regDrv",
        "r",
        f.formatConstantRef("rxPacketsReceived"),
        declareVar = false
      )
    )
    poll.append(
      f.formatAssign(
        "stalls",
        s"(r == prev && r != ${f.formatLong(0)}) ? " +
          s"stalls + ${f.formatLong(1)} : ${f.formatLong(0)}"
      )
    )
    poll.append(f.formatAssign("prev", "r"))
    poll.append(f.formatAssign("w", s"w + ${f.formatLong(1)}"))
    body.append(
      f.formatWhileLoop(
        s"r < packets && stalls < ${Codegen.packetStallReads} && " +
          s"(r != ${f.formatLong(0)} || w < ${Codegen.trainPollTries})",
        poll.toString
      )
    )
    body.append(
      f.formatIfStmt(
        "r < packets",
        f.formatPrintStmt(
          "rx_wait_run: the receiver stopped short of the packets asked for"
        )
      )
    )
    f.formatFn(
      "rx_wait_run",
      body.toString,
      args = Seq(Arg("packets", Datatype.Long))
    )
  }

  /** Sorts one lane after the misstart and slip screen (bring-up guide, step 8)
    * from two runs of `packets` packets: a normal run's errors in its three
    * framings (`nominal`, `early`, `late`, as `rx_report_errors` prints them)
    * and an auto-seeded run's nominal errors (`autoSeeded`, `rxAutoSeed` = 1).
    * Half wrong is a quarter of the lane's bits or more; none is under 1/64:
    *
    *   - `screenBroken`: half wrong even auto-seeded. Broken or dead: repeat
    *     the auto-seeded run to rule out a bit error in a seed packet;
    *     `rxSelfSync` tells broken (errors) from dead (clean).
    *   - `screenClean`: no error in either run.
    *   - `screenSlipped`: half wrong nominally, none early or late: a UI off.
    *   - `screenMisstart`: none auto-seeded, half wrong in every framing. One
    *     such lane is a divider misstart (`reset_dividers`, then screen again);
    *     every lane, the framing or the seeds.
    *   - `screenMargin`: anything else, a few errors: margin, at the UIs
    *     `rxErrPosMask` shows.
    */
  def formatScreenClassFn(): String = {
    val body = new StringBuilder
    for (v <- Seq("nbits", "half", "few", "cls"))
      body.append(f.formatDeclare(v))
    body.append(f.formatAssign("nbits", s"packets * ${Phy.SerdesRatio}"))
    body.append(f.formatAssign("half", "nbits / 4"))
    body.append(f.formatAssign("few", "nbits / 64"))
    body.append(f.formatAssign("cls", f.formatConstantRef("screenMargin")))
    // Least likely first: each later test overrides
    for (
      (cond, cls) <- Seq(
        "nominal >= half && early >= half && late >= half && autoSeeded <= few" -> "screenMisstart",
        "nominal >= half && (early <= few || late <= few)" -> "screenSlipped",
        "nominal == 0 && autoSeeded == 0" -> "screenClean",
        "autoSeeded >= half" -> "screenBroken"
      )
    )
      body.append(
        f.formatIfStmt(cond, f.formatAssign("cls", f.formatConstantRef(cls)))
      )
    f.formatPureFn(
      "screen_class",
      body.toString,
      Seq("packets", "nominal", "early", "late", "autoSeeded").map(
        Arg(_, Datatype.Long)
      ),
      "cls"
    )
  }

  /** Prints the receiver's counts, read together under `rxPauseCounters`: one
    * `rx_report <tag> <packets> <overflow>` line, then one `rx_lane <tag>
    * <lane> <nominal> <early> <late>` line per scored lane. A lane's bits are
    * `packets` times the serdes ratio, so its bit error ratio is nominal /
    * (packets x ratio). `tag` labels the point, so a sweep can be read back
    * from the log.
    */
  def formatRxReportErrorsFn(): String = {
    val body = new StringBuilder
    body.append(formatWriteNamedReg("rxPauseCounters", f.formatLong(1)))
    val counts = new StringBuilder
    for (v <- Seq("pk", "ovf", "nom", "ear", "lat"))
      counts.append(f.formatDeclare(v))
    counts.append(
      f.formatReadReg(
        "regDrv",
        "pk",
        f.formatConstantRef("rxPacketsReceived"),
        declareVar = false
      )
    )
    counts.append(
      f.formatReadReg(
        "regDrv",
        "ovf",
        f.formatConstantRef("rxTestFifoOverflow"),
        declareVar = false
      )
    )
    counts.append(f.formatPrintValues("rx_report", Seq("tag", "pk", "ovf")))
    val lane = new StringBuilder
    for (
      (v, reg) <- Seq(
        "nom" -> "rxBitErrors",
        "ear" -> "rxBitErrorsEarly",
        "lat" -> "rxBitErrorsLate"
      )
    )
      lane.append(
        f.formatReadReg(
          "regDrv",
          v,
          s"${f.formatConstantRef(reg)} + l * ${f.formatConstantRef(reg + "Width")}",
          declareVar = false
        )
      )
    lane.append(
      f.formatPrintValues("rx_lane", Seq("tag", "l", "nom", "ear", "lat"))
    )
    counts.append(
      f.formatForLoop(
        "l",
        PhyTest.numTestLanes(params.numLanes),
        lane.toString
      )
    )
    body.append(f.formatBlock(counts.toString))
    body.append(formatWriteNamedReg("rxPauseCounters", f.formatLong(0)))
    f.formatFn(
      "rx_report_errors",
      body.toString,
      args = Seq(Arg("tag", Datatype.Long))
    )
  }

  /** The sending die's counterpart of `rx_report_errors`: one `tx_report <tag>
    * <packets sent> <TX underflow>` line. The underflow flag is sticky since
    * this die's last TX datapath reset (`reset_fsms`, `reset_datapath`); a 1
    * means a run's queue ran dry mid-run, and its partner scored idle words
    * instead, which its own report can't tell from bit errors.
    */
  def formatTxReportFn(): String = {
    val body = new StringBuilder
    for (v <- Seq("sent", "unf")) body.append(f.formatDeclare(v))
    body.append(
      f.formatReadReg(
        "regDrv",
        "sent",
        f.formatConstantRef("txPacketsSent"),
        declareVar = false
      )
    )
    body.append(
      f.formatReadReg(
        "regDrv",
        "unf",
        f.formatConstantRef("txTestFifoUnderflow"),
        declareVar = false
      )
    )
    body.append(f.formatPrintValues("tx_report", Seq("tag", "sent", "unf")))
    f.formatFn(
      "tx_report",
      f.formatBlock(body.toString),
      args = Seq(Arg("tag", Datatype.Long))
    )
  }

  /** Prints the track lane's counters, read under `trackCntHold`, as `track
    * <tag> <ones> <zeros> <ones on even UIs>`, then clears them. With the
    * partner sending a clock on track (`txTrackClk`), all its ones on one edge
    * mean both sampling edges sit inside track's UIs; a split means an edge is
    * crossing a transition (bring-up guide step 9, "Phase without framing").
    */
  def formatReportTrackFn(): String = {
    val body = new StringBuilder
    body.append(formatWriteNamedReg("trackCntHold", f.formatLong(1)))
    val counts = new StringBuilder
    for (v <- Seq("ones", "zeros", "even")) counts.append(f.formatDeclare(v))
    for (
      (v, reg) <- Seq(
        "ones" -> "trackOnes",
        "zeros" -> "trackZeros",
        "even" -> "trackOnesEven"
      )
    )
      counts.append(
        f.formatReadReg(
          "regDrv",
          v,
          f.formatConstantRef(reg),
          declareVar = false
        )
      )
    counts.append(
      f.formatPrintValues("track", Seq("tag", "ones", "zeros", "even"))
    )
    body.append(f.formatBlock(counts.toString))
    body.append(formatWriteNamedReg("trackCntRst", f.formatLong(1)))
    body.append(formatWriteNamedReg("trackCntHold", f.formatLong(0)))
    f.formatFn(
      "report_track",
      body.toString,
      args = Seq(Arg("tag", Datatype.Long))
    )
  }

  /** A thermometer code of `taps` ones, all 64 from 64 up. */
  private def formatThermometer(taps: String): String =
    s"((($taps) >= ${f.formatLong(64)}) ? ~${f.formatLong(0)} : " +
      s"((${f.formatLong(1)} << ($taps)) - ${f.formatLong(1)}))"

  /** Reads `psijTrackerCode` until two reads in a row agree, at most
    * `Codegen.psijCodeReads` reads, leaving the last in `out` and `ok` at 1 if
    * two agreed. The caller declares both.
    */
  private def formatPsijCodeRead(out: String, ok: String): String = {
    val reg = f.formatConstantRef("psijTrackerCode")
    val sb = new StringBuilder
    sb.append(f.formatDeclare("prev"))
    sb.append(f.formatReadReg("regDrv", "prev", reg, declareVar = false))
    sb.append(f.formatAssign(out, "prev"))
    sb.append(f.formatAssign(ok, f.formatLong(0)))
    val read = new StringBuilder
    read.append(f.formatReadReg("regDrv", out, reg, declareVar = false))
    read.append(
      f.formatIfStmt(
        s"$out == prev",
        f.formatAssign(ok, f.formatLong(1)) + f.breakStmt()
      )
    )
    read.append(f.formatAssign("prev", out))
    sb.append(f.formatForLoop("r", Codegen.psijCodeReads - 1, read.toString))
    f.formatBlock(sb.toString)
  }

  /** `psijTrackerEarly` with the reference delay on `code` (a thermometer
    * code), into `out` (declared by the caller): one read thrown away, then the
    * majority of three, as the bit toggles near the detector's edge.
    */
  private def formatPsijEarlyAt(code: String, out: String): String = {
    val reg = f.formatConstantRef("psijTrackerEarly")
    val sb = new StringBuilder
    sb.append(formatWriteNamedReg("psijTrackerDelay", code))
    sb.append(f.formatWaitCycles(Codegen.psijSettleCycles))
    val vote = new StringBuilder
    for (v <- Seq("v0", "v1", "v2")) vote.append(f.formatDeclare(v))
    for (v <- Seq("v0", "v0", "v1", "v2"))
      vote.append(f.formatReadReg("regDrv", v, reg, declareVar = false))
    vote.append(
      f.formatAssign(
        out,
        s"((v0 & v1) | (v0 & v2) | (v1 & v2)) & ${f.formatLong(1)}"
      )
    )
    sb.append(f.formatBlock(vote.toString))
    sb.toString
  }

  /** Prints the PSIJ tracker's code as `psij_code <tag> <code>`, read until two
    * reads in a row agree (`Codegen.psijCodeReads` at most; `psij_code
    * unsettled <tag> <last read>` if none do). The code's bits cross to the
    * register clock one by one, so a single read during a change can mix two
    * codes.
    */
  def formatPsijReadCodeFn(): String = {
    val body = new StringBuilder
    body.append(f.formatDeclare("code"))
    body.append(f.formatDeclare("ok"))
    body.append(formatPsijCodeRead("code", "ok"))
    body.append(
      f.formatIfStmt("ok", f.formatPrintValues("psij_code", Seq("tag", "code")))
    )
    body.append(
      f.formatIfStmt(
        s"ok == ${f.formatLong(0)}",
        f.formatPrintValues("psij_code unsettled", Seq("tag", "code"))
      )
    )
    f.formatFn(
      "psij_read_code",
      body.toString,
      args = Seq(Arg("tag", Datatype.Long))
    )
  }

  /** Brings up the PSIJ tracker on RX lane `lane` and closes its loop at `gain`
    * (bring-up guide, section 9, PSIJ tracking), with the link set up and the
    * RX clock running:
    *
    *   - Loop open, on `lane`'s `Dctrl` count, `Codegen.psijMidCode` taps.
    *   - The reference divider on phase 0 and reset, for a known start.
    *   - `psijTrackerEarly` at 0 and 64 reference delay taps. If they agree,
    *     neither edge of the replica's divided clock is in reach: step the
    *     reference divider up one phase (half an RX clock period later) and
    *     look again, through all `Codegen.psijRefPhases`.
    *   - Bisect for the tap where `early` flips. The sign is `early` at 0 taps:
    *     1 is the replica's falling edge.
    *   - With the loop still open, the reference delay on the first tap past
    *     the flip, the sign and `gain`; then the loop closed, and the code read
    *     until two reads agree.
    *
    * Prints `psij_bring_up locked <phase> <tap> <sign> <code>`, or `unsettled`
    * for `locked` if no two code reads agreed. It prints `psij_bring_up FAIL
    * ...` and leaves the loop open if `psijTrackerRst` is set or no phase
    * brought an edge in reach; a link without the tracker reads `early` 0
    * throughout, so it ends there too.
    */
  def formatPsijBringUpFn(): String = {
    val zero = f.formatLong(0)
    val one = f.formatLong(1)
    val body = new StringBuilder
    for (v <- Seq("held", "e0", "e64", "em", "a", "b", "mid", "n", "found"))
      body.append(f.formatDeclare(v))
    for (v <- Seq("code", "ok")) body.append(f.formatDeclare(v))
    body.append(
      f.formatReadReg(
        "regDrv",
        "held",
        f.formatConstantRef("psijTrackerRst"),
        declareVar = false
      )
    )
    body.append(
      f.formatIfStmt(
        s"held != $zero",
        f.formatPrintStmt("psij_bring_up FAIL: psijTrackerRst holds the code")
      )
    )

    val run = new StringBuilder
    run.append(formatWriteNamedReg("psijTrackerAutoEn", zero))
    run.append(
      f.formatFnCall(
        "set_rx_delay",
        Seq("lane", f.formatLong(Codegen.psijMidCode.toLong))
      )
    )
    run.append(formatWriteNamedReg("psijTrackerRefDivSel", zero))
    run.append(formatWriteNamedReg("psijTrackerRefDivRst", one))
    run.append(formatWriteNamedReg("psijTrackerRefDivRst", zero))
    run.append(f.formatAssign("found", zero))
    val look = new StringBuilder
    look.append(f.formatAssign("n", "k"))
    look.append(
      formatWriteNamedReg(
        "psijTrackerRefDivSel",
        s"n ^ (n >> ${f.formatLong(1)})"
      )
    )
    look.append(f.formatWaitCycles(Codegen.psijPhaseSettleCycles))
    look.append(
      f.formatForLoop(
        "r",
        Codegen.psijPhaseSettleReads,
        f.formatReadReg(
          "regDrv",
          "em",
          f.formatConstantRef("psijTrackerEarly"),
          declareVar = false
        )
      )
    )
    look.append(formatPsijEarlyAt(zero, "e0"))
    look.append(formatPsijEarlyAt(f.formatLong(-1L), "e64"))
    look.append(
      f.formatIfStmt(
        "e0 != e64",
        f.formatAssign("found", one) + f.breakStmt()
      )
    )
    run.append(f.formatForLoop("k", Codegen.psijRefPhases, look.toString))
    run.append(
      f.formatIfStmt(
        s"found == $zero",
        f.formatPrintStmt(
          "psij_bring_up FAIL: no replica edge in reach at any reference phase"
        )
      )
    )

    val lock = new StringBuilder
    lock.append(f.formatAssign("a", zero))
    lock.append(f.formatAssign("b", f.formatLong(64)))
    val bisect = new StringBuilder
    bisect.append(f.formatAssign("mid", s"(a + b) / ${f.formatLong(2)}"))
    bisect.append(formatPsijEarlyAt(formatThermometer("mid"), "em"))
    bisect.append(f.formatIfStmt("em == e0", f.formatAssign("a", "mid")))
    bisect.append(f.formatIfStmt("em != e0", f.formatAssign("b", "mid")))
    lock.append(f.formatWhileLoop(s"b - a > $one", bisect.toString))
    lock.append(formatWriteNamedReg("psijTrackerDelay", formatThermometer("b")))
    lock.append(formatWriteNamedReg("psijTrackerEarlyInvert", "e0"))
    lock.append(formatWriteNamedReg("psijTrackerGain", "gain"))
    lock.append(formatWriteNamedReg("psijTrackerAutoEn", one))
    lock.append(f.formatWaitCycles(Codegen.psijLockCycles))
    lock.append(formatPsijCodeRead("code", "ok"))
    lock.append(
      f.formatIfStmt(
        "ok",
        f.formatPrintValues(
          "psij_bring_up locked",
          Seq("n", "b", "e0", "code")
        )
      )
    )
    lock.append(
      f.formatIfStmt(
        s"ok == $zero",
        f.formatPrintValues(
          "psij_bring_up unsettled",
          Seq("n", "b", "e0", "code")
        )
      )
    )
    run.append(f.formatIfStmt(s"found != $zero", lock.toString))
    body.append(f.formatIfStmt(s"held == $zero", run.toString))
    f.formatFn(
      "psij_bring_up",
      body.toString,
      args = Seq(Arg("lane", Datatype.Long), Arg("gain", Datatype.Long))
    )
  }

  /** Sets this die's forwarded clock phase as the hand-over will have it, for
    * the gated-clock check (bring-up guide, step 11): the TX gate's edge select
    * first, then the coarse phase and the global delay, applied with the TX and
    * RX clocks gated, then the dividers restarted and the clocks reopened, as
    * `setup_ucie_digital` does. The TX gate picks which TX clock pulse the
    * quadrature clock starts with when it reopens, so each call makes that
    * choice afresh: call it again to repeat a point.
    */
  def formatSetFwdClkPhaseFn(): String = {
    val body = new StringBuilder
    body.append(f.formatFnCall("set_clk_en", args = Seq(f.formatLong(0))))
    body.append(f.formatFnCall("set_rx_clk_en", args = Seq(f.formatLong(0))))
    body.append(formatWriteNamedReg("clkGateEdgeSel", "edge_sel"))
    body.append(formatWriteNamedReg("txClkPhase", "coarse"))
    body.append(
      formatWriteNamedReg(
        "clkPhaseSel",
        s"((taps >= 64) ? ~${f.formatLong(0)} : " +
          s"((${f.formatLong(1)} << taps) - ${f.formatLong(1)}))"
      )
    )
    body.append(f.formatFnCall("apply_clk_cfg"))
    body.append(f.formatFnCall("reset_dividers"))
    body.append(f.formatFnCall("set_clk_en", args = Seq(f.formatLong(1))))
    body.append(f.formatFnCall("set_rx_clk_en", args = Seq(f.formatLong(1))))
    f.formatFn(
      "set_fwd_clk_phase",
      body.toString,
      args = Seq(
        Arg("edge_sel", Datatype.Long),
        Arg("coarse", Datatype.Long),
        Arg("taps", Datatype.Long)
      )
    )
  }

  /** The receiving die's half of a gated-clock check: burst mode, so the idle
    * packets between bursts are skipped, then `rx_arm_lfsr`. Call it while the
    * partner's forwarded clock runs (after its `gate_check_tx_done`): the RX
    * datapath reset releases only on clock edges.
    */
  def formatGateCheckRxArmFn(): String = {
    val body = new StringBuilder
    body.append(formatWriteNamedReg("rxBurstMode", f.formatLong(1)))
    body.append(f.formatFnCall("rx_arm_lfsr", args = Seq("packets")))
    f.formatFn(
      "gate_check_rx_arm",
      body.toString,
      args = Seq(Arg("packets", Datatype.Long))
    )
  }

  /** The transmitting die's half of a gated-clock check: `packets` LFSR packets
    * in bursts of `Codegen.gateCheckBurstPackets`,
    * `Codegen.gateCheckIdlePackets` idle packets apart, then waits for the TX
    * to finish.
    *
    * `gating` 1 gates the forwarded clock as the UCIe controller does around
    * its training bursts: no preamble, parked low, and three packets of
    * postamble, which this RX needs (section 8.2). 2 parks high and low in
    * turn, as the controller does in ACTIVE in strobe mode. 0 runs the same
    * bursts with the clock running, which tells a sample on a data edge from a
    * first edge that misses the burst's first UI. The clock parks before the
    * first burst, so every burst starts from a park. Arm the partner's receiver
    * with `gate_check_rx_arm` first, and call `gate_check_tx_done` after its
    * `gate_check_report`.
    */
  def formatGateCheckTxSendFn(): String = {
    val body = new StringBuilder
    // The TX underflow flag before the run, so a run that sets it can be told
    // from one an earlier run left set.
    body.append(f.formatDeclare("unf0"))
    body.append(formatPhyTestClockCheck("gate_check_tx_send", "clkMeterTxDiv"))
    body.append(
      f.formatReadReg(
        "regDrv",
        "unf0",
        f.formatConstantRef("txTestFifoUnderflow"),
        declareVar = false
      )
    )
    body.append(
      formatWriteNamedReg(
        "testTarget",
        f.formatConstantRef("testTargetMainband")
      )
    )
    body.append(
      formatWriteNamedReg("txTestMode", f.formatConstantRef("txTestModeLfsr"))
    )
    body.append(
      formatWriteNamedReg("txDataMode", f.formatConstantRef("dataModeFinite"))
    )
    body.append(formatWriteNamedReg("txPacketsToSend", "packets"))
    body.append(
      formatWriteNamedReg(
        "txBurstPackets",
        f.formatLong(Codegen.gateCheckBurstPackets.toLong)
      )
    )
    body.append(
      formatWriteNamedReg(
        "txIdlePackets",
        f.formatLong(Codegen.gateCheckIdlePackets.toLong)
      )
    )
    body.append(formatWriteNamedReg("txClkPreamble", f.formatLong(0)))
    body.append(
      formatWriteNamedReg(
        "txClkPostamble",
        f.formatLong(
          (Codegen.controllerClkPostambleUi / PhyTest.ClkPostambleUi).toLong
        )
      )
    )
    body.append(
      formatWriteNamedReg(
        "txClkParkAlternate",
        s"(gating == ${f.formatLong(2)}) ? ${f.formatLong(1)} : ${f.formatLong(0)}"
      )
    )
    body.append(formatWriteNamedReg("txFsmRst", f.formatLong(1)))
    body.append(
      formatWriteNamedReg(
        "txClkGate",
        s"(gating != ${f.formatLong(0)}) ? ${f.formatLong(1)} : ${f.formatLong(0)}"
      )
    )
    // Long enough for the clock to park first, at any rate
    body.append(f.formatFnCall("wait_tx_gate"))
    body.append(formatWriteNamedReg("txExecute", f.formatLong(1)))
    val done = new StringBuilder
    locally {
      done.append(f.formatDeclare("st"))
      done.append(f.formatAssign("st", f.formatLong(0)))
      val poll = new StringBuilder
      poll.append(
        f.formatReadReg(
          "regDrv",
          "st",
          f.formatConstantRef("txTestState"),
          declareVar = false
        )
      )
      poll.append(
        f.formatIfStmt(
          s"st == ${f.formatConstantRef("txTestStateDone")}",
          f.breakStmt()
        )
      )
      done.append(f.formatForLoop("w", Codegen.trainPollTries, poll.toString))
      done.append(
        f.formatIfStmt(
          s"st != ${f.formatConstantRef("txTestStateDone")}",
          f.formatPrintStmt("gate_check_tx_send: the TX never finished")
        )
      )
      // A queue that ran dry split a burst, which the partner's report can't
      // see.
      done.append(
        f.formatReadReg(
          "regDrv",
          "st",
          f.formatConstantRef("txTestFifoUnderflow"),
          declareVar = false
        )
      )
      done.append(
        f.formatIfStmt(
          s"st != ${f.formatLong(0)} && unf0 == ${f.formatLong(0)}",
          f.formatPrintStmt(
            "gate_check_tx_send: the TX queue ran dry mid-run (PHY test clock too slow, or txQueueLimit too low)"
          )
        )
      )
    }
    body.append(f.formatBlock(done.toString))
    f.formatFn(
      "gate_check_tx_send",
      body.toString,
      args = Seq(Arg("packets", Datatype.Long), Arg("gating", Datatype.Long))
    )
  }

  /** The receiving die's verdict on a gated-clock check, after the partner's
    * `gate_check_tx_send` has returned: prints `gate_check <tag> <whole>
    * <packets> <lanes> <overflow>`, the packets received, how many of the data
    * lanes, valid and track had a bit error, and the RX FIFO overflow flag.
    * `whole` is 1 when all `packets` arrived with no error and no overflow:
    * every burst arrived whole, so the first edge after each park sampled the
    * burst's first UI. A clock that trails by more than that loses the first UI
    * of every burst: the run misframes, and its packets read wrong or go
    * uncounted. Then takes the RX out of burst mode.
    */
  def formatGateCheckReportFn(): String = {
    val body = new StringBuilder
    val inner = new StringBuilder
    for (v <- Seq("r", "pk", "ovf", "e", "bad", "whole"))
      inner.append(f.formatDeclare(v))
    inner.append(f.formatAssign("r", f.formatLong(0)))
    val poll = new StringBuilder
    poll.append(
      f.formatReadReg(
        "regDrv",
        "r",
        f.formatConstantRef("rxPacketsReceived"),
        declareVar = false
      )
    )
    poll.append(f.formatIfStmt("r >= packets", f.breakStmt()))
    inner.append(
      f.formatForLoop("w", Codegen.gateCheckReportReads, poll.toString)
    )
    inner.append(formatWriteNamedReg("rxPauseCounters", f.formatLong(1)))
    inner.append(
      f.formatReadReg(
        "regDrv",
        "pk",
        f.formatConstantRef("rxPacketsReceived"),
        declareVar = false
      )
    )
    inner.append(
      f.formatReadReg(
        "regDrv",
        "ovf",
        f.formatConstantRef("rxTestFifoOverflow"),
        declareVar = false
      )
    )
    inner.append(f.formatAssign("bad", f.formatLong(0)))
    val lane = new StringBuilder
    lane.append(
      f.formatReadReg(
        "regDrv",
        "e",
        s"${f.formatConstantRef("rxBitErrors")} + l * ${f.formatConstantRef("rxBitErrorsWidth")}",
        declareVar = false
      )
    )
    lane.append(
      f.formatIfStmt(
        s"e != ${f.formatLong(0)}",
        f.formatAssign("bad", s"bad + ${f.formatLong(1)}")
      )
    )
    // The data lanes, valid and track
    inner.append(
      f.formatForLoop(
        "l",
        PhyTest.trackLane(params.numLanes) + 1,
        lane.toString
      )
    )
    inner.append(formatWriteNamedReg("rxPauseCounters", f.formatLong(0)))
    inner.append(f.formatAssign("whole", f.formatLong(0)))
    inner.append(
      f.formatIfStmt(
        s"pk >= packets && bad == ${f.formatLong(0)} && ovf == ${f.formatLong(0)}",
        f.formatAssign("whole", f.formatLong(1))
      )
    )
    inner.append(
      f.formatPrintValues("gate_check", Seq("tag", "whole", "pk", "bad", "ovf"))
    )
    body.append(f.formatBlock(inner.toString))
    body.append(formatWriteNamedReg("rxBurstMode", f.formatLong(0)))
    f.formatFn(
      "gate_check_report",
      body.toString,
      args = Seq(Arg("tag", Datatype.Long), Arg("packets", Datatype.Long))
    )
  }

  /** Ends the transmitting die's half of a gated-clock check: the forwarded
    * clock running again and continuous runs, so the partner's RX can be armed.
    */
  def formatGateCheckTxDoneFn(): String = {
    val body = new StringBuilder
    body.append(formatWriteNamedReg("txClkGate", f.formatLong(0)))
    body.append(formatWriteNamedReg("txBurstPackets", f.formatLong(0)))
    body.append(formatWriteNamedReg("txIdlePackets", f.formatLong(0)))
    body.append(formatWriteNamedReg("txClkParkAlternate", f.formatLong(0)))
    f.formatFn("gate_check_tx_done", body.toString)
  }

  /** A gated-clock check on this die's TX looped to its own RX: arm, send,
    * report (`gate_check <tag> ...`) and done, as the halves above.
    */
  def formatGateCheckFn(): String = {
    val body = new StringBuilder
    body.append(f.formatFnCall("gate_check_rx_arm", args = Seq("packets")))
    body.append(
      f.formatFnCall("gate_check_tx_send", args = Seq("packets", "gating"))
    )
    body.append(
      f.formatFnCall("gate_check_report", args = Seq("tag", "packets"))
    )
    body.append(f.formatFnCall("gate_check_tx_done"))
    f.formatFn(
      "gate_check",
      body.toString,
      args = Seq(
        Arg("tag", Datatype.Long),
        Arg("packets", Datatype.Long),
        Arg("gating", Datatype.Long)
      )
    )
  }

  /** Picks the forwarded clock's phase for the UCIe controller from a sweep of
    * the gated-clock check over the global delay at one coarse phase (bring-up
    * guide, step 11). Each mask has bit `t` set if the check at `t` taps was
    * whole: `gated0` and `gated1` gated (`gating` 1 or 2) at edge select 0 and
    * 1, `running` with the clock running (`gating` 0, either edge select; all
    * ones if not swept). Only taps that are multiples of `step` count as swept.
    *
    * Takes the widest run of consecutive passing points at either edge select
    * (edge select 1 on a tie) and returns its middle, with the fields at
    * `gatePick*`: taps, edge select, the run's width in taps, and what bounds
    * each end (`gatePickEnd*`). A run bounded by `gatePickEndRace` ends where
    * that edge select's pulse choice flips, so the middle sits half the width
    * from the race. A run bounded by `gatePickEndLine` continues past the line,
    * so its middle is not a centre. 0 if no point passed.
    */
  def formatGateCheckPickFn(): String = {
    val body = new StringBuilder
    for (
      v <- Seq(
        "st",
        "len",
        "start",
        "bestLen0",
        "bestStart0",
        "bestLen1",
        "bestStart1",
        "sel",
        "bestLen",
        "bestStart",
        "first",
        "last",
        "mid",
        "lowEnd",
        "highEnd",
        "pick"
      )
    )
      body.append(f.formatDeclare(v))
    val one = f.formatLong(1)
    val zero = f.formatLong(0)
    def bit(v: String, i: String): String = s"(($v >> $i) & $one)"
    body.append(f.formatAssign("st", "step"))
    body.append(f.formatIfStmt(s"st == $zero", f.formatAssign("st", one)))
    for (e <- Seq(0, 1)) {
      body.append(f.formatAssign("len", zero))
      body.append(f.formatAssign("start", zero))
      body.append(f.formatAssign(s"bestLen$e", zero))
      body.append(f.formatAssign(s"bestStart$e", zero))
      val passed = new StringBuilder
      passed.append(
        f.formatIfStmt(s"len == $zero", f.formatAssign("start", "t"))
      )
      passed.append(f.formatAssign("len", s"len + $one"))
      val better = new StringBuilder
      better.append(f.formatAssign(s"bestLen$e", "len"))
      better.append(f.formatAssign(s"bestStart$e", "start"))
      passed.append(f.formatIfStmt(s"len > bestLen$e", better.toString))
      val point = new StringBuilder
      point.append(
        f.formatIfStmt(s"${bit(s"gated$e", "t")} != $zero", passed.toString)
      )
      point.append(
        f.formatIfStmt(
          s"${bit(s"gated$e", "t")} == $zero",
          f.formatAssign("len", zero)
        )
      )
      body.append(
        f.formatForLoop(
          "t",
          64,
          f.formatIfStmt(s"t % st == $zero", point.toString)
        )
      )
    }
    body.append(f.formatAssign("sel", one))
    body.append(f.formatAssign("bestLen", "bestLen1"))
    body.append(f.formatAssign("bestStart", "bestStart1"))
    val take0 = new StringBuilder
    take0.append(f.formatAssign("sel", zero))
    take0.append(f.formatAssign("bestLen", "bestLen0"))
    take0.append(f.formatAssign("bestStart", "bestStart0"))
    body.append(f.formatIfStmt("bestLen0 > bestLen1", take0.toString))
    body.append(f.formatAssign("pick", zero))
    val found = new StringBuilder
    found.append(f.formatAssign("first", "bestStart"))
    found.append(f.formatAssign("last", s"bestStart + (bestLen - $one) * st"))
    found.append(
      f.formatAssign(
        "mid",
        s"bestStart + ((bestLen - $one) * st) / ${f.formatLong(2)}"
      )
    )
    // The point just outside each end: none, failing with the clock running
    // too, or clean with it
    found.append(
      f.formatAssign("lowEnd", f.formatConstantRef("gatePickEndLine"))
    )
    val low = new StringBuilder
    low.append(f.formatAssign("lowEnd", f.formatConstantRef("gatePickEndData")))
    low.append(
      f.formatIfStmt(
        s"${bit("running", "(first - st)")} != $zero",
        f.formatAssign("lowEnd", f.formatConstantRef("gatePickEndRace"))
      )
    )
    found.append(f.formatIfStmt("first >= st", low.toString))
    found.append(
      f.formatAssign("highEnd", f.formatConstantRef("gatePickEndLine"))
    )
    val high = new StringBuilder
    high.append(
      f.formatAssign("highEnd", f.formatConstantRef("gatePickEndData"))
    )
    high.append(
      f.formatIfStmt(
        s"${bit("running", "(last + st)")} != $zero",
        f.formatAssign("highEnd", f.formatConstantRef("gatePickEndRace"))
      )
    )
    found.append(
      f.formatIfStmt(s"last + st <= ${f.formatLong(63)}", high.toString)
    )
    found.append(
      f.formatAssign(
        "pick",
        Seq(
          "mid" -> "gatePickTapsLsb",
          "sel" -> "gatePickEdgeBit",
          "(last - first)" -> "gatePickWidthLsb",
          "lowEnd" -> "gatePickLowEndLsb",
          "highEnd" -> "gatePickHighEndLsb",
          one -> "gatePickFoundBit"
        ).map { case (v, lsb) => s"($v << ${f.formatConstantRef(lsb)})" }
          .mkString(" | ")
      )
    )
    body.append(f.formatIfStmt(s"bestLen != $zero", found.toString))
    f.formatPureFn(
      "gate_check_pick",
      body.toString,
      Seq("running", "gated0", "gated1", "step").map(Arg(_, Datatype.Long)),
      "pick"
    )
  }

  /** `rxClkFromTxQ` = `src` with both clocks stopped across the switch: the RX
    * gate shut while the old RX clock still runs, then the TX gate, so the
    * plain mux switches between two quiet clocks.
    */
  private def formatRxClkSrc(src: Long): String = {
    val sb = new StringBuilder
    sb.append(f.formatFnCall("set_rx_clk_en", args = Seq(f.formatLong(0))))
    sb.append(f.formatFnCall("set_clk_en", args = Seq(f.formatLong(0))))
    sb.append(f.formatFnCall("wait_tx_gate"))
    sb.append(formatWriteNamedReg("rxClkFromTxQ", f.formatLong(src)))
    sb.append(f.formatFnCall("set_rx_clk_en", args = Seq(f.formatLong(1))))
    sb.append(f.formatFnCall("set_clk_en", args = Seq(f.formatLong(1))))
    sb.toString
  }

  /** Sets this die up for the clock-lane check under PhyTest (bring-up guide
    * section 8.5), after `setup_ucie`, with the clocks at 4 GT/s. TX: the clock
    * repair pattern in the pattern SRAM's track and P clock slots and zeros in
    * the rest, `Codegen.repairClkIterations` iterations a run, the P clock lane
    * sent from the SRAM (`txClkPFromSram`) and flat between runs. RX: on this
    * die's own TX clock (`rxClkFromTxQ`), since the partner's forwarded clock
    * is on trial, capturing a whole SRAM from the first word with a one on
    * track or the P clock lane. Then, per capture: `repairclk_arm` on both
    * dies, `repairclk_send` on both, `repairclk_report` on both.
    */
  def formatRepairClkSetupFn(): String = {
    val body = new StringBuilder
    val numLanes = params.numLanes
    val track = PhyTest.trackLane(numLanes)
    val clkP = PhyTest.clkPSramLane(numLanes)
    val groups = (PhyTest.numCaptureLanes(numLanes) + 3) / 4
    val rows = Codegen.repairClkRows
    // The pattern SRAM takes writes only with the TX FSM idle
    body.append(f.formatFnCall("reset_fsms"))
    for ((row, r) <- rows.zipWithIndex; g <- 0 until groups) {
      val words = (0 until 4).map { k =>
        val lane = 4 * g + k
        f.formatLong(if (lane == track || lane == clkP) row.toLong else 0L)
      }
      body.append(
        f.formatFnCall(
          "write_tx_data_chunk",
          args = Seq(f.formatLong(g.toLong), f.formatLong(r.toLong)) ++ words
        )
      )
    }
    val packets = Codegen.repairClkIterations *
      PatternDefs.clkRepairWidth / Phy.SerdesRatio
    body.append(
      formatWriteNamedReg("txManualRepeatPeriod", f.formatLong(rows.length))
    )
    body.append(formatWriteNamedReg("txPacketsToSend", f.formatLong(packets)))
    // Flat outside the pattern
    for (reg <- Seq("txClkP", "txClkN", "txTrackClk"))
      body.append(formatWriteNamedReg(reg, f.formatLong(0)))
    body.append(formatWriteNamedReg("txClkPFromSram", f.formatLong(1)))
    body.append(
      formatWriteNamedReg(
        "testTarget",
        f.formatConstantRef("testTargetMainband")
      )
    )
    body.append(
      formatWriteNamedReg("txTestMode", f.formatConstantRef("txTestModeManual"))
    )
    body.append(
      formatWriteNamedReg("txDataMode", f.formatConstantRef("dataModeFinite"))
    )
    body.append(formatRxClkSrc(1))
    body.append(
      formatWriteNamedReg(
        "rxStartMode",
        f.formatConstantRef("rxStartModeClkRepair")
      )
    )
    body.append(
      formatWriteNamedReg("rxDataMode", f.formatConstantRef("dataModeFinite"))
    )
    body.append(
      formatWriteNamedReg(
        "rxPacketsToReceive",
        f.formatConstantRef("sramPackets")
      )
    )
    body.append(formatWriteNamedReg("rxCaptureStart", f.formatLong(0)))
    f.formatFn("repairclk_setup", body.toString)
  }

  /** This die's TX quadrature clock for one point of the clock-lane check:
    * coarse phase `tx_phase` (`set_tx_phase`), `delay_taps` of the global delay
    * (`set_global_delay`) and gate edge select `edge_sel`, the fields of
    * `set_repair_clk_phase`. It moves this die's samples of the partner's
    * lanes, and the P clock pattern this die sends.
    */
  def formatRepairClkPhaseFn(): String = {
    val body = new StringBuilder
    // Before the phase (section 1.4 of the bring-up guide)
    body.append(formatWriteNamedReg("clkGateEdgeSel", "edge_sel"))
    body.append(f.formatFnCall("set_tx_phase", args = Seq("tx_phase")))
    body.append(f.formatFnCall("set_global_delay", args = Seq("delay_taps")))
    f.formatFn(
      "repairclk_phase",
      body.toString,
      args = Seq(
        Arg("tx_phase", Datatype.Long),
        Arg("delay_taps", Datatype.Long),
        Arg("edge_sel", Datatype.Long)
      )
    )
  }

  /** One capture of the clock-lane check, this die's RX half up to the start:
    * the FSMs reset, then a wait until the RX hands over words. Arm both dies
    * before either sends.
    */
  def formatRepairClkArmFn(): String = {
    val body = new StringBuilder
    body.append(f.formatFnCall("reset_fsms"))
    body.append(
      formatRxSettle(
        "repairclk_arm",
        early = "a one on track or the P clock lane",
        none = "this die's TX clock is not reaching its RX (see clkMeterRxDiv)"
      )
    )
    f.formatFn("repairclk_arm", body.toString)
  }

  /** This die's TX half: one run of the clock repair pattern. */
  def formatRepairClkSendFn(): String =
    f.formatFn(
      "repairclk_send",
      formatWriteNamedReg("txExecute", f.formatLong(1))
    )

  /** Waits, bounded, for this die's capture and prints it: `repairclk <tag>
    * <words captured>`, then `repairclk_lane <tag> <lane> <run>` for track and
    * the P clock lane (their capture slots), `run` being the longest run of
    * whole pattern iterations at any alignment. A lane passes with
    * `Codegen.repairClkDetect` or more, as UCIe asks. An x sample in simulation
    * fails its iteration. A capture short of the SRAM's depth (the RX never
    * started, so the SRAM holds an older one) scores 0.
    */
  def formatRepairClkReportFn(): String = {
    val width = PatternDefs.clkRepairWidth
    val ser = Phy.SerdesRatio
    val depth = 1 << (params.bufferDepthPerLane - 5)
    val one = f.formatLong(1)
    val top = new StringBuilder
    top.append(f.formatDeclare("packets"))
    top.append(f.formatDeclare("words"))
    top.append(f.formatAssign("packets", f.formatConstantRef("sramPackets")))
    top.append(formatWaitPackets("repairclk_report"))
    top.append(
      f.formatReadReg(
        "regDrv",
        "words",
        f.formatConstantRef("rxPacketsReceived"),
        declareVar = false
      )
    )
    top.append(f.formatPrintValues("repairclk", Seq("tag", "words")))
    for (lane <- Seq("trackLane", "clkPSramLane")) {
      // The last `width` bits in `win`, the oldest in bit 0. Each time it
      // holds a whole iteration, `a` is where it ends: a run goes on when the
      // last one ended a pattern earlier, so only one alignment counts.
      val l = new StringBuilder
      for (v <- Seq("w", "win", "a", "last", "run", "best"))
        l.append(f.formatDeclare(v))
      for (v <- Seq("win", "last", "run", "best"))
        l.append(f.formatAssign(v, f.formatLong(0)))
      val hit = new StringBuilder
      hit.append(f.formatAssign("a", s"ofs * $ser + j"))
      hit.append(
        f.formatAssign(
          "run",
          s"((a - last) == ${f.formatLong(width)}) ? run + $one : $one"
        )
      )
      hit.append(f.formatAssign("last", "a"))
      hit.append(f.formatIfStmt("run > best", f.formatAssign("best", "run")))
      val bit = new StringBuilder
      bit.append(
        f.formatAssign(
          "win",
          s"(win >> $one) | (((w >> j) & $one) << ${f.formatLong(width - 1)})"
        )
      )
      // A positive match only, so an x is a miss
      bit.append(
        f.formatIfStmt(
          s"win == ${f.formatLong(PatternDefs.clkRepair.toLong)}",
          hit.toString
        )
      )
      val word = new StringBuilder
      word.append(formatWriteNamedReg("rxDataOffset", "ofs"))
      word.append(
        f.formatReadReg(
          "regDrv",
          "w",
          f.formatConstantRef("rxDataChunk"),
          declareVar = false
        )
      )
      word.append(f.formatForLoop("j", ser, bit.toString))
      val scan = new StringBuilder
      scan.append(formatWriteNamedReg("rxDataLane", f.formatConstantRef(lane)))
      scan.append(f.formatForLoop("ofs", depth, word.toString))
      l.append(f.formatIfStmt("words >= packets", scan.toString))
      l.append(
        f.formatPrintValues(
          "repairclk_lane",
          Seq("tag", f.formatConstantRef(lane), "best")
        )
      )
      top.append(f.formatBlock(l.toString))
    }
    f.formatFn(
      "repairclk_report",
      f.formatBlock(top.toString),
      args = Seq(Arg("tag", Datatype.Long))
    )
  }

  /** Puts this die back after the clock-lane check (bring-up guide section
    * 8.5): the TX quadrature clock on the data phase given, the RX back on the
    * forwarded clock, the forwarded clock's own words, and the RX's start on
    * valid.
    */
  def formatRepairClkRestoreFn(): String = {
    val body = new StringBuilder
    body.append(
      f.formatFnCall(
        "repairclk_phase",
        args = Seq("tx_phase", "delay_taps", "edge_sel")
      )
    )
    body.append(formatRxClkSrc(0))
    body.append(formatWriteNamedReg("txClkPFromSram", f.formatLong(0)))
    body.append(
      formatWriteNamedReg("txClkP", f.formatConstantRef("defaultClkP"))
    )
    body.append(
      formatWriteNamedReg("txClkN", f.formatConstantRef("defaultClkN"))
    )
    body.append(formatWriteNamedReg("txManualRepeatPeriod", f.formatLong(0)))
    body.append(
      formatWriteNamedReg(
        "rxStartMode",
        f.formatConstantRef("rxStartModeValid")
      )
    )
    f.formatFn(
      "repairclk_restore",
      body.toString,
      args = Seq(
        Arg("tx_phase", Datatype.Long),
        Arg("delay_taps", Datatype.Long),
        Arg("edge_sel", Datatype.Long)
      )
    )
  }

  /** Classifies a PLL's integer loop code from the lowest and highest values
    * read over a run of windows: `pllStateRailedLow` or `pllStateRailedHigh` if
    * it held within `Codegen.pllLockDitherCodes` at 0 or at
    * `Codegen.pllCodeIntMax` (its target is out of its range), else
    * `pllStateStill` if it held a single code (a loop that is not running: no
    * reference clock, or the PLL is off or open loop), else `pllStateLocked` if
    * it held within that many codes, else `pllStateMoving`.
    */
  def formatPllCodeStateFn(): String = {
    val body = new StringBuilder
    body.append(f.formatDeclare("st"))
    body.append(f.formatAssign("st", f.formatConstantRef("pllStateMoving")))
    val still = new StringBuilder
    still.append(f.formatAssign("st", f.formatConstantRef("pllStateLocked")))
    still.append(
      f.formatIfStmt(
        "hi == lo",
        f.formatAssign("st", f.formatConstantRef("pllStateStill"))
      )
    )
    still.append(
      f.formatIfStmt(
        s"lo == ${f.formatLong(0)}",
        f.formatAssign("st", f.formatConstantRef("pllStateRailedLow"))
      )
    )
    still.append(
      f.formatIfStmt(
        s"hi >= ${f.formatLong(Codegen.pllCodeIntMax.toLong)}",
        f.formatAssign("st", f.formatConstantRef("pllStateRailedHigh"))
      )
    )
    body.append(
      f.formatIfStmt(
        s"(hi - lo) <= ${f.formatLong(Codegen.pllLockDitherCodes.toLong)}",
        still.toString
      )
    )
    f.formatPureFn(
      "pll_code_state",
      body.toString,
      Seq("lo", "hi").map(Arg(_, Datatype.Long)),
      "st"
    )
  }

  /** Which PLLs the clocking tile runs, into `en8` and `en12`, and which of
    * those run their loop closed (`pll*AutoEn`), into `loop8` and `loop12` (all
    * declared by the caller, with `c` and `ok`): the rate table's entry for the
    * rate training settled on with the table in charge (`freqSelAutoEn`, out of
    * manual mode), else the direct registers. An apply has copied them to the
    * tile by the time it waits on software.
    */
  private def formatPllEnables(): String = {
    val sb = new StringBuilder
    for (
      (v, reg) <- Seq(
        "en8" -> "pll8En",
        "en12" -> "pll12En",
        "loop8" -> "pll8AutoEn",
        "loop12" -> "pll12AutoEn"
      )
    )
      sb.append(
        f.formatReadReg(
          "regDrv",
          v,
          f.formatConstantRef(reg),
          declareVar = false
        )
      )
    val table = new StringBuilder
    table.append(
      f.formatReadReg(
        "regDrv",
        "c",
        f.formatConstantRef("freqSelObserved"),
        declareVar = false
      )
    )
    table.append(
      f.formatReadReg(
        "regDrv",
        "c",
        s"${f.formatConstantRef("rateCfg")} + (c & ${f.formatLong(UcieClkRegs.rateCfgs - 1)}) * " +
          f.formatConstantRef("rateCfgWidth"),
        declareVar = false
      )
    )
    table.append(
      f.formatAssign(
        "en8",
        s"(c >> ${f.formatLong(Codegen.rateCfgPll8EnLsb)}) & ${f.formatLong(1)}"
      )
    )
    table.append(
      f.formatAssign(
        "en12",
        s"(c >> ${f.formatLong(Codegen.rateCfgPll12EnLsb)}) & ${f.formatLong(1)}"
      )
    )
    sb.append(
      f.formatReadReg(
        "regDrv",
        "c",
        f.formatConstantRef("clkManualEn"),
        declareVar = false
      )
    )
    sb.append(f.formatAssign("ok", "c"))
    sb.append(
      f.formatReadReg(
        "regDrv",
        "c",
        f.formatConstantRef("freqSelAutoEn"),
        declareVar = false
      )
    )
    sb.append(
      f.formatIfStmt(
        s"ok == ${f.formatLong(0)} && c != ${f.formatLong(0)}",
        table.toString
      )
    )
    sb.toString
  }

  /** One sample of the loop code in `reg` into `lo`/`hi` (and the call's own
    * range `alo`/`ahi`): read until two reads in a row agree, up to
    * `Codegen.pllCodeReads` reads. A sample with no two in a row the same is
    * dropped. Uses `prev` and `c`, declared by the caller.
    */
  private def formatPllCodeSample(
      reg: String,
      lo: String,
      hi: String,
      alo: String,
      ahi: String
  ): String = {
    val sb = new StringBuilder
    val addr = f.formatConstantRef(reg)
    sb.append(f.formatReadReg("regDrv", "prev", addr, declareVar = false))
    sb.append(f.formatAssign("got", f.formatLong(0)))
    val read = new StringBuilder
    read.append(f.formatReadReg("regDrv", "c", addr, declareVar = false))
    read.append(
      f.formatIfStmt(
        "c == prev",
        f.formatAssign("got", f.formatLong(1)) + f.breakStmt()
      )
    )
    read.append(f.formatAssign("prev", "c"))
    sb.append(f.formatForLoop("t", Codegen.pllCodeReads - 1, read.toString))
    val keep = new StringBuilder
    for ((l, h) <- Seq(lo -> hi, alo -> ahi)) {
      keep.append(f.formatIfStmt(s"c < $l", f.formatAssign(l, "c")))
      keep.append(f.formatIfStmt(s"c > $h", f.formatAssign(h, "c")))
    }
    sb.append(f.formatIfStmt("got", keep.toString))
    sb.toString
  }

  /** Software lock detection for the PLLs, which report no lock of their own.
    * Reads both PLLs' loop codes (`pll8CodeInt`, `pll12CodeInt`) in windows of
    * `Codegen.pllLockSamples` samples each, a sample being two reads in a row
    * that agree (`Codegen.pllCodeReads`), as a single read can tear. A PLL is
    * taken as locked once its code has stayed within
    * `Codegen.pllLockDitherCodes` of one value, off both rails, and moved, for
    * `Codegen.pllLockStableWindows` windows running: long enough that a loop
    * still slewing from its initial code moves more than that. A loop that
    * cannot reach its target sits on a rail, still, so stillness alone proves
    * nothing; and a loop with no reference clock never leaves its initial code,
    * so a locked loop must also be seen to move. A code that holds one value
    * off both rails (`pllStateStill`) passes only for a PLL the tile does not
    * run, or runs open loop (`pll*AutoEn` 0, holding its bypass code), as the
    * rate table or the direct registers enable them. Once both pass, writes
    * `clkCfgUngateReq`, ending an apply that waits on software
    * (`set_ungate_src` with `clkUngateSrcMmio`), and prints `pll_lock locked
    * <window> <PLL8 low> <high> <PLL12 low> <high>`. If they never pass within
    * `Codegen.pllLockWindows` windows the gate stays shut, and it prints
    * `pll_lock unlocked` with the last window's codes, then a line for each PLL
    * whose code sat on a rail through that window (`pll_code_state`), and for
    * each one the tile runs closed loop whose code held one value through the
    * whole call, so software can tell a railed PLL or one with no reference
    * from one still slewing.
    */
  def formatPllLockUngateFn(): String = {
    val body = new StringBuilder
    for (
      v <- Seq(
        "lo8",
        "hi8",
        "lo12",
        "hi12",
        "rlo8",
        "rhi8",
        "rlo12",
        "rhi12",
        "alo8",
        "ahi8",
        "alo12",
        "ahi12",
        "en8",
        "en12",
        "loop8",
        "loop12",
        "c",
        "prev",
        "got",
        "ok",
        "run",
        "done"
      )
    ) body.append(f.formatDeclare(v))
    body.append(f.formatAssign("run", f.formatLong(0)))
    body.append(f.formatAssign("done", f.formatLong(0)))
    body.append(formatPllEnables())
    val rail = f.formatLong(Codegen.pllCodeIntMax.toLong)
    for (pll <- Seq("8", "12")) {
      body.append(f.formatAssign(s"alo$pll", rail))
      body.append(f.formatAssign(s"ahi$pll", f.formatLong(0)))
    }
    val window = new StringBuilder
    window.append(f.formatAssign("lo8", rail))
    window.append(f.formatAssign("hi8", f.formatLong(0)))
    window.append(f.formatAssign("lo12", rail))
    window.append(f.formatAssign("hi12", f.formatLong(0)))
    val sample = new StringBuilder
    for ((pll, reg) <- Seq("8" -> "pll8CodeInt", "12" -> "pll12CodeInt"))
      sample.append(
        formatPllCodeSample(reg, s"lo$pll", s"hi$pll", s"alo$pll", s"ahi$pll")
      )
    window.append(
      f.formatForLoop("s", Codegen.pllLockSamples, sample.toString)
    )
    // The run's range so far, this window included
    val first = new StringBuilder
    val more = new StringBuilder
    for (pll <- Seq("8", "12")) {
      first.append(f.formatAssign(s"rlo$pll", s"lo$pll"))
      first.append(f.formatAssign(s"rhi$pll", s"hi$pll"))
      more.append(
        f.formatIfStmt(
          s"lo$pll < rlo$pll",
          f.formatAssign(s"rlo$pll", s"lo$pll")
        )
      )
      more.append(
        f.formatIfStmt(
          s"hi$pll > rhi$pll",
          f.formatAssign(s"rhi$pll", s"hi$pll")
        )
      )
    }
    window.append(f.formatIfStmt(s"run == ${f.formatLong(0)}", first.toString))
    window.append(f.formatIfStmt(s"run != ${f.formatLong(0)}", more.toString))
    // Locked, or holding one code while off or open loop. A railed or moving
    // code fails whatever the enables read, as they are read once a call and
    // the rate can move while the apply waits.
    def judged(pll: String) = {
      def state(s: String) =
        s"pll_code_state(rlo$pll, rhi$pll) == ${f.formatConstantRef(s)}"
      s"${state("pllStateLocked")} || (${state("pllStateStill")} && " +
        s"(en$pll == ${f.formatLong(0)} || loop$pll == ${f.formatLong(0)}))"
    }
    window.append(
      f.formatAssign("ok", s"(${judged("8")}) && (${judged("12")})")
    )
    window.append(
      f.formatIfStmt("ok", f.formatAssign("run", s"run + ${f.formatLong(1)}"))
    )
    window.append(
      f.formatIfStmt(
        s"ok == ${f.formatLong(0)}",
        f.formatAssign("run", f.formatLong(0))
      )
    )
    val locked = new StringBuilder
    locked.append(formatWriteNamedReg("clkCfgUngateReq", f.formatLong(1)))
    locked.append(
      f.formatPrintValues(
        "pll_lock locked",
        Seq("w", "rlo8", "rhi8", "rlo12", "rhi12")
      )
    )
    locked.append(f.formatAssign("done", f.formatLong(1)))
    locked.append(f.breakStmt())
    window.append(
      f.formatIfStmt(
        s"run >= ${f.formatLong(Codegen.pllLockStableWindows.toLong)}",
        locked.toString
      )
    )
    body.append(f.formatForLoop("w", Codegen.pllLockWindows, window.toString))
    val unlocked = new StringBuilder
    unlocked.append(
      f.formatPrintValues(
        "pll_lock unlocked",
        Seq("lo8", "hi8", "lo12", "hi12")
      )
    )
    for ((pll, name) <- Seq("8" -> "PLL8", "12" -> "PLL12")) {
      for (
        (state, where) <- Seq(
          "pllStateRailedLow" -> "bottom",
          "pllStateRailedHigh" -> "top"
        )
      )
        unlocked.append(
          f.formatIfStmt(
            s"pll_code_state(lo$pll, hi$pll) == ${f.formatConstantRef(state)}",
            f.formatPrintValues(
              s"pll_lock unlocked: $name on its $where rail, code",
              Seq(s"lo$pll", s"hi$pll")
            )
          )
        )
      unlocked.append(
        f.formatIfStmt(
          s"en$pll != ${f.formatLong(0)} && loop$pll != ${f.formatLong(0)} && " +
            s"pll_code_state(alo$pll, ahi$pll) == ${f.formatConstantRef("pllStateStill")}",
          f.formatPrintValues(
            s"pll_lock unlocked: $name code never moved (no reference clock?), code",
            Seq(s"alo$pll")
          )
        )
      )
    }
    body.append(
      f.formatIfStmt(s"done == ${f.formatLong(0)}", unlocked.toString)
    )
    f.formatFn("pll_lock_ungate", body.toString)
  }

  /** Polls `pll_lock_ungate` until the clock apply under way ends, up to
    * `Codegen.pllLockRetries` times: one call gives up after a number of reads,
    * which can be less time than a PLL takes to slew to lock. Leaves `cfgBusy`
    * (declared by the caller) at the last `clkCfgBusy` read.
    */
  private def formatServiceLock(): String = {
    val retry = new StringBuilder
    retry.append(f.formatFnCall("pll_lock_ungate"))
    val settle = new StringBuilder
    settle.append(
      f.formatReadReg(
        "regDrv",
        "cfgBusy",
        f.formatConstantRef("clkCfgBusy"),
        declareVar = false
      )
    )
    settle.append(
      f.formatIfStmt(s"cfgBusy == ${f.formatLong(0)}", f.breakStmt())
    )
    retry.append(
      f.formatForLoop("u", Codegen.pllUngateSettleReads, settle.toString)
    )
    retry.append(
      f.formatIfStmt(s"cfgBusy == ${f.formatLong(0)}", f.breakStmt())
    )
    val sb = new StringBuilder
    sb.append(f.formatAssign("cfgBusy", f.formatLong(1)))
    sb.append(f.formatForLoop("k", Codegen.pllLockRetries, retry.toString))
    sb.toString
  }

  /** `set_main_clk` with software lock detection: the PLL the source needs on
    * and the main clock moved in one apply that waits for software
    * (`clkUngateSrcMmio`), which `pll_lock_ungate` ends once the PLLs' loop
    * codes have settled. Then the ungate source and delay go back to what they
    * were. If a PLL never locks the gate stays shut, the source stays MMIO (so
    * nothing opens the clock onto it), and it prints so; `clkCfgBusy` then
    * reads 1. See the bring-up guide's section on PLL lock.
    */
  def formatSetMainClkLockedFn(): String = {
    val body = new StringBuilder
    for (v <- Seq("src0", "delay0", "cfgBusy")) body.append(f.formatDeclare(v))
    body.append(
      f.formatIfStmt(
        "src == 0 || src == 2",
        formatWriteNamedReg("pll8En", f.formatLong(1))
      )
    )
    body.append(
      f.formatIfStmt(
        "src == 1",
        formatWriteNamedReg("pll12En", f.formatLong(1))
      )
    )
    body.append(formatWriteNamedReg("mainClkSel", "src"))
    body.append(formatWriteNamedReg("txClkDiv", "div"))
    body.append(
      f.formatReadReg(
        "regDrv",
        "src0",
        f.formatConstantRef("clkCfgUngateSrc"),
        declareVar = false
      )
    )
    body.append(
      f.formatReadReg(
        "regDrv",
        "delay0",
        f.formatConstantRef("clkCfgUngateDelay"),
        declareVar = false
      )
    )
    body.append(
      f.formatFnCall(
        "set_ungate_src",
        args = Seq(f.formatConstantRef("clkUngateSrcMmio"), "delay0")
      )
    )
    body.append(formatWriteNamedReg("clkCfgApply", f.formatLong(1)))
    body.append(formatServiceLock())
    body.append(
      f.formatIfStmt(
        s"cfgBusy == ${f.formatLong(0)}",
        f.formatFnCall("set_ungate_src", args = Seq("src0", "delay0"))
      )
    )
    body.append(
      f.formatIfStmt(
        s"cfgBusy != ${f.formatLong(0)}",
        f.formatPrintStmt(
          "set_main_clk_locked: a PLL never locked; the clock gate stays shut"
        )
      )
    )
    f.formatFn(
      "set_main_clk_locked",
      body.toString,
      args = Seq(Arg("src", Datatype.Long), Arg("div", Datatype.Long))
    )
  }

  /** The way out of a rate change the controller asked for that waits on a PLL
    * that never locked (`setup_ucie_digital` gave up with the gate shut). The
    * apply cannot be called back: it switched the source when it started
    * waiting. So the controller goes into reset first, and the apply is let
    * finish onto a clock nothing then uses. The controller in reset asks for
    * rate 0 again, and the rate table applies its first entry, which
    * `pll_lock_ungate` ends once its PLL holds. Train again afterwards at a
    * rate whose PLL locks (`setup_ucie_digital_at_rate` or `_sw_trained`).
    */
  def formatAbandonRateChangeFn(): String = {
    val body = new StringBuilder
    body.append(f.formatDeclare("cfgBusy"))
    body.append(formatWriteNamedReg("ucieControllerRst", f.formatLong(1)))
    body.append(formatWriteNamedReg("clkCfgUngateReq", f.formatLong(1)))
    body.append(formatServiceLock())
    body.append(
      f.formatIfStmt(
        s"cfgBusy != ${f.formatLong(0)}",
        f.formatPrintStmt(
          "abandon_rate_change: the clocking never got back to a locked PLL"
        )
      )
    )
    f.formatFn("abandon_rate_change", body.toString)
  }

  def formatSetupUcieFn(): String = {
    val sb = new StringBuilder
    val body = new StringBuilder

    // The clocking stays as software set it. Restart the rest of the block on
    // it before configuring anything, so nothing below goes to a block that
    // came up on the wrong clocking. Both clocks are off first, so the UCIe
    // reset releases every divider, global and per tile, with no clock, and
    // they start in a known phase with each other.
    body.append(f.formatFnCall("set_clk_en", args = Seq(f.formatLong(0))))
    body.append(f.formatFnCall("set_rx_clk_en", args = Seq(f.formatLong(0))))
    body.append(f.formatFnCall("reset_ucie"))

    {
      val loopBody = new StringBuilder
      for (
        case (ofs, value) <- Seq(
          ("Tile", f.formatConstantRef("enableTxCtl"))
        )
      ) {
        loopBody.append(
          f.formatFnCall(
            "write_txctl",
            args = Seq("lane", f.formatConstantRef(s"txctl${ofs}Ofs"), value)
          )
        )
      }
      // Terminated, with `VREF` moved to the terminated eye's middle
      loopBody.append(
        f.formatFnCall(
          "set_rx_termination",
          args = Seq("lane", f.formatConstantRef("rxTermination"))
        )
      )
      // Every lane the PHY has, plus the tester's loopback transmitter.
      body.append(
        f.formatForLoop(
          "lane",
          params.numLanes + 5,
          loopBody.toString
        )
      )
    }

    body.append(
      formatWriteNamedReg("txClkP", f.formatConstantRef("defaultClkP"))
    )
    body.append(
      formatWriteNamedReg("txClkN", f.formatConstantRef("defaultClkN"))
    )
    body.append(
      formatWriteNamedReg("txValid", f.formatConstantRef("defaultValid"))
    )
    body.append(
      formatWriteNamedReg("rxValid", f.formatConstantRef("defaultValid"))
    )

    // Both observation bumps on their reset select, which holds still while
    // the sideband is idle, and the TX debug lane's driver off. A clock on a
    // bump disturbs the link (on Kodiak the TX clock tap put every 6 GHz lane
    // at 50%), and the bumps' drivers have no enable.
    val parkMux = new StringBuilder
    parkMux.append(
      f.formatWriteReg(
        "regDrv",
        s"${f.formatConstantRef("debugMuxSel")} + i * " +
          f.formatConstantRef("debugMuxSelWidth"),
        f.formatLong(0)
      )
    )
    body.append(
      f.formatForLoop("i", PhyTest.NumDebugDrivers, parkMux.toString)
    )
    body.append(
      formatWriteNamedReg(
        "debugTxctlTile",
        f.formatConstantRef("disableTxCtl")
      )
    )
    // The clocks back on. After this the clock gate is enough. It switches
    // only between pulses, so gating loses no edge and the dividers resume
    // where they stopped. A delay code change needs only a quiet clock, not a
    // divider restart.
    body.append(f.formatFnCall("set_clk_en", args = Seq(f.formatLong(1))))
    body.append(f.formatFnCall("set_rx_clk_en", args = Seq(f.formatLong(1))))
    // Leave both bands under PhyTest; each test selects what it needs. Before
    // `reset_fsms`, since its datapath reset is what a change of select needs.
    body.append(
      formatWriteNamedReg(
        "controllerSel",
        f.formatConstantRef("controllerSelPhytest")
      )
    )
    body.append(
      formatWriteNamedReg("mainbandMode", f.formatConstantRef("bandModeManual"))
    )
    body.append(
      formatWriteNamedReg("sidebandMode", f.formatConstantRef("bandModeManual"))
    )
    body.append(f.formatFnCall("reset_fsms"))
    sb.append(f.formatFn("setup_ucie", body.toString))
    sb.toString
  }

  /** Aligns every RX lane's word boundary with the far TX's words (see
    * `PhyRegsIO.rxUiDelay`), for logic that takes the deserializers' words as
    * they come. Neither PhyTest (which frames on valid) nor the UCIe controller
    * (whose aligner finds the boundary on every burst) needs it, so the
    * `setup_ucie_digital*` bring-ups don't run it. PhyTest sends a short LFSR
    * run; its RX frames on valid and reports where in its word the run started
    * (`rxFrameOffset`). Each lane's `rxUiDelay` is set to the rest of that
    * word, which puts the run's start at UI 0 of the next. The far TX must send
    * the same at the same time, so this is for loopback, where it is this die's
    * own TX. Between two dies `run_lfsr` on both races (each resets its RX
    * whenever it gets there), so measure one direction at a time instead: the
    * bring-up guide's section 8.4. Leaves PhyTest owning the mainband, and
    * every delay at 0 if the RX framed nothing. Remove lane-to-lane skew after
    * this.
    *
    * The boundary holds until the next RX divider reset, or a gated clock gap
    * whose edge count is not a whole word, so call this after both.
    */
  def formatAlignRxWordsFn(): String = {
    val body = new StringBuilder
    body.append(f.formatFnCall("align_rx_words_setup"))
    body.append(
      f.formatFnCall(
        "run_lfsr",
        args = Seq(f.formatConstantRef("alignRxPackets"))
      )
    )
    body.append(f.formatFnCall("align_rx_words_apply"))
    f.formatFn("align_rx_words", body.toString)
  }

  /** Every RX lane's `rxUiDelay` write in `align_rx_words_setup` and
    * `align_rx_words_apply`.
    */
  private def formatWriteRxUiDelays(value: String): String = f.formatForLoop(
    "lane",
    Phy.numRxDataLanes(params.numLanes),
    f.formatWriteReg(
      "regDrv",
      s"${f.formatConstantRef("rxUiDelay")} + lane * ${f.formatConstantRef("rxUiDelayWidth")}",
      value
    )
  )

  /** `align_rx_words`' first part, on its own for two dies: PhyTest on the
    * mainband with the default clock and valid waveforms, every `rxUiDelay` at
    * 0 and the LFSRs seeded. Between two dies, run it on both, then one
    * direction at a time: `rx_arm_lfsr(alignRxPackets)` on the receiving die,
    * `tx_send_lfsr` with the same count on the sending one, `rx_wait_packets`
    * and `align_rx_words_apply` on the receiving one (the bring-up guide's
    * section 8.4). Each die's RX is then reset only while neither sends.
    */
  def formatAlignRxWordsSetupFn(): String = {
    val body = new StringBuilder
    body.append(
      formatWriteNamedReg(
        "controllerSel",
        f.formatConstantRef("controllerSelPhytest")
      )
    )
    body.append(
      formatWriteNamedReg("mainbandMode", f.formatConstantRef("bandModeManual"))
    )
    body.append(
      formatWriteNamedReg("txClkP", f.formatConstantRef("defaultClkP"))
    )
    body.append(
      formatWriteNamedReg("txClkN", f.formatConstantRef("defaultClkN"))
    )
    // Its UI 0 set, which is what makes the first set bit the RX sees mark
    // where the far TX's word starts.
    body.append(
      formatWriteNamedReg("txValid", f.formatConstantRef("defaultValid"))
    )
    body.append(
      formatWriteNamedReg("rxValid", f.formatConstantRef("defaultValid"))
    )
    // Measured on the deserializers' own boundary.
    body.append(formatWriteRxUiDelays(f.formatLong(0)))
    body.append(f.formatFnCall("seed_lfsrs"))
    f.formatFn("align_rx_words_setup", body.toString)
  }

  /** `align_rx_words`' last part: once the RX has received the far TX's run,
    * sets every `rxUiDelay` from where its first packet started
    * (`rxFrameOffset`). If it received nothing, says so and leaves them at 0.
    */
  def formatAlignRxWordsApplyFn(): String = {
    // Both declared up front: SystemVerilog takes no declaration after a
    // statement in a block.
    val apply = new StringBuilder
    apply.append(f.formatDeclare("received"))
    apply.append(f.formatDeclare("offset"))
    apply.append(
      f.formatReadReg(
        "regDrv",
        "received",
        f.formatConstantRef("rxPacketsReceived"),
        declareVar = false
      )
    )
    apply.append(
      f.formatReadReg(
        "regDrv",
        "offset",
        f.formatConstantRef("rxFrameOffset"),
        declareVar = false
      )
    )
    apply.append(
      f.formatIfStmt(
        "received == 0",
        f.formatPrintStmt(
          "align_rx_words: the RX framed nothing, so rxUiDelay stays at 0"
        )
      )
    )
    apply.append(
      f.formatIfStmt(
        "received != 0",
        formatWriteRxUiDelays(
          s"(${Phy.SerdesRatio} - offset) % ${Phy.SerdesRatio}"
        )
      )
    )
    f.formatFn("align_rx_words_apply", f.formatBlock(apply.toString))
  }

  /** Strobe mode in ACTIVE between two dies of this design, an option to call
    * on both dies before `setup_ucie_digital*`, which leave these registers as
    * they are. Out of reset the RX declares itself continuous-only and asks its
    * partner for a free-running forwarded clock, since the controller's TX
    * would park the clock after the spec's 16 UI, too soon for this RX to hand
    * a burst on. This lets the RX advertise strobe and ask for it in
    * MBINIT.PARAM (PART_CAPABILITY Rx Clock Mode Support 00b, PHY Control Rx
    * Clock Mode Select 0), and has the TX send `words` whole words of postamble
    * after each burst in ACTIVE and in MBTRAIN from VALTRAINCENTER through
    * LINKSPEED (`remote_rx_postamble_words`), as the partner's RX needs.
    * `Codegen.strobePostambleWords` is the measured need plus margin.
    *
    * The controller's registers are in the UCIe reset, so it is released first,
    * as `setup_ucie_digital` does. Training reads both settings in RESET. A
    * link reset puts Rx Clock Mode Select back to 1 (continuous).
    */
  def formatSetStrobeInActiveFn(): String = {
    val body = new StringBuilder
    body.append(formatWriteNamedReg("ucieRst", f.formatLong(0)))
    // LINK_INTEGRATION is the lower half of its pair. LINK_TERMINATION above
    // it goes back as read.
    locally {
      val b = new StringBuilder
      val mask = ((1L << MainbandClockWaveform.postambleWordsWidth) - 1) <<
        Codegen.remoteRxPostambleWordsLsb
      b.append(
        f.formatReadReg(
          "regDrv",
          "link",
          f.formatConstantRef("remoteRxTerminated")
        )
      )
      b.append(
        f.formatWriteReg(
          "regDrv",
          f.formatConstantRef("remoteRxTerminated"),
          s"(link & ~${f.formatLong(mask)}) | " +
            s"((words << ${f.formatLong(Codegen.remoteRxPostambleWordsLsb.toLong)}) & ${f.formatLong(mask)})"
        )
      )
      body.append(f.formatBlock(b.toString))
    }
    // What the part offers, then what it asks for. PHY Control is the upper
    // half of its pair, and PHY Capability below it is read-only.
    for (
      (reg, mask) <- Seq(
        "partCapRsvd" ->
          (Codegen.rxClockModeCapMask << Codegen.rxClockModeCapLsb),
        "phyCapRsvd" -> (1L << Codegen.rxClkModeSelBit)
      )
    ) {
      val b = new StringBuilder
      b.append(f.formatReadReg("regDrv", "phy", f.formatConstantRef(reg)))
      b.append(
        f.formatWriteReg(
          "regDrv",
          f.formatConstantRef(reg),
          s"phy & ~${f.formatLong(mask)}"
        )
      )
      body.append(f.formatBlock(b.toString))
    }
    f.formatFn(
      "set_strobe_in_active",
      body.toString,
      args = Seq(Arg("words", Datatype.Long))
    )
  }

  /** With `on`, the controller's TX parks the forwarded clock low in every
    * clock-gated gap in ACTIVE instead of alternating high and low as UCIe asks
    * (`tx_clk_park_low`): a fallback in case a high park misbehaves. Both park
    * levels give a gap the same edges, so either works with a partner of this
    * design. Releases `ucieRst` first, since the controller's registers sit in
    * it; sticky, so a link reset keeps it.
    */
  def formatSetTxClkParkLowFn(): String = {
    val body = new StringBuilder
    body.append(formatWriteNamedReg("ucieRst", f.formatLong(0)))
    val b = new StringBuilder
    val mask = 1L << Codegen.txClkParkLowBit
    b.append(
      f.formatReadReg(
        "regDrv",
        "link",
        f.formatConstantRef("remoteRxTerminated")
      )
    )
    b.append(
      f.formatWriteReg(
        "regDrv",
        f.formatConstantRef("remoteRxTerminated"),
        s"(link & ~${f.formatLong(mask)}) | " +
          s"((on << ${f.formatLong(Codegen.txClkParkLowBit.toLong)}) & ${f.formatLong(mask)})"
      )
    )
    body.append(f.formatBlock(b.toString))
    f.formatFn(
      "set_tx_clk_park_low",
      body.toString,
      args = Seq(Arg("on", Datatype.Long))
    )
  }

  /** MMIO setup to bring the link up through the digital controller
    * (`UcieDigitalTop`) instead of PhyTest. Enables the mainband pad drivers,
    * starts DVSEC link training, and gives the mainband/sideband muxes to
    * `ucieDigital` through `controllerSel`. Unlike `setup_ucie`, it skips the
    * PhyTest-only settings (manual clock/valid patterns, debug bumps,
    * `reset_fsms`), which the digital controller neither reads nor is reset by.
    * It runs no PhyTest exchange with the partner, so the two dies' software
    * need not be in step: each die can start it at any time, up to some 12 s
    * after the other (`Codegen.trainingRetries`). The first one's wait may end
    * sooner (`Codegen.linkUpPollTries`): it then calls `wait_link_training`, or
    * `wait_link_training_sw` with software training, until the link is up.
    *
    * Returns only after DVSEC `LinkStatus` reports link-up, so the caller can
    * use the link at once. `setup_ucie` gives PhyTest callers the same
    * guarantee by leaving the PHY ready.
    *
    * MBINIT.REPAIRCLK is bypassed (`ucieRepairClkBypass` = 1, written with the
    * controller still in reset). On a Standard Package it only reports a dead
    * clock lane, as there is no spare; a dead forwarded clock fails training
    * later anyway; and it samples the partner's clock lanes at a phase set by
    * the two dies' clock offset, which nothing controls, so a good lane can
    * fail it and the link never train. The `repairclk_*` helpers run the same
    * check under PhyTest. Software that wants the controller's check does the
    * hand-over itself, with the bypass cleared and `set_repair_clk_phase` set
    * from that sweep before it releases the controller (bring-up guide section
    * 8.5).
    *
    * With `atRate`, `setup_ucie_digital_at_rate(rate)`: the same, with DVSEC
    * Max Link Speed and Target Link Speed set to `rate` (a speed code, 3 for 16
    * GT/s, 5 for 32 GT/s) and the hardware tuner allowed above 4 GT/s
    * (`train_hw_full_rate`), so training runs MBINIT at 4 GT/s and moves to the
    * rate negotiated with the partner in SPEEDIDLE. For a caller that has
    * filled the rate table for every rate up to `rate`, phase included, and
    * handed it the clocking (`set_freq_sel_auto`).
    *
    * With `zq`, the same with `_zq` added to the name and three more arguments,
    * ZQ calibration codes as `zq_calibrate` returns them (`res_on`, `enp`,
    * `enn`), which training then runs at: every lane's driver at `enp`/`enn`
    * instead of every segment, every RX lane's termination at `res_on`, and the
    * rate table's termination code at every rate, with `rxTermFromRateTable`
    * set, so the controller terminates at `res_on` whatever rate it settles on.
    * Run `zq_calibrate` before it, with the lanes idle; the codes serve every
    * link, the one without the macro too. Codes `zq_bad_steps` rejects (no
    * resistor fitted, say) are not used: it prints that and runs as the plain
    * helper does, at full strength and every leg, with `rxTermFromRateTable`
    * cleared. It sees neither `done` nor `sat`, so call it only if the
    * calibration finished with no step saturated.
    *
    * The plain helpers clear `rxTermFromRateTable`, so codes an earlier `_zq`
    * bring-up or `zq_apply` left in the table are not used.
    */
  def formatSetupUcieDigitalFn(
      atRate: Boolean = false,
      swTrained: Boolean = false,
      zq: Boolean = false
  ): String = {
    require(!swTrained || atRate, "software training sets a rate")
    val sb = new StringBuilder
    val body = new StringBuilder

    // The drive and termination it trains at: the codes, or with codes no
    // fitted resistor gives, every segment and every leg
    val txDriveMask =
      s"(${f.formatConstantRef("txCtlEnpMask")} | ${f.formatConstantRef("txCtlEnnMask")})"
    if (zq) {
      for (v <- Seq("good", "drive", "term", "v"))
        body.append(f.formatDeclare(v))
      body.append(
        f.formatAssign(
          "good",
          s"(zq_bad_steps(${f.formatLong(0)}, res_on, enp, enn) == ${f.formatLong(0)}) ? " +
            s"${f.formatLong(1)} : ${f.formatLong(0)}"
        )
      )
      body.append(
        f.formatIfStmt(
          s"good == ${f.formatLong(0)}",
          f.formatPrintStmt(
            "setup_ucie_digital: ZQ codes too low for a fitted resistor, " +
              "so full strength and every termination leg"
          )
        )
      )
      body.append(
        f.formatAssign(
          "drive",
          s"(good != ${f.formatLong(0)}) ? " +
            s"(((enp << ${f.formatConstantRef("txCtlEnpLsb")}) & " +
            s"${f.formatConstantRef("txCtlEnpMask")}) | " +
            s"((enn << ${f.formatConstantRef("txCtlEnnLsb")}) & " +
            s"${f.formatConstantRef("txCtlEnnMask")})) : " +
            s"(${f.formatConstantRef("enableTxCtl")} & $txDriveMask)"
        )
      )
      body.append(
        f.formatAssign(
          "term",
          s"(good != ${f.formatLong(0)}) ? res_on : ${f.formatConstantRef("rxTermination")}"
        )
      )
    }

    // The block is held in the UCIe reset out of chip reset. Release it,
    // without asserting it first: a caller may already have configured lanes
    // it wants kept.
    body.append(formatWriteNamedReg("ucieRst", f.formatLong(0)))

    // The dividers reset with both clocks gated, so every lane, clock lanes
    // included, restarts on the same edge. The global delay stays where the
    // caller trained it. The clocks stay gated until the controller has the
    // lanes: the lane drivers turn on below, and off again as the controller
    // takes them, and with the TX clock running either would cut the
    // forwarded clock mid-pulse, a runt into the partner's RX dividers.
    body.append(f.formatFnCall("set_clk_en", args = Seq(f.formatLong(0))))
    body.append(f.formatFnCall("set_rx_clk_en", args = Seq(f.formatLong(0))))
    // Out of the UCIe reset the controller is already in its own. Called
    // again, with the controller running, this restarts it.
    body.append(formatWriteNamedReg("ucieControllerRst", f.formatLong(1)))
    body.append(f.formatFnCall("reset_dividers"))

    {
      // Phy.scala's lane order: numLanes data lanes, valid, track, then the
      // two forwarded-clock lanes. TX drives all numLanes+4 (ucieDigital's
      // mainband tx.bits.clkp/clkn/trk go straight to the clkP/clkN/track
      // TxLane instances, like any data lane). Left at their reset "driver
      // off" state, the extra four silently drop what is sent on them,
      // including the clock. Each tile's `Dctrl` is kept, so a trim set in
      // bring-up survives.
      val txLoopBody = new StringBuilder
      val tileAddr = s"${f.formatConstantRef("txctl")} + lane * " +
        s"${f.formatConstantRef("txctlWidth")} + ${f.formatConstantRef("txctlTileOfs")}"
      val mask = f.formatConstantRef("txCtlDelayMask")
      txLoopBody.append(
        f.formatReadReg("regDrv", "tile", tileAddr, declareVar = true)
      )
      txLoopBody.append(
        f.formatFnCall(
          "write_txctl",
          args = Seq(
            "lane",
            f.formatConstantRef("txctlTileOfs"),
            if (zq)
              s"((tile & $mask) | (((${f.formatConstantRef("enableTxCtl")} & ~$txDriveMask) | drive) & ~$mask))"
            else
              s"((tile & $mask) | (${f.formatConstantRef("enableTxCtl")} & ~$mask))"
          )
        )
      )
      body.append(
        f.formatForLoop(
          "lane",
          Phy.numTxLanes(params.numLanes),
          f.formatBlock(txLoopBody.toString)
        )
      )
    }

    {
      // RX: every lane, the clock lanes too, terminated with `VREF` at the
      // terminated eye's middle. Once the controller owns the lanes its
      // per-rate table (`rx_term_at_rate`) sets their termination, unless
      // `ucieRxTermFromPhyTest` keeps these; out of reset it terminates every
      // rate, so the PhyTest steps below and the controller's run see the same
      // termination. `VREF` doesn't follow that table: at a rate it leaves
      // unterminated the terminated code still slices inside the swing, low
      // in it; `set_rx_vref` centres it.
      val rxLoopBody = new StringBuilder
      rxLoopBody.append(
        f.formatFnCall(
          "set_rx_termination",
          args = Seq(
            "lane",
            if (zq) "term" else f.formatConstantRef("rxTermination")
          )
        )
      )
      body.append(
        f.formatForLoop(
          "lane",
          params.numLanes + 4,
          rxLoopBody.toString
        )
      )
    }

    if (zq) {
      // The controller's termination at every rate it may settle on: the
      // code in each rate table entry, the clocking kept. Not clocking, so no
      // apply starts.
      val rateAddr = s"${f.formatConstantRef("rateCfg")} + i * " +
        f.formatConstantRef("rateCfgWidth")
      val rate = new StringBuilder
      rate.append(f.formatReadReg("regDrv", "v", rateAddr, declareVar = false))
      rate.append(
        f.formatWriteReg(
          "regDrv",
          rateAddr,
          s"(v & ~${f.formatConstantRef("rateCfgRxTermCodeMask")}) | " +
            s"((term << ${f.formatConstantRef("rateCfgRxTermCodeLsb")}) & " +
            s"${f.formatConstantRef("rateCfgRxTermCodeMask")})"
        )
      )
      body.append(f.formatForLoop("i", UcieClkRegs.rateCfgs, rate.toString))
      body.append(formatWriteNamedReg("rxTermFromRateTable", "good"))
    } else {
      // Every leg, whatever codes an earlier bring-up left in the table
      body.append(formatWriteNamedReg("rxTermFromRateTable", f.formatLong(0)))
    }

    // No `align_rx_words`: the controller's aligner finds the word boundary
    // on every burst by itself, and the PhyTest exchange it runs needs the
    // partner sending at the same moment. Two chips' software is never in
    // step, so a die could reset its RX in the middle of the partner's run.
    // Every `rxUiDelay` stays as the caller left it (0 out of reset), so
    // whole-UI deskew set beforehand is kept.

    // PhyTest's postamble, for PhyTest runs after the hand-over. The
    // controller makes its own forwarded clock and does not read it. Out of
    // reset it runs free in ACTIVE, since this receiver asks its partner for
    // that (`UcieTL`'s PHY capability), unless `set_strobe_in_active` ran.
    body.append(
      formatWriteNamedReg(
        "txClkPostamble",
        f.formatLong(
          (Codegen.controllerClkPostambleUi / PhyTest.ClkPostambleUi).toLong
        )
      )
    )

    // Give the mainband/sideband muxes to the digital controller BEFORE
    // starting training below. phy.io.sb.txClk/txData (TileLink.scala) mux on
    // this same controllerSel. Written after start_link_training, SBInit's
    // first clock pattern would start while the bump still goes to PhyTest's
    // driver, and be silently lost mid-word until this write takes effect.
    body.append(
      formatWriteNamedReg(
        "controllerSel",
        f.formatConstantRef("controllerSelUcie")
      )
    )
    // Then empty the mainband queues of whatever PhyTest left in them.
    body.append(f.formatFnCall("reset_datapath"))

    // The controller holds its lanes low or tri-stated in reset, so the
    // clocks start with no forwarded clock edge on the bumps.
    body.append(f.formatFnCall("set_clk_en", args = Seq(f.formatLong(1))))
    body.append(f.formatFnCall("set_rx_clk_en", args = Seq(f.formatLong(1))))

    // The controller stays in reset (`ucieControllerRst`) until everything
    // below is written, then starts from reset on its own lanes. Its
    // registers are not in that reset: they keep their values across it,
    // including a Start Link Training still pending from an attempt that
    // never finished (a rate change refused for a PLL that never locked).
    // The LTSM leaves RESET as soon as it sees a start, and reads TRAIN_MODE
    // and the target rate only there, so all of them go in first.
    //
    // MBINIT.REPAIRCLK bypassed: see the doc comment. Read only with the
    // controller in reset.
    body.append(formatWriteNamedReg("ucieRepairClkBypass", f.formatLong(1)))
    //
    // Training retries, read as training starts: a die whose partner starts
    // after its SBINIT timed out tries again (`Codegen.trainingRetries`).
    body.append(
      formatWriteNamedReg(
        "ucieRetryTrainingAmt",
        f.formatLong(Codegen.trainingRetries)
      )
    )
    //
    // TRAIN_MODE is the lower half of its pair. The upper half, RECAL_CTRL,
    // goes back as zeros: its reset value, and nothing for its write-1-to-set
    // bits.
    //
    // With software training, `train_sw_jobs_en` instead, and the forwarded
    // clock's phase is the trainer's: the direct registers hold it
    // (`clkPhaseFromTable` clear, so the rate table moves the rate alone),
    // and a write to the global delay applies by itself (`clkPhaseAutoApply`),
    // shutting only the TX gate, so the trainer can move it mid-training.
    if (atRate) {
      val mode = new StringBuilder
      mode.append(
        f.formatReadReg(
          "regDrv",
          "trainMode",
          f.formatConstantRef("trainSwJobsEn")
        )
      )
      val bit =
        if (swTrained) Codegen.trainSwJobsEnBit else Codegen.trainHwFullRateBit
      mode.append(
        f.formatWriteReg(
          "regDrv",
          f.formatConstantRef("trainSwJobsEn"),
          s"(trainMode & ${f.formatLong(0xffffffffL)}) | " +
            f.formatLong(1L << bit)
        )
      )
      body.append(f.formatBlock(mode.toString))
    }
    if (swTrained) {
      body.append(formatWriteNamedReg("clkPhaseFromTable", f.formatLong(0)))
      body.append(formatWriteNamedReg("clkPhaseAutoApply", f.formatLong(1)))
    }

    // Link Capability's Max Link Speed caps Target Link Speed. It is HWInit,
    // for firmware to say what the part reaches, and resets to the
    // controller's parameter, so the caller's clocking decides it: `rate`,
    // the highest rate its table carries. The lower half of the pair, the
    // DVSEC header, is read only.
    if (atRate) {
      val cap = new StringBuilder
      cap.append(
        f.formatReadReg("regDrv", "linkCap", f.formatConstantRef("dvsecId"))
      )
      val mask =
        Codegen.linkControlTargetSpeedMask << Codegen.linkCapMaxSpeedLsb
      cap.append(
        f.formatWriteReg(
          "regDrv",
          f.formatConstantRef("dvsecId"),
          s"(linkCap & ~${f.formatLong(mask)}) | " +
            s"(rate << ${f.formatLong(Codegen.linkCapMaxSpeedLsb.toLong)})"
        )
      )
      body.append(f.formatBlock(cap.toString))
    }

    // Read-modify-write DVSEC LinkControl, which also holds
    // target_link_width/target_link_speed (see
    // Codegen.linkControlBringupMask). In its own block because the read
    // declares `linkControl` partway through the function.
    {
      val rmw = new StringBuilder
      rmw.append(
        f.formatReadReg(
          "regDrv",
          "linkControl",
          f.formatConstantRef("rawFormatEnable")
        )
      )
      // The upper half of the pair is LinkStatus, whose write-1-to-clear
      // bits a write-back of what was read would clear, so it goes back as
      // zeros.
      val speedMask =
        Codegen.linkControlTargetSpeedMask << Codegen.linkControlTargetSpeedLsb
      val kept = 0xffffffffL & ~(if (atRate) speedMask else 0L)
      val speed =
        if (atRate)
          s" | (rate << ${f.formatLong(Codegen.linkControlTargetSpeedLsb.toLong)})"
        else ""
      rmw.append(
        f.formatWriteReg(
          "regDrv",
          f.formatConstantRef("rawFormatEnable"),
          s"(linkControl & ${f.formatLong(kept)}) | " +
            s"${f.formatLong(Codegen.linkControlBringupMask.toLong)}$speed"
        )
      )
      body.append(f.formatBlock(rmw.toString))
    }

    // Both error masks reset to "all masked"; unmask so real link errors
    // surface in LinkStatus/IRQs instead of only latching silently. The
    // spec registers are 32 bits at 4-byte spacing and every access here is
    // 64 bits wide, so each goes to an 8-byte-aligned pair: the
    // uncorrectable mask is the upper half of the pair that starts at the
    // uncorrectable status, whose write-1-to-clear bits a zero leaves alone.
    body.append(
      f.formatWriteReg(
        "regDrv",
        f.formatConstantRef("uncorrErrStatus"),
        f.formatLong(0)
      )
    )
    body.append(formatWriteNamedReg("corrErrMask", f.formatLong(0)))

    // Only now release the controller: see above.
    body.append(formatWriteNamedReg("ucieControllerRst", f.formatLong(0)))

    // Block until training completes, or the wait gives up
    body.append(
      f.formatFnCall(
        if (swTrained) "wait_link_training_sw" else "wait_link_training",
        args = Seq(f.formatConstantRef("linkUpPollTries"))
      )
    )

    val suffix = if (zq) "_zq" else ""
    val codes =
      if (zq) Seq("res_on", "enp", "enn").map(Arg(_, Datatype.Long))
      else Seq.empty
    if (atRate)
      sb.append(
        f.formatFn(
          (if (swTrained) "setup_ucie_digital_sw_trained"
           else "setup_ucie_digital_at_rate") + suffix,
          body.toString,
          args = Arg("rate", Datatype.Long) +: codes
        )
      )
    else
      sb.append(f.formatFn("setup_ucie_digital" + suffix, body.toString, codes))
    sb.toString
  }

  /** Waits for the UCIe controller's link to come up, for at most `polls` reads
    * of LinkStatus, and meanwhile does what training needs of software: opens
    * the clock gate for a rate change that waits on it (`clkUngateSrcMmio`)
    * once the PLLs hold, and with `swTrained` runs the software trainer. Prints
    * if the link is not up by then; LinkStatus says so too.
    *
    * The generated bring-ups end with it. The controller goes on retrying after
    * their wait has given up (`Codegen.trainingRetries`), but nothing then
    * serves the trainer or the clock gate, so a partner that starts late cannot
    * train: call this again, `wait_link_training_sw` after
    * `setup_ucie_digital_sw_trained*` and `wait_link_training` after the
    * others, for as long as the partner may still start.
    */
  def formatWaitLinkTrainingFn(swTrained: Boolean = false): String = {
    val name =
      if (swTrained) "wait_link_training_sw" else "wait_link_training"
    val body = new StringBuilder
    // LinkStatus is the upper half of the pair that starts at LinkControl
    // (`rawFormatEnable`, 8-byte aligned), and link_status is bit
    // `Codegen.linkStatusLinkUpBit` of it (named after its first packed
    // field, raw_format_enabled).
    val linkUpBit: Int =
      Codegen.linkStatusWordShift + Codegen.linkStatusLinkUpBit
    locally {
      val whileBody = new StringBuilder
      whileBody.append(
        f.formatReadReg(
          "regDrv",
          "linkStatus",
          f.formatConstantRef("rawFormatEnable"),
          declareVar = false
        )
      )
      whileBody.append(
        f.formatIfStmt(
          s"(linkStatus >> ${f.formatLong(linkUpBit.toLong)}) & ${f.formatLong(1)}",
          f.breakStmt()
        )
      )
      if (swTrained) whileBody.append(formatTrainSwService())
      // A rate change that waits on software for its clock (the caller set
      // `clkUngateSrcMmio`) ends only when `pll_lock_ungate` finds the PLLs
      // locked. Under the other sources the apply ends by itself.
      locally {
        val service = new StringBuilder
        service.append(
          f.formatReadReg(
            "regDrv",
            "cfgSrc",
            f.formatConstantRef("clkCfgUngateSrc"),
            declareVar = false
          )
        )
        // An opened gate ends the apply within its dwell. `pll_lock_ungate`
        // is retried, as one call can end before a PLL settles; an apply
        // still busy after every retry was refused. Training cannot go on
        // without its clock, so the wait gives up and leaves the way out to
        // the caller (`abandon_rate_change`; the bring-up guide's section on
        // PLL lock).
        service.append(
          f.formatIfStmt(
            s"cfgSrc == ${f.formatConstantRef("clkUngateSrcMmio")}",
            formatServiceLock()
          )
        )
        val refused = new StringBuilder
        refused.append(
          f.formatPrintStmt(
            s"$name: a rate change waits on a PLL that never " +
              "locked; giving up with the clock gate shut"
          )
        )
        refused.append(f.breakStmt())
        service.append(
          f.formatIfStmt(
            s"cfgSrc == ${f.formatConstantRef("clkUngateSrcMmio")} && " +
              s"cfgBusy != ${f.formatLong(0)}",
            refused.toString
          )
        )
        whileBody.append(
          f.formatReadReg(
            "regDrv",
            "cfgBusy",
            f.formatConstantRef("clkCfgBusy"),
            declareVar = false
          )
        )
        whileBody.append(
          f.formatIfStmt(s"cfgBusy != ${f.formatLong(0)}", service.toString)
        )
      }
      val wait = new StringBuilder
      wait.append(f.formatDeclare("linkStatus"))
      wait.append(f.formatDeclare("w"))
      wait.append(f.formatDeclare("cfgBusy"))
      wait.append(f.formatDeclare("cfgSrc"))
      if (swTrained)
        for (v <- Seq("sts", "cal", "sub", "lastSub", "handled"))
          wait.append(f.formatDeclare(v))
      wait.append(f.formatAssign("linkStatus", f.formatLong(0)))
      if (swTrained) {
        wait.append(f.formatAssign("lastSub", f.formatLong(0xff)))
        wait.append(f.formatAssign("handled", f.formatLong(0xff)))
      }
      whileBody.append(f.formatAssign("w", s"w + ${f.formatLong(1)}"))
      wait.append(f.formatAssign("w", f.formatLong(0)))
      wait.append(f.formatWhileLoop("w < polls", whileBody.toString))
      wait.append(
        f.formatIfStmt(
          s"((linkStatus >> ${f.formatLong(linkUpBit.toLong)}) & ${f
              .formatLong(1)}) == 0",
          f.formatPrintStmt(
            s"$name: the link is not up; the controller may still be " +
              "retrying, so call this again once the partner has started"
          )
        )
      )
      body.append(f.formatBlock(wait.toString))
    }
    f.formatFn(
      name,
      body.toString,
      args = Seq(Arg("polls", Datatype.Long))
    )
  }

  /** One pass of the software trainer, inside `wait_link_training_sw`'s loop
    * (its `sts`, `cal`, `sub`, `lastSub` and `handled`).
    *
    * A basic trainer. It completes every calibration at once, sets no clock
    * phase the partner's Receiver-initiated point test asks for (the tile has
    * no per-phase setting, so the one it runs is the answer), and finishes the
    * partner's Receiver eye sweeps. In a sub-state with an operation it skips
    * the operation, which the spec allows, except in
    * `Codegen.trainSwCenterState`, where `train_sw_center_tx` centres the
    * forwarded clock on the data at the trained rate. Each visit to a sub-state
    * is handled once.
    */
  private def formatTrainSwService(): String = {
    val sb = new StringBuilder
    def bit(v: String, b: Int): String =
      s"(($v >> ${f.formatLong(b.toLong)}) & ${f.formatLong(1)})"
    def ctrl(b: Int): String =
      f.formatWriteReg(
        "regDrv",
        f.formatConstantRef("trainCtrlFinish"),
        f.formatLong(1L << b)
      )
    sb.append(
      f.formatReadReg(
        "regDrv",
        "sts",
        f.formatConstantRef("trainCtrlFinish"),
        declareVar = false
      )
    )
    sb.append(
      f.formatReadReg(
        "regDrv",
        "cal",
        f.formatConstantRef("calSwDone"),
        declareVar = false
      )
    )
    sb.append(
      f.formatIfStmt(
        s"${bit("cal", Codegen.calPendingBit)} != 0",
        formatWriteNamedReg("calSwDone", f.formatLong(1))
      )
    )
    sb.append(
      f.formatIfStmt(
        s"${bit("sts", Codegen.trainStsPhaseReqBit)} != 0",
        ctrl(Codegen.trainCtrlPhaseDoneBit)
      )
    )
    sb.append(
      f.formatIfStmt(
        s"${bit("sts", Codegen.trainStsSweepWaitingBit)} != 0",
        ctrl(Codegen.trainCtrlFinishBit)
      )
    )
    sb.append(
      f.formatAssign(
        "sub",
        s"(sts >> ${f.formatLong(Codegen.trainStsSubstateLsb.toLong)}) & " +
          f.formatLong(Codegen.trainStsSubstateMask)
      )
    )
    // A new sub-state is handled afresh, the same one again only after
    // the LTSM has left it
    val fresh = new StringBuilder
    fresh.append(f.formatAssign("handled", f.formatLong(0xff)))
    fresh.append(f.formatAssign("lastSub", "sub"))
    sb.append(f.formatIfStmt("sub != lastSub", fresh.toString))
    val turn = new StringBuilder
    turn.append(
      f.formatIfStmt(
        s"sub == ${f.formatLong(Codegen.trainSwCenterState.toLong)}",
        f.formatFnCall("train_sw_center_tx", args = Seq("sub"))
      )
    )
    turn.append(ctrl(Codegen.trainCtrlFinishBit))
    turn.append(f.formatAssign("handled", "sub"))
    sb.append(
      f.formatIfStmt(
        s"${bit("sts", Codegen.trainStsWaitingBit)} != 0 && sub != handled",
        turn.toString
      )
    )
    sb.toString
  }

  /** Centres this die's forwarded clock on its data at the partner's receivers,
    * for the software trainer in a Transmitter-initiated sub-state (`substate`,
    * its sec 9.5.3.34 code).
    *
    * Steps the global delay line through `Codegen.trainSwDelayPoints` points
    * `Codegen.trainSwDelayStep` taps apart, running a point test at each (the
    * partner compares every data lane and Valid and reports back), and leaves
    * the line in the middle of the widest run of passing points. With none
    * passing it puts the line back where it was. Each move is a phase-only
    * apply (`clkPhaseAutoApply`), which shuts the TX gate briefly between tests
    * and keeps the lanes' word boundary, so the partner stays aligned. Works at
    * any rate: the line spans more than a UI from 16 GT/s up, and below that
    * the eye is wider than the line and the middle of the line's passing run is
    * inside it.
    */
  def formatTrainSwCenterTxFn(): String = {
    val body = new StringBuilder
    for (
      v <- Seq(
        "orig",
        "taps",
        "pass",
        "r",
        "runLen",
        "runStart",
        "bestLen",
        "bestStart",
        "mid"
      )
    )
      body.append(f.formatDeclare(v))
    def thermo(t: String): String =
      s"(($t >= 64) ? ~${f.formatLong(0)} : ((${f.formatLong(1)} << $t) - ${f.formatLong(1)}))"
    def moveTo(sel: String): String = {
      val m = new StringBuilder
      m.append(formatWriteNamedReg("clkPhaseSel", sel))
      m.append(
        formatWaitClkCfg(
          "train_sw_center_tx: the global delay move never finished"
        )
      )
      m.toString
    }
    def bit(v: String, b: Int): String =
      s"(($v >> ${f.formatLong(b.toLong)}) & ${f.formatLong(1)})"
    body.append(
      f.formatReadReg(
        "regDrv",
        "orig",
        f.formatConstantRef("clkPhaseSel"),
        declareVar = false
      )
    )
    body.append(f.formatAssign("runLen", f.formatLong(0)))
    body.append(f.formatAssign("runStart", f.formatLong(0)))
    body.append(f.formatAssign("bestLen", f.formatLong(0)))
    body.append(f.formatAssign("bestStart", f.formatLong(0)))

    val point = new StringBuilder
    point.append(
      f.formatAssign(
        "taps",
        s"i * ${f.formatLong(Codegen.trainSwDelayStep.toLong)}"
      )
    )
    point.append(moveTo(thermo("taps")))
    // The job: a point test (kind 0) at the Center phase (0) in `substate`,
    // in the upper half of RECAL_STATUS's pair, which is read only
    point.append(
      f.formatWriteReg(
        "regDrv",
        f.formatConstantRef("recalRxBusy"),
        s"(substate << ${f.formatLong(Codegen.trainJobSubstateLsb.toLong)}) | " +
          f.formatLong(1L << Codegen.trainJobGoBit)
      )
    )
    point.append(f.formatAssign("pass", f.formatLong(0)))
    // Our result, popping any the partner sent about our Transmitter
    val poll = new StringBuilder
    poll.append(
      f.formatReadReg(
        "regDrv",
        "r",
        f.formatConstantRef("trainResultPassVec"),
        declareVar = false
      )
    )
    val got = new StringBuilder
    got.append(
      f.formatWriteReg(
        "regDrv",
        f.formatConstantRef("trainCtrlFinish"),
        f.formatLong(1L << Codegen.trainCtrlPopBit)
      )
    )
    val ours = new StringBuilder
    ours.append(
      f.formatAssign("pass", bit("r", Codegen.trainResultAggregateBit))
    )
    ours.append(f.breakStmt())
    got.append(
      f.formatIfStmt(
        s"${bit("r", Codegen.trainResultIsRemoteBit)} == 0",
        ours.toString
      )
    )
    poll.append(
      f.formatIfStmt(
        s"${bit("r", Codegen.trainResultValidBit)} != 0",
        got.toString
      )
    )
    point.append(
      f.formatForLoop("w", Codegen.trainSwResultPolls, poll.toString)
    )
    // The widest run of passing points
    val passed = new StringBuilder
    passed.append(
      f.formatIfStmt("runLen == 0", f.formatAssign("runStart", "taps"))
    )
    passed.append(
      f.formatAssign("runLen", s"runLen + ${f.formatLong(1)}")
    )
    val better = new StringBuilder
    better.append(f.formatAssign("bestLen", "runLen"))
    better.append(f.formatAssign("bestStart", "runStart"))
    passed.append(f.formatIfStmt("runLen > bestLen", better.toString))
    point.append(f.formatIfStmt("pass != 0", passed.toString))
    point.append(
      f.formatIfStmt("pass == 0", f.formatAssign("runLen", f.formatLong(0)))
    )
    body.append(
      f.formatForLoop("i", Codegen.trainSwDelayPoints, point.toString)
    )

    body.append(f.formatIfStmt("bestLen == 0", moveTo("orig")))
    val centre = new StringBuilder
    centre.append(
      f.formatAssign(
        "mid",
        s"bestStart + ((bestLen - ${f.formatLong(1)}) * " +
          s"${f.formatLong(Codegen.trainSwDelayStep.toLong)}) / ${f.formatLong(2)}"
      )
    )
    centre.append(moveTo(thermo("mid")))
    body.append(f.formatIfStmt("bestLen != 0", centre.toString))
    f.formatFn(
      "train_sw_center_tx",
      body.toString,
      args = Seq(Arg("substate", Datatype.Long))
    )
  }

  def formatWriteTxDataChunkFn(): String = {
    val sb = new StringBuilder
    val body = new StringBuilder
    body.append(formatWriteNamedReg("txDataLaneGroup", "group"))
    body.append(formatWriteNamedReg("txDataOffset", "ofs"))
    body.append(
      formatWriteNamedReg(
        "txDataChunkIn0",
        s"(data1 << ${f.formatLong(32)}) | data0"
      )
    )
    body.append(
      formatWriteNamedReg(
        "txDataChunkIn1",
        s"(data3 << ${f.formatLong(32)}) | data2"
      )
    )
    body.append(
      formatWriteNamedReg(
        "txWriteChunk",
        f.formatLong(1)
      )
    )
    sb.append(
      f.formatFn(
        "write_tx_data_chunk",
        body.toString,
        args = Seq(
          Arg("group", Datatype.Long),
          Arg("ofs", Datatype.Long),
          Arg("data0", Datatype.Long),
          Arg("data1", Datatype.Long),
          Arg("data2", Datatype.Long),
          Arg("data3", Datatype.Long)
        )
      )
    )
    sb.toString
  }

  def formatManualSimpleLoopbackFn(): String = {
    val sb = new StringBuilder
    val body = new StringBuilder
    body.append(f.formatFnCall("setup_ucie"))
    body.append(
      formatWriteNamedReg(
        "txPacketsToSend",
        f.formatLong(32)
      )
    )
    val writeChunkOuterLoop = new StringBuilder
    val writeChunkInnerLoop = new StringBuilder
    writeChunkInnerLoop.append(
      f.formatFnCall(
        "write_tx_data_chunk",
        args = Seq(
          "group",
          "ofs",
          f.formatLong(0xdeadbeefL),
          f.formatLong(0xdeadbeefL),
          f.formatLong(0xdeadbeefL),
          f.formatLong(0xdeadbeefL)
        )
      )
    )
    writeChunkOuterLoop.append(
      f.formatForLoop("group", 4, writeChunkInnerLoop.toString)
    )
    writeChunkOuterLoop.append(
      f.formatFnCall(
        "write_tx_data_chunk",
        args = Seq(
          f.formatLong(4),
          "ofs",
          f.formatConstantRef("defaultValid"),
          f.formatConstantRef("defaultTrack"),
          f.formatLong(0),
          f.formatLong(0)
        )
      )
    )
    body.append(f.formatForLoop("ofs", 32, writeChunkOuterLoop.toString))
    body.append(
      formatWriteNamedReg(
        "testTarget",
        f.formatConstantRef("testTargetMainband")
      )
    )
    body.append(
      formatWriteNamedReg(
        "txTestMode",
        f.formatConstantRef("txTestModeManual")
      )
    )
    body.append(
      formatWriteNamedReg(
        "txDataMode",
        f.formatConstantRef("dataModeFinite")
      )
    )
    body.append(
      formatWriteNamedReg(
        "rxDataMode",
        f.formatConstantRef("dataModeInfinite")
      )
    )
    body.append(
      formatWriteNamedReg(
        "txManualRepeatPeriod",
        f.formatLong(0)
      )
    )
    body.append(
      formatWriteNamedReg(
        "txExecute",
        f.formatLong(1)
      )
    )
    val whileBody = new StringBuilder
    whileBody.append(
      f.formatReadReg(
        "regDrv",
        "r",
        f.formatConstantRef("rxPacketsReceived"),
        declareVar = true
      )
    )
    whileBody.append(
      f.formatIfStmt(s"r >= ${f.formatLong(32)}", f.breakStmt())
    )
    body.append(f.formatWhileLoop(f.formatBool(true), whileBody.toString))
    body.append(f.formatPrintStmt("All packets received!"))
    body.append(
      f.formatUcieAssertEq(
        "regDrv",
        f.formatConstantRef("txTestState"),
        f.formatConstantRef("txTestStateDone"),
        msg = Some("TX test state is not done after all packets have been sent")
      )
    )
    body.append(
      f.formatUcieAssertEq(
        "regDrv",
        f.formatConstantRef("txPacketsSent"),
        f.formatLong(32),
        msg = Some("TX packets sent is not 32 after all data has been sent")
      )
    )
    val numLanes = params.numLanes
    val readChunkOuterLoop = new StringBuilder
    readChunkOuterLoop.append(
      formatWriteNamedReg(
        "rxDataOffset",
        "ofs"
      )
    )
    val readChunkInnerLoop = new StringBuilder
    readChunkInnerLoop.append(
      formatWriteNamedReg(
        "rxDataLane",
        "lane"
      )
    )
    readChunkInnerLoop.append(
      f.formatUcieAssertEq(
        "regDrv",
        f.formatConstantRef("rxDataChunk"),
        f.formatLong(0xdeadbeefL),
        msg = Some("RX data chunk does not match expected")
      )
    )
    readChunkOuterLoop.append(
      f.formatForLoop("lane", numLanes, readChunkInnerLoop.toString)
    )
    // Valid and track are outside the data lane loop, so they go on the outer
    // builder. Appending them to the inner one after its `toString` was taken
    // would drop them from the output.
    readChunkOuterLoop.append(
      formatWriteNamedReg(
        "rxDataLane",
        f.formatLong(PhyTest.validLane(numLanes))
      )
    )
    readChunkOuterLoop.append(
      f.formatUcieAssertEq(
        "regDrv",
        f.formatConstantRef("rxDataChunk"),
        f.formatConstantRef("defaultValid"),
        msg = Some("RX valid chunk does not match expected")
      )
    )
    readChunkOuterLoop.append(
      formatWriteNamedReg(
        "rxDataLane",
        f.formatLong(PhyTest.trackLane(numLanes))
      )
    )
    readChunkOuterLoop.append(
      f.formatUcieAssertEq(
        "regDrv",
        f.formatConstantRef("rxDataChunk"),
        f.formatConstantRef("defaultTrack"),
        msg = Some("RX track chunk does not match expected")
      )
    )
    body.append(f.formatForLoop("ofs", 32, readChunkOuterLoop.toString))
    body.append(
      formatExpectClear(
        Seq(
          "txTestFifoUnderflow" -> "Mainband TX queue ran dry",
          "rxTestFifoOverflow" -> "Mainband RX queue overflowed",
          "txDebugFifoUnderflow" -> "TX debug lane queue ran dry"
        )
      )
    )
    sb.append(f.formatFn("manual_simple", body.toString))
    sb.toString
  }

  /** Asserts that each named sticky flag is still clear, with its message. */
  def formatExpectClear(flags: Seq[(String, String)]): String =
    flags.map { case (name, msg) =>
      f.formatUcieAssertEq(
        "regDrv",
        f.formatConstantRef(name),
        f.formatLong(0),
        msg = Some(msg)
      )
    }.mkString

  /** A manual-mode run over the tester's on-chip loopback lane. The TX lane
    * feeds the RX lane directly, so this tests the serializer, driver, AFE and
    * deserializer with no partner die or bump.
    *
    * The lane sends zeros until the pattern starts, and the RX starts capturing
    * at the first one it sees: the lowest set bit of the first word.
    * `0xdeadbeef` has bit 0 set, so capture starts on a word boundary and every
    * offset reads the word back unchanged. If bit 0 were clear, the whole
    * capture would shift by the position of the lowest set bit.
    */
  def formatManualLoopbackFn(): String = {
    val numLanes = params.numLanes
    val loopbackLane = PhyTest.loopbackLane(numLanes)
    val packets = 32
    val sb = new StringBuilder
    val body = new StringBuilder
    body.append(f.formatFnCall("setup_ucie"))
    body.append(
      formatWriteNamedReg("txPacketsToSend", f.formatLong(packets))
    )

    // The loopback lane shares its SRAM group with valid and track; only its
    // own slot in that group carries the pattern.
    val chunkArgs = (0 until 4).map { slot =>
      if (slot == loopbackLane % 4) f.formatLong(0xdeadbeefL)
      else f.formatLong(0)
    }
    val writeChunkLoop = new StringBuilder
    writeChunkLoop.append(
      f.formatFnCall(
        "write_tx_data_chunk",
        args = Seq(f.formatLong(loopbackLane / 4), "ofs") ++ chunkArgs
      )
    )
    body.append(f.formatForLoop("ofs", packets, writeChunkLoop.toString))

    body.append(
      formatWriteNamedReg(
        "testTarget",
        f.formatConstantRef("testTargetLoopback")
      )
    )
    // Arms the loopback TX queue's underflow flag, which only counts from a
    // datapath reset taken with the loopback lane the target.
    body.append(f.formatFnCall("reset_datapath"))
    body.append(
      formatWriteNamedReg("txTestMode", f.formatConstantRef("txTestModeManual"))
    )
    body.append(
      formatWriteNamedReg("txDataMode", f.formatConstantRef("dataModeFinite"))
    )
    body.append(
      formatWriteNamedReg("rxDataMode", f.formatConstantRef("dataModeInfinite"))
    )
    body.append(formatWriteNamedReg("txManualRepeatPeriod", f.formatLong(0)))
    body.append(formatWriteNamedReg("txExecute", f.formatLong(1)))

    val whileBody = new StringBuilder
    whileBody.append(
      f.formatReadReg(
        "regDrv",
        "r",
        f.formatConstantRef("rxPacketsReceived"),
        declareVar = true
      )
    )
    whileBody.append(
      f.formatIfStmt(s"r >= ${f.formatLong(packets)}", f.breakStmt())
    )
    body.append(f.formatWhileLoop(f.formatBool(true), whileBody.toString))
    body.append(f.formatPrintStmt("All loopback packets received!"))
    body.append(
      f.formatUcieAssertEq(
        "regDrv",
        f.formatConstantRef("txTestState"),
        f.formatConstantRef("txTestStateDone"),
        msg = Some("TX test state is not done after the loopback run")
      )
    )
    body.append(
      f.formatUcieAssertEq(
        "regDrv",
        f.formatConstantRef("txPacketsSent"),
        f.formatLong(packets),
        msg = Some("TX packets sent is not the whole loopback run")
      )
    )

    val readChunkLoop = new StringBuilder
    readChunkLoop.append(formatWriteNamedReg("rxDataOffset", "ofs"))
    readChunkLoop.append(
      formatWriteNamedReg("rxDataLane", f.formatLong(loopbackLane))
    )
    readChunkLoop.append(
      f.formatUcieAssertEq(
        "regDrv",
        f.formatConstantRef("rxDataChunk"),
        f.formatLong(0xdeadbeefL),
        msg = Some("RX loopback chunk does not match expected")
      )
    )
    body.append(f.formatForLoop("ofs", packets, readChunkLoop.toString))
    body.append(
      formatExpectClear(
        Seq(
          "loopbackTxFifoUnderflow" -> "Loopback TX queue ran dry",
          "loopbackRxFifoOverflow" -> "Loopback RX queue overflowed"
        )
      )
    )
    sb.append(f.formatFn("manual_loopback", body.toString))
    sb.toString
  }

  /** A single TL write/read round trip over `band`, which is either
    * `mainbandMode` or `sidebandMode`.
    */
  def formatTlLoopbackFn(name: String, band: String): String = {
    val sb = new StringBuilder
    val body = new StringBuilder
    body.append(f.formatFnCall("setup_ucie"))
    body.append(
      formatWriteNamedReg(band, f.formatConstantRef("bandModeTl"))
    )
    body.append(f.formatFnCall("reset_datapath"))
    body.append(f.formatWaitCycles(32))
    body.append(
      f.formatWrite(
        "mbDrv",
        f.formatLong(0),
        f.formatLong(0xdeadbeefL)
      )
    )
    body.append(
      f.formatAssertEq(
        "mbDrv",
        f.formatLong(0),
        f.formatLong(0xdeadbeefL)
      )
    )
    if (band == "mainbandMode") {
      body.append(
        formatExpectClear(
          Seq("tlRxFifoOverflow" -> "TL path RX queue overflowed")
        )
      )
    }
    sb.append(f.formatFn(name, body.toString))
    sb.toString
  }

  /** Sends one packet over the sideband with both bands left under PhyTest, and
    * checks it comes back bit exact through the MMIO staging registers.
    */
  def formatSbManualLoopbackFn(): String = {
    val sb = new StringBuilder
    val body = new StringBuilder
    // LSB and MSB are both 0, so nothing about the packet can act as framing.
    val packet = 0x0123456789abcdeL
    def expect(reg: String, value: String, msg: String): String =
      f.formatUcieAssertEq(
        "regDrv",
        f.formatConstantRef(reg),
        value,
        msg = Some(msg)
      )

    body.append(f.formatFnCall("setup_ucie"))
    body.append(
      formatWriteNamedReg("sidebandMode", f.formatConstantRef("bandModeManual"))
    )
    body.append(formatWriteNamedReg("sbRxRst", f.formatLong(1)))
    body.append(f.formatWaitCycles(16))
    body.append(formatWriteNamedReg("sbTxPacket", f.formatLong(packet)))
    body.append(formatWriteNamedReg("sbTxSend", f.formatLong(1)))
    body.append(f.formatWaitCycles(256))
    body.append(
      expect(
        "sbTxBusy",
        f.formatLong(0),
        "Sideband TX still busy after the packet should have gone out"
      )
    )
    body.append(
      expect(
        "sbRxValid",
        f.formatLong(1),
        "Sideband RX did not receive the looped back packet"
      )
    )
    body.append(
      expect(
        "sbRxPacket",
        f.formatLong(packet),
        "Sideband RX packet does not match what was sent"
      )
    )
    body.append(
      expect("sbRxOverflow", f.formatLong(0), "Sideband RX overflowed")
    )
    body.append(formatWriteNamedReg("sbRxPop", f.formatLong(1)))
    body.append(f.formatWaitCycles(16))
    body.append(
      expect(
        "sbRxValid",
        f.formatLong(0),
        "Sideband RX still valid after popping the only packet"
      )
    )
    sb.append(f.formatFn("sb_manual", body.toString))
    sb.toString
  }

  def formatTlSimpleLoopbackFn(): String =
    formatTlLoopbackFn("tl_simple", "mainbandMode")

  def formatTlSidebandLoopbackFn(): String =
    formatTlLoopbackFn("tl_sideband", "sidebandMode")

  def formatTlLongLoopbackFn(): String = {
    val sb = new StringBuilder
    val body = new StringBuilder
    body.append(f.formatFnCall("setup_ucie"))
    body.append(
      formatWriteNamedReg("mainbandMode", f.formatConstantRef("bandModeTl"))
    )
    body.append(f.formatFnCall("reset_datapath"))
    body.append(f.formatWaitCycles(32))
    for (i <- 0 until 32) {
      body.append(
        f.formatWrite(
          "mbDrv",
          f.formatLong(i.toLong * 8L),
          f.formatLong(i.toLong * 0x0100010001000100L)
        )
      )
    }
    for (i <- 0 until 32) {
      body.append(
        f.formatAssertEq(
          "mbDrv",
          f.formatLong(i.toLong * 8L),
          f.formatLong(i.toLong * 0x0100010001000100L)
        )
      )
    }
    sb.append(f.formatFn("tl_long", body.toString))
    sb.toString
  }

  /** Waits `reads` reads of a clock register block register: at least that many
    * chip clock cycles. C has no timer, and each read takes at least a chip
    * clock cycle, as `wait_tx_gate` relies on.
    */
  def formatZqWaitFn(): String = {
    val body = new StringBuilder
    body.append(f.formatDeclare("i"))
    body.append(f.formatDeclare("r"))
    body.append(f.formatDeclare("v"))
    body.append(f.formatAssign("i", f.formatLong(0)))
    body.append(f.formatAssign("v", f.formatLong(0)))
    val loop = new StringBuilder
    loop.append(
      f.formatReadReg(
        "regDrv",
        "r",
        f.formatConstantRef("zqCmpOut"),
        declareVar = false
      )
    )
    // Kept, so the read counts as used
    loop.append(f.formatAssign("v", "v | r"))
    loop.append(f.formatAssign("i", s"i + ${f.formatLong(1)}"))
    body.append(f.formatWhileLoop("i < reads", loop.toString))
    f.formatFn(
      "zq_wait",
      body.toString,
      args = Seq(Arg("reads", Datatype.Long))
    )
  }

  /** The steps of a ZQ calibration whose result can't be used, one bit each
    * (bit `zqStepTerm` first): those that saturated (`sat`, as the calibration
    * returns it), and those whose code is below what a fitted resistor gives:
    * fewer than `Codegen.zqMinTermCode` for the termination, fewer than
    * `Codegen.zqMinSegments` segments for the pull-up or pull-down. With no
    * resistor the pad floats; floating low, the searches saturate, but floating
    * high they can end one code above 0 with none saturated. 0: apply the codes
    * (`zq_apply`).
    */
  def formatZqBadStepsFn(): String = {
    val body = new StringBuilder
    val one = f.formatLong(1)
    body.append(f.formatDeclare("bad"))
    body.append(f.formatAssign("bad", "sat"))
    def flag(cond: String, step: String) =
      f.formatIfStmt(
        cond,
        f.formatAssign(
          "bad",
          s"bad | ($one << ${f.formatConstantRef(step)})"
        )
      )
    body.append(
      flag(s"res_on < ${f.formatConstantRef("zqMinTermCode")}", "zqStepTerm")
    )
    // Thermometer codes: n segments or more is segment n - 1 on
    for (
      (code, step) <- Seq("enp" -> "zqStepPullUp", "enn" -> "zqStepPullDown")
    )
      body.append(
        flag(
          s"(($code >> (${f.formatConstantRef("zqMinSegments")} - $one)) & $one) == ${f
              .formatLong(0)}",
          step
        )
      )
    f.formatPureFn(
      "zq_bad_steps",
      body.toString,
      Seq("sat", "res_on", "enp", "enn").map(Arg(_, Datatype.Long)),
      "bad"
    )
  }

  /** Prints `what` with the steps and codes if `zq_bad_steps` finds a code
    * below what a fitted resistor gives in a step that did not saturate.
    */
  private def formatZqWindowWarning(
      what: String,
      sat: String,
      resOn: String,
      enp: String,
      enn: String
  ): String = {
    val sb = new StringBuilder
    sb.append(f.formatAssign("x", s"zq_bad_steps($sat, $resOn, $enp, $enn)"))
    sb.append(
      f.formatIfStmt(
        s"(x & ~$sat) != ${f.formatLong(0)}",
        f.formatPrintValues(
          s"$what: codes too low for a fitted ZQ resistor (is one fitted?), " +
            "bad steps and codes",
          Seq("x", resOn, enp, enn)
        )
      )
    )
    sb.toString
  }

  /** Runs a ZQ calibration on the controller and returns its results: `done` (0
    * if it never finished), `sat` (per step, bit `zqStepTerm` first: the search
    * ended at a code limit, so that step's target is out of range, as with no
    * resistor on the ZQ bump), and the codes as the lanes take them: `res_on`
    * for `RES_ON`, `enp` and `enn` one bit per driver segment. Apply the codes
    * only if `done` and `zq_bad_steps` gives 0: a floating pad can give codes
    * with no step saturated. Prints if a code is too low for a fitted resistor.
    *
    * Leaves manual mode, raises `zqCalStart` with it low long enough for the
    * controller to see the edge, polls `zqCalDone` up to `Codegen.zqPollTries`
    * times, reads the results and drops `zqCalStart`. A calibration takes 10 to
    * 30 us at a 500 MHz chip clock. `done` clears only as the controller takes
    * the start edge, a few cycles after the write, so the poll starts after
    * `zqSyncReads` reads and cannot see the last calibration's.
    *
    * Only on the link with the ZQ calibration (`hasZqCal`); elsewhere `done`
    * stays 0. The codes then go to every link with `zq_apply`.
    */
  def formatZqCalibrateFn(): String = {
    val body = new StringBuilder
    for (v <- Seq("d", "s", "r", "p", "n", "x")) body.append(f.formatDeclare(v))
    body.append(formatWriteNamedReg("zqManualEn", f.formatLong(0)))
    body.append(formatWriteNamedReg("zqCalStart", f.formatLong(0)))
    body.append(
      f.formatFnCall("zq_wait", Seq(f.formatConstantRef("zqSyncReads")))
    )
    body.append(formatWriteNamedReg("zqCalStart", f.formatLong(1)))
    body.append(
      f.formatFnCall("zq_wait", Seq(f.formatConstantRef("zqSyncReads")))
    )
    body.append(f.formatAssign("d", f.formatLong(0)))
    val poll = new StringBuilder
    poll.append(
      f.formatReadReg(
        "regDrv",
        "d",
        f.formatConstantRef("zqCalDone"),
        declareVar = false
      )
    )
    poll.append(f.formatIfStmt(s"d != ${f.formatLong(0)}", f.breakStmt()))
    body.append(f.formatForLoop("w", Codegen.zqPollTries, poll.toString))
    body.append(
      f.formatIfStmt(
        s"d == ${f.formatLong(0)}",
        f.formatPrintStmt(
          "zq_calibrate: the calibration never finished; is this the link " +
            "with the ZQ calibration?"
        )
      )
    )
    body.append(f.formatAssignOut("done", "d"))
    for (
      (out, v, reg) <- Seq(
        ("sat", "s", "zqCalSat"),
        ("res_on", "r", "zqCalResOnCode"),
        ("enp", "p", "zqCalEnpCode"),
        ("enn", "n", "zqCalEnnCode")
      )
    ) {
      body.append(
        f.formatReadReg(
          "regDrv",
          v,
          f.formatConstantRef(reg),
          declareVar = false
        )
      )
      body.append(f.formatAssignOut(out, v))
    }
    body.append(formatWriteNamedReg("zqCalStart", f.formatLong(0)))
    body.append(
      f.formatIfStmt(
        s"d != ${f.formatLong(0)}",
        formatZqWindowWarning("zq_calibrate", "s", "r", "p", "n")
      )
    )
    f.formatFn(
      "zq_calibrate",
      body.toString,
      args = Seq(
        Arg("done", Datatype.LongOut),
        Arg("sat", Datatype.LongOut),
        Arg("res_on", Datatype.LongOut),
        Arg("enp", Datatype.LongOut),
        Arg("enn", Datatype.LongOut)
      )
    )
  }

  /** Writes ZQ calibration codes into every lane of the link at `base`, by
    * read-modify-write so nothing else moves: `enp` and `enn` (one bit per
    * segment, as `zq_calibrate` returns them) into the driver of every TX tile
    * word that is driving (any `ENP` or `ENN` bit on), the data, valid, track
    * and clock lanes, the loopback lane's slot and the TX data debug lane
    * (`debugTxctlTile`); `res_on` into every RX lane's `resOn`, both clock
    * bumps and the loopback lane included, and into every rate table entry's
    * termination code.
    *
    * PhyTest runs the lanes on these. The UCIe controller drives its enabled
    * lanes at them too, and terminates a lane with the rate table's code for
    * the operating rate, which this fills at every rate and then selects by
    * setting `rxTermFromRateTable` (out of reset the controller terminates with
    * every leg on). `set_rate_cfg` and `set_rate_cfg_with_phase` keep an
    * entry's code. `ucieRxTermFromPhyTest` instead keeps PhyTest's `resOn`.
    *
    * `VREF` stays where it is: the terminated code suits the calibrated
    * termination as it does every leg.
    *
    * A driver that is off (every `ENP` and `ENN` bit clear) stays off, so
    * switch a lane on before applying the codes to it. `setup_ucie` drives
    * every lane at full strength and termination, so run this after it. So do
    * the UCIe controller's bring-ups, and they train before they return, so
    * this after them is too late for training: hand the codes to their `_zq`
    * variants instead.
    */
  def formatZqApplyFn(): String = {
    val body = new StringBuilder
    body.append(f.formatDeclare("v"))
    body.append(f.formatDeclare("mask"))
    body.append(f.formatDeclare("drive"))
    body.append(f.formatDeclare("term"))
    body.append(
      f.formatAssign(
        "mask",
        s"${f.formatConstantRef("txCtlEnpMask")} | ${f.formatConstantRef("txCtlEnnMask")}"
      )
    )
    body.append(
      f.formatAssign(
        "drive",
        s"((enp << ${f.formatConstantRef("txCtlEnpLsb")}) & " +
          s"${f.formatConstantRef("txCtlEnpMask")}) | " +
          s"((enn << ${f.formatConstantRef("txCtlEnnLsb")}) & " +
          s"${f.formatConstantRef("txCtlEnnMask")})"
      )
    )
    body.append(
      f.formatAssign(
        "term",
        s"(res_on << ${f.formatConstantRef("rateCfgRxTermCodeLsb")}) & " +
          f.formatConstantRef("rateCfgRxTermCodeMask")
      )
    )
    val tileAddr = s"${f.formatConstantRef("txctl")} + i * " +
      s"${f.formatConstantRef("txctlWidth")} + ${f.formatConstantRef("txctlTileOfs")}"
    val tx = new StringBuilder
    tx.append(f.formatReadReg("regDrv", "v", tileAddr, declareVar = false))
    tx.append(
      f.formatIfStmt(
        "(v & mask) != 0",
        f.formatWriteReg("regDrv", tileAddr, "(v & ~mask) | drive")
      )
    )
    // Every slot: the lanes, then the loopback lane's
    body.append(f.formatForLoop("i", params.numLanes + 5, tx.toString))
    val debugAddr = f.formatConstantRef("debugTxctlTile")
    body.append(f.formatReadReg("regDrv", "v", debugAddr, declareVar = false))
    body.append(
      f.formatIfStmt(
        "(v & mask) != 0",
        f.formatWriteReg("regDrv", debugAddr, "(v & ~mask) | drive")
      )
    )
    val rx = new StringBuilder
    rx.append(
      f.formatWriteReg(
        "regDrv",
        s"${f.formatConstantRef("rxctl")} + i * " +
          s"${f.formatConstantRef("rxctlWidth")} + ${f.formatConstantRef("rxctlResOnOfs")}",
        "res_on"
      )
    )
    body.append(f.formatForLoop("i", params.numLanes + 5, rx.toString))
    val rateAddr = s"${f.formatConstantRef("rateCfg")} + i * " +
      f.formatConstantRef("rateCfgWidth")
    val rate = new StringBuilder
    rate.append(f.formatReadReg("regDrv", "v", rateAddr, declareVar = false))
    rate.append(
      f.formatWriteReg(
        "regDrv",
        rateAddr,
        s"(v & ~${f.formatConstantRef("rateCfgRxTermCodeMask")}) | term"
      )
    )
    body.append(f.formatForLoop("i", UcieClkRegs.rateCfgs, rate.toString))
    // The controller takes the codes just written, not every leg
    body.append(formatWriteNamedReg("rxTermFromRateTable", f.formatLong(1)))
    f.formatFn(
      "zq_apply",
      body.toString,
      args = Seq(
        Arg("res_on", Datatype.Long),
        Arg("enp", Datatype.Long),
        Arg("enn", Datatype.Long)
      )
    )
  }

  /** One comparator decision of `zq_calibrate_manual`, as the controller takes
    * it: drives step `step`'s replica at `code` (binary for the termination,
    * that many segments for the pull-up and pull-down), waits `zqSettleReads`
    * reads for the macro to settle, raises and lowers the strobe, waits for the
    * controller's synchronizer and reads that step's comparator. The
    * comparator's inputs are exchanged with `swap`, so its output is inverted
    * then. `up` is the direction the search moves: 1 for a larger code, a
    * termination or pull-down too weak, a pull-up too strong the other way
    * round.
    */
  def formatZqManualDecideFn(): String = {
    val body = new StringBuilder
    val one = f.formatLong(1)
    val segments = s"(($one << code) - $one)"
    body.append(f.formatDeclare("v"))
    body.append(f.formatDeclare("act"))
    for (
      (step, reg, value) <- Seq(
        (ZqCal.TermStep, "zqManualResOnPad", "code"),
        (ZqCal.PullUpStep, "zqManualEnp", segments),
        (ZqCal.PullDownStep, "zqManualEnn", segments)
      )
    ) {
      body.append(
        f.formatIfStmt(
          s"step == ${f.formatLong(step)}",
          formatWriteNamedReg(reg, value)
        )
      )
    }
    body.append(
      f.formatFnCall("zq_wait", Seq(f.formatConstantRef("zqSettleReads")))
    )
    body.append(formatWriteNamedReg("zqManualClk", one))
    body.append(formatWriteNamedReg("zqManualClk", f.formatLong(0)))
    body.append(
      f.formatFnCall("zq_wait", Seq(f.formatConstantRef("zqSyncReads")))
    )
    body.append(
      f.formatReadReg(
        "regDrv",
        "v",
        f.formatConstantRef("zqCmpOut"),
        declareVar = false
      )
    )
    // Above its reference, with the inputs back the right way round
    body.append(f.formatAssign("act", s"((v >> step) & $one) ^ swap"))
    body.append(
      f.formatAssignOut(
        "up",
        s"(step == ${f.formatLong(ZqCal.PullUpStep)}) ? (act ^ $one) : act"
      )
    )
    f.formatFn(
      "zq_manual_decide",
      body.toString,
      args = Seq(
        Arg("step", Datatype.Long),
        Arg("code", Datatype.Long),
        Arg("swap", Datatype.Long),
        Arg("up", Datatype.LongOut)
      )
    )
  }

  /** One pass of `zq_calibrate_manual`'s search for step `step`, from code
    * `start` with the comparator's inputs exchanged if `swap`: one code at a
    * time until the direction reverses, keeping the larger (stronger) of the
    * two codes around the reversal, or until the code limit, which sets `sat`.
    * The controller's rules (`zq_cal_ctrl.v`, "END OF A PASS").
    */
  def formatZqManualPassFn(): String = {
    val body = new StringBuilder
    val (zero, one) = (f.formatLong(0), f.formatLong(1))
    for (v <- Seq("c", "up", "prev_up", "first", "limit", "s"))
      body.append(f.formatDeclare(v))
    body.append(f.formatAssign("c", "start"))
    body.append(f.formatAssign("first", one))
    body.append(f.formatAssign("prev_up", zero))
    body.append(f.formatAssign("s", zero))
    body.append(
      f.formatAssign(
        "limit",
        s"(step == ${f.formatLong(ZqCal.TermStep)}) ? " +
          s"${f.formatConstantRef("zqTermMaxCode")} : ${f.formatConstantRef("zqSegments")}"
      )
    )
    val loop = new StringBuilder
    loop.append(
      f.formatFnCall(
        "zq_manual_decide",
        Seq("step", "c", "swap", f.formatOutArg("up"))
      )
    )
    loop.append(
      f.formatIfStmt(
        s"first == $zero && up != prev_up",
        f.formatAssign("c", "c + up") + f.breakStmt()
      )
    )
    loop.append(
      f.formatIfStmt(
        s"(up != $zero && c == limit) || (up == $zero && c == $zero)",
        f.formatAssign("s", one) + f.breakStmt()
      )
    )
    loop.append(f.formatAssign("c", s"(up != $zero) ? c + $one : c - $one"))
    loop.append(f.formatAssign("first", zero))
    loop.append(f.formatAssign("prev_up", "up"))
    body.append(f.formatForLoop("d", Codegen.zqMaxDecisions, loop.toString))
    body.append(f.formatAssignOut("code", "c"))
    body.append(f.formatAssignOut("sat", "s"))
    f.formatFn(
      "zq_manual_pass",
      body.toString,
      args = Seq(
        Arg("step", Datatype.Long),
        Arg("start", Datatype.Long),
        Arg("swap", Datatype.Long),
        Arg("code", Datatype.LongOut),
        Arg("sat", Datatype.LongOut)
      )
    )
  }

  /** Runs the controller's calibration in software, through the manual
    * registers, and returns what `zq_calibrate` would: `sat` and the three
    * codes, with the same check (`zq_bad_steps`). For bring-up, to watch or
    * vary each decision; on the same macro it finds the controller's codes.
    *
    * The macro's inputs go to rest (all 0) and the controller to manual mode.
    * Then each step, termination, pull-up, pull-down, runs two passes of
    * `zq_manual_pass` from code 0: pass A with the comparator's inputs as they
    * are, pass B from pass A's code with them exchanged (`zqManualSwap`), which
    * cancels the comparator's offset. The step's code is the mean, a half
    * rounded up: (A + B + 1) / 2. The pull-up runs loaded by the termination's
    * code (`zqManualResOnInt`), and the pull-down with the pad's termination
    * off. Each decision waits `zqSettleReads` reads after the inputs or the
    * swap change, as the controller does. Ends with the inputs at rest and
    * manual mode off, so the controller has the macro again.
    */
  def formatZqCalibrateManualFn(): String = {
    val body = new StringBuilder
    val (zero, one) = (f.formatLong(0), f.formatLong(1))
    for (v <- Seq("a", "sa", "b", "sb", "s", "term", "pu", "pd", "x"))
      body.append(f.formatDeclare(v))
    val rest = Seq(
      "zqManualClk",
      "zqManualSwap",
      "zqManualResOnPad",
      "zqManualResOnInt",
      "zqManualEnp",
      "zqManualEnn"
    ).map(formatWriteNamedReg(_, zero)).mkString
    body.append(rest)
    body.append(formatWriteNamedReg("zqManualEn", one))
    body.append(f.formatAssign("s", zero))
    for (
      (step, result) <- Seq(
        ZqCal.TermStep -> "term",
        ZqCal.PullUpStep -> "pu",
        ZqCal.PullDownStep -> "pd"
      )
    ) {
      // Only this step's replica: the pull-up loaded by the termination's
      // code, the pull-down with the pad's termination off
      if (step == ZqCal.PullUpStep) {
        body.append(formatWriteNamedReg("zqManualResOnPad", zero))
        body.append(formatWriteNamedReg("zqManualResOnInt", "term"))
      }
      if (step == ZqCal.PullDownStep) {
        body.append(formatWriteNamedReg("zqManualResOnInt", zero))
        body.append(formatWriteNamedReg("zqManualEnp", zero))
      }
      val k = f.formatLong(step)
      body.append(
        f.formatFnCall(
          "zq_manual_pass",
          Seq(k, zero, zero, f.formatOutArg("a"), f.formatOutArg("sa"))
        )
      )
      body.append(formatWriteNamedReg("zqManualSwap", one))
      body.append(
        f.formatFnCall(
          "zq_manual_pass",
          Seq(k, "a", one, f.formatOutArg("b"), f.formatOutArg("sb"))
        )
      )
      body.append(formatWriteNamedReg("zqManualSwap", zero))
      body.append(f.formatAssign(result, s"(a + b + $one) >> $one"))
      body.append(f.formatAssign("s", s"s | ((sa | sb) << $k)"))
    }
    body.append(rest)
    body.append(formatWriteNamedReg("zqManualEn", zero))
    body.append(f.formatAssignOut("sat", "s"))
    body.append(f.formatAssignOut("res_on", "term"))
    body.append(f.formatAssignOut("enp", s"($one << pu) - $one"))
    body.append(f.formatAssignOut("enn", s"($one << pd) - $one"))
    body.append(
      formatZqWindowWarning(
        "zq_calibrate_manual",
        "s",
        "term",
        s"(($one << pu) - $one)",
        s"(($one << pd) - $one)"
      )
    )
    f.formatFn(
      "zq_calibrate_manual",
      body.toString,
      args = Seq(
        Arg("sat", Datatype.LongOut),
        Arg("res_on", Datatype.LongOut),
        Arg("enp", Datatype.LongOut),
        Arg("enn", Datatype.LongOut)
      )
    )
  }

  /** The ZQ calibration helpers, callees first. */
  def formatZqFns(): String =
    Seq(
      formatZqWaitFn(),
      formatZqBadStepsFn(),
      formatZqCalibrateFn(),
      formatZqApplyFn(),
      formatZqManualDecideFn(),
      formatZqManualPassFn(),
      formatZqCalibrateManualFn()
    ).mkString

  def formatDefines(): String =
    Codegen.requireUniqueDefines(formatRegs() + formatConstants())

  def formatFns(): String = {
    val sb = new StringBuilder
    sb.append(formatResetDatapathFn())
    sb.append(formatResetFsmsFn())
    sb.append(formatWriteTxctlFn())
    sb.append(formatWriteRxctlFn())
    sb.append(formatSetClkEnFn())
    sb.append(formatWaitTxGateFn())
    sb.append(formatSetRateCfgFn())
    sb.append(formatSetRateCfgWithPhaseFn())
    sb.append(formatSetRepairClkPhaseFn())
    sb.append(formatSetFreqSelAutoFn())
    sb.append(formatSetClkManualFn())
    sb.append(formatApplyClkCfgFn())
    sb.append(formatSetUngateSrcFn())
    sb.append(formatReleaseClkGateFn())
    sb.append(formatResetUcieFn())
    sb.append(formatResetDividersFn())
    sb.append(formatSetMainClkFn())
    sb.append(formatSetTxPhaseFn())
    sb.append(formatUseInternalClkFn())
    sb.append(formatSetRxClkEnFn())
    sb.append(formatSetGlobalDelayFn())
    sb.append(formatSetTxPhaseAndDelayFn())
    sb.append(formatPhaseSweepCodeFn())
    sb.append(formatSetTxDelayFn())
    sb.append(formatSetRxVrefFn())
    sb.append(formatSetRxTerminationFn())
    sb.append(formatSetRxDelayFn())
    sb.append(formatSetupUcieFn())
    sb.append(formatSetStrobeInActiveFn())
    sb.append(formatSetTxClkParkLowFn())
    sb.append(formatWaitLinkTrainingFn())
    sb.append(formatSetupUcieDigitalFn())
    sb.append(formatSetupUcieDigitalFn(atRate = true))
    sb.append(formatTrainSwCenterTxFn())
    sb.append(formatWaitLinkTrainingFn(swTrained = true))
    sb.append(formatSetupUcieDigitalFn(atRate = true, swTrained = true))
    sb.append(formatSeedLfsrsFn())
    sb.append(formatRunLfsrFn())
    sb.append(formatRxArmLfsrFn())
    sb.append(formatTxSendLfsrFn())
    sb.append(formatRxWaitPacketsFn())
    sb.append(formatRxWaitRunFn())
    sb.append(formatRxReportErrorsFn())
    sb.append(formatTxReportFn())
    sb.append(formatScreenClassFn())
    sb.append(formatReportTrackFn())
    sb.append(formatPsijReadCodeFn())
    sb.append(formatPsijBringUpFn())
    sb.append(formatSetFwdClkPhaseFn())
    sb.append(formatGateCheckRxArmFn())
    sb.append(formatGateCheckTxSendFn())
    sb.append(formatGateCheckReportFn())
    sb.append(formatGateCheckTxDoneFn())
    sb.append(formatGateCheckFn())
    sb.append(formatGateCheckPickFn())
    sb.append(formatRepairClkSetupFn())
    sb.append(formatRepairClkPhaseFn())
    sb.append(formatRepairClkArmFn())
    sb.append(formatRepairClkSendFn())
    sb.append(formatRepairClkReportFn())
    sb.append(formatRepairClkRestoreFn())
    sb.append(formatPllCodeStateFn())
    sb.append(formatPllLockUngateFn())
    sb.append(formatSetMainClkLockedFn())
    sb.append(formatAbandonRateChangeFn())
    sb.append(formatAlignRxWordsSetupFn())
    sb.append(formatAlignRxWordsApplyFn())
    sb.append(formatAlignRxWordsFn())
    sb.append(formatWriteTxDataChunkFn())
    sb.append(formatManualSimpleLoopbackFn())
    sb.append(formatManualLoopbackFn())
    sb.append(formatSbManualLoopbackFn())
    sb.append(formatTlSimpleLoopbackFn())
    sb.append(formatTlSidebandLoopbackFn())
    sb.append(formatTlLongLoopbackFn())
    sb.append(formatZqFns())
    // After `zq_bad_steps`, which they call
    sb.append(formatSetupUcieDigitalFn(zq = true))
    sb.append(formatSetupUcieDigitalFn(atRate = true, zq = true))
    sb.append(
      formatSetupUcieDigitalFn(atRate = true, swTrained = true, zq = true)
    )
    sb.toString
  }

  def formatAll(): String = {
    val sb = new StringBuilder
    sb.append(formatDefines())
    sb.append(formatFns())
    sb.toString
  }
}

/** Generates a C header (`ucie.h`) that mirrors the SystemVerilog setup
  * sequence from `Codegen`: `#define`s for register offsets and tuned
  * constants, plus `static inline` helpers for `write_txctl`, `write_rxctl`,
  * `set_tx_delay`, `set_rx_vref`, `set_rx_termination`, `reset_datapath`,
  * `reset_fsms`, `setup_ucie`, `setup_ucie_digital`, `seed_lfsrs`, and
  * `run_lfsr`. RISC-V test programs `#include` it to program the UCIe MMIO
  * registers from C. `set_tx_delay` through `run_lfsr` (except
  * `setup_ucie_digital`) are enough to train a lane as
  * `TrainMainbandTestDriver` does in simulation.
  *
  * Run with one argument, the destination path: ./mill ucie.runMain
  * edu.berkeley.cs.uciedigital.tilelink.GenUcieHeader <path>
  */
object GenUcieHeader {

  /** How to regenerate the header this object emits by default. A downstream
    * chip generating the header from its own parameters passes its own command
    * so the file says how to reproduce it.
    */
  val defaultRegenCommand =
    "./mill ucie.runMain edu.berkeley.cs.uciedigital.tilelink.GenUcieHeader <path>"

  def render(
      params: UcieTLParams = Codegen.ucieParams,
      regenCommand: String = defaultRegenCommand
  ): String = {
    val cg = new Codegen(new CFormatter, params)
    val sb = new StringBuilder
    sb.append(
      "// Auto-generated by edu.berkeley.cs.uciedigital.tilelink.GenUcieHeader.\n"
    )
    sb.append("// Regenerate via:\n")
    sb.append(s"//   $regenCommand\n")
    sb.append("// DO NOT EDIT.\n\n")
    sb.append("#ifndef __UCIE_H__\n")
    sb.append("#define __UCIE_H__\n\n")
    sb.append("#include <stdint.h>\n")
    sb.append("#include <assert.h>\n")
    sb.append("#include <inttypes.h>\n")
    sb.append("#include \"mmio.h\"\n\n")
    sb.append(
      "// === Register offsets (relative to the UCIe MMIO base, e.g. 0x8000) ===\n"
    )
    val regs = cg.formatRegs()
    val constants = cg.formatConstants()
    Codegen.requireUniqueDefines(regs + constants)
    sb.append(regs)
    sb.append("\n// === Constants ===\n")
    sb.append(constants)
    sb.append("\n// === Helper functions ===\n")
    sb.append(cg.formatResetDatapathFn())
    sb.append(cg.formatResetFsmsFn())
    sb.append("\n")
    sb.append(cg.formatWriteTxctlFn())
    sb.append("\n")
    sb.append(cg.formatWriteRxctlFn())
    sb.append("\n")
    sb.append(cg.formatSetClkEnFn())
    sb.append(cg.formatWaitTxGateFn())
    sb.append(cg.formatSetRateCfgFn())
    sb.append(cg.formatSetRateCfgWithPhaseFn())
    sb.append(cg.formatSetRepairClkPhaseFn())
    sb.append(cg.formatSetFreqSelAutoFn())
    sb.append(cg.formatSetClkManualFn())
    sb.append(cg.formatApplyClkCfgFn())
    sb.append(cg.formatSetUngateSrcFn())
    sb.append(cg.formatReleaseClkGateFn())
    sb.append(cg.formatResetUcieFn())
    sb.append(cg.formatResetDividersFn())
    sb.append(cg.formatSetMainClkFn())
    sb.append(cg.formatSetTxPhaseFn())
    sb.append(cg.formatUseInternalClkFn())
    sb.append(cg.formatSetRxClkEnFn())
    sb.append(cg.formatSetGlobalDelayFn())
    sb.append(cg.formatSetTxPhaseAndDelayFn())
    sb.append(cg.formatPhaseSweepCodeFn())
    sb.append(cg.formatSetTxDelayFn())
    sb.append("\n")
    sb.append(cg.formatSetRxVrefFn())
    sb.append(cg.formatSetRxTerminationFn())
    sb.append(cg.formatSetRxDelayFn())
    sb.append("\n")
    sb.append(cg.formatSetupUcieFn())
    sb.append("\n")
    // In C a function has to come before its callers: `align_rx_words` runs
    // PhyTest through the two below.
    sb.append(cg.formatSeedLfsrsFn())
    sb.append("\n")
    sb.append(cg.formatRunLfsrFn())
    sb.append("\n")
    // Bring-up measurements: each die's half of a run between two dies, the
    // counts as printed lines, and software PLL lock detection (which
    // `setup_ucie_digital` calls, so it comes before it)
    sb.append(cg.formatRxArmLfsrFn())
    sb.append(cg.formatTxSendLfsrFn())
    sb.append(cg.formatRxWaitPacketsFn())
    sb.append(cg.formatRxWaitRunFn())
    sb.append(cg.formatRxReportErrorsFn())
    sb.append(cg.formatTxReportFn())
    sb.append(cg.formatScreenClassFn())
    sb.append(cg.formatReportTrackFn())
    // The PSIJ tracker's bring-up (after `set_rx_delay`, which it calls)
    sb.append(cg.formatPsijReadCodeFn())
    sb.append(cg.formatPsijBringUpFn())
    // The gated-clock check (step 11), its halves before the loopback form
    sb.append(cg.formatSetFwdClkPhaseFn())
    sb.append(cg.formatGateCheckRxArmFn())
    sb.append(cg.formatGateCheckTxSendFn())
    sb.append(cg.formatGateCheckReportFn())
    sb.append(cg.formatGateCheckTxDoneFn())
    sb.append(cg.formatGateCheckFn())
    sb.append(cg.formatGateCheckPickFn())
    // The clock-lane check under PhyTest
    sb.append(cg.formatWriteTxDataChunkFn())
    sb.append(cg.formatRepairClkSetupFn())
    sb.append(cg.formatRepairClkPhaseFn())
    sb.append(cg.formatRepairClkArmFn())
    sb.append(cg.formatRepairClkSendFn())
    sb.append(cg.formatRepairClkReportFn())
    sb.append(cg.formatRepairClkRestoreFn())
    sb.append(cg.formatPllCodeStateFn())
    sb.append(cg.formatPllLockUngateFn())
    sb.append(cg.formatSetMainClkLockedFn())
    sb.append(cg.formatAbandonRateChangeFn())
    sb.append("\n")
    sb.append(cg.formatAlignRxWordsSetupFn())
    sb.append(cg.formatAlignRxWordsApplyFn())
    sb.append(cg.formatAlignRxWordsFn())
    sb.append("\n")
    sb.append(cg.formatSetStrobeInActiveFn())
    sb.append(cg.formatSetTxClkParkLowFn())
    sb.append("\n")
    sb.append(cg.formatWaitLinkTrainingFn())
    sb.append("\n")
    sb.append(cg.formatSetupUcieDigitalFn())
    sb.append("\n")
    sb.append(cg.formatSetupUcieDigitalFn(atRate = true))
    sb.append("\n")
    // `setup_ucie_digital_sw_trained` calls these
    sb.append(cg.formatTrainSwCenterTxFn())
    sb.append(cg.formatWaitLinkTrainingFn(swTrained = true))
    sb.append("\n")
    sb.append(cg.formatSetupUcieDigitalFn(atRate = true, swTrained = true))
    sb.append("\n")
    sb.append(cg.formatZqFns())
    sb.append("\n")
    // After `zq_bad_steps`, which they call
    sb.append(cg.formatSetupUcieDigitalFn(zq = true))
    sb.append("\n")
    sb.append(cg.formatSetupUcieDigitalFn(atRate = true, zq = true))
    sb.append("\n")
    sb.append(
      cg.formatSetupUcieDigitalFn(atRate = true, swTrained = true, zq = true)
    )
    sb.append("\n#endif\n")
    sb.toString
  }

  def main(args: Array[String]): Unit = {
    require(
      args.length == 1,
      s"Usage: GenUcieHeader <output-path>; got ${args.mkString(" ")}"
    )
    val out = os.Path(args(0), os.pwd)
    os.makeDir.all(out / os.up)
    os.write.over(out, render())
    println(s"Wrote $out")
  }
}

package edu.berkeley.cs.uciedigital.regs

import chisel3._
import circt.stage.ChiselStage
import edu.berkeley.cs.uciedigital.common.{
  LTSMState,
  LinkWidth,
  PhySlots,
  SpeedMode
}
import edu.berkeley.cs.uciedigital.config.{UcieDigitalTopParams, UcieTiming}
import edu.berkeley.cs.uciedigital.logphy.{TrainingTestType, TxClockPhase}
import edu.berkeley.cs.uciedigital.phy.Phy
import edu.berkeley.cs.uciedigital.sideband.SBMsgOpcode
import edu.berkeley.cs.uciedigital.tilelink.{
  UcieController,
  UcieTL,
  UcieTLParams
}
import freechips.rocketchip.diplomacy.AddressSet
import freechips.rocketchip.prci.{ClockSourceNode, ClockSourceParameters}
import freechips.rocketchip.regmapper.{
  RegField,
  RegFieldAccessType,
  RegFieldDesc,
  RegFieldWrType
}
import freechips.rocketchip.tilelink.{
  TLClientNode,
  TLMasterParameters,
  TLMasterPortParameters
}
import org.chipsalliance.cde.config.Parameters
import org.chipsalliance.diplomacy._
import org.chipsalliance.diplomacy.lazymodule._

/** Generates the C header of the UCIe registers from the register map. */
object UcieRegHeader {
  // All names of GenUcieHeader start with UCIE_, so none can collide
  val Prefix = "UCIEREG_"

  // ===========================================================================
  // Names
  // ===========================================================================
  // The register map only has names for fields. Each register is identified by
  // its first field that isn't reserved, so it keeps its name if it moves.
  private val names: Map[String, (String, String)] = Map(
    "ucieLinkReset" -> ("LINK_RESET", "Link reset of the registers"),
    "uciePwrGood" -> ("PWR_GOOD", "Power good"),
    "ucieRetryTrainingAmt" -> ("RETRY_TRAINING", "Training retries"),
    "ucieControllerRst" -> ("CONTROLLER_RST", "Controller reset"),
    "ucieRepairClkBypass" -> ("REPAIR_CLK_BYPASS", "REPAIRCLK bypass"),
    "ucieRxTermFromPhyTest" ->
      ("RX_TERM_FROM_PHY_TEST", "Rx termination from the PHY tester"),
    "ucieTxEqFromPhyTest" ->
      ("TX_EQ_FROM_PHY_TEST", "Tx equalization from the PHY tester"),
    "pcie_ext_cap_id" -> ("PCIE_EXT_CAP", "PCIe Ext Cap Header"),
    "dvsec_vendor_id" -> ("DVSEC_HEADER1", "DVSEC Header 1"),
    "dvsec_id" -> ("DVSEC_HEADER2", "DVSEC Header 2, Capability Descriptor"),
    "raw_format" -> ("LINK_CAP", "Link Capability"),
    "raw_format_enable" -> ("LINK_CTRL", "Link Control"),
    "raw_format_enabled" -> ("LINK_STATUS", "Link Status"),
    "link_status_changed_int_en" ->
      ("NOTIFICATION", "Link Event and Error Notification Control"),
    "mailbox_opcode" -> ("MAILBOX_INDEX_LO", "Sideband Mailbox Index Low"),
    "mailbox_addr_hi" -> ("MAILBOX_INDEX_HI", "Sideband Mailbox Index High"),
    "mailbox_data_lo" -> ("MAILBOX_DATA_LO", "Sideband Mailbox Data Low"),
    "mailbox_data_hi" -> ("MAILBOX_DATA_HI", "Sideband Mailbox Data High"),
    "mailbox_trigger" ->
      ("MAILBOX_CTRL_STATUS", "Sideband Mailbox Control and Status"),
    "requester_id" -> ("REQUESTER_ID", "Requester ID"),
    "uncorr_err_status" ->
      ("UNCORR_ERR_STATUS", "Uncorrectable Error Status"),
    "uncorr_err_mask" -> ("UNCORR_ERR_MASK", "Uncorrectable Error Mask"),
    "uncorr_err_severity" ->
      ("UNCORR_ERR_SEVERITY", "Uncorrectable Error Severity"),
    "corr_err_status" -> ("CORR_ERR_STATUS", "Correctable Error Status"),
    "corr_err_mask" -> ("CORR_ERR_MASK", "Correctable Error Mask"),
    "header_log1_lo" -> ("HEADER_LOG1_LO", "Header Log 1"),
    "header_log1_hi" -> ("HEADER_LOG1_HI", "Header Log 1"),
    "hl2_timeout_enc" -> ("HEADER_LOG2", "Header Log 2"),
    "remote_reg_access_threshold" ->
      ("LINK_TESTING_CTRL", "Error & Link Testing Control"),
    "adv_adapter_cap_lo" ->
      ("ADV_ADAPTER_CAP_LO", "Advertised Adapter Capability Log"),
    "adv_adapter_cap_hi" ->
      ("ADV_ADAPTER_CAP_HI", "Advertised Adapter Capability Log"),
    "fin_adapter_cap_lo" ->
      ("FIN_ADAPTER_CAP_LO", "Finalized Adapter Capability Log"),
    "fin_adapter_cap_hi" ->
      ("FIN_ADAPTER_CAP_HI", "Finalized Adapter Capability Log"),
    "terminated_link" -> ("PHY_CAP", "PHY Capability"),
    "rx_term_ctrl" -> ("PHY_CTRL", "PHY Control"),
    "rx_term_status" -> ("PHY_STATUS", "PHY Status"),
    "init_control" -> ("PHY_INIT", "PHY Initialization and Debug"),
    "apply_module0_lane_repair" ->
      ("RUNTIME_LINK_TEST_CTRL", "Runtime Link Test Control"),
    "module3_lane_repair_id_hi" ->
      ("RUNTIME_LINK_TEST_CTRL_HI", "Runtime Link Test Control"),
    "runtime_link_test_busy" ->
      ("RUNTIME_LINK_TEST_STATUS", "Runtime Link Test Status"),
    "null_ext_cap" -> ("NULL_EXT_CAP", "NULL Extended Capability"),
    "remote_rx_terminated" -> ("LINK_INTEGRATION", "What the remote needs"),
    "rx_term_at_rate" -> ("LINK_TERMINATION", "Rx termination by rate"),
    "train_sw_jobs_en" -> ("TRAIN_MODE", "Who tunes the Link"),
    "recal_rx_enable" -> ("RECAL_CTRL", "Runtime recalibration, control"),
    "recal_rx_busy" -> ("RECAL_STATUS", "Runtime recalibration, status"),
    "train_job_test_kind" -> ("TRAIN_JOB", "Training job"),
    "train_ctrl_finish" -> ("TRAIN_CTRL", "Training commands"),
    "train_sts_job_busy" -> ("TRAIN_STS", "Training status"),
    "train_residency_left" ->
      ("TRAIN_RESIDENCY", "Time left in the training state"),
    "train_result_pass_vec" -> ("TRAIN_RESULT_LO", "Training result"),
    "train_result_aggregate_pass" -> ("TRAIN_RESULT_HI", "Training result"),
    "train_edges_left" -> ("TRAIN_EDGES", "Edges of our Transmitter"),
    "train_timeout_cycles" -> ("TRAIN_TIMING", "Training state timeout"),
    "cal_sw_done" -> ("CAL_CTRL", "Calibration, control"),
    "cal_pending" -> ("CAL_STATUS", "Calibration, status"),
    "param_partner_tx_vswing" -> ("PARAM_STATUS", "What the remote advertised"),
    "partner_eye_left" -> ("PARTNER_EYE", "Edges that the remote measured"),
    "handshake_timeout_cycles" -> ("HANDSHAKE_TIMING", "Handshake timeout"),
    "reset_min_cycles" -> ("RESET_TIMING", "Stay in RESET"),
    "link_error_min_cycles" -> ("LINK_ERROR_TIMING", "Stay in LinkError"),
    "adapter_timeout_cycles" -> ("ADAPTER_TIMING", "Adapter timeout"),
    "retry_drain_cycles" ->
      ("RETRY_DRAIN", "Wait for the last Acks of the flit formats"),
    "retry_ignore_ns" -> ("RETRY_IGNORE", "Time that a second Nak is ignored"),
    "flit68_fill_nops" -> ("FLIT68_FILL", "NOPs that fill a gap in the stream"),
    "sb_fault_route_adapter" -> ("SIDEBAND_FAULTS", "Sideband faults"),
    "part_terminated_link" -> ("PART_CAPABILITY", "What this part can do"),
    "tx_words_in_phy" -> ("PHY_WORDS", "What our PHY can hold"),
    "chip_vendor_id" -> ("VENDOR_ID", "Whose the vendor register blocks are"),
    "proto_link_reset" -> ("PROTO_CTRL", "Requests of the Protocol Layer"),
    "pl_error_received" -> ("PL_ERROR_STATUS", "Words lost to pl_error"),
    "pl_error_received_mask" -> ("PL_ERROR_MASK", "Mask of its interrupt")
  )

  // Registers that exist several times, with the number in their first field
  private val numbered: Seq[(scala.util.matching.Regex, String, String)] = Seq(
    ("locator(\\d)_block_id".r, "LOCATOR%s_LO", "Register Locator %s Low"),
    (
      "locator(\\d)_block_offset_hi".r,
      "LOCATOR%s_HI",
      "Register Locator %s High"
    ),
    ("parity_log(\\d)_lo".r, "PARITY_LOG%s_LO", "Parity Log %s"),
    ("parity_log(\\d)_hi".r, "PARITY_LOG%s_HI", "Parity Log %s"),
    ("ts1_data_pattern_m(\\d)".r, "TS1_M%s", "Training Setup 1"),
    ("ts2_idle_count_m(\\d)".r, "TS2_M%s", "Training Setup 2"),
    ("ts3_lane_mask_lo_m(\\d)".r, "TS3_LO_M%s", "Training Setup 3"),
    ("ts3_lane_mask_hi_m(\\d)".r, "TS3_HI_M%s", "Training Setup 3"),
    ("ts4_repair_lane_mask_m(\\d)".r, "TS4_M%s", "Training Setup 4"),
    ("current_lane_map_lo_m(\\d)".r, "LANE_MAP_LO_M%s", "Current Lane Map"),
    ("current_lane_map_hi_m(\\d)".r, "LANE_MAP_HI_M%s", "Current Lane Map"),
    ("err_log0_state_n_m(\\d)".r, "ERR_LOG0_M%s", "Error Log 0"),
    ("err_log1_state_nm3_m(\\d)".r, "ERR_LOG1_M%s", "Error Log 1"),
    (
      "trdck_p_repair".r,
      "SIDEBAND_REPAIR",
      "Clock, Track, Valid and Sideband Repair"
    )
  )

  // Blocks that start with a vendor_id, by their Block ID
  private val blocks = Map(
    0x0 -> ("D2D_PHY", "D2D/PHY block"),
    0x2 -> ("D2D_VENDOR", "Adapter vendor block"),
    0x3 -> ("PHY_VENDOR", "PHY vendor block")
  )

  // ===========================================================================
  // The map as registers
  // ===========================================================================
  private case class Field(name: String, lsb: Int, width: Int, d: RegFieldDesc)
  private case class Register(
      offset: Int,
      name: String,
      title: String,
      fields: Seq[Field]
  )

  private def isReserved(name: String): Boolean =
    name.toLowerCase.contains("rsvd") || name.contains("Reserved")

  private def registers(map: Seq[RegField.Map]): Seq[Register] = {
    // Block's header has four words, and only the first one identifies the
    // block
    var block = ("", "")
    map.sortBy(_._1).flatMap { case (offset, all) =>
      val lsbs = all.scanLeft(0)(_ + _.width)
      require(lsbs.last <= 32, f"The register at 0x$offset%x is too wide")
      val fields = all.zip(lsbs).collect {
        case (f, lsb) if f.width > 0 =>
          val d = f.desc.getOrElse(
            throw new IllegalArgumentException(
              f"A field at 0x$offset%x has no description"
            )
          )
          Field(d.name, lsb, f.width, d)
      }

      // Reserved fields read 0. Some of them have a name in the spec.
      val named = fields.filterNot(f =>
        isReserved(f.name) || f.d.desc.startsWith("Reserved and")
      )
      named.headOption.map { first =>
        val (name, title) = first.name.toLowerCase match {
          case "vendor_id" =>
            val id = named(1).d.reset.get.toInt
            block = blocks.getOrElse(
              id,
              throw new IllegalArgumentException(s"Block ID $id has no name")
            )
            (s"${block._1}_HEADER", s"Header of the ${block._2}")
          case "vendor_reg_block_version" =>
            (s"${block._1}_VERSION", s"Version of the ${block._2}")
          case "vendor_reg_block_length" =>
            (s"${block._1}_LENGTH", s"Length of the ${block._2}")
          case _ => nameOf(first.name, offset)
        }
        Register(offset, name, title, named)
      }
    }
  }

  private def nameOf(first: String, offset: Int): (String, String) =
    names
      .get(first)
      .orElse(numbered.collectFirst {
        case (re, name, title) if re.pattern.matcher(first).matches =>
          val n = re.findFirstMatchIn(first).get.subgroups.headOption
          (name.format(n.toSeq: _*), title.format(n.toSeq: _*))
      })
      .getOrElse(
        throw new IllegalArgumentException(
          f"The register at 0x$offset%x, which starts with $first, needs a " +
            "name in UcieRegHeader"
        )
      )

  // Removes the part that register and field name share, as in TRAIN_CTRL and
  // train_ctrl_finish
  private def fieldMacro(reg: Register, field: String): String = {
    val module = "_M\\d$".r
    val suffix = module.findFirstIn(reg.name).getOrElse("")
    val tokens = field
      .replaceAll("([a-z0-9])([A-Z])", "$1_$2")
      .toUpperCase
      .stripSuffix(suffix)
      .split('_')
      .toSeq
      .dropWhile(_ == "UCIE")
    val own = reg.name.split('_').toSeq
    val shared = own.zip(tokens).takeWhile { case (a, b) => a == b }.size
    val rest =
      if (shared < tokens.size) tokens.drop(shared)
      else if (reg.fields.size == 1) Seq("VALUE")
      else tokens.takeRight(1)
    (Prefix + reg.name) + "_" + rest.mkString("_")
  }

  private val stickyNote = " [sticky: survives a link reset]"

  private def access(d: RegFieldDesc): String = {
    val base = (d.access, d.wrType) match {
      case (RegFieldAccessType.R, _)                                   => "RO"
      case (RegFieldAccessType.W, _)                                   => "WO"
      case (_, Some(RegFieldWrType.ONE_TO_CLEAR))                      => "RW1C"
      case (_, Some(RegFieldWrType.MODIFY))                            => "RWO"
      case (RegFieldAccessType.RW, None | Some(RegFieldWrType.MODIFY)) => "RW"
      case (a, w) =>
        throw new IllegalArgumentException(s"No short name for $a with $w")
    }
    val sticky = if (d.desc.endsWith(stickyNote)) "S" else ""
    val local =
      if (d.group.contains(RegFieldTypes.LocalWrite)) ", this die only" else ""
    base + sticky + local
  }

  // Removes the register's own name from the start of the text
  private def text(reg: Register, d: RegFieldDesc): String =
    d.desc
      .stripSuffix(stickyNote)
      .stripPrefix(reg.name + " ")
      .stripPrefix(reg.title + " ")
      .trim

  private def wrap(text: String): Seq[String] =
    text.split("\\s+").foldLeft(Seq("")) { (done, word) =>
      if (done.last.nonEmpty && done.last.length + word.length + 1 > 77)
        done :+ word
      else done.init :+ (done.last + " " + word).trim
    }

  // Comments in the style of the Linux kernel, as in the driver
  private def comment(lines: String*): String =
    if (lines.length == 1 && lines.head.length <= 74)
      s"/* ${lines.head} */\n"
    else lines.map(l => s" * $l\n").mkString("/*\n", "", " */\n")

  // ===========================================================================
  // Values that fields take
  // ===========================================================================
  private def codes(
      lanes: Int,
      interrupts: Boolean
  ): Seq[(String, Seq[(String, BigInt)])] = {
    val slots = PhySlots(lanes)
    val op = SBMsgOpcode
    def bits(names: String*) =
      names.zipWithIndex.map { case (n, i) => n -> (BigInt(1) << i) }
    Seq(
      "build. Links are a number of Lanes, words a number of UI" -> Seq(
        "BUILD_LANES" -> BigInt(lanes),
        "BUILD_WORD_UI" -> BigInt(Phy.SerdesRatio),
        "BUILD_INTERRUPTS" -> BigInt(if (interrupts) 1 else 0),
        "BUILD_CLOCKS_PER_US" -> BigInt(UcieTiming.sidebandFreqHz / 1000000)
      ),
      "Interrupt lines, in the order of the device tree" ->
        UcieIrqs.names.zipWithIndex.map { case (n, i) =>
          ("IRQ_" + n.toUpperCase.replace('-', '_')) -> BigInt(i)
        },
      "Link Speeds, in GT/s" ->
        SpeedMode.gtsPerCode.zip(SpeedMode.all).map { case (gts, code) =>
          s"SPEED_$gts" -> code.litValue
        },
      "Link Widths, in Link Control and Link Status" ->
        LinkWidth.all.map(w =>
          s"WIDTH_${w.toString.split('=').last.stripSuffix(")").toUpperCase}" ->
            w.litValue
        ),
      "Max Link Width in Link Capability, which has other codes" ->
        UcieRegParams.widthEncoding.toSeq.sorted.map { case (w, code) =>
          s"MAX_WIDTH_X$w" -> BigInt(code)
        },
      "Uncorrectable errors, in status, mask and severity" -> bits(
        "UNCORR_ADAPTER_TIMEOUT",
        "UNCORR_RX_OVERFLOW",
        "UNCORR_INTERNAL",
        "UNCORR_REMOTE_FATAL",
        "UNCORR_REMOTE_NONFATAL",
        "UNCORR_PARAM_EXCHANGE"
      ),
      "Correctable errors, in status and mask" -> bits(
        "CORR_CRC",
        "CORR_RETRAIN",
        "CORR_INTERNAL",
        "CORR_REMOTE",
        "CORR_PARITY"
      ),
      "Flags of Error Log 1" -> bits(
        "ERR_LOG1_STATE_TIMEOUT",
        "ERR_LOG1_SIDEBAND_TIMEOUT",
        "ERR_LOG1_REMOTE_LINKERROR",
        "ERR_LOG1_INTERNAL"
      ),
      "Training states, in Error Log 0 and 1 and in the training job" ->
        LTSMState.specEncoding.map { case (n, code, _) =>
          ("STATE_" + n.replaceAll("[./]", "_")) -> BigInt(code)
        },
      "Times of the spec, in clocks" -> Seq(
        "TIME_TIMEOUT" -> BigInt(UcieTiming.trainingTimeoutCycles),
        "TIME_RESET" -> BigInt(UcieTiming.resetMinResidencyCycles),
        "TIME_LINKERROR" -> BigInt(UcieTiming.linkErrorMinResidencyCycles)
      ),
      "What a part can do with the forwarded clock" -> Seq(
        "CLOCK_STROBE" -> BigInt(0),
        "CLOCK_FREE_ONLY" -> BigInt(2),
        "CLOCK_DIFFERENTIAL" -> BigInt(0),
        "CLOCK_QUADRATURE" -> BigInt(1)
      ),
      "Where training pauses" -> Seq(
        "PAUSE_NONE" -> BigInt(0),
        "PAUSE_MBINIT" -> BigInt(1),
        "PAUSE_MBTRAIN" -> BigInt(2)
      ),
      "Opcodes of the mailbox" -> Seq(
        "MAILBOX_MEM_READ32" -> op.MemoryRead_32b.litValue,
        "MAILBOX_MEM_WRITE32" -> op.MemoryWrite_32b.litValue,
        "MAILBOX_CFG_READ32" -> op.ConfigurationRead_32b.litValue,
        "MAILBOX_CFG_WRITE32" -> op.ConfigurationWrite_32b.litValue,
        "MAILBOX_MEM_READ64" -> op.MemoryRead_64b.litValue,
        "MAILBOX_MEM_WRITE64" -> op.MemoryWrite_64b.litValue,
        "MAILBOX_CFG_READ64" -> op.ConfigurationRead_64b.litValue,
        "MAILBOX_CFG_WRITE64" -> op.ConfigurationWrite_64b.litValue
      ),
      "Address of the mailbox is the locator over the offset" -> Seq(
        "MAILBOX_LOCATOR_SHIFT" -> BigInt(20),
        "MAILBOX_LOCATOR_LAST" -> BigInt(3),
        "MAILBOX_LOCATOR_PROTOCOL" -> BigInt(0xf),
        "MAILBOX_CFG_SIZE" -> BigInt(0x1000),
        "MAILBOX_MEM_SIZE" -> BigInt(0x100000),
        "MAILBOX_BE_32" -> BigInt(0xf),
        "MAILBOX_BE_64" -> BigInt(0xff)
      ),
      "Number of Register Locators in the Capability Descriptor" ->
        (1 to 4).map(n =>
          s"LOCATORS_$n" -> BigInt(UcieRegParams.locatorCountEncoding(n))
        ),
      "How a mailbox access ended" -> Seq(
        "MAILBOX_STATUS_ABORT" -> BigInt(0),
        "MAILBOX_STATUS_UNSUPPORTED" -> BigInt(1),
        "MAILBOX_STATUS_SUCCESS" -> BigInt(3)
      ),
      "Data Patterns of Training Setup 1" -> Seq(
        "PATTERN_LFSR" -> BigInt(0),
        "PATTERN_LANE_ID" -> BigInt(1)
      ),
      "Tests and clock phases of a training job" -> Seq(
        "TEST_POINT" -> TrainingTestType.PointTest.litValue,
        "TEST_SWEEP" -> TrainingTestType.EyeWidthSweep.litValue,
        "PHASE_CENTER" -> TxClockPhase.Center.litValue,
        "PHASE_LEFT" -> TxClockPhase.LeftEdge.litValue,
        "PHASE_RIGHT" -> TxClockPhase.RightEdge.litValue
      ),
      "Lanes in the pass bits of a training result" -> Seq(
        "PASS_DATA" -> ((BigInt(1) << lanes) - 1),
        "PASS_VALID" -> (BigInt(1) << slots.valid),
        "PASS_TRACK" -> (BigInt(1) << slots.track),
        "PASS_CLK_P" -> (BigInt(1) << slots.clkP),
        "PASS_CLK_N" -> (BigInt(1) << slots.clkN)
      ),
      "Answers to a Transmitter adjustment" -> Seq(
        "ADJUST_COMPENSATED" -> BigInt(1),
        "ADJUST_NOT_COMPENSATED" -> BigInt(2),
        "ADJUST_STALL" -> BigInt(3)
      )
    )
  }

  // ===========================================================================
  // The file
  // ===========================================================================
  // Offsets count from the base address of the link
  def render(
      map: Seq[RegField.Map],
      blockBases: Seq[(String, BigInt)],
      lanes: Int,
      interrupts: Boolean,
      command: String
  ): String = {
    val regs = registers(map)
    val sb = new StringBuilder
    val defined = scala.collection.mutable.ListBuffer[String]()
    def define(name: String, value: String): Unit = {
      defined += name
      sb.append(s"#define $name $value\n")
    }
    def hex(v: BigInt): String = "0x" + v.toString(16) + "u"

    // Two registers in one word would both answer there
    regs.zip(regs.drop(1)).foreach { case (a, b) =>
      require(
        a.offset + 4 <= b.offset,
        f"${a.name} and ${b.name} share the word at 0x${b.offset}%x"
      )
    }

    sb.append(
      comment(
        "Generated from the register map. Do not edit. Made with",
        s"  $command"
      ) + "\n"
    )
    sb.append("#ifndef UCIE_REGS_H\n#define UCIE_REGS_H\n\n")
    sb.append(
      comment(
        wrap(
          "Offsets are in bytes from the base address of the link. Each " +
            "register has 32 bits. A field has a shift, a width and a mask, " +
            "and the value it resets to where that is fixed. A letter S " +
            "after the access means that a link reset keeps the field."
        ): _*
      )
    )

    sb.append("\n" + comment("Bases of the register blocks"))
    blockBases.foreach { case (n, base) =>
      define(s"${Prefix}BASE_$n", hex(base))
    }

    for (r <- regs) {
      sb.append("\n" + comment(r.title))
      define(Prefix + r.name, hex(r.offset))
      for (f <- r.fields) {
        val m = fieldMacro(r, f.name)
        val reset = f.d.reset
          .map(v => s", resets to 0x${v.toString(16)}")
          .getOrElse("")
        val about = if (f.d.desc.nonEmpty) wrap(text(r, f.d)) else Seq()
        sb.append("\n")
        sb.append(comment(s"${f.name}, ${access(f.d)}$reset" +: about: _*))
        define(s"${m}_SHIFT", f.lsb.toString)
        define(s"${m}_WIDTH", f.width.toString)
        define(s"${m}_MASK", hex(((BigInt(1) << f.width) - 1) << f.lsb))
        f.d.reset.foreach(v => define(s"${m}_RESET", hex(v)))
      }
    }

    codes(lanes, interrupts).foreach { case (title, values) =>
      sb.append("\n" + comment(title))
      values.foreach { case (n, v) => define(Prefix + n, hex(v)) }
    }
    sb.append("\n#endif\n")

    val repeated = defined.diff(defined.distinct).distinct
    require(
      repeated.isEmpty,
      s"Names with more than one value, ${repeated.mkString(", ")}"
    )
    sb.toString
  }

  // Elaborates only the controller, as its registers don't depend on the
  // TileLink side and the whole wrapper takes longer
  private class Harness(params: UcieTLParams, digital: UcieDigitalTopParams)(
      implicit p: Parameters
  ) extends LazyModule {
    val clockNode = ClockSourceNode(Seq(ClockSourceParameters()))
    val node = TLClientNode(
      Seq(TLMasterPortParameters.v1(Seq(TLMasterParameters.v1("registers"))))
    )
    val controller = LazyModule(
      new UcieController(params, UcieTL.regBeatBytes, digital)
    )
    controller.clockNode := clockNode
    controller.node := node
    val io_reg = InModuleBody { node.makeIOs() }

    lazy val module = new Impl
    class Impl extends LazyModuleImp(this) {
      controller.module.io := DontCare
      clockNode.out.foreach { case (o, _) =>
        o.clock := clock
        o.reset := reset
      }
      val regmap = controller.module.regmap
    }
  }

  // As in the chip, including the registers that only the TileLink wrapper adds
  def forLink(
      params: UcieTLParams,
      command: String = GenUcieRegHeader.command
  ): String = {
    implicit val p: Parameters = Parameters.empty

    // Interrupt outputs change no register and are unconnected here
    val quiet = params.copy(includeInterrupts = false)
    val region = Seq(AddressSet(0x0, 0xffffL))
    val digital =
      LazyModule(new UcieTL(quiet, region, 32, 32)).ucieDigitalParams
    lazy val dut = LazyModule(new Harness(quiet, digital))
    var map: Seq[RegField.Map] = Nil
    ChiselStage.convert {
      val module = dut.module
      map = module.regmap
      module
    }
    val headers = map.collect {
      case (offset, vendor +: id +: _)
          if vendor.desc.exists(_.name.toLowerCase == "vendor_id") =>
        blocks(id.desc.get.reset.get.toInt)._1 -> BigInt(offset)
    }
    render(
      map,
      Seq(
        "CONTROLS" -> BigInt(UcieController.ctrlBase),
        "DVSEC" -> BigInt(UcieController.specBase)
      ) ++ headers.sortBy(_._2),
      params.numLanes,
      params.includeInterrupts,
      command
    )
  }
}

/** Generates the C header from the command line. */
object GenUcieRegHeader {
  val command =
    "./mill runMain edu.berkeley.cs.uciedigital.regs.GenUcieRegHeader <path>"

  // Path is followed by the settings that differ from the default, such as
  // lanes=8 interrupts=true
  def main(args: Array[String]): Unit = {
    require(args.nonEmpty, s"Needs a path, $command")
    val params = args.tail.foldLeft(UcieTLParams()) { (p, setting) =>
      setting.split('=') match {
        case Array("lanes", n)      => p.copy(numLanes = n.toInt)
        case Array("interrupts", b) => p.copy(includeInterrupts = b.toBoolean)
        case _ =>
          throw new IllegalArgumentException(
            s"$setting isn't lanes=<n> or interrupts=<true or false>"
          )
      }
    }
    val out = os.Path(args.head, os.pwd)
    os.makeDir.all(out / os.up)
    os.write.over(
      out,
      UcieRegHeader.forLink(params, (command +: args.tail).mkString(" "))
    )
    println(s"Wrote $out")
  }
}

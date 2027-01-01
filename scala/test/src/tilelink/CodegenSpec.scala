package edu.berkeley.cs.uciedigital.tilelink

import org.scalatest.funspec.AnyFunSpec

import edu.berkeley.cs.uciedigital.Utils
import edu.berkeley.cs.uciedigital.phy.macros.RxDataLane

class CodegenSpec extends AnyFunSpec {
  describe("SystemVerilogFormatter") {
    val f = new SystemVerilogFormatter
    it("should format long values") {
      assert(f.formatLong(0xdeadbeefL) == "64'hDEADBEEF")
      assert(f.formatLong(0L) == "64'h0")
    }
    it("should format boolean values") {
      assert(f.formatBool(true) == "1'b1")
      assert(f.formatBool(false) == "1'b0")
    }
    it("should format constant references") {
      assert(f.formatConstantRef("txDatapathRst") == "`TX_DATAPATH_RST")
      assert(f.formatConstantRef("rxPacketsReceived") == "`RX_PACKETS_RECEIVED")
    }
    it("should format defines") {
      assert(f.formatDefine("myConst", "42") == "`define MY_CONST 42\n")
    }
    it("should format function calls") {
      assert(f.formatFnCall("foo") == "foo();\n")
      assert(f.formatFnCall("foo", Seq("a", "b")) == "foo(a, b);\n")
    }
    it("should format functions with args") {
      val result = f.formatFn("myTask", "body;\n", Seq(Arg("x", Datatype.Long)))
      assert(result.startsWith("task myTask(input [63:0] x)"))
      assert(result.contains("endtask"))
    }
    it("should hand results back through output args") {
      val result = f.formatFn(
        "myTask",
        "body;\n",
        Seq(Arg("x", Datatype.Long), Arg("y", Datatype.LongOut))
      )
      assert(result.startsWith("task myTask(input [63:0] x, output [63:0] y)"))
      assert(f.formatAssignOut("y", "x") == "y = x;\n")
      assert(f.formatOutArg("y") == "y")
    }
    it("should format write and read macros") {
      assert(f.formatWrite("drv", "0x0", "0x1") == "`WRITE(drv, 0x0, 0x1);\n")
      assert(
        f.formatWriteReg(
          "drv",
          "`ADDR",
          "64'h1"
        ) == "`WRITE_UCIE(drv, `ADDR, 64'h1);\n"
      )
      assert(
        f.formatRead(
          "drv",
          "result",
          "`ADDR"
        ) == "reg [63:0] result;\n`READ(drv, `ADDR, result);\n"
      )
    }
    it("should format assert macros") {
      assert(
        f.formatAssertEq(
          "drv",
          "`ADDR",
          "64'h1"
        ) == "`EXPECT(drv, `ADDR, 64'h1);\n"
      )
      assert(
        f.formatAssertEq("drv", "`ADDR", "64'h1", Some("bad")) ==
          "`EXPECT_MSG(drv, `ADDR, 64'h1, \"bad\");\n"
      )
      assert(
        f.formatUcieAssertEq(
          "drv",
          "`ADDR",
          "64'h1"
        ) == "`EXPECT_UCIE(drv, `ADDR, 64'h1);\n"
      )
    }
  }

  describe("SystemVerilogFormatter values") {
    val f = new SystemVerilogFormatter
    it("should format a print of values in decimal") {
      assert(
        f.formatPrintValues("rx_lane", Seq("tag", "l")) ==
          "$display(\"rx_lane %0d %0d\", tag, l);\n"
      )
    }
  }

  describe("CFormatter") {
    val f = new CFormatter
    it("should format long values") {
      assert(f.formatLong(0xdeadbeefL) == "0xdeadbeefULL")
      assert(f.formatLong(0L) == "0x0ULL")
    }
    it("should format boolean values") {
      assert(f.formatBool(true) == "1")
      assert(f.formatBool(false) == "0")
    }
    it("should format constant references") {
      assert(f.formatConstantRef("txDatapathRst") == "UCIE_TX_DATAPATH_RST")
      assert(
        f.formatConstantRef("rxPacketsReceived") == "UCIE_RX_PACKETS_RECEIVED"
      )
    }
    it("should format defines") {
      assert(f.formatDefine("myConst", "42") == "#define UCIE_MY_CONST 42\n")
    }
    it("should reject two fields that get one name") {
      // `rst` and `ucieRst` both become `UCIE_RST`.
      val defines =
        f.formatDefine("rst", "0x0") + f.formatDefine("ucieRst", "0x8")
      val e = intercept[IllegalArgumentException] {
        Codegen.requireUniqueDefines(defines)
      }
      assert(e.getMessage.contains("UCIE_RST"))
      assert(
        Codegen.requireUniqueDefines(f.formatDefine("rst", "0x0")).nonEmpty
      )
    }
    it("should generate the header with no name defined twice") {
      GenUcieHeader.render()
    }
    it("should give a link with the PSIJ macros the same register layout") {
      def layout(params: UcieTLParams) =
        Codegen.regmapFor(params).map { case (offset, fields) =>
          offset -> fields.map(f => (f.width, f.desc.map(_.name)))
        }
      val psij = UcieTLParams(psijTrackerLane = Some(4), hasPsijPll = true)
      assert(layout(psij) == layout(UcieTLParams()))
      assert(
        Codegen
          .regmapFor(psij)
          .exists(_._2.exists(_.desc.exists(_.name == "psijPllMon")))
      )
      // The reference divider's two after the PLL's, so that no register
      // before them moved when they came in
      def slot(name: String) =
        Codegen
          .regmapFor(psij)
          .collectFirst {
            case (offset, fs) if fs.exists(_.desc.exists(_.name == name)) =>
              (offset - UcieClkRegs.offset) / 8 - UcieClkRegs.psijBase
          }
          .get
      assert(slot("psijTrackerEarly") == 6)
      assert(slot("psijPllMon") == 37)
      assert(slot("psijTrackerRefDivRst") == 38)
      assert(slot("psijTrackerRefDivSel") == 39)
    }
    it("should give a link with the ZQ calibration the same register layout") {
      def layout(params: UcieTLParams) =
        Codegen.regmapFor(params).map { case (offset, fields) =>
          offset -> fields.map(f => (f.width, f.desc.map(_.name)))
        }
      val zq = UcieTLParams(hasZqCal = true)
      assert(layout(zq) == layout(UcieTLParams()))
      val names =
        Codegen.regmapFor(zq).flatMap(_._2.flatMap(_.desc.map(_.name)))
      for (
        name <- Seq(
          "zqCalStart",
          "zqCalDone",
          "zqCmpOut",
          "rxTermFromRateTable"
        )
      ) assert(names.contains(name), s"no `$name` register")
    }
    it("should keep every rate table field where it was") {
      // The termination code went in above the rest
      assert(Codegen.rateCfgTxClkDivLsb == 2)
      assert(Codegen.rateCfgTxClkPhaseLsb == 14)
      assert(Codegen.rateCfgRxTermCodeLsb == 17)
    }
    it("should format function calls") {
      assert(f.formatFnCall("foo") == "foo(base);\n")
      assert(f.formatFnCall("foo", Seq("a", "b")) == "foo(base, a, b);\n")
    }
    it("should format functions with an implicit base arg") {
      val result = f.formatFn("myFn", "body;\n", Seq(Arg("x", Datatype.Long)))
      assert(
        result.startsWith("static inline void myFn(uintptr_t base, uint64_t x)")
      )
      assert(result.contains("{"))
      assert(result.contains("}"))
    }
    it("should hand results back through pointer args") {
      val result = f.formatFn(
        "myFn",
        "body;\n",
        Seq(Arg("x", Datatype.Long), Arg("y", Datatype.LongOut))
      )
      assert(
        result.startsWith(
          "static inline void myFn(uintptr_t base, uint64_t x, uint64_t *y)"
        )
      )
      assert(f.formatAssignOut("y", "x") == "*y = x;\n")
      assert(f.formatOutArg("y") == "&y")
    }
    it("should format write and read as base-relative MMIO accesses") {
      assert(
        f.formatWrite("drv", "0x0", "0x1") == "reg_write64(base + 0x0, 0x1);\n"
      )
      assert(
        f.formatWriteReg(
          "drv",
          "ADDR",
          "0x1ULL"
        ) == "reg_write64(base + ADDR, 0x1ULL);\n"
      )
      assert(
        f.formatRead(
          "drv",
          "result",
          "ADDR"
        ) == "uint64_t result;\nresult = reg_read64(base + ADDR);\n"
      )
    }
    it("should format asserts as plain C asserts") {
      assert(
        f.formatAssertEq(
          "drv",
          "ADDR",
          "0x1ULL"
        ) == "assert(reg_read64(base + ADDR) == (0x1ULL));\n"
      )
      assert(
        f.formatAssertEq("drv", "ADDR", "0x1ULL", Some("bad")) ==
          "assert(reg_read64(base + ADDR) == (0x1ULL));\n"
      )
      assert(
        f.formatUcieAssertEq(
          "drv",
          "ADDR",
          "0x1ULL"
        ) == "assert(reg_read64(base + ADDR) == (0x1ULL));\n"
      )
    }
    it("should format print statement") {
      assert(f.formatPrintStmt("hello") == "printf(\"hello\\n\");\n")
    }
    it("should format a print of values with PRIu64") {
      assert(
        f.formatPrintValues("rx_lane", Seq("tag", "l")) ==
          "printf(\"rx_lane %\" PRIu64 \" %\" PRIu64 \"\\n\", (uint64_t)(tag), (uint64_t)(l));\n"
      )
    }
  }

  describe("Codegen with SystemVerilogFormatter") {
    val codegen = new Codegen(new SystemVerilogFormatter)
    it("should format reset_datapath as a task") {
      val result = codegen.formatResetDatapathFn()
      assert(result.contains("task reset_datapath()"))
      assert(result.contains("`WRITE_UCIE(regDrv, `TX_DATAPATH_RST, 64'h1)"))
      assert(result.contains("`WRITE_UCIE(regDrv, `RX_DATAPATH_RST, 64'h1)"))
      assert(result.contains("endtask"))
    }
    it("should format reset_fsms as a task") {
      val result = codegen.formatResetFsmsFn()
      assert(result.contains("task reset_fsms()"))
      assert(result.contains("reset_datapath();"))
      assert(result.contains("`WRITE_UCIE(regDrv, `DEBUG_TX_FSM_RST, 64'h1)"))
      assert(
        result.contains(
          "`EXPECT_UCIE_MSG(regDrv, `TX_TEST_STATE, `TX_TEST_STATE_IDLE"
        )
      )
      assert(
        result.contains("`EXPECT_UCIE_MSG(regDrv, `TX_PACKETS_SENT, 64'h0")
      )
      assert(
        result.contains("`EXPECT_UCIE_MSG(regDrv, `RX_PACKETS_RECEIVED, 64'h0")
      )
      assert(result.contains("endtask"))
    }
    it("should move VREF with the termination it sets") {
      val result = codegen.formatSetRxTerminationFn()
      assert(result.contains("task set_rx_termination("))
      assert(result.contains("write_rxctl(lane, `RXCTL_RES_ON_OFS, legs);"))
      assert(
        result.contains(
          "set_rx_vref(lane, (legs != 64'h0) ? `RX_VREF_TERMINATED : `RX_VREF_UNTERMINATED);"
        )
      )
      // A higher code is a lower threshold. The terminated eye sits lower on
      // the DAC than the unterminated swing's middle, which is below
      // mid-scale, since the bump swings at most to the TX driver's supply.
      assert(Codegen.rxVrefTerminated == 0xc0)
      assert(Codegen.rxVrefUnterminated == 0xa8)
      assert(Codegen.rxVrefTerminated > Codegen.rxVrefUnterminated)
      assert(Codegen.rxVrefUnterminated > (1 << (RxDataLane.VrefBits - 1)))
      // Every lane comes out of reset unterminated
      assert(RxDataLane.VrefReset == Codegen.rxVrefUnterminated)
    }
    it("should give the analog models the VREF codes Codegen writes") {
      // `verilog/common/phy.sv` slices at the terminated one, as `setup_ucie`
      // leaves a lane, and `training_tb.sv` checks both against the eyes
      def define(name: String) =
        raw"(?m)^`define $name (\d+)\s*$$".r
          .findFirstMatchIn(os.read(Utils.constants))
          .map(_.group(1).toInt)
      assert(
        define("RX_VREF_TERMINATED").contains(Codegen.rxVrefTerminated.toInt)
      )
      assert(
        define("RX_VREF_UNTERMINATED")
          .contains(Codegen.rxVrefUnterminated.toInt)
      )
    }
    it("should sweep VREF from its top code, so the sweep reaches VSS") {
      assert(Codegen.trainVrefTop == (1 << RxDataLane.VrefBits) - 1)
      assert(
        Codegen.trainVrefTop - (Codegen.trainVrefCodes - 1) *
          Codegen.trainVrefStep >= 0
      )
    }
    it("should select the calibrated termination codes in zq_apply") {
      val result = codegen.formatZqApplyFn()
      val table = result.indexOf("`RATE_CFG + i * `RATE_CFG_WIDTH")
      val flag =
        result.indexOf("`WRITE_UCIE(regDrv, `RX_TERM_FROM_RATE_TABLE, 64'h1);")
      assert(table >= 0 && flag > table, result)
    }
    it("should keep a rate table entry's termination code in set_rate_cfg") {
      for (
        result <- Seq(
          codegen.formatSetRateCfgFn(),
          codegen.formatSetRateCfgWithPhaseFn()
        )
      ) {
        assert(
          result.contains(
            "`READ_UCIE(regDrv, `RATE_CFG + rate * `RATE_CFG_WIDTH, v);"
          ),
          result
        )
        assert(
          result.contains("(v & `RATE_CFG_RX_TERM_CODE_MASK) | "),
          result
        )
      }
    }
    it("should bring the PSIJ tracker up from the registers alone") {
      val result = codegen.formatPsijBringUpFn()
      assert(
        result.contains(
          "task psij_bring_up(input [63:0] lane, input [63:0] gain)"
        )
      )
      // Open at mid-range, from the lane's own delay register
      assert(
        result.contains("`WRITE_UCIE(regDrv, `PSIJ_TRACKER_AUTO_EN, 64'h0);")
      )
      assert(result.contains("set_rx_delay(lane, 64'h10);"))
      // The reference divider on phase 0 and reset, then stepped up one phase
      // a look, in Gray code, through all 32, with no raw override
      val start = Seq(
        "`WRITE_UCIE(regDrv, `PSIJ_TRACKER_REF_DIV_SEL, 64'h0);",
        "`WRITE_UCIE(regDrv, `PSIJ_TRACKER_REF_DIV_RST, 64'h1);",
        "`WRITE_UCIE(regDrv, `PSIJ_TRACKER_REF_DIV_RST, 64'h0);",
        "for (int k = 0; k < 32; k++) begin",
        "n = k;",
        "`WRITE_UCIE(regDrv, `PSIJ_TRACKER_REF_DIV_SEL, n ^ (n >> 64'h1));",
        "repeat(64) @(posedge digitalClock);",
        "for (int r = 0; r < 8; r++) begin",
        "`READ_UCIE(regDrv, `PSIJ_TRACKER_EARLY, em);",
        "`WRITE_UCIE(regDrv, `PSIJ_TRACKER_DELAY, 64'h0);",
        "`WRITE_UCIE(regDrv, `PSIJ_TRACKER_DELAY, 64'hFFFFFFFFFFFFFFFF);"
      ).map(s => s -> result.indexOf(s))
      for ((s, at) <- start) assert(at >= 0, s)
      assert(start.map(_._2) == start.map(_._2).sorted, "out of order")
      assert(!result.contains("RST_RAW"))
      // Delay, sign and gain in with the loop open, then it closes
      val closes = result.indexOf("`PSIJ_TRACKER_AUTO_EN, 64'h1")
      for (
        s <- Seq(
          "`PSIJ_TRACKER_DELAY, (((b) >= 64'h40)",
          "`PSIJ_TRACKER_EARLY_INVERT, e0);",
          "`PSIJ_TRACKER_GAIN, gain);"
        )
      ) assert(result.indexOf(s) >= 0 && result.indexOf(s) < closes, s)
      assert(
        result.contains(
          "$display(\"psij_bring_up locked %0d %0d %0d %0d\", n, b, e0, code);"
        )
      )
      assert(
        result.contains(
          "$display(\"psij_bring_up FAIL: no replica edge in reach at any reference phase\");"
        )
      )
      assert(Codegen.psijRefPhases == 32)
    }
    it("should read the PSIJ code until two reads agree") {
      val result = codegen.formatPsijReadCodeFn()
      assert(result.contains("task psij_read_code(input [63:0] tag)"))
      assert(result.contains("`READ_UCIE(regDrv, `PSIJ_TRACKER_CODE, code);"))
      assert(result.contains("if (code == prev) begin"))
      assert(result.contains("$display(\"psij_code %0d %0d\", tag, code);"))
    }
    it("should terminate through set_rx_termination in both setups") {
      for (
        result <- Seq(
          codegen.formatSetupUcieFn(),
          codegen.formatSetupUcieDigitalFn()
        )
      ) {
        assert(result.contains("set_rx_termination(lane, `RX_TERMINATION);"))
        assert(!result.contains("`RXCTL_RES_ON_OFS"))
      }
    }
    it("should give the gated-clock check tasks and a pure pick function") {
      val all = codegen.formatFns()
      for (
        t <- Seq(
          "task set_fwd_clk_phase(input [63:0] edge_sel, input [63:0] coarse, input [63:0] taps)",
          "task gate_check_rx_arm(input [63:0] packets)",
          "task gate_check_tx_send(input [63:0] packets, input [63:0] gating)",
          "task gate_check_report(input [63:0] tag, input [63:0] packets)",
          "task gate_check_tx_done()",
          "task gate_check(input [63:0] tag, input [63:0] packets, input [63:0] gating)",
          "function automatic [63:0] gate_check_pick(input [63:0] running, input [63:0] gated0, input [63:0] gated1, input [63:0] step)"
        )
      ) assert(all.contains(t), s"no `$t`")
      val pick = codegen.formatGateCheckPickFn()
      assert(!pick.contains("`WRITE") && !pick.contains("`READ"))
      // `edge` is a SystemVerilog keyword
      assert(!"\\bedge\\b".r.findFirstIn(pick).isDefined)
    }
    it(
      "should bypass REPAIRCLK in every generated bring-up, controller in reset"
    ) {
      CodegenSpec.checkBypass(
        codegen,
        bypass = "`WRITE_UCIE(regDrv, `UCIE_REPAIR_CLK_BYPASS, 64'h1);",
        ucieRst = "`WRITE_UCIE(regDrv, `UCIE_RST, 64'h0);",
        release = "`WRITE_UCIE(regDrv, `UCIE_CONTROLLER_RST, 64'h0);"
      )
    }
    it("should format the clock-lane check as tasks") {
      val setup = codegen.formatRepairClkSetupFn()
      assert(setup.contains("task repairclk_setup();"))
      assert(setup.contains("`WRITE_UCIE(regDrv, `TX_CLK_P_FROM_SRAM, 64'h1);"))
      assert(
        setup.contains(
          "`WRITE_UCIE(regDrv, `RX_START_MODE, `RX_START_MODE_CLK_REPAIR);"
        )
      )
      // The pattern in the track (17) and P clock (19) slots of group 4
      assert(
        setup.contains(
          "write_tx_data_chunk(64'h4, 64'h0, 64'h0, 64'h55555555, 64'h0, 64'h55555555);"
        )
      )
      // Both gates shut across the RX clock switch
      val sw = setup.indexOf("`WRITE_UCIE(regDrv, `RX_CLK_FROM_TX_Q, 64'h1);")
      assert(sw > setup.indexOf("set_rx_clk_en(64'h0);"))
      assert(sw > setup.indexOf("set_clk_en(64'h0);"))
      assert(sw < setup.indexOf("set_rx_clk_en(64'h1);"))
      assert(
        codegen
          .formatRepairClkPhaseFn()
          .contains(
            "task repairclk_phase(input [63:0] tx_phase, input [63:0] delay_taps, input [63:0] edge_sel);"
          )
      )
      val report = codegen.formatRepairClkReportFn()
      assert(report.contains("task repairclk_report(input [63:0] tag);"))
      assert(report.contains("$display(\"repairclk %0d %0d\", tag, words);"))
      assert(
        report.contains(
          "$display(\"repairclk_lane %0d %0d %0d\", tag, `TRACK_LANE, best);"
        )
      )
      // A positive match on the pattern, so an x sample is a miss
      assert(report.contains("if (win == 64'h55555555) begin"))
      assert(!report.contains("win !="))
      assert(codegen.formatRepairClkRestoreFn().contains("repairclk_phase("))
      for (name <- Seq("arm", "send"))
        assert(codegen.formatFns().contains(s"task repairclk_$name();"))
    }
    it("should format full output") {
      println(codegen.formatAll())
    }
  }

  describe("Codegen with CFormatter") {
    val codegen = new Codegen(new CFormatter)
    it("should format reset_datapath as a base-relative MMIO function") {
      val result = codegen.formatResetDatapathFn()
      assert(
        result.contains("static inline void reset_datapath(uintptr_t base)")
      )
      assert(
        result.contains("reg_write64(base + UCIE_TX_DATAPATH_RST, 0x1ULL);")
      )
      assert(
        result.contains("reg_write64(base + UCIE_RX_DATAPATH_RST, 0x1ULL);")
      )
    }
    it("should format reset_fsms as a base-relative MMIO function") {
      val result = codegen.formatResetFsmsFn()
      assert(result.contains("static inline void reset_fsms(uintptr_t base)"))
      assert(result.contains("reset_datapath(base);"))
      assert(
        result.contains("reg_write64(base + UCIE_DEBUG_TX_FSM_RST, 0x1ULL);")
      )
      assert(
        result.contains(
          "assert(reg_read64(base + UCIE_TX_TEST_STATE) == (UCIE_TX_TEST_STATE_IDLE));"
        )
      )
      assert(
        result.contains(
          "assert(reg_read64(base + UCIE_TX_PACKETS_SENT) == (0x0ULL));"
        )
      )
      assert(
        result.contains(
          "assert(reg_read64(base + UCIE_RX_PACKETS_RECEIVED) == (0x0ULL));"
        )
      )
      assert(!result.contains("endtask"))
      assert(!result.contains("`"))
    }
    it("should opt into strobe mode in ACTIVE only through its own function") {
      val result = codegen.formatSetStrobeInActiveFn()
      assert(
        result.contains(
          "static inline void set_strobe_in_active(uintptr_t base, uint64_t words)"
        )
      )
      assert(result.contains("reg_write64(base + UCIE_RST, 0x0ULL);"))
      assert(result.contains("base + UCIE_REMOTE_RX_TERMINATED"))
      assert(result.contains("base + UCIE_PART_CAP_RSVD"))
      assert(result.contains("base + UCIE_PHY_CAP_RSVD"))
      // The default bring-ups leave the clock mode and postamble at reset
      for (
        setup <- Seq(
          codegen.formatSetupUcieDigitalFn(),
          codegen.formatSetupUcieDigitalFn(atRate = true),
          codegen.formatSetupUcieDigitalFn(atRate = true, swTrained = true)
        )
      ) {
        assert(!setup.contains("set_strobe_in_active"))
        assert(!setup.contains("UCIE_PART_CAP_RSVD"))
        assert(!setup.contains("UCIE_PHY_CAP_RSVD"))
        assert(!setup.contains("UCIE_REMOTE_RX_TERMINATED"))
      }
    }
    it("should park low only through its own function") {
      val result = codegen.formatSetTxClkParkLowFn()
      assert(
        result.contains(
          "static inline void set_tx_clk_park_low(uintptr_t base, uint64_t on)"
        )
      )
      assert(result.contains("base + UCIE_REMOTE_RX_TERMINATED"))
      for (
        setup <- Seq(
          codegen.formatSetupUcieDigitalFn(),
          codegen.formatSetupUcieDigitalFn(atRate = true),
          codegen.formatSetupUcieDigitalFn(atRate = true, swTrained = true)
        )
      ) assert(!setup.contains("set_tx_clk_park_low"))
    }
    it("should write the strobe fields where the register map has them") {
      // A field's bit within the 64-bit pair named after the pair's first field
      val map = Codegen.ucieRegmap
      def at(name: String): Int =
        map.collectFirst {
          case (off, fields) if fields.exists(_.desc.exists(_.name == name)) =>
            off * 8 + fields
              .takeWhile(!_.desc.exists(_.name == name))
              .map(_.width)
              .sum
        }.get
      assert(
        at("part_rx_clock_mode") - at(
          "part_cap_rsvd_2_0"
        ) == Codegen.rxClockModeCapLsb
      )
      assert(
        at("rx_clk_mode_sel") - at(
          "phy_cap_rsvd_2_0"
        ) == Codegen.rxClkModeSelBit
      )
      assert(
        at("remote_rx_postamble_words") - at("remote_rx_terminated") ==
          Codegen.remoteRxPostambleWordsLsb
      )
      assert(
        at("tx_clk_park_low") - at("remote_rx_terminated") ==
          Codegen.txClkParkLowBit
      )
      assert(at("phy_cap_rsvd_2_0") % 64 == 0)
      assert(at("remote_rx_terminated") % 64 == 0)
    }
    it("should bring the PSIJ tracker up from the registers alone") {
      val result = codegen.formatPsijBringUpFn()
      assert(
        result.contains(
          "static inline void psij_bring_up(uintptr_t base, uint64_t lane, uint64_t gain)"
        )
      )
      for (
        s <- Seq(
          "set_rx_delay(base, lane, 0x10ULL);",
          "reg_write64(base + UCIE_PSIJ_TRACKER_REF_DIV_SEL, 0x0ULL);",
          "reg_write64(base + UCIE_PSIJ_TRACKER_REF_DIV_RST, 0x1ULL);",
          "reg_write64(base + UCIE_PSIJ_TRACKER_REF_DIV_RST, 0x0ULL);",
          "for (int k = 0; k < 32; k++) {",
          "reg_write64(base + UCIE_PSIJ_TRACKER_REF_DIV_SEL, n ^ (n >> 0x1ULL));",
          "for (int r = 0; r < 8; r++) {",
          "em = reg_read64(base + UCIE_PSIJ_TRACKER_EARLY);",
          "reg_write64(base + UCIE_PSIJ_TRACKER_EARLY_INVERT, e0);",
          "reg_write64(base + UCIE_PSIJ_TRACKER_GAIN, gain);",
          "printf(\"psij_bring_up locked %\" PRIu64 \" %\" PRIu64 \" %\" PRIu64 \" %\" PRIu64 \"\\n\", (uint64_t)(n), (uint64_t)(b), (uint64_t)(e0), (uint64_t)(code));"
        )
      ) assert(result.contains(s), s)
      assert(!result.contains("RST_RAW"))
      assert(!result.contains("`"))
      // In the header, after `set_rx_delay`, which it calls
      val header = GenUcieHeader.render()
      val at = header.indexOf("static inline void psij_bring_up(")
      assert(at > header.indexOf("static inline void set_rx_delay("))
      assert(header.contains("static inline void psij_read_code("))
    }
    it("should read the PSIJ code until two reads agree") {
      val result = codegen.formatPsijReadCodeFn()
      assert(
        result.contains(
          "static inline void psij_read_code(uintptr_t base, uint64_t tag)"
        )
      )
      assert(
        result.contains("code = reg_read64(base + UCIE_PSIJ_TRACKER_CODE);")
      )
      assert(result.contains("if (code == prev) {"))
    }
    it("should set the gated check's phase as the hand-over has it") {
      val phase = codegen.formatSetFwdClkPhaseFn()
      assert(
        phase.contains(
          "static inline void set_fwd_clk_phase(uintptr_t base, uint64_t edge_sel, uint64_t coarse, uint64_t taps)"
        )
      )
      // Both clocks gated, the edge select before the delay, one apply, then
      // the dividers restarted and the clocks reopened
      val order = Seq(
        "set_clk_en(base, 0x0ULL);",
        "set_rx_clk_en(base, 0x0ULL);",
        "reg_write64(base + UCIE_CLK_GATE_EDGE_SEL, edge_sel);",
        "reg_write64(base + UCIE_TX_CLK_PHASE, coarse);",
        "reg_write64(base + UCIE_CLK_PHASE_SEL,",
        "apply_clk_cfg(base);",
        "reset_dividers(base);",
        "set_clk_en(base, 0x1ULL);",
        "set_rx_clk_en(base, 0x1ULL);"
      ).map(phase.indexOf(_))
      assert(order.forall(_ >= 0) && order == order.sorted, order)
    }
    it("should gate the check's bursts as the controller does in training") {
      val send = codegen.formatGateCheckTxSendFn()
      assert(
        send.contains(
          "static inline void gate_check_tx_send(uintptr_t base, uint64_t packets, uint64_t gating)"
        )
      )
      assert(send.contains("reg_write64(base + UCIE_TX_CLK_PREAMBLE, 0x0ULL);"))
      val units =
        Codegen.controllerClkPostambleUi / edu.berkeley.cs.uciedigital.phytest.PhyTest.ClkPostambleUi
      assert(
        send.contains(
          f"reg_write64(base + UCIE_TX_CLK_POSTAMBLE, 0x$units%xULL);"
        )
      )
      // Parked low unless asked to alternate, as ACTIVE does
      assert(
        send.contains(
          "reg_write64(base + UCIE_TX_CLK_PARK_ALTERNATE, (gating == 0x2ULL) ? 0x1ULL : 0x0ULL);"
        )
      )
      assert(
        send.contains(
          "reg_write64(base + UCIE_TX_CLK_GATE, (gating != 0x0ULL) ? 0x1ULL : 0x0ULL);"
        )
      )
      // The clock parks before the first burst
      val gate = send.indexOf("UCIE_TX_CLK_GATE,")
      val park = send.indexOf("wait_tx_gate(base);")
      val go = send.indexOf("UCIE_TX_EXECUTE")
      assert(gate < park && park < go)
      val report = codegen.formatGateCheckReportFn()
      assert(
        report.contains(
          "printf(\"gate_check %\" PRIu64 \" %\" PRIu64 \" %\" PRIu64 \" %\" PRIu64 \" %\" PRIu64 \"\\n\", (uint64_t)(tag), (uint64_t)(whole), (uint64_t)(pk), (uint64_t)(bad), (uint64_t)(ovf));"
        )
      )
      assert(report.contains("reg_write64(base + UCIE_RX_BURST_MODE, 0x0ULL);"))
      assert(
        codegen
          .formatGateCheckRxArmFn()
          .contains("reg_write64(base + UCIE_RX_BURST_MODE, 0x1ULL);")
      )
      val pick = codegen.formatGateCheckPickFn()
      assert(
        pick.contains(
          "static inline uint64_t gate_check_pick(uint64_t running, uint64_t gated0, uint64_t gated1, uint64_t step)"
        )
      )
      assert(!pick.contains("base") && !pick.contains("reg_"))
    }
    it("should put each gated check helper after what it calls in the header") {
      val h = GenUcieHeader.render()
      def at(fn: String) = {
        val i = h.indexOf(s" $fn(uintptr_t base")
        assert(i >= 0, s"no $fn")
        i
      }
      for (
        (callee, caller) <- Seq(
          "apply_clk_cfg" -> "set_fwd_clk_phase",
          "reset_dividers" -> "set_fwd_clk_phase",
          "rx_arm_lfsr" -> "gate_check_rx_arm",
          "wait_tx_gate" -> "gate_check_tx_send",
          "gate_check_rx_arm" -> "gate_check",
          "gate_check_tx_send" -> "gate_check",
          "gate_check_report" -> "gate_check",
          "gate_check_tx_done" -> "gate_check"
        )
      ) assert(at(callee) < at(caller), s"$callee after $caller")
    }
    it(
      "should run no PhyTest exchange in the controller bring-ups, and align in two-die halves"
    ) {
      // Two chips' software is never in step, so a bring-up that ran PhyTest
      // with the partner could reset its RX in the middle of the partner's
      // run.
      for (
        setup <- Seq(
          codegen.formatSetupUcieDigitalFn(),
          codegen.formatSetupUcieDigitalFn(atRate = true),
          codegen.formatSetupUcieDigitalFn(atRate = true, swTrained = true)
        );
        fn <- Seq("align_rx_words", "run_lfsr", "reset_fsms", "tx_send_lfsr")
      ) assert(!setup.contains(s"$fn(base"), s"a bring-up calls $fn")
      val align = codegen.formatAlignRxWordsFn()
      val calls = Seq(
        "align_rx_words_setup(base);",
        "run_lfsr(base, UCIE_ALIGN_RX_PACKETS);",
        "align_rx_words_apply(base);"
      ).map(align.indexOf(_))
      assert(calls.forall(_ >= 0) && calls == calls.sorted, align)
      val h = GenUcieHeader.render()
      def at(fn: String) = {
        val i = h.indexOf(s" $fn(uintptr_t base")
        assert(i >= 0, s"no $fn")
        i
      }
      for (
        (callee, caller) <- Seq(
          "seed_lfsrs" -> "align_rx_words_setup",
          "run_lfsr" -> "align_rx_words",
          "align_rx_words_setup" -> "align_rx_words",
          "align_rx_words_apply" -> "align_rx_words"
        )
      ) assert(at(callee) < at(caller), s"$callee after $caller")
    }
    it(
      "should pick the middle of the widest gated run, as the reference does, compiled with the system C compiler"
    ) {
      val cc = scala.util.Try(os.proc("cc", "--version").call()).isSuccess
      assume(cc, "no C compiler")
      val dir = os.temp.dir(prefix = "gate_pick")
      os.write(dir / "ucie.h", GenUcieHeader.render())
      os.write(
        dir / "mmio.h",
        "#include <stdint.h>\n" +
          "static inline void reg_write64(uintptr_t a, uint64_t v) { (void)a; (void)v; }\n" +
          "static inline uint64_t reg_read64(uintptr_t a) { (void)a; return 0; }\n"
      )
      // Hand-made sweeps: a run bounded by a race and a data edge, one cut by
      // the line, a tie, edge select 0 wider, none, and steps of 1 and 4;
      // then random masks
      val rnd = new scala.util.Random(7)
      def range(a: Int, b: Int, s: Int) =
        (a to b by s).foldLeft(BigInt(0))((m, t) => m.setBit(t))
      val all = (BigInt(1) << 64) - 1
      val cases = Seq(
        (
          all &~ range(18, 20, 1) &~ range(52, 56, 1),
          BigInt(0),
          range(32, 50, 2),
          2
        ),
        (all, BigInt(0), range(54, 62, 2), 2),
        (all, range(0, 62, 2), range(0, 62, 2), 2),
        (all, range(0, 40, 2), range(10, 20, 2), 2),
        (all, BigInt(0), BigInt(0), 2),
        (all &~ range(4, 4, 1), BigInt(0), range(5, 9, 1), 1),
        (all, range(8, 8, 1) | range(20, 40, 4), BigInt(0), 4)
      ) ++ Seq.fill(200)(
        (
          BigInt(64, rnd),
          BigInt(64, rnd) & BigInt(64, rnd),
          BigInt(64, rnd) | BigInt(64, rnd),
          1 + rnd.nextInt(4)
        )
      )
      val calls = cases.map { case (r, g0, g1, s) =>
        f"""  printf("%%" PRIu64 "\\n", gate_check_pick(0x$r%xULL, 0x$g0%xULL, 0x$g1%xULL, $s));"""
      }
      os.write(
        dir / "t.c",
        "#include <stdio.h>\n#include \"ucie.h\"\nint main(void) {\n" +
          calls.mkString("\n") + "\n  return 0;\n}\n"
      )
      os.proc(
        "cc",
        "-std=c99",
        "-Wall",
        "-I",
        dir,
        "-o",
        dir / "t",
        dir / "t.c"
      ).call(cwd = dir)
      val got = os.proc(dir / "t").call(cwd = dir).out.lines().map(BigInt(_))
      val want = cases.map { case (r, g0, g1, s) =>
        GatedAlign.pick(r, g0, g1, s)
      }
      assert(got == want)
    }
    it(
      "should bypass REPAIRCLK in every generated bring-up, controller in reset"
    ) {
      CodegenSpec.checkBypass(
        codegen,
        bypass = "reg_write64(base + UCIE_REPAIR_CLK_BYPASS, 0x1ULL);",
        ucieRst = "reg_write64(base + UCIE_RST, 0x0ULL);",
        release = "reg_write64(base + UCIE_CONTROLLER_RST, 0x0ULL);"
      )
      // Signatures as before
      assert(
        codegen
          .formatSetupUcieDigitalFn()
          .contains("static inline void setup_ucie_digital(uintptr_t base) {")
      )
      for (
        (setup, name) <- Seq(
          codegen.formatSetupUcieDigitalFn(atRate = true) ->
            "setup_ucie_digital_at_rate",
          codegen.formatSetupUcieDigitalFn(atRate = true, swTrained = true) ->
            "setup_ucie_digital_sw_trained"
        )
      )
        assert(
          setup.contains(
            s"static inline void $name(uintptr_t base, uint64_t rate) {"
          )
        )
    }
    it("should format the clock-lane check as base-relative functions") {
      assert(
        Codegen.repairClkRows == Seq(0x55555555L, 0x55550000L, 0x5555L)
          .map(BigInt(_))
      )
      val report = codegen.formatRepairClkReportFn()
      assert(
        report.contains(
          "static inline void repairclk_report(uintptr_t base, uint64_t tag) {"
        )
      )
      assert(
        report.contains(
          "printf(\"repairclk_lane %\" PRIu64 \" %\" PRIu64 \" %\" PRIu64 \"\\n\", (uint64_t)(tag), (uint64_t)(UCIE_CLK_P_SRAM_LANE), (uint64_t)(best));"
        )
      )
      assert(report.contains("if (win == 0x55555555ULL) {"))
      assert(
        codegen
          .formatRepairClkRestoreFn()
          .contains(
            "static inline void repairclk_restore(uintptr_t base, uint64_t tx_phase, uint64_t delay_taps, uint64_t edge_sel) {"
          )
      )
      // In the header, each after the functions it calls
      val header = GenUcieHeader.render()
      def at(name: String): Int = {
        val i = header.indexOf(s"static inline void $name(")
        assert(i >= 0, s"$name is not in the header")
        i
      }
      for (
        (callee, caller) <- Seq(
          "write_tx_data_chunk" -> "repairclk_setup",
          "reset_fsms" -> "repairclk_setup",
          "wait_tx_gate" -> "repairclk_setup",
          "set_tx_phase" -> "repairclk_phase",
          "set_global_delay" -> "repairclk_phase",
          "reset_fsms" -> "repairclk_arm",
          "repairclk_phase" -> "repairclk_restore"
        )
      ) assert(at(callee) < at(caller), s"$caller before $callee")
      for (name <- Seq("send", "report"))
        assert(at(s"repairclk_$name") > 0)
    }
    it("should move VREF with the termination it sets") {
      val result = codegen.formatSetRxTerminationFn()
      assert(
        result.contains(
          "static inline void set_rx_termination(uintptr_t base, uint64_t lane, uint64_t legs)"
        )
      )
      assert(
        result.contains(
          "set_rx_vref(base, lane, (legs != 0x0ULL) ? UCIE_RX_VREF_TERMINATED : UCIE_RX_VREF_UNTERMINATED);"
        )
      )
    }
    it("should format full output") {
      println(codegen.formatAll())
    }
  }
}

object CodegenSpec {

  /** In each generated bring-up the bypass write comes after the UCIe reset's
    * release and before the controller's, which comes once.
    */
  def checkBypass(
      codegen: Codegen,
      bypass: String,
      ucieRst: String,
      release: String
  ): Unit =
    for (
      setup <- Seq(
        codegen.formatSetupUcieDigitalFn(),
        codegen.formatSetupUcieDigitalFn(atRate = true),
        codegen.formatSetupUcieDigitalFn(atRate = true, swTrained = true)
      )
    ) {
      val b = setup.indexOf(bypass)
      assert(b >= 0, "no bypass write")
      assert(setup.indexOf(bypass, b + 1) < 0, "two bypass writes")
      assert(setup.indexOf(ucieRst) >= 0 && setup.indexOf(ucieRst) < b)
      val r = setup.indexOf(release)
      assert(r > b, "the controller is released before the bypass write")
      assert(setup.indexOf(release, r + 1) < 0, "the controller released twice")
    }
}

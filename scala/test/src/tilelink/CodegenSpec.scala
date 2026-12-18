package edu.berkeley.cs.uciedigital.tilelink

import org.scalatest.funspec.AnyFunSpec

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
    it("should format full output") {
      println(codegen.formatAll())
    }
  }
}

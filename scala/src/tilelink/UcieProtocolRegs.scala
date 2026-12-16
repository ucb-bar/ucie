package edu.berkeley.cs.uciedigital.tilelink

import chisel3._
import chisel3.util._
import org.chipsalliance.cde.config.Parameters
import freechips.rocketchip.tilelink._
import freechips.rocketchip.regmapper.{RegField, RegFieldDesc}
import freechips.rocketchip.diplomacy.{SimpleDevice, AddressSet}
import org.chipsalliance.diplomacy.lazymodule._

// protocolSel, on the chip clock. Only built with more than one protocol.
class UcieProtocolRegs(params: UcieTLParams, beatBytes: Int)(implicit
    p: Parameters
) extends LazyModule {
  val device = new SimpleDevice("ucie_protocol", Seq("ucbbar,ucie-protocol"))
  val node = TLRegisterNode(
    Seq(
      AddressSet(
        params.address + UcieProtocolRegs.offset,
        UcieProtocolRegs.regionSize - 1
      )
    ),
    device,
    "reg/control",
    beatBytes = beatBytes
  )

  override lazy val module = new UcieProtocolRegsImpl
  class UcieProtocolRegsImpl extends LazyModuleImp(this) {
    val io = IO(new Bundle {
      val protocolSel = Output(UInt(UcieProtocolRegs.selBits(params).W))
    })

    val protocolSel = RegInit(0.U(UcieProtocolRegs.selBits(params).W))
    io.protocolSel := protocolSel

    val regmap: Seq[RegField.Map] = Seq(
      0 -> Seq(
        RegField(
          protocolSel.getWidth,
          protocolSel,
          RegFieldDesc(
            "protocolSel",
            "Index into UcieTLParams.protocols; switch with the link idle"
          )
        )
      )
    )
    node.regmap(regmap: _*)
  }
}

object UcieProtocolRegs {
  val offset =
    0x11000 // Above UcieTLParams.address, next to the clock registers
  val regionSize = 0x1000
  def protocolOffset(i: Int): Int =
    0x12000 + i * 0x1000 // Protocol i's own registers
  def selBits(params: UcieTLParams): Int = log2Up(params.protocols.size)
}

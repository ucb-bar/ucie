package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import chisel3.util.{log2Ceil, Decoupled}
import edu.berkeley.cs.uciedigital.logphy.MainbandClockWaveform
import edu.berkeley.cs.uciedigital.regs.{
  PhyVendorRegBlock,
  PhyToVendor,
  RegFieldTypes,
  UcieRegMap,
  UcieRegParams,
  VendorToPhy
}
import freechips.rocketchip.regmapper.{
  RegMapper,
  RegMapperInput,
  RegMapperParams
}

/** PHY vendor register block on a plain register bus, with the timers that it
  * drives. Its other outputs are left open.
  */
class PhyTimerRegsView(params: UcieRegParams) extends RawModule {
  override def desiredName = "PhyTimerRegsView"

  val clk = IO(Input(Clock()))

  // `por` starts the proof, and a domain reset can come at any time after it
  val por = IO(Input(Bool()))
  val dom_rst = IO(Input(Bool()))
  val rst = dontTouch(WireDefault(por || dom_rst))
  val link_rst = IO(Input(Bool()))

  // One access per cycle, by word
  val busBytes = 4
  val indexBits = log2Ceil(UcieRegMap.VendorBlockSize / busBytes)
  val req_valid = IO(Input(Bool()))
  val req_ready = IO(Output(Bool()))
  val req_read = IO(Input(Bool()))
  val req_index = IO(Input(UInt(indexBits.W)))
  val req_data = IO(Input(UInt((8 * busBytes).W)))
  val req_mask = IO(Input(UInt(busBytes.W)))
  val rsp_valid = IO(Output(Bool()))
  val rsp_ready = IO(Input(Bool()))
  val rsp_data = IO(Output(UInt((8 * busBytes).W)))

  val from_phy = FlatIO(Input(new PhyToVendor(params.slots)))
  val handshake_timeout = IO(Output(UInt(24.W)))
  val reset_min = IO(Output(UInt(24.W)))
  val link_error_min = IO(Output(UInt(24.W)))
  val adapter_timeout = IO(Output(UInt(24.W)))
  val postamble_words = IO(
    Output(UInt(MainbandClockWaveform.postambleWordsWidth.W))
  )
  val park_low = IO(Output(Bool()))
  val vendor_id = IO(Output(UInt(16.W)))

  withClockAndReset(clk, rst) {
    val toPhy = Wire(new VendorToPhy(params.slots, params.flits))
    val block = new PhyVendorRegBlock(
      new RegFieldTypes(rst, rst || link_rst, controllerUp = true.B),
      params,
      from_phy,
      toPhy
    )
    handshake_timeout := toPhy.timers.handshakeTimeout
    reset_min := toPhy.timers.resetMin
    link_error_min := toPhy.timers.linkErrorMin
    adapter_timeout := toPhy.adapterTimeout
    postamble_words := toPhy.remoteRxPostambleWords
    park_low := toPhy.txClkParkLow
    vendor_id := block.vendorId

    val in = Wire(
      Decoupled(new RegMapperInput(RegMapperParams(indexBits, busBytes)))
    )
    in.valid := req_valid
    req_ready := in.ready
    in.bits.read := req_read
    in.bits.index := req_index
    in.bits.data := req_data
    in.bits.mask := req_mask
    val out = RegMapper(busBytes, 0, true, in, block.entries(0): _*)
    rsp_valid := out.valid
    out.ready := rsp_ready
    rsp_data := out.bits.data
  }
}

package edu.berkeley.cs.uciedigital.verif.wrappers

import chisel3._
import chisel3.util.{Cat, Decoupled, log2Ceil}
import edu.berkeley.cs.uciedigital.config.AfeParams
import edu.berkeley.cs.uciedigital.regs.{
  PhyVendorRegBlock,
  RegFieldTypes,
  UcieRegMap,
  UcieRegParams
}
import edu.berkeley.cs.uciedigital.top.UcieRegBridge
import freechips.rocketchip.regmapper.{
  RegMapper,
  RegMapperInput,
  RegMapperParams
}

/** Both Rx termination tables, ours and the remote's, from the register bus to
  * what the PHY is told at the running rate. Also the sideband's fault flags
  * from the PHY to the register bus.
  *
  * PHY vendor register block is on a plain bus and drives the register bridge.
  * All other bridge ports are free.
  */
class LinkTerminationView(
    params: UcieRegParams,
    afeParams: AfeParams,
    retryW: Int
) extends RawModule {
  override def desiredName = "LinkTerminationView"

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

  // Running rate, and Rx Terminated Control of PHY Control
  val rate = IO(Output(UInt(4.W)))
  val rx_term_control = IO(Output(Bool()))

  // Rx Termination Status of PHY Status, and what the PHY is told
  val rx_term_status = IO(Output(Bool()))
  val rx_term_enable = IO(Output(Bool()))
  val remote_rx_terminated = IO(Output(Bool()))

  // Sideband's faults from the PHY, in the order of the register
  val sb_faults = IO(Output(UInt(7.W)))

  withClockAndReset(clk, rst) {
    // Registers have a Bool, as on the chip
    val bridge = withReset(rst.asAsyncReset) {
      Module(new UcieRegBridge(params, afeParams, retryW))
    }
    val open = IO(chiselTypeOf(bridge.io))
    open <> bridge.io

    val block = new PhyVendorRegBlock(
      new RegFieldTypes(rst, rst || link_rst, controllerUp = true.B),
      params,
      bridge.io.regs.phyToVendor.get,
      bridge.io.regs.vendorToPhy.get
    )

    rate := bridge.io.phyStatus.freqSel.asUInt
    rx_term_control := bridge.io.regs.regsToPhy.phyControl.rxTerminationControl
    rx_term_status := bridge.io.regs.phyToRegs.phyStatus.rxTerminationStatus
    rx_term_enable := bridge.io.phyCtrl.rxTermEnable
    remote_rx_terminated := bridge.io.phyCtrl.remoteRxTerminated
    val sideband = bridge.io.phyStatus.sideband
    sb_faults := Cat(
      sideband.sbPacketLostSeen,
      sideband.sbParityErrSeen,
      sideband.sbRxPriorityQueuesFullSeen,
      sideband.sbUnhandledCurrentLayerMsgSeen,
      sideband.sbInvalidRouteLowerSeen,
      sideband.sbInvalidRouteCurrSeen,
      sideband.sbInvalidRouteUpperSeen
    )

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

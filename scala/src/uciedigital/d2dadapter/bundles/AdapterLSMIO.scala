package edu.berkeley.cs.uciedigital.d2dadapter

import chisel3._
import chisel3.util._
import edu.berkeley.cs.uciedigital.config.{
  FdiParams,
  RdiParams,
  SidebandParams,
  UcieTiming
}
import edu.berkeley.cs.uciedigital.fdi._
import edu.berkeley.cs.uciedigital.rdi._

/** Fields of Header Log 2 that the Adapter LSM sets. */
class AdapterTimeoutFields extends Bundle {
  val enc = UInt(4.W)
  val lsmResponse = UInt(3.W)
}

/** Ports of the Adapter's link state machine. */
class AdapterLSMIO(
    val fdiParams: FdiParams,
    val rdiParams: RdiParams,
    val sbParams: SidebandParams
) extends Bundle {
  val fdi_lp_state_req = Input(FDIStateReq())
  val fdi_lp_linkerror = Input(Bool())
  val internal_linkerror = Input(Bool())
  val fdi_lp_rx_active_sts = Input(Bool())

  // pl_clk_req and lp_clk_ack are both high
  val fdi_clocks_on = Input(Bool())

  val fdi_pl_state_sts = Output(FDIState())
  val fdi_pl_rx_active_req = Output(Bool())
  val fdi_pl_inband_pres = Output(Bool())

  // Receive path up to FDI, and whether it is shut
  val rx_path_wanted = Output(Bool())
  val rx_path_shut = Input(Bool())

  val rdi_lp_linkerror = Output(Bool())
  val rdi_lp_state_req = Output(RDIStateReq())
  val rdi_pl_state_sts = Input(RDIState())
  val rdi_pl_stallreq = Input(Bool())
  val rdi_lp_stallack = Input(Bool())

  // Asks after a stall whether RDI takes words again, and the answer
  val rdi_tx_ask = Output(Bool())
  val rdi_tx_answered = Input(Bool())

  val sw_retrain = Input(Bool())
  val timeoutCycles = Input(UInt(UcieTiming.timerWidth.W))
  val rdi_pl_inband_pres = Input(Bool())
  val rdi_pl_phyinrecenter = Input(Bool())

  val sb_snd = Valid(UInt(sbParams.sbNodeMsgWidth.W))
  val sb_rcv = Flipped(Valid(UInt(sbParams.sbNodeMsgWidth.W)))
  val sb_rdy = Input(Bool())
  val sb_left = Flipped(Valid(UInt(64.W)))
  val sb_next = Flipped(Valid(UInt(64.W)))
  val sb_drop = Output(Bool())

  val linkmgmt_stallreq = Output(Bool())
  val linkmgmt_stalldone = Input(Bool())

  // pl_stallreq rose for this request, and the handshake isn't complete
  val linkmgmt_stallbegun = Input(Bool())

  // RDI's pl_trdy no longer reaches FDI
  val tx_path_shut = Input(Bool())

  // lp_stallack and pl_stallreq are both low
  val linkmgmt_stallover = Input(Bool())

  val link_state = Output(FDIState())

  // RDI went down and the LSM still has to follow
  val link_ending = Output(Bool())

  val param_exch_success = Output(Bool())
  val adv_cap_payload = Input(UInt(64.W))
  val adv_cap_sent = Valid(UInt(64.W))
  val timeout = Valid(new AdapterTimeoutFields)
  val invalid_param_exchange = Output(Bool())
}

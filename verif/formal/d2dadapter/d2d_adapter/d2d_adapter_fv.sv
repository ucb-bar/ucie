// Checks the link side of the Adapter at its ports, from the first training
// through every down state and back. Each of the other files in this folder
// checks one topic.

module d2d_adapter_fv
  import verif_cfg_pkg::*;
  import sideband_packet_pkg::*;
#(
  // FDI and RDI share one clock, or have three with separate transmit and
  // receive clocks
  parameter bit ONE_CLOCK = SEPARATE == 0
) (
  input logic clk,
  input logic rst,
  input logic chip_rst,
  input logic tx_clk,
  input logic rx_clk,
  input logic dom_rst,
  input logic tx_rst,
  input logic rx_rst,
  input logic fdi_txLclk,
  input logic fdi_rxLclk,
  input logic fdi_lpIrdy,
  input logic fdi_lpValid,
  input logic [511:0] fdi_lpData,
  input logic [7:0] fdi_lpStream,
  input logic fdi_plTrdy,
  input logic fdi_plValid,
  input logic [511:0] fdi_plData,
  input logic [7:0] fdi_plStream,
  input logic [3:0] fdi_lpStateReq,
  input logic fdi_lpLinkError,
  input logic [3:0] fdi_plStateSts,
  input logic fdi_plInbandPres,
  input logic fdi_plRxActiveReq,
  input logic fdi_lpRxActiveSts,
  input logic fdi_plError,
  input logic fdi_plCError,
  input logic fdi_plNfError,
  input logic fdi_plTrainError,
  input logic fdi_plPhyInRecenter,
  input logic fdi_plPhyInL1,
  input logic fdi_plPhyInL2,
  input logic [3:0] fdi_plProtocol,
  input logic [3:0] fdi_plProtocolFlitFmt,
  input logic fdi_plProtocolVld,
  input logic fdi_plStallReq,
  input logic fdi_lpStallAck,
  input logic [2:0] fdi_plSpeedmode,
  input logic fdi_plMaxSpeedmode,
  input logic [2:0] fdi_plLnkCfg,
  input logic fdi_plClkReq,
  input logic fdi_lpClkAck,
  input logic fdi_lpWakeReq,
  input logic fdi_plWakeAck,
  input logic [31:0] fdi_plCfg,
  input logic fdi_plCfgVld,
  input logic fdi_plCfgCrd,
  input logic [31:0] fdi_lpCfg,
  input logic fdi_lpCfgVld,
  input logic fdi_lpCfgCrd,
  input logic rdi_txLclk,
  input logic rdi_rxLclk,
  input logic rdi_lpIrdy,
  input logic rdi_lpValid,
  input logic [511:0] rdi_lpData,
  input logic rdi_plTrdy,
  input logic rdi_plValid,
  input logic [511:0] rdi_plData,
  input logic [3:0] rdi_lpStateReq,
  input logic rdi_lpLinkError,
  input logic [3:0] rdi_plStateSts,
  input logic rdi_plInbandPres,
  input logic rdi_plError,
  input logic rdi_plCError,
  input logic rdi_plNfError,
  input logic rdi_plTrainError,
  input logic rdi_plPhyInRecenter,
  input logic rdi_plStallReq,
  input logic rdi_lpStallAck,
  input logic [2:0] rdi_plSpeedmode,
  input logic rdi_plMaxSpeedmode,
  input logic [2:0] rdi_plLnkCfg,
  input logic rdi_plClkReq,
  input logic rdi_lpClkAck,
  input logic rdi_lpWakeReq,
  input logic rdi_plWakeAck,
  input logic [31:0] rdi_plCfg,
  input logic rdi_plCfgVld,
  input logic rdi_plCfgCrd,
  input logic [31:0] rdi_lpCfg,
  input logic rdi_lpCfgVld,
  input logic rdi_lpCfgCrd,
  input logic [3:0] regs_linkState,
  input logic [3:0] regs_rdiState,
  input logic regs_paramExchSuccess,
  input logic regs_sideband_parityErrEvent,
  input logic regs_sideband_fdiRxQueuesFull,
  input logic regs_sideband_rdiRxQueuesFull,
  input logic regs_sideband_invalidRoute,
  input logic regs_sideband_errMsgFatal,
  input logic regs_sideband_errMsgNonFatal,
  input logic regs_sideband_errMsgCorrectable,
  input logic regs_sideband_advCapAdapter_valid,
  input logic [63:0] regs_sideband_advCapAdapter_bits,
  input logic regs_mailboxSideband_req_ready,
  input logic regs_mailboxSideband_req_valid,
  input logic [4:0] regs_mailboxSideband_req_bits_opcode,
  input logic [7:0] regs_mailboxSideband_req_bits_be,
  input logic [23:0] regs_mailboxSideband_req_bits_addr,
  input logic [63:0] regs_mailboxSideband_req_bits_wdata,
  input logic regs_mailboxSideband_resp_ready,
  input logic regs_mailboxSideband_resp_valid,
  input logic [1:0] regs_mailboxSideband_resp_bits_status,
  input logic [63:0] regs_mailboxSideband_resp_bits_rdata,
  input logic [63:0] regs_mailboxSideband_resp_bits_header,
  input logic regs_mailboxSideband_resp_bits_headerValid,
  input logic regs_sidebandRegTarget_req_ready,
  input logic regs_sidebandRegTarget_req_valid,
  input logic regs_sidebandRegTarget_req_bits_write,
  input logic regs_sidebandRegTarget_req_bits_is64,
  input logic [23:0] regs_sidebandRegTarget_req_bits_logicalOffset,
  input logic [7:0] regs_sidebandRegTarget_req_bits_be,
  input logic [63:0] regs_sidebandRegTarget_req_bits_wdata,
  input logic regs_sidebandRegTarget_resp_ready,
  input logic regs_sidebandRegTarget_resp_valid,
  input logic [63:0] regs_sidebandRegTarget_resp_bits_rdata,
  input logic regs_sidebandRegTarget_resp_bits_unsupported,
  input logic regs_sidebandRegTarget_resp_bits_internalError,
  input logic [3:0] regs_remoteRegAccessThreshold,
  input logic regs_linkReset,
  input logic regs_swRetrain,
  input logic regs_rawFormatEnable,
  input logic [23:0] regs_timeoutCycles,
  input logic regs_invalidParamExchange,
  input logic regs_remoteRegAccessTimeout,
  input logic regs_adapterTimeout_valid,
  input logic [3:0] regs_adapterTimeout_bits_enc,
  input logic [2:0] regs_adapterTimeout_bits_lsmResponse,
  input logic regs_phyFatalError,
  input logic regs_phyCorrError,
  input logic regs_phyNonFatalError,
  input logic regs_internalCorrError,
  input logic regs_internalNonFatalError,
  input logic regs_internalFatalError,
  input logic regs_linkDownError,

  // Number of consecutive timeouts of the mailbox
  input logic [3:0] mailbox_timeouts,

  // Undriven, selects a register request on FDI with any tag and any byte
  // enables
  input logic [4:0] tracked_tag,
  input logic [7:0] watched_enables,

  // Register request with these enables is in flight to the registers
  input logic alike_inside,

  // The same for a request from the mailbox to the remote. The next such
  // request after `watch_begins` rises is tracked.
  input logic alike_to_remote,
  input logic watch_begins,

  // Undriven, the cycle from which everything cooperates
  input logic settled,

  // Undriven, the cycle from which the registers accept and answer requests
  input logic regs_play_along,

  // Undriven, a cycle from which the credits that haven't returned yet count as
  // old ones
  input logic credits_anew
);

  default clocking cb @(posedge clk); endclocking

  // Reset of the chip can come at any time and changes every signal
  logic rst_q;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) rst_q <= 1'b1;
    else rst_q <= 1'b0;
  end

  // The other checkers use values of the previous cycle, so they start a cycle
  // later
  wire rst_checks = dom_rst || rst_q;
  logic tx_rst_q, rx_rst_q;
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) tx_rst_q <= 1'b1;
    else tx_rst_q <= 1'b0;
  end
  always_ff @(posedge rx_clk or posedge rx_rst) begin
    if (rx_rst) rx_rst_q <= 1'b1;
    else rx_rst_q <= 1'b0;
  end
  wire tx_rst_checks = tx_rst || tx_rst_q;
  wire rx_rst_checks = rx_rst || rx_rst_q;
  default disable iff (dom_rst || rst_q);

  localparam logic [3:0] STS_RESET = 4'b0000, STS_ACTIVE = 4'b0001,
    STS_PMNAK = 4'b0011, STS_LINKRESET = 4'b1001, STS_LINKERROR = 4'b1010,
    STS_RETRAIN = 4'b1011, STS_DISABLED = 4'b1100;

  wire rdi_active = rdi_plStateSts inside {STS_ACTIVE, STS_PMNAK};
  wire fdi_active = fdi_plStateSts inside {STS_ACTIVE, STS_PMNAK};

  // In the state or in a lower one
  wire fdi_at_disabled = fdi_plStateSts inside {STS_DISABLED, STS_LINKERROR};
  wire fdi_at_linkreset = fdi_plStateSts == STS_LINKRESET || fdi_at_disabled;

  // RDI has left Active or is down
  logic rdi_active_q;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) rdi_active_q <= 1'b0;
    else rdi_active_q <= rdi_active;
  end
  wire rdi_is_down =
    rdi_plStateSts inside {STS_LINKRESET, STS_DISABLED, STS_LINKERROR};
  wire round_ends = rdi_active_q && !rdi_active || rdi_is_down;

  // RDI of the remote turns Active only after the Active response of the
  // local PHY, which needs a finished training. A message that its Adapter
  // sends in Active therefore belongs to a Link that is present when the
  // message ends, and is lost with that Link. A request for LinkReset or
  // Disabled can also arrive while the Link still trains.
  wire link_there = rdi_plInbandPres || rdi_plPhyInRecenter;

  // Only in Reset do the low pins mean that there is no Link. In a down state
  // they are low as well, and the sideband still delivers earlier messages of
  // the remote.
  wire no_link = rdi_plStateSts == STS_RESET && !link_there;

  /////////
  // RDI //
  /////////
  // The rules on `tx_clk` and `rx_clk` can sample a state change before the
  // next edge of `clk`
  rdi_status_props #(.RDI_IS_DUT(1'b0)) u_rdi_status (
    .clk, .rst(dom_rst), .rdi_state(rdi_plStateSts), .other_clks({rx_clk, tx_clk}));

  // Acknowledge of the Adapter is driven by the control clock, so each
  // phase lasts at least one edge
  rdi_stall_props #(
    .RDI_IS_DUT(1'b0), .MAY_EXIT_AFTER_STALL(1'b1), .ADAPTER_REQUESTS_TRDY(ONE_CLOCK)
  ) u_rdi_stall (
    .clk, .rst(dom_rst), .rdi_state(rdi_plStateSts), .req(rdi_plStallReq),
    .ack(rdi_lpStallAck), .tx_clk, .irdy(rdi_lpIrdy), .trdy(rdi_plTrdy));

  // Spec keeps RDI in LinkError for 16 ms, and these clocks stand for that
  // time
  localparam int PHY_ERROR_MIN = LINK_ERROR_MIN;
  rdi_phy_props #(
    .RDI_IS_DUT(1'b0), .LINK_ERROR_MIN(PHY_ERROR_MIN), .WITH_STRICT(1'b1)
  ) u_rdi_phy (
    .clk, .rst(dom_rst), .tx_clk, .tx_rst, .rx_clk, .rx_rst,
    .rdi_state(rdi_plStateSts), .inband_pres(rdi_plInbandPres),
    .trdy(rdi_plTrdy), .valid(rdi_plValid),
    .error(rdi_plError), .trainerror(rdi_plTrainError),
    .cerror(rdi_plCError), .nferror(rdi_plNfError),
    .phyinrecenter(rdi_plPhyInRecenter),
    .max_speedmode(rdi_plMaxSpeedmode),
    .lnk_cfg(rdi_plLnkCfg), .stall_req(rdi_plStallReq),
    .stall_ack(rdi_lpStallAck), .clk_req(rdi_plClkReq),
    .clk_ack(rdi_lpClkAck), .lp_state_req(rdi_lpStateReq),
    .lp_linkerror(rdi_lpLinkError), .lp_offer(rdi_lpIrdy && rdi_lpValid),
    .link_error_min(24'(PHY_ERROR_MIN)));
  rdi_state_request_props #(
    .ADAPTER_IS_DUT(1'b1), .ONE_CLOCK(ONE_CLOCK)) u_rdi_request (
    .clk, .rst(dom_rst), .rdi_state(rdi_plStateSts), .req(rdi_lpStateReq),
    .linkerror(rdi_lpLinkError));

  // Outside Active the PHY has dropped the transfer. The Adapter can't control
  // whether the Protocol Layer keeps its data stable.
  adapter_to_rdi_tx_props #(
    .ADAPTER_IS_DUT(1'b1), .DATA_IS_HELD(1'b0), .W(8 * N_BYTES)
  ) u_rdi_tx (
    .clk(tx_clk), .rst(tx_rst), .lp_irdy(rdi_lpIrdy),
    .lp_valid(rdi_lpValid), .lp_data(rdi_lpData), .pl_trdy(rdi_plTrdy),
    .clear(!rdi_active));

  // Adapter gates no clocks, so its request stays high once it has risen
  req_ack_handshake_props #(
    .REQUESTER_IS_DUT(1'b1), .ACK_DELAY_CYCLES(1), .REQ_MAY_BE_TIED(1'b1))
    u_rdi_wake (.clk, .rst(dom_rst), .req(rdi_lpWakeReq),
                .ack(rdi_plWakeAck));

  // Physical Layer of this design never gates `lclk`, so it only returns
  // the wake request as an acknowledge. Its rdi_controller target proves the
  // same line.
  localparam int WAKE_ACK_MAX = 3;

  assume_d2d_adapter_wake_bound: assume property (
      rdi_lpWakeReq |-> ##[0:WAKE_ACK_MAX] rdi_plWakeAck
  );

  // Props above omit what a request that never falls can't violate. The
  // Physical Layer and the Protocol Layer still depend on it. The request is
  // low out of reset, and it doesn't rise while the old acknowledge is high.
  assert_d2d_adapter_wake_req_reset: assert property (@(posedge clk) disable iff (1'b0)
    u_rdi_wake.in_reset && !dom_rst |-> !rdi_lpWakeReq);

  assert_d2d_adapter_wake_req_after_ack: assert property (
      @(posedge clk) disable iff (dom_rst || u_rdi_wake.in_reset)
      !rdi_lpWakeReq && rdi_plWakeAck |=> !rdi_lpWakeReq
  );

  assert_d2d_adapter_clk_req_after_ack: assert property (
      @(posedge clk) disable iff (dom_rst || u_fdi_clock.u_handshake.in_reset)
      !fdi_plClkReq && fdi_lpClkAck |=> !fdi_plClkReq
  );

  // Physical Layer that gates no clocks may tie its request to 1
  req_ack_handshake_props #(
    .REQUESTER_IS_DUT(1'b0), .ACK_DELAY_CYCLES(1), .REQ_MAY_BE_TIED(1'b1))
    u_rdi_clock (.clk, .rst(dom_rst), .req(rdi_plClkReq),
                 .ack(rdi_lpClkAck));

  // Link can't be stopped, so with a late acknowledge the Physical Layer
  // would lose sideband messages. It depends on this limit.
  localparam int CLK_ACK_MAX = 2;

  assert_d2d_adapter_clk_ack_up: assert property (
      rdi_plClkReq |-> ##[0:CLK_ACK_MAX] rdi_lpClkAck
  );

  assert_d2d_adapter_clk_ack_down: assert property (
      !rdi_plClkReq |-> ##[0:CLK_ACK_MAX] !rdi_lpClkAck
  );

  rdi_reset_props #(
    .ADAPTER_IS_DUT(1'b1), .W(8 * N_BYTES), .NC(NC), .ONE_CLOCK(ONE_CLOCK),
    .CLOCK_MAY_BE_TIED(1'b1)
  ) u_rdi_reset (
    .clk, .rst(dom_rst), .tx_clk, .tx_rst, .rx_clk, .rx_rst,
    .lp_irdy(rdi_lpIrdy), .lp_valid(rdi_lpValid), .lp_data(rdi_lpData),
    .lp_state_req(rdi_lpStateReq), .lp_linkerror(rdi_lpLinkError),
    .lp_stallack(rdi_lpStallAck), .lp_clk_ack(rdi_lpClkAck),
    .lp_wake_req(rdi_lpWakeReq), .lp_cfg_vld(rdi_lpCfgVld),
    .lp_cfg(rdi_lpCfg), .lp_cfg_crd(rdi_lpCfgCrd), .pl_trdy(rdi_plTrdy),
    .pl_valid(rdi_plValid), .pl_data(rdi_plData), .pl_error(rdi_plError),
    .pl_state_sts(rdi_plStateSts), .pl_inband_pres(rdi_plInbandPres),
    .pl_cerror(rdi_plCError), .pl_nferror(rdi_plNfError),
    .pl_trainerror(rdi_plTrainError),
    .pl_phyinrecenter(rdi_plPhyInRecenter), .pl_stallreq(rdi_plStallReq),
    .pl_speedmode(rdi_plSpeedmode), .pl_max_speedmode(rdi_plMaxSpeedmode),
    .pl_lnk_cfg(rdi_plLnkCfg), .pl_clk_req(rdi_plClkReq),
    .pl_wake_ack(rdi_plWakeAck), .pl_cfg_vld(rdi_plCfgVld),
    .pl_cfg(rdi_plCfg), .pl_cfg_crd(rdi_plCfgCrd));

  /////////
  // FDI //
  /////////
  // The Protocol Layer of another vendor can request a power state, which the
  // Adapter refuses
  fdi_state_props #(
    .PROTOCOL_IS_DUT(1'b0), .NO_POWER_REQUEST(1'b0),
    .MIN_LINKERROR_CYCLES(LINK_ERROR_MIN)
  ) u_fdi_state (
    .clk, .rst(dom_rst), .lp_state_req(fdi_lpStateReq),
    .lp_linkerror(fdi_lpLinkError), .pl_state_sts(fdi_plStateSts),
    .pl_inband_pres(fdi_plInbandPres));
  fdi_stall_props #(
    .PROTOCOL_IS_DUT(1'b0), .ONE_CLOCK(ONE_CLOCK), .MAX_STOP_CYCLES(0)
  ) u_fdi_stall (
    .clk, .rst(dom_rst), .tx_clk, .tx_rst, .pl_state_sts(fdi_plStateSts),
    .pl_stallreq(fdi_plStallReq), .lp_stallack(fdi_lpStallAck),
    .lp_irdy(fdi_lpIrdy), .lp_valid(fdi_lpValid), .pl_trdy(fdi_plTrdy));
  fdi_transfer_props #(
    .PROTOCOL_IS_DUT(1'b0), .N_BYTES(N_BYTES), .ONE_CLOCK(ONE_CLOCK)
  ) u_fdi_transfer (
    .ctrl_clk(clk), .ctrl_rst(dom_rst),
    .clk(tx_clk), .rst(tx_rst), .pl_state_sts(fdi_plStateSts),
    .pl_stallreq(fdi_plStallReq), .lp_stallack(fdi_lpStallAck),
    .lp_irdy(fdi_lpIrdy), .lp_valid(fdi_lpValid), .lp_data(fdi_lpData),
    .lp_stream(fdi_lpStream), .pl_trdy(fdi_plTrdy));
  fdi_receive_props #(
    .PROTOCOL_IS_DUT(1'b0), .N_BYTES(N_BYTES), .ONE_CLOCK(ONE_CLOCK))
    u_fdi_receive (
    .clk, .rst(dom_rst), .rx_clk, .rx_rst, .pl_state_sts(fdi_plStateSts),
    .pl_rx_active_req(fdi_plRxActiveReq),
    .lp_rx_active_sts(fdi_lpRxActiveSts), .pl_valid(fdi_plValid),
    .pl_data(fdi_plData), .pl_stream(fdi_plStream), .pl_error(fdi_plError));
  fdi_link_info_props #(.PROTOCOL_IS_DUT(1'b0), .ONE_CLOCK(ONE_CLOCK))
    u_fdi_info (
    .clk, .rst(dom_rst), .pl_state_sts(fdi_plStateSts),
    .pl_inband_pres(fdi_plInbandPres), .pl_protocol_vld(fdi_plProtocolVld),
    .pl_protocol(fdi_plProtocol),
    .pl_protocol_flitfmt(fdi_plProtocolFlitFmt), .pl_cerror(fdi_plCError),
    .pl_nferror(fdi_plNfError), .pl_trainerror(fdi_plTrainError),
    .pl_phyinl1(fdi_plPhyInL1), .pl_phyinl2(fdi_plPhyInL2),
    .pl_phyinrecenter(fdi_plPhyInRecenter), .pl_speedmode(fdi_plSpeedmode),
    .pl_max_speedmode(fdi_plMaxSpeedmode), .pl_lnk_cfg(fdi_plLnkCfg));

  // Handshake props don't check the level out of reset, as the request may
  // be tied. This rule checks it.
  assert_d2d_adapter_clk_req_reset: assert property (disable iff (1'b0)
    rst_q && !dom_rst |-> !fdi_plClkReq);
  fdi_clock_request_props #(.PROTOCOL_IS_DUT(1'b0), .REQ_MAY_BE_TIED(1'b1))
    u_fdi_clock (
    .clk, .rst(dom_rst), .pl_clk_req(fdi_plClkReq),
    .lp_clk_ack(fdi_lpClkAck), .pl_state_sts(fdi_plStateSts),
    .pl_inband_pres(fdi_plInbandPres),
    .pl_phyinrecenter(fdi_plPhyInRecenter),
    .pl_rx_active_req(fdi_plRxActiveReq), .pl_cerror(fdi_plCError),
    .pl_nferror(fdi_plNfError), .pl_cfg_vld(fdi_plCfgVld),
    .pl_cfg_crd(fdi_plCfgCrd));
  fdi_wake_request_props #(.PROTOCOL_IS_DUT(1'b0), .REQ_MAY_BE_TIED(1'b1))
    u_fdi_wake (
    .clk, .rst(dom_rst), .lp_wake_req(fdi_lpWakeReq),
    .pl_wake_ack(fdi_plWakeAck), .pl_state_sts(fdi_plStateSts),
    .lp_state_req(fdi_lpStateReq), .lp_linkerror(fdi_lpLinkError),
    .lp_cfg_vld(fdi_lpCfgVld), .lp_cfg_crd(fdi_lpCfgCrd));
  fdi_config_props #(
    .PROTOCOL_IS_DUT(1'b0), .NC(NC), .CREDITS(CREDITS)
  ) u_fdi_config (
    .clk, .rst(dom_rst), .lp_cfg_vld(fdi_lpCfgVld), .lp_cfg(fdi_lpCfg),
    .lp_cfg_crd(fdi_lpCfgCrd), .pl_cfg_vld(fdi_plCfgVld),
    .pl_cfg(fdi_plCfg), .pl_cfg_crd(fdi_plCfgCrd), .tracked_tag,
    .completer_is_live(regs_play_along));

  // Register block has the same reset, and its errors reach the Adapter
  // without a flop
  assume_d2d_adapter_regs_reset: assume property (disable iff (1'b0)
    $past(dom_rst) |-> !regs_internalCorrError &&
      !regs_internalNonFatalError && !regs_internalFatalError &&
      !regs_linkDownError);

  //////////////
  // Sideband //
  //////////////
  logic tx_start, tx_open, tx_done, tx_parity_error;
  packet_t tx_packet;
  sideband_packet_decoder u_tx (
    .clk, .rst(dom_rst), .cfg_vld(rdi_lpCfgVld), .cfg(rdi_lpCfg),
    .packet_start(tx_start), .packet_open(tx_open), .header_done(),
    .packet_done(tx_done), .packet(tx_packet),
    .parity_error(tx_parity_error));
  logic tx_no_credit;
  logic [$clog2(CREDITS + 1)-1:0] tx_credits_out;

  // Physical Layer returns a credit as the packet is sent to the remote.
  // This can take longer while the Adapter sends more packets, and no return is
  // certain while RDI enters LinkError repeatedly.
  logic was_linkerror;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) was_linkerror <= 1'b0;
    else was_linkerror <= rdi_plStateSts == STS_LINKERROR;
  end
  wire linkerror_starts = rdi_plStateSts == STS_LINKERROR && !was_linkerror;
  config_port_props #(.SENDER_IS_DUT(1'b1), .CREDITS(CREDITS)) u_tx_port (
    // Remote may keep a credit for as long as others are left. Its queues
    // return one for certain only once the Adapter has none left.
    .credit_excused(1'b1), .last_credit_excused(linkerror_starts),
    .clk, .rst(dom_rst), .cfg_vld(rdi_lpCfgVld), .packet_start(tx_start),
    .packet_open(tx_open), .start_opcode(rdi_lpCfg[4:0]),
    .cfg_crd(rdi_plCfgCrd),
    .sender_clocks(rdi_lpWakeReq && rdi_plWakeAck),
    .receiver_clocks(rdi_plClkReq && rdi_lpClkAck),
    .no_credit(tx_no_credit), .credits_out(tx_credits_out));

  // Credit hasn't returned yet as RDI enters LinkError. The sideband sends a
  // packet and returns a credit again in the next Link.
  logic owed_in_linkerror, up_after_owed;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      {owed_in_linkerror, up_after_owed} <= '0;
    end else begin
      owed_in_linkerror <= owed_in_linkerror ||
        linkerror_starts && tx_credits_out != '0;
      up_after_owed <= up_after_owed ||
        owed_in_linkerror && rdi_plStateSts == STS_ACTIVE;
    end
  end

  cover_d2d_adapter_credit_pending_in_linkerror: cover property (
      @(posedge clk) disable iff (dom_rst) owed_in_linkerror
  );

  cover_d2d_adapter_credit_after_linkerror: cover property (
      @(posedge clk) disable iff (dom_rst)
      up_after_owed && tx_start ##[1:$] rdi_plCfgCrd
  );

  logic rx_start, rx_open, rx_header_done, rx_done, rx_parity_error;
  packet_t rx_packet;
  sideband_packet_decoder #(.BAD_HEADER_ENDS_PACKET(1'b1)) u_rx (
    .clk, .rst(dom_rst), .cfg_vld(rdi_plCfgVld), .cfg(rdi_plCfg),
    .packet_start(rx_start), .packet_open(rx_open),
    .header_done(rx_header_done), .packet_done(rx_done), .packet(rx_packet),
    .parity_error(rx_parity_error));
  logic [$clog2(CREDITS + 1)-1:0] rx_credits_out;
  config_port_props #(.SENDER_IS_DUT(1'b0), .CREDITS(CREDITS)) u_rx_port (
    .clk, .rst(dom_rst), .cfg_vld(rdi_plCfgVld), .packet_start(rx_start),
    .packet_open(rx_open), .start_opcode(rdi_plCfg[4:0]),
    .cfg_crd(rdi_lpCfgCrd),
    .sender_clocks(rdi_plClkReq && rdi_lpClkAck),
    .receiver_clocks(rdi_lpWakeReq && rdi_plWakeAck), .no_credit(),
    .credits_out(rx_credits_out));
  remote_messages_props u_remote (
    .clk, .rst(dom_rst), .link_down(rdi_is_down),
    .in_linkerror(rdi_plStateSts == STS_LINKERROR),
    .in_retrain(rdi_plStateSts == STS_RETRAIN),
    .inband_pres(rdi_plInbandPres), .link_there,
    .in_reset(rdi_plStateSts == STS_RESET), .valid_ui(rdi_plCfgVld),
    .header_done(rx_header_done), .rx_done, .rx_packet,
    .tx_start, .tx_open, .tx_done, .tx_packet,
    .tx_held_up(tx_no_credit || !(rdi_lpWakeReq && rdi_plWakeAck)));

  // Only a good packet can have an effect. A message also needs the Adapter of
  // this die as its destination and a valid source.
  wire rx_whole = rx_done && !rx_parity_error;
  wire rx_astray = rx_whole && is_message(opcode(rx_packet)) &&
    (dstid(rx_packet) != ID_REMOTE_ADAPTER ||
     !is_link_source(srcid(rx_packet)));

  // Message to this Adapter that no table defines for an Adapter has no
  // effect either
  wire rx_undefined = rx_whole && is_message(opcode(rx_packet)) &&
    !rx_astray && !is_adapter_message(rx_packet);
  wire rx_good = rx_whole && !rx_astray && !rx_undefined;

  // Message without a valid destination or source is dropped and reported to
  // software. The time limit is a choice of this checker, for the path from the
  // pins through the queue.
  localparam int ROUTED_WITHIN = 8;

  assert_d2d_adapter_astray_reported: assert property (
      @(posedge clk) disable iff (dom_rst)
      rx_astray |-> ##[1:ROUTED_WITHIN] regs_sideband_invalidRoute
  );
  logic [ROUTED_WITHIN:1] astray_ago;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) astray_ago <= '0;
    else astray_ago <= {astray_ago[ROUTED_WITHIN-1:1], rx_astray};
  end

  assert_d2d_adapter_astray_cause: assert property (
      @(posedge clk) disable iff (dom_rst)
      regs_sideband_invalidRoute |->
        astray_ago != '0 || undefined_ago != '0 || odd_ago != '0
  );

  // Undefined message takes the Link down as well. A message that is defined
  // but unused by this Adapter is dropped, as is any Vendor Defined Message.
  logic [ROUTED_WITHIN:1] undefined_ago;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) undefined_ago <= '0;
    else undefined_ago <= {undefined_ago[ROUTED_WITHIN-1:1], rx_undefined};
  end

  // Reserved opcode doesn't define the length of its packet, so no data after
  // it can be trusted. The same applies to the opcodes of features that are
  // never negotiated. Only the header of such a packet counts, whatever
  // follows.
  wire rx_odd = rx_done && control_parity_good(rx_packet) &&
    !is_known_opcode(opcode(rx_packet));
  logic [ROUTED_WITHIN:1] odd_ago;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      odd_ago <= '0;
    end else begin
      odd_ago <= {odd_ago[ROUTED_WITHIN-1:1],
        rx_odd || u_fdi_config.req_opcode_unknown};
    end
  end

  // With a wrong control parity it counts only as a packet with a parity error,
  // and is reported as one
  wire rx_odd_bad = rx_done && !control_parity_good(rx_packet) &&
    !is_known_opcode(opcode(rx_packet));
  localparam int ERROR_WITHIN = 10;

  assert_d2d_adapter_odd_bad_linkerror: assert property (
      @(posedge clk) disable iff (rst_checks)
      rx_odd_bad |-> ##[1:ERROR_WITHIN]
        rdi_lpLinkError || rdi_plStateSts == STS_LINKERROR
  );

  cover_d2d_adapter_odd_bad: cover property (
      @(posedge clk) disable iff (rst_checks)
      rdi_active && rx_odd_bad ##[1:$] rdi_plStateSts == STS_LINKERROR
  );

  // Any damaged header takes the Link down, whatever words follow. The position
  // of a header is certain only after a gap or after good packets. The rule
  // therefore holds for any assumed length of a damaged packet, and prove.tcl
  // leaves that length undriven.
  logic rx_place_unsure;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      rx_place_unsure <= 1'b0;
    end else begin
      rx_place_unsure <=
        rdi_plCfgVld && (rx_place_unsure || u_rx.bad_header);
    end
  end
  wire rx_damaged = u_rx.bad_header && !rx_place_unsure;

  assert_d2d_adapter_damaged_linkerror: assert property (
      @(posedge clk) disable iff (rst_checks)
      rx_damaged |-> ##[1:ERROR_WITHIN]
        rdi_lpLinkError || rdi_plStateSts == STS_LINKERROR
  );

  cover_d2d_adapter_damaged_more_follows: cover property (
      @(posedge clk) disable iff (rst_checks)
      rdi_active && rx_damaged ##1 rdi_plCfgVld [*4]
  );

  assert_d2d_adapter_odd_linkerror: assert property (
      @(posedge clk) disable iff (rst_checks)
      rx_odd |-> ##[1:ERROR_WITHIN]
        rdi_lpLinkError || rdi_plStateSts == STS_LINKERROR
  );

  assert_d2d_adapter_fdi_odd_linkerror: assert property (
      @(posedge clk) disable iff (rst_checks)
      u_fdi_config.req_opcode_unknown |-> ##[1:ERROR_WITHIN]
        rdi_lpLinkError || rdi_plStateSts == STS_LINKERROR
  );

  // Its credit is returned like any other. If no other credit is outstanding,
  // the returned one is its own.
  localparam int ODD_CREDIT_WITHIN = 16;

  assert_d2d_adapter_odd_credit: assert property (
      @(posedge clk) disable iff (dom_rst)
      rx_odd && rx_credits_out == 1'b1 && !rdi_lpCfgCrd |->
        ##[1:ODD_CREDIT_WITHIN] rdi_lpCfgCrd
  );

  // Credit is returned only once. After the header no more credits are
  // returned than were outstanding then, until the remote uses another.
  localparam int OWED_WIDTH = $clog2(CREDITS + 1);
  logic [OWED_WIDTH-1:0] rx_owed, odd_owed;
  logic odd_counts;
  wire rx_spends = rx_start && !is_completion(opcode_t'(rdi_plCfg[4:0]));
  wire [OWED_WIDTH-1:0] rx_owed_now = rx_owed - OWED_WIDTH'(rdi_lpCfgCrd);
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      {rx_owed, odd_owed, odd_counts} <= '0;
    end else begin
      rx_owed <= rx_owed_now + OWED_WIDTH'(rx_spends);
      odd_counts <= rx_odd || odd_counts && !rx_spends;
      odd_owed <= rx_odd ? rx_owed_now : odd_owed - OWED_WIDTH'(rdi_lpCfgCrd);
    end
  end

  assert_d2d_adapter_odd_credit_once: assert property (
      @(posedge clk) disable iff (dom_rst)
      odd_counts && rdi_lpCfgCrd |-> odd_owed != '0
  );

  cover_d2d_adapter_odd_credit_back: cover property (
      @(posedge clk) disable iff (dom_rst)
      odd_counts && rdi_lpCfgCrd && odd_owed == OWED_WIDTH'(1)
  );
  for (genvar i = 0; i < UNUSED_OPS; i++) begin : g_unused
    wire comes = rdi_active && rx_odd && opcode(rx_packet) == OP_UNUSED[i];

    cover_d2d_adapter_unused_op_linkerror: cover property (
        @(posedge clk) disable iff (rst_checks)
        comes ##[1:ERROR_WITHIN] rdi_lpLinkError
    );
  end

  assert_d2d_adapter_undefined_linkerror: assert property (
      @(posedge clk) disable iff (rst_checks)
      rx_undefined |-> ##[1:ERROR_WITHIN]
        rdi_lpLinkError || rdi_plStateSts == STS_LINKERROR
  );

  assert_d2d_adapter_astray_linkerror: assert property (
      @(posedge clk) disable iff (rst_checks)
      rx_astray |-> ##[1:ERROR_WITHIN]
        rdi_lpLinkError || rdi_plStateSts == STS_LINKERROR
  );

  cover_d2d_adapter_undefined_rx_causes_linkerror: cover property (
      @(posedge clk) disable iff (rst_checks)
      rdi_active && rx_undefined ##[1:$] rdi_plStateSts == STS_LINKERROR
  );

  // Request for LinkReset or Disabled without a valid source. The rules on
  // responses and down states don't count it, so they detect any effect of it.
  wire rx_nobody = rx_astray && dstid(rx_packet) == ID_REMOTE_ADAPTER;

  cover_d2d_adapter_nobody_requests: cover property (
      @(posedge clk) disable iff (rst_checks)
      rdi_active && rx_nobody && opcode(rx_packet) == OP_MESSAGE &&
        msgcode(rx_packet) == CODE_ADAPTER0_REQ &&
        msgsubcode(rx_packet) inside {SUB_LINKRESET, SUB_DISABLE}
  );

  // Message codes are defined, and only the MsgInfo field isn't
  cover_d2d_adapter_undefined_info: cover property (
      @(posedge clk) disable iff (rst_checks)
      rdi_active && rx_undefined && opcode(rx_packet) == OP_MESSAGE &&
        msgcode(rx_packet) == CODE_ADAPTER0_REQ &&
        msgsubcode(rx_packet) == SUB_ACTIVE
  );

  // Completion for a request of the remote is sent to its Adapter
  assert_d2d_adapter_answer_ids: assert property (
      @(posedge clk) disable iff (dom_rst)
      tx_done && is_completion(opcode(tx_packet)) |->
        srcid(tx_packet) == ID_ADAPTER && dstid(tx_packet) == ID_REMOTE_ADAPTER
  );
  wire rx_unused = rx_whole && is_message(opcode(rx_packet)) &&
    !rx_astray && is_adapter_message(rx_packet) &&
    (msgcode(rx_packet) inside {CODE_VENDOR, CODE_ADAPTER1_REQ,
                                CODE_ADAPTER1_RSP} ||
     opcode(rx_packet) == OP_MESSAGE_64 &&
       (msgcode(rx_packet) == CODE_FIN_CAP ||
        msgsubcode(rx_packet) != SUB_CAP_ADAPTER));

  cover_d2d_adapter_unused_dropped: cover property (
      @(posedge clk) disable iff (rst_checks)
      rdi_active && rx_unused ##1 (rdi_active && !rdi_lpLinkError) [*20]
  );

  // Between two Links a PHY stays in its RESET state for 4 ms with
  // `pl_inband_pres` low. It accepts and drops there what the Adapter still had
  // for the old Link. RDI itself can be in Reset for a short time only. A cycle
  // in which `lp_cfg` can't advance doesn't count.
  localparam int RESET_MIN = 40, RESET_WIDTH = $clog2(RESET_MIN + 1);
  logic rdi_in_reset_q;
  logic [RESET_WIDTH-1:0] reset_cycles;
  wire rdi_in_reset = rdi_plStateSts == STS_RESET;
  wire rdi_up = rdi_active || rdi_plStateSts == STS_RETRAIN;
  wire tx_held_up = tx_no_credit || rdi_lpWakeReq && !rdi_plWakeAck;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      rdi_in_reset_q <= 1'b1;
      reset_cycles <= RESET_WIDTH'(RESET_MIN);
    end else begin
      rdi_in_reset_q <= rdi_in_reset;
      if (rdi_up || rdi_plStateSts == STS_LINKERROR) reset_cycles <= '0;
      else if (!rdi_plInbandPres && !tx_no_credit &&
               reset_cycles != RESET_WIDTH'(RESET_MIN)) begin
        reset_cycles <= reset_cycles + 1'b1;
      end
    end
  end

  assume_d2d_adapter_phy_reset_lasts: assume property (
      rdi_active && rdi_in_reset_q |-> reset_cycles == RESET_WIDTH'(RESET_MIN)
  );

  // PHY also returns every credit once the Adapter sends nothing more
  // there. The Adapter sends nothing after this many clocks in which a packet
  // could be sent, until the next training. A request of the remote in between
  // has no response.
  assume_d2d_adapter_rdi_reset_credits: assume property (
      rdi_active && rdi_in_reset_q |-> tx_credits_out == '0
  );
  localparam int QUIET_AFTER = 64, QUIET_WIDTH = $clog2(QUIET_AFTER + 1);
  logic [QUIET_WIDTH-1:0] no_link_for;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) no_link_for <= '0;
    else if (link_there) no_link_for <= '0;
    else if (!tx_no_credit && no_link_for != QUIET_WIDTH'(QUIET_AFTER)) begin
      no_link_for <= no_link_for + 1'b1;
    end
  end

  assert_d2d_adapter_quiet_without_link: assert property (
      @(posedge clk) disable iff (dom_rst)
      no_link_for == QUIET_WIDTH'(QUIET_AFTER) && !link_there |-> !tx_start
  );

  // Completion needs no credit and "must always sink", so a missing credit
  // can't delay it. Every cycle without a Link therefore counts here.
  localparam int LAST_ANSWER = 64, LAST_WIDTH = $clog2(LAST_ANSWER + 1);
  logic [LAST_WIDTH-1:0] unlinked_for;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) unlinked_for <= '0;
    else if (link_there) unlinked_for <= '0;
    else if (unlinked_for != LAST_WIDTH'(LAST_ANSWER)) begin
      unlinked_for <= unlinked_for + 1'b1;
    end
  end
  wire completion_starts = tx_start && is_completion(rdi_lpCfg[4:0]);

  assert_d2d_adapter_no_late_answer: assert property (
      @(posedge clk) disable iff (dom_rst)
      unlinked_for == LAST_WIDTH'(LAST_ANSWER) && !link_there |->
        !completion_starts
  );

  cover_d2d_adapter_answer_without_credit: cover property (
      @(posedge clk) disable iff (dom_rst)
      !link_there && tx_no_credit && completion_starts
  );

  // Register requests between the dies. The remote may send them as soon as the
  // sideband is up, so new requests start with the training. Earlier ones
  // belong to the old Link.
  //
  // Each packet in flight to the mailbox can bring four credits, and messages,
  // completions and requests have a queue each
  logic our_credit_left;
  request_credits_props #(.SENDER_IS_DUT(1'b1), .MOST(4 * 4 * CREDITS))
    u_our_requests (
    .clk, .rst(dom_rst), .fresh(rdi_active && rdi_in_reset_q),
    .early(!rdi_up && link_there), .sent(tx_done),
    .sent_packet(tx_packet), .got(rx_good), .got_packet(rx_packet),
    .credit_left(our_credit_left));
  logic link_there_q;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) link_there_q <= 1'b0;
    else link_there_q <= link_there;
  end
  wire link_starts = link_there && !link_there_q;
  wire link_ends = !link_there || rdi_plStateSts == STS_LINKERROR;
  request_credits_props #(.SENDER_IS_DUT(1'b0), .MOST(CREDITS))
    u_their_requests (
    .clk, .rst(dom_rst), .fresh(link_starts), .early(1'b0), .sent(rx_whole),
    .sent_packet(rx_packet), .got(tx_done && dstid(tx_packet)[2]),
    .got_packet(tx_packet), .credit_left());

  // "Every state except RESET, Active, L1/L2, and TRAINERROR ... has a
  // residency timeout of 8 ms", after which the PHY is back in RESET. A
  // training therefore ends, successfully or not, and this assumes neither the
  // time nor the result.
  assume_d2d_adapter_training_ends: assume property (
      rdi_plPhyInRecenter |-> s_eventually !rdi_plPhyInRecenter
  );

  // LINKINIT is one of those states, in which a trained Link waits for RDI to
  // turn Active. A "Stall" of the remote restarts its time, but only as the
  // answer to a local request. The training therefore ends if the Adapter
  // doesn't request Active. The timeout has to be on, as a register value of 0
  // disables it, which the spec doesn't have.
  wire waits_unasked = rdi_plStateSts == STS_RESET && rdi_plInbandPres &&
    rdi_lpStateReq != spec_fdi_pkg::REQ_ACTIVE;

  assume_d2d_adapter_linkinit_ends: assume property (
      waits_unasked |-> s_eventually !waits_unasked
  );

  // Requirement for the PHY. A request of the old Link can still leave its
  // queue in RESET, but not just before the training starts. The sideband
  // channel of this PHY proves it as
  // assert_sideband_channel_no_request_delivered_at_reset_end, with the same
  // number.
  localparam int REQUEST_GAP = 40, GAP_WIDTH = $clog2(REQUEST_GAP + 1);
  logic [GAP_WIDTH-1:0] quiet;
  logic rx_request_open;
  wire rx_request_word = rx_start ? is_register_request(rdi_plCfg[4:0]) :
    rx_open && rx_request_open;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) rx_request_open <= 1'b0;
    else if (rx_start) rx_request_open <= rx_request_word;
  end
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) quiet <= GAP_WIDTH'(REQUEST_GAP);
    else if (rx_request_word || link_there) quiet <= '0;
    else if (quiet != GAP_WIDTH'(REQUEST_GAP)) quiet <= quiet + 1'b1;
  end

  assume_d2d_adapter_stale_requests_over: assume property (
      link_starts |-> quiet == GAP_WIDTH'(REQUEST_GAP)
  );
  remote_requests_props u_remote_requests (
    .clk, .rst(dom_rst), .link_starts, .link_ends, .rdi_in_reset,
    .rdi_inband_pres(rdi_plInbandPres), .rx_good,
    .rx_packet, .tx_start, .stops(regs_linkReset), .tx_done, .tx_packet,
    .tx_asleep(rdi_lpWakeReq && !rdi_plWakeAck), .tx_no_credit,
    .regs_req_valid(regs_sidebandRegTarget_req_valid),
    .regs_req_ready(regs_sidebandRegTarget_req_ready),
    .regs_resp_valid(regs_sidebandRegTarget_resp_valid),
    .regs_resp_ready(regs_sidebandRegTarget_resp_ready),
    .regs_play_along, .tracked_tag);

  // Requests to the registers, from the remote while a Link is present, and
  // from the Protocol Layer in any state. The requests of the Protocol Layer
  // never leave the die.
  wire regs_takes = regs_sidebandRegTarget_req_valid &&
    regs_sidebandRegTarget_req_ready;
  wire regs_answers = regs_sidebandRegTarget_resp_valid &&
    regs_sidebandRegTarget_resp_ready;
  wire remote_asks = rx_good && is_register_request(opcode(rx_packet));
  logic remote_waits;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) remote_waits <= 1'b0;
    else remote_waits <= link_starts || remote_waits && !link_ends;
  end
  register_access_props #(.IS_REQUESTER(spec_fdi_pkg::ID_PROTOCOL))
    u_fdi_registers (
    .clk, .rst(dom_rst), .req_last(u_fdi_config.req_is_good),
    .req_header(u_fdi_config.req_header), .req_data(u_fdi_config.req_data),
    .cpl_last(u_fdi_config.completion_last), .cpl_header(u_fdi_config.completion_header),
    .cpl_data(u_fdi_config.completion_data), .other_port_asks(remote_asks),
    .other_port_enables(byte_enables(rx_packet)), .nobody_waits(1'b0),
    .regs_req(regs_takes), .regs_write(regs_sidebandRegTarget_req_bits_write),
    .regs_is_64(regs_sidebandRegTarget_req_bits_is64),
    .regs_offset(regs_sidebandRegTarget_req_bits_logicalOffset),
    .regs_enables(regs_sidebandRegTarget_req_bits_be),
    .regs_wdata(regs_sidebandRegTarget_req_bits_wdata),
    .regs_resp(regs_answers),
    .regs_rdata(regs_sidebandRegTarget_resp_bits_rdata),
    .regs_unsupported(regs_sidebandRegTarget_resp_bits_unsupported),
    .regs_error(regs_sidebandRegTarget_resp_bits_internalError),
    .regs_play_along, .tracked_tag, .watched_enables, .alike_inside);
  register_access_props #(.IS_REQUESTER(spec_fdi_pkg::ID_ADAPTER))
    u_remote_registers (
    .clk, .rst(dom_rst), .req_last(remote_asks),
    .req_header(rx_packet[63:0]), .req_data(data(rx_packet)),
    .cpl_last(tx_done && is_completion(opcode(tx_packet))),
    .cpl_header(tx_packet[63:0]), .cpl_data(data(tx_packet)),
    .other_port_asks(u_fdi_config.req_is_good),
    .other_port_enables(u_fdi_config.req_header.be),
    .nobody_waits(!remote_waits || link_ends),
    .regs_req(regs_takes), .regs_write(regs_sidebandRegTarget_req_bits_write),
    .regs_is_64(regs_sidebandRegTarget_req_bits_is64),
    .regs_offset(regs_sidebandRegTarget_req_bits_logicalOffset),
    .regs_enables(regs_sidebandRegTarget_req_bits_be),
    .regs_wdata(regs_sidebandRegTarget_req_bits_wdata),
    .regs_resp(regs_answers),
    .regs_rdata(regs_sidebandRegTarget_resp_bits_rdata),
    .regs_unsupported(regs_sidebandRegTarget_resp_bits_unsupported),
    .regs_error(regs_sidebandRegTarget_resp_bits_internalError),
    .regs_play_along, .tracked_tag, .watched_enables, .alike_inside);

  // Access of either side continues while software holds its link reset
  cover_d2d_adapter_fdi_access_in_reset: cover property (
      @(posedge clk) disable iff (dom_rst)
      regs_linkReset throughout (u_fdi_config.req_is_good ##[1:$] regs_takes ##[1:$]
        regs_answers ##[1:$] u_fdi_config.completion_last)
  );

  cover_d2d_adapter_remote_access_in_reset: cover property (
      @(posedge clk) disable iff (dom_rst)
      regs_linkReset throughout (remote_asks ##[1:$] regs_takes ##[1:$]
        regs_answers ##[1:$] tx_done && is_completion(opcode(tx_packet)))
  );
  request_stop_props #(.ADAPTER_IS_DUT(1'b1)) u_request_stop (
    .clk, .rst(dom_rst), .rdi_sts(rdi_plStateSts),
    .request_starts(tx_start &&
      (is_request(rdi_lpCfg[4:0]) || is_dms(rdi_lpCfg[4:0]))));
  reset_credits_props #(.ADAPTER_IS_DUT(1'b1), .CREDITS(CREDITS))
    u_reset_credits (
    .clk, .rst(dom_rst), .no_link(!rdi_up && !link_there),
    .packet_starts(rx_start && !is_completion(rdi_plCfg[4:0])),
    .request_starts(rx_start && is_register_request(rdi_plCfg[4:0])),
    .credit_return(rdi_lpCfgCrd), .restart_count(credits_anew));

  // RDI doesn't have to be in Reset for a credit to be returned
  cover_d2d_adapter_credit_in_linkerror: cover property (
      u_reset_credits.link_down_with_pending_request && rdi_lpCfgCrd &&
        rdi_plStateSts == STS_LINKERROR
  );

  cover_d2d_adapter_credit_in_linkreset: cover property (
      u_reset_credits.link_down_with_pending_request && rdi_lpCfgCrd &&
        rdi_plStateSts == STS_LINKRESET
  );

  cover_d2d_adapter_credit_in_disabled: cover property (
      u_reset_credits.link_down_with_pending_request && rdi_lpCfgCrd &&
        rdi_plStateSts == STS_DISABLED
  );

  // Two more rules that the sideband channel depends on
  logic [3:0] rdi_sts_q;
  logic rdi_pres_q;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) {rdi_sts_q, rdi_pres_q} <= '0;
    else {rdi_sts_q, rdi_pres_q} <= {rdi_plStateSts, rdi_plInbandPres};
  end
  message_pause_props #(.ADAPTER_IS_DUT(1'b1)) u_message_pause (
    .clk, .rst(dom_rst),
    .message_starts(tx_start && is_message(rdi_lpCfg[4:0])),
    .message_comes(rx_good && is_message(opcode(rx_packet))),
    .link_changes(
      {rdi_sts_q, rdi_pres_q} != {rdi_plStateSts, rdi_plInbandPres}));
  old_requests_props #(.ADAPTER_IS_DUT(1'b1)) u_old_requests (
    .clk, .rst(dom_rst), .link_there,
    .request_comes(remote_asks),
    .completion_starts);

  // Proofs of the PHY depend on four rules. The rules above for RDI contain
  // the stable offer and the codes of `lp_state_req`.
  //
  // One round of the Active handshake. Messages from before RDI last left
  // Active belong to an older round.
  wire tx_req_active = tx_done && is_msg(tx_packet, CODE_ADAPTER0_REQ,
                                         SUB_ACTIVE);
  wire tx_rsp_active = tx_done && is_msg(tx_packet, CODE_ADAPTER0_RSP,
                                         SUB_ACTIVE);
  wire rx_req_active = rx_good && is_msg(rx_packet, CODE_ADAPTER0_REQ,
    SUB_ACTIVE) && msginfo(rx_packet) != INFO_STALL && rdi_plInbandPres;
  wire rx_rsp_active = rx_good && is_msg(rx_packet, CODE_ADAPTER0_RSP,
    SUB_ACTIVE) && msginfo(rx_packet) != INFO_STALL;

  // Response without a local request, which only a faulty remote sends
  wire tx_request = tx_done && opcode(tx_packet) == OP_MESSAGE &&
    msgcode(tx_packet) == CODE_ADAPTER0_REQ;
  wire rx_response = rx_good && opcode(rx_packet) == OP_MESSAGE &&
    msgcode(rx_packet) == CODE_ADAPTER0_RSP &&
    msginfo(rx_packet) != INFO_STALL;
  logic our_request_open;
  logic [7:0] our_request_sub;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      our_request_open <= 1'b0;
      our_request_sub <= '0;
    end else begin
      our_request_open <= (rdi_active || rdi_plStateSts == STS_RETRAIN) &&
        (tx_request || our_request_open && !rx_response);
      if (tx_request) our_request_sub <= msgsubcode(tx_packet);
    end
  end
  wire unasked_response = rx_response &&
    !(our_request_open && msgsubcode(rx_packet) == our_request_sub);

  cover_d2d_adapter_unasked_response: cover property (unasked_response);

  // Local request is sent again each time RDI turns Active. The answer to a
  // request from before a Retrain arrives first, and doesn't count.
  logic round_req_sent, round_rsp_got;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) {round_req_sent, round_rsp_got} <= '0;
    else if (!rdi_active) begin
      {round_req_sent, round_rsp_got} <= '0;
    end else begin
      if (tx_req_active) round_req_sent <= 1'b1;
      if (rx_rsp_active && round_req_sent) round_rsp_got <= 1'b1;
    end
  end

  // Remote doesn't have to repeat its request. The request stays open until
  // it is answered, and both count until FDI has been in Active. The handshake
  // "must be performed for every entry to Active state", so the next one is due
  // after that. A response that started while FDI was still Active belongs to
  // the old handshake.
  logic their_request_open, round_req_got, round_rsp_sent;
  logic active_since_start, active_since_answer;
  wire answer_counts = rdi_active || !active_since_start && !fdi_active;
  wire answer_used = !rdi_active && round_rsp_sent &&
    (active_since_answer || fdi_active);
  wire their_link_ends = !rdi_plInbandPres || rdi_is_down;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      {active_since_start, active_since_answer} <= '0;
    end else begin
      active_since_start <= fdi_active || active_since_start && !tx_start;
      active_since_answer <= fdi_active ||
        (tx_rsp_active ? active_since_start : active_since_answer);
    end
  end
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) {their_request_open, round_req_got} <= '0;
    else if (rx_req_active) {their_request_open, round_req_got} <= '1;
    else if (their_link_ends) {their_request_open, round_req_got} <= '0;
    else if (tx_rsp_active && their_request_open) begin
      their_request_open <= 1'b0;
      round_req_got <= answer_counts;
    end else if (answer_used && !their_request_open) round_req_got <= 1'b0;
  end
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) round_rsp_sent <= 1'b0;
    else if (!rdi_up) round_rsp_sent <= 1'b0;
    else if (tx_rsp_active && round_req_got) round_rsp_sent <= answer_counts;
    else if (answer_used) round_rsp_sent <= 1'b0;
  end

  // Remote has a response, but an Active state of FDI has already used it
  logic answer_spent;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) answer_spent <= 1'b0;
    else if (!rdi_up) answer_spent <= 1'b0;
    else if (tx_rsp_active && round_req_got) answer_spent <= !answer_counts;
    else if (answer_used) answer_spent <= 1'b1;
  end
  wire round_crossed = round_rsp_sent && round_rsp_got;

  // Remote waits for the local response before its first word. A response
  // from before a Retrain is enough, as this side can't know whether the remote
  // has been in Active since. An error without a word can come before that, as
  // the PHY creates it.
  assume_d2d_adapter_remote_waits: assume property (
      @(posedge rx_clk) disable iff (rx_rst)
      rdi_plValid |-> round_rsp_sent || answer_spent
  );

  // After a Retrain the remote sends a new request if FDI has been in Active,
  // even if the remote itself hasn't been. The spec has no text for that second
  // case. The remote has answered the local request by then, so it can
  // determine this. The receiver of FDI is shut until the next handshake, so no
  // Adapter could accept its words.
  assume_d2d_adapter_remote_requests_anew: assume property (
      @(posedge rx_clk) disable iff (rx_rst) rdi_plValid |-> !answer_spent
  );

  cover_d2d_adapter_word_on_stale_answer: cover property (
      rdi_up && !tx_rsp_active throughout (round_rsp_sent && !rdi_active ##[1:$]
        rdi_active && rdi_plValid)
  );

  // Data is sent only between two Adapters in Active. If both agreed on a down
  // state before one had both messages of the other, that one was never in
  // Active. It sends no words until the whole handshake is done again.
  //
  // Messages from before the local RDI is up count for this Link.
  wire link_down = !(rdi_plStateSts inside {STS_ACTIVE, STS_RETRAIN}) &&
    !(rdi_plStateSts == STS_RESET && rdi_plInbandPres);
  wire rx_agrees = rx_response && !unasked_response &&
    msgsubcode(rx_packet) inside {SUB_LINKRESET, SUB_DISABLE};

  // Request of the remote for LinkReset or Disabled, which the local
  // response settles. Two flags record it. `their_down_stands` keeps it through
  // a Retrain, as only its response ends a request, and restricts the local
  // words.
  //
  // `their_down_open` drops it at a Retrain. It only serves the assumption
  // about the words of the remote, which must not require the remote to keep
  // the request that long. A response that started before the request arrived
  // belongs to an older one.
  wire rx_down_request = rx_good && opcode(rx_packet) == OP_MESSAGE &&
    msgcode(rx_packet) == CODE_ADAPTER0_REQ && !no_link &&
    msgsubcode(rx_packet) inside {SUB_LINKRESET, SUB_DISABLE};
  logic their_down_open, their_down_stands, their_down_at_start;
  logic [7:0] their_down_sub;
  wire tx_down_answer = tx_done && opcode(tx_packet) == OP_MESSAGE &&
    msgcode(tx_packet) == CODE_ADAPTER0_RSP &&
    msginfo(tx_packet) != INFO_STALL && their_down_at_start &&
    msgsubcode(tx_packet) == their_down_sub;
  wire tx_agrees = tx_down_answer && their_down_open;
  wire tx_settles = tx_down_answer && their_down_stands;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      {their_down_open, their_down_stands, their_down_at_start} <= '0;
      their_down_sub <= '0;
    end else begin
      their_down_open <= rx_down_request ||
        their_down_open && !tx_agrees && !round_ends && link_there;
      their_down_stands <= rx_down_request ||
        their_down_stands && !tx_settles && !rdi_is_down && !no_link;
      if (rx_down_request) their_down_at_start <= 1'b0;
      else if (tx_start) their_down_at_start <= their_down_stands;
      if (rx_down_request) their_down_sub <= msgsubcode(rx_packet);
    end
  end
  wire down_agreed = rx_agrees || tx_agrees;

  // The remote requests Disabled in LinkReset while its Link trains. FDI goes
  // on to Reset, and enters Disabled with the local response once the Link is
  // up.
  cover_d2d_adapter_remote_disabled_by_reset: cover property (
      (fdi_plStateSts == STS_LINKRESET && their_down_stands &&
        their_down_sub == SUB_DISABLE) [*4] ##1
      (((fdi_plStateSts == STS_RESET) [*1:$] ##1 fdi_plStateSts == STS_DISABLED)
        and (##[1:$] tx_settles))
  );

  // Active handshake and the agreement can finish in one clock. The Adapter
  // then has "sent and received" both Active responses and may show Active. An
  // Adapter that goes down "is permitted to transition through Active State,
  // and when it does, Active state exit conditions apply", so FDI has to stall
  // and continue from there. A response that arrives a clock later comes after
  // the agreement and no longer counts.
  //
  // For the remote the response doesn't count in that clock. A message needs at
  // least one clock between the dies. When the response of the remote reaches
  // these pins, the local Active response is still in flight, so for the remote
  // its own response came first.
  logic remote_may_be_active, we_may_be_active, both_at_once;
  active_crossing_model u_remote_crossing (
    .clk, .rst(dom_rst), .link_down, .asks(rx_req_active),
    .request(tx_req_active), .response(tx_rsp_active), .down_agreed,
    .both_at_once(), .starts_over(), .may_be_active(remote_may_be_active));
  active_crossing_model #(.SAME_CLOCK_COUNTS(1'b1)) u_our_crossing (
    .clk, .rst(dom_rst), .link_down, .asks(tx_req_active),
    .request(rx_req_active), .response(rx_rsp_active),
    .down_agreed(rx_agrees || tx_settles), .both_at_once, .starts_over(),
    .may_be_active(we_may_be_active));

  // Rule assert_d2d_adapter_words_only_active on the side of the remote
  // guarantees it
  assume_d2d_adapter_remote_words_only_active: assume property (
      @(posedge rx_clk) disable iff (rx_rst)
      rdi_plValid |-> remote_may_be_active
  );

  // LinkError comes without a stall, and "clean up the data path" has no time
  // limit. With separate clocks the gate for the local words shuts through both
  // clocks. If words were allowed as RDI left Active for LinkError, one can be
  // on offer in LinkError, and can even start there. Both signals change on the
  // control clock.
  logic error_from_active;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) error_from_active <= 1'b0;
    else if (rdi_plStateSts != STS_LINKERROR) begin
      error_from_active <= rdi_active && we_may_be_active;
    end
  end
  wire cleaning_up = !ONE_CLOCK && rdi_plStateSts == STS_LINKERROR &&
      error_from_active;

  assert_d2d_adapter_words_only_active: assert property (
      @(posedge tx_clk) disable iff (tx_rst_checks)
      rdi_lpValid |-> we_may_be_active || cleaning_up
  );

  // Offer from before LinkError, and one that starts in it
  if (!ONE_CLOCK) begin : g_offer_in_linkerror
    cover_d2d_adapter_offer_kept_in_linkerror: cover property (
        @(posedge tx_clk) disable iff (tx_rst_checks)
        rdi_lpValid && we_may_be_active ##1 rdi_lpValid && !we_may_be_active
    );
    cover_d2d_adapter_offer_starts_in_linkerror: cover property (
        @(posedge tx_clk) disable iff (tx_rst_checks)
        !rdi_lpValid && cleaning_up ##1 rdi_lpValid && !we_may_be_active
    );
  end

  // Agreement comes before Active or in Active, and each case has messages
  // that can still follow
  logic agreed_before_active, agreed_in_active;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) {agreed_before_active, agreed_in_active} <= '0;
    else if (link_down) {agreed_before_active, agreed_in_active} <= '0;
    else if (down_agreed) begin
      {agreed_before_active, agreed_in_active} <=
        {!remote_may_be_active, remote_may_be_active};
    end
  end

  cover_d2d_adapter_late_response_after_agreed: cover property (
      agreed_before_active && rdi_active && tx_rsp_active
  );

  cover_d2d_adapter_last_word_after_agreed: cover property (
      agreed_in_active && rdi_active && rdi_plValid
  );

  // Both finish in one clock, and FDI goes through Active into the agreed
  // state, with the stall that Active requires. RDI stays in Active the whole
  // time.
  typedef enum logic [1:0] {NOT_BOTH, BOTH, THROUGH_ACTIVE, STALLED} passed_t;
  passed_t passed;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) passed <= NOT_BOTH;
    else if (!rdi_active) passed <= NOT_BOTH;
    else if (both_at_once) passed <= BOTH;
    else if (passed == BOTH && fdi_active) passed <= THROUGH_ACTIVE;
    else if (passed inside {THROUGH_ACTIVE, STALLED}) begin
      passed <= !fdi_active ? NOT_BOTH :
        fdi_plStallReq && fdi_lpStallAck ? STALLED : passed;
    end
  end

  cover_d2d_adapter_active_on_way_to_linkreset: cover property (
      passed == STALLED && rdi_active && fdi_plStateSts == STS_LINKRESET
  );

  cover_d2d_adapter_active_on_way_to_disabled: cover property (
      passed == STALLED && rdi_active && fdi_plStateSts == STS_DISABLED
  );

  wire to_active = fdi_active && !$past(fdi_active);

  assert_d2d_adapter_active_needs_local_request: assert property (
      to_active |-> round_req_sent
  );

  assert_d2d_adapter_active_needs_remote_response: assert property (
      to_active |-> round_rsp_got
  );

  // Link that ends in the clock before, with RDI still in Active, clears the
  // record of the request
  assert_d2d_adapter_active_needs_remote_request: assert property (
      to_active |-> round_req_got ||
        $past(round_req_got && rdi_active && !rdi_plInbandPres)
  );

  assert_d2d_adapter_active_needs_local_response: assert property (
      to_active |-> round_rsp_sent
  );

  assert_d2d_adapter_active_over_rdi_active: assert property (
      to_active |-> $past(rdi_active)
  );

  // With `pl_inband_pres` low the Link is lost, so no later message takes FDI
  // to Active. If FDI enters Active with the pin low, both messages of the
  // remote had arrived by the last clock with the pin high.
  wire both_got = (round_req_got || rx_req_active) &&
    (round_rsp_got || rx_rsp_active && round_req_sent);
  logic both_on_link_q;
  wire both_on_link = rdi_plInbandPres ? both_got : both_on_link_q;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) both_on_link_q <= 1'b0;
    else both_on_link_q <= both_on_link;
  end

  assert_d2d_adapter_lost_link_no_active: assert property (
      to_active && !rdi_plInbandPres |-> both_on_link
  );

  cover_d2d_adapter_lost_link_active: cover property (to_active && !rdi_plInbandPres);

  assert_d2d_adapter_no_early_data: assert property (
      @(posedge tx_clk) disable iff (tx_rst_checks)
      rdi_active && rdi_lpValid |-> round_crossed
  );

  assert_d2d_adapter_no_data_down: assert property (
      @(posedge tx_clk) disable iff (tx_rst_checks)
      rdi_plStateSts inside {STS_RETRAIN, STS_LINKRESET, STS_DISABLED} |->
        !rdi_lpValid
  );

  // Active message is created with RDI in Active, and a message in flight
  // can't be withdrawn when RDI leaves Active. Everything that can be open at
  // one time counts as ahead of it. Any order is therefore allowed in which no
  // later packet overtakes. In words of NC bits these packets are:
  // - responses to the remote, one current and one from before a Retrain, and
  //   one to a request for the parity feature
  // - for each register request that the remote has a credit for, its
  //   completion and a message that returns the credit
  // - the one local mailbox request
  localparam int HEADER_WORDS = 64 / NC, DATA_WORDS = 64 / NC;
  localparam int REMOTE_REQUESTS = 4;
  localparam int ANSWERS = 3, MAILBOX_REQUESTS = 1;
  localparam int PACKETS_AHEAD = ANSWERS + 2 * REMOTE_REQUESTS +
    MAILBOX_REQUESTS;
  localparam int WORDS_AHEAD = PACKETS_AHEAD * HEADER_WORDS +
    (REMOTE_REQUESTS + MAILBOX_REQUESTS) * DATA_WORDS;

  // Each packet ahead can take a cycle for its selection, and the message
  // itself takes a cycle into the queue and one out of it
  localparam int LATEST_START = WORDS_AHEAD + PACKETS_AHEAD + 2;

  // Cycle without a credit doesn't count, as the PHY may take any time to
  // return one. A cycle without the wake handshake does count, as nothing may
  // wait for it in Active.
  wire starts_in_time;
  seen_lately #(.WINDOW(LATEST_START)) u_rdi_lately (
    .clk, .rst(dom_rst), .now(rdi_active), .held_up(tx_no_credit),
    .clear(1'b0), .lately(starts_in_time));
  logic started_in_time;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) started_in_time <= 1'b0;
    else if (tx_start) started_in_time <= starts_in_time;
  end

  assert_d2d_adapter_request_over_rdi_active: assert property (
      tx_req_active |-> started_in_time
  );

  assert_d2d_adapter_response_over_rdi_active: assert property (
      tx_rsp_active |-> started_in_time
  );

  cover_d2d_adapter_request_on_its_way: cover property (tx_req_active && !rdi_active);
  localparam int LONG_WAIT = 4;

  // Error doesn't withdraw a waiting offer while RDI is still Active
  cover_d2d_adapter_offer_waits_in_error: cover property (
      @(posedge tx_clk) disable iff (tx_rst_checks)
      (rdi_active && rdi_lpLinkError && rdi_lpIrdy && rdi_lpValid &&
        !rdi_plTrdy) [*LONG_WAIT]
  );

  // "It is required for the upper layer to internally clean up the data path,
  // even if pl_trdy is not asserted and it has sampled LinkError on
  // pl_state_sts for at least one clock cycle"
  wire rdi_offers = rdi_lpIrdy && rdi_lpValid;

  assert_d2d_adapter_offer_ends_in_linkerror: assert property (
      @(posedge tx_clk) disable iff (tx_rst_checks)
      rdi_plStateSts == STS_LINKERROR |-> s_eventually !rdi_offers
  );

  // This Adapter ends the offer as soon as it has sampled the state, which
  // helps the proof. With separate clocks the time depends on both clocks, so
  // no number of transmit clock edges is enough.
  if (ONE_CLOCK) begin : g_cleaned
    assert_adapter_inv_linkerror_cleaned: assert property (
        @(posedge tx_clk) disable iff (tx_rst_checks)
        (rdi_plStateSts == STS_LINKERROR) [*2] |-> !rdi_offers
    );
  end

  cover_d2d_adapter_offer_ends_in_linkerror: cover property (
      @(posedge tx_clk) disable iff (tx_rst_checks)
      rdi_offers && !rdi_plTrdy ##1 rdi_plStateSts == STS_LINKERROR &&
        !rdi_plTrdy ##[0:$] !rdi_offers
  );

  // Nothing is on offer while a stall is acknowledged
  assert_d2d_adapter_stalled_quiet: assert property (
      @(posedge tx_clk) disable iff (tx_rst_checks)
      rdi_lpStallAck |-> !rdi_lpValid && !rdi_lpIrdy
  );

  // In Reset `lp_irdy` is low too, except for an offer that remains from
  // LinkError
  logic irdy_may_last;
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) begin
      irdy_may_last <= 1'b0;
    end else begin
      irdy_may_last <= rdi_plStateSts == STS_LINKERROR ||
        irdy_may_last && rdi_plStateSts == STS_RESET && rdi_lpIrdy;
    end
  end

  // "lp_irdy must not be presented by the Adapter when pl_state_sts is Reset
  // except when the status transitions from LinkError to Reset". It isn't high
  // in any other state except Active either. The PHY leaves Active only after a
  // full stall, so this holds from the first edge on, for any clocks.
  assert_d2d_adapter_irdy_only_active: assert property (
      @(posedge tx_clk) disable iff (tx_rst_checks)
      rdi_lpIrdy |-> rdi_active || irdy_may_last ||
        rdi_plStateSts == STS_LINKERROR
  );

  assert_d2d_adapter_no_irdy_in_reset: assert property (
      @(posedge tx_clk) disable iff (tx_rst_checks)
      rdi_plStateSts == STS_RESET && !irdy_may_last |-> !rdi_lpIrdy
  );

  // In Reset after LinkError
  logic rdi_from_error;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      rdi_from_error <= 1'b0;
    end else begin
      rdi_from_error <= rdi_plStateSts == STS_LINKERROR ||
        rdi_plStateSts == STS_RESET && rdi_from_error;
    end
  end

  // Both paths into Reset, through LinkReset and through Disabled. The stall
  // has either ended before RDI left Active or is still full.
  wire stall_full = rdi_plStallReq && rdi_lpStallAck;
  logic stall_full_q, left_full;
  logic [1:0] ways_down;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      {stall_full_q, left_full, ways_down} <= '0;
    end else begin
      stall_full_q <= stall_full;
      if (rdi_active_q && !rdi_active) left_full <= stall_full_q && stall_full;
      ways_down <= rdi_active ? '0 : ways_down |
        {rdi_plStateSts == STS_DISABLED, rdi_plStateSts == STS_LINKRESET};
    end
  end
  for (genvar i = 0; i < 2; i++) begin : g_way
    cover_d2d_adapter_reset_after_full_stall: cover property (
        rdi_plStateSts == STS_RESET && $past(rdi_plStateSts) != STS_RESET &&
          ways_down[i] && left_full
    );

    cover_d2d_adapter_reset_after_ended_stall: cover property (
        rdi_plStateSts == STS_RESET && $past(rdi_plStateSts) != STS_RESET &&
          ways_down[i] && !left_full
    );
  end

  // No word is offered in Reset, except for one that remains from LinkError
  logic valid_may_last;
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) begin
      valid_may_last <= 1'b0;
    end else begin
      valid_may_last <= rdi_plStateSts == STS_LINKERROR ||
        valid_may_last && rdi_plStateSts == STS_RESET && rdi_lpValid;
    end
  end

  assert_d2d_adapter_no_valid_in_reset: assert property (
      @(posedge tx_clk) disable iff (tx_rst_checks)
      rdi_plStateSts == STS_RESET && !valid_may_last |-> !rdi_lpValid
  );

  assert_d2d_adapter_irdy_falls_in_reset: assert property (
      @(posedge tx_clk) disable iff (tx_rst_checks)
      rdi_plStateSts == STS_RESET && rdi_lpIrdy |->
        s_eventually (!rdi_lpIrdy || rdi_plStateSts != STS_RESET)
  );

  // Stall waits for the word on offer, and for nothing else
  assert_d2d_adapter_stall_clean: assert property (
      @(posedge tx_clk) disable iff (tx_rst_checks)
      $rose(rdi_lpStallAck) |-> !$past(rdi_lpIrdy && rdi_lpValid &&
        !rdi_plTrdy)
  );

  assert_d2d_adapter_stall_answered: assert property (
      @(posedge tx_clk) disable iff (tx_rst_checks)
      rdi_plStallReq |-> s_eventually rdi_lpStallAck
  );

  assert_d2d_adapter_stall_released: assert property (
      @(posedge tx_clk) disable iff (tx_rst_checks)
      !rdi_plStallReq |-> s_eventually !rdi_lpStallAck
  );

  // Stall that arrives while FDI still ends an older stall
  cover_d2d_adapter_stall_meets_stale: cover property (
      $rose(rdi_plStallReq) && fdi_lpStallAck && !fdi_plStallReq ##[1:$]
        rdi_lpStallAck
  );

  // FDI leaves these states only once its handshake has ended, so it had to
  // wait
  localparam logic [2:0][3:0] WAITING_IN = {STS_RETRAIN, STS_DISABLED,
                                            STS_LINKRESET};
  for (genvar i = 0; i < 3; i++) begin : g_waiting_in
    wire there = fdi_plStateSts == WAITING_IN[i];

    cover_d2d_adapter_exit_after_stall: cover property (
        there && fdi_lpStallAck ##1 there && !fdi_lpStallAck ##1 !there
    );
  end

  // Protocol Layer is stalled only for a change of state
  assert_d2d_adapter_fdi_stall_reason: assert property (
      fdi_plStallReq && fdi_active |->
        s_eventually (!fdi_active || !fdi_plStallReq)
  );

  // Stall on RDI can be followed by a later state change, or by none. The PHY
  // shows the second case with `pl_trdy`. Until then no word is on offer. With
  // one clock, `lp_irdy` alone requests `pl_trdy`. With separate clocks it
  // couldn't fall in time if RDI leaves Active, so it stays low.
  wire rdi_leaves = rdi_active && u_rdi_stall.stall_acked_seen &&
    !u_rdi_stall.carried_on;

  assert_d2d_adapter_no_word_after_stall: assert property (
      @(posedge tx_clk) disable iff (tx_rst_checks)
      rdi_leaves |-> !(rdi_lpIrdy && rdi_lpValid)
  );
  if (ONE_CLOCK) begin : g_asks
    assert_d2d_adapter_requests_to_carry_on: assert property (
        rdi_leaves && !rdi_plStallReq && !rdi_lpStallAck |->
          s_eventually (rdi_lpIrdy || !rdi_leaves || rdi_plStallReq)
    );
  end else begin : g_waits
    assert_d2d_adapter_waits_to_carry_on: assert property (
        @(posedge tx_clk) disable iff (tx_rst_checks)
        rdi_leaves |-> !rdi_lpIrdy
    );
  end

  cover_d2d_adapter_carried_on: cover property (
      @(posedge tx_clk) disable iff (tx_rst_checks)
      u_rdi_stall.carried_on ##[1:$] rdi_active && rdi_lpIrdy && rdi_lpValid
  );

  // One edge with `pl_trdy` shows that the PHY has continued, and no second one
  // has to follow. It ends the stall of FDI, unless RDI stalls again or leaves
  // Active.
  assert_d2d_adapter_one_trdy_ends_stall: assert property (
      u_rdi_stall.carried_on && fdi_active && fdi_plStallReq |->
        s_eventually (!fdi_plStallReq || !fdi_active || rdi_plStallReq ||
                      !rdi_active)
  );

  // Nothing else ends the stall. A `pl_trdy` from before the end of the RDI
  // stall belongs to the earlier words, and RDI can still leave Active.
  assert_d2d_adapter_stall_outlasts: assert property (
      rdi_leaves && fdi_active && !u_state.left_behind |->
        fdi_plStallReq && fdi_lpStallAck
  );

  cover_d2d_adapter_trdy_under_ack: cover property (
      @(posedge tx_clk) disable iff (tx_rst_checks)
      rdi_active && u_rdi_stall.stall_acked_seen && !rdi_plStallReq && rdi_lpStallAck &&
        rdi_plTrdy
  );

  cover_d2d_adapter_one_trdy: cover property (
      u_rdi_stall.carried_on && !rdi_plTrdy && fdi_active && fdi_plStallReq ##1
      fdi_active && !rdi_plTrdy ##[0:$] !fdi_plStallReq && fdi_active &&
        !rdi_plTrdy
  );

  cover_d2d_adapter_fdi_active: cover property (fdi_active);

  // The Adapter requests a new Link only once FDI has left the old one. With a
  // PHY that turns Active only on that request, as in this design, FDI is down
  // by then.
  wire fdi_up = fdi_active || fdi_plStateSts == STS_RETRAIN;

  assert_d2d_adapter_down_before_new_link: assert property (
      rdi_active && $past(rdi_plStateSts) == STS_RESET &&
        $past(u_rdi_phy.active_req_after_nop && u_rdi_phy.rdi_state == u_rdi_phy.rdi_state_q) |->
        !fdi_up
  );

  assert_d2d_adapter_no_request_while_up: assert property (
      rdi_plStateSts == STS_RESET && fdi_up && $past(fdi_up) |->
        !u_rdi_phy.active_req_after_nop
  );

  // Wake request comes with each request on RDI in the states in which the
  // PHY may gate its clocks
  wire rdi_may_gate = rdi_plStateSts inside {STS_RESET, STS_LINKRESET,
                                             STS_DISABLED};
  wire rdi_asks = rdi_lpStateReq != '0 &&
    rdi_lpStateReq != $past(rdi_lpStateReq) || $rose(rdi_lpLinkError);

  assert_d2d_adapter_wake_with_request: assert property (
      rdi_may_gate && rdi_asks |-> rdi_lpWakeReq
  );

  // FDI leaves Active.PMNAK with the receiver open. The Protocol Layer has the
  // same three covers.
  wire fdi_pmnak = fdi_plStateSts == STS_PMNAK;
  sequence s_pmnak_open;
    fdi_pmnak && fdi_plRxActiveReq && fdi_lpRxActiveSts ##1
      fdi_pmnak [*1:$];
  endsequence

  cover_d2d_adapter_pmnak_to_retrain: cover property (
      s_pmnak_open ##1 fdi_plStateSts == STS_RETRAIN
  );

  cover_d2d_adapter_pmnak_to_disabled: cover property (
      s_pmnak_open ##1 fdi_plStateSts == STS_DISABLED
  );

  cover_d2d_adapter_pmnak_to_linkreset: cover property (
      s_pmnak_open ##1 fdi_plStateSts == STS_LINKRESET
  );

  // Result of the exchange is stable as long as it is shown
  assert_d2d_adapter_protocol_fixed: assert property (
      fdi_plProtocolVld && $past(fdi_plProtocolVld) |->
        $stable({fdi_plProtocol, fdi_plProtocolFlitFmt})
  );

  // Speed and width count "when the FDI state is Active or Retrain", and those
  // of RDI in the same states of RDI. FDI therefore shows the values of RDI in
  // the same cycle, or the last valid ones if RDI has already left these
  // states.
  wire [$bits({rdi_plSpeedmode, rdi_plLnkCfg})-1:0] rdi_speed =
    {rdi_plSpeedmode, rdi_plLnkCfg};
  logic [$bits(rdi_speed)-1:0] last_speed;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) last_speed <= '0;
    else if (rdi_up) last_speed <= rdi_speed;
  end

  assert_d2d_adapter_speed_shown: assert property (
      fdi_up |-> {fdi_plSpeedmode, fdi_plLnkCfg} ==
        (rdi_up ? rdi_speed : last_speed)
  );

  cover_d2d_adapter_speed_held: cover property (
      fdi_up && !rdi_up && rdi_speed != last_speed
  );

  cover_d2d_adapter_speed_changes: cover property (
      fdi_up && $past(fdi_up) && $changed(rdi_speed) && rdi_up
  );

  // Negotiated maximum speed, as "this signal can only change while RDI is
  // in Reset state", and the same applies to FDI.
  assume_d2d_adapter_max_speed_settled: assume property (
      $changed(rdi_plMaxSpeedmode) |-> rdi_in_reset || $past(rdi_in_reset)
  );

  assert_d2d_adapter_max_speed_shown: assert property (
      to_active |-> $past(fdi_plMaxSpeedmode) == $past(rdi_plMaxSpeedmode)
  );

  assert_d2d_adapter_max_speed_settled: assert property (
      $changed(fdi_plMaxSpeedmode) |->
        STS_RESET inside {fdi_plStateSts, $past(fdi_plStateSts)}
  );

  ///////////////////////
  // Checkers by topic //
  ///////////////////////
  adapter_messages_fv u_messages (
    .clk, .rst(rst_checks), .tx_done, .tx_packet, .tx_parity_error);
  wire rx_req_linkreset = !no_link && rx_good &&
    is_msg(rx_packet, CODE_ADAPTER0_REQ, SUB_LINKRESET);
  wire rx_req_disable = !no_link && rx_good &&
    is_msg(rx_packet, CODE_ADAPTER0_REQ, SUB_DISABLE);
  wire rx_bad_down = rx_done && rx_parity_error &&
    (is_msg(rx_packet, CODE_ADAPTER0_REQ, SUB_LINKRESET) ||
     is_msg(rx_packet, CODE_ADAPTER0_REQ, SUB_DISABLE));
  wire fdi_ask_active, fdi_link_over, going_down;
  wire [1:0] ours_down;
  wire [1:0] layer_asks;
  wire request_open, request_stalls;
  adapter_state_fv u_state (
    .clk, .rst(dom_rst), .rdi_sts(rdi_plStateSts), .rdi_req(rdi_lpStateReq),
    .rdi_inband_pres(rdi_plInbandPres),
    .rdi_phyinrecenter(rdi_plPhyInRecenter), .rdi_linkerror(rdi_lpLinkError),
    .rdi_stallreq(rdi_plStallReq), .rdi_stallack(rdi_lpStallAck),
    .rdi_leaves, .fdi_stallreq(fdi_plStallReq), .fdi_stallack(fdi_lpStallAck),
    .fdi_sts(fdi_plStateSts), .fdi_req(fdi_lpStateReq),
    .fdi_phyinrecenter(fdi_plPhyInRecenter),
    .fdi_inband_pres(fdi_plInbandPres), .fdi_linkerror(fdi_lpLinkError),
    .regs_link_state(regs_linkState), .regs_rdi_state(regs_rdiState),
    .regs_link_reset(regs_linkReset),
    .error_stands(regs_internalFatalError || regs_linkDownError),
    .new_error(regs_sideband_parityErrEvent || regs_sideband_invalidRoute ||
      regs_sideband_fdiRxQueuesFull || regs_sideband_rdiRxQueuesFull ||
      regs_adapterTimeout_valid),
    .fdi_rx_req(fdi_plRxActiveReq), .fdi_rx_sts(fdi_lpRxActiveSts),
    .regs_retrain(regs_swRetrain),
    .rx_req_linkreset, .rx_req_disable, .rx_bad_down,
    .answers_down(tx_settles), .request_open, .request_stalls,
    .timeout_cycles(regs_timeoutCycles), .timed_out(regs_adapterTimeout_valid),
    .ask_active(fdi_ask_active), .ours_down, .layer_asks,
    .link_over(fdi_link_over));

  // Software can write any timeout to the register at any time, and 0 means
  // none. The timeout rules wait until the Adapter uses the new value.
  localparam int NEW_TIME_TAKEN = 8;
  localparam int NEW_TIME_WIDTH = $clog2(NEW_TIME_TAKEN + 1);
  logic [23:0] timeout_q;
  logic [NEW_TIME_WIDTH-1:0] timeout_age;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      {timeout_q, timeout_age} <= '0;
    end else begin
      timeout_q <= regs_timeoutCycles;
      if (regs_timeoutCycles != timeout_q) timeout_age <= '0;
      else if (timeout_age != NEW_TIME_WIDTH'(NEW_TIME_TAKEN)) begin
        timeout_age <= timeout_age + 1'b1;
      end
    end
  end
  wire timeout_steady = regs_timeoutCycles == timeout_q &&
    timeout_age == NEW_TIME_WIDTH'(NEW_TIME_TAKEN);

  cover_d2d_adapter_timeout_off: cover property (
      regs_timeoutCycles == '0 ##[1:$] regs_adapterTimeout_valid
  );

  // Link reset of software is a bit of this design that the spec doesn't
  // have. It stops the mailbox, but not the accesses of the Protocol Layer or
  // the remote, as each of those has its 8 ms. The rules for packets that may
  // be sent are in the checkers for the mailbox and for the requests of the
  // remote.
  wire opcode_t start_opcode = opcode_t'(rdi_lpCfg[4:0]);

  // Only packets of a kind with a defined length are sent, and none to a
  // management spoke, which this build doesn't have
  assert_d2d_adapter_sends_known: assert property (
      @(posedge clk) disable iff (dom_rst)
      tx_start |-> is_request(start_opcode) || is_completion(start_opcode) ||
        is_message(start_opcode)
  );
  localparam int STOPPED_WITHIN = 4;

  cover_d2d_adapter_reset_then_mailbox: cover property (
      @(posedge clk) disable iff (dom_rst)
      regs_linkReset [*STOPPED_WITHIN] ##1 !regs_linkReset ##[1:$]
        tx_start && is_request(start_opcode)
  );

  // DEVIATION, as the spec has no timeout for a stall. A Protocol Layer that
  // never acknowledges a stall takes the Link down after the same time as a
  // remote that never answers.
  localparam int STALL_WIDTH = $bits(regs_timeoutCycles) + 1;
  logic [STALL_WIDTH-1:0] stall_age;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) stall_age <= '0;
    else if (fdi_plStallReq == fdi_lpStallAck) stall_age <= '0;
    else if (stall_age != '1) stall_age <= stall_age + 1'b1;
  end
  wire stall_timeout = regs_timeoutCycles != '0 &&
    stall_age >= STALL_WIDTH'(regs_timeoutCycles);
  mailbox_request_props u_mailbox_request (
    .clk, .rst(dom_rst), .timeout_cycles(regs_timeoutCycles),
    .timeout_steady, .threshold(regs_remoteRegAccessThreshold),
    .link_up(rdi_up && rdi_plInbandPres),
    .asks_linkerror(rdi_lpLinkError), .rdi_active,
    .exchange_done(regs_paramExchSuccess), .credit_left(our_credit_left),
    .held_up(tx_held_up), .rdi_up,
    .in_reset(rdi_in_reset),
    .link_gone(rdi_plStateSts inside {STS_LINKRESET, STS_DISABLED,
                                      STS_LINKERROR}),
    .reported(regs_remoteRegAccessTimeout), .forgets(regs_linkReset),
    .counted(mailbox_timeouts),
    .trigger(regs_mailboxSideband_req_valid),
    .takes(regs_mailboxSideband_req_valid && regs_mailboxSideband_req_ready),
    .take_opcode(regs_mailboxSideband_req_bits_opcode),
    .take_enables(regs_mailboxSideband_req_bits_be),
    .take_address(regs_mailboxSideband_req_bits_addr),
    .take_data(regs_mailboxSideband_req_bits_wdata),
    .end_valid(regs_mailboxSideband_resp_valid),
    .end_ready(regs_mailboxSideband_resp_ready),
    .end_status(regs_mailboxSideband_resp_bits_status),
    .end_data(regs_mailboxSideband_resp_bits_rdata),
    .end_header(regs_mailboxSideband_resp_bits_header),
    .end_header_valid(regs_mailboxSideband_resp_bits_headerValid),
    .tx_begins(tx_start),
    .tx_starts(tx_start && is_request(rdi_lpCfg[4:0])),
    .tx_done, .tx_packet, .rx_starts(rx_start), .rx_good,
    .rx_packet, .watched_enables, .tracked_tag, .watch_begins,
    .alike_inside(alike_to_remote));
  wire exchange_caps_seen, exchange_caps_agree, exchange_raw_on;
  adapter_handshake_fv #(
    .PMNAK_FLOOR(PM_NAK_FLOOR),
    .PMNAK_DEADLINE(PM_DEADLINE), .IN_FLIGHT(LATEST_START + HEADER_WORDS)
  ) u_handshake (
    .linkreset_to_show(u_state.linkreset_to_show),
    .disabled_to_show(u_state.disabled_to_show),
    .clk, .timeout_cycles(regs_timeoutCycles), .timeout_steady,
    .rst(rst_checks), .rdi_active,
    .rdi_up, .inband_pres(rdi_plInbandPres), .link_there,
    .their_request_counts(round_req_got), .round_ends,
    .no_credit(tx_no_credit),
    .cfg_busy(tx_held_up || tx_open || rdi_lpCfgVld || !rdi_plInbandPres),
    .ours_down, .layer_asks, .asks_linkerror(rdi_lpLinkError),
    .link_down(rdi_is_down), .fdi_active,
    .fdi_req_active(fdi_lpStateReq == spec_fdi_pkg::REQ_ACTIVE),
    .fdi_asks_active(fdi_ask_active), .link_over(fdi_link_over),
    .fdi_to_linkreset(fdi_plStateSts == STS_LINKRESET &&
      $past(fdi_plStateSts) != STS_LINKRESET),
    .fdi_to_disabled(fdi_plStateSts == STS_DISABLED &&
      $past(fdi_plStateSts) != STS_DISABLED),
    .fdi_is_down(fdi_plStateSts inside {STS_LINKRESET, STS_DISABLED}),
    .fdi_down_or_error(fdi_at_linkreset),
    .rdi_in_retrain(rdi_plStateSts == STS_RETRAIN),
    .fdi_in_retrain(fdi_plStateSts == STS_RETRAIN),
    .fdi_in_reset(fdi_plStateSts == STS_RESET),
    .exchange_done(regs_paramExchSuccess), .remote_fits(exchange_caps_agree),
    .receiver_open(fdi_plRxActiveReq && fdi_lpRxActiveSts), .tx_start,
    .tx_done, .tx_packet, .rx_good, .rx_packet,
    .timeout_valid(regs_adapterTimeout_valid),
    .timeout_code(regs_adapterTimeout_bits_enc),
    .timeout_state(regs_adapterTimeout_bits_lsmResponse),
    .going_down, .request_open, .request_stalls);
  d2d_adapter_exchange_fv u_exchange (
    .clk, .timeout_cycles(regs_timeoutCycles), .timeout_steady,
    .rst(rst_checks), .inband_pres(rdi_plInbandPres), .rdi_active, .rdi_up,
    .rdi_in_linkerror(rdi_plStateSts == STS_LINKERROR),
    .rdi_linkerror(rdi_lpLinkError), .rdi_req(rdi_lpStateReq),
    .layer_asks_down(fdi_lpStateReq inside {STS_LINKRESET, STS_DISABLED}),
    .rdi_in_reset(rdi_plStateSts == STS_RESET), .fdi_active,
    .fdi_in_reset(fdi_plStateSts == STS_RESET),
    .fdi_down(fdi_at_linkreset), .going_down,
    .answer_owed(u_handshake.down_owed != '0),
    .credit_missing(tx_no_credit),
    .fdi_inband_pres(fdi_plInbandPres),
    .fdi_protocol_vld(fdi_plProtocolVld), .tx_start, .starts_in_time,
    .tx_word(rdi_lpCfg),
    .tx_done, .tx_packet, .rx_good, .rx_packet, .tx_req_active,
    .tx_rsp_active, .rx_req_active,
    .raw_format_enable(regs_rawFormatEnable),
    .exchange_success(regs_paramExchSuccess),
    .exchange_invalid(regs_invalidParamExchange),
    .caps_valid(regs_sideband_advCapAdapter_valid),
    .caps_bits(regs_sideband_advCapAdapter_bits),
    .timeout_valid(regs_adapterTimeout_valid),
    .timeout_code(regs_adapterTimeout_bits_enc),
    .caps_seen(exchange_caps_seen), .caps_agree(exchange_caps_agree),
    .raw_format_on(exchange_raw_on));
  adapter_errors_fv u_errors (
    .clk, .rst(rst_checks), .rdi_in_linkerror(rdi_plStateSts == STS_LINKERROR),
    .rdi_linkerror(rdi_lpLinkError), .rdi_cerror(rdi_plCError),
    .rdi_nferror(rdi_plNfError), .rdi_trainerror(rdi_plTrainError),
    .fdi_in_linkerror(fdi_plStateSts == STS_LINKERROR),
    .fdi_linkerror(fdi_lpLinkError), .fdi_cerror(fdi_plCError),
    .fdi_nferror(fdi_plNfError), .fdi_trainerror(fdi_plTrainError), .rx_done,
    .rx_parity_error, .rx_astray, .rx_odd,
    .rx_undefined, .rx_packet,
    .fdi_parity_error(u_fdi_config.req_has_bad_parity), .fdi_odd(u_fdi_config.req_opcode_unknown),
    .exchange_invalid(regs_invalidParamExchange),
    .access_timeout(regs_remoteRegAccessTimeout), .stall_timeout,
    .timeout_valid(regs_adapterTimeout_valid),
    .timeout_code(regs_adapterTimeout_bits_enc),
    .parity_event(regs_sideband_parityErrEvent),
    .route_event(regs_sideband_invalidRoute),
    .fdi_queue_lost(regs_sideband_fdiRxQueuesFull),
    .rdi_queue_lost(regs_sideband_rdiRxQueuesFull),
    .message_fatal(regs_sideband_errMsgFatal),
    .message_nonfatal(regs_sideband_errMsgNonFatal),
    .message_correctable(regs_sideband_errMsgCorrectable),
    .phy_fatal(regs_phyFatalError), .phy_nonfatal(regs_phyNonFatalError),
    .phy_correctable(regs_phyCorrError),
    .internal_fatal(regs_internalFatalError),
    .internal_nonfatal(regs_internalNonFatalError),
    .internal_correctable(regs_internalCorrError),
    .link_down_error(regs_linkDownError));

  adapter_progress_fv u_progress (
    .clk, .rst(rst_checks), .settled, .rdi_sts(rdi_plStateSts),
    .rdi_stallreq(rdi_plStallReq), .rdi_linkerror(rdi_lpLinkError),
    .rdi_trainerror(rdi_plTrainError), .fdi_sts(fdi_plStateSts),
    .fdi_req(fdi_lpStateReq), .fdi_linkerror(fdi_lpLinkError),
    .internal_fatal(regs_internalFatalError),
    .link_down_error(regs_linkDownError), .link_reset(regs_linkReset),
    .retrain(regs_swRetrain), .rx_parity_error(rx_done && rx_parity_error),
    .rx_down_request(rx_req_linkreset || rx_req_disable), .rx_req_active,
    .rx_rsp_active,
    .our_active_open(our_request_open && our_request_sub == SUB_ACTIVE),
    .their_active_seen(round_req_got), .caps_seen(exchange_caps_seen),
    .caps_agree(exchange_caps_agree), .raw_format_on(exchange_raw_on),
    .exchange_done(regs_paramExchSuccess));

  // Current format, which the Protocol Layer has to store from
  // `pl_protocol_flitfmt`. In a build with only Raw Format it is always Raw, by
  // assert_fdi_link_info_format_is_raw.
  logic flits_in_use;
  always_ff @(posedge clk or posedge rst_checks) begin
    if (rst_checks) flits_in_use <= 1'b0;
    else if (fdi_plProtocolVld) begin
      flits_in_use <= fdi_plProtocolFlitFmt !=
        spec_fdi_pkg::FORMAT_RAW;
    end
  end
  d2d_adapter_mainband_fv #(
    .W(8 * N_BYTES), .ONE_CLOCK(ONE_CLOCK)
  ) u_mainband (
    .clk, .rst(rst_checks),
    .tx_clk, .tx_rst(tx_rst_checks), .rx_clk, .rx_rst(rx_rst_checks),
    .rdi_sts(rdi_plStateSts),
    .fdi_sts(fdi_plStateSts), .fdi_lp_irdy(fdi_lpIrdy),
    .fdi_lp_valid(fdi_lpValid), .fdi_lp_data(fdi_lpData),
    .fdi_pl_trdy(fdi_plTrdy), .fdi_pl_stallreq(fdi_plStallReq),
    .fdi_lp_stallack(fdi_lpStallAck),
    .rdi_lp_irdy(rdi_lpIrdy), .rdi_lp_valid(rdi_lpValid),
    .rdi_lp_data(rdi_lpData), .rdi_pl_trdy(rdi_plTrdy),
    .rdi_pl_stallreq(rdi_plStallReq), .rdi_lp_stallack(rdi_lpStallAck),
    .rdi_pl_valid(rdi_plValid), .rdi_pl_data(rdi_plData),
    .rdi_pl_error(rdi_plError), .fdi_pl_valid(fdi_plValid),
    .fdi_pl_data(fdi_plData), .fdi_pl_error(fdi_plError),
    .fdi_pl_rx_active_req(fdi_plRxActiveReq),
    .fdi_lp_rx_active_sts(fdi_lpRxActiveSts), .flits_in_use);

  // Good word is lost if the receiver of FDI is shut. That needs a reason,
  // which is an error that is still open or an agreement on LinkReset or
  // Disabled. After such an agreement the words in flight aren't guaranteed. An
  // FDI in Retrain isn't a reason.
  wire word_shut_out = rdi_plValid && !rdi_plError &&
    !(fdi_plRxActiveReq && fdi_lpRxActiveSts);
  wire goes_to_error = rdi_lpLinkError || rdi_plStateSts == STS_LINKERROR;
  wire loss_has_reason = u_errors.error_owed || u_errors.fatal_now ||
    u_errors.may_be_fatal || u_handshake.linkreset_agreed ||
    u_handshake.disabled_agreed;

  assert_d2d_adapter_lost_word_has_reason: assert property (
      @(posedge rx_clk) disable iff (rx_rst_checks)
      word_shut_out && !loss_has_reason |-> ##[0:ERROR_WITHIN] goes_to_error
  );

  cover_d2d_adapter_word_shut_out: cover property (
      @(posedge rx_clk) disable iff (rx_rst_checks) word_shut_out
  );

  cover_d2d_adapter_word_shut_out_stale_answer: cover property (
      @(posedge rx_clk) disable iff (rx_rst_checks)
      word_shut_out && answer_spent && !loss_has_reason
  );

  // RDI passes through Active while FDI is in the down state of the previous
  // Link
  cover_d2d_adapter_pass_in_linkreset: cover property (
      @(posedge clk) disable iff (rst_checks)
      u_rdi_phy.passes && fdi_plStateSts == STS_LINKRESET
  );

  cover_d2d_adapter_pass_in_disabled: cover property (
      @(posedge clk) disable iff (rst_checks)
      u_rdi_phy.passes && fdi_plStateSts == STS_DISABLED
  );

endmodule

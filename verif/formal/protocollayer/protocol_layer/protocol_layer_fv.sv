// Checks the Protocol Layer between its user and FDI. The FDI rules that the
// Protocol Layer shares with the Adapter are in the interface files. This file
// relates FDI to the requests, words and reports of the user.

module protocol_layer_fv
  import verif_cfg_pkg::*;
  import spec_fdi_pkg::*;
(
  input logic clk,
  input logic dom_rst,
  input logic tx_clk,
  input logic tx_rst,
  input logic rx_clk,
  input logic rx_rst,
  input logic fdi_lpIrdy,
  input logic fdi_lpValid,
  input logic [8*N_BYTES-1:0] fdi_lpData,
  input logic [7:0] fdi_lpStream,
  input logic fdi_plTrdy,
  input logic fdi_plValid,
  input logic [8*N_BYTES-1:0] fdi_plData,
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
  input logic [NC-1:0] fdi_plCfg,
  input logic fdi_plCfgVld,
  input logic fdi_plCfgCrd,
  input logic [NC-1:0] fdi_lpCfg,
  input logic fdi_lpCfgVld,
  input logic fdi_lpCfgCrd,
  input logic ctrl_requestActive,
  input logic ctrl_requestRetrain,
  input logic ctrl_requestLinkReset,
  input logic ctrl_requestDisable,
  input logic ctrl_requestLinkError,
  input logic ctrl_corrProtoReport,
  input logic ctrl_nonFatalProtoReport,
  input logic ctrl_fatalProtoReport,
  input logic [3:0] status_linkState,
  input logic status_negotiatedProtocolValid,
  input logic [3:0] status_negotiatedProtocol,
  input logic [3:0] status_negotiatedFlitFormat,
  input logic status_stalled,
  input logic status_phyInRecenter,
  input logic status_phyInL1,
  input logic status_phyInL2,
  input logic [2:0] status_speedmode,
  input logic status_maxSpeedmode,
  input logic [2:0] status_lnkCfg,
  input logic status_errCorrectable,
  input logic status_errUncorrectable,
  input logic status_fdiNonFatalError,
  input logic status_fdiFatalError,
  input logic mainbandTx_ready,
  input logic mainbandTx_valid,
  input logic [8*N_BYTES-1:0] mainbandTx_bits_data,
  input logic mainbandRx_valid,
  input logic [8*N_BYTES-1:0] mainbandRx_bits_data,
`ifdef HAS_FLIT_FORMATS
  input logic fdi_plFlit_end,
  input logic fdi_plFlit_drop,
  input logic fdi_plFlit_cancel,
  input logic mainbandRxFlit_end,
  input logic mainbandRxFlit_drop,
  input logic mainbandRxFlit_cancel,
`endif
  input logic [4:0] tracked_tag,
  input logic start_tracking_tx,
  input logic start_tracking_rx,
  input logic start_tracking_error
);

  default clocking cb @(posedge clk); endclocking

  // Reset is allowed at any time and changes every signal asynchronously.
  // Assertions that use past values therefore skip the first cycle after reset.
  logic rst_q;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) rst_q <= 1'b1;
    else rst_q <= 1'b0;
  end

  // First cycle out of reset. Reset may end before the first clock edge.
  wire from_rst = rst_q && !dom_rst || $past(dom_rst);
  default disable iff (dom_rst || rst_q);

  localparam bit ONE_CLOCK = SEPARATE == 0;
`ifdef HAS_FLIT_FORMATS
  localparam bit HAS_FLITS = 1'b1;
`else
  localparam bit HAS_FLITS = 1'b0;
`endif

  // Maximum number of control clock cycles until an error is reported. These
  // limits describe the design and support the proofs, they are not
  // requirements. An error of the receive clock domain also needs time to
  // cross, a packet with a parity error does not.
  localparam int REPORT_MAX_CYCLES = 4, PACKET_ERROR_MAX_CYCLES = 2;

  // FDI rules. The rules of the Adapter are assumed, those of the Protocol
  // Layer are asserted.
  fdi_transfer_props #(
    .PROTOCOL_IS_DUT(1'b1), .N_BYTES(N_BYTES), .ONE_CLOCK(ONE_CLOCK)
  ) u_transfer (
    .clk(tx_clk), .rst(tx_rst), .ctrl_clk(clk), .ctrl_rst(dom_rst),
    .pl_state_sts(fdi_plStateSts), .pl_stallreq(fdi_plStallReq),
    .lp_stallack(fdi_lpStallAck), .lp_irdy(fdi_lpIrdy),
    .lp_valid(fdi_lpValid), .lp_data(fdi_lpData),
    .lp_stream(fdi_lpStream), .pl_trdy(fdi_plTrdy));
  fdi_receive_props #(
    .PROTOCOL_IS_DUT(1'b1), .N_BYTES(N_BYTES), .ONE_CLOCK(ONE_CLOCK)
  ) u_receive (
    .clk, .rst(dom_rst), .rx_clk, .rx_rst, .pl_state_sts(fdi_plStateSts),
    .pl_rx_active_req(fdi_plRxActiveReq), .lp_rx_active_sts(fdi_lpRxActiveSts),
    .pl_valid(fdi_plValid), .pl_data(fdi_plData), .pl_stream(fdi_plStream),
    .pl_error(fdi_plError));
  fdi_stall_props #(
    .PROTOCOL_IS_DUT(1'b1), .ONE_CLOCK(ONE_CLOCK)
  ) u_stall (
    .clk, .rst(dom_rst), .tx_clk, .tx_rst, .pl_state_sts(fdi_plStateSts),
    .pl_stallreq(fdi_plStallReq), .lp_stallack(fdi_lpStallAck),
    .lp_irdy(fdi_lpIrdy), .lp_valid(fdi_lpValid), .pl_trdy(fdi_plTrdy));
  fdi_state_props #(.PROTOCOL_IS_DUT(1'b1)) u_state (
    .clk, .rst(dom_rst), .lp_state_req(fdi_lpStateReq),
    .lp_linkerror(fdi_lpLinkError), .pl_state_sts(fdi_plStateSts),
    .pl_inband_pres(fdi_plInbandPres),
    .other_clks(ONE_CLOCK ? 2'b00 : {rx_clk, tx_clk}));
  fdi_link_info_props #(
    .PROTOCOL_IS_DUT(1'b1), .HAS_FLITS(HAS_FLITS)
  ) u_link_info (
    .clk, .rst(dom_rst), .pl_state_sts(fdi_plStateSts),
    .pl_inband_pres(fdi_plInbandPres), .pl_protocol_vld(fdi_plProtocolVld),
    .pl_protocol(fdi_plProtocol), .pl_protocol_flitfmt(fdi_plProtocolFlitFmt),
    .pl_cerror(fdi_plCError), .pl_nferror(fdi_plNfError),
    .pl_trainerror(fdi_plTrainError), .pl_phyinl1(fdi_plPhyInL1),
    .pl_phyinl2(fdi_plPhyInL2), .pl_phyinrecenter(fdi_plPhyInRecenter),
    .pl_speedmode(fdi_plSpeedmode), .pl_max_speedmode(fdi_plMaxSpeedmode),
    .pl_lnk_cfg(fdi_plLnkCfg));
  fdi_clock_request_props #(
    .PROTOCOL_IS_DUT(1'b1), .REQ_MAY_BE_TIED(1'b1)
  ) u_clock_request (
    .clk, .rst(dom_rst), .pl_clk_req(fdi_plClkReq), .lp_clk_ack(fdi_lpClkAck),
    .pl_state_sts(fdi_plStateSts), .pl_inband_pres(fdi_plInbandPres),
    .pl_phyinrecenter(fdi_plPhyInRecenter),
    .pl_rx_active_req(fdi_plRxActiveReq), .pl_cerror(fdi_plCError),
    .pl_nferror(fdi_plNfError), .pl_cfg_vld(fdi_plCfgVld),
    .pl_cfg_crd(fdi_plCfgCrd));

  // This Protocol Layer has no port that starts a register request, and holds
  // lp_wake_req asserted after its first assertion
  fdi_wake_request_props #(
    .PROTOCOL_IS_DUT(1'b1), .REQ_MAY_BE_TIED(1'b1), .SENDS_REQUESTS(1'b0)
  ) u_wake_request (
    .clk, .rst(dom_rst), .lp_wake_req(fdi_lpWakeReq),
    .pl_wake_ack(fdi_plWakeAck), .pl_state_sts(fdi_plStateSts),
    .lp_state_req(fdi_lpStateReq), .lp_linkerror(fdi_lpLinkError),
    .lp_cfg_vld(fdi_lpCfgVld), .lp_cfg_crd(fdi_lpCfgCrd));

  // lp_wake_req isn't tied high in this design, so like every other signal it
  // has to be 0 when reset ends
  assert_protocol_layer_wake_req_low_after_reset: assert property (
      disable iff (1'b0)
      from_rst |-> !fdi_lpWakeReq
  );
  fdi_config_props #(
    .PROTOCOL_IS_DUT(1'b1), .NC(NC), .CREDITS(CREDITS), .SENDS_REQUESTS(1'b0)
  ) u_config (
    .clk, .rst(dom_rst), .lp_cfg_vld(fdi_lpCfgVld), .lp_cfg(fdi_lpCfg),
    .lp_cfg_crd(fdi_lpCfgCrd), .pl_cfg_vld(fdi_plCfgVld), .pl_cfg(fdi_plCfg),
    .pl_cfg_crd(fdi_plCfgCrd), .tracked_tag);

  wire link_is_active = is_active(fdi_plStateSts);
  wire link_is_down = drops_data(fdi_plStateSts);

  ///////////////////
  // User requests //
  ///////////////////
  localparam int NUM_REQUESTS = 5;

  // Requests in ascending priority. The user may assert and withdraw each
  // of them at any time.
  wire [NUM_REQUESTS-1:0] user_request = {
    ctrl_requestLinkError, ctrl_requestDisable, ctrl_requestLinkReset,
    ctrl_requestRetrain, ctrl_requestActive};
  localparam logic [NUM_REQUESTS-1:0][3:0] REQUESTED_STATE = {
    STS_LINKERROR, STS_DISABLED, STS_LINKRESET, STS_RETRAIN, STS_ACTIVE};
  wire retrain_is_overridden = |user_request[NUM_REQUESTS-1:2];

  // Negotiated protocol. It is sampled in Reset and stays valid until Reset is
  // reported without pl_inband_pres.
  // ==========================================================================
  wire protocol_sampled = fdi_plStateSts == STS_RESET && fdi_plInbandPres &&
    fdi_plProtocolVld;
  wire protocol_cleared = fdi_plStateSts == STS_RESET && !fdi_plInbandPres;
  logic protocol_is_known;
  logic [3:0] negotiated_protocol, negotiated_format;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      {protocol_is_known, negotiated_protocol, negotiated_format} <= '0;
    end else if (protocol_cleared) protocol_is_known <= 1'b0;
    else if (protocol_sampled) begin
      protocol_is_known <= 1'b1;
      negotiated_protocol <= fdi_plProtocol;
      negotiated_format <= fdi_plProtocolFlitFmt;
    end
  end

  // Outputs may change in the same cycle or in the next one
  wire protocol_changes = protocol_cleared || protocol_sampled &&
    {fdi_plProtocol, fdi_plProtocolFlitFmt} !=
      {negotiated_protocol, negotiated_format};

  assert_protocol_layer_negotiated_protocol_held: assert property (
      protocol_is_known && !protocol_changes |->
        status_negotiatedProtocolValid &&
        status_negotiatedProtocol == negotiated_protocol &&
        status_negotiatedFlitFormat == negotiated_format
  );

  assert_protocol_layer_no_protocol_before_negotiation: assert property (
      !protocol_is_known && !protocol_sampled |->
        !status_negotiatedProtocolValid
  );

  cover_protocol_layer_protocol_held_in_linkerror: cover property (
      protocol_is_known && !fdi_plProtocolVld &&
      fdi_plStateSts == STS_LINKERROR
  );

  wire is_raw_format = protocol_is_known && negotiated_format == FORMAT_RAW;
  wire is_raw_streaming =
    is_raw_format && negotiated_protocol == PROTOCOL_STREAMING;
  wire is_flit = HAS_FLITS && protocol_is_known &&
      is_flit_format(negotiated_format);
  wire sends = is_raw_streaming ||
      is_flit && negotiated_protocol == PROTOCOL_STREAMING;
  if (ONE_CLOCK) begin : g_format
    assert_protocol_layer_tx_only_in_raw_format: assert property (
        fdi_lpValid |-> sends
    );
  end else begin : g_format_crosses
    // Transmitter detects the end of Active with a delay, so an offered
    // word may belong to the previous Active state
    logic send_allowed_recently;
    crossing_round_model #(.EDGES(CROSSING_EDGES)) u_send (
      .from_clk(clk), .from_rst(dom_rst),
      .now(link_is_active && sends), .to_clk(tx_clk),
      .to_rst(tx_rst), .recently_high(send_allowed_recently));

    assert_protocol_layer_tx_only_in_raw_format: assert property (
        @(posedge tx_clk) disable iff (tx_rst)
        fdi_lpValid || fdi_lpIrdy |-> send_allowed_recently
    );
  end

  ////////////////////////////////////
  // State requests on lp_state_req //
  ////////////////////////////////////
  // The Adapter ignores a request that the current state doesn't accept. Such a
  // request is no reason for a missing Active, otherwise the Link would stay
  // down as long as the user holds it. LinkReset and Disabled also count in
  // their own state, because the request then keeps FDI there.
  wire [NUM_REQUESTS-1:0] effective_request = user_request & {
    1'b1,
    fdi_plStateSts != STS_LINKERROR,
    !(fdi_plStateSts inside {STS_DISABLED, STS_LINKERROR}),
    link_is_active && is_raw_format,
    1'b1};
  wire active_is_overridden = |effective_request[NUM_REQUESTS-1:1];

  // Request that the current state accepts has to be sent, unless a request
  // of higher priority or a change of state comes first. pl_inband_pres alone
  // requires a request for Active, without a request by the user. The Protocol
  // Layer may wait for the negotiated protocol, whatever its value.
  assert_protocol_layer_active_req_after_inband_pres: assert property (
      fdi_plStateSts == STS_RESET && fdi_plInbandPres && protocol_is_known |->
        s_eventually (fdi_lpStateReq == REQ_ACTIVE || !fdi_plInbandPres ||
                      fdi_plStateSts != STS_RESET || active_is_overridden ||
                      fdi_lpLinkError)
  );

  cover_protocol_layer_active_without_user_request: cover property (
      user_request == '0 throughout
        (fdi_plStateSts == STS_RESET && !fdi_plInbandPres ##[1:$]
         fdi_plStateSts == STS_RESET && fdi_lpStateReq == REQ_ACTIVE ##[1:$]
         link_is_active)
  );

  cover_protocol_layer_active_despite_retrain_request: cover property (
      ctrl_requestRetrain throughout
        (fdi_plStateSts == STS_RESET && !fdi_plInbandPres ##[1:$]
         fdi_plStateSts == STS_RESET && fdi_lpStateReq == REQ_ACTIVE ##[1:$]
         link_is_active)
  );

  assert_protocol_layer_active_req_leaves_down_state: assert property (
      link_is_down && ctrl_requestActive |->
        s_eventually (fdi_lpStateReq == REQ_ACTIVE || !link_is_down ||
                      active_is_overridden || !ctrl_requestActive)
  );

  cover_protocol_layer_down_state_exit_despite_retrain_request: cover property (
      link_is_down && ctrl_requestRetrain && fdi_lpStateReq != REQ_ACTIVE
        ##[1:$]
      link_is_down && ctrl_requestRetrain && fdi_lpStateReq == REQ_ACTIVE
  );

  // Request for Active that was sent before the state change may still be
  // visible in the first cycles
  assert_protocol_layer_down_state_exit_only_by_user: assert property (
      (link_is_down && !ctrl_requestActive) [*3] |->
        fdi_lpStateReq != REQ_ACTIVE
  );

  // Refused power management request has no effect on these rules, because
  // the Link stays active
  assert_protocol_layer_retrain_req_sent: assert property (
      link_is_active && is_raw_streaming && ctrl_requestRetrain |->
        s_eventually (fdi_lpStateReq == REQ_RETRAIN || !link_is_active ||
                      retrain_is_overridden || fdi_lpLinkError ||
                      !ctrl_requestRetrain)
  );

  cover_protocol_layer_retrain_req_in_pmnak: cover property (
      fdi_plStateSts == STS_PMNAK && fdi_lpStateReq != REQ_RETRAIN ##1
      fdi_plStateSts == STS_PMNAK && fdi_lpStateReq == REQ_RETRAIN
  );

  assert_protocol_layer_linkreset_req_sent: assert property (
      (link_is_active || fdi_plStateSts inside {STS_RESET, STS_RETRAIN}) &&
        ctrl_requestLinkReset |->
        s_eventually (fdi_lpStateReq == REQ_LINKRESET || link_is_down ||
                      ctrl_requestDisable || ctrl_requestLinkError ||
                      fdi_lpLinkError || !ctrl_requestLinkReset)
  );

  assert_protocol_layer_disabled_req_sent: assert property (
      (link_is_active ||
       fdi_plStateSts inside {STS_RESET, STS_RETRAIN, STS_LINKRESET}) &&
        ctrl_requestDisable |->
        s_eventually (fdi_lpStateReq == REQ_DISABLED ||
                      fdi_plStateSts inside {STS_DISABLED, STS_LINKERROR} ||
                      ctrl_requestLinkError || fdi_lpLinkError ||
                      !ctrl_requestDisable)
  );

  // Spec does not state this rule, it is a property of this design. In
  // Active the request is Active unless the user requests another state.
  wire only_active_requested =
    link_is_active && !active_is_overridden && !fdi_lpLinkError;

  assert_protocol_layer_active_req_held_in_active: assert property (
      $past(only_active_requested) && only_active_requested |->
        fdi_lpStateReq == REQ_ACTIVE
  );

  // This rule is also a property of this design. A visible request has no gap
  // while the user holds it, no request of higher priority is asserted and FDI
  // stays in a state that accepts the request.
  for (genvar i = 0; i < NUM_REQUESTS - 1; i++) begin : g_steady
    wire is_requested = user_request[i] && !(|(effective_request >> (i + 1)));
    wire state_accepts_request = i == 0 ? link_is_down : link_is_active ||
      i >= 2 && fdi_plStateSts == STS_RETRAIN ||
      i == 3 && fdi_plStateSts == STS_LINKRESET;

    assert_protocol_layer_state_req_without_gap: assert property (
        $past(is_requested && state_accepts_request &&
              fdi_lpStateReq == REQUESTED_STATE[i]) &&
          is_requested && state_accepts_request &&
          $stable(fdi_plStateSts) && !fdi_lpLinkError |->
          fdi_lpStateReq == REQUESTED_STATE[i]
    );

    cover_protocol_layer_state_req_repeated: cover property (
        fdi_lpStateReq == REQUESTED_STATE[i] ##1
        fdi_lpStateReq != REQUESTED_STATE[i] ##[1:$]
        fdi_lpStateReq == REQUESTED_STATE[i]
    );
  end

  cover_protocol_layer_request_withdrawn: cover property (
      link_is_active && fdi_lpStateReq == REQ_LINKRESET ##1
      link_is_active && user_request == '0 ##[1:$]
      link_is_active && fdi_lpStateReq == REQ_ACTIVE
  );

  wire state_req_changes = fdi_lpStateReq != $past(fdi_lpStateReq);

  // Visible request was made in the current Reset state, after NOP. The
  // request changes only if the user withdraws it or asserts one of higher
  // priority, and NOP is always visible in between. A request for Active needs
  // no user while pl_inband_pres is asserted, so in that case it is held.
  logic req_made_in_reset;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      req_made_in_reset <= 1'b0;
    end else begin
      req_made_in_reset <= fdi_plStateSts == STS_RESET &&
        fdi_lpStateReq != REQ_NOP && (req_made_in_reset && !state_req_changes ||
          $past(fdi_lpStateReq) == REQ_NOP && $past(fdi_plStateSts) == STS_RESET);
    end
  end
  function automatic logic has_higher_request(
    logic [3:0] req, logic [NUM_REQUESTS-1:0] is_requested);
    for (int i = 0; i < NUM_REQUESTS; i++) begin
      if (req == REQUESTED_STATE[i]) return |(is_requested >> (i + 1));
    end
    return 1'b0;
  endfunction
  function automatic logic is_withdrawn(
    logic [3:0] req, logic [NUM_REQUESTS-1:0] is_requested);
    for (int i = 1; i < NUM_REQUESTS; i++) begin
      if (req == REQUESTED_STATE[i]) return !is_requested[i];
    end
    return 1'b0;
  endfunction

  assert_protocol_layer_reset_req_dropped_only_by_user: assert property (
      req_made_in_reset && state_req_changes && fdi_plStateSts == STS_RESET |->
        fdi_lpLinkError ||
        has_higher_request($past(fdi_lpStateReq), effective_request) ||
        has_higher_request($past(fdi_lpStateReq), $past(effective_request)) ||
        is_withdrawn($past(fdi_lpStateReq),
                     user_request & $past(user_request)) ||
        $past(fdi_lpStateReq) == REQ_ACTIVE &&
          !($past(fdi_plInbandPres) && fdi_plInbandPres)
  );

  assert_protocol_layer_reset_req_change_through_nop: assert property (
      req_made_in_reset && state_req_changes && fdi_plStateSts == STS_RESET |->
        fdi_lpStateReq == REQ_NOP
  );

  cover_protocol_layer_reset_req_replaced: cover property (
      req_made_in_reset && fdi_lpStateReq == REQ_LINKRESET &&
        !fdi_lpLinkError ##1
      (fdi_plStateSts == STS_RESET && fdi_lpStateReq == REQ_NOP)[*1:$] ##1
      fdi_plStateSts == STS_RESET && fdi_lpStateReq == REQ_DISABLED
  );

  assert_protocol_layer_retrain_only_by_user: assert property (
      state_req_changes && fdi_lpStateReq == REQ_RETRAIN |->
        ctrl_requestRetrain || $past(ctrl_requestRetrain)
  );

  assert_protocol_layer_retrain_only_in_raw_format: assert property (
      fdi_lpStateReq == REQ_RETRAIN |-> is_raw_format
  );

  assert_protocol_layer_linkreset_only_by_user: assert property (
      state_req_changes && fdi_lpStateReq == REQ_LINKRESET |->
        ctrl_requestLinkReset || $past(ctrl_requestLinkReset)
  );

  assert_protocol_layer_disabled_only_by_user: assert property (
      state_req_changes && fdi_lpStateReq == REQ_DISABLED |->
        ctrl_requestDisable || $past(ctrl_requestDisable)
  );

  // Retrain ends only after a change of the request from NOP to Active. The
  // change is required whichever side requested the Retrain, otherwise the Link
  // would stay in Retrain.
  logic retrain_nop_seen;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst || fdi_plStateSts != STS_RETRAIN) retrain_nop_seen <= 1'b0;
    else retrain_nop_seen <= retrain_nop_seen || fdi_lpStateReq == REQ_NOP;
  end
  wire retrain_is_uninterrupted = fdi_plStateSts == STS_RETRAIN &&
    !ctrl_requestLinkReset && !ctrl_requestDisable && !ctrl_requestLinkError &&
    !fdi_lpLinkError;

  assert_protocol_layer_nop_during_retrain: assert property (
      fdi_plStateSts == STS_RETRAIN && !retrain_nop_seen |->
        s_eventually (fdi_lpStateReq == REQ_NOP || !retrain_is_uninterrupted)
  );

  assert_protocol_layer_active_req_after_retrain_nop: assert property (
      retrain_nop_seen |->
        s_eventually (fdi_lpStateReq == REQ_ACTIVE ||
                      !retrain_is_uninterrupted)
  );

  // Active directly after another request is no change from NOP and doesn't end
  // the Retrain. In the first cycle of Retrain, the request is still one that
  // was made before.
  wire is_after_retrain_entry = fdi_plStateSts == STS_RETRAIN &&
    $past(fdi_plStateSts) == STS_RETRAIN;

  assert_protocol_layer_retrain_active_req_from_nop: assert property (
      is_after_retrain_entry && state_req_changes &&
        fdi_lpStateReq == REQ_ACTIVE |->
        $past(fdi_lpStateReq) == REQ_NOP
  );

  cover_protocol_layer_other_req_withdrawn_in_retrain: cover property (
      is_after_retrain_entry && retrain_nop_seen &&
        fdi_lpStateReq == REQ_LINKRESET ##1
      (is_after_retrain_entry && fdi_lpStateReq == REQ_NOP)[*1:$] ##1
      is_after_retrain_entry && fdi_lpStateReq == REQ_ACTIVE
  );

  cover_protocol_layer_active_req_at_retrain_entry: cover property (
      link_is_active && fdi_lpStateReq == REQ_RETRAIN ##1
      fdi_plStateSts == STS_RETRAIN && fdi_lpStateReq == REQ_ACTIVE ##1
      is_after_retrain_entry && fdi_lpStateReq == REQ_NOP
  );

  cover_protocol_layer_retrain_without_user_request: cover property (
      fdi_plStateSts == STS_ACTIVE && !ctrl_requestRetrain ##1
      fdi_plStateSts == STS_RETRAIN ##[1:$]
      retrain_nop_seen && fdi_lpStateReq == REQ_ACTIVE
  );

  // Without pl_inband_pres, a request for Active starts the training, so only
  // the user may start or delay it. With pl_inband_pres, the Protocol Layer
  // requests Active without the user.
  wire is_untrained = fdi_plStateSts == STS_RESET && !fdi_plInbandPres;

  assert_protocol_layer_training_only_by_user: assert property (
      is_untrained && $past(is_untrained) && state_req_changes &&
        fdi_lpStateReq == REQ_ACTIVE |->
        ctrl_requestActive || $past(ctrl_requestActive)
  );

  cover_protocol_layer_active_req_before_inband_pres: cover property (
      is_untrained && fdi_lpStateReq == REQ_ACTIVE
  );

  cover_protocol_layer_training_delayed_by_user: cover property (
      (is_untrained && fdi_lpStateReq == REQ_NOP)[*4] ##1
      is_untrained && fdi_lpStateReq == REQ_ACTIVE
  );

  cover_protocol_layer_linkreset_twice: cover property (
      fdi_plStateSts == STS_LINKRESET && fdi_lpStateReq != REQ_LINKRESET
        ##[1:$] fdi_plStateSts == STS_RESET && fdi_lpStateReq == REQ_NOP
        ##1 fdi_plStateSts == STS_RESET && fdi_lpStateReq == REQ_LINKRESET
        ##[1:$] fdi_plStateSts == STS_LINKRESET
  );

  cover_protocol_layer_linkreset_to_active: cover property (
      link_is_active && fdi_lpStateReq == REQ_LINKRESET ##[1:$]
      fdi_plStateSts == STS_LINKRESET && fdi_lpStateReq == REQ_ACTIVE ##[1:$]
      fdi_plStateSts == STS_RESET && fdi_lpStateReq == REQ_NOP ##[1:$]
      fdi_plStateSts == STS_RESET && fdi_lpStateReq == REQ_ACTIVE ##[1:$]
      link_is_active
  );

  cover_protocol_layer_linkerror_to_active: cover property (
      link_is_active && fdi_lpLinkError ##[1:$]
      fdi_plStateSts == STS_LINKERROR && fdi_lpStateReq == REQ_ACTIVE &&
        !fdi_lpLinkError ##[1:$]
      fdi_plStateSts == STS_RESET && fdi_lpStateReq == REQ_NOP ##[1:$]
      fdi_plStateSts == STS_RESET && fdi_lpStateReq == REQ_ACTIVE ##[1:$]
      link_is_active
  );

  ////////////////////////////////////////
  // LinkError requests on lp_linkerror //
  ////////////////////////////////////////
  logic completion_last_beat;
  logic [4:0] completion_opcode;
  header_t completion_header;
  logic [63:0] completion_data;
  fdi_packet_model #(.NC(NC)) u_completion (
    .clk, .rst(dom_rst), .cfg_vld(fdi_plCfgVld), .cfg(fdi_plCfg), .first(),
    .last(completion_last_beat), .packet_in_progress(), .opcode(completion_opcode),
    .header(completion_header), .data(completion_data));
  wire header_parity_error =
    completion_last_beat && !control_parity_good(completion_header);
  wire data_parity_error = completion_last_beat &&
    !data_parity_good(completion_header, completion_data);
  wire packet_parity_error = header_parity_error || data_parity_error;
  logic packet_parity_error_seen;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      packet_parity_error_seen <= 1'b0;
    end else begin
      packet_parity_error_seen <= packet_parity_error ||
        packet_parity_error_seen && fdi_plStateSts != STS_LINKERROR;
    end
  end

  assert_protocol_layer_linkerror_sent_on_request: assert property (
      $past(ctrl_requestLinkError) |->
        fdi_lpLinkError || $past(fdi_lpLinkError)
  );

  // `lp_linkerror` is asserted for the user or for an invalid packet on pl_cfg.
  // There is one assertion for each packet type, because the parity of all
  // types together is hard to prove.
  localparam logic [2:0][4:0] COMPLETION_OPCODES =
    {CPL_DATA_64, CPL_DATA_32, CPL_NO_DATA};
  for (genvar i = 0; i < 3; i++) begin : g_packet
    assert_protocol_layer_linkerror_after_header_error: assert property (
        header_parity_error && completion_opcode == COMPLETION_OPCODES[i] |->
          s_eventually (fdi_lpLinkError || fdi_plStateSts == STS_LINKERROR)
    );

    assert_protocol_layer_linkerror_after_data_error: assert property (
        data_parity_error && completion_opcode == COMPLETION_OPCODES[i] |->
          s_eventually (fdi_lpLinkError || fdi_plStateSts == STS_LINKERROR)
    );

    // Spec sets no number of cycles. The limit is a property of this
    // design, and the two assertions above follow from it.
    assert_protocol_layer_header_error_in_time: assert property (
        header_parity_error && completion_opcode == COMPLETION_OPCODES[i] |->
          ##[0:PACKET_ERROR_MAX_CYCLES]
            (fdi_lpLinkError || fdi_plStateSts == STS_LINKERROR)
    );

    assert_protocol_layer_data_error_in_time: assert property (
        data_parity_error && completion_opcode == COMPLETION_OPCODES[i] |->
          ##[0:PACKET_ERROR_MAX_CYCLES]
            (fdi_lpLinkError || fdi_plStateSts == STS_LINKERROR)
    );
  end

  assert_protocol_layer_linkerror_has_cause: assert property (
      $rose(fdi_lpLinkError) |->
        ctrl_requestLinkError || $past(ctrl_requestLinkError) ||
        packet_parity_error || packet_parity_error_seen ||
        $past(packet_parity_error_seen)
  );

  // Without a user request, lp_linkerror reports an invalid packet and has to
  // be held until the Link is in LinkError
  logic user_linkerror_request_q;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) user_linkerror_request_q <= 1'b0;
    else user_linkerror_request_q <= ctrl_requestLinkError;
  end

  assert_protocol_layer_linkerror_held_until_state: assert property (
      $past(fdi_lpLinkError && fdi_plStateSts != STS_LINKERROR &&
            !ctrl_requestLinkError && !user_linkerror_request_q) |->
        fdi_lpLinkError || fdi_plStateSts == STS_LINKERROR
  );

  assert_protocol_layer_linkerror_held_for_user: assert property (
      $past(fdi_lpLinkError && ctrl_requestLinkError) && ctrl_requestLinkError
        |-> fdi_lpLinkError
  );

  // Otherwise the Link could never leave LinkError
  assert_protocol_layer_linkerror_released: assert property (
      fdi_plStateSts == STS_LINKERROR && fdi_lpLinkError |->
        s_eventually (!fdi_lpLinkError || ctrl_requestLinkError ||
                      packet_parity_error)
  );

  cover_protocol_layer_header_parity_error: cover property (
      header_parity_error && !data_parity_error
  );

  cover_protocol_layer_data_parity_error: cover property (
      data_parity_error && !header_parity_error &&
      completion_opcode == CPL_DATA_64
  );

  cover_protocol_layer_parity_error_after_good_packet: cover property (
      completion_last_beat && !packet_parity_error ##1
      completion_last_beat [->1] ##0 packet_parity_error
  );

  ///////////////////////////////
  // Invalid packets on pl_cfg //
  ///////////////////////////////
  // A packet with a wrong control parity or an opcode that isn't permitted has
  // to be reported for any opcode and any following beats. The control parity
  // covers the opcode, so after a parity error the length of the packet is
  // unknown, and the next valid packet starts only after a gap. These rules are
  // proven in a separate task without the assumptions of fdi_config_props on
  // opcodes and lengths.
  logic any_packet_last_beat, any_packet_in_progress, packet_framing_lost;
  logic [4:0] any_packet_opcode;
  header_t any_packet_header;
  logic [63:0] any_packet_data;
  fdi_packet_model #(.NC(NC), .ONLY_COMPLETIONS(1'b1)) u_any_packet (
    .clk, .rst(dom_rst), .cfg_vld(fdi_plCfgVld), .cfg(fdi_plCfg), .first(),
    .last(any_packet_last_beat), .packet_in_progress(any_packet_in_progress),
    .opcode(any_packet_opcode), .header(any_packet_header),
    .data(any_packet_data));
  wire any_header_parity_correct = control_parity_good(any_packet_header);
  wire any_header_parity_error =
    any_packet_last_beat && !any_header_parity_correct;
  wire any_packet_is_invalid = any_packet_last_beat &&
    !(any_header_parity_correct && is_completion(any_packet_opcode));
  wire any_opcode_not_permitted =
    any_packet_is_invalid && any_header_parity_correct;

  assume_protocol_layer_any_packet_without_gap: assume property (
      any_packet_in_progress |-> fdi_plCfgVld
  );

  assume_protocol_layer_any_packet_upper_data_zero: assume property (
      any_packet_last_beat && any_header_parity_correct &&
        any_packet_opcode == CPL_DATA_32 |->
        any_packet_data[63:32] == '0
  );
  for (genvar i = 0; i < 32; i++) begin : g_opcode
    assert_protocol_layer_invalid_packet_header_reported: assert property (
        any_header_parity_error && any_packet_opcode == 5'(i) |->
          s_eventually (fdi_lpLinkError || fdi_plStateSts == STS_LINKERROR)
    );

    // Spec sets no number of cycles. The limit is a property of this
    // design, and the assertion above follows from it.
    assert_protocol_layer_invalid_packet_header_in_time: assert property (
        any_header_parity_error && any_packet_opcode == 5'(i) |->
          ##[0:PACKET_ERROR_MAX_CYCLES]
            (fdi_lpLinkError || fdi_plStateSts == STS_LINKERROR)
    );

    // Adapter may send only completions. Any other packet is treated like a
    // parity error, even if its header parity is correct. The spec does not
    // define the reaction, so this is an interpretation.
    if (!is_completion(5'(i))) begin : g_not_allowed
      assert_protocol_layer_invalid_packet_opcode_in_time: assert property (
          any_opcode_not_permitted && any_packet_opcode == 5'(i) |->
            ##[0:PACKET_ERROR_MAX_CYCLES] (fdi_lpLinkError ||
                               fdi_plStateSts == STS_LINKERROR)
      );
    end
  end

  // Packet after the gap is decoded normally, so its data parity is checked
  // again
  wire any_data_parity_error =
    any_packet_last_beat && any_header_parity_correct &&
    !data_parity_good(any_packet_header, any_packet_data);
  for (genvar i = 0; i < 3; i++) begin : g_after_broken
    assert_protocol_layer_invalid_packet_then_data_error: assert property (
        any_data_parity_error && any_packet_opcode == COMPLETION_OPCODES[i] |->
          ##[0:PACKET_ERROR_MAX_CYCLES]
            (fdi_lpLinkError || fdi_plStateSts == STS_LINKERROR)
    );

    cover_protocol_layer_invalid_packet_then_data_error: cover property (
        any_header_parity_error ##1 !fdi_plCfgVld ##[1:$]
        fdi_plStateSts == STS_RESET && !fdi_lpLinkError ##[1:$]
        any_data_parity_error && any_packet_opcode == COMPLETION_OPCODES[i]
    );
  end

  // Beats between an invalid packet and the gap can be decoded as further
  // invalid packets. In all other cases a report requires a cause.
  logic error_cause_seen;
  wire has_error_cause =
    any_packet_is_invalid || any_data_parity_error || packet_framing_lost;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) begin
      {packet_framing_lost, error_cause_seen} <= '0;
    end else begin
      packet_framing_lost <=
        fdi_plCfgVld && (any_packet_is_invalid || packet_framing_lost);
      error_cause_seen <= has_error_cause ||
        error_cause_seen && fdi_plStateSts != STS_LINKERROR;
    end
  end

  assert_protocol_layer_invalid_packet_has_cause: assert property (
      $rose(fdi_lpLinkError) |->
        ctrl_requestLinkError || $past(ctrl_requestLinkError) ||
        has_error_cause || error_cause_seen || $past(error_cause_seen)
  );

  // Credit is returned only for a request, and FDI delivers no requests. A
  // corrupted opcode that decodes as a request must not return a credit.
  assert_protocol_layer_invalid_packet_no_credit: assert property (
      !fdi_lpCfgCrd
  );

  // Corrupted opcode implies data that is missing, or the packet has beats
  // that the opcode does not imply
  cover_protocol_layer_invalid_packet_then_gap: cover property (
      any_header_parity_error && has_data(any_packet_opcode) ##1 !fdi_plCfgVld
  );

  cover_protocol_layer_invalid_packet_then_beat: cover property (
      any_header_parity_error && !has_data(any_packet_opcode) ##1 fdi_plCfgVld
  );

  cover_protocol_layer_invalid_packet_opcode_then_gap: cover property (
      any_opcode_not_permitted ##1 !fdi_plCfgVld
  );

  cover_protocol_layer_invalid_packet_opcode_then_beat: cover property (
      any_opcode_not_permitted ##1 fdi_plCfgVld ##1 !fdi_plCfgVld
  );

  cover_protocol_layer_invalid_packet_twice: cover property (
      any_header_parity_error ##[1:$] !fdi_plCfgVld ##[1:$]
      fdi_plStateSts == STS_RESET && !fdi_lpLinkError ##[1:$]
      any_header_parity_error
  );

  ///////////////////
  // Transmit path //
  ///////////////////
  // The user holds a word until it is accepted. The user may withdraw a word
  // only in the states that require a flush, which are the states in which the
  // Link is down and the following Reset.
  wire user_may_withdraw_word = link_is_down || fdi_plStateSts == STS_RESET;

  assume_protocol_layer_user_word_held: assume property (
      @(posedge tx_clk) disable iff (tx_rst)
      mainbandTx_valid && !mainbandTx_ready |=>
        mainbandTx_valid && $stable(mainbandTx_bits_data) ||
        user_may_withdraw_word || $past(user_may_withdraw_word)
  );

  cover_protocol_layer_user_withdraws_word: cover property (
      @(posedge tx_clk) disable iff (tx_rst)
      link_is_active && mainbandTx_valid ##[1:$]
        link_is_down && mainbandTx_valid && !mainbandTx_ready
        ##1 !mainbandTx_valid ##[1:$]
        link_is_active && mainbandTx_valid && mainbandTx_ready
  );

  // No transfer is required outside Active, during a stall or after a request
  // for LinkError
  wire tx_paused = !link_is_active || !sends || fdi_plStallReq ||
    fdi_lpStallAck || fdi_lpLinkError;
  logic link_was_down;
  always_ff @(posedge clk or posedge dom_rst) begin
    if (dom_rst) link_was_down <= 1'b0;
    else link_was_down <= link_is_down;
  end

  // Block stores no word, so no change of state can lose one
  assert_protocol_layer_user_and_fdi_transfer_together: assert property (
      @(posedge tx_clk) disable iff (tx_rst)
      (mainbandTx_valid && mainbandTx_ready) ==
        (fdi_lpIrdy && fdi_lpValid && fdi_plTrdy)
  );
  word_order_props #(.WIDTH(8 * N_BYTES)) u_tx_words (
    .clk(tx_clk), .rst(tx_rst), .in_valid(mainbandTx_valid),
    .in_accepted(mainbandTx_valid && mainbandTx_ready),
    .in_bits(mainbandTx_bits_data), .out_valid(fdi_lpIrdy && fdi_lpValid),
    .out_accepted(fdi_lpIrdy && fdi_lpValid && fdi_plTrdy), .out_bits(fdi_lpData),
    .may_drop(1'b0), .restart(1'b0), .paused(tx_paused),
    .pick(start_tracking_tx));

  // Set asynchronously, because a request for LinkError can start and end
  // between two edges of the transmit clock
  logic tx_was_paused;
  always_ff @(posedge tx_clk or posedge tx_rst or posedge tx_paused) begin
    if (tx_rst) tx_was_paused <= 1'b0;
    else if (tx_paused) tx_was_paused <= 1'b1;
    else tx_was_paused <= 1'b0;
  end

  assert_protocol_layer_tx_ready_when_not_paused: assert property (
      @(posedge tx_clk) disable iff (tx_rst)
      !tx_paused && !tx_was_paused && mainbandTx_valid |->
        s_eventually (mainbandTx_ready || tx_paused || tx_was_paused ||
                      fdi_lpIrdy && fdi_lpValid && !fdi_plTrdy)
  );
  wire fdi_word_offered = fdi_lpIrdy && fdi_lpValid;

  // With a separate clock, the transmitter detects the end of Active or a stall
  // request with a delay. The delay is longer if another change came directly
  // before.
  if (!ONE_CLOCK) begin : g_ends_late
    logic active_recently, stall_free_recently, active_q, stall_acked_q,
          active_ended_unstalled_q;
    wire active = is_active(fdi_plStateSts);

    // Active ended without an acknowledged stall, because LinkError interrupted
    // it or because the state changed after the stall. If Active ends during
    // the stall, no word is offered, and none may be offered afterwards.
    wire active_ended_unstalled = !active && (active_ended_unstalled_q ||
      active_q && !(stall_acked_q && fdi_plStallReq));
    always_ff @(posedge clk or posedge dom_rst) begin
      if (dom_rst) begin
        {active_q, stall_acked_q, active_ended_unstalled_q} <= '0;
      end else begin
        {active_q, stall_acked_q, active_ended_unstalled_q} <=
          {active, fdi_plStallReq && fdi_lpStallAck, active_ended_unstalled};
      end
    end
    crossing_round_model #(.EDGES(CROSSING_EDGES)) u_active (
      .from_clk(clk), .from_rst(dom_rst), .now(active), .to_clk(tx_clk),
      .to_rst(tx_rst), .recently_high(active_recently));
    crossing_round_model #(.EDGES(CROSSING_EDGES)) u_free (
      .from_clk(clk), .from_rst(dom_rst), .now(!fdi_plStallReq),
      .to_clk(tx_clk), .to_rst(tx_rst), .recently_high(stall_free_recently));

    assert_protocol_layer_word_offered_only_in_active: assert property (
        @(posedge tx_clk) disable iff (tx_rst)
        !active && !(active_ended_unstalled && active_recently) |->
          !fdi_lpIrdy && !fdi_lpValid
    );

    // lp_irdy may stay asserted in Reset only if LinkError was entered since
    // the last Active, and only within one crossing round trip after the end of
    // Active
    logic error_q;
    wire in_reset_state = fdi_plStateSts == STS_RESET;
    wire linkerror_since_active =
      !active && (error_q || fdi_plStateSts == STS_LINKERROR);
    always_ff @(posedge clk or posedge dom_rst) begin
      if (dom_rst) error_q <= 1'b0;
      else error_q <= linkerror_since_active;
    end

    assert_protocol_layer_no_irdy_in_reset_state: assert property (
        @(posedge tx_clk) disable iff (tx_rst)
        in_reset_state && !(linkerror_since_active && active_recently) |->
          !fdi_lpIrdy
    );

    assert_protocol_layer_no_new_word_during_stall: assert property (
        @(posedge tx_clk) disable iff (tx_rst)
        !stall_free_recently |->
          !fdi_word_offered || $past(fdi_word_offered && !fdi_plTrdy)
    );

    cover_protocol_layer_word_offered_after_reset: cover property (
        @(posedge tx_clk) disable iff (tx_rst)
        fdi_word_offered ##[1:$] in_reset_state ##[1:$] fdi_word_offered
    );

    cover_protocol_layer_word_offered_in_linkerror: cover property (
        @(posedge tx_clk) disable iff (tx_rst)
        fdi_plStateSts == STS_LINKERROR && fdi_word_offered
    );

    cover_protocol_layer_word_offered_in_reset: cover property (
        @(posedge tx_clk) disable iff (tx_rst)
        in_reset_state && fdi_word_offered
    );

    cover_protocol_layer_word_offered_after_stall: cover property (
        @(posedge tx_clk) disable iff (tx_rst)
        fdi_plStateSts == STS_RETRAIN && fdi_word_offered && !fdi_plTrdy ##1
        fdi_plStateSts == STS_RETRAIN && !fdi_word_offered ##[1:$]
        link_is_active && fdi_word_offered && fdi_plTrdy
    );

    // Active ends and is entered again before the transmitter detects the end.
    // The transmitter withdraws the offer in the new Active state and transmits
    // the word later in that state.
    property p_offer_withdrawn;
      logic [8*N_BYTES-1:0] word;
      @(posedge tx_clk) disable iff (tx_rst)
      link_is_active throughout (
        (fdi_word_offered && !fdi_plTrdy, word = fdi_lpData) ##1
        !fdi_word_offered ##[1:$]
        fdi_word_offered && fdi_plTrdy && fdi_lpData == word);
    endproperty

    cover_protocol_layer_offer_withdrawn: cover property (p_offer_withdrawn);
  end
  if (!ONE_CLOCK) begin : g_tx_opens
    // assert_protocol_layer_tx_ready_when_not_paused follows from this
    // assertion. The transmitter is ready after one crossing round trip without
    // a pause, where a reset counts as a pause.
    logic paused_recently;
    crossing_round_model #(.EDGES(CROSSING_EDGES)) u_paused (
      .from_clk(clk), .from_rst(1'b0), .now(tx_paused || dom_rst),
      .to_clk(tx_clk), .to_rst(tx_rst), .recently_high(paused_recently));

    assert_protocol_layer_tx_ready_after_round_trip: assert property (
        @(posedge tx_clk) disable iff (tx_rst)
        mainbandTx_valid && !paused_recently |->
          mainbandTx_ready || fdi_word_offered
    );
  end

  // Register samples the stall request, so a word may still start in the
  // cycle after the request rises
  if (ONE_CLOCK) begin : g_stall_word
    cover_protocol_layer_word_starts_after_stall_req: cover property (
        $past($rose(fdi_plStallReq)) &&
        $past(!fdi_word_offered || fdi_plTrdy) && fdi_word_offered
    );
  end

  cover_protocol_layer_tx_word_held_through_retrain: cover property (
      @(posedge tx_clk) disable iff (tx_rst)
      link_is_active && mainbandTx_valid && !mainbandTx_ready ##1
      link_is_active ##[1:$]
      fdi_plStateSts == STS_RETRAIN ##[1:$]
      link_is_active && fdi_word_offered && fdi_plTrdy
  );

  cover_protocol_layer_tx_while_receiver_closes: cover property (
      @(posedge tx_clk) disable iff (tx_rst)
      fdi_word_offered && fdi_plTrdy && $fell(fdi_lpRxActiveSts)
  );

  //////////////////
  // Receive path //
  //////////////////
  // In Raw Format a word with `pl_error` isn't forwarded to the user.
  //
  // LinkReset, Disabled and LinkError may discard words until FDI has left the
  // state and the receiver has closed and opened again. After that no word may
  // be lost, independent of the receive clock edge on which it arrives.
  logic rx_loss_allowed_q, rx_closed_seen, rx_active_sts_q;
  wire rx_is_open = fdi_plRxActiveReq && fdi_lpRxActiveSts;
  wire rx_is_closed = !fdi_plRxActiveReq && !fdi_lpRxActiveSts;
  wire rx_is_opening = fdi_lpRxActiveSts && !rx_active_sts_q;
  wire rx_loss_allowed = link_is_down ||
    rx_loss_allowed_q && !(rx_closed_seen && rx_is_opening);
  always_ff @(posedge clk or posedge dom_rst)
    if (dom_rst) begin
      {rx_loss_allowed_q, rx_closed_seen, rx_active_sts_q} <= '0;
    end else begin
      rx_loss_allowed_q <= rx_loss_allowed;
      rx_closed_seen <= rx_is_closed ||
        rx_closed_seen && !(link_is_down && !link_was_down);
      rx_active_sts_q <= fdi_lpRxActiveSts;
    end
`ifdef HAS_FLIT_FORMATS

  // User builds the flits, and the Protocol Layer forwards them unchanged.
  // Bits 7 and 6 of a header of Formats 3 to 6 may never be 00b, which would
  // make it a NOP. This is assumed for the user and asserted on FDI.
  localparam int BEATS = N_BYTES < 256 ? 256 / N_BYTES : 1;
  localparam int END_HEADER = 236;
  logic [7:0] tx_place;
  always_ff @(posedge tx_clk or posedge tx_rst) begin
    if (tx_rst) tx_place <= '0;
    else if (!link_is_active) tx_place <= '0;
    else if (fdi_lpIrdy && fdi_lpValid && fdi_plTrdy) begin
      tx_place <= int'(tx_place) == BEATS - 1 ? '0 : tx_place + 1'b1;
    end
  end
  function automatic logic is_nop(input logic [8*N_BYTES-1:0] word);
    if (!is_flit || negotiated_format == 4'd2) return 1'b0;
    if (negotiated_format != 4'd3) return tx_place == 0 && word[7:6] == 2'b00;
    return int'(tx_place) == END_HEADER / N_BYTES &&
      word[8*(END_HEADER%N_BYTES)+6+:2] == 2'b00;
  endfunction

  assume_protocol_layer_user_sends_no_nop_header: assume property (
      @(posedge tx_clk) disable iff (tx_rst)
      mainbandTx_valid |-> !is_nop(mainbandTx_bits_data)
  );

  assert_protocol_layer_no_nop_header_on_fdi: assert property (
      @(posedge tx_clk) disable iff (tx_rst)
      fdi_lpValid |-> !is_nop(fdi_lpData)
  );

  // Word with an error is dropped, but not in a flit format. The flit would
  // lose its alignment, and the verdict covers the error there.
  wire rx_word = fdi_plValid && !(fdi_plError && !is_flit_format(negotiated_format));

  assert_protocol_layer_rx_verdict_forwarded_unchanged: assert property (
      @(posedge rx_clk) disable iff (rx_rst)
      {mainbandRxFlit_end, mainbandRxFlit_drop, mainbandRxFlit_cancel} ==
      {fdi_plFlit_end, fdi_plFlit_drop, fdi_plFlit_cancel}
  );

  cover_protocol_layer_rx_error_in_dropped_flit: cover property (
      @(posedge rx_clk) disable iff (rx_rst)
      fdi_plError && mainbandRx_valid && mainbandRxFlit_drop
  );
`else
  wire rx_word = fdi_plValid && !fdi_plError;
`endif

  // Set asynchronously, because the receive clock may be parked during the
  // entire sequence
  logic rx_words_discarded;
  always_ff @(posedge rx_clk or posedge rx_rst or posedge rx_loss_allowed) begin
    if (rx_rst) rx_words_discarded <= 1'b0;
    else if (rx_loss_allowed) rx_words_discarded <= 1'b1;
    else rx_words_discarded <= 1'b0;
  end
  word_order_props #(.WIDTH(8 * N_BYTES)) u_rx_words (
    .clk(rx_clk), .rst(rx_rst), .in_valid(rx_word),
    .in_accepted(rx_word),
    .in_bits(fdi_plData), .out_valid(mainbandRx_valid),
    .out_accepted(mainbandRx_valid), .out_bits(mainbandRx_bits_data),
    .may_drop(rx_loss_allowed),
    .restart(rx_words_discarded && !rx_loss_allowed),
    .paused(1'b0), .pick(start_tracking_rx));

  // Receive path adds no latency. The assertions on the word order alone
  // would permit a delay.
  assert_protocol_layer_rx_word_in_same_cycle: assert property (
      @(posedge rx_clk) disable iff (rx_rst)
      rx_word && !rx_loss_allowed |->
        mainbandRx_valid && mainbandRx_bits_data == fdi_plData
  );
  if (!ONE_CLOCK) begin : g_rx_first_edge
    // Receive clock may be parked while the receiver opens
    logic rx_open_q;
    always_ff @(posedge rx_clk or posedge rx_rst) begin
      if (rx_rst) rx_open_q <= 1'b0;
      else rx_open_q <= fdi_lpRxActiveSts;
    end
    property p_first_word_after_open;
      logic [8*N_BYTES-1:0] word;
      @(posedge rx_clk) disable iff (rx_rst)
      fdi_lpRxActiveSts && !rx_open_q && !fdi_plValid ##1
      (rx_word, word = fdi_plData) ##0
      (1'b1 or ##1 !fdi_plValid [*1:$]) ##0
      mainbandRx_valid && mainbandRx_bits_data == word;
    endproperty

    cover_protocol_layer_rx_word_on_first_edge: cover property (
        p_first_word_after_open
    );

    // Receive clock is parked in LinkReset after the complete receive side
    // has detected the state. FDI leaves the state and the receiver opens
    // without a receive clock edge. A word is present on the first edge after
    // that, or on the second one.
    localparam int MIN_OPEN_CYCLES = 4;
    logic [2:0] cycles_open;
    always_ff @(posedge clk or posedge dom_rst) begin
      if (dom_rst) cycles_open <= '0;
      else if (!rx_is_open || rx_loss_allowed) cycles_open <= '0;
      else if (cycles_open != 3'(MIN_OPEN_CYCLES)) begin
        cycles_open <= cycles_open + 1'b1;
      end
    end
    for (genvar i = 0; i < 2; i++) begin : g_parked
      property p_word_after_parked_clock;
        logic [8*N_BYTES-1:0] word;
        @(posedge rx_clk) disable iff (rx_rst)
        (fdi_plStateSts == STS_LINKRESET && link_was_down &&
         rx_is_closed)[*5] ##1
        cycles_open == 3'(MIN_OPEN_CYCLES) ##i
        (link_is_active && rx_word, word = fdi_plData) ##0
        (1'b1 or ##1 !fdi_plValid [*1:$]) ##0
        mainbandRx_valid && mainbandRx_bits_data == word;
      endproperty

      cover_protocol_layer_rx_word_after_parked_clock: cover property (
          p_word_after_parked_clock
      );
    end
  end

  // Receiver opens before the state status reports Active
  cover_protocol_layer_rx_word_in_reset_state: cover property (
      @(posedge rx_clk)
      fdi_plStateSts == STS_RESET && mainbandRx_valid
  );

  cover_protocol_layer_rx_word_in_retrain: cover property (
      @(posedge rx_clk)
      fdi_plStateSts == STS_RETRAIN && mainbandRx_valid
  );

  cover_protocol_layer_rx_word_in_pmnak: cover property (
      @(posedge rx_clk)
      fdi_plStateSts == STS_PMNAK && mainbandRx_valid
  );

  // Active.PMNAK is a substate of Active. The receiver may stay open on the
  // transition to Active.PMNAK, and closes there before the Link goes down or
  // retrains.
  cover_protocol_layer_pmnak_with_receiver_open: cover property (
      fdi_plStateSts == STS_ACTIVE && rx_is_open ##1
      fdi_plStateSts == STS_PMNAK && rx_is_open
  );
  localparam int NUM_EXIT_STATES = 3;
  localparam logic [NUM_EXIT_STATES-1:0][3:0] EXIT_STATE = {
    STS_DISABLED, STS_LINKRESET, STS_RETRAIN};
  for (genvar i = 0; i < NUM_EXIT_STATES; i++) begin : g_refusal
    cover_protocol_layer_pmnak_exit: cover property (
        fdi_plStateSts == STS_PMNAK && rx_is_open ##1
        fdi_plStateSts == STS_PMNAK [*1:$] ##1 fdi_plStateSts == EXIT_STATE[i]
    );
  end

  cover_protocol_layer_rx_word_error_between_words: cover property (
      @(posedge rx_clk)
      rx_word ##1 fdi_plValid && fdi_plError ##1
      rx_word
  );

  // Error reports. The rising edge of an error signal is the event, independent
  // of the pulse length. Signals of the control clock domain are forwarded
  // combinationally.
  //
  // There is a correctable, a nonfatal and a fatal report, each with its
  // enable. In Raw Format `pl_error` is one source of the correctable report.
  // It also has a separate report, `status_errUncorrectable`.
  localparam int NUM_REPORTS = 3;

  // With a separate receive clock, pl_error is checked separately
  wire [NUM_REPORTS-1:0] error_pin = {
    fdi_plTrainError, fdi_plNfError, fdi_plCError || ONE_CLOCK && fdi_plError};
  wire [NUM_REPORTS-1:0] report_enable = {
    ctrl_fatalProtoReport, ctrl_nonFatalProtoReport, ctrl_corrProtoReport};
  wire [NUM_REPORTS-1:0] report = {
    status_fdiFatalError, status_fdiNonFatalError, status_errCorrectable};
  for (genvar i = 0; i < NUM_REPORTS; i++) begin : g_report
    wire enabled_error = error_pin[i] && report_enable[i];

    // Report is asserted in every cycle in which the error signal is
    // asserted, as a log with a sticky bit requires. Two consecutive errors
    // produce one rising edge.
    assert_protocol_layer_error_reported: assert property (
        enabled_error |-> report[i]
    );
    if (ONE_CLOCK || i != 0) begin : g_true
      assert_protocol_layer_report_has_error: assert property (
          report[i] |-> enabled_error
      );
    end

    cover_protocol_layer_error_reported_twice: cover property (
        $rose(report[i]) ##[1:$] $rose(report[i])
    );
  end
  if (ONE_CLOCK) begin : g_bad_word
    assert_protocol_layer_word_error_reported: assert property (
        fdi_plError |-> status_errUncorrectable
    );

    assert_protocol_layer_word_error_report_has_event: assert property (
        status_errUncorrectable |-> fdi_plError
    );

    cover_protocol_layer_error_without_valid_word: cover property (
        fdi_plError && !fdi_plValid && status_errUncorrectable
    );

    cover_protocol_layer_cerror_after_word_error: cover property (
        fdi_plError && !fdi_plCError ##1 !fdi_plError && fdi_plCError &&
        status_errCorrectable
    );
  end else begin : g_bad_word_crosses
    // Event is a rising edge of pl_error. A free input selects one event, so
    // a result for the tracked event holds for every event. The report of the
    // tracked event has to start after the event. A report that is already
    // visible belongs to an earlier event.
    logic error_q, error_tracked, error_tracked_q, uncorrectable_report_q;
    wire error_event = fdi_plError && !error_q;
    always_ff @(posedge rx_clk or posedge rx_rst) begin
      if (rx_rst) begin
        {error_q, error_tracked} <= '0;
      end else begin
        error_q <= fdi_plError;
        error_tracked <= error_tracked || error_event && start_tracking_error;
      end
    end
    always_ff @(posedge clk or posedge dom_rst) begin
      if (dom_rst) error_tracked_q <= 1'b0;
      else error_tracked_q <= error_tracked;
    end

    assert_protocol_layer_word_error_reported: assert property (
        disable iff (dom_rst)
        error_tracked && !error_tracked_q |=>
          s_eventually $rose(status_errUncorrectable)
    );

    // Event is also reported as correctable, where a report of pl_cerror
    // may already be visible
    assert_protocol_layer_word_error_logged: assert property (
        disable iff (dom_rst)
        error_tracked && !error_tracked_q |=>
          s_eventually (status_errCorrectable || !ctrl_corrProtoReport)
    );

    // The following limits are properties of this design, and the two
    // assertions above follow from them. The count starts with the tracked
    // event and counts control clock cycles.
    logic [2:0] cycles_since_error;
    logic tracked_error_reported, tracked_error_logged;
    always_ff @(posedge clk or posedge dom_rst) begin
      if (dom_rst) begin
        {cycles_since_error, tracked_error_reported, tracked_error_logged} <=
          '0;
      end else begin
        if (error_tracked && cycles_since_error != '1) begin
          cycles_since_error <= cycles_since_error + 1'b1;
        end
        if (cycles_since_error != '0) begin
          tracked_error_reported <= tracked_error_reported ||
            status_errUncorrectable && !uncorrectable_report_q;
          tracked_error_logged <= tracked_error_logged ||
            status_errCorrectable || !ctrl_corrProtoReport;
        end
      end
    end

    assert_protocol_layer_word_error_reported_in_time: assert property (
        disable iff (dom_rst)
        cycles_since_error > 3'(REPORT_MAX_CYCLES) |-> tracked_error_reported
    );

    assert_protocol_layer_word_error_logged_in_time: assert property (
        disable iff (dom_rst)
        cycles_since_error > 3'(REPORT_MAX_CYCLES) |-> tracked_error_logged
    );

    assert_protocol_layer_word_error_in_both_reports: assert property (
        disable iff (dom_rst)
        tracked_error_reported |-> tracked_error_logged
    );

    // Each event is reported at most once, and there is no report without an
    // event. A report consumes one of the pending events. Events in close
    // succession may share a report, so the pending events expire after a
    // period without a new event or report.
    localparam int NUM_REPORT_KINDS = 2;
    logic [2:0] error_event_count, error_event_count_q, cycles_since_activity;
    logic [NUM_REPORT_KINDS-1:0] visible_reports_q;
    logic [NUM_REPORT_KINDS-1:0][3:0] pending_reports_q, pending_reports;

    // status_errCorrectable that pl_cerror causes is excluded
    wire [NUM_REPORT_KINDS-1:0] visible_reports = {
      status_errCorrectable && !fdi_plCError, status_errUncorrectable};
    wire [NUM_REPORT_KINDS-1:0] report_starts =
      visible_reports & ~visible_reports_q;
    wire [2:0] new_event_count = error_event_count - error_event_count_q;
    wire within_report_time = new_event_count != '0 ||
      cycles_since_activity <= 3'(REPORT_MAX_CYCLES);
    always_comb begin
      for (int report_kind = 0; report_kind < NUM_REPORT_KINDS;
           report_kind++) begin
        pending_reports[report_kind] =
          cycles_since_activity <= 3'(REPORT_MAX_CYCLES) ?
          pending_reports_q[report_kind] : '0;
        pending_reports[report_kind] =
          4'(new_event_count) > ~pending_reports[report_kind] ? '1 :
          pending_reports[report_kind] + 4'(new_event_count);
      end
    end
    always_ff @(posedge rx_clk or posedge rx_rst) begin
      if (rx_rst) error_event_count <= '0;
      else if (error_event) error_event_count <= error_event_count + 1'b1;
    end
    always_ff @(posedge clk or posedge dom_rst) begin
      if (dom_rst) begin
        {uncorrectable_report_q, visible_reports_q, error_event_count_q,
         pending_reports_q} <= '0;
        cycles_since_activity <= '1;
      end else begin
        uncorrectable_report_q <= status_errUncorrectable;
        visible_reports_q <= visible_reports;
        error_event_count_q <= error_event_count;

        // Every report of an event starts on status_errUncorrectable
        if (new_event_count != '0 || report_starts[0]) begin
          cycles_since_activity <= 3'd1;
        end else if (cycles_since_activity != '1) begin
          cycles_since_activity <= cycles_since_activity + 1'b1;
        end

        // Saturated count stays saturated, otherwise it could become too low
        for (int report_kind = 0; report_kind < NUM_REPORT_KINDS;
             report_kind++) begin
          pending_reports_q[report_kind] <= pending_reports[report_kind] -
            4'(report_starts[report_kind] &&
               !(pending_reports[report_kind] inside {'0, '1}));
        end
      end
    end

    assert_protocol_layer_word_error_report_has_event: assert property (
        disable iff (dom_rst)
        report_starts[0] |-> pending_reports[0] != '0
    );

    assert_protocol_layer_correctable_report_has_event: assert property (
        report_starts[1] |-> pending_reports[1] != '0
    );

    assert_protocol_layer_word_error_report_ends: assert property (
        disable iff (dom_rst)
        visible_reports[0] |-> within_report_time
    );

    assert_protocol_layer_correctable_report_ends: assert property (
        visible_reports[1] |-> within_report_time
    );

    assert_protocol_layer_correctable_report_enabled: assert property (
        status_errCorrectable |-> ctrl_corrProtoReport
    );

    cover_protocol_layer_error_without_valid_word: cover property (
        @(posedge rx_clk)
        fdi_plError && !fdi_plValid ##1 !fdi_plError [*3]
    );

    cover_protocol_layer_word_error_reported_twice: cover property (
        $rose(status_errUncorrectable) ##[1:$] $rose(status_errUncorrectable)
    );

    cover_protocol_layer_word_error_logged_twice: cover property (
        !fdi_plCError throughout
        ($rose(status_errCorrectable) ##[1:$] $rose(status_errCorrectable))
    );
  end

  // Status outputs. Each follows its FDI signal in the same or the next cycle.

  assert_protocol_layer_link_state_visible: assert property (
      status_linkState inside {fdi_plStateSts, $past(fdi_plStateSts)}
  );

  assert_protocol_layer_recenter_visible: assert property (
      status_phyInRecenter inside {fdi_plPhyInRecenter,
                                   $past(fdi_plPhyInRecenter)}
  );

  assert_protocol_layer_power_state_visible: assert property (
      {status_phyInL1, status_phyInL2} inside {
        {fdi_plPhyInL1, fdi_plPhyInL2}, $past({fdi_plPhyInL1, fdi_plPhyInL2})}
  );

  assert_protocol_layer_speed_mode_visible: assert property (
      status_speedmode inside {fdi_plSpeedmode, $past(fdi_plSpeedmode)}
  );

  assert_protocol_layer_max_speed_mode_visible: assert property (
      status_maxSpeedmode inside {fdi_plMaxSpeedmode,
                                  $past(fdi_plMaxSpeedmode)}
  );

  assert_protocol_layer_link_width_visible: assert property (
      status_lnkCfg inside {fdi_plLnkCfg, $past(fdi_plLnkCfg)}
  );

  assert_protocol_layer_stalled_has_stall: assert property (
      status_stalled |-> fdi_plStallReq || fdi_lpStallAck ||
        $past(fdi_plStallReq || fdi_lpStallAck)
  );

  assert_protocol_layer_stall_visible: assert property (
      fdi_lpStallAck [*2] |-> status_stalled || $past(status_stalled)
  );

  cover_protocol_layer_stall_ends: cover property (
      status_stalled ##[1:$] !status_stalled
  );

  //////////////////////////
  // Reset during traffic //
  //////////////////////////
  cover_protocol_layer_reset_during_traffic: cover property (
      disable iff (1'b0)
      link_is_active && fdi_word_offered ##1 dom_rst ##[1:$]
      !dom_rst && link_is_active && fdi_word_offered
  );

  cover_protocol_layer_wake_req_held_in_active: cover property (
      link_is_active && fdi_lpWakeReq && fdi_plWakeAck
  );

endmodule

// RDIController with every input free

module rdi_controller_fv
  import verif_cfg_pkg::*, spec_ltsm_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic [3:0] rdi_plStateSts,
  input logic [3:0] rdi_lpStateReq,
  input logic rdi_plStallReq,
  input logic rdi_lpStallAck,
  input logic rdi_plClkReq,
  input logic rdi_lpClkAck,
  input logic trdyEnable,
  input logic linkErrorHold,
  input logic internalReset,
  input logic internalLinkError,
  input logic internalRetrainRequest,
  input logic trainingTimeout,
  input logic handshakeTimedOut,
  input logic stallRspReceived,
  input logic [2:0] sbTxCount_taken,
  input logic [2:0] sbTxCount_left,
  input logic liveLinkTimeout,
  input logic adapterTimeout,
  input logic trdyOpen,
  input logic rxHold,
  input logic txHold,
  input logic rxShut,
  input logic rxDrop,
  input logic [23:0] handshakeTimeout,
  input logic [23:0] linkErrorMin,
  input logic rdi_lpWakeReq,
  input logic rdi_plWakeAck,
  input logic ungateClocks,
  input logic stallDrain,
  input logic remoteLinkErrorRequest,
  input logic remoteOnlyLinkError,
  input logic rdi_plInbandPres,
  input logic cfgSidebandActive,
  input logic cfgClockReady,
  input logic [3:0] ltsmState,
  input logic sidebandDown,
  input logic downMovePending,

  // High while a PMNAK is pending, which also holds off the LTSM's words
  input logic pmAnswerOpen,
  input logic plPhyInRecenter,
  input logic sbLaneIo_tx_ready,
  input logic sbLaneIo_tx_valid,
  input logic [127:0] sbLaneIo_tx_bits_data,
  input logic sbLaneIo_rx_ready,
  input logic sbLaneIo_rx_valid,
  input logic [127:0] sbLaneIo_rx_bits_data,

  // Left unconnected, so the formal tool picks when the Adapter offers a word
  input logic lp_offer
);

  default clocking cb @(posedge clk); endclocking

  // Domain reset may occur at any time. Both sides of RDI share it, and every
  // signal is 0 after it, which the asserts below check one cycle later. A
  // reset moves RDI from any state, so the other rules skip that cycle, whose
  // past is the reset.
  logic rst_q;
  always_ff @(posedge clk) rst_q <= rst;
  wire rst_out = rst || rst_q;
  default disable iff (rst_out);

  assert_rdi_ctrl_reset_state_is_reset: assert property (disable iff (rst)
    rst_q |-> rdi_plStateSts == 4'h0);

  assert_rdi_ctrl_reset_no_stall_req: assert property (disable iff (rst)
    rst_q |-> !rdi_plStallReq);

  assert_rdi_ctrl_reset_no_clk_req: assert property (disable iff (rst)
    rst_q |-> !rdi_plClkReq);

  assert_rdi_ctrl_reset_no_wake_ack: assert property (disable iff (rst)
    rst_q |-> !rdi_plWakeAck);

  assert_rdi_ctrl_reset_no_inband_pres: assert property (disable iff (rst)
    rst_q |-> !rdi_plInbandPres);

  // Adapter leaves the same reset. Its lp_wake_req may be tied to 1, which
  // the wake handshake below allows for.
  assume_rdi_ctrl_adapter_outputs_reset: assume property (disable iff (rst)
    rst_q |-> rdi_lpStateReq == 4'h0 && !rdi_lpStallAck && !rdi_lpClkAck);

  cover_rdi_ctrl_mid_reset: cover property (disable iff (1'b0)
    $fell(rst) ##[1:$] rst ##[1:$] !rst);

  // Gate of pl_trdy, which logical_phy assumes
  rdi_trdy_gate_props #(.RDI_IS_DUT(1'b1)) u_trdy (
    .clk, .rst, .rdi_state(rdi_plStateSts), .stall_req(rdi_plStallReq),
    .trdy_enable(trdyEnable), .trdy_open(trdyOpen));

  // Mainband transmitter stops before LinkError, which logical_phy assumes
  rdi_tx_hold_props #(.RDI_IS_DUT(1'b1)) u_tx_hold (
    .clk, .rst, .rdi_state(rdi_plStateSts),
    .fatal(internalLinkError || linkErrorHold), .tx_hold(txHold),
    .rx_drop(rxDrop));

  // pl_state_sts, which link_training_sm assumes
  rdi_status_props #(.RDI_IS_DUT(1'b1), .HAS_POWER_STATES(1'b0)) u_sts (
    .clk, .rst, .rdi_state(rdi_plStateSts));

  // Guarantees on states and requests that the Adapter relies on. It needs 14
  // cycles between two entries to Retrain, see
  // assert_rdi_phy_min_retrain_spacing.
  rdi_phy_props #(
    .HAS_DATA_RULES(1'b0), .HAS_WAIT_RULES(1'b0), .MIN_RETRAIN_SPACING(14),
    .MIN_RETRAIN_CYCLES(6)
  ) u_phy (
    .clk, .rst, .tx_clk(clk), .tx_rst(rst), .rx_clk(clk), .rx_rst(rst),
    .rdi_state(rdi_plStateSts), .inband_pres(rdi_plInbandPres), .trdy('0),
    .valid('0), .error('0), .trainerror('0), .cerror('0), .nferror('0),
    .phyinrecenter(plPhyInRecenter), .max_speedmode('0),
    .lnk_cfg('0), .stall_req(rdi_plStallReq), .stall_ack(rdi_lpStallAck),
    .clk_req(rdi_plClkReq), .clk_ack(rdi_lpClkAck),
    .lp_state_req(rdi_lpStateReq), .lp_linkerror(linkErrorHold),
    .lp_offer('0), .link_error_min(linkErrorMin));

  // Accepted sideband packets, which logical_phy assumes
  rdi_sb_claim_props #(.RDI_IS_DUT(1'b1)) u_sb_claim (
    .clk, .rst, .rx_ready(sbLaneIo_rx_ready),
    .rx_valid(sbLaneIo_rx_valid),
    .rx_data(sbLaneIo_rx_bits_data));

  rdi_stall_props #(.RDI_IS_DUT(1'b1)) u_stall (
    .clk, .rst, .rdi_state(rdi_plStateSts), .req(rdi_plStallReq),
    .ack(rdi_lpStallAck));

  localparam logic [3:0] STATE_RESET = 4'h0, STATE_ACTIVE = 4'h1,
      STATE_PMNAK = 4'h3,
    STATE_LINKRESET = 4'h9, STATE_LINKERROR = 4'ha, STATE_RETRAIN = 4'hb,
    STATE_DISABLED = 4'hc;
  localparam logic [3:0] REQ_NOP = 4'h0, REQ_ACTIVE = 4'h1, REQ_L1 = 4'h4,
    REQ_L2 = 4'h8;

  // RDI Link Management messages, identified by opcode, MsgCode and MsgSubcode
  localparam logic [4:0] OPCODE_MSG_NO_DATA = 5'b10010;
  localparam logic [7:0] MSGCODE_REQ = 8'h01, MSGCODE_RESP = 8'h02,
      SUBCODE_ACTIVE = 8'h01;
  function automatic logic is_msg(
      logic [127:0] w, logic [7:0] code, logic [7:0] sub);
    return w[4:0] == OPCODE_MSG_NO_DATA && w[21:14] == code && w[39:32] == sub;
  endfunction
  wire tx_accepted = sbLaneIo_tx_valid && sbLaneIo_tx_ready;
  wire rx_accepted = sbLaneIo_rx_valid && sbLaneIo_rx_ready;

  // Every message goes from the local PHY to the remote PHY, with reserved
  // fields at 0
  assert_rdi_ctrl_tx_msg_header_defined: assert property (
      tx_accepted |-> sbLaneIo_tx_bits_data[13:5] == '0 &&
        sbLaneIo_tx_bits_data[28:22] == '0 &&
        sbLaneIo_tx_bits_data[31:29] == 3'b010 &&
        sbLaneIo_tx_bits_data[58:56] == 3'b110 &&
        sbLaneIo_tx_bits_data[61:59] == '0
  );

  // Messages have no data, so they are also valid in the RAW mode of the
  // sideband
  phy_message_props #(.HAS_RAW(1'b0)) u_message_packet (
    .clk, .rst, .packet_mode(1'b1), .valid(sbLaneIo_tx_valid),
    .word(sbLaneIo_tx_bits_data));
  phy_message_props #(.HAS_PACKET(1'b0)) u_message_raw (
    .clk, .rst, .packet_mode(1'b0), .valid(sbLaneIo_tx_valid),
    .word(sbLaneIo_tx_bits_data));
  wire tx_active_req = tx_accepted && is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ,
                                         SUBCODE_ACTIVE);
  wire tx_active_resp = tx_accepted &&
      is_msg(sbLaneIo_tx_bits_data, MSGCODE_RESP,
                                         SUBCODE_ACTIVE);
  wire rx_active_req = rx_accepted && is_msg(sbLaneIo_rx_bits_data, MSGCODE_REQ,
                                         SUBCODE_ACTIVE);

  // Stall is not a response, and neither is a value that the spec doesn't
  // list
  wire rx_active_resp = rx_accepted &&
      is_msg(sbLaneIo_rx_bits_data, MSGCODE_RESP,
                                         SUBCODE_ACTIVE) &&
    sbLaneIo_rx_bits_data[55:40] == '0;

  // Active Entry handshake is performed again for every entry. It restarts
  // in any status from which an entry cannot begin, and while the sideband is
  // down, which is where every bring up starts. Active.PMNAK is part of Active,
  // so leaving it needs no handshake.
  wire in_active = rdi_plStateSts inside {STATE_ACTIVE, STATE_PMNAK};
  wire link_down = ltsmState inside {LT_RESET, LT_TRAINERROR};

  // Sideband is down in RESET, and in a TRAINERROR that was entered from
  // RESET, as link_training_sm proves
  logic [3:0] ltsm_state_q;
  logic trainerror_from_reset_q;
  wire trainerror_from_reset = ltsmState == LT_TRAINERROR &&
                  (ltsm_state_q == LT_RESET || trainerror_from_reset_q);
  always_ff @(posedge clk) begin
    ltsm_state_q <= rst ? LT_RESET : ltsmState;
    trainerror_from_reset_q <= !rst && trainerror_from_reset;
  end
  wire sideband_down = ltsmState == LT_RESET || trainerror_from_reset;

  // Local Rsp.Active counts as sent once it has left the die, as it may
  // wait in the sideband behind packets of the Adapter. A remote that repeats
  // its request has received the first response by then.
  sideband_tx_count_props #(.COUNTER_IS_DUT(1'b0)) u_tx_count (
    .clk, .rst, .takes(tx_accepted), .leaves(1'b0),
    .taken(sbTxCount_taken), .left(sbTxCount_left));
  logic active_resp_given, active_resp_pending, active_resp_received;
  sideband_tx_way_model u_rsp_way (
    .clk, .rst, .gives(tx_active_resp && !active_resp_given),
    .taken(sbTxCount_taken), .left(sbTxCount_left),
        .word_pending(active_resp_pending));
  wire active_resp_sent = active_resp_given && !active_resp_pending;
  always_ff @(posedge clk) begin
    if (rst || sideband_down ||
        !(rdi_plStateSts inside {STATE_RESET, STATE_RETRAIN})) begin
      active_resp_given <= 1'b0;
      active_resp_received <= 1'b0;
    end else begin
      if (tx_active_resp) active_resp_given <= 1'b1;
      if (rx_active_resp) active_resp_received <= 1'b1;
    end
  end

  // Adapter's Active request counts in Reset only after a NOP there
  logic nop_in_reset, active_after_nop;
  always_ff @(posedge clk) begin
    if (rst || rdi_plStateSts != STATE_RESET) begin
      nop_in_reset <= 1'b0;
      active_after_nop <= 1'b0;
    end else begin
      if (rdi_lpStateReq == REQ_NOP) nop_in_reset <= 1'b1;
      if (nop_in_reset && rdi_lpStateReq == REQ_ACTIVE) begin
        active_after_nop <= 1'b1;
      end
    end
  end

  // The same in a Retrain entered from Active
  logic retrain_from_active, retrain_nop_seen, retrain_active_after_nop;
  always_ff @(posedge clk) begin
    if (rst || rdi_plStateSts != STATE_RETRAIN) begin
      retrain_from_active <= in_active;
      retrain_nop_seen <= 1'b0;
      retrain_active_after_nop <= 1'b0;
    end else begin
      if (rdi_lpStateReq == REQ_NOP) retrain_nop_seen <= 1'b1;
      if (retrain_nop_seen && rdi_lpStateReq == REQ_ACTIVE) begin
        retrain_active_after_nop <= 1'b1;
      end
    end
  end

  // Req.Active and Rsp.Active are sent only once that request has been sampled.
  // The edge that samples it may also pass the message to the sideband, which
  // serializes it afterwards. In Active the Adapter has already requested it.
  wire active_requested_in_reset = active_after_nop ||
    nop_in_reset && rdi_lpStateReq == REQ_ACTIVE;
  wire active_requested_in_retrain = retrain_active_after_nop ||
    (retrain_nop_seen || !retrain_from_active) && rdi_lpStateReq == REQ_ACTIVE;
  wire active_requested = in_active ||
    rdi_plStateSts == STATE_RESET && active_requested_in_reset ||
    rdi_plStateSts == STATE_RETRAIN && active_requested_in_retrain;

  // Req.Active received after the sample is still answered if RDI has gone
  // down since, and then the response starts no entry
  logic late_active_resp_allowed;
  always_ff @(posedge clk) begin
    if (rst || tx_active_resp || sideband_down) begin
      late_active_resp_allowed <= 1'b0;
    end else if (rx_active_req && active_requested) begin
      late_active_resp_allowed <= 1'b1;
    end
  end

  assert_rdi_ctrl_active_req_after_adapter_asks: assert property (
      tx_active_req |-> active_requested
  );

  assert_rdi_ctrl_active_resp_after_adapter_asks: assert property (
      tx_active_resp |-> active_requested || late_active_resp_allowed &&
        !(rdi_plStateSts inside {STATE_RESET, STATE_RETRAIN})
  );

  // RDI must turn Active once both responses have arrived, so the messages of
  // an entry wait until the stall of the last transition is over, which would
  // otherwise delay RDI
  wire stall_idle = !rdi_plStallReq && !rdi_lpStallAck;
  wire in_entry_state = rdi_plStateSts inside {STATE_RESET, STATE_RETRAIN};

  assert_rdi_ctrl_active_req_only_unstalled: assert property (
      tx_active_req && in_entry_state |-> stall_idle
  );

  assert_rdi_ctrl_active_resp_only_unstalled: assert property (
      tx_active_resp && in_entry_state |-> stall_idle
  );

  cover_rdi_ctrl_retrain_active_resp: cover property (
      rdi_plStateSts == STATE_RETRAIN && retrain_from_active && tx_active_resp
  );

  cover_rdi_ctrl_retrain_active_req: cover property (
      rdi_plStateSts == STATE_RETRAIN && retrain_from_active && tx_active_req
  );

  // Causes of a state change, collected since RDI entered its current state,
  // including the cycle of the change. A request counts only where the spec
  // allows it, and NOP only in Reset.
  localparam logic [3:0] REQ_LINKRESET = 4'h9, REQ_RETRAIN = 4'hb,
    REQ_DISABLE = 4'hc;
  localparam logic [7:0] SUBCODE_LINKRESET = 8'h09, SUBCODE_LINKERROR = 8'h0a,
    SUBCODE_RETRAIN = 8'h0b, SUBCODE_DISABLE = 8'h0c;
  function automatic logic rx_req(logic [7:0] sub);
    return rx_accepted && is_msg(sbLaneIo_rx_bits_data, MSGCODE_REQ, sub);
  endfunction

  // Remote request counts until a response other than Stall is sent
  function automatic logic tx_resp(logic [7:0] sub);
    return tx_accepted && is_msg(sbLaneIo_tx_bits_data, MSGCODE_RESP, sub) &&
           sbLaneIo_tx_bits_data[55:40] != 16'hffff;
  endfunction
  logic retrain_resp_owed, linkreset_resp_owed, disable_resp_owed;
  always_ff @(posedge clk) begin
    if (rst) begin
      {retrain_resp_owed, linkreset_resp_owed, disable_resp_owed} <= '0;
    end else begin
      retrain_resp_owed <= rx_req(SUBCODE_RETRAIN) ||
          retrain_resp_owed && !tx_resp(SUBCODE_RETRAIN);
      linkreset_resp_owed <= rx_req(SUBCODE_LINKRESET) ||
        linkreset_resp_owed && !tx_resp(SUBCODE_LINKRESET);
      disable_resp_owed <= rx_req(SUBCODE_DISABLE) ||
          disable_resp_owed && !tx_resp(SUBCODE_DISABLE);
    end
  end
  wire state_changed = rdi_plStateSts != $past(rdi_plStateSts);
  wire [3:0] previous_state = $past(rdi_plStateSts);

  // Active.PMNAK is part of Active, so moving between them keeps the causes
  wire state_entered = state_changed && !(in_active && $past(in_active));
  wire retrain_cause_now = rdi_lpStateReq == REQ_RETRAIN ||
      internalRetrainRequest ||
    rx_req(SUBCODE_RETRAIN) || retrain_resp_owed;

  // Local request outlasts a Retrain, but counts only if it had a cause when
  // it was sent
  logic own_req_pending, own_req_had_cause;
  logic [7:0] own_subcode;
  wire own_linkreset_pending = own_req_pending && own_req_had_cause &&
      own_subcode == SUBCODE_LINKRESET;
  wire own_disable_pending = own_req_pending && own_req_had_cause &&
      own_subcode == SUBCODE_DISABLE;

  // After its messages a move may still wait for the end of the stall, and
  // keeps its cause until then
  wire stall_busy = rdi_plStallReq || rdi_lpStallAck;
  logic linkreset_agreed, disable_agreed, own_linkreset_agreed;
  always_ff @(posedge clk) begin
    own_linkreset_agreed <= !rst && (own_linkreset_pending &&
        rx_success_resp(SUBCODE_LINKRESET) ||
      own_linkreset_agreed && stall_busy);
    linkreset_agreed <= !rst && (own_linkreset_pending &&
        rx_success_resp(SUBCODE_LINKRESET) ||
      tx_resp(SUBCODE_LINKRESET) || linkreset_agreed && stall_busy);
    disable_agreed <= !rst && (own_disable_pending &&
        rx_success_resp(SUBCODE_DISABLE) ||
      tx_resp(SUBCODE_DISABLE) || disable_agreed && stall_busy);
  end
  wire linkreset_cause_now = rdi_lpStateReq == REQ_LINKRESET ||
      rx_req(SUBCODE_LINKRESET) ||
    linkreset_resp_owed || own_linkreset_pending || linkreset_agreed;
  wire disable_cause_now = rdi_lpStateReq == REQ_DISABLE ||
      rx_req(SUBCODE_DISABLE) ||
    disable_resp_owed || own_disable_pending || disable_agreed;

  // RDI handshake pending on the Adapter, either raise or release, times out
  // into an internal LinkError. Software sets the time, where 0 means no
  // timeout.
  wire timeout_enabled = handshakeTimeout != '0;
  wire stall_handshake_open = rdi_plStallReq != rdi_lpStallAck;
  wire clk_handshake_open = rdi_plClkReq != rdi_lpClkAck;
  logic [23:0] stall_open_cycles, clk_open_cycles;
  function automatic logic [23:0] saturating_increment(logic [23:0] n);
    return n == '1 ? n : n + 24'd1;
  endfunction
  always_ff @(posedge clk) begin
    stall_open_cycles <= rst ||
        !stall_handshake_open ? '0 : saturating_increment(stall_open_cycles);
    clk_open_cycles <= rst ||
        !clk_handshake_open ? '0 : saturating_increment(clk_open_cycles);
  end

  // Edge may still arrive in the cycle in which the time expires
  wire stall_time_up = timeout_enabled && stall_open_cycles >= handshakeTimeout;
  wire clk_time_up = timeout_enabled && clk_open_cycles >= handshakeTimeout;
  wire stall_timer_expired = stall_time_up && stall_handshake_open;
  wire clk_timer_expired = clk_time_up && clk_handshake_open;
  wire linkerror_cause_now = linkErrorHold || internalLinkError ||
    rx_req(SUBCODE_LINKERROR) || handshakeTimedOut || liveLinkTimeout ||
    trainingTimeout || clk_time_up || stall_time_up;
  wire nop_now = rdi_lpStateReq == REQ_NOP;

  // Adapter's LinkReset or Disable in Reset counts only after NOP, the
  // remote's immediately
  logic retrain_cause_q, linkreset_cause_q, disable_cause_q, linkerror_cause_q,
      nop_seen;
  wire reset_linkreset_cause_now = nop_seen &&
      rdi_lpStateReq == REQ_LINKRESET ||
    rx_req(SUBCODE_LINKRESET) || linkreset_resp_owed;
  wire reset_disable_cause_now = nop_seen && rdi_lpStateReq == REQ_DISABLE ||
    rx_req(SUBCODE_DISABLE) || disable_resp_owed;
  logic reset_linkreset_cause_q, reset_disable_cause_q;
  always_ff @(posedge clk) begin
    if (rst) begin
      {retrain_cause_q, linkreset_cause_q, disable_cause_q, linkerror_cause_q,
          nop_seen} <= '0;
      {reset_linkreset_cause_q, reset_disable_cause_q} <= '0;
    end else begin
      retrain_cause_q <= retrain_cause_now || retrain_cause_q && !state_entered;
      linkreset_cause_q <= linkreset_cause_now ||
          linkreset_cause_q && !state_entered;
      disable_cause_q <= disable_cause_now || disable_cause_q && !state_entered;
      linkerror_cause_q <= linkerror_cause_now ||
          linkerror_cause_q && !state_entered;
      nop_seen <= nop_now || nop_seen && !state_entered;
      reset_linkreset_cause_q <= reset_linkreset_cause_now ||
          reset_linkreset_cause_q && !state_entered;
      reset_disable_cause_q <= reset_disable_cause_now ||
          reset_disable_cause_q && !state_entered;
    end
  end
  wire retrain_caused = $past(retrain_cause_q || retrain_cause_now) ||
      retrain_cause_now;
  wire linkreset_caused = $past(linkreset_cause_q || linkreset_cause_now) ||
      linkreset_cause_now;
  wire disable_caused = $past(disable_cause_q || disable_cause_now) ||
      disable_cause_now;
  wire linkerror_caused = $past(linkerror_cause_q || linkerror_cause_now) ||
      linkerror_cause_now;
  wire reset_linkreset_caused = $past(reset_linkreset_cause_q ||
      reset_linkreset_cause_now) ||
    reset_linkreset_cause_now;
  wire reset_disable_caused = $past(reset_disable_cause_q ||
      reset_disable_cause_now) ||
    reset_disable_cause_now;

  // Every local LinkReset or Disabled request has a cause
  wire linkreset_req_has_cause = rdi_plStateSts == STATE_RESET ?
      reset_linkreset_caused :
    linkreset_caused;
  wire disable_req_has_cause = rdi_plStateSts == STATE_RESET ?
      reset_disable_caused : disable_caused;

  assert_rdi_ctrl_down_req_has_cause: assert property (
      (tx_accepted &&
          is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ, SUBCODE_LINKRESET) |->
        linkreset_req_has_cause) and
      (tx_accepted &&
          is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ, SUBCODE_DISABLE) |->
        disable_req_has_cause)
  );

  assert_rdi_ctrl_retrain_has_cause: assert property (
      state_changed && rdi_plStateSts == STATE_RETRAIN |-> retrain_caused
  );

  assert_rdi_ctrl_linkerror_has_cause: assert property (
      state_changed && rdi_plStateSts == STATE_LINKERROR |-> linkerror_caused
  );

  assert_rdi_ctrl_linkreset_has_cause: assert property (
      state_changed && rdi_plStateSts == STATE_LINKRESET |->
        (previous_state == STATE_RESET ?
            reset_linkreset_caused : linkreset_caused)
  );

  assert_rdi_ctrl_disabled_has_cause: assert property (
      state_changed && rdi_plStateSts == STATE_DISABLED |->
        (previous_state == STATE_RESET ? reset_disable_caused : disable_caused)
  );

  // LinkError outranks every other state, so once a cause of it appears outside
  // LinkError, the next status RDI takes is LinkError
  wire linkerror_cause = rdi_plStateSts != STATE_LINKERROR && (linkErrorHold ||
    internalLinkError || handshakeTimedOut || liveLinkTimeout ||
    stall_timer_expired || clk_timer_expired || rx_req(SUBCODE_LINKERROR));
  logic linkerror_pending;
  always_ff @(posedge clk) begin
    if (rst) begin
      linkerror_pending <= 1'b0;
    end

    // Transition in this cycle was decided in the previous cycle, so a cause
    // that appears now applies to the next one
    else begin
      linkerror_pending <= linkerror_cause ||
          linkerror_pending && !state_entered;
    end
  end

  // Receive gate, which logical_phy assumes
  rdi_rx_gate_props #(.RDI_IS_DUT(1'b1)) u_rx_gate (
    .clk, .rst, .rdi_state(rdi_plStateSts), .rx_hold(rxHold), .rx_shut(rxShut),
    .link_error_due(linkerror_cause || linkerror_pending ||
        trainingTimeout && in_active),
    .training_timeout(trainingTimeout),
    .rx_drop(rxDrop));

  // Active.PMNAK counts as Active, where LinkError waits for the drain. A cause
  // is resolved once LinkError is reached, however short the stay in it.
  assert_rdi_ctrl_linkerror_is_next_state: assert property (
      state_entered && $past(linkerror_cause ||
                       linkerror_pending && rdi_plStateSts != STATE_LINKERROR) |->
        rdi_plStateSts == STATE_LINKERROR
  );

  cover_rdi_ctrl_stall_timeout_linkerror: cover property (
      stall_timer_expired && !linkErrorHold && !internalLinkError ##[1:$]
        rdi_plStateSts == STATE_LINKERROR
  );

  cover_rdi_ctrl_clk_timeout_linkerror: cover property (
      clk_timer_expired && !linkErrorHold && !internalLinkError ##[1:$]
        rdi_plStateSts == STATE_LINKERROR
  );

  // Each missing Adapter edge is reported to the error log, and nothing else is
  assert_rdi_ctrl_late_handshake_reported: assert property (
      $rose(stall_timer_expired) || $rose(clk_timer_expired) |-> adapterTimeout
  );

  assert_rdi_ctrl_timeout_report_only_when_late: assert property (
      adapterTimeout |-> $rose(stall_time_up) || $rose(clk_time_up)
  );

  cover_rdi_ctrl_late_clk_ack: cover property (
      $rose(clk_timer_expired) && !stall_handshake_open
  );

  cover_rdi_ctrl_late_stall_ack: cover property (
      $rose(stall_timer_expired) && !clk_handshake_open
  );

  // Timeout that ends a Link that is up needs pl_trainerror. It can only be a
  // stall timeout, as the clock request is acknowledged by then.
  wire link_up = rdi_plStateSts inside {STATE_ACTIVE, STATE_PMNAK,
      STATE_RETRAIN};

  assert_rdi_ctrl_late_stall_trainerror: assert property (
      link_up && stall_timer_expired |-> liveLinkTimeout
  );

  assert_rdi_ctrl_late_clk_only_when_down: assert property (
      clk_timer_expired |-> !link_up
  );

  cover_rdi_ctrl_timeout_disabled: cover property (
      !timeout_enabled && stall_handshake_open && stall_open_cycles == 24'd8
  );

  cover_rdi_ctrl_linkerror_over_lp_disabled: cover property (
      state_changed && rdi_plStateSts == STATE_LINKERROR &&
      $past(rdi_lpStateReq == 4'hc)
  );

  // Wake handshake. The Physical Layer never gates lclk, so it only returns
  // lp_wake_req as pl_wake_ack, within three cycles.
  req_ack_handshake_props #(
    .REQUESTER_IS_DUT(1'b0), .REQ_MAY_BE_TIED(1'b1)
  ) u_wake (
    .clk, .rst, .req(rdi_lpWakeReq), .ack(rdi_plWakeAck));

  assert_rdi_ctrl_wake_ack_within_bound: assert property (
      rdi_lpWakeReq |-> ##[0:3] rdi_plWakeAck
  );

  // PHY still requests lclk while the Adapter is awake, so that a chip with
  // clock gating works
  req_ack_responder_props u_wake_clk (
    .clk, .rst(rst_out), .req(rdi_lpWakeReq), .ack(rdi_plWakeAck),
    .ungate(ungateClocks), .clocks_ok(1'b1));

  // Stall performed in LinkError drains the Adapter, so pl_trdy is up while
  // pl_stallreq waits for lp_stallack there, and only then
  assert_rdi_ctrl_drain_only_in_linkerror_stall: assert property (
      stallDrain |-> rdi_plStateSts == STATE_LINKERROR && rdi_plStallReq
  );

  assert_rdi_ctrl_drains_in_linkerror_stall: assert property (
      rdi_plStateSts == STATE_LINKERROR &&
          $past(rdi_plStateSts == STATE_LINKERROR)
        && rdi_plStallReq && !rdi_lpStallAck |-> stallDrain
  );

  cover_rdi_ctrl_drains_in_linkerror_stall: cover property (stallDrain);

  // Error log records the remote's LinkError request when it arrives,
  // whether accepted or not, and only then
  assert_rdi_ctrl_remote_linkerror_logged: assert property (
      rx_req(SUBCODE_LINKERROR) |-> remoteLinkErrorRequest
  );

  assert_rdi_ctrl_linkerror_log_only_on_remote_req: assert property (
      remoteLinkErrorRequest |-> sbLaneIo_rx_valid &&
        is_msg(sbLaneIo_rx_bits_data, MSGCODE_REQ, SUBCODE_LINKERROR)
  );

  // Software may end a LinkError by clearing the error that caused it. Only the
  // remote's request can be cleared that way, so the flag that allows it is up
  // only in a LinkError that no local cause has joined since the preceding
  // status began, and it is up after an entry that only the remote could cause.
  // State Timeout Occurred is set only by a timeout that the LTSM makes fatal,
  // which arrives here as internalLinkError one cycle later, as
  // link_training_sm proves, so a training timeout by itself is only a possible
  // cause.
  wire local_linkerror_now = linkErrorHold || internalLinkError ||
      handshakeTimedOut ||
    liveLinkTimeout;
  wire handshake_time_up = clk_time_up || stall_time_up;
  wire maybe_local_linkerror_now = local_linkerror_now || trainingTimeout ||
      handshake_time_up ||
    $past(handshake_time_up);

  // Causes so far in the current window, which restarts on a transition to any
  // status but LinkError
  logic local_linkerror_q, maybe_local_linkerror_q;
  wire same_cause_window = !state_entered || rdi_plStateSts == STATE_LINKERROR;
  wire local_linkerror_seen = local_linkerror_now ||
      local_linkerror_q && same_cause_window;
  wire maybe_local_linkerror_seen = maybe_local_linkerror_now ||
      maybe_local_linkerror_q && same_cause_window;
  always_ff @(posedge clk) begin
    if (rst) begin
      {local_linkerror_q, maybe_local_linkerror_q} <= '0;
    end else begin
      {local_linkerror_q, maybe_local_linkerror_q} <= {local_linkerror_seen,
          maybe_local_linkerror_seen};
    end
  end

  // Flag is a flop, so it may remain for the cycle in which RDI leaves for
  // Reset, which is the exit that it requests anyway
  assert_rdi_ctrl_remote_only_flag: assert property (
      remoteOnlyLinkError |->
        (rdi_plStateSts == STATE_LINKERROR ||
         $past(rdi_plStateSts == STATE_LINKERROR)) &&
             !$past(local_linkerror_seen)
  );

  assert_rdi_ctrl_remote_only_flag_set: assert property (
      state_changed && rdi_plStateSts == STATE_LINKERROR &&
          !$past(maybe_local_linkerror_seen) &&
        !maybe_local_linkerror_now |-> ##[0:1] remoteOnlyLinkError
  );

  cover_rdi_ctrl_remote_only_flag: cover property (remoteOnlyLinkError);

  // Local handshake with the remote, except the one for LinkError, goes to
  // LinkError if no response arrives in time. A Stall response restarts the
  // timer of 8 ms, which software may change. A PM request may be refused, and
  // an accepted one stays open, as PM is not built. A Link that is down has no
  // remote to respond, so the wait ends. A move requested by the remote does
  // not end it, as the response is still owed. The LTSM state is an enum of
  // nine states, and RDI is reset only with the LTSM in RESET or TRAINERROR, as
  // logical_phy proves.
  assume_rdi_ctrl_ltsm_legal: assume property (ltsmState <= 4'd8);

  // LTSM starts in RESET, changes states in its own order, and enters
  // ACTIVE only once RDI is Active
  assume_rdi_ctrl_ltsm_starts_in_reset: assume property (
      disable iff (rst) rst_q |-> ltsmState == LT_RESET
  );

  assume_rdi_ctrl_ltsm_moves_in_order: assume property (
      ltsmState == ltsm_state_q || lt_arc(ltsm_state_q, ltsmState)
  );

  // While RDI is in a down state, no training ends
  assume_rdi_ctrl_no_linkinit_while_rdi_down: assume property (
      rdi_plStateSts inside {STATE_LINKRESET, STATE_DISABLED, STATE_LINKERROR} |=>
        !(ltsmState == LT_LINKINIT && ltsm_state_q != LT_LINKINIT)
  );

  assume_rdi_ctrl_ltsm_active_after_rdi_active: assume property (
      ltsmState == LT_ACTIVE && ltsm_state_q == LT_LINKINIT |->
        $past(rdi_plStateSts) == STATE_ACTIVE
  );

  // The PHY resets RDI with the LTSM in RESET. In TRAINERROR it does so only
  // after software has cleared a LinkError that only the remote caused.
  assume_rdi_ctrl_internal_reset_only_with_link_down: assume property (
      internalReset |-> ltsmState == LT_RESET ||
                        ltsmState == LT_TRAINERROR && remoteOnlyLinkError
  );

  // LTSM starts a training only once RDI is down. If it abandons a Link
  // that is up, it requests LinkError.
  assume_rdi_ctrl_rdi_down_before_training: assume property (
      ltsmState inside {LT_RESET, LT_SBINIT, LT_MBINIT} |->
        !(rdi_plStateSts inside {STATE_ACTIVE, STATE_PMNAK, STATE_RETRAIN})
  );

  assume_rdi_ctrl_trainerror_forces_linkerror: assume property (
      ltsmState == LT_TRAINERROR && ltsm_state_q == LT_TRAINERROR &&
        rdi_plStateSts inside {STATE_ACTIVE, STATE_PMNAK, STATE_RETRAIN} |->
        internalLinkError
  );

  // Training timeout while RDI is Active is always followed one clock later
  // by internalLinkError, the LTSM's request for LinkError
  assume_rdi_controller_lt_timeout_told: assume property (
      $past(trainingTimeout && in_active) && !$past(rst) |-> internalLinkError
  );

  // Link is training, or has trained and pl_inband_pres is about to rise
  assume_rdi_ctrl_phyinrecenter_while_training: assume property (
      disable iff (rst)
      plPhyInRecenter == (ltsmState inside {LT_SBINIT, LT_MBINIT, LT_MBTRAIN,
                                            LT_PHYRETRAIN} ||
                          ltsmState == LT_LINKINIT && !rdi_plInbandPres)
  );
  function automatic logic rx_resp(logic [7:0] sub);
    return rx_accepted && is_msg(sbLaneIo_rx_bits_data, MSGCODE_RESP, sub);
  endfunction
  wire tx_down_req = tx_accepted &&
    (is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ, SUBCODE_LINKRESET) ||
     is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ, SUBCODE_DISABLE));
  localparam logic [7:0] SUBCODE_PMNAK = 8'h02, SUBCODE_L1 = 8'h04,
      SUBCODE_L2 = 8'h08;
  wire tx_timed_req = tx_accepted &&
    sbLaneIo_tx_bits_data[4:0] == OPCODE_MSG_NO_DATA &&
    sbLaneIo_tx_bits_data[21:14] == MSGCODE_REQ &&
    sbLaneIo_tx_bits_data[39:32] != SUBCODE_LINKERROR;
  logic resp_awaited;
  logic [7:0] awaited_subcode;
  logic [23:0] resp_wait_cycles;
  wire awaited_resp = (rx_resp(awaited_subcode) ||
      awaited_subcode inside {SUBCODE_L1, SUBCODE_L2} &&
    rx_resp(SUBCODE_PMNAK)) &&
    sbLaneIo_rx_bits_data[55:40] inside {16'h0000, 16'hffff};
  wire awaited_stall_resp = awaited_resp &&
      sbLaneIo_rx_bits_data[55:40] == 16'hffff;

  // Remote gets the whole time, from when the local request has left the
  // die
  logic req_word_pending;
  sideband_tx_way_model u_req_way (
    .clk, .rst, .taken(sbTxCount_taken), .left(sbTxCount_left),
    .gives(tx_accepted && sbLaneIo_tx_bits_data[4:0] == OPCODE_MSG_NO_DATA &&
           sbLaneIo_tx_bits_data[21:14] == MSGCODE_REQ),
               .word_pending(req_word_pending));

  // Rsp.Active means that the remote is ready for Active. A remote that
  // requests LinkReset or Disabled is not ready, so the local request may
  // receive no response. The local timer then ends, otherwise the state that
  // both sides agreed on would turn into LinkError. A missing response has to
  // result in LinkError only for a request to go down.
  logic remote_down_requested;
  wire down_agreed = remote_down_requested ||
    rdi_plStateSts inside {STATE_LINKRESET, STATE_DISABLED};
  always_ff @(posedge clk) begin
    remote_down_requested <= !rst && !link_down && (rx_req(SUBCODE_LINKRESET) ||
      rx_req(SUBCODE_DISABLE) ||
          remote_down_requested && !(rdi_plStateSts inside
        {STATE_LINKRESET, STATE_DISABLED, STATE_LINKERROR}));
  end
  wire active_req_dropped = down_agreed && awaited_subcode == SUBCODE_ACTIVE;
  always_ff @(posedge clk) begin
    if (rst || rdi_plStateSts == STATE_LINKERROR || link_down) begin
      resp_awaited <= 1'b0;
      awaited_subcode <= '0;
      resp_wait_cycles <= '0;
    end else if (tx_timed_req) begin
      resp_awaited <= 1'b1;
      awaited_subcode <= sbLaneIo_tx_bits_data[39:32];
      resp_wait_cycles <= '0;
    end else if (resp_awaited) begin
      if (awaited_resp && !awaited_stall_resp || active_req_dropped) begin
        resp_awaited <= 1'b0;
      end
      if (awaited_stall_resp || req_word_pending) resp_wait_cycles <= '0;
      else resp_wait_cycles <= saturating_increment(resp_wait_cycles);
    end
  end

  // Timeout takes RDI to LinkError immediately, except that out of Active
  // the receive side has to close first
  wire rx_shut_pending = in_active && rxHold && !rxShut;
  logic timeout_owed;
  logic [23:0] timeout_owed_cycles;
  wire resp_timer_expired = resp_awaited && timeout_enabled &&
      resp_wait_cycles > handshakeTimeout &&
    rdi_plStateSts != STATE_LINKERROR && !link_down && !tx_timed_req &&
    !(awaited_resp && !awaited_stall_resp) && !active_req_dropped;
  always_ff @(posedge clk) begin
    timeout_owed <= !rst && rdi_plStateSts != STATE_LINKERROR &&
        (timeout_owed || resp_timer_expired);
    timeout_owed_cycles <= rst || rdi_plStateSts == STATE_LINKERROR ||
        rx_shut_pending ||
      !(timeout_owed ||
          resp_timer_expired) ? '0 : saturating_increment(timeout_owed_cycles);
  end

  assert_rdi_ctrl_resp_timeout_reaches_linkerror: assert property (
      rdi_plStateSts == STATE_LINKERROR ||
      timeout_owed_cycles <= (in_active ? 24'd2 : 24'd1)
  );

  cover_rdi_ctrl_resp_timeout: cover property (
      resp_awaited && resp_wait_cycles == handshakeTimeout ##1
        rdi_plStateSts == STATE_LINKERROR
  );

  cover_rdi_ctrl_retrain_resp_timeout: cover property (
      resp_awaited && awaited_subcode == SUBCODE_RETRAIN &&
          resp_wait_cycles == handshakeTimeout ##[1:3]
        rdi_plStateSts == STATE_LINKERROR
  );

  cover_rdi_ctrl_active_resp_timeout: cover property (
      resp_awaited && awaited_subcode == SUBCODE_ACTIVE &&
          resp_wait_cycles == handshakeTimeout ##[1:3]
        rdi_plStateSts == STATE_LINKERROR
  );

  // Timeout is never early. The remote gets the whole time from when the
  // request left on the sideband, or from its last Stall. It is counted here,
  // as the timeout flag comes from the design. A request repeated after a Stall
  // is the same request and does not restart the time.
  wire tx_rdi_req = tx_accepted &&
      sbLaneIo_tx_bits_data[4:0] == OPCODE_MSG_NO_DATA &&
    sbLaneIo_tx_bits_data[21:14] == MSGCODE_REQ;
  wire rx_rdi_resp = rx_accepted &&
      sbLaneIo_rx_bits_data[4:0] == OPCODE_MSG_NO_DATA &&
    sbLaneIo_rx_bits_data[21:14] == MSGCODE_RESP &&
    sbLaneIo_rx_bits_data[55:40] inside {16'h0000, 16'hffff};
  wire rx_stall_resp = rx_rdi_resp && sbLaneIo_rx_bits_data[55:40] == 16'hffff;
  logic req_sent, stalled, handshake_open;
  logic [7:0] sent_subcode;
  logic [23:0] cycles_since_req;
  wire is_new_req = tx_rdi_req &&
    !(stalled && sbLaneIo_tx_bits_data[39:32] == sent_subcode);
  always_ff @(posedge clk) begin
    if (rst) begin
      req_sent <= 1'b0;
      handshake_open <= 1'b0;
      stalled <= 1'b0;
      sent_subcode <= '0;
      cycles_since_req <= '0;
    end else begin
      if (tx_rdi_req) begin
        req_sent <= 1'b1;
        sent_subcode <= sbLaneIo_tx_bits_data[39:32];
      end

      // No response yet
      handshake_open <= !link_down && (tx_rdi_req || handshake_open &&
        !(rx_rdi_resp && !rx_stall_resp &&
            sbLaneIo_rx_bits_data[39:32] == sent_subcode));
      if (rx_stall_resp) stalled <= 1'b1;
      else if (tx_rdi_req || rx_rdi_resp || state_entered) stalled <= 1'b0;
      if (is_new_req || rx_stall_resp || req_word_pending) begin
        cycles_since_req <= 1;
      end else begin
        cycles_since_req <= saturating_increment(cycles_since_req);
      end
    end
  end

  assert_rdi_ctrl_resp_timeout_not_early: assert property (
      $rose(handshakeTimedOut) |->
        req_sent && timeout_enabled && cycles_since_req >= handshakeTimeout
  );

  assert_rdi_ctrl_hs_active_over: assert property (
      $rose(handshakeTimedOut) && sent_subcode == SUBCODE_ACTIVE |->
          !down_agreed
  );

  // Active request overtaken by LinkReset or Disabled, after its time has
  // expired
  cover_rdi_ctrl_dropped_active_req: cover property (
      down_agreed && req_sent && sent_subcode == SUBCODE_ACTIVE && !stalled &&
          timeout_enabled &&
        !link_down && $past(cycles_since_req) == handshakeTimeout &&
        cycles_since_req == handshakeTimeout + 24'd1
  );

  // No new Active request while the remote takes the Link down. One already
  // offered is still sent.
  wire active_req_offered = sbLaneIo_tx_valid &&
    is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ, SUBCODE_ACTIVE);

  assert_rdi_ctrl_no_new_active_req_while_down_agreed: assert property (
      $past(down_agreed) && down_agreed && !$past(active_req_offered) |->
        !active_req_offered
  );

  // Once its time has expired it is not restarted, so the next request on this
  // Link is one to go down
  logic active_req_abandoned;
  always_ff @(posedge clk) begin
    active_req_abandoned <= !rst && !link_down && !tx_rdi_req &&
        (active_req_abandoned ||
      down_agreed && req_sent && sent_subcode == SUBCODE_ACTIVE && !stalled &&
        handshake_open && timeout_enabled &&
            cycles_since_req > handshakeTimeout);
  end

  assert_rdi_ctrl_only_down_req_after_dropped_active: assert property (
      active_req_abandoned && tx_rdi_req |-> sbLaneIo_tx_bits_data[39:32] inside
        {SUBCODE_LINKERROR, SUBCODE_LINKRESET, SUBCODE_DISABLE}
  );

  cover_rdi_ctrl_only_down_req_after_dropped_active: cover property (
      active_req_abandoned && tx_rdi_req &&
          sbLaneIo_tx_bits_data[39:32] == SUBCODE_LINKERROR
  );

  // Stall just in time and one that is late
  cover_rdi_ctrl_dropped_active_stall_in_time: cover property (
      down_agreed && handshake_open && sent_subcode == SUBCODE_ACTIVE &&
          timeout_enabled &&
        cycles_since_req + 24'd1 == handshakeTimeout && rx_stall_resp
  );

  cover_rdi_ctrl_dropped_active_stall_late: cover property (
      active_req_abandoned && rx_stall_resp
  );

  // LinkError in the clock after the remote requested to go down
  cover_rdi_ctrl_dropped_active_then_linkerror: cover property (
      $rose(remote_down_requested) && handshake_open &&
          sent_subcode == SUBCODE_ACTIVE && linkErrorHold
  );

  cover_rdi_ctrl_timeout_after_stall: cover property (
      rx_stall_resp ##[1:$] $rose(handshakeTimedOut)
  );

  // From Active or Retrain, LinkReset and Disabled need their sideband
  // handshake, by a local request or a response to the remote's
  function automatic logic tx_handshake_msg(logic [7:0] sub);
    return tx_accepted && (is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ, sub) ||
                       is_msg(sbLaneIo_tx_bits_data, MSGCODE_RESP, sub));
  endfunction
  wire rdi_up = in_active || rdi_plStateSts == STATE_RETRAIN;
  logic linkreset_msg_sent, disable_msg_sent;
  always_ff @(posedge clk) begin
    if (rst || !rdi_up) begin
      {linkreset_msg_sent, disable_msg_sent} <= '0;
    end else begin
      if (tx_handshake_msg(SUBCODE_LINKRESET)) linkreset_msg_sent <= 1'b1;
      if (tx_handshake_msg(SUBCODE_DISABLE)) disable_msg_sent <= 1'b1;
    end
  end

  assert_rdi_ctrl_linkreset_from_up_has_msg: assert property (
      state_changed && rdi_plStateSts == STATE_LINKRESET && $past(rdi_up) |->
        $past(linkreset_msg_sent || tx_handshake_msg(SUBCODE_LINKRESET))
  );

  assert_rdi_ctrl_disabled_from_up_has_msg: assert property (
      state_changed && rdi_plStateSts == STATE_DISABLED && $past(rdi_up) |->
        $past(disable_msg_sent || tx_handshake_msg(SUBCODE_DISABLE))
  );

  // Requesting side moves only on the remote's response, not on a Stall.
  // The responding side moves once its response is sent.
  function automatic logic rx_success_resp(logic [7:0] sub);
    return rx_resp(sub) && sbLaneIo_rx_bits_data[55:40] == '0;
  endfunction
  logic linkreset_handshake_done, disable_handshake_done;
  always_ff @(posedge clk) begin
    if (rst || !rdi_up) begin
      {linkreset_handshake_done, disable_handshake_done} <= '0;
    end else begin
      if (rx_success_resp(SUBCODE_LINKRESET) || tx_resp(SUBCODE_LINKRESET)) begin
        linkreset_handshake_done <= 1'b1;
      end
      if (rx_success_resp(SUBCODE_DISABLE) || tx_resp(SUBCODE_DISABLE)) begin
        disable_handshake_done <= 1'b1;
      end
    end
  end

  assert_rdi_ctrl_linkreset_from_up_after_handshake: assert property (
      state_changed && rdi_plStateSts == STATE_LINKRESET && $past(rdi_up) |->
        $past(linkreset_handshake_done || rx_success_resp(SUBCODE_LINKRESET) ||
            tx_resp(SUBCODE_LINKRESET))
  );

  assert_rdi_ctrl_disabled_from_up_after_handshake: assert property (
      state_changed && rdi_plStateSts == STATE_DISABLED && $past(rdi_up) |->
        $past(disable_handshake_done || rx_success_resp(SUBCODE_DISABLE) ||
            tx_resp(SUBCODE_DISABLE))
  );

  // Reached as the requesting side, with the request sent and the response
  // received
  logic linkreset_req_sent, linkreset_resp_received;
  always_ff @(posedge clk) begin
    if (rst || !rdi_up) begin
      {linkreset_req_sent, linkreset_resp_received} <= '0;
    end else begin
      if (tx_accepted &&
          is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ, SUBCODE_LINKRESET)) begin
        linkreset_req_sent <= 1'b1;
      end
      if (rx_success_resp(SUBCODE_LINKRESET)) linkreset_resp_received <= 1'b1;
    end
  end

  cover_rdi_ctrl_linkreset_on_resp: cover property (
      state_changed && rdi_plStateSts == STATE_LINKRESET && $past(rdi_up) &&
      $past(linkreset_req_sent && linkreset_resp_received)
  );

  cover_rdi_ctrl_active_to_linkreset: cover property (
      state_changed && previous_state == STATE_ACTIVE &&
          rdi_plStateSts == STATE_LINKRESET
  );

  cover_rdi_ctrl_retrain_to_disabled: cover property (
      state_changed && previous_state == STATE_RETRAIN &&
          rdi_plStateSts == STATE_DISABLED
  );

  // While the sideband is down it accepts and delivers no message, as
  // logical_phy proves. At other times it eventually accepts one.
  assume_rdi_ctrl_sidebanddown_matches_ltsm: assume property (
      disable iff (rst) sidebandDown == sideband_down
  );

  assume_rdi_ctrl_no_traffic_in_sideband_down: assume property (
      disable iff (rst) sideband_down |->
        !(sbLaneIo_tx_valid && sbLaneIo_tx_ready) && !sbLaneIo_rx_valid
  );

  assume_rdi_ctrl_sideband_tx_ready_eventually: assume property (
      s_eventually (sbLaneIo_tx_ready || sideband_down)
  );

  // LinkError out of Active or Retrain also signals the remote, unless the
  // Link has gone down
  logic linkerror_msg_sent;
  always_ff @(posedge clk) begin
    if (rst || !rdi_up && rdi_plStateSts != STATE_LINKERROR) begin
      linkerror_msg_sent <= 1'b0;
    end else if (tx_handshake_msg(SUBCODE_LINKERROR)) linkerror_msg_sent <= 1'b1;
  end

  cover_rdi_ctrl_linkerror_req: cover property (
      rdi_plStateSts == STATE_LINKERROR && tx_accepted &&
      is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ, SUBCODE_LINKERROR)
  );

  // pl_clk_req handshake with the Adapter, which answers every request
  req_ack_handshake_props #(.REQUESTER_IS_DUT(1'b1)) u_clk (
    .clk, .rst, .req(rdi_plClkReq), .ack(rdi_lpClkAck));

  // LTSM may leave RESET in the very clock in which RDI goes down, and a
  // training may even end in it. The rules on RDI's exit hold there too.
  for (genvar i = 0; i < 3; i++) begin : g_down
    localparam logic [3:0] DOWN = i == 0 ? STATE_LINKRESET :
      i == 1 ? STATE_DISABLED : STATE_LINKERROR;
    wire goes_down = $past(rdi_plStateSts) != DOWN && rdi_plStateSts == DOWN;

    cover_rdi_ctrl_down_as_training_starts: cover property (
        goes_down && ltsm_state_q == LT_RESET && ltsmState == LT_SBINIT
        ##[1:$] $past(rdi_plStateSts) == DOWN && rdi_plStateSts == STATE_RESET
    );

    cover_rdi_ctrl_down_as_training_ends: cover property (
        goes_down && ltsm_state_q != LT_LINKINIT && ltsmState == LT_LINKINIT
        ##[1:$] $past(rdi_plStateSts) == DOWN && rdi_plStateSts == STATE_RESET
    );
  end

  // pl_inband_pres rises once training is done and falls only when the LTSM
  // returns to RESET or TRAINERROR. Each change is followed by a clock
  // handshake, so that the Adapter observes it.
  wire trained = ltsmState inside {LT_LINKINIT, LT_ACTIVE};

  assert_rdi_ctrl_inband_pres_rises_only_trained: assert property (
      $rose(rdi_plInbandPres) |-> $past(trained)
  );

  // It rises one cycle later, as pl_phyinrecenter stays high for that long
  assert_rdi_ctrl_inband_pres_rises_promptly: assert property (
      !$past(rst) && $past(trained) |-> rdi_plInbandPres
  );

  assert_rdi_ctrl_inband_pres_falls_only_on_link_down: assert property (
      $fell(rdi_plInbandPres) |-> $past(link_down)
  );

  // It falls in that case, as the Adapter starts the next bring-up on its rise
  assert_rdi_ctrl_inband_pres_drops_on_link_down: assert property (
      link_down |-> ##[1:4] !rdi_plInbandPres
  );

  cover_rdi_ctrl_inband_pres_second_rise: cover property (
      $rose(rdi_plInbandPres) ##[1:$] $fell(rdi_plInbandPres) ##[1:$]
        $rose(rdi_plInbandPres)
  );

  assert_rdi_ctrl_inband_pres_change_gets_handshake: assert property (
      rdi_plInbandPres != $past(rdi_plInbandPres) |->
        s_eventually (rdi_plClkReq && rdi_lpClkAck)
  );

  assert_rdi_ctrl_inband_pres_rises_eventually: assert property (
      trained && !rdi_plInbandPres |->
        s_eventually (rdi_plInbandPres || link_down)
  );

  cover_rdi_ctrl_inband_pres_rise_with_clk: cover property (
      $rose(rdi_plInbandPres) ##[1:$] rdi_plClkReq && rdi_lpClkAck
  );

  // Sideband traffic for the Adapter is released only while the Adapter's
  // clocks are on, and they are requested for it. Clocks count as on only while
  // the request is up and acked, as the Adapter may gate once pl_clk_req drops,
  // before lp_clk_ack does.
  assert_rdi_ctrl_cfg_ready_only_with_clk: assert property (
      cfgClockReady |-> rdi_plClkReq && rdi_lpClkAck
  );

  assert_rdi_ctrl_cfg_ready_eventually: assert property (
      cfgSidebandActive |-> s_eventually (cfgClockReady || !cfgSidebandActive)
  );

  // Once up for a transfer they stay up until it is done, so every phase of
  // a packet reaches an ungated Adapter
  assert_rdi_ctrl_cfg_ready_held: assert property (
      cfgClockReady && cfgSidebandActive |=> cfgClockReady
  );

  // Local part of the wait is two cycles, as the Link can't be stopped and
  // a packet that waits long would collide with the following ones. The request
  // then stays high, and the Adapter's acknowledge ends the wait immediately.
  assert_rdi_ctrl_clk_req_soon: assert property (
      cfgSidebandActive && !rdi_plClkReq && !rdi_lpClkAck |=>
        ##[0:1] rdi_plClkReq || !cfgSidebandActive
  );

  assert_rdi_ctrl_clk_req_held_for_transfer: assert property (
      cfgSidebandActive && rdi_plClkReq |=> rdi_plClkReq || !cfgSidebandActive
  );

  assert_rdi_ctrl_cfg_ready_with_clk_ack: assert property (
      rdi_plClkReq && rdi_lpClkAck |-> cfgClockReady
  );

  // Hence a transfer waits at most this long if the Adapter follows each level
  // of the request within MAX_CLK_ACK_CYCLES cycles. The wait is longest if the
  // last handshake has not ended. An Adapter that was late once is excluded
  // from then on.
  localparam int MAX_CLK_ACK_CYCLES = 2,
      MAX_HOLD_CYCLES = 2 + 2 * MAX_CLK_ACK_CYCLES;
  logic [$clog2(MAX_CLK_ACK_CYCLES + 1)-1:0] ack_wait_cycles;
  logic [$clog2(MAX_HOLD_CYCLES + 1)-1:0] cfg_held_cycles;
  logic ack_was_late;
  wire ack_too_late =
    clk_handshake_open &&
        ack_wait_cycles == $bits(ack_wait_cycles)'(MAX_CLK_ACK_CYCLES);
  wire transfer_held = cfgSidebandActive && !cfgClockReady;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      ack_wait_cycles <= '0;
      cfg_held_cycles <= '0;
      ack_was_late <= 1'b0;
    end else begin
      if (!clk_handshake_open) ack_wait_cycles <= '0;
      else if (!ack_too_late) ack_wait_cycles <= ack_wait_cycles + 1'b1;
      ack_was_late <= ack_was_late || ack_too_late;
      if (!transfer_held) cfg_held_cycles <= '0;
      else if (cfg_held_cycles != $bits(cfg_held_cycles)'(MAX_HOLD_CYCLES)) begin
        cfg_held_cycles <= cfg_held_cycles + 1'b1;
      end
    end
  end

  assert_rdi_ctrl_cfg_wait_bounded: assert property (
      transfer_held && !ack_was_late && !ack_too_late |->
        cfg_held_cycles != $bits(cfg_held_cycles)'(MAX_HOLD_CYCLES)
  );

  cover_rdi_ctrl_cfg_longest_wait: cover property (
      transfer_held && !ack_was_late && !ack_too_late &&
        cfg_held_cycles == $bits(cfg_held_cycles)'(MAX_HOLD_CYCLES - 1)
  );

  // Leaving Reset for anything but LinkError needs pl_clk_req up first, and
  // leaving LinkError needs the clock handshake done
  assert_rdi_ctrl_clk_req_before_reset_exit: assert property (
      state_changed && previous_state == STATE_RESET &&
          rdi_plStateSts != STATE_LINKERROR |->
        $past(rdi_plClkReq)
  );

  assert_rdi_ctrl_clk_handshake_before_linkerror_exit: assert property (
      state_changed && previous_state == STATE_LINKERROR |->
        $past(rdi_plClkReq && rdi_lpClkAck)
  );

  // LinkReset and Disabled go to Reset on an internal request or an Active
  // request
  assert_rdi_ctrl_down_state_exit_requested: assert property (
      state_changed && rdi_plStateSts == STATE_RESET &&
      previous_state inside {STATE_LINKRESET, STATE_DISABLED} |->
        $past(internalReset || rdi_lpStateReq == REQ_ACTIVE)
  );

  // Active request ends LinkReset or Disabled only once the actions they
  // require are done. That is the link reset marked by internalReset, at any
  // time since RDI entered them.
  logic down_reset_seen;
  always_ff @(posedge clk) begin
    if (rst || !(rdi_plStateSts inside {STATE_LINKRESET, STATE_DISABLED})) begin
      down_reset_seen <= 1'b0;
    end else if (internalReset) down_reset_seen <= 1'b1;
  end

  assert_rdi_ctrl_down_exit_after_link_reset: assert property (
      state_changed && rdi_plStateSts == STATE_RESET &&
      previous_state inside {STATE_LINKRESET, STATE_DISABLED} |->
        $past(internalReset || down_reset_seen)
  );

  // From LinkReset the remote's request for Disabled takes priority over that.
  // A request has arrived once it is taken, and also while it is still offered.
  wire linkreset_req_offered = sbLaneIo_rx_valid &&
    is_msg(sbLaneIo_rx_bits_data, MSGCODE_REQ, SUBCODE_LINKRESET);
  wire disable_req_offered = sbLaneIo_rx_valid &&
    is_msg(sbLaneIo_rx_bits_data, MSGCODE_REQ, SUBCODE_DISABLE);
  wire in_reset = rdi_plStateSts == STATE_RESET;
  wire in_linkreset = rdi_plStateSts == STATE_LINKRESET;
  logic linkreset_req_open, disable_req_open;
  always_ff @(posedge clk) begin
    linkreset_req_open <= !rst && in_reset &&
      (linkreset_req_open || rx_req(SUBCODE_LINKRESET));

    // Request received in Active counts too, as RDI may go to LinkReset first
    disable_req_open <= !rst &&
      !(rdi_plStateSts inside {STATE_DISABLED, STATE_LINKERROR}) &&
      (disable_req_open || rx_req(SUBCODE_DISABLE));
  end
  wire linkreset_due = in_reset && (linkreset_req_open ||
      linkreset_req_offered);
  wire disable_due = (in_reset || in_linkreset) &&
    (disable_req_open || disable_req_offered);

  assert_rdi_ctrl_remote_disabled_followed: assert property (
      in_linkreset && disable_due ##1 !in_linkreset |->
        rdi_plStateSts inside {STATE_DISABLED, STATE_LINKERROR}
  );

  // Request alone is the reason for the move, so it counts without a
  // response too, as the sideband may go down before the response is sent. RDI
  // moves once no stall is open and, from Reset, the clock request is high. The
  // one cycle of delay is a choice of the design.
  logic linkreset_unanswerable, disable_unanswerable;
  always_ff @(posedge clk) begin
    linkreset_unanswerable <= !rst && linkreset_due && (sideband_down ||
        linkreset_unanswerable);
    disable_unanswerable <= !rst && disable_due && (sideband_down ||
        disable_unanswerable);
  end
  wire may_move = stall_idle && (in_linkreset || rdi_plClkReq);

  assert_rdi_ctrl_linkreset_without_answer: assert property (
      linkreset_due && (sideband_down || linkreset_unanswerable) && may_move |=>
        rdi_plStateSts inside {STATE_LINKRESET, STATE_DISABLED, STATE_LINKERROR}
  );

  assert_rdi_ctrl_disabled_without_answer: assert property (
      disable_due && (sideband_down || disable_unanswerable) && may_move |=>
        rdi_plStateSts inside {STATE_DISABLED, STATE_LINKERROR}
  );

  assert_rdi_ctrl_unanswered_req_served_first: assert property (
      in_reset && (linkreset_unanswerable || disable_unanswerable)
          ##1 !in_reset |->
        rdi_plStateSts inside {STATE_LINKRESET, STATE_DISABLED, STATE_LINKERROR}
  );

  cover_rdi_ctrl_linkreset_without_answer: cover property (
      linkreset_req_open && sideband_down ##1 rdi_plStateSts == STATE_LINKRESET
  );

  cover_rdi_ctrl_disabled_without_answer: cover property (
      in_linkreset && disable_req_open && sideband_down ##1
      rdi_plStateSts == STATE_DISABLED
  );

  cover_rdi_ctrl_reset_disabled_unanswered: cover property (
      in_reset && disable_req_open && sideband_down
          ##1 rdi_plStateSts == STATE_DISABLED
  );

  cover_rdi_ctrl_unanswered_waits: cover property (
      disable_unanswerable && !may_move ##[1:$] disable_unanswerable && may_move
          ##1
      rdi_plStateSts == STATE_DISABLED
  );

  // Request belongs to the Link that has ended, so it must not take down
  // the next one. The LTSM is informed and trains no new Link before RDI has
  // changed state (link_training_sm
  // `assert_link_training_reset_waits_for_rdi_move`). RDI may have to wait for
  // lp_clk_ack, which has no bound.
  assume_rdi_ctrl_ltsm_waits_for_down_move: assume property (
      sideband_down && downMovePending |=> sideband_down
  );

  assert_rdi_ctrl_unanswered_req_only_of_old_link: assert property (
      linkreset_due && linkreset_unanswerable ||
          disable_due && disable_unanswerable |-> sideband_down
  );

  // Training isn't delayed for any other reason, nor forever
  // (`assert_rdi_waits_down_move_ends`). RDI may go down for another reason in
  // the clock in which the request is taken, and nothing trains in a down state
  // anyway (link_training_sm
  // `assert_link_training_reset_exit_only_with_rdi_up`).
  assert_rdi_ctrl_down_move_only_with_cause: assert property (
      downMovePending |->
        linkreset_due || disable_due ||
        rdi_plStateSts inside {STATE_LINKRESET, STATE_DISABLED, STATE_LINKERROR}
  );

  // With no transition due it ends in the next cycle, so it can't delay
  // training after a down state either
  wire idle_move = downMovePending && !linkreset_due && !disable_due;

  assert_rdi_ctrl_idle_down_move_is_short: assert property (
      idle_move |=> !idle_move
  );

  // Disabled request received in Active is still pending when RDI is in
  // LinkReset with the sideband down, and RDI then reaches Disabled
  cover_rdi_ctrl_active_then_disabled_followed: cover property (
      rdi_plStateSts == STATE_ACTIVE && rx_req(SUBCODE_DISABLE)
        ##1 (in_linkreset && disable_due && sideband_down) [->1]
        ##[1:$] rdi_plStateSts == STATE_DISABLED
  );

  cover_rdi_ctrl_down_move_waits: cover property (
      downMovePending && !may_move [*3] ##1 downMovePending ##[1:$]
      rdi_plStateSts == STATE_LINKRESET
  );

  // Hence the Link has gone down before RDI leaves a down state, LinkError
  // included. The LTSM was in RESET or TRAINERROR while RDI was down.
  wire rdi_is_down = rdi_plStateSts inside {STATE_LINKRESET, STATE_DISABLED,
                                            STATE_LINKERROR};
  logic link_gone_seen;
  wire link_gone = rdi_is_down && (link_gone_seen || link_down);
  always_ff @(posedge clk) begin
    if (rst) link_gone_seen <= 1'b0;
    else link_gone_seen <= link_gone;
  end

  assert_rdi_ctrl_link_gone_before_down_exit: assert property (
      rdi_plStateSts == STATE_RESET && $past(rdi_is_down) |-> $past(link_gone)
  );

  cover_rdi_ctrl_linkreset_exit_without_reset_pulse: cover property (
      state_changed && rdi_plStateSts == STATE_RESET &&
          previous_state == STATE_LINKRESET &&
      !$past(internalReset)
  );

  cover_rdi_ctrl_active_to_retrain: cover property (
      state_changed && previous_state == STATE_ACTIVE &&
          rdi_plStateSts == STATE_RETRAIN
  );

  cover_rdi_ctrl_reset_to_linkreset: cover property (
      state_changed && previous_state == STATE_RESET &&
          rdi_plStateSts == STATE_LINKRESET
  );

  cover_rdi_ctrl_linkreset_to_disabled: cover property (
      state_changed && previous_state == STATE_LINKRESET &&
          rdi_plStateSts == STATE_DISABLED
  );

  cover_rdi_ctrl_disabled_to_reset: cover property (
      state_changed && previous_state == STATE_DISABLED &&
          rdi_plStateSts == STATE_RESET
  );

  // RDI returns to Active only while the LTSM is not yet in ACTIVE, so within
  // one ACTIVE of the LTSM, RDI enters Active once
  assert_rdi_ctrl_rdi_active_only_before_ltsm_active: assert property (
      !$past(in_active) && in_active |-> ltsmState != LT_ACTIVE
  );

  // Every entry to Active follows sending and receiving Rsp.Active
  assert_rdi_ctrl_active_after_both_resps: assert property (
      !$past(in_active) && rdi_plStateSts == STATE_ACTIVE |->
        $past(active_resp_sent && (active_resp_received || rx_active_resp))
  );

  // With the remote's response already received, RDI waits for the local one
  cover_rdi_ctrl_active_waits_for_resp_sent: cover property (
      (active_resp_given && active_resp_received && !active_resp_sent)[*4] ##[1:4]
        rdi_plStateSts == STATE_ACTIVE
  );

  // Local Req.Active waits for LINKINIT from Retrain, and from Reset for
  // pl_inband_pres, which LINKINIT raises. It may then wait behind another
  // message. The remote responds to it, so LINKINIT lasts a sideband round
  // trip, and the TX domain can't miss its level.
  logic linkinit_seen, inband_pres_seen;
  wire in_linkinit_retrain = rdi_plStateSts == STATE_RETRAIN &&
      ltsmState == LT_LINKINIT;
  wire inband_pres_in_reset = rdi_plStateSts == STATE_RESET && rdi_plInbandPres;
  always_ff @(posedge clk) begin
    if (rst) begin
      {linkinit_seen, inband_pres_seen} <= '0;
    end else begin
      linkinit_seen <= rdi_plStateSts == STATE_RETRAIN && (linkinit_seen ||
          in_linkinit_retrain);
      inband_pres_seen <= rdi_plStateSts == STATE_RESET && (inband_pres_seen ||
          inband_pres_in_reset);
    end
  end

  assert_rdi_ctrl_retrain_active_req_after_linkinit: assert property (
      tx_active_req && rdi_plStateSts == STATE_RETRAIN |->
          linkinit_seen || in_linkinit_retrain
  );

  assert_rdi_ctrl_reset_active_req_after_inband_pres: assert property (
      tx_active_req && rdi_plStateSts == STATE_RESET |->
          inband_pres_seen || inband_pres_in_reset
  );

  // RDI leaves Reset for Active only on a trained Link that still exists.
  // Nothing would take RDI down again if training has just failed.
  logic linkinit_since_down;
  always_ff @(posedge clk) begin
    if (rst || link_down) linkinit_since_down <= 1'b0;
    else if (ltsmState == LT_LINKINIT) linkinit_since_down <= 1'b1;
  end

  assert_rdi_ctrl_reset_to_active_only_trained: assert property (
      rdi_plStateSts == STATE_ACTIVE && $past(rdi_plStateSts) == STATE_RESET |->
        $past(!link_down && (ltsmState == LT_LINKINIT || linkinit_since_down))
  );

  // and leaves Retrain for Active only once the Link has trained again
  assert_rdi_ctrl_retrain_to_active_only_trained: assert property (
      rdi_plStateSts == STATE_ACTIVE && $past(rdi_plStateSts) == STATE_RETRAIN |->
        $past(linkinit_seen || in_linkinit_retrain)
  );

  // Receive gate opens in the first cycle of the LTSM's ACTIVE, which
  // needs RDI there first (logical_phy
  // `assert_logical_phy_rx_gate_opens_only_at_active_entry`)
  assert_rdi_ctrl_rdi_active_before_ltsm_active: assert property (
      rdi_plStateSts inside {STATE_ACTIVE, STATE_PMNAK} &&
      !($past(rdi_plStateSts) inside {STATE_ACTIVE, STATE_PMNAK}) |->
        ltsmState != LT_ACTIVE
  );

  cover_rdi_ctrl_req_active_retrain: cover property (
      tx_active_req && rdi_plStateSts == STATE_RETRAIN
  );

  cover_rdi_ctrl_active_from_retrain: cover property (
      $past(rdi_plStateSts) == STATE_RETRAIN && rdi_plStateSts == STATE_ACTIVE
  );

  // Active request takes RDI out of Active.PMNAK. A remote exit answered in
  // the same cycle takes priority and takes effect one cycle later, which the
  // spec allows.
  assert_rdi_ctrl_active_req_leaves_pmnak: assert property (
      rdi_plStateSts == STATE_PMNAK && rdi_lpStateReq == REQ_ACTIVE |->
        ##[1:2] rdi_plStateSts != STATE_PMNAK
  );

  // Reset goes to Active only after the Adapter has driven NOP in Reset and
  // then requested Active
  assert_rdi_ctrl_reset_exit_after_nop: assert property (
      $past(rdi_plStateSts) == STATE_RESET && rdi_plStateSts == STATE_ACTIVE |->
        $past(active_requested_in_reset)
  );

  cover_rdi_ctrl_reset_to_active: cover property (
      $past(rdi_plStateSts) == STATE_RESET && rdi_plStateSts == STATE_ACTIVE
  );

  cover_rdi_ctrl_pmnak_to_active: cover property (
      $past(rdi_plStateSts) == STATE_PMNAK && rdi_plStateSts == STATE_ACTIVE
  );

  // While a stall waits for lp_stallack in Active, the Adapter's data is still
  // accepted, not always immediately, unless RDI goes to LinkError, whose drain
  // takes over
  wire stall_unacked_in_active = rdi_plStateSts inside {STATE_ACTIVE,
      STATE_PMNAK} &&
    rdi_plStallReq && !rdi_lpStallAck;

  assert_rdi_ctrl_stall_in_active_keeps_trdy: assert property (
      stall_unacked_in_active |->
        s_eventually (trdyEnable || rdi_lpStallAck ||
                      rdi_plStateSts == STATE_LINKERROR)
  );

  // Once a stall is over in Active the gate opens without a request, which
  // signals the Adapter that RDI continues. The Adapter might not request this
  // with lp_irdy.
  wire carries_on = rdi_plStateSts inside {STATE_ACTIVE, STATE_PMNAK} &&
    !rdi_plStallReq && !rdi_lpStallAck;

  assert_rdi_ctrl_trdy_opens_after_stall: assert property (
      carries_on |-> s_eventually (trdyEnable && trdyOpen || !carries_on)
  );

  cover_rdi_ctrl_trdy_opens_after_stall: cover property (
      $fell(rdi_lpStallAck) && carries_on ##1 (carries_on [*1:$]) ##0
        $rose(trdyOpen)
  );

  // In Active the gate closes on an acked stall, when the Adapter offers
  // nothing. Only for LinkError may it close on an offer, and then it remains
  // closed until Active is left, as a cut offer has lost its place.
  logic gate_cut;
  always_ff @(posedge clk) begin
    gate_cut <= !rst && in_active && (gate_cut || $fell(trdyEnable) &&
      !$past(rdi_plStallReq && rdi_lpStallAck));
  end

  assert_rdi_ctrl_cut_gate_stays_shut: assert property (
      in_active && gate_cut |-> !trdyEnable
  );

  cover_rdi_ctrl_gate_cut: cover property (gate_cut);

  // The same as seen by the TX domain, from the Adapter's offers. They never
  // pass this block, so the formal tool chooses them, and lp_stallack stops
  // them.
  assume_rdi_ctrl_adapter_quiet_after_stall_ack: assume property (
      rdi_lpStallAck |-> !lp_offer
  );
  rdi_gate_cut_props #(.RDI_IS_DUT(1'b1)) u_gate_cut (
    .clk, .rst, .active(in_active), .offer(lp_offer),
    .trdy_enable(trdyEnable), .trdy_open(trdyOpen), .cut());

  // Gate opens in Active or for a drain, and nowhere else
  assert_rdi_ctrl_gate_opens_only_active_or_drain: assert property (
      $rose(trdyEnable) |-> in_active || stallDrain || $past(stallDrain)
  );

  // Drain starts on a closed gate, and Active starts no sooner than five
  // cycles after a drain, so the TX domain never sees the two together
  assert_rdi_ctrl_drain_starts_on_shut_gate: assert property (
      $rose(stallDrain) |-> !trdyEnable && !trdyOpen
  );

  assert_rdi_ctrl_drain_apart_from_active: assert property (
      stallDrain |-> !in_active ##1 !in_active [*5]
  );

  // Stall performed in LinkError opens the gate so the Adapter can drain,
  // unless the ack arrives first. With a timeout of a few cycles there is no
  // time for the gate.
  wire linkerror_stall_unacked = rdi_plStateSts == STATE_LINKERROR &&
      rdi_plStallReq &&
    !rdi_lpStallAck;

  assert_rdi_ctrl_linkerror_stall_opens_gate: assert property (
      linkerror_stall_unacked && !$past(linkerror_stall_unacked) |->
        s_eventually (trdyEnable || rdi_lpStallAck ||
                      rdi_plStateSts != STATE_LINKERROR ||
                      timeout_enabled && handshakeTimeout < 24'd8)
  );

  // Drain has the handshake timeout to finish, and then the gate closes
  logic [23:0] drain_wait_cycles;
  always_ff @(posedge clk) begin
    drain_wait_cycles <= rst ||
        !linkerror_stall_unacked ? '0 : saturating_increment(drain_wait_cycles);
  end

  assert_rdi_ctrl_drain_ends_after_timeout: assert property (
      linkerror_stall_unacked && timeout_enabled &&
          drain_wait_cycles > handshakeTimeout &&
      trdyEnable == trdyOpen |=> !trdyEnable
  );

  cover_rdi_ctrl_drain_ends_after_timeout: cover property (
      linkerror_stall_unacked && timeout_enabled &&
          drain_wait_cycles > handshakeTimeout && trdyEnable
  );

  // lp_linkerror, which LogicalPhy passes on as linkErrorHold, takes RDI to
  // LinkError without waiting for a stall, and keeps it there
  assert_rdi_ctrl_lp_linkerror_enters: assert property (
      linkErrorHold |-> s_eventually (rdi_plStateSts == STATE_LINKERROR ||
                                      !linkErrorHold)
  );

  assert_rdi_ctrl_lp_linkerror_holds: assert property (
      rdi_plStateSts == STATE_LINKERROR && linkErrorHold |=>
        rdi_plStateSts == STATE_LINKERROR
  );

  // LinkError goes to Reset on an internal request, or on an Active request
  // with lp_linkerror low once the minimum residency software set is over,
  // which is 16 ms out of reset
  logic [23:0] linkerror_cycles;
  always_ff @(posedge clk) begin
    if (rst || rdi_plStateSts != STATE_LINKERROR) linkerror_cycles <= '0;
    else linkerror_cycles <= saturating_increment(linkerror_cycles);
  end

  assert_rdi_ctrl_linkerror_exit_conditions: assert property (
      $past(rdi_plStateSts) == STATE_LINKERROR &&
          rdi_plStateSts == STATE_RESET |->
        $past(internalReset) ||
        $past(rdi_lpStateReq == REQ_ACTIVE && !linkErrorHold &&
              !internalLinkError &&
                  saturating_increment(linkerror_cycles) >= linkErrorMin)
  );

  // Old Link and any training in progress have ended by then, whatever the
  // minimum is. Otherwise RDI could turn Active on them while the TRAINERROR
  // handshake is still open.
  assert_rdi_ctrl_linkerror_exit_with_link_gone: assert property (
      $past(rdi_plStateSts) == STATE_LINKERROR && rdi_plStateSts == STATE_RESET &&
      !$past(internalReset) |-> !$past(rdi_plInbandPres) && $past(link_down)
  );

  cover_rdi_ctrl_linkerror_exit_waits_link_down: cover property (
      rdi_plStateSts == STATE_LINKERROR && rdi_lpStateReq == REQ_ACTIVE &&
      linkerror_cycles > linkErrorMin && $fell(rdi_plInbandPres)
      ##[1:8] rdi_plStateSts == STATE_RESET
  );

  cover_rdi_ctrl_linkerror_exit_on_active_req: cover property (
      $past(rdi_plStateSts) == STATE_LINKERROR && rdi_plStateSts == STATE_RESET &&
      !$past(internalReset)
  );

  // RDI does leave once the Adapter requests it and nothing holds RDI. An
  // unfinished stall is for the Adapter to finish, and holds RDI until then.
  wire linkerror_exit_requested = rdi_plStateSts == STATE_LINKERROR &&
    rdi_lpStateReq == REQ_ACTIVE && !linkErrorHold && !internalLinkError &&
    !rx_req(SUBCODE_LINKERROR) && !stall_handshake_open &&
        linkerror_cycles > linkErrorMin &&
    !rdi_plInbandPres && link_down;

  // Gate closes, the clock handshake completes, and with a free sideband
  // RDI leaves within eight cycles, which leaves room for the message that the
  // remote is owed. Only a wait for something from outside excuses a delay,
  // which is one of
  // - a stall edge owed by the Adapter
  // - the TX domain's copy of the gate
  // - the response to an open request, which has to end before the one for
  //   LinkError can be sent
  // - a training that reaches LINKINIT just then. The LTSM stops it at once, as
  //   its own target proves, and the Link is down after its handshake.
  //
  // The two rules that follow keep that finite. At most one stall starts there,
  // and the gate opens only for that stall, at the latest one cycle after its
  // acknowledge rises. The Adapter offers nothing after its acknowledge, so a
  // late opening does no harm.
  wire linkerror_exit_ready = linkerror_exit_requested && !trdyEnable &&
      !trdyOpen && rdi_plClkReq &&
    rdi_lpClkAck && sbLaneIo_tx_ready;
  wire linkerror_exit_blocked = rdi_lpStateReq != REQ_ACTIVE || linkErrorHold ||
    internalLinkError || rx_req(SUBCODE_LINKERROR) ||
        linkerror_cycles <= linkErrorMin ||
    trdyEnable != trdyOpen || !rdi_lpClkAck || !sbLaneIo_tx_ready ||
    stall_handshake_open || own_req_pending && !own_req_expired ||
        rdi_plInbandPres || !link_down;
  logic linkerror_stall_seen;
  always_ff @(posedge clk) begin
    linkerror_stall_seen <= !rst && rdi_plStateSts == STATE_LINKERROR &&
      (linkerror_stall_seen || $rose(rdi_plStallReq));
  end

  assert_rdi_ctrl_one_stall_in_linkerror: assert property (
      rdi_plStateSts == STATE_LINKERROR && $rose(rdi_plStallReq) |->
        !linkerror_stall_seen
  );

  assert_rdi_ctrl_linkerror_gate_opens_only_for_stall: assert property (
      rdi_plStateSts == STATE_LINKERROR &&
          $past(rdi_plStateSts) == STATE_LINKERROR
        && $rose(trdyEnable) |->
        $past(rdi_plStallReq) && !$past(rdi_lpStallAck, 2)
  );

  assert_rdi_ctrl_linkerror_gate_shuts: assert property (
      rdi_plStateSts == STATE_LINKERROR && !stall_handshake_open |->
        s_eventually (!trdyEnable && !trdyOpen || stall_handshake_open ||
                      rdi_plStateSts != STATE_LINKERROR)
  );

  assert_rdi_ctrl_linkerror_clk_handshake: assert property (
      rdi_plStateSts == STATE_LINKERROR |->
        s_eventually (rdi_plClkReq && rdi_lpClkAck ||
                      rdi_plStateSts != STATE_LINKERROR)
  );

  assert_rdi_ctrl_le_leaves: assert property (
      linkerror_exit_ready |->
          ##[1:8] rdi_plStateSts != STATE_LINKERROR || linkerror_exit_blocked
  );

  // It leaves without any change from outside
  cover_rdi_ctrl_linkerror_exit_taken: cover property (
      linkerror_exit_ready
          ##1 rdi_plStateSts != STATE_LINKERROR && !linkerror_exit_blocked
  );

  // Message that the sideband can't send never holds RDI. The remote finds
  // out through its own timeouts, which the minimum residency allows for.
  wire sb_down_exit_ready = linkerror_exit_requested && sideband_down &&
      !trdyEnable && !trdyOpen &&
    rdi_plClkReq && rdi_lpClkAck;
  wire sb_down_exit_blocked = rdi_lpStateReq != REQ_ACTIVE || linkErrorHold ||
    internalLinkError || rx_req(SUBCODE_LINKERROR) ||
        linkerror_cycles <= linkErrorMin ||
    trdyEnable != trdyOpen || !rdi_lpClkAck || stall_handshake_open ||
        !sideband_down ||
    rdi_plInbandPres || !link_down;

  assert_rdi_ctrl_le_leaves_down: assert property (
      sb_down_exit_ready |-> ##[1:8] rdi_plStateSts != STATE_LINKERROR ||
        sb_down_exit_blocked
  );

  cover_rdi_ctrl_linkerror_exit_taken_sb_down: cover property (
      sb_down_exit_ready && trainerror_from_reset
          ##1 rdi_plStateSts != STATE_LINKERROR
  );

  // Earliest exit that a minimum of nine cycles allows
  cover_rdi_ctrl_linkerror_exit_at_min_time: cover property (
      $past(rdi_plStateSts) == STATE_LINKERROR && rdi_plStateSts == STATE_RESET &&
      !$past(internalReset) && $past(linkErrorMin) == 24'd9 &&
      $past(linkerror_cycles) == 24'd9
  );

  // Local request on the sideband, from when it is sent until its response
  // is offered. A Stall is not a response and only restarts the time. The
  // response to a PM request may refuse it. The sideband resets with the LTSM
  // in RESET, where every LinkError ends, and nothing is owed after that.
  function automatic logic answers(logic [7:0] req, logic [7:0] rsp);
    return rsp == req ||
        rsp == SUBCODE_PMNAK && req inside {SUBCODE_L1, SUBCODE_L2};
  endfunction
  function automatic logic is_rdi(logic [127:0] w, logic [7:0] code);
    return w[4:0] == OPCODE_MSG_NO_DATA && w[21:14] == code;
  endfunction
  wire [7:0] tx_subcode = sbLaneIo_tx_bits_data[39:32];
  wire [7:0] rx_subcode = sbLaneIo_rx_bits_data[39:32];
  wire sideband_reset = sideband_down ||
    rdi_plStateSts != STATE_LINKERROR &&
        $past(rdi_plStateSts) == STATE_LINKERROR;
  logic [24:0] own_req_cycles;
  wire own_resp = own_req_pending && sbLaneIo_rx_valid &&
    is_rdi(sbLaneIo_rx_bits_data, MSGCODE_RESP) &&
        answers(own_subcode, rx_subcode) &&
    sbLaneIo_rx_bits_data[55:40] inside {16'h0000, 16'hffff};
  wire own_stall_resp = own_resp && sbLaneIo_rx_bits_data[55:40] == 16'hffff;

  // PM entry is not implemented, so in Active a PM request that the remote
  // accepts stays open
  wire pm_accepted = own_resp && !own_stall_resp &&
      own_subcode inside {SUBCODE_L1, SUBCODE_L2} &&
    rx_subcode == own_subcode;

  // Remote has every cycle of the time after the request has left the die.
  // Software may change the time, so a request that has expired stays expired.
  logic own_req_late;
  wire own_req_expired = own_req_late ||
      timeout_enabled && own_req_cycles > handshakeTimeout;
  always_ff @(posedge clk) begin
    if (rst || sideband_reset) begin
      own_req_pending <= 1'b0;
      own_subcode <= '0;
      own_req_had_cause <= 1'b0;
      own_req_cycles <= '0;
      own_req_late <= 1'b0;
    end else begin
      own_req_late <= own_req_pending && !tx_rdi_req && own_req_expired;
      if (tx_rdi_req) begin
        own_req_had_cause <= tx_subcode == SUBCODE_LINKRESET ?
            linkreset_req_has_cause : disable_req_has_cause;
      end
      own_req_pending <= tx_rdi_req || own_req_pending &&
        (!own_resp || own_stall_resp || pm_accepted && !sbLaneIo_rx_ready);
      if (tx_rdi_req) own_subcode <= tx_subcode;
      own_req_cycles <= tx_rdi_req || own_stall_resp && !own_req_expired ||
          !own_req_pending ||
        req_word_pending ? 25'd1 : own_req_cycles == '1 ?
            own_req_cycles : own_req_cycles + 25'd1;
    end
  end

  // LTSM's timer also restarts, but only on a Stall for the local request
  assert_rdi_ctrl_stall_told: assert property (
      stallRspReceived == (own_stall_resp && sbLaneIo_rx_ready)
  );

  cover_rdi_ctrl_stall_resp_in_reset: cover property (
      stallRspReceived && own_subcode == SUBCODE_ACTIVE &&
          rdi_plStateSts == STATE_RESET
  );

  // Only one request is outstanding at a time, until it is answered or its time
  // is over
  assert_rdi_ctrl_one_own_req_at_a_time: assert property (
      tx_rdi_req |-> !own_req_pending || own_req_expired
  );

  // Its response is always accepted, even once something else has moved RDI,
  // otherwise the sideband would log a message that no receiver claims
  assert_rdi_ctrl_own_resp_taken: assert property (
      own_resp && !(pm_accepted && in_active) && !own_req_expired &&
          !sideband_reset |->
        sbLaneIo_rx_ready
  );

  cover_rdi_ctrl_late_own_resp: cover property (
      own_resp && !own_stall_resp && own_subcode == SUBCODE_LINKRESET &&
      rdi_plStateSts == STATE_DISABLED
  );

  // Remote's request, of which it sends one at a time. It is always
  // accepted and answered, in every RDI state, also in a state without such a
  // transition. Only Active waits for the Adapter to request it, and LinkError
  // sends no response.
  wire remote_req = sbLaneIo_rx_valid &&
    is_rdi(sbLaneIo_rx_bits_data, MSGCODE_REQ) &&
    rx_subcode inside {SUBCODE_ACTIVE, SUBCODE_L1, SUBCODE_L2,
        SUBCODE_LINKRESET, SUBCODE_LINKERROR,
                   SUBCODE_RETRAIN, SUBCODE_DISABLE};

  // Remote repeats its request only after the response has crossed the
  // sideband, which takes far longer than the two cycles allowed here
  logic remote_req_pending, remote_second_req_seen, remote_linkerror_pending;
  logic [1:0] remote_resp_q;
  logic [7:0] remote_subcode;
  wire remote_req_busy = remote_req_pending || |remote_resp_q;
  wire remote_resp_sent = tx_accepted &&
      is_rdi(sbLaneIo_tx_bits_data, MSGCODE_RESP) &&
    answers(remote_subcode, tx_subcode);
  always_ff @(posedge clk) begin
    remote_linkerror_pending <= !rst && !tx_resp(SUBCODE_LINKERROR) &&
      (remote_linkerror_pending || rx_req(SUBCODE_LINKERROR));
  end
  always_ff @(posedge clk) begin
    if (rst || sideband_reset) begin
      // Request received during the reset gets no response, and neither does
      // a later one. The response to a LinkError request may still be sent
      // after the reset.
      remote_req_pending <= 1'b0;
      remote_resp_q <= {remote_resp_q[0],
        !rst && tx_accepted && is_rdi(sbLaneIo_tx_bits_data, MSGCODE_RESP)};
      remote_second_req_seen <= !rst &&
        (remote_req || remote_linkerror_pending ||
            remote_second_req_seen && $past(sideband_reset));
      remote_subcode <= '0;
    end else begin
      remote_req_pending <= remote_req_pending ? !remote_resp_sent : remote_req;
      remote_resp_q <= {remote_resp_q[0], remote_req_pending &&
          remote_resp_sent};
      remote_second_req_seen <= remote_second_req_seen ||
          remote_req && remote_req_busy;
      if (remote_req && !remote_req_busy) remote_subcode <= rx_subcode;
    end
  end

  // In LinkError the cause may lie in the status before it
  logic linkerror_caused_q;
  always_ff @(posedge clk) begin
    linkerror_caused_q <= !rst && (rdi_plStateSts == STATE_LINKERROR &&
        state_changed ?
      linkerror_caused : linkerror_caused_q &&
          rdi_plStateSts == STATE_LINKERROR);
  end

  // No response is sent without a request. A remote that sends two requests, or
  // a request cut off by the sideband's reset, leaves nothing to compare with.
  assert_rdi_ctrl_resp_only_when_owed: assert property (
      tx_accepted && is_rdi(sbLaneIo_tx_bits_data, MSGCODE_RESP) &&
          !remote_second_req_seen &&
      !sideband_reset |->
        remote_req_pending && answers(remote_subcode, tx_subcode) ||
        remote_linkerror_pending && tx_subcode == SUBCODE_LINKERROR
  );

  // LinkError outranks an earlier request of the remote, so only a LinkError
  // request is answered in it. Accepting any other request there is wrong, and
  // a late response could reach the remote in its next training.
  assert_rdi_ctrl_linkerror_sends_no_other_resp: assert property (
      rdi_plStateSts == STATE_LINKERROR && tx_accepted &&
      is_rdi(sbLaneIo_tx_bits_data, MSGCODE_RESP) |->
          tx_subcode == SUBCODE_LINKERROR
  );

  cover_rdi_ctrl_linkerror_overtakes_remote_req: cover property (
      rdi_plStateSts == STATE_LINKERROR && state_changed && remote_req_pending &&
          !remote_second_req_seen &&
      stall_busy ##1 rdi_plStateSts == STATE_LINKERROR [*1:$]
          ##0 $fell(stall_busy)
  );

  // Local request for Retrain or LinkError also has a cause
  assert_rdi_ctrl_retrain_and_linkerror_req_caused: assert property (
      (tx_accepted &&
          is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ, SUBCODE_RETRAIN) |->
        retrain_caused) and
      (tx_accepted &&
          is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ, SUBCODE_LINKERROR) |->
        linkerror_caused || linkerror_caused_q)
  );

  // Not required for a remote that sends two requests
  assert_rdi_ctrl_remote_req_taken: assert property (
      remote_req && !remote_req_busy && !remote_second_req_seen &&
          !sideband_reset |-> sbLaneIo_rx_ready
  );
  wire stall_acked_gate_shut = rdi_plStallReq && rdi_lpStallAck &&
      !trdyEnable &&
    !trdyOpen;

  // PM request of the remote gets its response within 2 us, whatever RDI does
  // meanwhile. PM entry is not implemented, so the response is always PMNAK,
  // and it waits 1 us in Active for the Adapter's own PM request. The rest is
  // for the sideband. A pending LinkError ends every PM handshake.
  wire pm_handshake_ends = link_down || linkerror_cause || linkerror_pending ||
      linkerror_caused ||
    rdi_plStateSts == STATE_LINKERROR;
  logic pm_handshake_ended;
  always_ff @(posedge clk) begin
    pm_handshake_ended <= !rst && remote_req_pending && (pm_handshake_ends ||
        pm_handshake_ended);
  end
  wire remote_pm_pending = remote_req_pending && !remote_second_req_seen &&
      !sideband_reset && !pm_handshake_ends &&
    !pm_handshake_ended && remote_subcode inside {SUBCODE_L1, SUBCODE_L2};
  logic [23:0] pm_pending_cycles;
  always_ff @(posedge clk) begin
    pm_pending_cycles <= rst ||
        !remote_pm_pending ? 24'd1 : saturating_increment(pm_pending_cycles);
  end

  // Every other local word would take time on the sideband and let one more
  // packet of the Adapter go ahead of the response. So RDI sends none, except
  // one already offered when the request arrives. That one has been sent before
  // the response is due, and holding it back could let one response after
  // another pass it forever. logical_phy proves that the LTSM sends none.
  logic earlier_offer_pending;
  always_ff @(posedge clk) begin
    earlier_offer_pending <= !rst && sbLaneIo_tx_valid && !sbLaneIo_tx_ready &&
      (!remote_pm_pending || earlier_offer_pending);
  end

  assert_rdi_ctrl_pmnak_sent_alone: assert property (
      remote_pm_pending && tx_accepted && !earlier_offer_pending |->
        is_rdi(sbLaneIo_tx_bits_data, MSGCODE_RESP) &&
            tx_subcode == SUBCODE_PMNAK
  );

  // logical_phy uses the port for this, which may be high for longer
  logic earlier_offer_at_port;
  always_ff @(posedge clk) begin
    earlier_offer_at_port <= !rst && sbLaneIo_tx_valid && !sbLaneIo_tx_ready &&
      (!pmAnswerOpen || earlier_offer_at_port);
  end

  assert_rdi_ctrl_pm_open_sends_only_pmnak: assert property (
      pmAnswerOpen && tx_accepted && !earlier_offer_at_port |->
        is_rdi(sbLaneIo_tx_bits_data, MSGCODE_RESP) &&
            tx_subcode == SUBCODE_PMNAK
  );

  cover_rdi_ctrl_pm_earlier_offer: cover property (
      remote_pm_pending && tx_accepted && tx_subcode == SUBCODE_RETRAIN
  );

  // Local request that waits for this is sent after the response, so the few
  // cycles that the rules below allow restart then. The wait lasts as long as
  // the hold and no longer, otherwise it would hide a late step.
  wire remote_pm_req = remote_req && sbLaneIo_rx_ready &&
    rx_subcode inside {SUBCODE_L1, SUBCODE_L2};
  logic pm_answer_pending;
  always_ff @(posedge clk) begin
    pm_answer_pending <= !rst && (remote_pm_req ||
        pm_answer_pending && !sideband_reset &&
      (rdi_plStateSts != STATE_LINKERROR ||
          state_changed) && !tx_resp(SUBCODE_PMNAK));
  end

  // logical_phy holds off the LTSM's words through the port, so it is up for as
  // long as the response is pending, and never permanently
  assert_rdi_ctrl_pm_open_while_resp_owed: assert property (
      remote_pm_pending |-> pmAnswerOpen
  );

  assert_rdi_ctrl_pm_open_only_while_pending: assert property (
      pmAnswerOpen && !sideband_reset |-> pm_answer_pending
  );
  logic pm_answer_ends;
  always_ff @(posedge clk) begin
    pm_answer_ends <= !rst && pm_answer_pending && (pm_handshake_ends ||
        pm_answer_ends);
  end

  assert_rdi_ctrl_pm_open_until_answered: assert property (
      pm_answer_pending && !sideband_reset && !pm_handshake_ends &&
          !pm_answer_ends |-> pmAnswerOpen
  );

  // It closes with the response, which logical_phy relies on
  assert_rdi_ctrl_pm_open_closes_with_pmnak: assert property (
      pmAnswerOpen && tx_resp(SUBCODE_PMNAK) |=> !pmAnswerOpen
  );

  // It also closes when LinkError drops the response. The remote has one
  // request open at a time, so it waits for that response until the sideband
  // resets. It gets a new one only if it requests PM again before that.
  logic pm_open_dropped, pm_requested_again, pm_open_q;
  wire pm_open_drops = pm_open_q && !pmAnswerOpen && !$past(sideband_down) &&
    !$past(tx_resp(SUBCODE_PMNAK));
  always_ff @(posedge clk) begin
    pm_open_q <= !rst && pmAnswerOpen;
    pm_open_dropped <= !rst && !sideband_down && (pm_open_dropped ||
        pm_open_drops);
    pm_requested_again <= !rst && !sideband_down && (pm_requested_again ||
      remote_pm_req && (pmAnswerOpen || pm_open_drops || pm_open_dropped));
  end

  assert_rdi_ctrl_pm_open_stays_closed_after_drop: assert property (
      (pm_open_dropped || pm_open_drops) && !pm_requested_again |->
          !pmAnswerOpen
  );

  cover_rdi_ctrl_pm_open_stays_closed_after_drop: cover property (
      pm_open_dropped && !pm_requested_again
  );

  // Remote may go to LinkError itself while it is waiting
  cover_rdi_ctrl_pm_dropped_by_remote_linkerror: cover property (
      pm_open_dropped && !pm_requested_again && remote_second_req_seen
  );

  assert_rdi_ctrl_pm_open_ends_eventually: assert property (
      pmAnswerOpen |-> s_eventually !pmAnswerOpen
  );

  // Sum of the entry latency, the floor, the queue, the packets that may be
  // inside the channel by then, each with data and its pause, and then the
  // response itself
  localparam int CYCLES_IN = 8, CYCLES_IN_QUEUE = 1, MAX_PACKETS_AHEAD = 3;
  localparam int DATA_PACKET_CYCLES = 2 * (64 + 32), MESSAGE_CYCLES = 64 + 32;

  assert_rdi_ctrl_pm_answer_within_deadline: assert property (
      CYCLES_IN + PM_NAK_FLOOR + CYCLES_IN_QUEUE +
          MAX_PACKETS_AHEAD * DATA_PACKET_CYCLES + MESSAGE_CYCLES <=
        PM_DEADLINE
  );

  // Before that the queued word and the offered word have to leave the queue,
  // or the response would wait for them too
  assert_rdi_ctrl_pm_floor_covers_queue: assert property (
      CYCLES_IN_QUEUE + MAX_PACKETS_AHEAD * DATA_PACKET_CYCLES + MESSAGE_CYCLES <=
          PM_NAK_FLOOR
  );

  cover_rdi_ctrl_pm_holds_retrain_req: cover property (
      remote_pm_pending && in_active && rdi_lpStateReq == REQ_RETRAIN &&
          stall_acked_gate_shut &&
      sbLaneIo_tx_ready && !sbLaneIo_tx_valid && !own_req_pending
  );

  // Waits are 800 and 1600 cycles, too deep for a search to reach the
  // events after them. Those covers exist only where both the design and the
  // package have short waits. The two rules that they belong to are written
  // without an implication, as its own cover would be just as deep.
  localparam bit PM_WAITS_REACHABLE = PM_NAK_FLOOR + PM_RETRY_FLOOR <= 64;
  wire pm_due = remote_pm_pending && pm_pending_cycles >= PM_NAK_FLOOR;

  assert_rdi_ctrl_pm_answer_offered_in_time: assert property (
      !pm_due || sbLaneIo_tx_valid
  );

  assert_rdi_ctrl_pm_answer_is_pmnak_after_floor: assert property (
      remote_pm_pending && remote_resp_sent |->
          tx_subcode == SUBCODE_PMNAK && pm_pending_cycles >= PM_NAK_FLOOR
  );

  cover_rdi_ctrl_pm_answer_reset: cover property (
      remote_pm_pending && remote_resp_sent && rdi_plStateSts == STATE_RESET
  );

  // PMNAK is owed in every state but LinkError
  cover_rdi_ctrl_pm_in_reset: cover property (
      remote_pm_pending && rdi_plStateSts == STATE_RESET
  );

  cover_rdi_ctrl_pm_in_active: cover property (
      remote_pm_pending && rdi_plStateSts == STATE_ACTIVE
  );

  cover_rdi_ctrl_pm_in_pmnak: cover property (
      remote_pm_pending && rdi_plStateSts == STATE_PMNAK
  );

  cover_rdi_ctrl_pm_in_retrain: cover property (
      remote_pm_pending && rdi_plStateSts == STATE_RETRAIN
  );

  cover_rdi_ctrl_pm_in_linkreset: cover property (
      remote_pm_pending && rdi_plStateSts == STATE_LINKRESET
  );

  cover_rdi_ctrl_pm_in_disabled: cover property (
      remote_pm_pending && rdi_plStateSts == STATE_DISABLED
  );
  if (PM_WAITS_REACHABLE) begin : g_pm_answer
    cover_rdi_ctrl_pm_answer_due: cover property (pm_due);

    cover_rdi_ctrl_pm_answer: cover property (
        remote_pm_pending && remote_resp_sent && rdi_plStateSts == STATE_ACTIVE
    );

    // Active was left while the request waited
    cover_rdi_ctrl_pm_answer_retrain: cover property (
        remote_pm_pending && pm_pending_cycles == 24'd9 &&
            rdi_plStateSts == STATE_ACTIVE ##[1:$]
          remote_pm_pending && remote_resp_sent &&
              rdi_plStateSts == STATE_RETRAIN
    );
  end

  // Once it has requested PM the Adapter keeps requesting until the status
  // responds. It may release the request when RDI leaves Active for any other
  // state too.
  assume_rdi_ctrl_adapter_holds_pm_req: assume property (
      $past(rdi_lpStateReq) inside {REQ_L1, REQ_L2} &&
      $past(rdi_plStateSts) == STATE_ACTIVE && rdi_plStateSts == STATE_ACTIVE |->
        rdi_lpStateReq == $past(rdi_lpStateReq)
  );

  cover_rdi_ctrl_adapter_releases_pm_req: cover property (
      $past(rdi_lpStateReq) inside {REQ_L1, REQ_L2} &&
      $past(rdi_plStateSts) == STATE_ACTIVE &&
      rdi_plStateSts inside {STATE_LINKRESET, STATE_DISABLED} &&
      rdi_lpStateReq != $past(rdi_lpStateReq)
  );

  // Local PM request is sent only for one of the Adapter, with the stall
  // done
  logic l1_requested, l2_requested;
  always_ff @(posedge clk) begin
    l1_requested <= !rst && in_active && stall_acked_gate_shut &&
      (l1_requested || rdi_lpStateReq == SUBCODE_L1[3:0]);
    l2_requested <= !rst && in_active && stall_acked_gate_shut &&
      (l2_requested || rdi_lpStateReq == SUBCODE_L2[3:0]);
  end
  wire pm_req_offered = sbLaneIo_tx_valid &&
      is_rdi(sbLaneIo_tx_bits_data, MSGCODE_REQ)
    && tx_subcode inside {SUBCODE_L1, SUBCODE_L2};
  wire pm_req_rose = pm_req_offered && !$past(pm_req_offered);

  assert_rdi_ctrl_own_pm_req_caused: assert property (
      pm_req_rose |-> tx_subcode == SUBCODE_L1 ? l1_requested : l2_requested
  );

  // PMNAK takes Active to Active.PMNAK and no other state, and nothing else
  // does. Only a LinkError in progress takes priority.
  wire pmnak_received = rx_accepted && own_req_pending && !own_req_expired &&
      !sideband_reset &&
    own_subcode inside {SUBCODE_L1, SUBCODE_L2} && own_resp &&
        !own_stall_resp &&
    rx_subcode == SUBCODE_PMNAK;
  logic [2:0] pmnak_received_q;
  always_ff @(posedge clk) begin
    pmnak_received_q <= rst ||
        sideband_reset ? '0 : {pmnak_received_q[1:0], pmnak_received};
  end

  assert_rdi_ctrl_pmnak_state_has_cause: assert property (
      rdi_plStateSts == STATE_PMNAK && $past(rdi_plStateSts) != STATE_PMNAK |->
        $past(rdi_plStateSts) == STATE_ACTIVE && |pmnak_received_q
  );

  assert_rdi_ctrl_pmnak_moves: assert property (
      pmnak_received && rdi_plStateSts == STATE_ACTIVE |->
        ##[1:3] rdi_plStateSts != STATE_ACTIVE || linkerror_caused ||
            linkerror_pending
  );

  cover_rdi_ctrl_pmnak_taken: cover property (
      pmnak_received && rdi_plStateSts == STATE_ACTIVE ##[1:3]
        rdi_plStateSts == STATE_PMNAK
  );

  // Next PM request waits 2 us, unless the remote has requested PM itself
  // or the Link has been down since, as a new Link's first request is no retry
  logic pmnak_seen;
  logic [23:0] cycles_since_pmnak;
  always_ff @(posedge clk) begin
    pmnak_seen <= !rst && !sideband_reset && (pmnak_received || pmnak_seen &&
      !(remote_req && rx_subcode inside {SUBCODE_L1, SUBCODE_L2}));
    cycles_since_pmnak <= rst ||
        pmnak_received ? 24'd1 : saturating_increment(cycles_since_pmnak);
  end

  assert_rdi_ctrl_pm_retry_waits_floor: assert property (
      !(pm_req_rose && pmnak_seen) || cycles_since_pmnak >= PM_RETRY_FLOOR
  );
  if (PM_WAITS_REACHABLE) begin : g_pm_retry
    cover_rdi_ctrl_pm_retry: cover property (
        pm_req_rose && pmnak_seen && cycles_since_pmnak < PM_RETRY_FLOOR + 8
    );
  end

  // With the exit from Active clear, or the clock request up in Reset, and the
  // sideband free, the response to a state change request is sent in a few
  // cycles. Past Active the next transition waits for all four phases of the
  // stall.
  wire stall_allows_move = in_active || !stall_busy;
  wire remote_move_pending = remote_req_pending && !remote_second_req_seen &&
    remote_subcode inside {SUBCODE_LINKRESET, SUBCODE_RETRAIN, SUBCODE_DISABLE};
  wire exit_clear = sbLaneIo_tx_ready && stall_allows_move &&
    (in_active ? stall_acked_gate_shut :
    rdi_plStateSts != STATE_RESET || rdi_plClkReq);
  logic [23:0] remote_move_cycles;
  always_ff @(posedge clk) begin
    // Response also waits for the receive side to close, so that no word of
    // the remote remains in it
    remote_move_cycles <= rst || sideband_reset || !remote_move_pending ||
        !exit_clear || rx_shut_pending ||
      rdi_plStateSts == STATE_LINKERROR ?
          '0 : saturating_increment(remote_move_cycles);
  end

  assert_rdi_ctrl_move_req_answered: assert property (
      remote_move_cycles <= 24'd4
  );

  // and the stall that clears the exit does come. With LinkError due RDI goes
  // there instead, see assert_rdi_ctrl_linkerror_eventually.
  assert_rdi_ctrl_move_req_stalls_active: assert property (
      (remote_move_pending && in_active && !linkerror_pending &&
          !linkerror_cause && !stall_busy) [*3]
        |-> 1'b0
  );

  // RDI then follows the remote down, from Reset and Retrain alike. It may go
  // to a state that outranks the requested one, and never stays or goes to a
  // lower one. A local Disabled request outranks LinkReset, so while it is
  // pending at the remote, RDI waits for its response or for the 8 ms to pass.
  // From Active the receive side has to close first, which
  // assert_rdi_ctrl_leaves_active_after_rx_shut bounds.
  wire linkreset_resp_sent = tx_accepted && !sideband_reset &&
      !remote_second_req_seen && !in_active &&
    is_msg(sbLaneIo_tx_bits_data, MSGCODE_RESP, SUBCODE_LINKRESET);
  wire disable_resp_sent = tx_accepted && !sideband_reset &&
      !remote_second_req_seen && !in_active &&
    is_msg(sbLaneIo_tx_bits_data, MSGCODE_RESP, SUBCODE_DISABLE);
  wire own_disable_offered = own_req_pending && !own_req_expired &&
      own_subcode == SUBCODE_DISABLE ||
    sbLaneIo_tx_valid && tx_subcode == SUBCODE_DISABLE &&
      is_rdi(sbLaneIo_tx_bits_data, MSGCODE_REQ);
  wire is_down = rdi_plStateSts inside {STATE_LINKRESET, STATE_DISABLED,
                                        STATE_LINKERROR};
  wire is_disabled_or_error = rdi_plStateSts inside {STATE_DISABLED,
      STATE_LINKERROR};
  logic down_move_owed, disable_move_owed;
  logic [23:0] down_move_cycles, disable_move_cycles;
  always_ff @(posedge clk) begin
    down_move_owed <= !rst && !sideband_reset && (linkreset_resp_sent ||
        down_move_owed) && !is_down;
    disable_move_owed <= !rst && !sideband_reset && (disable_resp_sent ||
        disable_move_owed) && !is_disabled_or_error;
    down_move_cycles <= rst || sideband_reset || !down_move_owed || is_down ||
        own_disable_offered ||
      pm_answer_pending &&
          disable_req_has_cause ? '0 : saturating_increment(down_move_cycles);
    disable_move_cycles <= rst || sideband_reset || !disable_move_owed ||
        is_disabled_or_error ? '0 :
      saturating_increment(disable_move_cycles);
  end

  assert_rdi_ctrl_down_resp_moves: assert property (down_move_cycles <= 24'd3);

  assert_rdi_ctrl_disable_resp_moves: assert property (
      disable_move_cycles <= 24'd3
  );

  assert_rdi_ctrl_owed_move_leaves_active: assert property (
      down_move_owed || disable_move_owed |->
          !rdi_up || rdi_plStateSts == STATE_RETRAIN
  );

  cover_rdi_ctrl_resp_moves_from_reset: cover property (
      linkreset_resp_sent && rdi_plStateSts == STATE_RESET ##[1:4]
        rdi_plStateSts == STATE_LINKRESET
  );

  cover_rdi_ctrl_resp_moves_from_retrain: cover property (
      linkreset_resp_sent && rdi_plStateSts == STATE_RETRAIN ##[1:4]
        rdi_plStateSts == STATE_LINKRESET
  );

  cover_rdi_ctrl_resp_disables_from_retrain: cover property (
      disable_resp_sent && rdi_plStateSts == STATE_RETRAIN ##[1:4]
        rdi_plStateSts == STATE_DISABLED
  );

  cover_rdi_ctrl_resp_disables_from_reset: cover property (
      disable_resp_sent && rdi_plStateSts == STATE_RESET ##[1:4]
        rdi_plStateSts == STATE_DISABLED
  );

  // Its LinkError request gets a response too, within a few cycles of a free
  // sideband. The LTSM's RESET takes down the sideband and the request with it.
  logic linkerror_resp_owed;
  logic [23:0] linkerror_resp_cycles;
  always_ff @(posedge clk) begin
    linkerror_resp_owed <= !rst && !sideband_reset &&
        !tx_resp(SUBCODE_LINKERROR) &&
      (linkerror_resp_owed || rx_req(SUBCODE_LINKERROR));
    linkerror_resp_cycles <= rst || sideband_reset || !linkerror_resp_owed ||
        !sbLaneIo_tx_ready ? '0 :
      saturating_increment(linkerror_resp_cycles);
  end

  assert_rdi_ctrl_linkerror_answered: assert property (
      linkerror_resp_cycles <= 24'd4
  );

  cover_rdi_ctrl_linkerror_answered: cover property (
      rx_req(SUBCODE_LINKERROR) ##[1:8] tx_resp(SUBCODE_LINKERROR)
  );

  cover_rdi_ctrl_resp_in_disabled: cover property (
      remote_resp_sent && remote_subcode == SUBCODE_LINKRESET &&
          rdi_plStateSts == STATE_DISABLED
  );

  cover_rdi_ctrl_retrain_resp_in_linkreset: cover property (
      remote_resp_sent && remote_subcode == SUBCODE_RETRAIN &&
          rdi_plStateSts == STATE_LINKRESET
  );

  // LinkError out of Active or Retrain signals the remote within a few cycles
  // of a free sideband, once the response to a request already sent has arrived
  // or is late
  logic linkerror_msg_owed;
  logic [23:0] linkerror_msg_cycles;
  always_ff @(posedge clk) begin
    linkerror_msg_owed <= !rst && (rdi_up || linkerror_msg_owed) &&
      (rdi_up || rdi_plStateSts == STATE_LINKERROR) &&
      !(rdi_plStateSts == STATE_LINKERROR && linkerror_msg_sent) &&
      !tx_handshake_msg(SUBCODE_LINKERROR);
    linkerror_msg_cycles <= rst || rdi_plStateSts != STATE_LINKERROR ||
        !linkerror_msg_owed ||
      linkerror_msg_sent || link_down || own_req_pending && !own_req_expired ||
          !sbLaneIo_tx_ready ?
      '0 : saturating_increment(linkerror_msg_cycles);
  end

  assert_rdi_ctrl_linkerror_from_up_tells_remote: assert property (
      linkerror_msg_cycles <= 24'd4
  );

  cover_rdi_ctrl_linkerror_req_after_open_req: cover property (
      rdi_plStateSts == STATE_LINKERROR && own_req_pending &&
          own_subcode != SUBCODE_LINKERROR
        ##[1:30] tx_accepted && is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ,
                                   SUBCODE_LINKERROR)
  );

  // RDI is about to leave Active with only the receive side left to close, so
  // nothing new starts there. It does leave once that is closed, unless a local
  // request that outranks the remote's still waits for its response. The LTSM's
  // RESET drops requests without a response, but the chip never reaches it with
  // RDI still Active.
  logic own_exit_agreed, exit_dropped;
  always_ff @(posedge clk) begin
    own_exit_agreed <= !rst && in_active && (own_exit_agreed ||
        !sideband_reset &&
      (rx_success_resp(SUBCODE_RETRAIN) || rx_success_resp(SUBCODE_LINKRESET) ||
       rx_success_resp(SUBCODE_DISABLE)));
    exit_dropped <= !rst && in_active && (exit_dropped || sideband_reset);
  end
  wire leaving = in_active && (rxHold && !exit_dropped || own_exit_agreed);
  logic [23:0] leaving_cycles;
  always_ff @(posedge clk) begin
    leaving_cycles <= rst || sideband_reset || !leaving || rx_shut_pending ||
        trdyEnable ||
      trdyOpen || !sbLaneIo_tx_ready || own_req_pending && !own_req_expired ||
      pm_answer_pending && (linkreset_req_has_cause ||
          disable_req_has_cause) ? '0 : saturating_increment(leaving_cycles);
  end

  assert_rdi_ctrl_leaves_active_after_rx_shut: assert property (
      leaving_cycles <= 24'd4
  );

  // Adapter's LinkReset or Disabled is sent promptly from Active or
  // Retrain, whatever else was requested before, once no request is open
  wire down_due = rdi_up && $past(rdi_up) && !sideband_reset &&
    rdi_lpStateReq inside {REQ_LINKRESET, REQ_DISABLE} &&
    rdi_lpStateReq == $past(rdi_lpStateReq) && exit_clear &&
    !(own_req_pending && !own_req_expired) && !own_retrain_pending &&
        !internalRetrainRequest &&
    !linkerror_pending && !linkerror_cause && !remote_move_pending &&
        !state_changed && !leaving;
  logic [23:0] down_due_cycles;
  always_ff @(posedge clk) begin
    down_due_cycles <= rst || !down_due ||
        pm_answer_pending ? '0 : saturating_increment(down_due_cycles);
  end

  assert_rdi_ctrl_adapter_down_req_prompt: assert property (
      down_due_cycles <= 24'd4
  );

  cover_rdi_ctrl_down_req_drops_active: cover property (
      rdi_plStateSts == STATE_RETRAIN && own_resp && own_subcode == SUBCODE_ACTIVE
        ##[1:12] tx_accepted && is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ,
                                   SUBCODE_DISABLE)
  );

  // Retrain from Active is sent just as promptly, for the Adapter or for the
  // Physical Layer, and RDI changes state only on the remote's response or the
  // local one
  wire retrain_due = in_active && $past(in_active) && !sideband_reset &&
    (rdi_lpStateReq == REQ_RETRAIN && $past(rdi_lpStateReq) == REQ_RETRAIN ||
     own_retrain_pending) &&
    exit_clear && !(own_req_pending && !own_req_expired) &&
        !linkerror_pending && !linkerror_cause &&
    !remote_move_pending && !state_changed && !leaving;
  logic [23:0] retrain_due_cycles;
  logic retrain_handshake_done;
  always_ff @(posedge clk) begin
    retrain_due_cycles <= rst || !retrain_due ||
        pm_answer_pending ? '0 : saturating_increment(retrain_due_cycles);
    retrain_handshake_done <= !rst && in_active &&
      (retrain_handshake_done || rx_success_resp(SUBCODE_RETRAIN) ||
          tx_resp(SUBCODE_RETRAIN));
  end

  assert_rdi_ctrl_retrain_req_prompt: assert property (
      retrain_due_cycles <= 24'd4
  );

  assert_rdi_ctrl_retrain_after_handshake: assert property (
      state_changed && rdi_plStateSts == STATE_RETRAIN |->
        $past(retrain_handshake_done || rx_success_resp(SUBCODE_RETRAIN) ||
            tx_resp(SUBCODE_RETRAIN))
  );

  cover_rdi_ctrl_retrain_asked: cover property (
      in_active && rdi_lpStateReq == REQ_RETRAIN && tx_accepted &&
      is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ, SUBCODE_RETRAIN)
  );

  cover_rdi_ctrl_retrain_own: cover property (
      own_retrain_pending && rdi_lpStateReq == REQ_ACTIVE && tx_accepted &&
      is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ, SUBCODE_RETRAIN)
  );

  // Active entry handshake. Once the Adapter has driven NOP and then
  // requested Active, with the wake and clock handshakes done from Reset, or
  // training done from Retrain, the local request is sent, the remote's is
  // answered, and RDI goes to Active once both responses have been sent.
  wire entry_ready = !stall_busy && rdi_lpStateReq == REQ_ACTIVE &&
    $past(rdi_lpStateReq) == REQ_ACTIVE && sbLaneIo_tx_ready &&
        !linkerror_pending &&
    !linkerror_cause && !state_changed && !sideband_reset &&
        !remote_move_pending &&
    (rdi_plStateSts == STATE_RESET && active_after_nop && rdi_plInbandPres &&
       rdi_lpWakeReq && rdi_plWakeAck && rdi_plClkReq && rdi_lpClkAck ||
     rdi_plStateSts == STATE_RETRAIN && ltsmState == LT_LINKINIT &&
       (retrain_active_after_nop || !retrain_from_active));

  // Adapter that requests LinkReset or Disabled in between may have ended
  // the local request, so RDI then either sends the request again or changes
  // state
  logic entry_req_sent, entry_resp_received, entry_resp_sent, entry_resp_left,
      entry_dropped;
  logic [23:0] entry_req_cycles, entry_resp_cycles, entry_move_cycles,
      dropped_entry_cycles;
  wire entry_done = entry_ready && entry_resp_received && entry_resp_left &&
      !tx_active_req &&
    !(own_req_pending && !own_req_expired);
  always_ff @(posedge clk) begin
    if (rst || state_changed || sideband_reset) begin
      entry_req_sent <= 1'b0;
      entry_resp_received <= 1'b0;
      entry_resp_sent <= 1'b0;
      entry_resp_left <= 1'b0;
      entry_dropped <= 1'b0;
    end else begin
      entry_req_sent <= entry_req_sent || tx_active_req;
      entry_resp_received <= !tx_active_req && (entry_resp_received ||
          entry_req_sent && rx_active_resp);
      entry_resp_sent <= entry_resp_sent || tx_active_resp;
      entry_resp_left <= entry_resp_left ||
          entry_resp_sent && !active_resp_pending;
      entry_dropped <= !tx_active_req && (entry_dropped ||
        entry_req_sent && rdi_lpStateReq inside {REQ_LINKRESET, REQ_DISABLE});
    end
    entry_req_cycles <= rst || !entry_ready || entry_req_sent ||
        own_req_pending && !own_req_expired ||
      pm_answer_pending ? '0 : saturating_increment(entry_req_cycles);
    entry_resp_cycles <= rst || !entry_ready || !remote_req_pending ||
        remote_second_req_seen ||
      remote_subcode != SUBCODE_ACTIVE ?
          '0 : saturating_increment(entry_resp_cycles);
    entry_move_cycles <= rst || !entry_done ||
        entry_dropped ? '0 : saturating_increment(entry_move_cycles);
    dropped_entry_cycles <= rst || !entry_done || !entry_dropped ||
        pm_answer_pending ? '0 :
      saturating_increment(dropped_entry_cycles);
  end

  assert_rdi_ctrl_entry_req_prompt: assert property (entry_req_cycles <= 24'd4);

  assert_rdi_ctrl_entry_resp_prompt: assert property (
      entry_resp_cycles <= 24'd4
  );

  assert_rdi_ctrl_entry_moves_to_active: assert property (
      entry_move_cycles <= 24'd3 && dropped_entry_cycles <= 24'd6
  );

  cover_rdi_ctrl_entry_req_dropped: cover property (
      entry_dropped && entry_done
  );

  cover_rdi_ctrl_entry_after_remote_req: cover property (
      entry_ready && entry_resp_sent && !entry_req_sent
  );

  cover_rdi_ctrl_entry_before_remote_req: cover property (
      entry_ready && entry_resp_received && !entry_resp_sent
  );

  // Any cause of LinkError, the remote's request included, does take RDI there.
  // In Active this happens once pl_trdy's gate and the receive side have
  // closed, which they eventually do.
  logic [23:0] linkerror_move_cycles;
  always_ff @(posedge clk) begin
    linkerror_move_cycles <= rst || !linkerror_pending ||
        rdi_plStateSts == STATE_LINKERROR ||
      in_active && (trdyEnable || trdyOpen ||
          rx_shut_pending) ? '0 : saturating_increment(linkerror_move_cycles);
  end

  assert_rdi_ctrl_linkerror_prompt: assert property (
      linkerror_move_cycles <= 24'd2
  );

  assert_rdi_ctrl_linkerror_eventually: assert property (
      linkerror_pending |-> s_eventually rdi_plStateSts == STATE_LINKERROR
  );

  cover_rdi_ctrl_remote_linkerror: cover property (
      rx_req(SUBCODE_LINKERROR) && in_active && !linkErrorHold &&
          !internalLinkError
        ##[1:12] rdi_plStateSts == STATE_LINKERROR && remoteOnlyLinkError
  );

  // Disabled outranks LinkReset. With a local Disabled request open, the
  // remote's LinkReset request is answered and RDI follows the local one. That
  // one ends once RDI is in Disabled, has its response, or times out.
  logic own_disable_done;
  always_ff @(posedge clk) begin
    own_disable_done <= !rst && !tx_rdi_req &&
      (own_disable_done || rdi_plStateSts == STATE_DISABLED);
  end
  wire own_disable_waiting = own_req_pending &&
      own_subcode == SUBCODE_DISABLE && !own_disable_done && !own_req_expired;

  assert_rdi_ctrl_disabled_outranks_linkreset: assert property (
      state_entered && rdi_plStateSts == STATE_LINKRESET |->
          !$past(own_disable_waiting)
  );
  logic linkreset_resp_seen;
  always_ff @(posedge clk) begin
    linkreset_resp_seen <= !rst && own_disable_waiting && rdi_up &&
      (linkreset_resp_seen || tx_resp(SUBCODE_LINKRESET));
  end

  cover_rdi_ctrl_disabled_outranks_linkreset: cover property (
      state_entered && rdi_plStateSts == STATE_DISABLED &&
          $past(linkreset_resp_seen) &&
      $past(own_resp && !own_stall_resp, 2)
  );

  // Same if the Adapter requested Disabled before the remote requested
  // LinkReset. Another local request has to end first, as only one may be open,
  // and RDI then goes to Disabled by way of LinkReset.
  logic disable_requested_first, own_retrain_pending;
  always_ff @(posedge clk) begin
    own_retrain_pending <= !rst && in_active &&
      (own_retrain_pending || internalRetrainRequest);
  end
  wire other_req_pending = own_req_pending && own_subcode != SUBCODE_DISABLE ||
      own_retrain_pending ||
    own_linkreset_agreed ||
    own_exit_agreed && own_subcode != SUBCODE_DISABLE ||
    internalRetrainRequest ||
        sbLaneIo_tx_valid && tx_subcode != SUBCODE_DISABLE &&
      is_rdi(sbLaneIo_tx_bits_data, MSGCODE_REQ);
  always_ff @(posedge clk) begin
    if (rst || sideband_reset || !rdi_up || rdi_lpStateReq != REQ_DISABLE ||
        other_req_pending) disable_requested_first <= 1'b0;
    else if (rx_req(SUBCODE_LINKRESET)) begin
      disable_requested_first <= !remote_second_req_seen && !remote_req_busy &&
      $past(rdi_lpStateReq) == REQ_DISABLE && !$past(other_req_pending);
    end
  end

  assert_rdi_ctrl_adapter_disabled_outranks_linkreset: assert property (
      state_entered && rdi_plStateSts == STATE_LINKRESET |->
        !$past(disable_requested_first && !other_req_pending &&
            rdi_lpStateReq == REQ_DISABLE)
  );

  cover_rdi_ctrl_adapter_disabled_outranks_linkreset: cover property (
      disable_requested_first ##[1:20] rdi_plStateSts == STATE_DISABLED
  );

  // By way of LinkReset the next status is Disabled, or LinkError
  assert_rdi_ctrl_disabled_follows_linkreset: assert property (
      rdi_plStateSts == STATE_LINKRESET && rdi_lpStateReq == REQ_DISABLE ##1
        rdi_lpStateReq == REQ_DISABLE |->
        rdi_plStateSts inside {STATE_LINKRESET, STATE_DISABLED, STATE_LINKERROR}
  );

  // Local LinkReset or Disabled request lasts through a Retrain. Its response
  // takes RDI down, even if the remote's Retrain is answered in that cycle.
  // From Active that is one cycle later, or once the receive side is closed,
  // which assert_rdi_ctrl_leaves_active_after_rx_shut bounds. From Retrain the
  // stall has to be over.
  logic down_resp_received;
  logic [23:0] down_resp_cycles;
  always_ff @(posedge clk) begin
    down_resp_received <= !rst && !sideband_reset && rdi_up &&
        (down_resp_received ||
      own_resp && !own_stall_resp && !own_req_expired &&
      own_subcode inside {SUBCODE_LINKRESET, SUBCODE_DISABLE});
    down_resp_cycles <= rst || sideband_reset || !down_resp_received ||
        !rdi_up || rx_shut_pending ||
      !stall_allows_move ? '0 : saturating_increment(down_resp_cycles);
  end

  assert_rdi_ctrl_answered_down_req_moves: assert property (
      down_resp_cycles <= 24'd3
  );

  cover_rdi_ctrl_answered_down_req_moves: cover property (
      rdi_plStateSts == STATE_RETRAIN && own_resp && !own_stall_resp &&
      own_subcode inside {SUBCODE_LINKRESET, SUBCODE_DISABLE}
  );

  // In LinkReset the Link is down already. Unless it is training there is no
  // need to inform the remote, so Disabled needs no handshake and cannot time
  // out. Only the stall that led here has to be over.
  wire local_disable_requested = rdi_plStateSts == STATE_LINKRESET &&
    rdi_lpStateReq == REQ_DISABLE && !plPhyInRecenter && !stall_busy;

  assert_rdi_ctrl_disable_in_linkreset_is_local: assert property (
      local_disable_requested |->
          ##[1:3] rdi_plStateSts != STATE_LINKRESET || !local_disable_requested
  );

  assert_rdi_ctrl_no_disable_req_from_linkreset: assert property (
      rdi_plStateSts == STATE_LINKRESET && !plPhyInRecenter |->
        !(tx_accepted &&
            is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ, SUBCODE_DISABLE))
  );

  // While the Link trains, the remote has to be informed, by the local request
  // or by the response to its own
  logic disable_told;
  always_ff @(posedge clk) begin
    disable_told <= !rst && rdi_plStateSts == STATE_LINKRESET &&
      (disable_told || rx_success_resp(SUBCODE_DISABLE) ||
          tx_resp(SUBCODE_DISABLE));
  end

  assert_rdi_ctrl_disable_in_training_has_handshake: assert property (
      state_changed && previous_state == STATE_LINKRESET &&
          rdi_plStateSts == STATE_DISABLED &&
      $past(plPhyInRecenter && !link_down) |->
        $past(disable_told || rx_success_resp(SUBCODE_DISABLE) ||
            tx_resp(SUBCODE_DISABLE))
  );

  // Request is sent once SBINIT and the stall are over. A request that
  // received no response on the previous Link is sent again.
  wire disable_tell_due = rdi_plStateSts == STATE_LINKRESET && !state_changed &&
    rdi_lpStateReq == REQ_DISABLE && $past(rdi_lpStateReq) == REQ_DISABLE &&
    plPhyInRecenter && !link_down && !sideband_reset && sbLaneIo_tx_ready &&
    ltsmState != LT_SBINIT && !stall_busy &&
        !(own_req_pending && !own_req_expired) &&
    !tx_rdi_req && !remote_move_pending && !linkerror_pending &&
        !linkerror_cause && !disable_told;
  logic [23:0] disable_tell_cycles;
  always_ff @(posedge clk) begin
    disable_tell_cycles <= rst || !disable_tell_due ||
        pm_answer_pending ? '0 : saturating_increment(disable_tell_cycles);
  end

  assert_rdi_ctrl_disable_req_sent_in_training: assert property (
      disable_tell_cycles <= 24'd4
  );

  cover_rdi_ctrl_disable_req_sent_in_training: cover property (
      disable_tell_due ##[1:4] tx_accepted && rdi_plStateSts == STATE_LINKRESET &&
        is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ, SUBCODE_DISABLE)
  );

  cover_rdi_ctrl_disable_in_linkreset_is_local: cover property (
      local_disable_requested && !link_down ##1 rdi_plStateSts == STATE_DISABLED
  );

  // Receive side stays open in Active until the remote has sent its last
  // word. That is once its request to leave, or its response to the local one,
  // has arrived, as it sends both only after its data. LinkError waits for no
  // data.
  logic exit_msg_seen;
  wire exit_msg = rx_req(SUBCODE_RETRAIN) || rx_req(SUBCODE_LINKRESET) ||
    rx_req(SUBCODE_DISABLE) || rx_success_resp(SUBCODE_RETRAIN) ||
        rx_success_resp(SUBCODE_LINKRESET) ||
    rx_success_resp(SUBCODE_DISABLE);
  always_ff @(posedge clk) begin
    if (rst) begin
      exit_msg_seen <= 1'b0;
    end else begin
      exit_msg_seen <= exit_msg ||
        exit_msg_seen && (in_active || retrain_resp_owed || linkreset_resp_owed ||
            disable_resp_owed);
    end
  end

  assert_rdi_ctrl_rx_open_until_exit_msg: assert property (
      $rose(rxHold) |->
          $past(exit_msg_seen || exit_msg || linkerror_pending ||
          linkerror_cause)
  );

  // With words still due it closes only once the chip has been signaled
  assert_rdi_ctrl_rx_cut_told: assert property (
      $rose(rxHold) |-> $past(exit_msg_seen || exit_msg) || rxDrop
  );

  cover_rdi_ctrl_rx_cut: cover property (
      $rose(rxHold) && !$past(exit_msg_seen || exit_msg)
  );

  // On a request of the remote it also stays open until the Adapter has
  // stalled, as RDI can only leave then
  assert_rdi_ctrl_rx_open_until_stall_ack: assert property (
      $rose(rxHold) |->
          $past(stall_acked_gate_shut || linkerror_pending || linkerror_cause)
  );

  // It is signaled to close as soon as only that remains
  logic [23:0] hold_due_cycles;
  always_ff @(posedge clk) begin
    hold_due_cycles <= rst || rst_q || !in_active || rxHold ||
      !(linkerror_pending ||
          remote_move_pending &&
          stall_acked_gate_shut) ? '0 : saturating_increment(hold_due_cycles);
  end

  assert_rdi_ctrl_rx_hold_prompt: assert property (hold_due_cycles <= 24'd2);

  // Transition of each kind that found the receive side still open
  cover_rdi_ctrl_rx_shut_wait_remote_req: cover property (
      rx_shut_pending && remote_move_pending
          ##[1:$] rdi_plStateSts == STATE_RETRAIN
  );

  cover_rdi_ctrl_rx_shut_wait_own_resp: cover property (
      rx_shut_pending && own_resp && own_subcode == SUBCODE_RETRAIN ##[1:$]
        rdi_plStateSts == STATE_RETRAIN
  );

  cover_rdi_ctrl_rx_shut_wait_linkerror: cover property (
      rx_shut_pending && linkerror_pending
          ##[1:$] rdi_plStateSts == STATE_LINKERROR
  );

  // Active request does end LinkReset or Disabled, once their link reset is
  // done. An open local request, a message that still waits for the sideband
  // and a transition requested by the remote end first. A request that timed
  // out as the Link went down is pending again if software extends the time or
  // the remote responds with Stall, so its wait restarts. The time starts once
  // the request has left the die, as above.
  logic [24:0] req_wait_cycles;
  always_ff @(posedge clk) begin
    if (rst || sideband_reset) begin
      req_wait_cycles <= '0;
    end else begin
      req_wait_cycles <= tx_rdi_req || req_word_pending || own_stall_resp ||
          !own_req_pending ? 25'd1 :
                       req_wait_cycles == '1 ?
                           req_wait_cycles : req_wait_cycles + 25'd1;
    end
  end
  wire req_wait_expired = timeout_enabled && req_wait_cycles > handshakeTimeout;
  wire down_exit_due = rdi_plStateSts inside {STATE_LINKRESET,
      STATE_DISABLED} &&
    !state_changed && down_reset_seen && !stall_busy &&
    rdi_lpStateReq == REQ_ACTIVE &&
    $past(rdi_lpStateReq) == REQ_ACTIVE && !linkerror_pending &&
        !linkerror_cause &&
    (sideband_down ||
        sbLaneIo_tx_ready && !remote_move_pending &&
        !(own_req_pending && !req_wait_expired));
  logic [23:0] down_exit_cycles;
  always_ff @(posedge clk) begin
    down_exit_cycles <= rst ||
        !down_exit_due ? '0 : saturating_increment(down_exit_cycles);
  end

  assert_rdi_ctrl_down_state_exit_prompt: assert property (
      down_exit_cycles <= 24'd3
  );

  cover_rdi_ctrl_down_state_exit_prompt: cover property (
      down_exit_due ##1 rdi_plStateSts == STATE_RESET
  );

  // Adapter's LinkReset or Disabled after a NOP does end Reset. A Link that
  // is down moves immediately. One that is training informs the remote first,
  // once SBINIT has the sideband up, and changes state on the response.
  wire reset_down_requested = rdi_plStateSts == STATE_RESET && !state_changed &&
      nop_seen &&
    rdi_lpStateReq inside {REQ_LINKRESET, REQ_DISABLE} &&
    rdi_lpStateReq == $past(rdi_lpStateReq) && !linkerror_pending &&
        !linkerror_cause;
  wire reset_down_due = reset_down_requested && rdi_plClkReq &&
    ltsmState == ltsm_state_q &&
    (sideband_down ||
        sbLaneIo_tx_ready && !remote_move_pending &&
        !(own_req_pending && !own_req_expired) &&
                (link_down || ltsmState != LT_SBINIT));
  logic reset_down_sent;
  logic [23:0] reset_down_cycles;
  always_ff @(posedge clk) begin
    reset_down_sent <= !rst && reset_down_requested && !link_down &&
      (reset_down_sent || tx_down_req);
    reset_down_cycles <= rst || !reset_down_due || reset_down_sent ||
        pm_answer_pending ?
      '0 : saturating_increment(reset_down_cycles);
  end

  assert_rdi_ctrl_reset_down_req_prompt: assert property (
      reset_down_cycles <= 24'd4
  );

  assert_rdi_ctrl_reset_down_req_gets_clk: assert property (
      reset_down_requested |->
          s_eventually (rdi_plClkReq || !reset_down_requested)
  );

  assert_rdi_ctrl_reset_down_resp_moves: assert property (
      rdi_plStateSts == STATE_RESET && own_resp && !own_stall_resp &&
          !own_req_expired &&
      !sideband_reset &&
          own_subcode inside {SUBCODE_LINKRESET, SUBCODE_DISABLE} |->
        ##[1:4] rdi_plStateSts != STATE_RESET || sideband_reset
  );

  cover_rdi_ctrl_reset_down_local: cover property (
      link_down && reset_down_due ##1 rdi_plStateSts == STATE_LINKRESET
  );

  cover_rdi_ctrl_reset_down_told: cover property (
      rdi_plStateSts == STATE_RESET && own_resp && !own_stall_resp &&
      own_subcode == SUBCODE_DISABLE ##[1:4] rdi_plStateSts == STATE_DISABLED
  );

  // Gate opens in Active and in a drain, and Active is left
  cover_rdi_ctrl_trdy_active: cover property (
      trdyEnable && rdi_plStateSts == 4'h1
  );

  cover_rdi_ctrl_trdy_drain: cover property (
      trdyEnable && rdi_plStateSts == 4'ha
  );

  cover_rdi_ctrl_trdy_exit: cover property (
      $past(rdi_plStateSts == 4'h1) && rdi_plStateSts != 4'h1
  );

endmodule

bind RdiControllerView rdi_controller_fv u_fv (.lp_offer(), .*);

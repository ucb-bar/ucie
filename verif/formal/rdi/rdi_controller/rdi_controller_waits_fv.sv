// Unbounded waits of the PHY towards the Adapter on RDI. No request of the
// Adapter is left pending, whatever the remote and the training do.
// rdi_controller_fv checks the steps in between and their bounds.

module rdi_controller_waits_fv
  import spec_ltsm_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic [3:0] rdi_plStateSts,
  input logic [3:0] rdi_lpStateReq,
  input logic rdi_plStallReq,
  input logic rdi_lpStallAck,
  input logic rdi_plClkReq,
  input logic rdi_lpClkAck,
  input logic rdi_lpWakeReq,
  input logic rdi_plWakeAck,
  input logic rdi_plInbandPres,
  input logic plPhyInRecenter,
  input logic linkErrorHold,
  input logic internalReset,
  input logic downMovePending,
  input logic internalLinkError,
  input logic internalRetrainRequest,
  input logic liveLinkTimeout,
  input logic trdyEnable,
  input logic trdyOpen,
  input logic [23:0] handshakeTimeout,
  input logic [23:0] linkErrorMin,
  input logic [3:0] ltsmState,
  input logic sbLaneIo_tx_ready,
  input logic [2:0] sbTxCount_taken,
  input logic [2:0] sbTxCount_left,
  input logic sbLaneIo_tx_valid,
  input logic [127:0] sbLaneIo_tx_bits_data,
  input logic sbLaneIo_rx_ready,
  input logic sbLaneIo_rx_valid,
  input logic [127:0] sbLaneIo_rx_bits_data,

  // Unconnected, so the formal tool chooses the Adapter's offer, the TX
  // domain's pl_trdy, LogicalPhy's pl_trainerror, and the times after which the
  // remote stalls no more and no retrain or error occurs
  input logic lp_offer,
  input logic pl_trdy,
  input logic pl_trainerror,
  input logic [2:0] settles
);

  default clocking cb @(posedge clk); endclocking

  // Domain reset may come at any time, and the rules skip the cycle after it
  logic rst_q;
  always_ff @(posedge clk) rst_q <= rst;
  wire rst_out = rst || rst_q;
  default disable iff (rst_out);

  localparam logic [3:0] STATE_RESET = 4'h0, STATE_ACTIVE = 4'h1,
      STATE_PMNAK = 4'h3,
    STATE_LINKRESET = 4'h9, STATE_LINKERROR = 4'ha, STATE_RETRAIN = 4'hb,
    STATE_DISABLED = 4'hc;
  localparam logic [3:0] REQ_NOP = 4'h0, REQ_ACTIVE = 4'h1,
    REQ_LINKRESET = 4'h9, REQ_RETRAIN = 4'hb, REQ_DISABLED = 4'hc;
  wire in_active = rdi_plStateSts inside {STATE_ACTIVE, STATE_PMNAK};
  wire is_down = rdi_plStateSts inside {STATE_LINKRESET, STATE_DISABLED};

  ///////////////////////////////////////////
  // PHY assumptions of the Adapter target //
  ///////////////////////////////////////////
  rdi_phy_props #(
    .HAS_STATE_RULES(1'b0), .HAS_DATA_RULES(1'b0)
  ) u_phy (
    .clk, .rst, .tx_clk(clk), .tx_rst(rst), .rx_clk(clk), .rx_rst(rst),
    .rdi_state(rdi_plStateSts), .inband_pres(rdi_plInbandPres), .trdy(pl_trdy),
    .valid('0), .error('0), .trainerror(pl_trainerror), .cerror('0),
    .nferror('0), .phyinrecenter(plPhyInRecenter), .max_speedmode('0),
    .lnk_cfg('0), .stall_req(rdi_plStallReq), .stall_ack(rdi_lpStallAck),
    .clk_req(rdi_plClkReq), .clk_ack(rdi_lpClkAck),
    .lp_state_req(rdi_lpStateReq), .lp_linkerror(linkErrorHold),
    .lp_offer, .link_error_min(linkErrorMin));

  // With no stall the PHY accepts words in Active, or it changes state or
  // stalls
  assert_rdi_waits_trdy_eventually: assert property (
      in_active && !rdi_plStallReq && !rdi_lpStallAck && lp_offer |->
        s_eventually (pl_trdy || !in_active || rdi_plStallReq || !lp_offer)
  );

  // Drain in LinkError may run out of time with a word still offered
  cover_rdi_waits_drain_times_out: cover property (
      rdi_plStateSts == STATE_LINKERROR && rdi_plStallReq && !rdi_lpStallAck &&
      lp_offer && $fell(trdyOpen) ##1 !trdyOpen && lp_offer
  );

  //////////////////////////////////
  // Remote requests out of Reset //
  //////////////////////////////////
  // Each request counts immediately, and only the LTSM's RESET drops it. The
  // spec permits the transition for LinkError without requiring it, and this
  // design performs it.
  localparam logic [4:0] OPCODE_MSG_NO_DATA = 5'b10010;
  localparam logic [7:0] MSGCODE_REQ = 8'h01, MSGCODE_RESP = 8'h02,
      SUBCODE_ACTIVE = 8'h01,
    SUBCODE_LINKRESET = 8'h09, SUBCODE_LINKERROR = 8'h0a,
        SUBCODE_RETRAIN = 8'h0b,
    SUBCODE_DISABLE = 8'h0c;
  function automatic logic is_msg(
      logic [127:0] w, logic [7:0] code, logic [7:0] sub);
    return w[4:0] == OPCODE_MSG_NO_DATA && w[21:14] == code && w[39:32] == sub;
  endfunction
  wire tx_accepted = sbLaneIo_tx_valid && sbLaneIo_tx_ready;
  wire rx_accepted = sbLaneIo_rx_valid && sbLaneIo_rx_ready;
  wire link_down = ltsmState inside {LT_RESET, LT_TRAINERROR};
  function automatic logic rx_req(logic [7:0] sub);
    return rx_accepted && is_msg(sbLaneIo_rx_bits_data, MSGCODE_REQ, sub);
  endfunction
  logic remote_linkreset_pending, remote_disable_pending,
      remote_linkerror_pending;
  wire waits_in_reset = rdi_plStateSts == STATE_RESET && ltsmState != LT_RESET;
  always_ff @(posedge clk) begin
    if (rst || !waits_in_reset) begin
      {remote_linkreset_pending, remote_disable_pending,
          remote_linkerror_pending} <= '0;
    end else begin
      remote_linkreset_pending <= remote_linkreset_pending ||
          rx_req(SUBCODE_LINKRESET);
      remote_disable_pending <= remote_disable_pending ||
          rx_req(SUBCODE_DISABLE);
      remote_linkerror_pending <= remote_linkerror_pending ||
          rx_req(SUBCODE_LINKERROR);
    end
  end

  assert_rdi_waits_reset_remote_linkreset_served: assert property (
      remote_linkreset_pending |-> s_eventually !remote_linkreset_pending
  );

  assert_rdi_waits_reset_remote_disable_served: assert property (
      remote_disable_pending |-> s_eventually !remote_disable_pending
  );

  assert_rdi_waits_reset_remote_linkerror_served: assert property (
      remote_linkerror_pending |-> s_eventually !remote_linkerror_pending
  );

  // The same for a request that can't be answered any more, which delays
  // training
  assert_rdi_waits_down_move_ends: assert property (
      downMovePending |-> s_eventually !downMovePending
  );

  ///////////////////////////////////////
  // Active entry after both responses //
  ///////////////////////////////////////
  // Whatever lp_state_req has become since, as both sides have agreed. A Link
  // that has just gone down, a LinkError or a request to go down takes
  // priority.
  wire in_entry_state = rdi_plStateSts inside {STATE_RESET, STATE_RETRAIN};

  // Every local word is eventually sent, whatever is queued behind it
  assume_rdi_waits_tx_words_leave: assume property (
      sbTxCount_taken != sbTxCount_left |->
          s_eventually $changed(sbTxCount_left)
  );
  logic active_resp_given, active_resp_received;
  always_ff @(posedge clk) begin
    if (rst || !in_entry_state || link_down) begin
      {active_resp_given, active_resp_received} <= '0;
    end else begin
      active_resp_given <= active_resp_given ||
        tx_accepted &&
            is_msg(sbLaneIo_tx_bits_data, MSGCODE_RESP, SUBCODE_ACTIVE);
      active_resp_received <= active_resp_received ||
        rx_accepted &&
            is_msg(sbLaneIo_rx_bits_data, MSGCODE_RESP, SUBCODE_ACTIVE) &&
        sbLaneIo_rx_bits_data[55:40] == '0;
    end
  end

  assert_rdi_waits_active_after_both_resps: assert property (
      active_resp_given && active_resp_received |->
          s_eventually (in_active || is_down ||
        rdi_plStateSts == STATE_LINKERROR || link_down)
  );

  ////////////////////
  // Unwanted stall //
  ////////////////////
  // RDI may drop the stall in Active and stay there, but not while a transition
  // is still wanted. A request that was sent to the remote or received from it
  // has to be followed even if the Adapter has withdrawn its own.
  wire exit_requested = rdi_lpStateReq inside {REQ_LINKRESET, REQ_RETRAIN,
                                         REQ_DISABLED};
  function automatic logic tx_req(logic [7:0] sub);
    return tx_accepted && is_msg(sbLaneIo_tx_bits_data, MSGCODE_REQ, sub);
  endfunction
  wire tx_move_req = tx_req(SUBCODE_LINKRESET) || tx_req(SUBCODE_RETRAIN) ||
    tx_req(SUBCODE_DISABLE);
  wire rx_move_req = rx_req(SUBCODE_LINKRESET) || rx_req(SUBCODE_RETRAIN) ||
    rx_req(SUBCODE_DISABLE);

  // Remote's Retrain is a request from its Active, which it enters once it
  // has sent and received Rsp.Active. It can't have the local one before that
  // has left the die. A new handshake or the local response shows that it has
  // left Active again.
  logic remote_gave_resp, remote_got_resp, active_resp_not_left,
      active_resp_pending;
  wire tx_active_resp = tx_accepted &&
    is_msg(sbLaneIo_tx_bits_data, MSGCODE_RESP, SUBCODE_ACTIVE);
  sideband_tx_way_model u_rsp_way (
    .clk, .rst, .gives(tx_active_resp &&
        !(active_resp_not_left && active_resp_pending)),
    .taken(sbTxCount_taken), .left(sbTxCount_left),
        .word_pending(active_resp_pending));
  wire rx_active_resp = rx_resp && !rx_stall_resp &&
    sbLaneIo_rx_bits_data[39:32] == SUBCODE_ACTIVE;

  // Response to the local request that arrives after the remote left Active
  // does not cause a transition
  wire rx_retrain_resp = rx_resp && !rx_stall_resp &&
    sbLaneIo_rx_bits_data[39:32] == SUBCODE_RETRAIN;
  wire left_by_retrain = remote_gave_resp && remote_got_resp &&
      rx_retrain_resp ||
    tx_accepted && is_msg(sbLaneIo_tx_bits_data, MSGCODE_RESP, SUBCODE_RETRAIN);
  wire remote_left_active = left_by_retrain ||
      remote_gave_resp && remote_got_resp &&
    (tx_req(SUBCODE_ACTIVE) || rx_req(SUBCODE_ACTIVE));
  always_ff @(posedge clk) begin
    remote_gave_resp <= !rst && !link_down &&
        (remote_gave_resp && !remote_left_active ||
                                        rx_active_resp);
    active_resp_not_left <= !rst && !link_down &&
        (active_resp_not_left && active_resp_pending ||
                                      tx_active_resp);
    remote_got_resp <= !rst && !link_down &&
        (remote_got_resp && !remote_left_active ||
                                       active_resp_not_left &&
                                           !active_resp_pending);
  end

  // An earlier one is not a request that RDI may act on, so it requires no
  // transition
  wire rx_early_retrain = rx_req(SUBCODE_RETRAIN) &&
      !(remote_gave_resp && remote_got_resp);

  // Request that crossed the local one is served by the current Retrain
  logic active_q, rx_crossed_q;
  wire rx_crossed = rdi_plStateSts == STATE_RETRAIN && (active_q ||
      rx_crossed_q);
  always_ff @(posedge clk) begin
    rx_crossed_q <= !rst && rx_crossed &&
        !remote_left_active;
  end
  wire rx_counted_retrain = rx_req(SUBCODE_RETRAIN) && !rx_early_retrain &&
      !rx_crossed;
  wire rx_move_counts = rx_move_req && (rx_counted_retrain ||
      !rx_req(SUBCODE_RETRAIN));
  logic move_agreed, stayed_after_stall;
  wire stays_active = in_active && active_q;
  always_ff @(posedge clk) begin
    active_q <= !rst && in_active;

    // Active is left for it, so the end of Active ends it. LinkError takes
    // priority over all others and leads to Reset, so it ends them too.
    move_agreed <= !rst && !link_down && rdi_plStateSts != STATE_LINKERROR &&
      (tx_move_req || rx_move_counts ||
          move_agreed && !(active_q && !in_active));

    // Stall was dropped and RDI has stayed in Active since
    stayed_after_stall <= !rst && in_active && (stayed_after_stall ||
        stays_active && $fell(rdi_plStallReq));
  end

  // LTSM's request goes through one flop before it counts, so one that
  // appears in the last clock of a stall comes too late to keep the stall. It
  // isn't lost, as assert_rdi_waits_internal_retrain_followed proves it is
  // followed even after a clock.
  wire exit_requested_in_active = in_active && exit_requested;
  wire internal_retrain_in_active = in_active && internalRetrainRequest;

  assert_rdi_waits_stall_kept_for_move: assert property (
      stays_active && $fell(rdi_plStallReq) |->
        !$past(move_agreed) &&
        !$past(exit_requested_in_active) &&
        !($past(internal_retrain_in_active) &&
            $past(internal_retrain_in_active, 2))
  );

  // Request that appears as the stall ends, in its last clock or the one
  // after. RDI is free to end the stall then, but the request has to be
  // followed all the same, and rdi_stall_props requires a whole new stall
  // before that.
  wire stall_dropped = stays_active && $fell(rdi_plStallReq);
  wire [2:0] move_requested = {internalRetrainRequest, rx_move_req,
      exit_requested};
  for (genvar i = 0; i < 3; i++) begin : g_late
    // Adapter's request keeps the stall even in its last clock
    if (i != 0) begin : g_last
      cover_rdi_waits_asked_in_last_stall_cycle: cover property (
          stall_dropped && $past(move_requested[i]) &&
              !$past(move_requested[i], 2) ##1
          $rose(rdi_plStallReq) && in_active [->1] ##[1:$]
          active_q && !in_active && rdi_plStateSts != STATE_LINKERROR
      );
    end

    cover_rdi_waits_asked_after_stall: cover property (
        stall_dropped && move_requested[i] && !$past(move_requested[i]) ##1
        $rose(rdi_plStallReq) && in_active [->1] ##[1:$]
        active_q && !in_active && rdi_plStateSts != STATE_LINKERROR
    );
  end

  // Stall ends with RDI still in Active and the Adapter's request for Retrain
  // up. The request came too late to keep that stall, and gets one of its own.
  cover_rdi_waits_retrain_after_dropped_stall: cover property (
      stall_dropped && rdi_lpStateReq == REQ_RETRAIN ##1
      ((rdi_lpStateReq == REQ_RETRAIN) throughout
        (rdi_plStateSts == STATE_RETRAIN) [->1])
  );

  // Adapter's request has assert_rdi_phy_state_req_served_eventually
  assert_rdi_waits_remote_move_followed: assert property (
      in_active && rx_move_req |-> s_eventually !in_active
  );

  // Remote may be in Active before RDI is, and may request Retrain then.
  // RDI has to reach Active first, and then follow.
  assert_rdi_waits_remote_retrain_followed: assert property (
      rx_counted_retrain |->
        s_eventually (active_q && rdi_plStateSts == STATE_RETRAIN || link_down ||
                      rdi_plStateSts inside {STATE_LINKRESET, STATE_DISABLED,
                                             STATE_LINKERROR})
  );

  assert_rdi_waits_internal_retrain_followed: assert property (
      in_active && internalRetrainRequest |-> s_eventually !in_active
  );

  // Withdrawn request, and a stall that LinkError overtook. RDI waits for its
  // end there, so it never lasts into the next Active.
  logic req_withdrawn, stall_from_linkerror;
  always_ff @(posedge clk) begin
    req_withdrawn <= !rst && in_active &&
      (req_withdrawn ||
          rdi_plStallReq && $past(exit_requested) && !exit_requested);
    stall_from_linkerror <= !rst && rdi_plStallReq &&
      (stall_from_linkerror || rdi_plStateSts == STATE_LINKERROR);
  end

  cover_rdi_waits_req_withdrawn: cover property (
      req_withdrawn && stayed_after_stall && lp_offer && pl_trdy
  );

  assert_rdi_waits_no_linkerror_stall_in_active: assert property (
      in_active |-> !stall_from_linkerror
  );

  cover_rdi_waits_linkerror_stall_ends: cover property (
      rdi_plStateSts == STATE_LINKERROR && $fell(rdi_plStallReq) &&
      $past(stall_from_linkerror)
  );

  //////////////////////////////
  // Progress to a down state //
  //////////////////////////////
  // Each state in between is left while the request is up, and none is
  // re-entered without a request for Active. In Active RDI may be waiting for
  // the Adapter's stall edge.
  logic [3:0] rdi_state_q;
  logic nop_in_reset, active_requested_in_down;
  wire state_unchanged = rdi_plStateSts == rdi_state_q;
  always_ff @(posedge clk) begin
    rdi_state_q <= rst ? STATE_RESET : rdi_plStateSts;
    nop_in_reset <= !rst && rdi_plStateSts == STATE_RESET &&
      (nop_in_reset && state_unchanged || rdi_lpStateReq == REQ_NOP);
    active_requested_in_down <= !rst && is_down &&
      (active_requested_in_down && state_unchanged ||
          rdi_lpStateReq == REQ_ACTIVE);
  end
  for (genvar i = 0; i < 2; i++) begin : g_ask
    localparam logic [3:0] ASKED_REQ = i == 0 ? REQ_DISABLED : REQ_LINKRESET;
    wire move_requested = rdi_lpStateReq == ASKED_REQ;

    assert_rdi_waits_leaves_reset: assert property (
        rdi_plStateSts == STATE_RESET && state_unchanged && nop_in_reset &&
            move_requested |->
          s_eventually (rdi_plStateSts != STATE_RESET || !move_requested)
    );

    assert_rdi_waits_leaves_active: assert property (
        in_active && move_requested |->
          s_eventually (!in_active || !move_requested ||
              rdi_plStallReq != rdi_lpStallAck)
    );

    assert_rdi_waits_leaves_retrain: assert property (
        rdi_plStateSts == STATE_RETRAIN && move_requested |->
          s_eventually (rdi_plStateSts != STATE_RETRAIN || !move_requested)
    );
  end

  assert_rdi_waits_leaves_linkreset: assert property (
      rdi_plStateSts == STATE_LINKRESET && rdi_lpStateReq == REQ_DISABLED |->
        s_eventually (rdi_plStateSts inside {STATE_DISABLED, STATE_LINKERROR} ||
                      rdi_lpStateReq != REQ_DISABLED)
  );

  assert_rdi_waits_reset_from_down: assert property (
      rdi_plStateSts == STATE_RESET && !state_unchanged |->
        rdi_state_q == STATE_LINKERROR || active_requested_in_down
  );

  ///////////
  // RESET //
  ///////////
  // The wake is answered there too, by the rules in rdi_controller_fv
  cover_rdi_waits_wake_in_reset: cover property (
      ltsmState == LT_RESET && $rose(rdi_lpWakeReq) ##[1:$]
        ltsmState == LT_RESET && $rose(rdi_plWakeAck)
  );

  /////////////////
  // Environment //
  /////////////////
  // The spec has 8 ms here and no way to disable it, but the register allows
  // disabling
  assume_rdi_waits_timeout_set: assume property (handshakeTimeout != '0);

  // The Adapter offers nothing once it has acknowledged a stall. An Adapter
  // that has observed LinkError for a clock cleans up its data path, even with
  // pl_trdy low, so what it still offers there ends eventually.
  assume_rdi_waits_adapter_quiet_after_stall_ack: assume property (
      rdi_lpStallAck |-> !lp_offer
  );

  assume_rdi_waits_adapter_cleans_in_linkerror: assume property (
      $past(rdi_plStateSts) == STATE_LINKERROR && lp_offer |->
        s_eventually !lp_offer
  );

  // Its requests keep to their codes and start from NOP where they have to
  rdi_state_request_props #(
    .ADAPTER_IS_DUT(1'b0), .HAS_POWER_STATES(1'b1)
  ) u_request (
    .clk, .rst, .rdi_state(rdi_plStateSts), .req(rdi_lpStateReq),
    .linkerror(linkErrorHold));

  // Remote may delay a local request with Stall, which restarts the 8 ms,
  // but not forever
  logic own_req_pending, stalls_done;
  wire rx_resp = rx_accepted &&
      sbLaneIo_rx_bits_data[4:0] == OPCODE_MSG_NO_DATA &&
    sbLaneIo_rx_bits_data[21:14] == MSGCODE_RESP &&
    sbLaneIo_rx_bits_data[55:40] inside {16'h0000, 16'hffff};
  wire rx_stall_resp = rx_resp && sbLaneIo_rx_bits_data[55:40] == 16'hffff;
  always_ff @(posedge clk) begin
    own_req_pending <= !rst && ltsmState != LT_RESET &&
      (own_req_pending && !(rx_resp && !rx_stall_resp) ||
       tx_accepted && sbLaneIo_tx_bits_data[4:0] == OPCODE_MSG_NO_DATA &&
         sbLaneIo_tx_bits_data[21:14] == MSGCODE_REQ);
    stalls_done <= !rst && own_req_pending && (stalls_done || settles[0]);
  end

  assume_rdi_waits_stalls_end: assume property (
      own_req_pending |-> s_eventually (stalls_done || !own_req_pending)
  );

  assume_rdi_waits_stalls_over: assume property (
      stalls_done && own_req_pending |-> !rx_stall_resp
  );

  // Remote has one request open at a time, and receives the response no
  // sooner than the response has left the die. It may report LinkError at any
  // time.
  logic remote_req_pending, resp_given, resp_pending;
  wire rx_req_msg = rx_accepted && !rx_req(SUBCODE_LINKERROR) &&
    sbLaneIo_rx_bits_data[4:0] == OPCODE_MSG_NO_DATA &&
    sbLaneIo_rx_bits_data[21:14] == MSGCODE_REQ;
  wire tx_resp_msg = tx_accepted &&
      sbLaneIo_tx_bits_data[4:0] == OPCODE_MSG_NO_DATA &&
    sbLaneIo_tx_bits_data[21:14] == MSGCODE_RESP;
  sideband_tx_way_model u_answer_way (
    .clk, .rst, .gives(tx_resp_msg && !(resp_given && resp_pending)),
    .taken(sbTxCount_taken), .left(sbTxCount_left),
        .word_pending(resp_pending));
  always_ff @(posedge clk) begin
    resp_given <= !rst && !link_down &&
      (tx_resp_msg || resp_given && resp_pending);
    remote_req_pending <= !rst && !link_down &&
      (rx_req_msg || remote_req_pending && !(resp_given && !resp_pending));
  end

  assume_rdi_waits_one_request: assume property (
      rx_req_msg |-> !remote_req_pending
  );

  // The remote requests Active once each time it leaves Active, by a Retrain
  // handshake or with the Link
  logic remote_asked_active;
  always_ff @(posedge clk) begin
    remote_asked_active <= !rst && !link_down &&
      (rx_req(SUBCODE_ACTIVE) || remote_asked_active && !left_by_retrain);
  end

  assume_rdi_waits_asks_once: assume property (
      rx_req(SUBCODE_ACTIVE) |-> !remote_asked_active
  );

  cover_rdi_waits_remote_req_after_resp: cover property (
      resp_given && !resp_pending && remote_req_pending ##1 rx_req_msg
  );

  assume_rdi_waits_retrain_in_active: assume property (
      rx_req(SUBCODE_RETRAIN) |-> remote_gave_resp && remote_got_resp
  );

  // Behavior for a Retrain request that comes too early, where that isn't
  // assumed away
  logic early_retrain_seen;
  always_ff @(posedge clk) begin
    early_retrain_seen <= !rst && !link_down && (early_retrain_seen ||
      rx_req(SUBCODE_RETRAIN) && !(remote_gave_resp && remote_got_resp));
  end

  cover_rdi_waits_early_retrain_moves: cover property (
      early_retrain_seen && rdi_plStateSts == STATE_RETRAIN
  );

  cover_rdi_waits_early_retrain_goes_on: cover property (
      early_retrain_seen && stayed_after_stall && lp_offer && pl_trdy
  );

  // TX domain takes an offer while its copy of the gate is open
  assume_rdi_waits_trdy_gated: assume property (pl_trdy |-> trdyOpen);

  assume_rdi_waits_trdy_live: assume property (
      trdyOpen && lp_offer |-> s_eventually (pl_trdy || !(trdyOpen && lp_offer))
  );

  // Each state of a training ends, at the latest by its 8 ms
  wire training = ltsmState inside {LT_SBINIT, LT_MBINIT, LT_MBTRAIN,
                                    LT_LINKINIT, LT_PHYRETRAIN};
  for (genvar st = 0; st < 16; st++) begin : g_state
    if (4'(st) inside {LT_SBINIT, LT_MBINIT, LT_MBTRAIN, LT_LINKINIT,
                       LT_PHYRETRAIN}) begin : g_ends
      assume_rdi_waits_state_ends: assume property (
          ltsmState == 4'(st) |-> s_eventually ltsmState != 4'(st)
      );
    end
  end

  // Software and the remote may request retrains within a training, but not
  // forever
  logic retrains_done;
  always_ff @(posedge clk) begin
    retrains_done <= !rst && training && (retrains_done || settles[1]);
  end

  assume_rdi_waits_retrains_end: assume property (
      training |-> s_eventually (retrains_done || !training)
  );

  assume_rdi_waits_retrains_over: assume property (
      retrains_done && $past(ltsmState) == LT_MBTRAIN |->
        ltsmState != LT_PHYRETRAIN
  );

  // PM is never entered
  assume_rdi_waits_no_pm: assume property (ltsmState != LT_L1_L2);

  // LTSM leaves ACTIVE after RDI has left Active, by a retrain or by
  // TRAINERROR
  assume_rdi_waits_active_left: assume property (
      ltsmState == LT_ACTIVE && !in_active |->
        s_eventually (ltsmState != LT_ACTIVE || in_active)
  );

  assume_rdi_waits_error_comes: assume property (
      rdi_plStateSts == STATE_LINKERROR |->
        s_eventually (link_down || rdi_plStateSts != STATE_LINKERROR)
  );

  // TRAINERROR lasts as long as LinkError does, and then goes to RESET
  assume_rdi_waits_trainerror_ends: assume property (
      ltsmState == LT_TRAINERROR && rdi_plStateSts != STATE_LINKERROR |->
        s_eventually (ltsmState != LT_TRAINERROR ||
                      rdi_plStateSts == STATE_LINKERROR)
  );

  // RESET is left for TRAINERROR only over RDI's LinkError
  assume_rdi_waits_reset_left: assume property (
      $past(ltsmState) == LT_RESET && ltsmState == LT_TRAINERROR |->
        $past(rdi_plStateSts) == STATE_LINKERROR
  );

  // LinkReset and Disabled take the Link to RESET, which requests RDI's reset
  // and lasts as long as they do
  assume_rdi_waits_down_resets: assume property (
      is_down |-> s_eventually (ltsmState == LT_RESET || !is_down)
  );

  assume_rdi_waits_down_holds: assume property (
      $past(ltsmState) == LT_RESET && ltsmState == LT_SBINIT |->
        !($past(rdi_plStateSts) inside {STATE_LINKRESET, STATE_DISABLED,
                                        STATE_LINKERROR})
  );

  assume_rdi_waits_reset_asked: assume property (
      ltsmState == LT_RESET && rdi_plStateSts != STATE_LINKERROR |->
        internalReset
  );

  // LTSM no longer requests LinkError once RDI is in that state. The
  // sideband may find errors there and the remote may request LinkError again,
  // but neither forever.
  logic errors_done;
  always_ff @(posedge clk) begin
    errors_done <= !rst && rdi_plStateSts == STATE_LINKERROR &&
      (errors_done || settles[2]);
  end

  assume_rdi_waits_errors_end: assume property (
      rdi_plStateSts == STATE_LINKERROR |->
        s_eventually (errors_done || rdi_plStateSts != STATE_LINKERROR)
  );

  assume_rdi_waits_errors_over: assume property (
      errors_done && rdi_plStateSts == STATE_LINKERROR |->
        !internalLinkError && !rx_req(SUBCODE_LINKERROR)
  );

  // RESET lasts the 4 ms that software sets, never less than this many cycles
  localparam int MIN_RESET_CYCLES = 1024;
  logic [$clog2(MIN_RESET_CYCLES + 1)-1:0] ltsm_reset_cycles;
  always_ff @(posedge clk) begin
    if (rst || ltsmState != LT_RESET) ltsm_reset_cycles <= '0;
    else if (ltsm_reset_cycles != MIN_RESET_CYCLES) begin
      ltsm_reset_cycles <= ltsm_reset_cycles + 1'b1;
    end
  end

  assume_rdi_waits_reset_rests: assume property (
      $past(ltsmState) == LT_RESET && ltsmState == LT_SBINIT |->
        ltsm_reset_cycles == MIN_RESET_CYCLES
  );

  // LinkError has a shortest stay of 16 ms, and software sets no less than this
  // many cycles
  localparam int MIN_LINKERROR_CYCLES = 16;

  assume_rdi_waits_error_min: assume property (
      linkErrorMin >= MIN_LINKERROR_CYCLES
  );

  // RDI in LinkError takes the LTSM from RESET to TRAINERROR on the next clock,
  // and in any other state within two, by the handshake where there is one. It
  // goes to no other state then.
  assume_rdi_waits_error_in_reset: assume property (
      $past(ltsmState) == LT_RESET && $past(rdi_plStateSts) == STATE_LINKERROR |->
        ltsmState == LT_TRAINERROR
  );
  logic [2:0] linkerror_seen_q;
  always_ff @(posedge clk) begin
    linkerror_seen_q <= rst || link_down ? '0 :
      {linkerror_seen_q[1:0], linkerror_seen_q[0] ||
          rdi_plStateSts == STATE_LINKERROR};
  end

  assume_rdi_waits_error_stops: assume property (
      linkerror_seen_q[2] && !link_down |-> $stable(ltsmState)
  );

  // pl_trainerror rises on an error that also requests LinkError, in the cycle
  // before or, from the LTSM, in the cycle after. It falls after LinkError.
  logic trainerror_q, linkerror_shown;
  always_ff @(posedge clk) begin
    trainerror_q <= !rst && pl_trainerror;
    linkerror_shown <= !rst && pl_trainerror &&
      (linkerror_shown || rdi_plStateSts == STATE_LINKERROR);
  end

  assume_rdi_waits_trainerror_init: assume property (
      disable iff (rst) rst_q |-> !pl_trainerror
  );

  assume_rdi_waits_trainerror_cause: assume property (
      pl_trainerror &&
        (!trainerror_q ||
            $past(linkerror_shown && rdi_plStateSts == STATE_RESET)) |->
        (rdi_plStateSts == STATE_LINKERROR ||
         $past(internalLinkError || liveLinkTimeout)) or
        ##1 internalLinkError
  );

  assume_rdi_waits_trainerror_held: assume property (
      trainerror_q && !pl_trainerror |->
        $past(linkerror_shown && rdi_plStateSts == STATE_RESET)
  );

endmodule

bind RdiControllerView rdi_controller_waits_fv u_waits (
  .lp_offer(), .pl_trdy(), .pl_trainerror(), .settles(), .*);

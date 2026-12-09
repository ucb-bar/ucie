// Checks how LogicalPhy joins its blocks. The LTSM, the RDI controller,
// the trainer, the sideband channel and both mainband domains are left
// out, so their outputs are free and this checker assumes what their own
// targets prove of them.

module LogicalPhy_checker
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic plError,
  input logic plValid,
  input logic [3:0] plStateSts,
  input logic [3:0] lt_state,
  input logic lt_recal,
  input logic lt_clk_held_low,
  input logic [N_LANES-1:0] lt_tx_data_en,
  input logic lt_tx_track_en,
  input logic lt_rx_track_en,
  input logic lt_force_link_error,
  input logic lt_timed_out,
  input logic [12:0] lt_rq_ctrl,
  input logic [5:0] lt_rq_status,
  input logic rxRecalCtrl_enable,
  input logic rxRecalCtrl_start,
  input logic rxRecalCtrl_adjust_valid,
  input logic [8:0] rxRecalCtrl_adjust_bits,
  input logic rxRecalCtrl_finish,
  input logic rxRecalStatus_busy,
  input logic rxRecalStatus_tracking,
  input logic rxRecalStatus_adjustPending,
  input logic [1:0] rxRecalStatus_lastStatus,
  input logic rxRecalStatus_timedOut,
  input logic sb_parity_error,
  input logic lpLinkError,
  input logic tx_active,
  input logic tx_is_active,
  input logic tx_continuous,
  input logic tx_clk_held_low,
  input logic rx_active,
  input logic rx_framing_error,
  input logic rx_pl_error,
  input logic rx_pl_valid,
  input logic rc_retrain_request,
  input logic [3:0] rc_state_sts,
  input logic [N_LANES-1:0] tx_data_en_pins,
  input logic tx_track_en_pin,
  input logic rx_track_en_pin,
  input logic [2:0] lt_local_lanes,
  input logic [2:0] lt_remote_lanes,
  input logic lt_by8,
  input logic [2:0] lp_link_width,
  input logic [2:0] lp_rx_link_width,
  input logic lp_mainband_active,
  input logic lt_sb_rx_valid,
  input logic lt_sb_rx_ready,
  input logic [127:0] lt_sb_rx_data,
  input logic rc_sb_rx_valid,
  input logic rc_sb_rx_ready,
  input logic [127:0] rc_sb_rx_data,
  input logic lp_sb_ready_ltsm,
  input logic lp_sb_ready_rdi,
  // Both ends of each set of wires between the blocks
  input logic [166:0] cx_lt_ctrl_a, cx_lt_ctrl_b,
  input logic [52:0] cx_lt_status_a, cx_lt_status_b,
  input logic [50:0] cx_phy_a, cx_phy_b,
  input logic [108:0] cx_trn_lt_a, cx_trn_lt_b,
  input logic [57:0] cx_trn_sw_in_a, cx_trn_sw_in_b,
  input logic [94:0] cx_trn_sw_out_a, cx_trn_sw_out_b,
  input logic [131:0] cx_trn_hw_a, cx_trn_hw_b,
  input logic [22:0] cx_trn_remote_a, cx_trn_remote_b,
  input logic [102:0] cx_pat_a, cx_pat_b,
  input logic [2310:0] cx_mb_a, cx_mb_b,
  input logic [24:0] cx_rdi_a, cx_rdi_b,
  input logic [78:0] cx_sb_a, cx_sb_b,
  input logic trn_job_valid,
  input logic trn_job_ready,
  input logic trn_job_taken,
  input logic pr_ltsm_in_reset,
  // RDI and status pins
  input logic plTrainError,
  input logic plPhyInRecenter,
  input logic [3:0] plSpeedmode,
  input logic plMaxSpeedmode,
  input logic [2:0] plLnkCfg,
  input logic plStallReq,
  input logic lpStallAck,
  input logic [3:0] lpStateReq,
  input logic [2:0] linkWidth,
  input logic [2:0] initLinkWidth,
  input logic rxLaneMapCommit,
  input logic remoteLinkErrorLogged,
  input logic linkOpParamOverride,
  input logic linkTrainingParameters_patternMode,
  input logic [15:0] linkTrainingParameters_burstCount,
  input logic [15:0] linkTrainingParameters_idleCount,
  input logic [15:0] linkTrainingParameters_iterationCount,
  input logic [N_LANES-1:0] rxCompareLaneMask,
  input logic sideband_sbParityErrSeen,
  input logic sideband_sbParityErrEvent,
  input logic sideband_sbRxPriorityQueuesFullSeen,
  input logic sideband_sbDeserializerTimedoutSeen,
  input logic sideband_sbRdiHandshakeTimedoutSeen,
  input logic sideband_sbInvalidRouteUpperSeen,
  input logic sideband_sbInvalidRouteCurrSeen,
  input logic sideband_sbInvalidRouteLowerSeen,
  input logic sideband_sbUnhandledCurrentLayerMsgSeen,
  input logic sideband_sbFirstFaultValid,
  input logic [4:0] sideband_sbFirstFaultOpcode,
  input logic [63:0] sideband_sbFirstFaultHeader,
  // The blocks' sides of what LogicalPhy makes
  input logic [4:0] lt_current_state,
  input logic [3:0] lt_freq_sel,
  input logic [16:0] lt_neg,
  input logic [2:0] lt_init_width_code,
  input logic lt_fatal,
  input logic lt_sb_init_parity,
  input logic lt_scrambler_reset,
  input logic lt_recal_in_progress,
  input logic lt_tx_track_pattern,
  input logic lt_tx_track_level,
  input logic [N_LANES-1:0] lt_stuck_at,
  input logic lt_lane_reversal,
  input logic lt_clk_send_fw,
  input logic lt_clk_send_trk,
  input logic lt_width_rx_valid,
  input logic lt_width_reset,
  input logic lt_sb_rx_mode,
  input logic lt_sb_freeze,
  input logic rc_live_timeout,
  input logic rc_handshake_timeout,
  input logic rc_stall_drain,
  input logic rc_internal_link_error,
  input logic rc_internal_reset,
  input logic rc_remote_only_link_error,
  input logic rc_phy_in_recenter,
  input logic rc_stall_ack,
  input logic rc_stall_req,
  input logic rc_cfg_clock_ready,
  input logic [6:0] sbc_status,
  input logic sbc_flush,
  input logic sbc_clear_parity,
  input logic sbc_tx_hold,
  input logic sbc_rx_mode,
  input logic sbq_in_valid,
  input logic sbq_in_ready,
  input logic [128:0] sbq_in_bits,
  input logic sbq_valid,
  input logic sbq_ready,
  input logic sbq_raw,
  input logic [127:0] sbq_data,
  input logic lt_sb_tx_valid,
  input logic lt_sb_tx_ready,
  input logic [127:0] lt_sb_tx_data,
  input logic rc_sb_tx_valid,
  input logic rc_sb_tx_ready,
  input logic [127:0] rc_sb_tx_data,
  input logic sbc_in_valid,
  input logic sbc_in_ready,
  input logic [127:0] sbc_in_bits,
  input logic txc_stallDrain,
  input logic txc_scramblerResetLfsr,
  input logic [48:0] txc_patternBurst,
  input logic [N_LANES-1:0] txc_stuckAtLaneMask,
  input logic txc_rxClkCalSendTrkPattern,
  input logic txc_rxClkCalSendFwClkPattern,
  input logic txc_quarterRate,
  input logic txc_continuous,
  input logic txc_txTrackLevel,
  input logic txc_txTrackPattern,
  input logic txc_laneReversal,
  input logic txc_negotiatedBy8,
  input logic [2:0] txc_localTxFunctionalLanes,
  input logic txc_inPatternState,
  input logic txc_inLinkInit,
  input logic txc_isActive,
  input logic rxc_linkInitReset,
  input logic [N_LANES-1:0] rxc_laneMaskRx,
  input logic [2:0] rxc_localRxFunctionalLanes,
  input logic src_pulse,
  input logic src_tx_reset_lfsr
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [3:0] LT_RESET = 4'd0, LT_SBINIT = 4'd1, LT_MBINIT = 4'd2,
    LT_MBTRAIN = 4'd3, LT_LINKINIT = 4'd4, LT_ACTIVE = 4'd5,
    LT_PHYRETRAIN = 4'd6, LT_TRAINERROR = 4'd7;
  localparam logic [3:0] STS_RESET = 4'b0000, STS_ACTIVE = 4'b0001,
    STS_LINKRESET = 4'b1001, STS_LINKERROR = 4'b1010;
  localparam logic [3:0] REQ_LINKRESET = 4'b1001;
  // The error log codes of the states the clock runs free in
  localparam logic [4:0] ST_VALTRAINCENTER = 5'h0D, ST_LINKSPEED = 5'h13,
    ST_LINKINIT = 5'h16, ST_ACTIVE = 5'h17;
  localparam logic [3:0] SPEED_24 = 4'd4, SPEED_32 = 4'd5;

  // Edges since the RX domain's Active input last fell, up to 7
  logic [2:0] rx_low_age;
  always_ff @(posedge clk)
    if (rst) rx_low_age <= 3'd7;
    else if (rx_active) rx_low_age <= 3'd0;
    else if (rx_low_age != 3'd7) rx_low_age <= rx_low_age + 3'd1;

  // Edges since RDI was last Active, up to 7
  logic [2:0] sts_age;
  always_ff @(posedge clk)
    if (rst) sts_age <= 3'd7;
    else if (plStateSts == STS_ACTIVE) sts_age <= 3'd0;
    else if (sts_age != 3'd7) sts_age <= sts_age + 3'd1;

  // Rises of the framing error history in the last five edges
  logic fe_q;
  logic [4:0] fe_rose;
  always_ff @(posedge clk)
    if (rst) begin
      fe_q <= 1'b0;
      fe_rose <= '0;
    end else begin
      fe_q <= rx_framing_error;
      fe_rose <= {fe_rose[3:0], rx_framing_error && !fe_q};
    end

  // ==========================================================================
  // Assume
  // ==========================================================================
  // pl_error comes only while the domain is Active or within four edges of its
  // fall, as mainband_rx_domain_sep proves (`assert_rxdom_err_active`)
  assume_lp_rx_error_active: assume property (
    rx_pl_error |-> rx_active || rx_low_age < 3'd4);
  // The error history holds once set until the retrain's LINKINIT, as
  // mainband_rx_controller proves (`assert_valid_error_history`). That is far
  // longer than the crossing's few edges.
  assume_lp_history_holds: assume property (
    rx_framing_error && !fe_q |=> rx_framing_error [*4]);

  // ==========================================================================
  // Assert
  // ==========================================================================
  // RDI's receive pins are the RX domain's
  assert_lp_rx_pins: assert property (
    plError == rx_pl_error && plValid == rx_pl_valid);
  // Both domains see Active only while the LTSM is in ACTIVE and RDI is
  // Active, a flop later in this build
  assert_lp_rx_active: assert property (
    rx_active |-> $past(lt_state == LT_ACTIVE && rc_state_sts == STS_ACTIVE));
  assert_lp_tx_active: assert property (
    tx_active |-> $past(lt_state == LT_ACTIVE && rc_state_sts == STS_ACTIVE));
  assert_lp_sts_pins: assert property (plStateSts == rc_state_sts);
  // So pl_error comes only while RDI is Active, or within five edges of it
  // leaving
  assert_lp_error_in_active: assert property (
    plError |-> plStateSts == STS_ACTIVE || sts_age < 3'd5);
  // A Valid framing error asks RDI for a retrain once it crosses, and nothing
  // else does
  assert_lp_error_retrains: assert property (
    rx_framing_error && !fe_q |-> ##[0:4] rc_retrain_request);
  assert_lp_retrain_from_error: assert property (
    rc_retrain_request |-> fe_rose != '0);
  // Runtime recalibration keeps the forwarded clock running
  assert_lp_recal_free_run: assert property (lt_recal |=> tx_continuous);
  // The clock parks as the LTSM asks
  assert_lp_clk_park: assert property (
    !$past(rst) |-> tx_clk_held_low == $past(lt_clk_held_low));
  // Recalibration in ACTIVE leaves both domains Active, so data keeps flowing
  // while it runs
  assert_lp_recal_keeps_data: assert property (
    !$past(rst) &&
    $past(lt_state == LT_ACTIVE && rc_state_sts == STS_ACTIVE && lt_recal &&
          !lt_force_link_error && !lt_timed_out && !sb_parity_error &&
          !lpLinkError) |->
      tx_active && rx_active);
  // The lane enables reach the PHY as the LTSM sets them
  assert_lp_tx_lanes: assert property (tx_data_en_pins == lt_tx_data_en);
  // Software's recal control reaches the LTSM as written, and its status comes
  // back the same cycle
  assert_lp_rq_pins: assert property (
    lt_rq_ctrl == {rxRecalCtrl_enable, rxRecalCtrl_start,
                   rxRecalCtrl_adjust_valid, rxRecalCtrl_adjust_bits,
                   rxRecalCtrl_finish} &&
    lt_rq_status == {rxRecalStatus_busy, rxRecalStatus_tracking,
                     rxRecalStatus_adjustPending, rxRecalStatus_lastStatus,
                     rxRecalStatus_timedOut});
  assert_lp_track_en: assert property (
    tx_track_en_pin == lt_tx_track_en && rx_track_en_pin == lt_rx_track_en);

  // In ACTIVE both Lane maps are codes of the package and give one width, as
  // link_training_sm proves (`assert_lt_lane_code_up`, `assert_lt_width_match`)
  function automatic logic up_code(logic [2:0] code);
    return lt_by8 ? code inside {3'b001, 3'b011, 3'b100, 3'b101}
                  : code inside {3'b001, 3'b010, 3'b011};
  endfunction
  function automatic logic [4:0] width_of(logic [2:0] code);
    case (code)
      3'b011: return lt_by8 ? 5'd8 : 5'd16;
      3'b001, 3'b010: return 5'd8;
      3'b100, 3'b101: return 5'd4;
      default: return 5'd0;
    endcase
  endfunction
  assume_lp_lt_width: assume property (
    lt_state == LT_ACTIVE |->
      up_code(lt_local_lanes) && up_code(lt_remote_lanes) &&
      width_of(lt_local_lanes) == width_of(lt_remote_lanes));
  // So the Link widths LogicalPhy decodes from them agree whenever the
  // mainband is Active
  assert_lp_width_match: assert property (
    lp_mainband_active |-> lp_link_width == lp_rx_link_width);

  // The LTSM and the RDI each take a packet only when offered one. Past SBINIT
  // the LTSM never takes an RDI Link Management message, and the RDI takes only
  // those. link_training_sm proves the LTSM's half, and the RDI's target will
  // owe the rest.
  function automatic logic rdi_msg(logic [127:0] w);
    return w[21:14] inside {8'h01, 8'h02};
  endfunction
  assume_lp_lt_sb_claim: assume property (
    lt_sb_rx_ready && !(lt_state inside {LT_RESET, LT_SBINIT}) |->
      lt_sb_rx_valid && !rdi_msg(lt_sb_rx_data));
  assume_lp_rdi_sb_claim: assume property (
    rc_sb_rx_ready |-> rc_sb_rx_valid && rdi_msg(rc_sb_rx_data));
  // So no packet has two takers, which is the Chisel assert "Multiple modules
  // asserting RX ready"
  assert_lp_sb_one_claim: assert property (
    !(lp_sb_ready_ltsm && lp_sb_ready_rdi));

  // ==========================================================================
  // The wires between the blocks
  // ==========================================================================
  // Each set is the same signals at both of its ends, so no control, status
  // or data reaches the wrong block
  assert_lp_wires_ltsm: assert property (
    cx_lt_ctrl_a == cx_lt_ctrl_b && cx_lt_status_a == cx_lt_status_b);
  assert_lp_wires_phy: assert property (cx_phy_a == cx_phy_b);
  assert_lp_wires_trainer: assert property (
    cx_trn_lt_a == cx_trn_lt_b && cx_trn_sw_in_a == cx_trn_sw_in_b &&
    cx_trn_sw_out_a == cx_trn_sw_out_b && cx_trn_hw_a == cx_trn_hw_b &&
    cx_trn_remote_a == cx_trn_remote_b &&
    trn_job_taken == (trn_job_valid && trn_job_ready));
  assert_lp_wires_pattern: assert property (
    cx_pat_a == cx_pat_b && pr_ltsm_in_reset == (lt_state == LT_RESET));
  assert_lp_wires_mainband: assert property (cx_mb_a == cx_mb_b);
  assert_lp_wires_rdi: assert property (cx_rdi_a == cx_rdi_b);
  assert_lp_wires_sideband: assert property (cx_sb_a == cx_sb_b);

  // ==========================================================================
  // RDI status
  // ==========================================================================
  // pl_lnk_cfg is the module's width, x4, x8 or x16 by the Logical Lane Map
  // code and UCIe-S x8
  function automatic logic [2:0] lnk_cfg(logic [2:0] code);
    case (code)
      3'b011: return lt_by8 ? 3'b001 : 3'b010;
      3'b001, 3'b010: return 3'b001;
      default: return 3'b000;
    endcase
  endfunction
  assert_lp_lnk_cfg: assert property (
    up_code(lt_local_lanes) |->
      plLnkCfg == lnk_cfg(lt_local_lanes) && linkWidth == plLnkCfg);
  assert_lp_init_width: assert property (
    up_code(lt_init_width_code) |->
      initLinkWidth == lnk_cfg(lt_init_width_code));
  // pl_speedmode is the rate the LTSM runs at
  assert_lp_speedmode: assert property (plSpeedmode == lt_freq_sel);
  // pl_max_speedmode says whether the negotiated maximum is above 32 GT/s
  assert_lp_max_speedmode: assert property (
    plMaxSpeedmode == (lt_neg[16] && lt_neg[10:7] > SPEED_32));
  // The rates in scope stop at 32 GT/s, so the negotiated maximum does too
  assume_lp_rate_in_scope: assume property (
    lt_neg[16] |-> lt_neg[10:7] <= SPEED_32);
  // So it changes only in Reset, as RDI asks
  assert_lp_max_speedmode_held: assert property (
    !$past(rst) && $past(plStateSts) != STS_RESET |->
      $stable(plMaxSpeedmode));
  // pl_phyinrecenter is up while the PHY trains or retrains
  assert_lp_recenter: assert property (
    plPhyInRecenter == (lt_state inside {LT_SBINIT, LT_MBINIT, LT_MBTRAIN,
                                         LT_PHYRETRAIN}) &&
    rc_phy_in_recenter == plPhyInRecenter);

  // pl_trainerror rises on a fatal error, the LTSM's, a sideband parity
  // error or the RDI controller's live Link timeout, and holds until RDI
  // leaves LinkError for Reset
  logic te_q, te_le, lf_q, lf_le;
  always_ff @(posedge clk)
    if (rst) begin
      te_q <= 1'b0;
      te_le <= 1'b0;
      lf_q <= 1'b0;
      lf_le <= 1'b0;
    end else begin
      te_q <= plTrainError;
      te_le <= plTrainError && (te_le || plStateSts == STS_LINKERROR);
      lf_q <= lt_fatal;
      lf_le <= lt_fatal && (lf_le || plStateSts == STS_LINKERROR);
    end
  // The LTSM's own escalation holds that long, as link_training_sm proves
  // (`assert_lt_fatal_holds`)
  assume_lp_lt_fatal_holds: assume property (
    lf_q && !lt_fatal |-> $past(lf_le && plStateSts == STS_RESET));
  assert_lp_trainerror_set: assert property (
    (lt_fatal |-> plTrainError) and
    (sb_parity_error || rc_live_timeout |=> plTrainError));
  assert_lp_trainerror_cause: assert property (
    plTrainError && !te_q |-> lt_fatal || $past(sb_parity_error ||
                                                rc_live_timeout));
  assert_lp_trainerror_holds: assert property (
    te_q && !plTrainError |-> $past(te_le && plStateSts == STS_RESET));
  // A sideband parity error takes RDI to LinkError, as the LTSM's request
  // does
  assert_lp_link_error_req: assert property (
    rc_internal_link_error == (lt_force_link_error || sb_parity_error) &&
    sb_parity_error == (sbc_status[5] || lt_sb_init_parity));
  // RDI resets in RESET, and in TRAINERROR after a remote only LinkError once
  // software has cleared Remote LinkError received
  assert_lp_rdi_reset_req: assert property (
    rc_internal_reset == (lt_state == LT_RESET ||
                          lt_state == LT_TRAINERROR &&
                          rc_remote_only_link_error && !remoteLinkErrorLogged));
  // The stall handshake crosses three flops each way, and the ack's
  // synchronizer can land it a cycle late
  assert_lp_stall_sync: assert property (
    !$past(rst, 4) |->
      (rc_stall_ack == $past(lpStallAck, 3) ||
       rc_stall_ack == $past(lpStallAck, 4)) &&
      plStallReq == $past(rc_stall_req, 3));
  // pl_cfg waits for the clock handshake
  assert_lp_cfg_hold: assert property (sbc_tx_hold == !rc_cfg_clock_ready);

  // ==========================================================================
  // Error logs
  // ==========================================================================
  // sbc_status is parity error, parity event, queues full, deserializer
  // timeout, then invalid route upper, current and lower. A packet that neither
  // the LTSM nor the RDI takes is dropped. Outside RESET that is a fault,
  // unless it is a Vendor Defined message, which the spec discards with no
  // error.
  wire unhandled = sbq_valid && !lp_sb_ready_ltsm && !lp_sb_ready_rdi;
  wire vendor = sbq_data[21:14] == 8'hFF;
  wire unhandled_fault = unhandled && lt_state != LT_RESET && !vendor;
  wire [7:0] log_ev = {sbc_status[6] || lt_sb_init_parity, sbc_status[4],
                       sbc_status[3], rc_handshake_timeout, sbc_status[2],
                       sbc_status[1], sbc_status[0], unhandled_fault};
  // Each flag holds from the edge after its event until reset
  logic [7:0] seen;
  always_ff @(posedge clk)
    if (rst) seen <= '0;
    else seen <= seen | log_ev;
  assert_lp_error_flags: assert property (
    {sideband_sbParityErrSeen, sideband_sbRxPriorityQueuesFullSeen,
     sideband_sbDeserializerTimedoutSeen, sideband_sbRdiHandshakeTimedoutSeen,
     sideband_sbInvalidRouteUpperSeen, sideband_sbInvalidRouteCurrSeen,
     sideband_sbInvalidRouteLowerSeen,
     sideband_sbUnhandledCurrentLayerMsgSeen} == seen &&
    sideband_sbParityErrEvent == sb_parity_error);
  // The first fault since reset keeps its header, that of the packet left
  // unhandled or, for an invalid route on this die, the one being sent
  wire any_fault = unhandled_fault || |sbc_status[2:0] || sbc_status[6] ||
                   sbc_status[4] || sbc_status[3];
  wire [63:0] fault_hdr = unhandled_fault ? sbq_data[63:0] :
                          sbc_status[1] ? sbc_in_bits[63:0] : '0;
  logic ff_valid;
  logic [63:0] ff_hdr;
  always_ff @(posedge clk)
    if (rst) begin
      ff_valid <= 1'b0;
      ff_hdr <= '0;
    end else if (!ff_valid && any_fault) begin
      ff_valid <= 1'b1;
      ff_hdr <= fault_hdr;
    end
  assert_lp_first_fault: assert property (
    sideband_sbFirstFaultValid == ff_valid &&
    sideband_sbFirstFaultHeader == ff_hdr &&
    sideband_sbFirstFaultOpcode == ff_hdr[4:0]);

  // ==========================================================================
  // Sideband packets
  // ==========================================================================
  // The receive queue hands on each packet once, as it came
  logic rq_full;
  logic [128:0] rq_bits;
  always_ff @(posedge clk)
    if (rst) rq_full <= 1'b0;
    else begin
      if (sbq_valid && sbq_ready) rq_full <= 1'b0;
      if (sbq_in_valid && sbq_in_ready) begin
        rq_full <= 1'b1;
        rq_bits <= sbq_in_bits;
      end
    end
  assert_lp_sb_rx_queue: assert property (
    sbq_valid == rq_full && (rq_full -> {sbq_data, sbq_raw} == rq_bits));
  // In RESET the LTSM is offered only RAW words and the RDI none, and in SBINIT
  // nothing goes to the RDI. A packet nobody takes is dropped.
  assert_lp_sb_rx_offer: assert property (
    lt_sb_rx_valid == (sbq_valid && (sbq_raw || lt_state != LT_RESET)) &&
    rc_sb_rx_valid == (sbq_valid && !sbq_raw && lt_state != LT_SBINIT) &&
    lt_sb_rx_data == sbq_data && rc_sb_rx_data == sbq_data &&
    lp_sb_ready_ltsm == (lt_sb_rx_ready && (sbq_raw || lt_state != LT_RESET))
    && lp_sb_ready_rdi == rc_sb_rx_ready &&
    sbq_ready == (lp_sb_ready_ltsm || lp_sb_ready_rdi || unhandled));
  // Each packet the LTSM or the RDI sends reaches the channel once and in
  // order, none while the LTSM freezes the sideband, and neither sender
  // wins twice while the other waits. The LTSM counts as last at reset.
  wire lt_fire = lt_sb_tx_valid && lt_sb_tx_ready;
  wire rc_fire = rc_sb_tx_valid && rc_sb_tx_ready;
  wire tx_out = sbc_in_valid && sbc_in_ready;
  logic tq_full, last_lt;
  logic [127:0] tq_bits;
  always_ff @(posedge clk)
    if (rst) begin
      tq_full <= 1'b0;
      last_lt <= 1'b1;
    end else begin
      if (tx_out) tq_full <= 1'b0;
      if (lt_fire || rc_fire) begin
        tq_full <= 1'b1;
        tq_bits <= lt_fire ? lt_sb_tx_data : rc_sb_tx_data;
        last_lt <= lt_fire;
      end
    end
  assert_lp_sb_tx_path: assert property (
    !(lt_fire && rc_fire) && !(lt_sb_freeze && (lt_fire || rc_fire)) &&
    !((lt_fire || rc_fire) && tq_full && !tx_out) &&
    sbc_in_valid == tq_full && (tq_full -> sbc_in_bits == tq_bits));
  assert_lp_sb_tx_turns: assert property (
    (lt_fire && last_lt |-> !rc_sb_tx_valid) and
    (rc_fire && !last_lt |-> !lt_sb_tx_valid));
  // The receiver's mode leaves a flop, the sender's is the LTSM's, and the
  // parity containment clears a flop after RDI goes from LinkError to Reset
  assert_lp_sb_ctrl: assert property (
    !$past(rst, 2) && !$past(rst) |->
      sbc_rx_mode == $past(lt_sb_rx_mode) &&
      sbc_clear_parity == $past(plStateSts == STS_RESET &&
                                $past(plStateSts) == STS_LINKERROR));
  // Register accesses flush while RDI is down or going down, and as a new
  // Active begins
  assert_lp_sb_flush: assert property (
    !$past(rst) |->
      sbc_flush == (plStateSts inside {STS_RESET, STS_LINKRESET,
                                       STS_LINKERROR} ||
                    lpStateReq == REQ_LINKRESET || lpLinkError ||
                    lt_force_link_error ||
                    $past(plStateSts) == STS_RESET &&
                    plStateSts == STS_ACTIVE));

  // ==========================================================================
  // The divided domains' controls
  // ==========================================================================
  // Data moves only in ACTIVE with RDI Active and no error raised
  wire mb_active = lt_state == LT_ACTIVE && plStateSts == STS_ACTIVE &&
                   !sb_parity_error && !lt_timed_out && !lt_force_link_error &&
                   !lpLinkError;
  // On UCIe-S x8 code 011b is eight Lanes, Lanes 0 to 7 of the datapath
  function automatic logic [2:0] dp_code(logic [2:0] code);
    return lt_by8 && code == 3'b011 ? 3'b001 : code;
  endfunction
  // Continuous clock mode keeps the clock free running from VALTRAINCENTER
  // through LINKSPEED, then in LINKINIT and ACTIVE. RXCLKCAL drives its own
  // clock and stops it on the done req, and earlier states strobe it.
  wire free_state = lt_current_state inside {[ST_VALTRAINCENTER:ST_LINKSPEED],
                                             ST_LINKINIT, ST_ACTIVE};
  wire cont_now = lt_neg[16] && lt_neg[6] && free_state;
  // Quarter rate clocking only at 24 and 32 GT/s, as the remote asked
  wire quarter_now = lt_neg[16] && lt_neg[5] &&
                     lt_freq_sel inside {SPEED_24, SPEED_32};
  // Each level leaves through one flop, so they keep their order
  assert_lp_tx_levels: assert property (
    !$past(rst) |->
      tx_active == $past(mb_active) && rx_active == $past(mb_active) &&
      tx_is_active == $past(lt_state == LT_ACTIVE) &&
      txc_inLinkInit == $past(lt_state == LT_LINKINIT) &&
      txc_inPatternState == $past(lt_state inside {LT_MBINIT, LT_MBTRAIN}) &&
      txc_stallDrain == $past(rc_stall_drain) &&
      txc_localTxFunctionalLanes == $past(dp_code(lt_local_lanes)) &&
      txc_negotiatedBy8 == $past(lt_by8) &&
      txc_txTrackPattern == $past(lt_tx_track_pattern) &&
      txc_txTrackLevel == $past(lt_tx_track_level) &&
      txc_stuckAtLaneMask == $past(lt_stuck_at) &&
      txc_quarterRate == $past(quarter_now) &&
      txc_laneReversal == lt_lane_reversal &&
      txc_rxClkCalSendFwClkPattern == lt_clk_send_fw &&
      txc_rxClkCalSendTrkPattern == lt_clk_send_trk &&
      src_pulse == lt_scrambler_reset &&
      txc_scramblerResetLfsr == src_tx_reset_lfsr);
  // Burst patterns only by software's override, and its counts as written
  assert_lp_tx_burst: assert property (
    !$past(rst) |->
      txc_patternBurst == {$past(linkOpParamOverride &&
                                 linkTrainingParameters_patternMode),
                           linkTrainingParameters_burstCount,
                           linkTrainingParameters_idleCount,
                           linkTrainingParameters_iterationCount});
  // The clock runs free in continuous mode in those states, and during
  // recalibration
  assert_lp_clock_mode: assert property (
    !$past(rst, 2) |->
      txc_continuous == ($past(cont_now, 2) || $past(lt_recal_in_progress)));
  assert_lp_rx_levels: assert property (
    !$past(rst) |->
      rxc_localRxFunctionalLanes == $past(dp_code(lt_remote_lanes)) &&
      rxc_linkInitReset == $past(lt_state == LT_LINKINIT) &&
      rxc_laneMaskRx == rxCompareLaneMask);
  // Software sees the new Rx Lane map a cycle after the LTSM writes it
  assert_lp_lane_map_commit: assert property (
    !$past(rst) |->
      rxLaneMapCommit == $past(lt_width_rx_valid && !lt_width_reset));

  // ==========================================================================
  // Cover
  // ==========================================================================
  cover_lp_error: cover property (plError);
  cover_lp_error_late: cover property (plError && plStateSts != STS_ACTIVE);
  cover_lp_retrain: cover property (rc_retrain_request);
  cover_lp_recal: cover property (lt_recal ##1 tx_continuous);
  cover_lp_width_split: cover property (
    lp_mainband_active && lt_local_lanes != lt_remote_lanes);
  cover_lp_sb_rdi: cover property (lp_sb_ready_rdi && lt_state == LT_ACTIVE);
  cover_lp_recal_active: cover property (
    lt_recal ##1 tx_active && rx_active && lt_recal);
  cover_lp_trainerror_cleared: cover property (te_q && !plTrainError);
  cover_lp_first_fault: cover property (
    $rose(sideband_sbFirstFaultValid) && unhandled_fault);
  cover_lp_sb_drop_vendor: cover property (unhandled && vendor &&
                                           lt_state == LT_ACTIVE);
  cover_lp_sb_tx_both: cover property (
    lt_sb_tx_valid && rc_sb_tx_valid ##1 (lt_fire || rc_fire));
  cover_lp_continuous: cover property (txc_continuous && !lt_recal);
  cover_lp_lnk_cfg_x8: cover property (
    plStateSts == STS_ACTIVE && plLnkCfg == 3'b001);

endmodule

bind LogicalPhyView LogicalPhy_checker u_checker (
  .tx_data_en_pins({phy_lanes_mbTxDataEn_15, phy_lanes_mbTxDataEn_14,
    phy_lanes_mbTxDataEn_13, phy_lanes_mbTxDataEn_12,
    phy_lanes_mbTxDataEn_11, phy_lanes_mbTxDataEn_10,
    phy_lanes_mbTxDataEn_9, phy_lanes_mbTxDataEn_8,
    phy_lanes_mbTxDataEn_7, phy_lanes_mbTxDataEn_6,
    phy_lanes_mbTxDataEn_5, phy_lanes_mbTxDataEn_4,
    phy_lanes_mbTxDataEn_3, phy_lanes_mbTxDataEn_2,
    phy_lanes_mbTxDataEn_1, phy_lanes_mbTxDataEn_0}),
  .tx_track_en_pin(phy_lanes_mbTxTrackEn),
  .rx_track_en_pin(phy_lanes_mbRxTrackEn),
  .*);

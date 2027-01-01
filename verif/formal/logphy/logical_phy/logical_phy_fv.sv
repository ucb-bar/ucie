// Checks how LogicalPhy connects its blocks. The LTSM, the RDI controller, the
// trainer, the sideband channel and both mainband domains are black boxed, so
// their outputs are free and this checker assumes what their own targets prove.

module logical_phy_fv
  import verif_cfg_pkg::*, spec_ltsm_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic plError,
  input logic plCError,
  input logic plNfError,
  input logic plValid,
  input logic [3:0] plStateSts,
  input logic rxDrop,
  input logic [3:0] lt_state,
  input logic lt_sideband_down,
  input logic lt_given_up,
  input logic lt_recal,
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
  input logic sb_fatal,
  input logic lpLinkError,
  input logic tx_active,
  input logic tx_is_active,
  input logic tx_continuous,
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
  input logic [2:0] lp_tx_link_width,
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
  input logic [53:0] cx_lt_status_a, cx_lt_status_b,
  input logic [95:0] cx_timers_a, cx_timers_b,
  input logic [11:0] cx_phy_a, cx_phy_b,
  input logic [N_LANES * 2 + 8:0] cx_phy_flop_a, cx_phy_flop_b,
  input logic [140:0] cx_trn_lt_a, cx_trn_lt_b,
  input logic [58:0] cx_trn_sw_in_a, cx_trn_sw_in_b,
  input logic [94:0] cx_trn_sw_out_a, cx_trn_sw_out_b,
  input logic [131:0] cx_trn_hw_a, cx_trn_hw_b,
  input logic [22:0] cx_trn_remote_a, cx_trn_remote_b,
  input logic [246:0] cx_pat_a, cx_pat_b,
  input logic [2310:0] cx_mb_a, cx_mb_b,
  input logic [25:0] cx_rdi_a, cx_rdi_b,
  input logic [78:0] cx_sb_a, cx_sb_b,
  input logic trn_job_valid,
  input logic trn_job_ready,
  input logic trn_job_taken,
  input logic pw_ltsm_in_reset,
  input logic pw_stop,
  input logic pw_stopped,
  input logic pw_stopping,
  input logic pw_req_valid,
  input logic pr_ltsm_in_reset,
  input logic plTrainError,
  input logic plPhyInRecenter,
  input logic plInbandPres,
  input logic [2:0] plSpeedmode,
  input logic plMaxSpeedmode,
  input logic [2:0] plLnkCfg,
  input logic plStallReq,
  input logic lpStallAck,
  input logic plTrdy,
  input logic tx_trdy_open,
  input logic rc_trdy_enable,
  input logic rc_trdy_open,
  input logic rc_rx_hold,
  input logic rc_tx_hold,
  input logic rc_rx_shut,
  input logic rc_rx_drop,
  input logic rxg_want,
  input logic rxg_shut,
  input logic txc_trdyEnable,
  input logic [3:0] lpStateReq,
  input logic [2:0] linkWidth,
  input logic widthDegraded,
  input logic [2:0] initLinkWidth,
  input logic widthIsAsked,
  input logic rxLaneMapCommit,
  input logic remoteLinkErrorLogged,
  input logic remoteLinkErrorRequest,
  input logic linkOpParamOverride,
  input logic linkTrainingParameters_patternMode,
  input logic [15:0] linkTrainingParameters_burstCount,
  input logic [15:0] linkTrainingParameters_idleCount,
  input logic [15:0] linkTrainingParameters_iterationCount,
  input logic [N_LANES-1:0] rxCompareLaneMask,
  input logic sideband_sbParityErrSeen,
  input logic sideband_sbErrorEvent,
  input logic sideband_rdiTimeoutEvent,
  input logic sideband_sbRxPriorityQueuesFullSeen,
  input logic sideband_sbPacketLostSeen,
  input logic sideband_sbInvalidRouteUpperSeen,
  input logic sideband_sbInvalidRouteCurrSeen,
  input logic sideband_sbInvalidRouteLowerSeen,
  input logic sideband_sbUnhandledCurrentLayerMsgSeen,

  // Block side of the signals that LogicalPhy drives
  input logic [4:0] lt_current_state,
  input logic [3:0] lt_freq_sel,
  input logic lt_neg_valid,
  input logic [3:0] lt_neg_rate,
  input logic lt_neg_clock_mode,
  input logic lt_neg_clock_phase,
  input logic [2:0] lt_init_width_code,
  input logic lt_width_is_asked,
  input logic lt_width_settled,
  input logic lt_fatal,
  input logic lt_sb_raw_parity,
  input logic lt_sb_raw_route,
  input logic lt_scrambler_reset,
  input logic lt_recal_in_progress,
  input logic lt_tx_track_pattern,
  input logic [N_LANES-1:0] lt_stuck_at,
  input logic lt_lane_reversal,
  input logic lt_clk_send_fw,
  input logic lt_clk_send_trk,
  input logic lt_clock_runs,
  input logic tx_word_valid, tx_word_ready,
  input logic [31:0] tx_word_clk, tx_word_trk,
  input logic lt_width_rx_valid,
  input logic lt_width_reset,
  input logic lt_sb_rx_mode,
  input logic [23:0] reset_min,
  input logic lt_sb_freeze,
  input logic rc_live_timeout,
  input logic rc_adapter_timeout,
  input logic rc_handshake_timeout,
  input logic rc_stall_drain,
  input logic rc_internal_link_error,
  input logic rc_internal_reset,
  input logic rc_link_error_hold,
  input logic rc_remote_only_link_error,
  input logic rc_phy_in_recenter,
  input logic rc_stall_ack,
  input logic rc_stall_req,
  input logic rc_cfg_clock_ready,
  input logic [6:0] sbc_status,
  input logic sbc_ur,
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

  // RDI has a PMNAK pending for the remote die, see rdi_controller
  input logic rc_pm_answer_open,
  input logic sbc_all_sent,
  input logic sbc_tx_idle,
  input logic lt_sb_tx_idle,
  input logic lt_sb_word_starts,
  input logic sbc_clock_runs,
  input logic [2:0] rc_sb_tx_count_taken,
  input logic [2:0] rc_sb_tx_count_left,
  input logic [2:0] lt_sb_tx_count_taken,
  input logic [2:0] lt_sb_tx_count_left,
  input logic sbc_tx_left,
  input logic sbc_in_valid,
  input logic sbc_in_ready,
  input logic [127:0] sbc_in_bits,
  input logic sbc_out_valid,
  input logic sbc_out_ready,
  input logic txc_stallDrain,
  input logic txc_scramblerResetLfsr,
  input logic [N_LANES-1:0] txc_stuckAtLaneMask,
  input logic txc_rxClkCalSendTrkPattern,
  input logic txc_rxClkCalSendFwClkPattern,
  input logic txc_quarterRate,
  input logic txc_parkLowOnly,
  input logic txc_remoteRxTerminated,
  input logic remoteRxTerminated,
  input logic txc_clockModeTraining,
  input logic [4:0] txc_postambleWords,
  input logic txClkParkLow,
  input logic [3:0] txc_wordsInPhy,
  input logic [3:0] txWordsInPhy,
  input logic [3:0] pr_words_in_phy,
  input logic [3:0] rxWordsInPhy,
  input logic [4:0] remoteRxPostambleWords,
  input logic txc_continuous,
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
  input logic src_tx_reset_lfsr,
  input logic lt_rx_clk_req, rx_clk_req_pin,
  input logic rx_clk_ack_pin,
  input logic pcr_clock_moves
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [3:0] STS_RESET = 4'b0000, STS_ACTIVE = 4'b0001,
    STS_PMNAK = 4'b0011, STS_LINKRESET = 4'b1001, STS_LINKERROR = 4'b1010;
  localparam logic [3:0] REQ_LINKRESET = 4'b1001;

  // Error log codes of the states with a free running clock
  localparam logic [4:0] ST_PARAM = 5'h02, ST_REVERSALMB = 5'h06;
  localparam logic [4:0] ST_RXCLKCAL = 5'h0C, ST_VALTRAINCENTER = 5'h0D,
    ST_LINKSPEED = 5'h13, ST_PHYRETRAIN = 5'h15,
    ST_LINKINIT = 5'h16, ST_ACTIVE = 5'h17;
  localparam logic [3:0] SPEED_24 = 4'd4, SPEED_32 = 4'd5;

  // Reset may occur at any time and clears the synchronizers and level flops,
  // so rules on them need this many cycles since the last reset
  logic [2:0] cycles_since_reset;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_since_reset <= '0;
    else if (cycles_since_reset != '1) begin
      cycles_since_reset <= cycles_since_reset + 3'd1;
    end
  end

  // Active.PMNAK is a substate of Active, so every rule for Active covers it
  wire rdi_active = rc_state_sts inside {STS_ACTIVE, STS_PMNAK};
  wire mainband_active = lt_state == LT_ACTIVE && rdi_active &&
                   !sb_fatal && !lt_timed_out && !lt_force_link_error &&
                   !lpLinkError && !rc_tx_hold;

  // Receive gate has reported shut and has not been requested open since
  logic rx_gate_closed;
  always_ff @(posedge clk) begin
    if (rst) rx_gate_closed <= 1'b1;
    else rx_gate_closed <= !rxg_want && (rxg_shut || rx_gate_closed);
  end

  // Rises of the framing error history in the last five edges
  logic framing_error_q;
  logic [4:0] framing_error_rises;
  always_ff @(posedge clk) begin
    if (rst) begin
      framing_error_q <= 1'b0;
      framing_error_rises <= '0;
    end else begin
      framing_error_q <= rx_framing_error;
      framing_error_rises <= {framing_error_rises[3:0], rx_framing_error &&
          !framing_error_q};
    end
  end

  /////////////////
  // Assumptions //
  /////////////////
  // No output of the receive side after its gate reported shut, as
  // mainband_rx_gate (`assert_mainband_rx_gate_output_closed_on_rx_edges`) and
  // mainband_rx_domain_sep (`assert_mainband_rx_domain_output_only_in_active`,
  // `assert_mainband_rx_domain_gate_follows_active`) prove
  assume_logical_phy_no_rx_output_after_gate_shut: assume property (
      rx_gate_closed || rxg_shut |-> !rx_pl_error && !rx_pl_valid
  );

  // Gate keeps reporting shut until it is requested open again
  // (`assert_mainband_rx_gate_shut_held_until_wanted`)
  assume_logical_phy_rx_gate_shut_held: assume property (
      !$past(rst) && $past(rxg_shut && !rxg_want) |-> rxg_shut
  );

  // RDI controller leaves Active only with the gate shut
  rdi_rx_gate_props #(.RDI_IS_DUT(1'b0)) u_rdi_rx_gate (
    .clk, .rst, .rdi_state(rc_state_sts), .rx_hold(rc_rx_hold),
    .rx_shut(rc_rx_shut),
    .link_error_due(rc_state_sts != 4'b1010 &&
                    (rc_internal_link_error || rc_link_error_hold ||
                     lt_timed_out && rdi_active)),
    .training_timeout(lt_timed_out),
    .rx_drop(rc_rx_drop));
  rdi_tx_hold_props #(.RDI_IS_DUT(1'b0)) u_rdi_tx_hold (
    .clk, .rst, .rdi_state(rc_state_sts),
    .fatal(rc_internal_link_error || lpLinkError), .tx_hold(rc_tx_hold),
    .rx_drop(rc_rx_drop));

  // Error history holds, once set, until the LINKINIT of the retrain
  // (`assert_mainband_rx_controller_framing_error_history`), far longer than
  // the crossing takes
  assume_logical_phy_framing_error_history_held: assume property (
      rx_framing_error && !framing_error_q |=> rx_framing_error [*4]
  );

  // LINKINIT clears the history and receives no flit. RDI exchanges its Active
  // messages in that state, which also takes longer than the crossing.
  assume_logical_phy_framing_error_history_stays_clear: assume property (
      framing_error_q && !rx_framing_error |->
        rxc_linkInitReset && !rx_framing_error [*5]
  );

  // TX domain raises pl_trdy only on its Sync3 copy of the gate, as
  // mainband_tx_domain_trdy proves
  tx_domain_to_rdi_props #(.DOMAIN_IS_DUT(1'b0),
      .HAS_SEPARATE_CLOCKS(1'b1)) u_tx_domain_trdy (
    .clk, .rst, .pl_trdy(plTrdy), .trdy_enable(txc_trdyEnable),
    .trdy_open(tx_trdy_open));

  // RDI controller shuts the gate before the status leaves Active or
  // LinkError and before pl_stallreq falls, which the RDI target checks
  rdi_trdy_gate_props #(.RDI_IS_DUT(1'b0)) u_rdi_trdy (
    .clk, .rst, .rdi_state(rc_state_sts), .stall_req(rc_stall_req),
    .trdy_enable(rc_trdy_enable), .trdy_open(rc_trdy_open));

  ////////////////
  // Assertions //
  ////////////////
  assert_logical_phy_rdi_rx_pins_match_rx_domain: assert property (
      plError == rx_pl_error && plValid == rx_pl_valid
  );

  // Both domains are Active only while the LTSM is in ACTIVE and RDI is Active,
  // one flop later in this build. The receive gate opens only then. A shutdown
  // request lets a lane map change in progress finish first, and RDI waits for
  // the shutdown in either case.
  assert_logical_phy_rx_active_only_in_rdi_active: assert property (
      (rx_active |-> $past(rdi_active)) and
      (!$past(rst) && rx_active && !$past(rx_active) |->
        $past(mainband_active && !rc_rx_hold))
  );

  // Shutdown that RDI did not request, after the last word of the remote die,
  // is reported no later than the clock edge of the shutdown
  assert_logical_phy_unrequested_rx_shutdown_reported: assert property (
      !$past(rst) && $past(rx_active) && !rx_active |->
        rxDrop || $past(rc_rx_hold)
  );

  // No word arrives before the chip accepts words again, unless LinkError is
  // already pending
  assert_logical_phy_rx_reopens_only_after_drop_cleared: assert property (
      !$past(rst) && !$past(rx_active) && rx_active && rxDrop |->
        rc_rx_hold || lt_timed_out || lt_force_link_error
  );

  assert_logical_phy_rx_drop_pin_matches: assert property (
      rxDrop == rc_rx_drop
  );

  cover_logical_phy_unrequested_rx_shutdown: cover property (
      $past(rx_active) && !rx_active && !$past(rc_rx_hold)
  );

  // Gate is shut when RDI enters Active, so it opens without delay and no
  // word of the remote die is lost
  assert_logical_phy_rx_opens_without_delay: assert property (
      !$past(rst) && $past(mainband_active && !rc_rx_hold && rx_gate_closed) |->
        rx_active
  );

  assert_logical_phy_rx_gate_closed_before_active: assert property (
      !$past(rst) && rdi_active && !$past(rdi_active) |-> rx_gate_closed
  );

  assert_logical_phy_tx_active_only_in_active: assert property (
      tx_active |-> $past(lt_state == LT_ACTIVE && rdi_active)
  );

  // Sideband parity error, a fatal LTSM error or lp_linkerror takes RDI to
  // LinkError. No further data of the stream may be sent from then on, even
  // while RDI still reports Active, since the stream would continue with a word
  // missing.
  logic link_error_cause_seen;
  wire link_error_cause = sb_fatal || lt_force_link_error || lpLinkError;
  always_ff @(posedge clk) begin
    if (rst) begin
      link_error_cause_seen <= 1'b0;
    end else begin
      link_error_cause_seen <= rdi_active && (link_error_cause_seen ||
          link_error_cause);
    end
  end

  assert_logical_phy_link_error_cause_stops_tx: assert property (
      !$past(rst) && $past(link_error_cause_seen || link_error_cause) |->
          !tx_active
  );

  // Active therefore falls at most once per Active period of RDI. A shorter gap
  // could pass between two edges of a slow txDivClk.
  logic tx_active_fell;
  always_ff @(posedge clk) begin
    if (rst) begin
      tx_active_fell <= 1'b0;
    end else begin
      tx_active_fell <= rdi_active && lt_state == LT_ACTIVE &&
        (tx_active_fell || $fell(tx_active) &&
          $past(rdi_active && lt_state == LT_ACTIVE));
    end
  end

  assert_logical_phy_tx_active_falls_once: assert property (
      tx_active_fell |-> !tx_active
  );

  // Timeout flag is cleared only in TRAINERROR (link_training_sm
  // `assert_link_training_timeout_flag_held`)
  assume_logical_phy_timeout_held_until_trainerror: assume property (
      $fell(lt_timed_out) |-> $past(lt_state) == LT_TRAINERROR
  );

  cover_logical_phy_link_error_cause_pulse: cover property (
      tx_active && link_error_cause ##1 rdi_active && !link_error_cause
  );

  assert_logical_phy_rdi_state_pins_match: assert property (
      plStateSts == rc_state_sts
  );

  assert_logical_phy_rx_gate_wanted_when_active: assert property (
      rxg_want == (mainband_active && !rc_rx_hold) && rc_rx_shut == rxg_shut
  );

  // Gate opens in the first cycle of ACTIVE or not at all, so it is open
  // when the LINKINIT reset ends and no word can move the descrambler in
  // between
  assert_logical_phy_rx_gate_opens_only_at_active_entry: assert property (
      rxg_want && !$past(rxg_want) |->
        lt_state == LT_ACTIVE && $past(lt_state) == LT_LINKINIT
  );

  // pl_error and data are allowed only while RDI is Active
  assert_logical_phy_pl_error_only_in_active: assert property (
      plError |-> rdi_active
  );

  assert_logical_phy_pl_valid_only_in_active: assert property (
      plValid |-> rdi_active
  );

  // Valid framing error requests a retrain from RDI once it crosses, and
  // nothing else does
  assert_logical_phy_framing_error_requests_retrain: assert property (
      rx_framing_error && !framing_error_q |-> ##[0:5] rc_retrain_request
  );

  assert_logical_phy_retrain_only_on_framing_error: assert property (
      rc_retrain_request |-> framing_error_rises != '0
  );

  assert_logical_phy_recal_keeps_clock_free_running: assert property (
      lt_recal |=> tx_continuous
  );

  // Recalibration in ACTIVE leaves both domains Active, so data flows during
  // the recalibration
  assert_logical_phy_recal_keeps_data_active: assert property (
      !$past(rst) &&
      $past(lt_state == LT_ACTIVE && rdi_active && lt_recal &&
            !lt_force_link_error && !lt_timed_out && !sb_fatal &&
            !lpLinkError && !rc_tx_hold) |->
        tx_active && (rx_active || !$past(rx_active) || $past(rc_rx_hold))
  );

  // Lane enables reach the PHY as the LTSM sets them, from a flop
  assert_logical_phy_tx_lane_enables_match: assert property (
      !$past(rst) |-> tx_data_en_pins == $past(lt_tx_data_en)
  );

  assert_logical_phy_recal_control_pins_match: assert property (
      lt_rq_ctrl == {rxRecalCtrl_enable, rxRecalCtrl_start,
                     rxRecalCtrl_adjust_valid, rxRecalCtrl_adjust_bits,
                     rxRecalCtrl_finish} &&
      lt_rq_status == {rxRecalStatus_busy, rxRecalStatus_tracking,
                       rxRecalStatus_adjustPending, rxRecalStatus_lastStatus,
                       rxRecalStatus_timedOut}
  );

  assert_logical_phy_track_enables_match: assert property (
      !$past(rst) |-> tx_track_en_pin == $past(lt_tx_track_en) &&
        rx_track_en_pin == $past(lt_rx_track_en)
  );

  // In ACTIVE both lane maps are legal codes of the package with equal width
  // (`assert_link_training_up_link_lane_codes_legal`,
  // `assert_link_training_up_link_widths_match`)
  function automatic logic is_up_link_code(logic [2:0] lane_map_code);
    return lt_by8 ? lane_map_code inside {3'b001, 3'b011, 3'b100, 3'b101}
                  : lane_map_code inside {3'b001, 3'b010, 3'b011};
  endfunction
  function automatic logic [4:0] lane_count_of(logic [2:0] lane_map_code);
    case (lane_map_code)
      3'b011: return lt_by8 ? 5'd8 : 5'd16;
      3'b001, 3'b010: return 5'd8;
      3'b100, 3'b101: return 5'd4;
      default: return 5'd0;
    endcase
  endfunction

  // LTSM starts in RESET and follows its state order
  // (`assert_link_training_reset_state_after_reset`,
  // `assert_link_training_only_legal_state_arcs`)
  assume_logical_phy_ltsm_in_reset_after_reset: assume property (
      $past(rst) |-> lt_state == LT_RESET
  );

  assume_logical_phy_ltsm_legal_state_arcs: assume property (
      !$past(rst) && lt_state != $past(lt_state) |->
        lt_arc($past(lt_state), lt_state)
  );

  // ACTIVE begins only once RDI is Active
  // (`assert_link_training_active_only_from_linkinit`), and RDI becomes Active
  // only before ACTIVE (`assert_rdi_ctrl_rdi_active_before_ltsm_active`)
  assume_logical_phy_ltsm_active_after_rdi_active: assume property (
      !$past(rst) && lt_state == LT_ACTIVE && $past(lt_state) != LT_ACTIVE |->
        $past(rc_state_sts) == 4'b0001
  );

  // LTSM leaves ACTIVE with RDI Active only with a LinkError request
  // (`assert_link_training_active_exit_reports_link_error`)
  assume_logical_phy_ltsm_active_exit_reports_error: assume property (
      !$past(rst) && $past(lt_state) == LT_ACTIVE && lt_state != LT_ACTIVE &&
      $past(rdi_active) |-> lt_force_link_error || lt_timed_out
  );

  // Timeout also requests LinkError, one clock later
  // (`assert_link_training_timeout_reports_link_error`)
  assume_logical_phy_ltsm_timeout_reports_error: assume property (
      !$past(rst) && $past(lt_timed_out && rdi_active) |-> lt_force_link_error
  );

  assume_logical_phy_rdi_active_before_ltsm_active: assume property (
      !$past(rst) && rdi_active && !$past(rdi_active) |-> lt_state != LT_ACTIVE
  );

  assume_logical_phy_mbtrain_substate_only_in_mbtrain: assume property (
      lt_current_state inside {[ST_VALTRAINCENTER:ST_LINKSPEED]} |->
        lt_state == LT_MBTRAIN
  );

  assume_logical_phy_active_lane_maps_legal: assume property (
      lt_state == LT_ACTIVE |->
        is_up_link_code(lt_local_lanes) && is_up_link_code(lt_remote_lanes) &&
        lane_count_of(lt_local_lanes) == lane_count_of(lt_remote_lanes)
  );

  // In the other states a code may also be 000b
  // (`assert_link_training_lane_codes_fit_link`)
  assume_logical_phy_lane_map_codes_fit_link: assume property (
      (lt_local_lanes == '0 || is_up_link_code(lt_local_lanes)) &&
      (lt_remote_lanes == '0 || is_up_link_code(lt_remote_lanes))
  );

  assert_logical_phy_link_widths_match: assert property (
      lp_mainband_active |-> lp_tx_link_width == lp_rx_link_width
  );

  // The LTSM reports the sideband down in RESET and in a TRAINERROR entered
  // from RESET (link_training_sm)
  logic [3:0] ltsm_state_q;
  logic trainerror_from_reset_q;
  wire trainerror_from_reset = lt_state == LT_TRAINERROR &&
                  (ltsm_state_q == LT_RESET || trainerror_from_reset_q);
  always_ff @(posedge clk) begin
    ltsm_state_q <= rst ? LT_RESET : lt_state;
    trainerror_from_reset_q <= !rst && trainerror_from_reset;
  end
  wire sideband_down = lt_state == LT_RESET || trainerror_from_reset;

  // TRAINERROR entered from SBINIT
  logic trainerror_from_sbinit_q;
  wire trainerror_from_sbinit = lt_state == LT_TRAINERROR &&
                   (ltsm_state_q == LT_SBINIT || trainerror_from_sbinit_q);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) trainerror_from_sbinit_q <= 1'b0;
    else trainerror_from_sbinit_q <= trainerror_from_sbinit;
  end

  // Sideband carries packets only after SBINIT has finished
  wire sideband_raw_mode = sideband_down || lt_state == LT_SBINIT ||
      trainerror_from_sbinit;

  assume_logical_phy_ltsm_sideband_rx_mode: assume property (
      lt_sb_rx_mode == !sideband_raw_mode
  );

  assume_logical_phy_ltsm_sideband_down: assume property (
      lt_sideband_down == sideband_down
  );

  // LTSM and RDI each take only an offered message. After SBINIT the LTSM
  // never takes an RDI Link Management message and RDI takes only those.
  // link_training_sm proves the LTSM half, rdi_controller the RDI half.
  function automatic logic is_rdi_message(logic [127:0] word);
    return word[21:14] inside {8'h01, 8'h02};
  endfunction

  assume_logical_phy_ltsm_takes_only_offered_message: assume property (
      lt_sb_rx_ready && !sideband_raw_mode |->
        lt_sb_rx_valid && !is_rdi_message(lt_sb_rx_data)
  );

  // rdi_controller proves the request rules of the stall handshake and assumes
  // the ack rules
  rdi_stall_props #(.RDI_IS_DUT(1'b1), .REQ_HAS_OWN_CROSSING(1'b1)) u_rdi_stall (
    .clk, .rst, .rdi_state(plStateSts), .req(plStallReq), .ack(lpStallAck));
  rdi_stall_props #(.RDI_IS_DUT(1'b0)) u_rdi_controller_stall (
    .clk, .rst, .rdi_state(rc_state_sts), .req(rc_stall_req),
        .ack(rc_stall_ack));
  wire ltsm_message_accepted = lt_sb_tx_valid && lt_sb_tx_ready;
  phy_message_props #(.SENDER_IS_DUT(1'b0)) u_ltsm_message (
    .clk, .rst, .packet_mode(lt_sb_rx_mode), .valid(ltsm_message_accepted),
    .word(lt_sb_tx_data));

  // One pattern word can wait in the send queue, and the channel holds two more
  phy_pattern_end_props #(
    .SENDER_IS_DUT(1'b0), .MAX_WORDS_HELD(3)
  ) u_ltsm_pattern_end (
    .clk, .rst, .packet_mode(lt_sb_rx_mode), .taken(ltsm_message_accepted),
    .word(lt_sb_tx_data));
  phy_pattern_end_props #(.MAX_WORDS_HELD(2)) u_channel_pattern_end (
    .clk, .rst, .packet_mode(lt_sb_rx_mode),
    .taken(sbc_in_valid && sbc_in_ready), .word(sbc_in_bits));
  phy_message_props #(
    .SENDER_IS_DUT(1'b0), .HAS_RAW(1'b0)
  ) u_rdi_message_packet (
    .clk, .rst, .packet_mode(1'b1), .valid(rc_sb_tx_valid),
    .word(rc_sb_tx_data));
  phy_message_props #(
    .SENDER_IS_DUT(1'b0), .HAS_PACKET(1'b0)
  ) u_rdi_message_raw (
    .clk, .rst, .packet_mode(1'b0), .valid(rc_sb_tx_valid),
    .word(rc_sb_tx_data));

  // RESET is entered only after all packets are sent, as reported by the
  // channel (`assert_link_training_packets_sent_before_reset`), and the channel
  // reports it only with the sideband frozen and no word offered. So no word in
  // RESET waits for a transmitter that must be held low.
  assume_logical_phy_reset_after_messages_sent: assume property (
      lt_state == LT_RESET && !$past(rst) && $past(lt_state) != LT_RESET |->
        $past(sbc_all_sent)
  );

  assume_logical_phy_all_sent_only_when_frozen_idle: assume property (
      sbc_all_sent |-> lt_sb_freeze && !sbc_in_valid
  );

  // LTSM acts on a message only once it has been sent. The idle flag to the
  // LTSM is high while the channel has nothing left to send, and never while
  // the last message of the LTSM still waits for the channel.
  assert_logical_phy_tx_idle_waits_for_channel: assert property (
      ltsm_message_accepted |=>
          !lt_sb_tx_idle until_with (sbc_in_valid && sbc_in_ready)
  );

  assert_logical_phy_tx_idle_only_with_channel_idle: assert property (
      lt_sb_tx_idle |-> sbc_tx_idle
  );

  assert_logical_phy_tx_idle_follows_channel: assert property (
      sbc_tx_idle && !sbc_in_valid |-> lt_sb_tx_idle
  );

  // LTSM counts the words sent. The forwarded clock runs during a word and
  // idles between words, so each start of the clock is the start of a word.
  logic sbc_clock_ran;
  always_ff @(posedge clk) sbc_clock_ran <= !rst && sbc_clock_runs;

  assert_logical_phy_tx_word_start_reported: assert property (
      lt_sb_word_starts == (sbc_clock_runs && !sbc_clock_ran)
  );

  cover_logical_phy_two_tx_word_starts: cover property (
      lt_sb_word_starts ##[1:$] lt_sb_word_starts
  );

  assert_logical_phy_no_channel_input_in_reset: assert property (
      lt_state == LT_RESET |-> !sbc_in_valid
  );
  phy_message_props u_channel_message (
    .clk, .rst, .packet_mode(lt_sb_rx_mode),
    .valid(sbc_in_valid && sbc_in_ready), .word(sbc_in_bits));

  // Every word that the channel offers is accepted in the same cycle, used or
  // not, so none stalls the link receiver. The channel target leaves room for
  // one cycle.
  phy_taken_props #(
    .RECEIVER_IS_DUT(1'b1), .MAX_WAIT_CYCLES(0)
  ) u_channel_taken (
    .clk, .rst, .valid(sbc_out_valid), .ready(sbc_out_ready));
  rdi_sb_claim_props #(.RDI_IS_DUT(1'b0)) u_rdi_sideband_claim (
    .clk, .rst, .rx_ready(rc_sb_rx_ready), .rx_valid(rc_sb_rx_valid),
    .rx_data(rc_sb_rx_data));

  // Chisel assertion "Multiple modules asserting RX ready"
  assert_logical_phy_one_sideband_receiver: assert property (
      !(lp_sb_ready_ltsm && lp_sb_ready_rdi)
  );

  //////////////////////////
  // Wires between blocks //
  //////////////////////////
  // Each set holds the same signals at both ends, so no control, status or data
  // reaches the wrong block
  assert_logical_phy_ltsm_wires_match: assert property (
      cx_lt_ctrl_a == cx_lt_ctrl_b && cx_lt_status_a == cx_lt_status_b &&
      cx_timers_a == cx_timers_b
  );

  assert_logical_phy_phy_wires_match: assert property (cx_phy_a == cx_phy_b);

  // PHY samples these signals without a clock of the controller. A flop
  // therefore drives each one, so a state change can't cause a glitch on them.
  assert_logical_phy_phy_wires_driven_by_flop: assert property (
      !$past(rst) |-> cx_phy_flop_a == $past(cx_phy_flop_b)
  );

  assert_logical_phy_phy_wires_low_after_reset: assert property (
      $past(rst) |-> cx_phy_flop_a == '0
  );

  assert_logical_phy_trainer_wires_match: assert property (
      cx_trn_lt_a == cx_trn_lt_b && cx_trn_sw_in_a == cx_trn_sw_in_b &&
      cx_trn_sw_out_a == cx_trn_sw_out_b && cx_trn_hw_a == cx_trn_hw_b &&
      cx_trn_remote_a == cx_trn_remote_b &&
      trn_job_taken == (trn_job_valid && trn_job_ready)
  );

  assert_logical_phy_pattern_wires_match: assert property (
      cx_pat_a == cx_pat_b && pw_ltsm_in_reset == (lt_state == LT_RESET) &&
      pr_ltsm_in_reset == (lt_state == LT_RESET)
  );

  assert_logical_phy_mainband_wires_match: assert property (cx_mb_a == cx_mb_b);

  assert_logical_phy_rdi_wires_match: assert property (cx_rdi_a == cx_rdi_b);

  assert_logical_phy_sideband_wires_match: assert property (cx_sb_a == cx_sb_b);

  ////////////////
  // RDI status //
  ////////////////
  // pl_lnk_cfg is the module width, x4, x8 or x16, by the Logical Lane Map code
  // and UCIe-S x8. The narrower direction counts, since a module that degraded
  // its width for the remote die cannot return to more lanes.
  function automatic logic [2:0] lnk_cfg_of(logic [2:0] lane_map_code);
    case (lane_map_code)
      3'b011: return lt_by8 ? 3'b001 : 3'b010;
      3'b001, 3'b010: return 3'b001;
      default: return 3'b000;
    endcase
  endfunction

  // Map is applied in REPAIRMB and REPAIR, one direction after the other.
  // The link has its new width once both are done, and keeps the last width if
  // the repair fails (link_training_sm
  // `assert_link_training_widths_full_after_start`,
  // `assert_link_training_settled_lane_codes_legal`).
  assume_logical_phy_width_settled_by_state: assume property (
      (lt_state inside {LT_RESET, LT_TRAINERROR} |-> !lt_width_settled) and
      (lt_state == LT_SBINIT |-> lt_width_settled) and
      (lt_state inside {LT_LINKINIT, LT_ACTIVE, LT_PHYRETRAIN} |->
        lt_width_settled == !lt_given_up) and
      (lt_width_settled |->
        is_up_link_code(lt_local_lanes) && is_up_link_code(lt_remote_lanes))
  );
  wire widths_differ_by_direction = lnk_cfg_of(lt_local_lanes) !=
      lnk_cfg_of(lt_remote_lanes);
  wire [2:0] narrower_lnk_cfg =
    lnk_cfg_of(lt_local_lanes) < lnk_cfg_of(lt_remote_lanes) ?
      lnk_cfg_of(lt_local_lanes) : lnk_cfg_of(lt_remote_lanes);

  assert_logical_phy_lnk_cfg_is_narrower_width: assert property (
      (1'b1 |-> linkWidth == plLnkCfg) and
      (lt_width_settled |-> plLnkCfg == narrower_lnk_cfg)
  );

  // Pin is 0 out of reset, as rdi_reset_values proves
  assert_logical_phy_lnk_cfg_held_until_settled: assert property (
      !$past(rst) && !lt_width_settled |-> $stable(plLnkCfg)
  );

  cover_logical_phy_lnk_cfg_one_direction_narrower: cover property (
      lt_width_settled && widths_differ_by_direction
  );

  // REPAIR starts from all lanes, and an x8 link stays x8
  cover_logical_phy_lnk_cfg_held_x8: cover property (
      plLnkCfg == 3'b001 && !lt_by8 && !lt_width_settled &&
      lt_local_lanes == 3'b011 && lt_remote_lanes == 3'b011
  );

  // Module width degrade of the Error Log means fewer lanes than software
  // requested
  assert_logical_phy_width_degraded_below_requested: assert property (
      is_up_link_code(lt_init_width_code) |->
        widthDegraded == (linkWidth < lnk_cfg_of(lt_init_width_code))
  );

  // Training starts with all lanes, so no degrade is reported before REPAIRMB
  // ends, whatever width the last link had
  // (`assert_link_training_full_width_at_training_start`)
  wire training_starting = lt_state == LT_SBINIT ||
    lt_state == LT_MBINIT &&
    lt_current_state inside {[ST_PARAM:ST_REVERSALMB]};

  assume_logical_phy_full_width_at_training_start: assume property (
      training_starting |->
          lt_local_lanes == 3'b011 && lt_remote_lanes == 3'b011 &&
        lt_width_settled == (lt_state == LT_SBINIT || !lt_given_up)
  );

  // Requested width is sampled in RESET, and UCIe-S x8 is fixed there
  assume_logical_phy_init_width_held_after_reset: assume property (
      !$past(rst) && $past(lt_state) != LT_RESET |->
        $stable(lt_init_width_code) && !$fell(lt_by8)
  );

  // MBINIT follows only SBINIT, begins with PARAM and never steps back
  assume_logical_phy_mbinit_order: assume property (
      !$past(rst) && lt_state == LT_MBINIT |->
        $past(lt_state) == LT_SBINIT && lt_current_state == ST_PARAM ||
        $past(lt_state) == LT_MBINIT &&
          lt_current_state >= $past(lt_current_state)
  );

  // Width held out of reset carries no information, and RESET is not logged
  assert_logical_phy_no_degrade_at_training_start: assert property (
      training_starting ||
          !$past(rst) && $past(training_starting) && !lt_width_settled |->
        !widthDegraded
  );

  assert_logical_phy_init_link_width: assert property (
      is_up_link_code(lt_init_width_code) |->
        initLinkWidth == lnk_cfg_of(lt_init_width_code)
  );

  assert_logical_phy_requested_width_flag: assert property (
      widthIsAsked == lt_width_is_asked
  );

  // pl_speedmode is the rate the LTSM runs at, whose code fits in three bits
  // (link_training_sm)
  assume_logical_phy_rate_code_fits_speedmode: assume property (
      lt_freq_sel <= 4'd7
  );

  assert_logical_phy_speedmode: assert property (plSpeedmode == lt_freq_sel);

  assert_logical_phy_max_speedmode: assert property (
      plMaxSpeedmode == (lt_neg_valid && lt_neg_rate > SPEED_32)
  );

  // Rates in scope end at 32 GT/s, so the negotiated maximum does too
  assume_logical_phy_rate_at_most_32g: assume property (
      lt_neg_valid |-> lt_neg_rate <= SPEED_32
  );

  // pl_max_speedmode may therefore change only in Reset, as RDI requires
  assert_logical_phy_max_speedmode_changes_in_reset: assert property (
      !$past(rst) && $past(plStateSts) != STS_RESET |->
        $stable(plMaxSpeedmode)
  );

  // RDI controller reports a trained link one clock later
  // (`assert_rdi_ctrl_inband_pres_rises_only_trained`,
  // `assert_rdi_ctrl_inband_pres_rises_promptly`)
  wire link_trained = lt_state inside {LT_LINKINIT, LT_ACTIVE};

  assume_logical_phy_inband_pres_rise_after_training: assume property (
      $rose(plInbandPres) |-> $past(link_trained)
  );

  assume_logical_phy_inband_pres_prompt: assume property (
      !$past(rst) && $past(link_trained) |-> plInbandPres
  );

  // pl_phyinrecenter is high while the PHY trains or retrains, and in LINKINIT
  // until pl_inband_pres reports the trained link
  assert_logical_phy_phy_in_recenter: assert property (
      plPhyInRecenter == (lt_state inside {LT_SBINIT, LT_MBINIT, LT_MBTRAIN,
                                           LT_PHYRETRAIN} ||
                          lt_state == LT_LINKINIT && !plInbandPres) &&
      rc_phy_in_recenter == plPhyInRecenter
  );

  // While RDI is in Reset, the Adapter uses these two signals to detect a link
  // that is being trained, so a successful training has to change from
  // pl_phyinrecenter to pl_inband_pres without a gap
  assert_logical_phy_inband_pres_follows_recenter: assert property (
      $rose(plInbandPres) |-> $past(plPhyInRecenter) || $past(rst)
  );

  assert_logical_phy_recenter_ends_trained_or_down: assert property (
      $fell(plPhyInRecenter) |->
        plInbandPres || lt_state inside {LT_RESET, LT_TRAINERROR}
  );

  cover_logical_phy_recenter_hands_over_to_pres: cover property (
      $rose(plInbandPres) && $fell(plPhyInRecenter)
  );

  // pl_trainerror rises on a fatal LTSM error, a sideband parity error or a
  // live link timeout of the RDI controller, and holds until RDI leaves
  // LinkError for Reset
  logic trainerror_q, trainerror_seen_in_linkerror, fatal_error_q,
      fatal_error_seen_in_linkerror;
  always_ff @(posedge clk) begin
    if (rst) begin
      trainerror_q <= 1'b0;
      trainerror_seen_in_linkerror <= 1'b0;
      fatal_error_q <= 1'b0;
      fatal_error_seen_in_linkerror <= 1'b0;
    end else begin
      trainerror_q <= plTrainError;
      trainerror_seen_in_linkerror <= plTrainError &&
          (trainerror_seen_in_linkerror || plStateSts == STS_LINKERROR);
      fatal_error_q <= lt_fatal;
      fatal_error_seen_in_linkerror <= lt_fatal &&
          (fatal_error_seen_in_linkerror || plStateSts == STS_LINKERROR);
    end
  end

  // LTSM's own escalation holds as long
  // (`assert_link_training_fatal_error_held`)
  assume_logical_phy_ltsm_fatal_error_held: assume property (
      fatal_error_q && !lt_fatal |->
          $past(fatal_error_seen_in_linkerror && plStateSts == STS_RESET)
  );

  // LTSM leaves TRAINERROR only after RDI has left LinkError
  // (`assert_link_training_train_error_exit_conditions`)
  assume_logical_phy_trainerror_exit_after_linkerror: assume property (
      $past(lt_state == LT_TRAINERROR) && lt_state != LT_TRAINERROR |->
        $past(plStateSts != STS_LINKERROR)
  );

  assert_logical_phy_trainerror_raised_on_fatal: assert property (
      (lt_fatal |-> plTrainError) and
      (sb_fatal || rc_live_timeout |=> plTrainError)
  );

  assert_logical_phy_trainerror_only_on_fatal: assert property (
      plTrainError && !trainerror_q |-> lt_fatal || $past(sb_fatal ||
                                                  rc_live_timeout)
  );

  assert_logical_phy_trainerror_held_until_reset: assert property (
      trainerror_q && !plTrainError |->
          $past(trainerror_seen_in_linkerror && plStateSts == STS_RESET)
  );

  // Packet with wrong parity or an undefined destination takes RDI to
  // LinkError, like a LinkError request of the LTSM
  assert_logical_phy_link_error_request_causes: assert property (
      rc_internal_link_error == (lt_force_link_error || sb_fatal) &&
      sb_fatal == (sbc_status[5] || sbc_status[0] || lt_sb_raw_parity ||
                   lt_sb_raw_route)
  );

  cover_logical_phy_invalid_route_link_error: cover property (
      sbc_status[0] && !sbc_status[5] && plStateSts == STS_ACTIVE ##[1:20]
      plStateSts == STS_LINKERROR
  );

  assert_logical_phy_linkerror_passed_to_rdi: assert property (
      rc_link_error_hold == lpLinkError
  );

  // The PHY requests a reset of RDI in RESET, except while RDI is in LinkError,
  // as a link that is down doesn't end LinkError. It also requests it in
  // TRAINERROR after a remote-only LinkError, once software has cleared Remote
  // LinkError received.
  assert_logical_phy_rdi_internal_reset_request: assert property (
      rc_internal_reset == (lt_state == LT_RESET &&
                            plStateSts != STS_LINKERROR ||
                            lt_state == LT_TRAINERROR &&
                            rc_remote_only_link_error && !remoteLinkErrorLogged)
  );
  rdi_status_props #(.RDI_IS_DUT(1'b0),
      .HAS_POWER_STATES(1'b0)) u_rdi_controller_status (
    .clk, .rst, .rdi_state(rc_state_sts));

  // RDI controller leaves LinkError for Reset only on an internal reset
  // request, or on the Adapter's Active request with no LinkError cause
  // (`assert_rdi_ctrl_linkerror_exit_conditions`)
  assume_logical_phy_rdi_linkerror_exit: assume property (
      rc_state_sts == STS_RESET && $past(rc_state_sts == STS_LINKERROR) |->
        $past(rc_internal_reset ||
              lpStateReq == 4'b0001 && !rc_link_error_hold &&
              !rc_internal_link_error)
  );

  // Remote-only flag is low once a local cause has occurred since the
  // status before the LinkError
  // (`assert_rdi_ctrl_remote_only_flag`)
  wire local_cause_now = rc_link_error_hold || rc_internal_link_error ||
                  rc_handshake_timeout || rc_live_timeout;
  wire stays_active = rc_state_sts inside {STS_ACTIVE, STS_PMNAK} &&
                   $past(rc_state_sts inside {STS_ACTIVE, STS_PMNAK});
  wire local_cause_kept = rc_state_sts == $past(rc_state_sts) || stays_active ||
                 rc_state_sts == STS_LINKERROR;
  logic local_cause_seen_q;
  wire local_cause_seen = local_cause_now ||
      local_cause_seen_q && local_cause_kept;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) local_cause_seen_q <= 1'b0;
    else local_cause_seen_q <= local_cause_seen;
  end

  assume_logical_phy_rdi_remote_only_flag: assume property (
      rc_remote_only_link_error |-> !$past(local_cause_seen)
  );

  // LinkError cause that occurs outside LinkError makes LinkError the next
  // status, ahead of Active.PMNAK (`assert_rdi_ctrl_linkerror_is_next_state`)
  wire linkerror_due = rc_state_sts != STS_LINKERROR &&
    (rc_link_error_hold || rc_internal_link_error || rc_handshake_timeout ||
     rc_live_timeout);
  wire rdi_state_changed = rc_state_sts != $past(rc_state_sts) && !stays_active;
  logic linkerror_pending;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      linkerror_pending <= 1'b0;
    end else begin
      linkerror_pending <= linkerror_due ||
          linkerror_pending && !rdi_state_changed;
    end
  end

  assume_logical_phy_rdi_linkerror_taken_first: assume property (
      rdi_state_changed && $past(linkerror_due || linkerror_pending) |->
          rc_state_sts == STS_LINKERROR
  );

  // Register block sets Remote LinkError received one cycle after the
  // remote request, and software can clear it only afterwards
  assume_logical_phy_remote_linkerror_logged: assume property (
      $past(remoteLinkErrorRequest) |-> remoteLinkErrorLogged
  );

  // Software takes RDI out of LinkError only by clearing every Error Log 1 bit
  // that triggered it. Only Remote LinkError received reaches the PHY, so a
  // LinkError that a local cause also triggered leaves for Reset only on the
  // Adapter's Active request. The local causes are a timeout made fatal, which
  // forces LinkError, an RDI sideband timeout, an internal error and
  // lp_linkerror.
  wire local_trigger_now = rc_handshake_timeout || lt_force_link_error ||
                    sb_fatal || rc_live_timeout || lpLinkError;

  // No $past value exists in the first cycle after reset
  logic past_is_valid;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) past_is_valid <= 1'b0;
    else past_is_valid <= 1'b1;
  end
  wire linkerror_exited = past_is_valid && plStateSts == STS_RESET &&
                 $past(plStateSts == STS_LINKERROR);
  logic local_trigger_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      local_trigger_seen <= 1'b0;
    end else begin
      local_trigger_seen <= local_trigger_seen && !linkerror_exited ||
          local_trigger_now;
    end
  end

  // Cause that first appears in the cycle RDI is released did not trigger
  // this LinkError, and takes RDI back to LinkError afterwards
  assert_logical_phy_local_linkerror_exit_needs_active_req: assert property (
      linkerror_exited && $past(local_trigger_seen) |->
        $past(lpStateReq == 4'b0001 && !lpLinkError)
  );

  cover_logical_phy_linkerror_exit_without_active_req: cover property (
      linkerror_exited && $past(lpStateReq != 4'b0001)
  );

  // Stall handshake crosses three flops each way, and a synchronizer may
  // add one cycle
  assert_logical_phy_stall_handshake_latency: assert property (
      cycles_since_reset >= 4 |->
        (rc_stall_ack == $past(lpStallAck, 3) ||
         rc_stall_ack == $past(lpStallAck, 4)) &&
        (plStallReq == $past(rc_stall_req, 3) ||
         plStallReq == $past(rc_stall_req, 4))
  );

  // pl_cerror and pl_nferror have no source yet. A new source must complete the
  // clock handshake, as the clock may be gated.
  assert_logical_phy_no_cerror_or_nferror: assert property (
      !plCError && !plNfError
  );

  rdi_phy_props #(
    .HAS_STATE_RULES(1'b0), .HAS_WAIT_RULES(1'b0), .HAS_REPORTS(1'b0)
  ) u_rdi_phy (
    .clk, .rst, .tx_clk(clk), .tx_rst(rst), .rx_clk(clk), .rx_rst(rst),
    .rdi_state(plStateSts), .inband_pres(plInbandPres), .trdy(plTrdy),
    .valid(plValid), .error(plError), .trainerror(plTrainError),
    .cerror(plCError), .nferror(plNfError), .phyinrecenter(plPhyInRecenter),
    .max_speedmode(plMaxSpeedmode),
    .lnk_cfg(plLnkCfg), .stall_req(plStallReq), .stall_ack(lpStallAck),
    .clk_req('0), .clk_ack('0), .lp_state_req(lpStateReq),
    .lp_linkerror(lpLinkError), .lp_offer('0), .link_error_min('0));

  // pl_trdy is low before the status leaves Active during a stall, which is the
  // first order in the stall note
  assert_logical_phy_trdy_low_before_active_exit: assert property (
      !$past(rst) && $past(plStateSts inside {STS_ACTIVE, STS_PMNAK}) &&
        !(plStateSts inside {STS_ACTIVE, STS_PMNAK, STS_LINKERROR}) |->
        !plTrdy && $past(!plTrdy)
  );

  assert_logical_phy_trdy_only_in_active_or_drain: assert property (
      plTrdy |-> plStateSts inside {STS_ACTIVE, STS_PMNAK} ||
        plStateSts == STS_LINKERROR && (plStallReq || lpStallAck)
  );

  cover_logical_phy_trdy_in_linkerror_drain: cover property (
      plTrdy && plStateSts == STS_LINKERROR
  );

  // Gate passes one more flop, like the other levels, and its echo returns
  // through three flops, or one cycle later
  assert_logical_phy_trdy_gate_latency: assert property (
      cycles_since_reset >= 4 |->
        txc_trdyEnable == $past(rc_trdy_enable) &&
        (rc_trdy_open == $past(tx_trdy_open, 3) ||
         rc_trdy_open == $past(tx_trdy_open, 4))
  );

  // LTSM receives the state of the clock and Track from the last word that
  // the PHY accepted, through a flop and a synchronizer. The spec's clock has
  // an edge every UI at half rate and every other UI at quarter rate, and Track
  // matches it. An idle lane has no edges. No other words occur in RXCLKCAL.
  logic last_word_runs_clock, last_word_idles_clock;
  function automatic logic is_clock_pattern_word(logic [31:0] word);
    return word == 32'h5555_5555 || word == 32'h3333_3333;
  endfunction
  always_ff @(posedge clk) begin
    if (rst) {last_word_runs_clock, last_word_idles_clock} <= 2'b01;
    else if (tx_word_ready) begin
      last_word_runs_clock <= tx_word_valid &&
          is_clock_pattern_word(tx_word_clk) &&
                   tx_word_trk == tx_word_clk;
      last_word_idles_clock <= !tx_word_valid || tx_word_clk inside {'0, '1} ||
                    tx_word_trk inside {'0, '1};
    end
  end

  assert_logical_phy_clock_runs_flag_true: assert property (
      cycles_since_reset >= 4 && lt_clock_runs |->
        !$past(last_word_idles_clock, 3) || !$past(last_word_idles_clock, 4)
  );

  assert_logical_phy_clock_idle_flag_true: assert property (
      cycles_since_reset >= 4 && !lt_clock_runs |->
        !$past(last_word_runs_clock, 3) || !$past(last_word_runs_clock, 4)
  );

  cover_logical_phy_clock_starts_running: cover property (
      !lt_clock_runs ##1 lt_clock_runs
  );

  assert_logical_phy_cfg_held_until_clock_ready: assert property (
      sbc_tx_hold == !rc_cfg_clock_ready
  );

  ////////////////
  // Error logs //
  ////////////////
  // sbc_status holds parity error, parity event, queues full, deserializer
  // timeout, then invalid route upper, current and lower. A packet that neither
  // the LTSM nor RDI takes is dropped. This is a fault once the sideband has
  // been up since RESET, except for a Vendor Defined message, which the spec
  // discards without error. The remote die may still send for a link that is
  // going down locally, as when software takes it to LinkReset during a
  // retrain, which is no local internal error either.
  wire message_unhandled = sbq_valid && !lp_sb_ready_ltsm && !lp_sb_ready_rdi;
  wire is_vendor_message = sbq_data[21:14] == 8'hFF;

  // link_training_sm freezes the sideband while it is down, so no RDI message
  // is accepted, which rdi_controller assumes
  assume_logical_phy_sideband_frozen_when_down: assume property (
      sideband_down |-> lt_sb_freeze
  );

  assert_logical_phy_no_rdi_message_when_sideband_down: assert property (
      sideband_down |-> !(rc_sb_tx_valid && rc_sb_tx_ready)
  );
  wire unhandled_fault = message_unhandled && !sideband_down &&
      !is_vendor_message && !lt_given_up;

  cover_logical_phy_message_after_link_given_up: cover property (
      message_unhandled && !sideband_down && lt_given_up
  );

  // Remote die that goes down may cut off its packet, which is no fault once
  // the local link is given up
  wire packet_lost = sbc_status[3] && !sideband_down && !lt_given_up;

  cover_logical_phy_packet_lost_after_link_given_up: cover property (
      sbc_status[3] && !sideband_down && lt_given_up
  );
  wire [6:0] error_log_events = {
     sbc_status[6] || lt_sb_raw_parity, sbc_status[4], packet_lost,
     sbc_status[2], sbc_status[1], sbc_status[0] || lt_sb_raw_route,
     unhandled_fault};
  logic [6:0] error_flags_seen;
  logic handshake_timeout_q;
  always_ff @(posedge clk) begin
    if (rst) begin
      {error_flags_seen, handshake_timeout_q} <= '0;
    end else begin
      error_flags_seen <= error_flags_seen | error_log_events;
      handshake_timeout_q <= rc_handshake_timeout;
    end
  end

  assert_logical_phy_sideband_error_flags: assert property (
      {sideband_sbParityErrSeen, sideband_sbRxPriorityQueuesFullSeen,
       sideband_sbPacketLostSeen, sideband_sbInvalidRouteUpperSeen,
       sideband_sbInvalidRouteCurrSeen, sideband_sbInvalidRouteLowerSeen,
       sideband_sbUnhandledCurrentLayerMsgSeen} == error_flags_seen
  );

  // Software may clear the error log at any time, so each fault is logged as it
  // occurs. The channel has an event for a parity error. The RDI timeout stays
  // high, so its rise counts, and it has a separate bit.
  wire [6:0] fault_events = {
     sbc_status[5] || lt_sb_raw_parity, error_log_events[5],
     error_log_events[4:0]};

  // Adapter that delays an edge too long is a fault without a flag
  // (`assert_rdi_ctrl_late_handshake_reported`,
  // `assert_rdi_ctrl_timeout_report_only_when_late`)
  assert_logical_phy_sideband_error_event: assert property (
      sideband_sbErrorEvent == (|fault_events || rc_adapter_timeout)
  );

  assert_logical_phy_rdi_timeout_event: assert property (
      sideband_rdiTimeoutEvent == (rc_handshake_timeout && !handshake_timeout_q)
  );

  cover_logical_phy_two_sideband_error_events: cover property (
      sideband_sbErrorEvent ##1 !sideband_sbErrorEvent ##[1:$]
        sideband_sbErrorEvent
  );

  cover_logical_phy_rdi_timeout_event: cover property (
      sideband_rdiTimeoutEvent
  );

  // Invalid route is a packet fault, so the channel flags one for this die
  // only for the packet being offered. The channel target proves this.
  assume_logical_phy_invalid_route_only_with_packet: assume property (
      sbc_status[1] |-> sbc_in_valid
  );

  //////////////////////
  // Sideband packets //
  //////////////////////
  // The receive queue delivers each packet once and unchanged
  logic queue_model_full;
  logic [128:0] queue_model_word;
  always_ff @(posedge clk) begin
    if (rst) begin
      queue_model_full <= 1'b0;
    end else begin
      if (sbq_valid && sbq_ready) queue_model_full <= 1'b0;
      if (sbq_in_valid && sbq_in_ready) begin
        queue_model_full <= 1'b1;
        queue_model_word <= sbq_in_bits;
      end
    end
  end

  assert_logical_phy_rx_queue_delivers_once: assert property (
      sbq_valid == queue_model_full &&
          (queue_model_full -> {sbq_data, sbq_raw} == queue_model_word)
  );

  // With the sideband down only RAW words are valid, so only the LTSM is
  // offered them, as in SBINIT. A packet that neither the LTSM nor RDI accepts
  // is dropped.
  wire sideband_packet_pkg::packet_t rx_packet = sbq_data;
  wire rx_info_undefined = !training_message_pkg::info_defined(rx_packet) &&
    !training_message_pkg::is_trainerror_req(rx_packet);

  assert_logical_phy_rx_message_offer: assert property (
      (lt_sb_rx_valid |-> sbq_valid && (sbq_raw || !sideband_down)) and
      (rc_sb_rx_valid == (sbq_valid && !sbq_raw && !sideband_raw_mode) &&
       lt_sb_rx_data == sbq_data && rc_sb_rx_data == sbq_data &&
       lp_sb_ready_rdi == rc_sb_rx_ready &&
       sbq_ready == (lp_sb_ready_ltsm || lp_sb_ready_rdi ||
           message_unhandled)) and
      (sbq_valid |-> lp_sb_ready_ltsm == (lt_sb_rx_ready && lt_sb_rx_valid))
  );

  assert_logical_phy_raw_word_offered_to_ltsm: assert property (
      sbq_valid && sbq_raw |-> lt_sb_rx_valid
  );

  assert_logical_phy_training_message_offered_to_ltsm: assert property (
      sbq_valid && !sideband_down &&
          training_message_pkg::is_training(rx_packet) &&
      !rx_info_undefined && !training_message_pkg::is_never_ours(rx_packet) |->
        lt_sb_rx_valid
  );

  // Training message with an undefined value is invalid. It isn't offered to
  // the LTSM and is dropped, which the error flags report.
  assert_logical_phy_undefined_message_dropped: assert property (
      sbq_valid && !sbq_raw && rx_info_undefined |->
          !lt_sb_rx_valid && message_unhandled
  );

  cover_logical_phy_undefined_message: cover property (
      rx_info_undefined && unhandled_fault
  );

  cover_logical_phy_trainerror_req_undefined_info: cover property (
      lt_sb_rx_valid && lt_sb_rx_ready && !sideband_raw_mode &&
      training_message_pkg::is_trainerror_req(rx_packet) &&
      !training_message_pkg::info_defined(rx_packet)
  );

  // Each packet of the LTSM or RDI reaches the channel once and in order, none
  // while the LTSM freezes the sideband, and neither sender wins twice while
  // the other waits. The LTSM counts as the last sender at reset.
  wire rdi_message_accepted = rc_sb_tx_valid && rc_sb_tx_ready;
  wire channel_word_accepted = sbc_in_valid && sbc_in_ready;
  logic channel_model_full, ltsm_sent_last;
  logic [127:0] channel_model_word;
  always_ff @(posedge clk) begin
    if (rst) begin
      channel_model_full <= 1'b0;
      ltsm_sent_last <= 1'b1;
    end else begin
      if (channel_word_accepted) channel_model_full <= 1'b0;
      if (ltsm_message_accepted || rdi_message_accepted) begin
        channel_model_full <= 1'b1;
        channel_model_word <= ltsm_message_accepted ?
            lt_sb_tx_data : rc_sb_tx_data;
        ltsm_sent_last <= ltsm_message_accepted;
      end
    end
  end

  assert_logical_phy_tx_message_path: assert property (
      !(ltsm_message_accepted && rdi_message_accepted) &&
          !(lt_sb_freeze && (ltsm_message_accepted || rdi_message_accepted)) &&
      !((ltsm_message_accepted ||
          rdi_message_accepted) && channel_model_full &&
          !channel_word_accepted) &&
      sbc_in_valid == channel_model_full &&
          (channel_model_full -> sbc_in_bits == channel_model_word)
  );

  // Channel holds up to three words. It reports each word once it has been
  // sent, and reports all sent only when empty. The channel target proves this.
  logic [1:0] channel_words_pending;
  always_ff @(posedge clk) begin
    channel_words_pending <= rst ?
        '0 : channel_words_pending + 2'(channel_word_accepted) -
        2'(sbc_tx_left);
  end

  assume_logical_phy_channel_sends_only_held_words: assume property (
      sbc_tx_left |-> channel_words_pending != '0
  );

  assume_logical_phy_channel_holds_at_most_three: assume property (
      channel_word_accepted |-> channel_words_pending != 2'd3 || sbc_tx_left
  );

  assume_logical_phy_channel_empty_when_all_sent: assume property (
      sbc_all_sent |-> channel_words_pending == '0
  );

  assume_logical_phy_channel_word_eventually_sent: assume property (
      channel_words_pending != '0 |-> s_eventually sbc_tx_left
  );

  // LTSM and RDI read the same two counts, the words queued and the words
  // sent
  sideband_tx_count_props u_tx_count (
    .clk, .rst, .takes(ltsm_message_accepted ||
        rdi_message_accepted), .leaves(sbc_tx_left),
    .taken(rc_sb_tx_count_taken), .left(rc_sb_tx_count_left));

  assert_logical_phy_tx_counts_same_for_both: assert property (
      lt_sb_tx_count_taken == rc_sb_tx_count_taken &&
      lt_sb_tx_count_left == rc_sb_tx_count_left
  );

  assert_logical_phy_tx_counts_match_words_pending: assert property (
      3'(rc_sb_tx_count_taken - rc_sb_tx_count_left) ==
        3'(channel_model_full) + 3'(channel_words_pending)
  );

  assert_logical_phy_tx_count_eventually_catches_up: assert property (
      rc_sb_tx_count_taken != rc_sb_tx_count_left |->
        s_eventually $changed(rc_sb_tx_count_left)
  );

  // Link side of the channel resets when RESET begins, with no word pending
  assert_logical_phy_no_tx_pending_in_reset: assert property (
      lt_state == LT_RESET |-> rc_sb_tx_count_taken == rc_sb_tx_count_left
  );

  cover_logical_phy_four_words_pending: cover property (
      3'(rc_sb_tx_count_taken - rc_sb_tx_count_left) == 3'd4
  );

  // PMNAK is due 2 us after the remote request, and 1 us of that has passed
  // when RDI offers it. No LTSM word may start while PMNAK is pending.
  assert_logical_phy_no_ltsm_message_while_pmnak_pending: assert property (
      rc_pm_answer_open |-> !ltsm_message_accepted
  );

  // Only words from before the request can then be queued, one already queued
  // and one that RDI had on offer, and both are sent in time. This follows from
  // three proofs. rdi_controller offers PMNAK no sooner than a floor longer
  // than this sum (`assert_rdi_ctrl_pm_floor_covers_queue`). The channel lets
  // at most one Adapter packet pass a waiting word. The serializer takes the
  // next word as soon as the last one is sent
  // (`assert_serializer_taken_when_sent`).
  localparam logic [4:0] MSG_NO_DATA = 5'b10010;
  wire is_pmnak_word = rc_sb_tx_data[4:0] == MSG_NO_DATA &&
    rc_sb_tx_data[21:14] == 8'h02 && rc_sb_tx_data[39:32] == 8'h02;
  wire pmnak_offered = rc_sb_tx_valid && rc_pm_answer_open && is_pmnak_word;
  logic pmnak_answer_open_q, earlier_word_pending, earlier_offer_pending;
  always_ff @(posedge clk) begin
    pmnak_answer_open_q <= !rst && rc_pm_answer_open;
    earlier_word_pending <= !rst && ((rc_pm_answer_open &&
        !pmnak_answer_open_q ? channel_model_full : earlier_word_pending)
      && !channel_word_accepted ||
          rc_pm_answer_open && rdi_message_accepted && !is_pmnak_word);
    earlier_offer_pending <= !rst && rc_sb_tx_valid && !rc_sb_tx_ready &&
      (!rc_pm_answer_open || earlier_offer_pending);
  end

  // rdi_controller proves that no other message is sent meanwhile
  // (assert_rdi_ctrl_pm_open_sends_only_pmnak)
  assume_logical_phy_rdi_sends_only_pmnak_while_pending: assume property (
      rc_pm_answer_open && rdi_message_accepted |->
          is_pmnak_word || earlier_offer_pending
  );

  assume_logical_phy_pmnak_offered_after_old_words: assume property (
      pmnak_offered |-> pmnak_answer_open_q && !earlier_word_pending
  );

  assert_logical_phy_pmnak_accepted_at_once: assert property (
      pmnak_offered && !lt_sb_freeze |-> rc_sb_tx_ready
  );

  // Word that RDI offered before the request is also accepted once the queue
  // has room
  assert_logical_phy_earlier_offer_accepted: assert property (
      rc_pm_answer_open && rc_sb_tx_valid && !channel_model_full &&
          !lt_sb_freeze |->
        rc_sb_tx_ready
  );

  cover_logical_phy_earlier_offer_accepted: cover property (
      rc_pm_answer_open && earlier_offer_pending && rdi_message_accepted &&
          !is_pmnak_word
  );

  // rdi_controller proves that the answer closes on PMNAK and that it ends
  wire pmnak_accepted = pmnak_offered && rc_sb_tx_ready;

  assume_logical_phy_pmnak_closes_answer: assume property (
      pmnak_accepted |=> !rc_pm_answer_open
  );

  assume_logical_phy_pmnak_answer_eventually_closes: assume property (
      rc_pm_answer_open |-> s_eventually !rc_pm_answer_open
  );

  // Remote die has one request outstanding at a time, so it sends the next
  // one only after receiving the answer, which the local die has sent by then
  logic [2:0] pmnak_words_pending;
  always_ff @(posedge clk) begin
    if (rst) pmnak_words_pending <= '0;
    else if (pmnak_accepted) begin
      pmnak_words_pending <=
          3'(channel_model_full) + 3'(channel_words_pending) + 3'd1 -
          3'(sbc_tx_left);
    end else if (pmnak_words_pending != '0) begin
      pmnak_words_pending <= pmnak_words_pending - 3'(sbc_tx_left);
    end
  end

  assume_logical_phy_new_pm_req_after_pmnak_sent: assume property (
      rc_pm_answer_open && !pmnak_answer_open_q |-> pmnak_words_pending == '0
  );

  // LinkError drops a pending answer. The remote die has one request
  // outstanding at a time, so it requests no PM again until the sideband
  // resets, and no answer opens before then
  // (`assert_rdi_ctrl_pm_open_stays_closed_after_drop`).
  logic pmnak_answer_dropped;
  always_ff @(posedge clk) begin
    pmnak_answer_dropped <= !rst && !sideband_down && (pmnak_answer_dropped ||
        pmnak_answer_open_q &&
      !rc_pm_answer_open && !$past(sideband_down) && !$past(pmnak_accepted));
  end

  assume_logical_phy_no_answer_after_dropped_one: assume property (
      pmnak_answer_dropped |-> !rc_pm_answer_open
  );

  cover_logical_phy_ltsm_message_waits_for_pmnak: cover property (
      rc_pm_answer_open && lt_sb_tx_valid && !lt_sb_freeze ##[1:$]
        pmnak_offered && rc_sb_tx_ready ##[1:$] ltsm_message_accepted
  );

  assert_logical_phy_tx_senders_take_turns: assert property (
      (ltsm_message_accepted && ltsm_sent_last |-> !rc_sb_tx_valid) and
      (rdi_message_accepted && !ltsm_sent_last |->
          !lt_sb_tx_valid || rc_pm_answer_open)
  );

  // Each sender eventually gets a message accepted, since the channel accepts
  // every offered word. Nothing is accepted while the LTSM freezes the
  // sideband.
  assume_logical_phy_channel_eventually_ready: assume property (
      sbc_in_valid |-> s_eventually sbc_in_ready
  );

  assert_logical_phy_ltsm_message_eventually_accepted: assert property (
      lt_sb_tx_valid |-> s_eventually (lt_sb_tx_ready || !lt_sb_tx_valid ||
        lt_sb_freeze)
  );

  assert_logical_phy_rdi_message_eventually_accepted: assert property (
      rc_sb_tx_valid |-> s_eventually (rc_sb_tx_ready || !rc_sb_tx_valid ||
        lt_sb_freeze)
  );

  assert_logical_phy_sideband_rx_mode_registered: assert property (
      !$past(rst) |-> sbc_rx_mode == $past(lt_sb_rx_mode)
  );

  // The PHY answers the Adapter's register accesses with UR, without sending
  // them, exactly while the sideband is not up
  assert_logical_phy_sideband_ur_until_up: assert property (
      sbc_ur == sideband_raw_mode
  );

  cover_logical_phy_ur_in_trainerror_from_reset: cover property (
      sbc_ur && trainerror_from_reset
  );

  cover_logical_phy_ur_in_trainerror_from_sbinit: cover property (
      sbc_ur && trainerror_from_sbinit
  );

  cover_logical_phy_sideband_ur: cover property (sbc_ur);

  /////////////////////////////////////
  // Controls of the divided domains //
  /////////////////////////////////////
  // Data moves in ACTIVE while RDI is Active and no error is raised. This
  // includes Active.PMNAK, since a remote die that refused PM may send at any
  // time. On UCIe-S x8 code 011b means eight lanes, lanes 0 to 7 of the
  // datapath.
  function automatic logic [2:0] datapath_lane_code(logic [2:0] lane_map_code);
    return lt_by8 && lane_map_code == 3'b011 ? 3'b001 : lane_map_code;
  endfunction

  // Continuous clock mode keeps the clock free running from the remote die's
  // RXCLKCAL start req through LINKSPEED, then in LINKINIT and ACTIVE. The LTSM
  // first requests the calibration clock on that req, and the mode holds after
  // the done req ends the request. Earlier states strobe the clock.
  logic rx_clk_cal_requested_q;
  wire rx_clk_cal_requested = lt_current_state == ST_RXCLKCAL &&
                   (rx_clk_cal_requested_q || lt_clk_send_fw);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) rx_clk_cal_requested_q <= 1'b0;
    else rx_clk_cal_requested_q <= rx_clk_cal_requested;
  end
  wire free_clock_state = rx_clk_cal_requested ||
    lt_current_state inside {[ST_VALTRAINCENTER:ST_LINKSPEED],
                             ST_LINKINIT, ST_ACTIVE};
  wire continuous_clock_expected = lt_neg_valid && lt_neg_clock_mode &&
      free_clock_state;

  // Quarter rate clocking applies only at 24 and 32 GT/s, as requested by the
  // remote die
  wire quarter_rate_expected = lt_neg_valid && lt_neg_clock_phase &&
                     lt_freq_sel inside {SPEED_24, SPEED_32};

  // Each level passes one flop, so their order is preserved
  assert_logical_phy_tx_domain_controls: assert property (
      !$past(rst) |->
        tx_active == $past(mainband_active) &&
        tx_is_active == $past(lt_state == LT_ACTIVE) &&
        txc_inLinkInit == $past(lt_state == LT_LINKINIT) &&
        txc_inPatternState == $past(lt_state inside {LT_MBINIT, LT_MBTRAIN}) &&
        txc_stallDrain == $past(rc_stall_drain) &&
        txc_localTxFunctionalLanes == $past(datapath_lane_code(lt_local_lanes)) &&
        txc_negotiatedBy8 == $past(lt_by8) &&
        txc_txTrackPattern == $past(lt_tx_track_pattern) &&
        txc_stuckAtLaneMask == $past(lt_stuck_at) &&
        txc_quarterRate == $past(quarter_rate_expected) &&
        txc_parkLowOnly == $past(txClkParkLow) &&
        txc_wordsInPhy == $past(txWordsInPhy) &&
        txc_remoteRxTerminated == $past(remoteRxTerminated) &&
        txc_postambleWords == $past(remoteRxPostambleWords) &&
        txc_clockModeTraining == $past(
          lt_current_state inside {[ST_VALTRAINCENTER:ST_LINKSPEED]}) &&
        txc_laneReversal == lt_lane_reversal &&
        txc_rxClkCalSendFwClkPattern == lt_clk_send_fw &&
        txc_rxClkCalSendTrkPattern == lt_clk_send_trk &&
        src_pulse == lt_scrambler_reset &&
        txc_scramblerResetLfsr == src_tx_reset_lfsr
  );

  // x8 link's full width is code 011b to the LTSM and 001b to the
  // transmitter
  assert_logical_phy_tx_x8_lane_code: assert property (
      txc_negotiatedBy8 |-> txc_localTxFunctionalLanes != 3'b011
  );

  // No other link gives the transmitter a width of four lanes, in any state
  assert_logical_phy_tx_lane_code_fits_link: assert property (
      txc_negotiatedBy8 ?
        txc_localTxFunctionalLanes inside {3'b000, 3'b001, 3'b100, 3'b101} :
        txc_localTxFunctionalLanes inside {3'b000, 3'b001, 3'b010, 3'b011}
  );

  // Catches a level flop left out of the reset, which the assertion above would
  // miss. The two RXCLKCAL signals are LTSM wires, low there by
  // `assert_link_training_no_rx_cal_clock_after_reset`.
  assert_logical_phy_tx_controls_low_after_reset: assert property (
      cycles_since_reset == '0 |->
        !tx_active && !tx_is_active && !txc_inLinkInit &&
        !txc_inPatternState && !txc_clockModeTraining && !txc_continuous &&
        !txc_quarterRate && txc_rxClkCalSendFwClkPattern == lt_clk_send_fw &&
        txc_rxClkCalSendTrkPattern == lt_clk_send_trk
  );

  // Flag of a clock switch reaches the reader host one clock before the
  // request to the PHY, and stays high until the PHY acknowledges it. The clock
  // may start as soon as the request changes, and no signal from the host may
  // change after that.
  assert_logical_phy_clock_move_flagged_before_req: assert property (
      cycles_since_reset != '0 ##1 $changed(rx_clk_req_pin) |->
          $past(pcr_clock_moves)
  );

  assert_logical_phy_clock_move_flagged_until_ack: assert property (
      cycles_since_reset != '0 && rx_clk_req_pin != rx_clk_ack_pin |->
          pcr_clock_moves
  );

  assert_logical_phy_clock_move_flagged_only_for_req: assert property (
      cycles_since_reset != '0 && pcr_clock_moves &&
          rx_clk_req_pin == rx_clk_ack_pin |=>
        $changed(rx_clk_req_pin)
  );

  assert_logical_phy_rx_clk_req_follows_ltsm: assert property (
      cycles_since_reset != '0 |-> rx_clk_req_pin == $past(lt_rx_clk_req)
  );

  cover_logical_phy_clock_move_acked_at_once: cover property (
      cycles_since_reset != '0 && pcr_clock_moves ##1
      $rose(rx_clk_req_pin) && rx_clk_ack_pin && !pcr_clock_moves
  );

  // States that use the postamble set by software are all pattern states
  assert_logical_phy_clock_training_only_in_pattern_state: assert property (
      txc_clockModeTraining |-> txc_inPatternState
  );

  // The LTSM requests no pattern in RESET, and leaves RESET only after the last
  // pattern has ended, at least one cycle in (link_training_sm
  // `assert_link_training_no_writer_request_in_reset`,
  // `assert_link_training_reset_waits_for_pattern_stop`)
  assume_logical_phy_no_writer_req_in_reset: assume property (
      lt_state == LT_RESET |-> !pw_req_valid
  );
  logic ltsm_in_reset_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) ltsm_in_reset_q <= 1'b1;
    else ltsm_in_reset_q <= lt_state == LT_RESET;
  end

  assume_logical_phy_reset_exit_after_pattern_stop: assume property (
      !$past(rst) && lt_state != LT_RESET && $past(lt_state == LT_RESET) |->
        $past(!pw_stopping && ltsm_in_reset_q)
  );

  // TX domain reports stopped during a stop and clears it afterwards
  // (`assert_pattern_writer_cross_stopped_rises_in_stop`,
  // `assert_pattern_writer_cross_stopped_falls_after_stop`)
  logic pattern_writer_stopped_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) pattern_writer_stopped_q <= 1'b0;
    else pattern_writer_stopped_q <= pw_stopped;
  end

  assume_logical_phy_writer_stopped_follows_stop: assume property (
      pw_stopped != pattern_writer_stopped_q |-> pw_stop == pw_stopped
  );

  // RESET never follows a state with a free running clock
  // (`assert_link_training_reset_not_from_free_clock_state`)
  assume_logical_phy_reset_not_from_free_clock: assume property (
      !$past(rst) && lt_state == LT_RESET |->
        !free_clock_state && !$past(free_clock_state) && !lt_recal_in_progress
  );

  // Pattern is therefore stopped only in RESET, where the drivers are off,
  // and no state that sends a pattern or runs the clock is entered again before
  // the stop ends
  assert_logical_phy_pattern_stop_only_with_drivers_off: assert property (
      pw_stop || pw_stopped |->
        !txc_inPatternState && !txc_inLinkInit && !tx_active &&
        !txc_continuous
  );

  cover_logical_phy_pattern_stop: cover property ($rose(pw_stop));

  assert_logical_phy_continuous_clock_mode: assert property (
      cycles_since_reset >= 2 |->
        txc_continuous == ($past(continuous_clock_expected, 2) ||
            $past(lt_recal_in_progress))
  );

  // Recalibration runs the clock only in ACTIVE and for one cycle after
  // (`assert_runtime_recal_track_only_during_flow`), so PHYRETRAIN turns the
  // clock off
  assume_logical_phy_recal_only_in_active: assume property (
      !$past(rst) && lt_recal_in_progress |-> $past(lt_state == LT_ACTIVE)
  );

  // No other state has the log code of PHYRETRAIN
  // (`assert_link_training_error_log_state_code`)
  assume_logical_phy_phyretrain_log_code: assume property (
      lt_state == LT_PHYRETRAIN |-> lt_current_state == ST_PHYRETRAIN
  );

  assert_logical_phy_free_clock_off_in_phyretrain: assert property (
      cycles_since_reset >= 4 && lt_state == LT_PHYRETRAIN
          ##1 lt_state == LT_PHYRETRAIN [*3]
        |=> !txc_continuous
  );

  // VALTRAINCENTER follows only RXCLKCAL, after the calibration of the remote
  // die, and LINKINIT and ACTIVE follow LINKSPEED
  // (`assert_link_training_free_clock_states_contiguous`). A training that was
  // given up may still step to such a state without calibration, and continues
  // to TRAINERROR, which turns the drivers off
  // (`assert_link_training_given_up_leads_to_train_error`).
  logic free_state_without_cal, uncalibrated_step_seen,
      uncalibrated_step_seen_q;
  assign free_state_without_cal = !$past(rst) && free_clock_state &&
      !$past(free_clock_state) &&
                  !(rx_clk_cal_requested && lt_clk_send_fw);
  assign uncalibrated_step_seen = free_state_without_cal ||
      uncalibrated_step_seen_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      uncalibrated_step_seen_q <= 1'b0;
    end else begin
      uncalibrated_step_seen_q <= uncalibrated_step_seen &&
          lt_state == LT_MBTRAIN;
    end
  end

  assume_logical_phy_uncalibrated_free_state_in_mbtrain: assume property (
      free_state_without_cal |-> lt_state == LT_MBTRAIN
  );

  assume_logical_phy_uncalibrated_training_ends_in_error: assume property (
      uncalibrated_step_seen_q && lt_state != LT_MBTRAIN |->
          lt_state == LT_TRAINERROR
  );

  // Clock mode holds through these states
  // (`assert_link_training_clock_mode_held_while_free`)
  assume_logical_phy_clock_mode_held_while_free: assume property (
      !$past(rst) && free_clock_state && $past(free_clock_state) |->
        $stable(lt_neg_valid) && $stable(lt_neg_clock_mode)
  );

  // Free running therefore starts with the calibration clock, as the TX domain
  // checks assume, and ends only after the state that ran the clock is left
  assert_logical_phy_free_clock_starts_with_cal_clock: assert property (
      cycles_since_reset >= 3 && $rose(txc_continuous) &&
          !$past(lt_recal_in_progress) |->
        $past(rx_clk_cal_requested && lt_clk_send_fw ||
            uncalibrated_step_seen, 2)
  );

  cover_logical_phy_free_clock_without_cal: cover property (
      cycles_since_reset >= 3 && $rose(txc_continuous) &&
          $past(free_state_without_cal, 2)
  );

  assert_logical_phy_free_clock_stops_after_state: assert property (
      cycles_since_reset >= 3 && $fell(txc_continuous) |->
        !$past(continuous_clock_expected, 2) && !$past(lt_recal_in_progress)
  );

  // Rate changes only outside these states
  // (`assert_link_training_clock_ratio_stable_while_free`), so never while the
  // clock is free running
  assume_logical_phy_quarter_rate_moves_outside_free: assume property (
      !$past(rst) && $changed(quarter_rate_expected) |->
        !free_clock_state && !$past(free_clock_state)
  );

  // Rate also holds during a recalibration
  // (`assert_link_training_clock_ratio_held_in_recal`)
  assume_logical_phy_quarter_rate_held_in_recal: assume property (
      !$past(rst) && lt_recal_in_progress |-> $stable(quarter_rate_expected)
  );

  assert_logical_phy_no_rate_change_while_free_running: assert property (
      cycles_since_reset >= 3 && $changed(txc_quarterRate) |-> !txc_continuous
  );

  cover_logical_phy_quarter_rate_changes: cover property (
      cycles_since_reset >= 3 && $changed(txc_quarterRate)
  );

  cover_logical_phy_continuous_after_cal_req: cover property (
      txc_continuous && lt_current_state == ST_RXCLKCAL && !lt_clk_send_fw
  );

  assert_logical_phy_rx_domain_controls: assert property (
      !$past(rst) |->
        rxc_localRxFunctionalLanes ==
            $past(datapath_lane_code(lt_remote_lanes)) &&
        rxc_linkInitReset == $past(lt_state == LT_LINKINIT) &&
        rxc_laneMaskRx == rxCompareLaneMask &&
        pr_words_in_phy == rxWordsInPhy
  );

  // Software's Current Lane Map is updated once for each new Rx lane map, when
  // the link has it, and never for a map that fails in REPAIR
  logic lane_map_commit_pending;
  always_ff @(posedge clk) begin
    if (rst || lt_width_reset) lane_map_commit_pending <= 1'b0;
    else if (lt_width_rx_valid) lane_map_commit_pending <= 1'b1;
    else if (lt_width_settled) lane_map_commit_pending <= 1'b0;
  end

  assert_logical_phy_rx_lane_map_commit_once: assert property (
      rxLaneMapCommit == (lane_map_commit_pending && lt_width_settled)
  );

  cover_logical_phy_rx_lane_map_never_committed: cover property (
      lane_map_commit_pending && lt_state == LT_TRAINERROR
          ##1 !rxLaneMapCommit [*1:$] ##0
      lt_state == LT_SBINIT
  );

  ////////////
  // Covers //
  ////////////
  cover_logical_phy_pl_error: cover property (plError);

  // RDI waits for the receive side, which still has a word or an error to
  // deliver
  cover_logical_phy_pl_error_during_rx_hold: cover property (
      plError && rc_rx_hold ##[1:$] !rdi_active
  );

  cover_logical_phy_pl_valid_during_rx_hold: cover property (
      plValid && rc_rx_hold ##[1:$] !rdi_active
  );

  cover_logical_phy_retrain_request: cover property (rc_retrain_request);

  cover_logical_phy_recal_free_running: cover property (
      lt_recal ##1 tx_continuous
  );

  cover_logical_phy_different_lane_codes_in_active: cover property (
      lp_mainband_active && lt_local_lanes != lt_remote_lanes
  );

  // Data in both directions during Active.PMNAK after a refused PM request, and
  // in Active after it
  cover_logical_phy_data_in_pmnak_and_after: cover property (
      tx_active && rx_active && $past(plStateSts) == STS_PMNAK ##1
      tx_active && rx_active && $past(plStateSts) == STS_ACTIVE
  );

  cover_logical_phy_rdi_receives_in_active: cover property (
      lp_sb_ready_rdi && lt_state == LT_ACTIVE
  );

  cover_logical_phy_data_during_recal: cover property (
      lt_recal ##1 tx_active && rx_active && lt_recal
  );

  cover_logical_phy_trainerror_cleared: cover property (
      trainerror_q && !plTrainError
  );

  cover_logical_phy_first_unhandled_message_fault: cover property (
      unhandled_fault && error_flags_seen == '0
  );

  cover_logical_phy_vendor_message_dropped: cover property (
      message_unhandled && is_vendor_message &&
                                             lt_state == LT_ACTIVE
  );

  cover_logical_phy_both_senders_offer: cover property (
      lt_sb_tx_valid && rc_sb_tx_valid
          ##1 (ltsm_message_accepted || rdi_message_accepted)
  );

  cover_logical_phy_continuous_clock: cover property (
      txc_continuous && !lt_recal
  );

  cover_logical_phy_lnk_cfg_x8: cover property (
      plStateSts == STS_ACTIVE && plLnkCfg == 3'b001
  );

  ///////////////////
  // Time in RESET //
  ///////////////////
  // Software's minimum for RESET, 4 ms out of reset, must leave time for the 16
  // quiet cycles and for a link to go down, as the sideband channel and the
  // Adapter require
  localparam int QUIET_CYCLES = 16;

  assume_logical_phy_reset_min_time: assume property (reset_min >= 24'd1024);

  // Time in RESET, counted as in the LTSM checker
  logic [23:0] cycles_in_reset;
  logic reset_min_elapsed;
  always_ff @(posedge clk) begin
    if (rst || lt_state != LT_RESET) begin
      cycles_in_reset <= '0;
      reset_min_elapsed <= 1'b0;
    end else begin
      if (cycles_in_reset != '1) cycles_in_reset <= cycles_in_reset + 24'd1;
      if (cycles_in_reset >= reset_min) reset_min_elapsed <= 1'b1;
    end
  end

  assume_logical_phy_reset_residency: assume property (
      lt_state == LT_SBINIT && ltsm_state_q == LT_RESET |->
        $past(reset_min_elapsed || cycles_in_reset + 25'd1 >= reset_min)
  );
  wire rdi_up = plStateSts inside {4'b0001, 4'b0011, 4'b1011};

  assume_logical_phy_rdi_down_until_trained: assume property (
      lt_state inside {LT_RESET, LT_SBINIT, LT_MBINIT} |-> !rdi_up
  );
  wire ltsm_link_down = lt_state inside {LT_RESET, LT_TRAINERROR};

  assume_logical_phy_inband_pres_drops: assume property (
      ltsm_link_down |-> ##[1:4] !plInbandPres
  );
  logic linkinit_seen_since_down;
  always_ff @(posedge clk) begin
    if (rst || ltsm_link_down) linkinit_seen_since_down <= 1'b0;
    else if (lt_state == LT_LINKINIT) linkinit_seen_since_down <= 1'b1;
  end

  assume_logical_phy_rdi_active_after_linkinit: assume property (
      plStateSts == 4'b0001 && $past(plStateSts) == 4'b0000 |->
        $past(!ltsm_link_down && (lt_state == LT_LINKINIT ||
            linkinit_seen_since_down))
  );

  wire link_quiet = !rdi_up && !plInbandPres && !plPhyInRecenter;
  wire sideband_packet_mode = !sideband_raw_mode;
  logic [4:0] quiet_cycle_count;
  logic quiet_time_seen, packet_mode_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      quiet_cycle_count <= '0;
      quiet_time_seen <= 1'b0;
      packet_mode_q <= 1'b0;
    end else begin
      packet_mode_q <= sideband_packet_mode;
      quiet_cycle_count <= !link_quiet ?
          '0 : quiet_cycle_count == 5'(QUIET_CYCLES) ? quiet_cycle_count :
        quiet_cycle_count + 1'b1;

      // RESET in question is the one that started this training
      quiet_time_seen <= !sideband_packet_mode &&
          quiet_cycle_count == 5'(QUIET_CYCLES) &&
        lt_state == LT_RESET || quiet_time_seen && lt_state != LT_TRAINERROR &&
        !sideband_packet_mode;
    end
  end

  assert_logical_phy_quiet_before_packet_mode: assert property (
      sideband_packet_mode && !packet_mode_q |-> quiet_time_seen
  );

  cover_logical_phy_quiet_before_packet_mode: cover property (
      sideband_packet_mode && !packet_mode_q
  );

  // Quiet period lasts to the end of that RESET, when the sideband channel
  // is empty. The link or its training is visible before PACKET mode begins.
  localparam int LATE_RESET_CYCLES = 1000;
  logic quiet_late_in_reset;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      quiet_late_in_reset <= 1'b0;
    end else begin
      quiet_late_in_reset <= !sideband_packet_mode &&
          quiet_cycle_count == 5'(QUIET_CYCLES) &&
        lt_state == LT_RESET && cycles_in_reset >= 24'(LATE_RESET_CYCLES) ||
        quiet_late_in_reset && lt_state != LT_TRAINERROR && !sideband_packet_mode;
    end
  end

  assert_logical_phy_quiet_late_in_reset: assert property (
      sideband_packet_mode && !packet_mode_q |-> quiet_late_in_reset
  );

  assert_logical_phy_link_shown_before_packet_mode: assert property (
      sideband_packet_mode && !packet_mode_q |->
        (plInbandPres || plPhyInRecenter) &&
          $past(plInbandPres || plPhyInRecenter)
  );

  // RDI is not up while the sideband is in RAW mode
  assert_logical_phy_rdi_down_in_raw_mode: assert property (
      !sideband_packet_mode |-> !rdi_up
  );

  cover_logical_phy_trainerror_from_sbinit: cover property (
      trainerror_from_sbinit
  );

  cover_logical_phy_trainerror_from_reset: cover property (
      trainerror_from_reset
  );

  // Link was up before, and RDI has been in a down state since its RESET
  logic rdi_was_up;
  always_ff @(posedge clk) begin
    if (rst) rdi_was_up <= 1'b0;
    else rdi_was_up <= rdi_was_up || rdi_up;
  end

  cover_logical_phy_second_packet_mode_entry: cover property (
      rdi_was_up && sideband_packet_mode && !packet_mode_q
  );

  logic [2:0] cycles_link_down;
  always_ff @(posedge clk) begin
    if (rst || !ltsm_link_down) cycles_link_down <= '0;
    else if (cycles_link_down != '1) begin
      cycles_link_down <= cycles_link_down + 1'b1;
    end
  end

  assert_logical_phy_inv_pres_drops_soon: assert property (
      ltsm_link_down && plInbandPres |-> cycles_link_down < 3'd5
  );

  assert_logical_phy_inv_reset_time_within_down_time: assert property (
      lt_state == LT_RESET && cycles_in_reset < 24'd5 |->
        24'(cycles_link_down) >= cycles_in_reset
  );

  assert_logical_phy_inv_long_reset_link_down: assert property (
      lt_state == LT_RESET && cycles_in_reset >= 24'd5 |->
          cycles_link_down >= 3'd5
  );

  assert_logical_phy_inv_quiet_count_max: assert property (
      quiet_cycle_count <= 5'(QUIET_CYCLES)
  );

  assert_logical_phy_inv_no_linkinit_after_reset: assert property (
      !sideband_packet_mode && lt_state != LT_RESET |->
          !linkinit_seen_since_down
  );

  assert_logical_phy_inv_quiet_count_follows_reset_time: assert property (
      lt_state == LT_RESET |-> 25'(quiet_cycle_count) + 25'd6 >=
        (cycles_in_reset > 24'd22 ? 25'd22 : 25'(cycles_in_reset))
  );

  assert_logical_phy_inv_quiet_seen_by_due: assert property (
      lt_state == LT_RESET && (reset_min_elapsed || cycles_in_reset > 24'd30) |->
          quiet_time_seen
  );

  assert_logical_phy_inv_reset_due_after_min: assert property (
      reset_min_elapsed |-> cycles_in_reset >= 24'd1024
  );

  assert_logical_phy_inv_quiet_seen_in_sbinit: assert property (
      lt_state == LT_SBINIT |-> quiet_time_seen
  );

  assert_logical_phy_inv_quiet_late_by_due: assert property (
      lt_state == LT_RESET && (reset_min_elapsed ||
          cycles_in_reset > 24'(LATE_RESET_CYCLES)) |->
        quiet_late_in_reset
  );

  assert_logical_phy_inv_quiet_late_kept: assert property (
      lt_state == LT_SBINIT |-> quiet_late_in_reset
  );

endmodule

bind LogicalPhyView logical_phy_fv u_fv (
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
  .tx_active(txc_mainbandActive), .tx_is_active(txc_isActive),
  .rx_active(rxc_mainbandActive), .rx_framing_error(rxc_validFramingError),
  .rc_retrain_request(rc_internal_retrain),
  .trn_job_taken(trainerStatus_jobTaken),
  .sbc_tx_hold(lp.logPhySidebandChannel.io_rdi_txHold),
  .sbc_clock_runs(lp.logPhySidebandChannel.io_link_out_fwClockD0),
  .lt_sb_word_starts(lp.ltsm.io_sbCtrlIo_txWordStarts),
  .lt_rx_clk_req(lp.ltsm.io_phyCtrlIo_rxClkFromTxQReq),
  .rx_clk_req_pin(phy_rxClkFromTxQReq),
  .rx_clk_ack_pin(lp.io_analog_phy_rxClkFromTxQAck),
  .pcr_clock_moves(lp.patternReaderCross.io_clockMoves),
  .reset_min(lp.ltsm.io_resetMin),
  .*);

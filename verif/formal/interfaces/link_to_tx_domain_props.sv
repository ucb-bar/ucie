// Models the rest of the PHY as seen by the TX domain over a whole Link cycle,
// from drivers off through training, LINKINIT and ACTIVE, and back through
// PHYRETRAIN. The LTSM, the RDI controller, the pattern writer host, the remote
// die and software each drive a part of it. Both domain checkers use it, so
// neither depends on a state that only the other covers.

module link_to_tx_domain_props
  import verif_cfg_pkg::*;
#(
  localparam int POSTAMBLE_UI_WIDTH = POSTAMBLE_WORDS_W + $clog2(SER_RATIO) + 1
) (
  input logic clk,
  input logic rst,
  input logic sep_build,
  input logic ctrl_mainbandActive,
  input logic ctrl_isActive,
  input logic ctrl_inLinkInit,
  input logic ctrl_inPatternState,
  input logic ctrl_clockModeTraining,
  input logic ctrl_stallDrain,
  input logic ctrl_continuous,
  input logic ctrl_quarterRate,
  input logic [POSTAMBLE_WORDS_W-1:0] ctrl_postambleWords,
  input logic [2:0] ctrl_localTxFunctionalLanes,
  input logic ctrl_negotiatedBy8,
  input logic ctrl_laneReversal,
  input logic [N_LANES-1:0] ctrl_stuckAtLaneMask,
  input logic ctrl_scramblerResetLfsr,
  input logic ctrl_rxClkCalSendFwClkPattern,
  input logic ctrl_rxClkCalSendTrkPattern,
  input logic pattern_cross_armToggle,
  input logic pattern_cross_completeToggle,
  input logic pattern_cross_completeAckToggle,
  input logic pattern_cross_stop,
  input logic pattern_cross_stopped,
  input logic [1:0] pattern_cross_reqBits_patternType,
  input logic pattern_cross_reqBits_mode_burstMode,
  input logic [15:0] pattern_cross_reqBits_mode_burstCount,
  input logic [15:0] pattern_cross_reqBits_mode_idleCount,
  input logic [15:0] pattern_cross_reqBits_mode_iterationCount,

  // PHY accepts a word, and the word has Valid in it
  input logic tx_ready,
  input logic has_valid,

  // LTSM state, left unconnected so the formal tool explores every legal
  // path
  input logic [2:0] ltsm_state,

  // Out of reset for one cycle, so a change can be detected
  output logic out_of_reset,
  output logic burst_armed,
  output logic burst_completed,
  output logic burst_open,

  // Drivers are off. training_abandoned covers this case and an abandoned
  // training.
  output logic drivers_off,
  output logic training_abandoned,
  output logic rules_suspended,

  // Each level has had time to cross into this domain
  output logic levels_settled,
  output logic mode_settled,
  output logic rate_settled,
  output logic map_settled,
  output logic postamble_settled,

  // RDI data may and must reach the pins
  output logic may_be_active,
  output logic must_be_active,

  // Scrambler was reset and only data has advanced it since
  output logic scrambler_seeded,

  // Longest postamble that the last word with Valid can still require, in UI, 0
  // once it has been sent
  output logic [POSTAMBLE_UI_WIDTH-1:0] max_postamble_pending_ui
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Cycles for a level to cross through its Sync3, including skew
  localparam int SYNC_LATENCY_CYCLES = 4;
  localparam logic [2:0] STATE_DRIVERS_OFF = 3'd0, STATE_EARLY_TRAINING = 3'd1,
      STATE_LATE_TRAINING = 3'd2,
                         STATE_LINKINIT = 3'd3, STATE_ACTIVE = 3'd4,
                         STATE_RETRAIN = 3'd5;

  always_ff @(posedge clk or posedge rst) begin
    if (rst) out_of_reset <= 1'b0;
    else out_of_reset <= 1'b1;
  end

  /////////////////
  // LTSM states //
  /////////////////
  // EARLY covers MBINIT, MBTRAIN up to RXCLKCAL, and REPAIR. LATE covers
  // MBTRAIN from VALTRAINCENTER to LINKSPEED, whose bursts use the software
  // postamble. OFF covers RESET, SBINIT and TRAINERROR, where the drivers are
  // off.
  logic [2:0] ltsm_state_q, cycles_in_state, cycles_in_state_q;
  logic state_changed, in_training;
  assign state_changed = out_of_reset && ltsm_state != ltsm_state_q;
  assign cycles_in_state = state_changed ? 3'd0 : cycles_in_state_q;
  assign in_training = ltsm_state inside {STATE_EARLY_TRAINING,
      STATE_LATE_TRAINING};
  assign drivers_off = ltsm_state == STATE_DRIVERS_OFF;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {ltsm_state_q, cycles_in_state_q} <= {STATE_DRIVERS_OFF, 3'd7};
    end else begin
      {ltsm_state_q, cycles_in_state_q} <= {ltsm_state,
          cycles_in_state == '1 ? 3'd7 : cycles_in_state + 3'd1};
    end
  end

  // Single LTSM state determines all of these, and Active also requires RDI
  // Active (logical_phy `assert_logical_phy_tx_domain_controls`,
  // `assert_logical_phy_tx_active_only_in_active`)
  assume_link_to_tx_domain_levels_follow_ltsm_state: assume property (
      ltsm_state <= STATE_RETRAIN && ctrl_inPatternState == in_training &&
      ctrl_clockModeTraining == (ltsm_state == STATE_LATE_TRAINING) &&
      ctrl_inLinkInit == (ltsm_state == STATE_LINKINIT) &&
      ctrl_isActive == (ltsm_state == STATE_ACTIVE) &&
      (!ctrl_mainbandActive || ltsm_state == STATE_ACTIVE)
  );

  assume_link_to_tx_domain_inputs_low_in_reset: assume property (
      !out_of_reset |-> drivers_off && !ctrl_continuous && !ctrl_quarterRate &&
        !ctrl_rxClkCalSendFwClkPattern && !ctrl_rxClkCalSendTrkPattern
  );

  // link_training_sm `assert_link_training_only_legal_state_arcs` and
  // `assert_link_training_handover_code_is_linkspeed`. The remote die may
  // request a retrain as ACTIVE starts, and a slow txDivClk can miss so short
  // an ACTIVE, so PHYRETRAIN may also appear right after LINKINIT.
  function automatic logic is_legal_arc(
      logic [2:0] from_state, logic [2:0] to_state);
    case (from_state)
      STATE_DRIVERS_OFF: return to_state == STATE_EARLY_TRAINING;
      STATE_EARLY_TRAINING: begin
        return to_state inside {STATE_LATE_TRAINING,
            STATE_DRIVERS_OFF};
      end
      STATE_LATE_TRAINING: begin
        return to_state inside {STATE_EARLY_TRAINING,
            STATE_LINKINIT, STATE_RETRAIN, STATE_DRIVERS_OFF};
      end
      STATE_LINKINIT: begin
        return to_state inside {STATE_ACTIVE, STATE_RETRAIN,
            STATE_DRIVERS_OFF};
      end
      STATE_ACTIVE: return to_state inside {STATE_RETRAIN, STATE_DRIVERS_OFF};
      default: return to_state inside {STATE_EARLY_TRAINING, STATE_DRIVERS_OFF};
    endcase
  endfunction

  assume_link_to_tx_domain_ltsm_state_arcs: assume property (
      state_changed |-> is_legal_arc(ltsm_state_q, ltsm_state)
  );

  // State follows another only after an exchange with the remote die, which
  // takes far longer than the crossing. An abandoned training, or an error in
  // ACTIVE, can go immediately to a state with the drivers off. ACTIVE may be
  // left for PHYRETRAIN at any time after entry.
  assume_link_to_tx_domain_ltsm_states_last: assume property (
      state_changed |->
          cycles_in_state_q == '1 || ltsm_state == STATE_DRIVERS_OFF ||
          ltsm_state_q == STATE_ACTIVE
  );

  // PHY accepts words continuously, so several are sent in each of those
  // states
  logic [2:0] words_sent_in_state;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) words_sent_in_state <= '0;
    else if (state_changed) words_sent_in_state <= 3'(tx_ready);
    else if (tx_ready && words_sent_in_state != '1) begin
      words_sent_in_state <= words_sent_in_state + 3'd1;
    end
  end

  assume_link_to_tx_domain_words_sent_in_each_state: assume property (
      state_changed |->
          words_sent_in_state == '1 || ltsm_state == STATE_DRIVERS_OFF ||
        ltsm_state_q inside {STATE_ACTIVE, STATE_DRIVERS_OFF}
  );

  // RDI has left Active before PHYRETRAIN (link_training_sm
  // `assert_link_training_phyretrain_entry_conditions`)
  assume_link_to_tx_domain_rdi_leaves_active_before_retrain: assume property (
      state_changed && ltsm_state == STATE_RETRAIN |->
          !$past(ctrl_mainbandActive)
  );

  // RDI controller drains the Adapter only in LinkError (rdi_controller
  // `assert_rdi_ctrl_drain_only_in_linkerror_stall`)
  assume_link_to_tx_domain_drain_outside_active: assume property (
      ctrl_stallDrain |-> !ctrl_mainbandActive
  );

  logic [2:0] cycles_since_active_change;
  logic mainband_active_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {mainband_active_q, cycles_since_active_change} <= '0;
    end else begin
      mainband_active_q <= ctrl_mainbandActive;
      cycles_since_active_change <= ctrl_mainbandActive != mainband_active_q ?
          3'd0 :
                                    cycles_since_active_change == '1 ?
                                        '1 : cycles_since_active_change + 3'd1;
    end
  end
  wire active_settled = !sep_build ||
    ctrl_mainbandActive == mainband_active_q &&
        cycles_since_active_change >= 3'(SYNC_LATENCY_CYCLES);
  assign may_be_active = ctrl_mainbandActive || !active_settled;
  assign must_be_active = ctrl_mainbandActive && active_settled;

  /////////////////////////
  // Pattern writer host //
  /////////////////////////
  // A burst is open from the host arm until the domain completes or stops it.
  // Complete is a toggle on the separate clock build and a pulse on the single
  // clock build, where the crossing is bypassed and the ack is unused.
  logic complete_acked, pattern_seen, valid_pattern_seen;
  assign burst_armed = out_of_reset && $changed(pattern_cross_armToggle);
  assign burst_completed = sep_build ? out_of_reset &&
      $changed(pattern_cross_completeToggle)
                          : pattern_cross_completeToggle;
  assign complete_acked = !sep_build ||
    pattern_cross_completeAckToggle == pattern_cross_completeToggle;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) burst_open <= 1'b0;
    else if (burst_armed) burst_open <= 1'b1;
    else if (burst_completed || pattern_cross_stopped) burst_open <= 1'b0;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {pattern_seen, valid_pattern_seen} <= '0;
    else if (burst_armed) begin
      pattern_seen <= 1'b1;
      valid_pattern_seen <= valid_pattern_seen ||
          pattern_cross_reqBits_patternType != 2'd0;
    end else if (pattern_cross_stopped) begin
      {pattern_seen,
          valid_pattern_seen} <= '0;
    end
  end

  // Toggles of the host are low out of reset
  assume_link_to_tx_domain_toggles_low_in_reset: assume property (
      !out_of_reset |->
          !pattern_cross_armToggle && !pattern_cross_completeAckToggle &&
        !pattern_cross_stop
  );

  // Host arms again only after the last burst has completed and been
  // acknowledged, or after its stop has finished, and it acknowledges only a
  // new complete (pattern_writer_cross
  // `assert_pattern_writer_cross_arm_only_when_idle`,
  // `assert_pattern_writer_cross_ack_only_for_new_complete`)
  assume_link_to_tx_domain_arm_only_when_writer_idle: assume property (
      burst_armed |-> !burst_open && complete_acked &&
        $past(!pattern_cross_stop && !pattern_cross_stopped)
  );

  // This applies only to the separate clock build, so it has no antecedent that
  // the other build would leave unreached
  assume_link_to_tx_domain_ack_follows_complete: assume property (
      !(sep_build && out_of_reset && $changed(pattern_cross_completeAckToggle)) ||
        $past(pattern_cross_completeAckToggle != pattern_cross_completeToggle)
  );

  // Type and length are set at the arm and are stable until the next arm
  // (pattern_writer_cross
  // `assert_pattern_writer_cross_mode_stable_between_arms`)
  assume_link_to_tx_domain_pattern_settings_stable: assume property (
      out_of_reset && !burst_armed |-> $stable({pattern_cross_reqBits_patternType,
        pattern_cross_reqBits_mode_burstMode,
        pattern_cross_reqBits_mode_burstCount,
        pattern_cross_reqBits_mode_idleCount,
        pattern_cross_reqBits_mode_iterationCount})
  );

  // Stop is held until it is answered (pattern_writer_cross
  // `assert_pattern_writer_cross_stop_rises_after_stopped_low`,
  // `assert_pattern_writer_cross_stop_falls_after_stopped`) and occurs only in
  // RESET, which lasts until the handshake ends (logical_phy
  // `assert_logical_phy_pattern_stop_only_with_drivers_off`)
  assume_link_to_tx_domain_stop_rises_after_last_answer: assume property (
      out_of_reset && $rose(pattern_cross_stop) |->
          $past(!pattern_cross_stopped)
  );

  assume_link_to_tx_domain_stop_held_until_answered: assume property (
      out_of_reset && $fell(pattern_cross_stop) |-> $past(pattern_cross_stopped)
  );

  assume_link_to_tx_domain_stop_only_with_drivers_off: assume property (
      pattern_cross_stop || pattern_cross_stopped |->
        drivers_off && !ctrl_continuous
  );

  // Bursts run only in training, and every state except TRAINERROR and RESET
  // waits for the last one to end (link_training_sm
  // `assert_link_training_no_writer_burst_after_mbtrain`,
  // `assert_link_training_no_writer_run_open_in_retrain`,
  // `assert_link_training_burst_ends_before_state_change`)
  assume_link_to_tx_domain_no_burst_outside_training: assume property (
      ltsm_state inside {STATE_LINKINIT, STATE_ACTIVE, STATE_RETRAIN} |->
          !burst_open && complete_acked
  );

  // MBINIT.REPAIRVAL sends a pattern with Valid in every training, so one has
  // been sent by MBTRAIN (link_training_sm
  // `assert_link_training_pattern_sent_before_mbtrain`). Only MBTRAIN and the
  // later states use a free-running clock.
  assume_link_to_tx_domain_valid_sent_before_late_training: assume property (
      ltsm_state inside {STATE_LATE_TRAINING, STATE_LINKINIT, STATE_ACTIVE,
          STATE_RETRAIN} || ctrl_continuous ||
        ctrl_rxClkCalSendFwClkPattern && !drivers_off |-> valid_pattern_seen
  );

  // Clock repair, the only pattern without Valid, runs before any other pattern
  // in a training (link_training_sm
  // `assert_link_training_clock_repair_before_valid_pattern`)
  logic valid_seen;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) valid_seen <= 1'b0;
    else if (drivers_off) valid_seen <= 1'b0;
    else if (tx_ready && has_valid) valid_seen <= 1'b1;
  end

  assume_link_to_tx_domain_clock_repair_before_valid_patterns: assume property (
      (burst_open || burst_armed) && pattern_cross_reqBits_patternType == 2'd0 |->
        !valid_seen
  );

  /////////////////////////////////////
  // Remote RXCLKCAL clock and Track //
  /////////////////////////////////////
  // Clock and Track start and stop together (link_training_sm
  // `assert_link_training_cal_clock_and_track_together`) and run only in
  // MBTRAIN, or stay on after abandoned training
  // (`assert_link_training_rx_cal_clock_only_in_mbtrain`). The remote die ends
  // them with a req that answers the local start resp, so they last at least
  // one exchange. They may change in the same cycle as the state. Only after
  // abandoned training do they extend beyond RXCLKCAL or overlap an open burst
  // (mbtrain `assert_mbtrain_to_ltsm_cal_clock_only_in_rxclkcal`).
  logic cal_active, cal_active_q, cal_changed;
  logic [2:0] cycles_since_cal_change;
  assign cal_active = ctrl_rxClkCalSendFwClkPattern;
  assign cal_changed = out_of_reset && cal_active != cal_active_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {cal_active_q, cycles_since_cal_change} <= {1'b0, 3'd7};
    end else begin
      cal_active_q <= cal_active;
      cycles_since_cal_change <= cal_changed ?
          3'd0 : cycles_since_cal_change == '1 ?
          '1 : cycles_since_cal_change + 3'd1;
    end
  end

  assume_link_to_tx_domain_cal_clock_and_track_together: assume property (
      cal_active == ctrl_rxClkCalSendTrkPattern
  );

  assume_link_to_tx_domain_cal_only_in_training: assume property (
      cal_active |-> in_training || drivers_off
  );

  assume_link_to_tx_domain_cal_changes_spaced: assume property (
      cal_changed |-> cycles_since_cal_change == '1 || drivers_off
  );

  // Levels that select what drives the pins have crossed
  assign levels_settled = !sep_build ||
    !state_changed && !cal_changed &&
        cycles_in_state_q >= 3'(SYNC_LATENCY_CYCLES) &&
        cycles_since_cal_change >= 3'(SYNC_LATENCY_CYCLES);

  ////////////////
  // Clock mode //
  ////////////////
  // Free running starts with the remote die's RXCLKCAL start req, shortly after
  // the calibration clock, and stops once the free-running states have been
  // left with no burst open (logical_phy
  // `assert_logical_phy_continuous_clock_mode`, link_training_sm
  // `assert_link_training_free_clock_states_contiguous`,
  // `assert_link_training_no_burst_across_clock_mode_change`). In ACTIVE a
  // recalibration turns it on and off at any time. The remote done req answers
  // the local start resp, and the next calibration follows the TXSELFCAL
  // exchange, so each setting lasts many words. An abandoned training may
  // continue in MBTRAIN without keeping any of this. It ends in TRAINERROR
  // (link_training_sm `assert_link_training_given_up_leads_to_train_error`), so
  // the pin rules are suspended until the drivers are off and apply again in
  // the next training.
  logic continuous_q, training_abandoned_q, illegal_mode_change;
  logic [2:0] cycles_since_mode_change, words_since_mode_change;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {continuous_q, cycles_since_mode_change} <= '0;
    end else begin
      continuous_q <= ctrl_continuous;
      cycles_since_mode_change <= ctrl_continuous != continuous_q ? '0 :
                                  cycles_since_mode_change == '1 ?
                                      '1 : cycles_since_mode_change + 3'd1;
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) words_since_mode_change <= '0;
    else if ($changed(ctrl_continuous)) words_since_mode_change <= '0;
    else if (tx_ready && words_since_mode_change != '1) begin
      words_since_mode_change <= words_since_mode_change + 3'd1;
    end
  end
  assign mode_settled = !sep_build ||
    ctrl_continuous == continuous_q &&
        cycles_since_mode_change >= 3'(SYNC_LATENCY_CYCLES);
  assign illegal_mode_change = out_of_reset && (
    $rose(ctrl_continuous) && ltsm_state != STATE_ACTIVE &&
        !(cal_active && $past(cal_active)) ||
    $fell(ctrl_continuous) &&
        !(ltsm_state inside {STATE_ACTIVE, STATE_RETRAIN}) &&
      (words_since_mode_change != '1 || cal_active || burst_open ||
          burst_armed) ||
    $fell(cal_active) && ctrl_continuous && words_since_mode_change != '1 ||
    $rose(cal_active) && (ctrl_continuous || continuous_q ||
        sep_build && cycles_since_mode_change != '1) ||
    cal_active && (burst_open ||
        ltsm_state == STATE_LATE_TRAINING && !state_changed));
  assign training_abandoned = training_abandoned_q || illegal_mode_change;
  assign rules_suspended = drivers_off || training_abandoned;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) training_abandoned_q <= 1'b0;
    else training_abandoned_q <= training_abandoned && !drivers_off;
  end

  assume_link_to_tx_domain_abandoned_training_ends: assume property (
      training_abandoned |-> in_training || drivers_off
  );

  // Mode holds through LINKINIT, and both it and a recalibration end within
  // two cycles after ACTIVE ends (logical_phy
  // `assert_logical_phy_free_clock_stops_after_state`,
  // `assert_logical_phy_continuous_clock_mode`)
  assume_link_to_tx_domain_clock_mode_stable_in_linkinit: assume property (
      ltsm_state == STATE_LINKINIT && ltsm_state_q == STATE_LINKINIT |->
          $stable(ctrl_continuous)
  );

  assume_link_to_tx_domain_clock_mode_ends_in_retrain: assume property (
      ltsm_state == STATE_RETRAIN && cycles_in_state > 3'd2 |-> !ctrl_continuous
  );

  ///////////////////////////////////////////////////
  // Rate, postamble, lane map and scrambler reset //
  ///////////////////////////////////////////////////
  // Software may write the postamble at any time. While a write crosses, the
  // postamble can be as long as the maximum.
  localparam int HALF_RATE_POSTAMBLE_UI = 16, QUARTER_RATE_POSTAMBLE_UI = 32;
  localparam logic [POSTAMBLE_UI_WIDTH-1:0] MAX_POSTAMBLE_UI =
    POSTAMBLE_UI_WIDTH'((2 ** POSTAMBLE_WORDS_W - 1) * SER_RATIO);
  logic [POSTAMBLE_WORDS_W-1:0] postamble_words_q;
  logic [2:0] cycles_since_postamble_change;
  logic [POSTAMBLE_UI_WIDTH-1:0] spec_postamble_ui, programmed_postamble_ui,
      longest_postamble_ui;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {postamble_words_q, cycles_since_postamble_change} <= '0;
    end else begin
      postamble_words_q <= ctrl_postambleWords;
      cycles_since_postamble_change <= ctrl_postambleWords !=
          postamble_words_q ? '0 :
                                       cycles_since_postamble_change == '1 ?
                                           '1 : cycles_since_postamble_change +
                                           3'd1;
    end
  end
  assign postamble_settled = !sep_build ||
    ctrl_postambleWords == postamble_words_q &&
        cycles_since_postamble_change >= 3'(SYNC_LATENCY_CYCLES);
  assign spec_postamble_ui = POSTAMBLE_UI_WIDTH'(ctrl_quarterRate ?
      QUARTER_RATE_POSTAMBLE_UI : HALF_RATE_POSTAMBLE_UI);
  assign programmed_postamble_ui =
      POSTAMBLE_UI_WIDTH'(ctrl_postambleWords) * POSTAMBLE_UI_WIDTH'(SER_RATIO);
  assign longest_postamble_ui = !postamble_settled ? MAX_POSTAMBLE_UI :
                                programmed_postamble_ui > spec_postamble_ui ?
                                    programmed_postamble_ui : spec_postamble_ui;
  always_ff @(posedge clk or posedge rst) begin
    if (rst || drivers_off) max_postamble_pending_ui <= '0;
    else if (tx_ready && may_be_active) begin
      max_postamble_pending_ui <= MAX_POSTAMBLE_UI;
    end else if (tx_ready && has_valid) begin
      max_postamble_pending_ui <= longest_postamble_ui;
    end else if (tx_ready) begin
      max_postamble_pending_ui <=
          max_postamble_pending_ui > POSTAMBLE_UI_WIDTH'(SER_RATIO) ?
          max_postamble_pending_ui - POSTAMBLE_UI_WIDTH'(SER_RATIO)
                                              : '0;
    end
  end

  // LTSM changes the rate in SPEEDIDLE (link_training_sm
  // `assert_link_training_quarter_change_while_writer_idle`), well after the
  // last burst or the last ACTIVE word, its postamble and any free-running
  // clock. RESET returns the rate to the slowest even if an abandoned training
  // left something open.
  logic [2:0] cycles_since_rate_change;
  logic rate_changed, clock_idle;
  assign rate_changed = out_of_reset && $changed(ctrl_quarterRate);
  assign clock_idle = !burst_open && max_postamble_pending_ui == '0 &&
      !(tx_ready && has_valid) &&
                      !cal_active;
  assign rate_settled = !sep_build ||
      !rate_changed && cycles_since_rate_change >= 3'(SYNC_LATENCY_CYCLES);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      cycles_since_rate_change <= '1;
    end else begin
      cycles_since_rate_change <= rate_changed ?
          '0 : cycles_since_rate_change == '1 ?
          '1 : cycles_since_rate_change + 3'd1;
    end
  end

  assume_link_to_tx_domain_rate_changes_only_when_idle: assume property (
      rate_changed |->
          !ctrl_continuous && (drivers_off ||
          clock_idle && ltsm_state == STATE_EARLY_TRAINING)
  );

  // Rate has settled well before the calibration or the next state starts
  assume_link_to_tx_domain_rate_settled_before_state_change: assume property (
      cal_changed && cal_active || state_changed && !drivers_off |->
        cycles_since_rate_change == '1 && !rate_changed
  );

  // Lane map and the stuck-at lanes are stable in LINKINIT and ACTIVE
  // (link_training_sm `assert_link_training_training_results_held_on_up_link`,
  // `assert_link_training_no_width_write_on_up_link`), and the map is also
  // stable in PHYRETRAIN (`assert_link_training_lane_maps_held_in_retrain`). In
  // other states they are free, because training sends on every lane at any
  // width. In LINKINIT and ACTIVE the map is a legal code
  // (`assert_link_training_up_link_lane_codes_legal`, and logical_phy
  // `assert_logical_phy_tx_domain_controls` for 011b on x8).
  logic [N_LANES+4:0] lane_map, lane_map_q;
  logic [2:0] cycles_since_map_change;
  assign lane_map = {ctrl_localTxFunctionalLanes, ctrl_negotiatedBy8,
                     ctrl_laneReversal, ctrl_stuckAtLaneMask};
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {lane_map_q, cycles_since_map_change} <= '0;
    end else begin
      lane_map_q <= lane_map;
      cycles_since_map_change <= lane_map != lane_map_q ?
          '0 : cycles_since_map_change == '1 ?
          '1 : cycles_since_map_change + 3'd1;
    end
  end
  assign map_settled = !sep_build ||
      lane_map == lane_map_q &&
      cycles_since_map_change >= 3'(SYNC_LATENCY_CYCLES);

  assume_link_to_tx_domain_lane_map_stable_while_link_up: assume property (
      ltsm_state inside {STATE_LINKINIT, STATE_ACTIVE} &&
          ltsm_state_q inside {STATE_LINKINIT, STATE_ACTIVE} |->
        $stable(lane_map)
  );

  assume_link_to_tx_domain_lane_map_stable_in_retrain: assume property (
      ltsm_state == STATE_RETRAIN &&
          ltsm_state_q inside {STATE_ACTIVE, STATE_RETRAIN} |->
        $stable(lane_map[N_LANES+4:N_LANES])
  );

  assume_link_to_tx_domain_lane_map_code_defined: assume property (
      ltsm_state inside {STATE_LINKINIT, STATE_ACTIVE} |->
        ctrl_stuckAtLaneMask == '0 &&
        (ctrl_negotiatedBy8 ?
          ctrl_localTxFunctionalLanes inside {3'b001, 3'b100, 3'b101} :
          ctrl_localTxFunctionalLanes inside {3'b001, 3'b010, 3'b011})
  );

  // The LTSM resets the scrambler only on entry to LINKINIT (link_training_sm
  // `assert_link_training_scrambler_reset_on_linkinit_entry`), and the reset
  // arrives a few cycles later (scrambler_reset_crossing
  // `assert_scrambler_reset_delivered_in_time`), long before the RDI exchange
  // makes the Link active. No burst is open by then.
  always_ff @(posedge clk or posedge rst) begin
    if (rst) scrambler_seeded <= 1'b0;
    else if (ctrl_scramblerResetLfsr) scrambler_seeded <= 1'b1;
    else if (burst_armed ||
        ltsm_state inside {STATE_DRIVERS_OFF, STATE_RETRAIN}) begin
      scrambler_seeded <= 1'b0;
    end
  end

  assume_link_to_tx_domain_scrambler_reset_before_linkinit: assume property (
      ctrl_scramblerResetLfsr |->
        !burst_open && !burst_armed &&
            ltsm_state inside {STATE_LATE_TRAINING, STATE_LINKINIT}
  );

  assume_link_to_tx_domain_scrambler_reset_before_active: assume property (
      state_changed && ltsm_state == STATE_ACTIVE |-> scrambler_seeded
  );

  //////////////////////////////
  // Durations of real states //
  //////////////////////////////
  // RESET lasts 4 ms. By then all of this has settled and the writer has been
  // stopped after the last burst, whether or not the burst was cut
  // (pattern_writer_cross `assert_pattern_writer_cross_idle_once_stop_done`,
  // logical_phy `assert_logical_phy_pattern_stop_only_with_drivers_off`)
  assume_link_to_tx_domain_drivers_off_until_settled: assume property (
      state_changed && ltsm_state_q == STATE_DRIVERS_OFF |->
        cycles_in_state_q == '1 && cycles_since_cal_change == '1 &&
            cycles_since_rate_change == '1 && !rate_changed &&
        !cal_active && !cal_changed && !pattern_seen && !pattern_cross_stop &&
        !pattern_cross_stopped && !burst_open && complete_acked &&
            !continuous_q &&
        !ctrl_continuous && cycles_since_mode_change == '1
  );

  // No test runs in RXCLKCAL, and every other state starts with an exchange, so
  // a burst is armed well after its levels and rate change
  assume_link_to_tx_domain_arm_after_levels_settled: assume property (
      burst_armed |->
          in_training && !state_changed && cycles_in_state_q == '1 &&
          !cal_active &&
        !cal_changed && cycles_since_cal_change == '1 &&
            cycles_since_rate_change == '1 && !rate_changed
  );

  // Serializer keeps accepting words
  assume_link_to_tx_domain_serializer_ready_eventually: assume property (
      s_eventually tx_ready
  );

  ////////////
  // Covers //
  ////////////
  // A second ACTIVE after a retrain, once at a new rate and once on a new lane
  // map, and one after the Link went down
  logic was_active, retrain_seen, drivers_off_seen, rate_differs,
      lane_map_differs;
  logic [N_LANES+4:0] last_active_lane_map;
  logic last_active_rate;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {was_active, retrain_seen, drivers_off_seen} <= '0;
      {last_active_lane_map, last_active_rate} <= '0;
    end else if (must_be_active) begin
      was_active <= 1'b1;
      {last_active_lane_map, last_active_rate} <= {lane_map, ctrl_quarterRate};
      {retrain_seen, drivers_off_seen} <= '0;
    end else if (was_active) begin
      if (ltsm_state == STATE_RETRAIN) retrain_seen <= 1'b1;
      if (drivers_off) drivers_off_seen <= 1'b1;
    end
  end
  assign rate_differs = last_active_rate != ctrl_quarterRate;
  assign lane_map_differs = last_active_lane_map != lane_map;

  cover_link_to_tx_domain_active_again_at_new_rate: cover property (
      must_be_active && was_active && retrain_seen && !drivers_off_seen &&
          rate_differs
  );

  cover_link_to_tx_domain_active_again_with_new_lane_map: cover property (
      must_be_active && was_active && retrain_seen && !drivers_off_seen &&
          lane_map_differs
  );

  cover_link_to_tx_domain_active_again_after_drivers_off: cover property (
      must_be_active && was_active && drivers_off_seen
  );

  cover_link_to_tx_domain_training_abandoned: cover property (
      training_abandoned_q && !drivers_off
  );

endmodule

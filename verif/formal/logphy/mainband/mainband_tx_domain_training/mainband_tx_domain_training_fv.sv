// Checks the lanes of the TX clock domain over a whole Link cycle. In training
// only the pattern writer may drive Data and Valid, and MBTRAIN.RXCLKCAL sends
// the forwarded clock and Track. The clock, its postamble and its park level
// are checked in every state, through ACTIVE and into the next training.
// mainband_tx_domain checks the data in ACTIVE.

module mainband_tx_domain_training_fv
  import verif_cfg_pkg::*;
  import spec_lfsr_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic ctrl_mainbandActive,
  input logic ctrl_isActive,
  input logic ctrl_continuous,
  input logic ctrl_quarterRate,
  input logic [POSTAMBLE_WORDS_W-1:0] ctrl_postambleWords,
  input logic ctrl_clockModeTraining,
  input logic [2:0] ctrl_localTxFunctionalLanes,
  input logic ctrl_negotiatedBy8,
  input logic ctrl_laneReversal,
  input logic [N_LANES-1:0] ctrl_stuckAtLaneMask,
  input logic ctrl_scramblerResetLfsr,
  input logic ctrl_rxClkCalSendFwClkPattern,
  input logic ctrl_rxClkCalSendTrkPattern,
  input logic ctrl_inLinkInit,
  input logic ctrl_stallDrain,
  input logic sep_build,
  input logic ctrl_inPatternState,
  input logic tx_ready,
  input logic tx_valid,
  input logic [N_LANES*SER_RATIO-1:0] tx_data,
  input logic [SER_RATIO-1:0] tx_vld,
  input logic [SER_RATIO-1:0] tx_clkp,
  input logic [SER_RATIO-1:0] tx_clkn,
  input logic [SER_RATIO-1:0] tx_trk,
  input logic pattern_cross_armToggle,
  input logic pattern_cross_completeToggle,
  input logic pattern_cross_completeAckToggle,
  input logic pattern_cross_sending,
  input logic pattern_word_out,
  input logic pattern_cross_stop,
  input logic pattern_cross_stopped,
  input logic [1:0] pattern_cross_reqBits_patternType,
  input logic pattern_cross_reqBits_mode_burstMode,
  input logic [15:0] pattern_cross_reqBits_mode_burstCount,
  input logic [15:0] pattern_cross_reqBits_mode_idleCount,
  input logic [15:0] pattern_cross_reqBits_mode_iterationCount,
  input logic pattern_valid,
  input logic pattern_ready,
  input logic [SER_RATIO-1:0] pattern_vld,
  input logic [SER_RATIO-1:0] pattern_trk,
  input logic lp_valid,
  input logic lp_irdy,
  input logic [N_BYTES*8-1:0] lp_data,
  input logic pl_trdy,
  input logic word_clear,
  input logic word_active,
  input logic word_offer,
  input logic word_valid,
  input logic word_ready,
  input logic word_park,
  input logic [N_LANES*SER_RATIO-1:0] word_lfsr,
  input logic scr_step,
  input logic [$clog2(SER_RATIO/8+1)-1:0] scr_groups,

  // LTSM state and RDI Active, left unconnected so the formal tool may take
  // any path
  input logic [2:0] ltsm_state,
  input logic rdi_active,

  // Enables of the data drivers at the PHY's pins, also left unconnected
  input logic drivers_on
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Free-running forwarded clock within one word. At half rate clk_p toggles
  // every UI and clk_n is its complement. At quarter rate clk_p toggles every 2
  // UI and clk_n, the other phase, lags it by one UI.
  function automatic logic is_clock_running(
      logic [SER_RATIO-1:0] clkp_word, logic [SER_RATIO-1:0] clkn_word,
      logic is_quarter_rate);
    for (int i = 1; i < SER_RATIO; i++) begin
      if (is_quarter_rate ? (i >= 2 && clkp_word[i] == clkp_word[i-2]) ||
          clkn_word[i] != clkp_word[i-1]
                  : clkp_word[i] == clkp_word[i-1] ||
                      clkn_word[i] == clkp_word[i]) begin
        return 1'b0;
      end
    end
    return is_quarter_rate || clkn_word[0] != clkp_word[0];
  endfunction

  logic tx_word_accepted, pattern_word_accepted, rx_clock_cal_requested;
  assign tx_word_accepted = tx_valid && tx_ready;
  assign pattern_word_accepted = pattern_valid && pattern_ready;
  assign rx_clock_cal_requested = ctrl_rxClkCalSendFwClkPattern &&
                                  ctrl_rxClkCalSendTrkPattern;

  // Cycles for a level to cross through its Sync3, including skew
  localparam int SYNC_LATENCY_CYCLES = 4;
  localparam int HALF_RATE_POSTAMBLE_UI = 16, QUARTER_RATE_POSTAMBLE_UI = 32;
  localparam int POSTAMBLE_UI_WIDTH = POSTAMBLE_WORDS_W + $clog2(SER_RATIO) + 1;

  // Spec postamble and the postamble that software set
  logic [POSTAMBLE_UI_WIDTH-1:0] spec_postamble_ui, programmed_postamble_ui;
  assign spec_postamble_ui = POSTAMBLE_UI_WIDTH'(ctrl_quarterRate ?
      QUARTER_RATE_POSTAMBLE_UI : HALF_RATE_POSTAMBLE_UI);
  assign programmed_postamble_ui = ctrl_postambleWords == '0 ?
      spec_postamble_ui :
                                   POSTAMBLE_UI_WIDTH'(
                                       ctrl_postambleWords) *
                                       POSTAMBLE_UI_WIDTH'(SER_RATIO);

  /////////////////
  // Assumptions //
  /////////////////
  // The link environment drives every legal sequence of link states and their
  // signals
  logic out_of_reset, burst_armed, burst_completed, burst_open, drivers_off,
      training_abandoned, rules_suspended, levels_settled;
  logic mode_settled, rate_settled, map_settled, postamble_settled,
      may_be_active;
  logic must_be_active, scrambler_seeded;
  logic [POSTAMBLE_UI_WIDTH-1:0] max_postamble_pending_ui;

  // Last word of a burst that ends inside a word may have no Valid, but its
  // postamble is still required
  link_to_tx_domain_props u_link (
    .clk, .rst, .sep_build, .ctrl_mainbandActive, .ctrl_isActive,
    .ctrl_inLinkInit, .ctrl_inPatternState, .ctrl_clockModeTraining,
    .ctrl_stallDrain, .ctrl_continuous, .ctrl_quarterRate,
    .ctrl_postambleWords, .ctrl_localTxFunctionalLanes, .ctrl_negotiatedBy8,
    .ctrl_laneReversal, .ctrl_stuckAtLaneMask, .ctrl_scramblerResetLfsr,
    .ctrl_rxClkCalSendFwClkPattern, .ctrl_rxClkCalSendTrkPattern,
    .pattern_cross_armToggle, .pattern_cross_completeToggle,
    .pattern_cross_completeAckToggle, .pattern_cross_stop,
    .pattern_cross_stopped, .pattern_cross_reqBits_patternType,
    .pattern_cross_reqBits_mode_burstMode,
    .pattern_cross_reqBits_mode_burstCount,
    .pattern_cross_reqBits_mode_idleCount,
    .pattern_cross_reqBits_mode_iterationCount, .tx_ready, .ltsm_state,
    .out_of_reset, .burst_armed, .burst_completed, .burst_open, .drivers_off,
    .training_abandoned, .rules_suspended, .levels_settled, .mode_settled,
    .rate_settled, .map_settled, .postamble_settled, .may_be_active,
    .must_be_active, .scrambler_seeded, .max_postamble_pending_ui,
    .has_valid(tx_valid && (tx_vld != '0 ||
        pattern_valid && pattern_cross_reqBits_patternType != 2'd0)));

  // Adapter holds an offer until it is accepted or RDI leaves Active, which
  // the Adapter target proves. The domain copy of Active shows the change one
  // crossing later, but no sooner.
  assume_mainband_tx_training_active_follows_rdi: assume property (
      ctrl_mainbandActive |-> $past(rdi_active)
  );
  adapter_to_rdi_tx_props #(.ADAPTER_IS_DUT(1'b0), .W(N_BYTES*8)) u_adapter (
    .clk, .rst, .lp_irdy, .lp_valid, .lp_data, .pl_trdy,
    .clear(word_clear || !ctrl_mainbandActive || !rdi_active));

  cover_mainband_tx_training_offer_dropped_with_rdi: cover property (
      ctrl_mainbandActive && $fell(rdi_active) && !word_clear &&
      $past(lp_irdy && lp_valid && !pl_trdy) && !(lp_irdy && lp_valid)
  );

  // Enables follow the LTSM state by one LTSM clock, so they can rise as a
  // training ends (link_training_sm
  // `assert_link_training_drivers_off_outside_training`, logical_phy
  // `assert_logical_phy_tx_lane_enables_match`). A training can also be too
  // short for the clock of this domain to sample it. Such a training starts
  // only after the drivers have been off long enough to settle, as in
  // `assume_link_to_tx_domain_drivers_off_until_settled`.
  logic drivers_off_lasted;
  assign drivers_off_lasted =
      drivers_off && u_link.cycles_in_state == '1 && !burst_open &&
      !burst_armed && u_link.complete_acked && !u_link.pattern_seen &&
      !pattern_cross_stop && !pattern_cross_stopped;
  assume_mainband_tx_training_drivers_rise_in_training: assume property (
      $rose(drivers_on) |->
        !drivers_off || !$past(drivers_off) || $past(drivers_off_lasted)
  );
  cover_mainband_tx_training_drivers_rise_as_training_ends: cover property (
      $past(out_of_reset) && $rose(drivers_on) && drivers_off &&
        !$past(drivers_off)
  );
  cover_mainband_tx_training_drivers_rise_in_unseen_training: cover property (
      $past(out_of_reset) && $rose(drivers_on) && drivers_off &&
        $past(drivers_off)
  );

  // During an open burst the map changes only with the drivers off
  // (link_training_sm `assert_link_training_lane_map_held_during_writer_run`).
  // It also holds as LINKINIT or ACTIVE ends
  // (`assert_link_training_lane_map_held_after_link_init`), and as PHYRETRAIN
  // ends without a training
  // (`assert_link_training_lane_map_held_after_retrain`).
  localparam logic [2:0] STATE_LINKINIT = 3'd3, STATE_ACTIVE = 3'd4,
                         STATE_RETRAIN = 3'd5;
  logic [4:0] lane_map;
  assign lane_map = {ctrl_localTxFunctionalLanes, ctrl_negotiatedBy8,
                     ctrl_laneReversal};
  assume_mainband_tx_training_lane_map_held_in_burst: assume property (
      burst_open && $changed(lane_map) |-> drivers_off && !drivers_on
  );
  assume_mainband_tx_training_lane_map_held_after_link_init: assume property (
      $past(ltsm_state) inside {STATE_LINKINIT, STATE_ACTIVE} &&
          $changed(lane_map) |->
        drivers_off && !drivers_on
  );
  assume_mainband_tx_training_lane_map_held_after_retrain: assume property (
      $past(ltsm_state) == STATE_RETRAIN && drivers_off &&
          $changed(lane_map) |->
        !drivers_on
  );

  // Outside training the enables are off one LTSM clock later, and the map
  // changes again no sooner than that. A training too short for the clock of
  // this domain to sample it can show both changes at once.
  assume_mainband_tx_training_lane_map_moves_undriven: assume property (
      drivers_off && $past(drivers_off) && $changed(lane_map) |->
        !drivers_on || $rose(drivers_on)
  );

  logic cal_clock_on, cal_clock_off;
  assign cal_clock_on = rx_clock_cal_requested && levels_settled;
  assign cal_clock_off = !rx_clock_cal_requested &&
      !$past(rx_clock_cal_requested) && levels_settled;

  ////////////////
  // Assertions //
  ////////////////
  // The PHY accepts a word on every cycle and has no signal for a missing word,
  // so a word is always present. An empty cycle would drive both clock wires
  // low, which at half rate is not the differential low that the spec requires.
  assert_mainband_tx_training_word_always_offered: assert property (tx_valid);

  // Outside Active, Data is low on every word except a pattern word from the
  // writer, including the pre-drive word before a burst
  assert_mainband_tx_training_data_low_outside_active: assert property (
      tx_word_accepted && !pattern_word_accepted && !may_be_active |->
          tx_data == '0
  );

  // Valid is also low, and a pattern word has the Valid and Track of the writer
  assert_mainband_tx_training_valid_low_outside_active: assert property (
      tx_word_accepted && !pattern_word_accepted && !may_be_active |->
          tx_vld == '0
  );

  assert_mainband_tx_training_no_pattern_word_in_active: assert property (
      may_be_active |-> !pattern_word_accepted
  );

  // Burst starts on a word boundary if one burst and its idle fill whole
  // words, and on a frame boundary if the idle is whole frames. With any other
  // idle it can start at any UI, which pattern_writer checks UI by UI.
  logic bursts_word_aligned, bursts_frame_aligned;
  logic [15:0] burst_period;
  assign burst_period = pattern_cross_reqBits_mode_burstCount +
                        pattern_cross_reqBits_mode_idleCount;
  assign bursts_word_aligned = !pattern_cross_reqBits_mode_burstMode ||
    burst_period[$clog2(SER_RATIO)-1:0] == '0;
  assign bursts_frame_aligned = !pattern_cross_reqBits_mode_burstMode ||
    pattern_cross_reqBits_mode_idleCount[2:0] == '0;

  // Each 8 UI of Valid is a frame or low, from any source
  logic valid_framed;
  always_comb begin
    valid_framed = 1'b1;
    for (int g = 0; g < SER_RATIO / 8; g++) begin
      if (!(tx_vld[8*g +: 8] inside {8'h00, 8'h0F})) valid_framed = 1'b0;
    end
  end

  assert_mainband_tx_training_valid_framed: assert property (
      tx_word_accepted && (bursts_frame_aligned || !pattern_word_accepted) |->
          valid_framed
  );

  cover_mainband_tx_training_rate_change_then_pattern: cover property (
      out_of_reset && $changed(ctrl_quarterRate) && !drivers_off ##[1:$]
        pattern_word_accepted && tx_vld != '0
  );

  // Map changes with a burst cut off, and the next training sends patterns
  cover_mainband_tx_training_lane_map_change_after_cut_burst: cover property (
      burst_open && out_of_reset && $changed(ctrl_localTxFunctionalLanes)
        ##[1:$] pattern_word_accepted && tx_vld != '0
  );

  // Remaining postamble of an abandoned training is not required in the
  // next training
  logic postamble_cut_short_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) postamble_cut_short_q <= 1'b0;
    else if (drivers_off &&
        max_postamble_pending_ui > POSTAMBLE_UI_WIDTH'(SER_RATIO)) begin
      postamble_cut_short_q <= 1'b1;
    end
  end

  cover_mainband_tx_training_postamble_abandoned_then_held: cover property (
      postamble_cut_short_q && !drivers_off && clock_held_word &&
          !pattern_word_accepted
  );

  cover_mainband_tx_training_rate_change_with_drivers_off: cover property (
      out_of_reset && drivers_off && $changed(ctrl_quarterRate) ##[1:$]
        !drivers_off && pattern_word_accepted && tx_vld != '0
  );

  // Track is also held low, except during the RXCLKCAL of the remote die,
  // regardless of the Track controls, which apply only to Active. The req takes
  // one word to cross and is removed well before the done resp to which the
  // spec ties it.
  assert_mainband_tx_training_track_low_outside_cal: assert property (
      tx_word_accepted && !pattern_word_accepted && cal_clock_off &&
          !training_abandoned && !may_be_active |-> tx_trk == '0
  );

  assert_mainband_tx_training_pattern_valid_and_track: assert property (
      tx_word_accepted && pattern_word_accepted |->
          tx_vld == pattern_vld && tx_trk == pattern_trk
  );

  // LFSR burst sends the sequence of each logical lane from its seed,
  // advances by the UI that Valid frames and is low during a gap. Every lane
  // sends it, because a degraded width applies only to data. For a burst that
  // starts inside a word, the sequence advances by the groups that the writer
  // requests from the scrambler.
  localparam logic [1:0] PATTERN_TYPE_LFSR = 2'd3;
  logic lfsr_burst, lfsr_data_word;
  assign lfsr_burst = pattern_cross_reqBits_patternType == PATTERN_TYPE_LFSR;
  assign lfsr_data_word = pattern_word_accepted && lfsr_burst && tx_vld != '0;

  // UI of the word that Valid frames, which set how far the sequence
  // advances
  logic [SER_RATIO-1:0] framed_ui_mask;
  logic [$clog2(SER_RATIO/8+1)-1:0] framed_group_count;
  always_comb begin
    framed_group_count = '0;
    for (int g = 0; g < SER_RATIO / 8; g++) begin
      framed_ui_mask[8*g +: 8] = {8{tx_vld[8*g]}};
      framed_group_count += $bits(framed_group_count)'(tx_vld[8*g]);
    end
    if (!bursts_word_aligned) framed_group_count = scr_groups;
  end
  logic [N_LANES*SER_RATIO-1:0] spec_lfsr_bits, seed_lfsr_bits;
  for (genvar l = 0; l < N_LANES; l++) begin : g_spec
    logic [22:0] spec_state;
    logic [22:0] spec_state_ui[SER_RATIO+1];
    logic [22:0] seed_state_ui[SER_RATIO+1];
    assign spec_state_ui[0] = spec_state;
    assign seed_state_ui[0] = SEED[l % 8];
    for (genvar u = 0; u < SER_RATIO; u++) begin : g_ui
      assign spec_state_ui[u+1] = spec_ui(spec_state_ui[u]);
      assign seed_state_ui[u+1] = spec_ui(seed_state_ui[u]);
      assign spec_lfsr_bits[l*SER_RATIO + u] = spec_state_ui[u][22];
      assign seed_lfsr_bits[l*SER_RATIO + u] = seed_state_ui[u][22];
    end
    always_ff @(posedge clk or posedge rst) begin
      if (rst) spec_state <= SEED[l % 8];
      else if (burst_armed) spec_state <= SEED[l % 8];
      else if (bursts_word_aligned ? lfsr_data_word : scr_step) begin
        spec_state <= spec_state_ui[8 * framed_group_count];
      end
    end

    assert_mainband_tx_training_lfsr_word_matches_spec: assert property (
        pattern_word_accepted && lfsr_burst |->
          word_lfsr[l*SER_RATIO +: SER_RATIO] ==
            spec_lfsr_bits[l*SER_RATIO +: SER_RATIO]
    );
  end

  // Stuck-at mask has crossed into this domain
  logic [2:0] cycles_mask_held;
  logic mask_settled;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) cycles_mask_held <= '0;
    else if ($changed(ctrl_stuckAtLaneMask)) cycles_mask_held <= '0;
    else if (cycles_mask_held != '1) begin
      cycles_mask_held <= cycles_mask_held + 3'd1;
    end
  end
  assign mask_settled = !$changed(ctrl_stuckAtLaneMask) &&
                        cycles_mask_held >= 3'(SYNC_LATENCY_CYCLES);
  logic driven_burst_word;
  assign driven_burst_word = pattern_word_accepted && lfsr_burst &&
                             bursts_word_aligned && drivers_on && mask_settled;

  for (genvar p = 0; p < N_LANES; p++) begin : g_pin
    // Reversal mirrors within the module, or within the lower 8 for a x8 Link
    logic [$clog2(N_LANES)-1:0] source_lane;
    localparam int X8_SOURCE_LANE = p < 8 ? 7 - p : p;
    assign source_lane = $clog2(N_LANES)'(
      !ctrl_laneReversal ? p : ctrl_negotiatedBy8 ?
          X8_SOURCE_LANE : N_LANES - 1 - p);

    assert_mainband_tx_training_lfsr_burst_on_pins: assert property (
        pattern_word_accepted && lfsr_burst && bursts_word_aligned &&
            map_settled &&
          !ctrl_stuckAtLaneMask[p] |->
          tx_data[p*SER_RATIO +: SER_RATIO] ==
            (spec_lfsr_bits[source_lane*SER_RATIO +: SER_RATIO] &
                framed_ui_mask)
    );

    // The same for driven pins, also while the map may still be crossing
    assert_mainband_tx_training_driven_pins_match_burst: assert property (
        driven_burst_word && !ctrl_stuckAtLaneMask[p] |->
          tx_data[p*SER_RATIO +: SER_RATIO] ==
            (spec_lfsr_bits[source_lane*SER_RATIO +: SER_RATIO] &
                framed_ui_mask)
    );
  end

  // Word with Valid is mapped to the Lanes that are driven. Its map has to
  // cross into this domain, while the enables of the drivers do not.
  assert_mainband_tx_training_word_fits_drivers: assert property (
      tx_word_accepted && tx_vld != '0 && drivers_on |->
        {dut.txController.io_ctrl_localTxFunctionalLanes,
         dut.txController.io_ctrl_negotiatedBy8,
         dut.txController.io_compose_laneReversal} == lane_map
  );

  cover_mainband_tx_training_word_undriven: cover property (
      tx_word_accepted && tx_vld != '0 && !drivers_on
  );
  cover_mainband_tx_training_driven_burst: cover property (
      driven_burst_word && tx_vld != '0
  );
  cover_mainband_tx_training_driven_burst_reversed: cover property (
      driven_burst_word && tx_vld != '0 &&
        ctrl_laneReversal && !ctrl_negotiatedBy8
  );
  cover_mainband_tx_training_driven_burst_on_x8: cover property (
      driven_burst_word && tx_vld != '0 &&
        !ctrl_laneReversal && ctrl_negotiatedBy8
  );
  cover_mainband_tx_training_driven_burst_reversed_on_x8: cover property (
      driven_burst_word && tx_vld != '0 &&
        ctrl_laneReversal && ctrl_negotiatedBy8
  );
  cover_mainband_tx_training_driven_burst_with_stuck_lane: cover property (
      driven_burst_word && tx_vld != '0 && ctrl_stuckAtLaneMask != '0
  );

  // With one clock the map doesn't cross, so every driven burst counts
  cover_mainband_tx_training_driven_burst_as_map_crosses: cover property (
      driven_burst_word && tx_vld != '0 && (!sep_build || !map_settled)
  );

  // After the reset for LINKINIT the scrambler stays at the seed, so the first
  // data in Active uses the start of the sequence
  logic scrambler_waits_at_seed;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) scrambler_waits_at_seed <= 1'b0;
    else if (ctrl_scramblerResetLfsr) scrambler_waits_at_seed <= 1'b1;
    else if (burst_armed || tx_word_accepted && tx_vld != '0) begin
      scrambler_waits_at_seed <= 1'b0;
    end
  end

  assert_mainband_tx_training_lfsr_waits_at_seed: assert property (
      scrambler_waits_at_seed |-> word_lfsr == seed_lfsr_bits
  );

  cover_mainband_tx_training_lfsr_at_seed_in_active: cover property (
      scrambler_waits_at_seed && must_be_active
  );

  // Two words of a second LFSR burst, a gap between them, and a reset while the
  // scrambler is away from the seed
  logic lfsr_burst_seen_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) lfsr_burst_seen_q <= 1'b0;
    else if (burst_completed && lfsr_burst) lfsr_burst_seen_q <= 1'b1;
  end

  cover_mainband_tx_training_lfsr_two_words: cover property (
      lfsr_data_word ##1 lfsr_data_word
  );

  cover_mainband_tx_training_lfsr_second_burst: cover property (
      lfsr_burst_seen_q && burst_open && lfsr_data_word
  );

  cover_mainband_tx_training_lfsr_burst_gap_word: cover property (
      pattern_word_accepted && lfsr_burst && tx_vld == '0
  );

  cover_mainband_tx_training_lfsr_burst_starts_in_word: cover property (
      lfsr_data_word && tx_vld[3:0] == '0 && !bursts_frame_aligned
  );

  // Burst that does not fill whole words, followed by the next burst
  cover_mainband_tx_training_lfsr_burst_part_word: cover property (
      lfsr_data_word && bursts_word_aligned && !(&framed_ui_mask)
          ##[1:4] lfsr_data_word
  );

  cover_mainband_tx_training_lfsr_burst_reversed: cover property (
      lfsr_data_word && map_settled && ctrl_laneReversal
  );

  cover_mainband_tx_training_lfsr_reseed: cover property (
      ctrl_scramblerResetLfsr && word_lfsr != seed_lfsr_bits
  );

  // Outside the actions of a training state, in LINKINIT and in PHYRETRAIN,
  // strobe mode holds the clock drivers at differential low, or at simultaneous
  // low with quadrature clocking. Outside Active every word therefore holds the
  // pair low, except a pattern word, the RXCLKCAL clock of the remote die and a
  // postamble. In continuous mode the clock runs free instead, which the clock
  // waveform rules cover.
  //
  // In every state a running clock gets 16 UI of postamble at half rate and 32
  // UI at quarter rate before it gates, so the hold starts after those UI. A
  // word that the hold does not cover may run the clock, which is a word with
  // Valid, a pattern word or the RXCLKCAL clock. A held word never starts a
  // postamble, so the clock cannot keep itself running.
  //
  // Software may request a longer postamble, outside the spec, for a remote
  // Receiver that needs more clock. It counts in whole words, 0 selects the
  // spec length, and it applies to words with Valid in ACTIVE and from
  // MBTRAIN.VALTRAINCENTER on. A gap keeps the length that applied to its last
  // word with Valid.
  //
  // Any length up to the maximum is allowed for a word sent while the state or
  // the setting is still crossing. The same applies to a burst during which the
  // state changed, which occurs only in abandoned training (link_training_sm
  // `assert_link_training_no_burst_across_clock_mode_change`). The spec length
  // is required even then.
  localparam logic [POSTAMBLE_UI_WIDTH-1:0] MAX_POSTAMBLE_UI =
    POSTAMBLE_UI_WIDTH'((2 ** POSTAMBLE_WORDS_W - 1) * SER_RATIO);
  logic programmed_postamble_applies, programmed_postamble_may_apply;
  logic [POSTAMBLE_UI_WIDTH-1:0] postamble_ui_left, postamble_ui_after_word,
      max_postamble_ui, min_postamble_ui, gap_postamble_ui;
  assign programmed_postamble_applies = ctrl_clockModeTraining &&
      levels_settled || must_be_active;
  assign programmed_postamble_may_apply = ctrl_clockModeTraining ||
      !levels_settled || may_be_active;
  assign max_postamble_ui = !programmed_postamble_may_apply ?
      spec_postamble_ui :
                            !postamble_settled ? MAX_POSTAMBLE_UI :
                            programmed_postamble_ui > spec_postamble_ui ?
                                programmed_postamble_ui : spec_postamble_ui;
  assign min_postamble_ui = programmed_postamble_applies &&
      postamble_settled ? programmed_postamble_ui : spec_postamble_ui;
  logic clock_mode_changed, clock_mode_changed_q, clock_mode_training_q;
  assign clock_mode_changed = clock_mode_changed_q ||
      ctrl_clockModeTraining != clock_mode_training_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {clock_mode_training_q, clock_mode_changed_q} <= '0;
    end else begin
      clock_mode_training_q <= ctrl_clockModeTraining;
      clock_mode_changed_q <= clock_mode_changed &&
          !(tx_word_accepted && tx_vld != '0);
    end
  end

  // Postamble that may follow a word without Valid that ran the clock. In
  // Active such a word comes from a recalibration or a restart and keeps the
  // length of its gap. The first word of a recalibration may be the low word
  // that a restart needs, and the next word then has to run the clock in full.
  // A recalibration may end just after PHYRETRAIN is entered, so the same
  // applies there.
  logic [POSTAMBLE_UI_WIDTH-1:0] gap_max_postamble_ui;

  // Words of a burst use the current setting. The clock runs through an
  // idle that is not a multiple of 8 UI, so those words count as part of the
  // burst.
  logic burst_word_accepted;
  assign burst_word_accepted = tx_word_accepted && (tx_vld != '0 ||
      pattern_word_accepted && !bursts_frame_aligned &&
    pattern_cross_reqBits_patternType != 2'd0);
  always_ff @(posedge clk or posedge rst) begin
    if (rst || drivers_off) gap_max_postamble_ui <= '0;
    else if (burst_word_accepted) gap_max_postamble_ui <= max_postamble_ui;
  end
  wire linked_or_retraining = !ctrl_inPatternState && !ctrl_inLinkInit;
  assign gap_postamble_ui = (clock_mode_changed ||
      may_be_active) &&
      gap_max_postamble_ui > spec_postamble_ui ? gap_max_postamble_ui :
                            may_be_active ||
                                linked_or_retraining ?
                                POSTAMBLE_UI_WIDTH'(SER_RATIO) :
                                spec_postamble_ui;
  assign postamble_ui_after_word =
      postamble_ui_left > POSTAMBLE_UI_WIDTH'(SER_RATIO) ?
                                   postamble_ui_left -
                                       POSTAMBLE_UI_WIDTH'(SER_RATIO) : '0;
  logic clock_may_run, free_running_word, free_running_q, word_clock_running;
  assign word_clock_running = is_clock_running(tx_clkp, tx_clkn,
      ctrl_quarterRate);
  assign free_running_word = ctrl_continuous || !mode_settled;
  assign clock_may_run = pattern_word_accepted || !cal_clock_off ||
      free_running_word ||
    may_be_active && (word_clock_running || free_running_q);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) free_running_q <= 1'b0;
    else if (tx_word_accepted) free_running_q <= free_running_word;
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst || drivers_off) postamble_ui_left <= '0;
    else if (burst_word_accepted) begin
      postamble_ui_left <= postamble_ui_after_word > max_postamble_ui ?
          postamble_ui_after_word : max_postamble_ui;
    end else if (tx_word_accepted && clock_may_run) begin
      postamble_ui_left <= postamble_ui_after_word > gap_postamble_ui ?
          postamble_ui_after_word : gap_postamble_ui;
    end else if (tx_word_accepted) postamble_ui_left <= postamble_ui_after_word;
  end
  logic [SER_RATIO-1:0] postamble_ui_mask, held_clkn_level;
  always_comb begin
    for (int i = 0; i < SER_RATIO; i++) begin
      postamble_ui_mask[i] =
          i < postamble_ui_left;
    end
  end
  assign held_clkn_level = ctrl_quarterRate ? '0 : '1;
  logic clock_held_word;
  assign clock_held_word = tx_word_accepted && !pattern_word_accepted &&
      cal_clock_off && !may_be_active &&
                           !ctrl_continuous && mode_settled && rate_settled &&
                               !rules_suspended;

  assert_mainband_tx_training_clock_held_after_postamble: assert property (
      clock_held_word |-> (tx_clkp & ~postamble_ui_mask) == '0 &&
               (tx_clkn & ~postamble_ui_mask) ==
                   (held_clkn_level & ~postamble_ui_mask)
  );

  cover_mainband_tx_training_clock_held_quarter_rate: cover property (
      clock_held_word && ctrl_quarterRate
  );

  cover_mainband_tx_training_clock_held_half_rate: cover property (
      clock_held_word && !ctrl_quarterRate
  );

  // Held word that starts with the postamble
  cover_mainband_tx_training_clock_held_behind_postamble: cover property (
      clock_held_word && postamble_ui_left != '0
  );

  // Postamble on the pins. After Valid stops, the pair keeps toggling at
  // rate for that many UI, regardless of the state and of an exit from Active.
  // The hold above only excuses those UI, and the clock waveform rules end at
  // that block, before the pins select between its clock and the held clock.
  //
  // Burst sets the length from its first UI on, so the gap before it in the
  // same word keeps the earlier length. Only a clock pattern and an idle that
  // is not a multiple of 8 UI, which run the clock with Valid low, apply a
  // shorter setting at once. A high park in Active omits the last falling edge
  // of the postamble, which the restart then supplies.
  logic [POSTAMBLE_UI_WIDTH-1:0] ui_since_valid, ui_since_valid_next,
      owed_postamble_ui, owed_postamble_ui_next;
  logic clkp_one_ui_ago, clkp_two_ui_ago, clkp_one_ui_ago_next,
      clkp_two_ui_ago_next, postamble_error, parked_high_after_postamble,
      runs_clock_valid_low;
  assign runs_clock_valid_low = pattern_word_accepted &&
    (!bursts_frame_aligned || pattern_cross_reqBits_patternType == 2'd0);
  always_comb begin
    {ui_since_valid_next, clkp_one_ui_ago_next, clkp_two_ui_ago_next,
        postamble_error} = {ui_since_valid, clkp_one_ui_ago, clkp_two_ui_ago,
        1'b0};
    owed_postamble_ui_next = owed_postamble_ui > min_postamble_ui &&
        (clock_mode_changed || runs_clock_valid_low) ? min_postamble_ui :
                             owed_postamble_ui;
    for (int i = 0; i < SER_RATIO; i++) begin
      if (tx_vld[8*(i/8) +: 8] != '0) begin
        ui_since_valid_next = '0;
        owed_postamble_ui_next = min_postamble_ui;
      end else if (ui_since_valid_next < owed_postamble_ui_next) begin
        parked_high_after_postamble = may_be_active && tx_clkp[i] &&
            clkp_one_ui_ago_next &&
          ui_since_valid_next + POSTAMBLE_UI_WIDTH'(ctrl_quarterRate ?
              2 : 1) >= owed_postamble_ui_next &&
          tx_clkn[i] == ctrl_quarterRate;
        if (!parked_high_after_postamble &&
            (ctrl_quarterRate ? tx_clkp[i] == clkp_two_ui_ago_next ||
                tx_clkn[i] != clkp_one_ui_ago_next
                              : tx_clkp[i] == clkp_one_ui_ago_next ||
                                  tx_clkn[i] == tx_clkp[i])) begin
          postamble_error = 1'b1;
        end
        ui_since_valid_next = ui_since_valid_next + POSTAMBLE_UI_WIDTH'(1);
      end
      clkp_two_ui_ago_next = clkp_one_ui_ago_next;
      clkp_one_ui_ago_next = tx_clkp[i];
    end
  end
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {ui_since_valid, owed_postamble_ui, clkp_one_ui_ago,
      clkp_two_ui_ago} <= '0;
    end else if (tx_word_accepted) begin
      {ui_since_valid, owed_postamble_ui, clkp_one_ui_ago, clkp_two_ui_ago} <=
      {ui_since_valid_next, owed_postamble_ui_next, clkp_one_ui_ago_next,
          clkp_two_ui_ago_next};
    end
  end

  // Words of a training burst and of its postamble on the pins. The PHY may
  // hold each for TX_WORDS_IN_PHY cycles after accepting it, and the level that
  // keeps the drivers on must last as long.
  localparam int PHY_AGE_WIDTH = $clog2(TX_WORDS_IN_PHY + 1);
  logic tail_of_pattern_q, pattern_part_out, pattern_part_out_q;
  logic [PHY_AGE_WIDTH-1:0] words_since_pattern_part;
  assign pattern_part_out = tx_word_accepted && !may_be_active &&
    (pattern_word_accepted && tx_vld != '0 ||
     tail_of_pattern_q && tx_vld == '0 && ui_since_valid < owed_postamble_ui);
  always_ff @(posedge clk or posedge rst) begin
    if (rst || drivers_off) begin
      tail_of_pattern_q <= 1'b0;
      pattern_part_out_q <= 1'b0;
      words_since_pattern_part <= PHY_AGE_WIDTH'(TX_WORDS_IN_PHY);
    end else begin
      if (tx_word_accepted && tx_vld != '0) begin
        tail_of_pattern_q <= pattern_word_accepted;
      end
      pattern_part_out_q <= pattern_part_out;
      if (pattern_part_out) words_since_pattern_part <= '0;
      else if (words_since_pattern_part != PHY_AGE_WIDTH'(TX_WORDS_IN_PHY)) begin
        words_since_pattern_part <= words_since_pattern_part + 1'b1;
      end
    end
  end

  assert_mainband_tx_training_sending_while_words_in_phy: assert property (
      words_since_pattern_part < PHY_AGE_WIDTH'(TX_WORDS_IN_PHY) &&
          !drivers_off |-> pattern_cross_sending
  );

  // In training, words with Valid start only while the writer runs, so the
  // words after the complete of the writer form one continuous tail. A word
  // accepted in the last cycle of Active starts a separate postamble
  // afterwards, and a word that LINKINIT requested can still appear after the
  // drivers are off.
  logic active_since_burst_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      active_since_burst_q <= 1'b0;
    end else begin
      active_since_burst_q <= !burst_open && (active_since_burst_q ||
          may_be_active);
    end
  end

  assert_mainband_tx_training_word_out_only_in_burst: assert property (
      out_of_reset && $rose(pattern_word_out) && !drivers_off && !may_be_active &&
          !active_since_burst_q |->
        burst_open
  );

  // Tail must end, or the drivers would stay on and training would stall.
  // Software may set another length during a postamble, so the bound is the
  // maximum length in words accepted by the PHY, followed by the hold in the
  // PHY.
  localparam int MAX_TAIL_WORDS = int'(MAX_POSTAMBLE_UI) / SER_RATIO + 1;
  logic [$clog2(MAX_TAIL_WORDS+1)-1:0] tail_word_count;
  logic [PHY_AGE_WIDTH-1:0] words_after_tail;
  wire tail_restarts = tx_valid && tx_vld != '0 || burst_open || drivers_off ||
      training_abandoned ||
                       may_be_active || active_since_burst_q;
  wire tail_overdue = tail_word_count ==
      ($bits(tail_word_count))'(MAX_TAIL_WORDS);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {tail_word_count, words_after_tail} <= '0;
    else if (tail_restarts) begin
      {tail_word_count, words_after_tail} <= '0;
    end else begin
      if (tx_ready && !tail_overdue) tail_word_count <= tail_word_count + 1'b1;
      if (tail_overdue && words_after_tail != PHY_AGE_WIDTH'(TX_WORDS_IN_PHY)) begin
        words_after_tail <= words_after_tail + 1'b1;
      end
    end
  end

  assert_mainband_tx_training_sending_ends_after_tail: assert property (
      words_after_tail == PHY_AGE_WIDTH'(TX_WORDS_IN_PHY) |->
          !pattern_cross_sending
  );

  cover_mainband_tx_training_sending_ends: cover property (
      words_since_pattern_part == PHY_AGE_WIDTH'(TX_WORDS_IN_PHY) &&
          !pattern_cross_sending &&
      tail_of_pattern_q
  );

  // Only turning the drivers off may cut the tail. It clears `valid_seen_q`, so
  // this check starts again with the first word with Valid of the next
  // training.
  logic valid_seen_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) valid_seen_q <= 1'b0;
    else if (drivers_off) valid_seen_q <= 1'b0;
    else if (tx_word_accepted && tx_vld != '0) valid_seen_q <= 1'b1;
  end

  assert_mainband_tx_training_postamble_on_pins: assert property (
      tx_word_accepted && valid_seen_q && !rules_suspended |-> !postamble_error
  );

  // After the postamble the clock rests, also inside a pattern, in the word
  // where a burst ends or in the idle between two bursts. An idle that is not a
  // multiple of 8 UI has no legal rest level, so such patterns are excluded.
  logic [POSTAMBLE_UI_WIDTH-1:0] ui_at_rest, ui_at_rest_next, rest_postamble_ui,
      rest_postamble_ui_next;
  logic rest_error, must_rest, burst_ran_clock_q;
  always_comb begin
    {ui_at_rest_next, rest_postamble_ui_next, rest_error} = {ui_at_rest,
        rest_postamble_ui, 1'b0};
    for (int i = 0; i < SER_RATIO; i++) begin
      if (tx_vld[8*(i/8) +: 8] != '0) begin
        ui_at_rest_next = '0;
        rest_postamble_ui_next = max_postamble_ui;
      end else begin
        if (ui_at_rest_next >= rest_postamble_ui_next &&
            (tx_clkp[i] || tx_clkn[i] == ctrl_quarterRate)) begin
          rest_error = 1'b1;
        end
        if (ui_at_rest_next != '1) begin
          ui_at_rest_next = ui_at_rest_next + POSTAMBLE_UI_WIDTH'(1);
        end
      end
    end
  end
  assign must_rest = cal_clock_off && !may_be_active && !free_running_word &&
      rate_settled && !rules_suspended &&
                     (!pattern_word_accepted || bursts_frame_aligned &&
                          pattern_cross_reqBits_patternType != 2'd0);
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {ui_at_rest, rest_postamble_ui} <= '0;
      burst_ran_clock_q <= 1'b0;
    end else if (tx_word_accepted) begin
      {ui_at_rest, rest_postamble_ui} <= {ui_at_rest_next,
          rest_postamble_ui_next};
      burst_ran_clock_q <= must_rest && (tx_vld != '0 || burst_ran_clock_q);
    end
  end

  assert_mainband_tx_training_clock_rests_after_postamble: assert property (
      tx_word_accepted && must_rest && (tx_vld != '0 || burst_ran_clock_q) |->
          !rest_error
  );

  // Clock rests after a burst in the same word, and between two bursts
  if (SER_RATIO > 24) begin : g_rest_in_word
    cover_mainband_tx_training_rest_inside_word: cover property (
        tx_word_accepted && must_rest && pattern_word_accepted && tx_vld != '0 &&
            ui_at_rest_next > rest_postamble_ui_next
    );
  end

  cover_mainband_tx_training_rest_between_bursts: cover property (
      tx_word_accepted && must_rest && pattern_word_accepted && tx_vld == '0 &&
          burst_ran_clock_q &&
        ui_at_rest_next > rest_postamble_ui
            ##[1:$] tx_word_accepted && burst_ran_clock_q &&
            pattern_word_accepted &&
        tx_vld != '0
  );

  // Active ends while a postamble of the spec length or longer is pending, and
  // the pair is held low after it
  logic active_seen_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      active_seen_q <= 1'b0;
    end else begin
      active_seen_q <= !drivers_off && (may_be_active ||
          active_seen_q && !pattern_word_accepted);
    end
  end

  cover_mainband_tx_training_active_ends_in_postamble: cover property (
      clock_held_word && active_seen_q && ui_since_valid < spec_postamble_ui
  );

  cover_mainband_tx_training_active_ends_in_long_postamble: cover property (
      clock_held_word && active_seen_q &&
          ui_since_valid >= POSTAMBLE_UI_WIDTH'(QUARTER_RATE_POSTAMBLE_UI) &&
          ui_since_valid < owed_postamble_ui
  );

  cover_mainband_tx_training_held_after_active: cover property (
      clock_held_word && active_seen_q && postamble_ui_left == '0
  );

  // Software writes the setting during a burst and in Active
  cover_mainband_tx_training_setting_change_in_burst: cover property (
      burst_open && $changed(ctrl_postambleWords) && tx_word_accepted &&
          tx_vld != '0
  );

  // Setting also changes with the next burst of a pattern, whose word still
  // holds the end of the previous postamble
  if (SER_RATIO > 8) begin : g_post_moves_in_word
    cover_mainband_tx_training_setting_change_inside_word: cover property (
        tx_word_accepted && valid_seen_q && pattern_word_accepted &&
            bursts_frame_aligned && tx_vld != '0 &&
          tx_vld[7:0] == '0 && ui_since_valid < owed_postamble_ui &&
              min_postamble_ui > owed_postamble_ui
    );
  end

  cover_mainband_tx_training_setting_change_in_active: cover property (
      must_be_active && $changed(ctrl_postambleWords) && tx_word_accepted &&
          tx_vld != '0
  );

  // Postamble during which the state would otherwise hold the clock, at each
  // rate
  cover_mainband_tx_training_postamble_half_rate: cover property (
      clock_held_word && valid_seen_q && !ctrl_quarterRate &&
          ui_since_valid == '0
  );

  cover_mainband_tx_training_postamble_quarter_rate: cover property (
      clock_held_word && valid_seen_q && ctrl_quarterRate &&
          ui_since_valid == '0
  );

  // A longer postamble that software requested, and the hold after it
  cover_mainband_tx_training_long_postamble: cover property (
      clock_held_word && valid_seen_q && ui_since_valid == '0 &&
          owed_postamble_ui > POSTAMBLE_UI_WIDTH'(QUARTER_RATE_POSTAMBLE_UI)
  );

  cover_mainband_tx_training_long_postamble_ends: cover property (
      clock_held_word && valid_seen_q && postamble_ui_left == '0 &&
          owed_postamble_ui > POSTAMBLE_UI_WIDTH'(QUARTER_RATE_POSTAMBLE_UI)
  );

  // In MBTRAIN.RXCLKCAL, once requested, the clock runs free with Track, and
  // Data and Valid are low
  assert_mainband_tx_training_rx_clock_cal_clock_and_track: assert property (
      cal_clock_on && tx_word_accepted && !rules_suspended |->
        tx_data == '0 && tx_vld == '0 && tx_trk == tx_clkp &&
        is_clock_running(tx_clkp, tx_clkn, ctrl_quarterRate)
  );

  // From the start req of the remote die on, every word runs the clock at rate
  // and continues from the previous word while the calibration or continuous
  // clocking requires it. The start of continuous mode, the done req, LINKINIT
  // and ACTIVE therefore leave no gap. A recalibration in ACTIVE may find the
  // clock parked, so there the rule starts at the first word that runs the
  // clock.
  logic clock_wanted, clock_wanted_q, clock_wanted_settled,
      clock_joins_last_word, clock_running_q;
  logic [2:0] cycles_since_want_change;
  assign clock_wanted = rx_clock_cal_requested || ctrl_continuous;
  assign clock_wanted_settled = !sep_build ||
    clock_wanted == clock_wanted_q &&
        cycles_since_want_change >= 3'(SYNC_LATENCY_CYCLES);
  assign clock_joins_last_word = ctrl_quarterRate ?
    tx_clkp[0] != clkp_two_ui_ago && tx_clkp[1] != clkp_one_ui_ago &&
        tx_clkn[0] == clkp_one_ui_ago :
    tx_clkp[0] != clkp_one_ui_ago;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      {clock_wanted_q, cycles_since_want_change, clock_running_q} <= '0;
    end else begin
      clock_wanted_q <= clock_wanted;
      cycles_since_want_change <= clock_wanted != clock_wanted_q ?
          '0 : cycles_since_want_change == '1 ?
          '1 : cycles_since_want_change + 3'd1;
      if (!clock_wanted || !clock_wanted_settled) clock_running_q <= 1'b0;
      else if (tx_word_accepted && word_clock_running) clock_running_q <= 1'b1;
    end
  end

  assert_mainband_tx_training_clock_runs_when_wanted: assert property (
      tx_word_accepted && clock_wanted && clock_wanted_settled &&
          !rules_suspended &&
        (ctrl_inPatternState || ctrl_inLinkInit) |-> word_clock_running
  );

  assert_mainband_tx_training_clock_runs_on_without_gap: assert property (
      tx_word_accepted && clock_wanted && clock_running_q && !rules_suspended |->
          word_clock_running && clock_joins_last_word
  );

  cover_mainband_tx_training_cal_hands_to_continuous: cover property (
      clock_running_q && ctrl_continuous && $past(rx_clock_cal_requested) &&
          !rx_clock_cal_requested
  );

  cover_mainband_tx_training_continuous_from_parked: cover property (
      $rose(ctrl_continuous) && valid_seen_q
  );

  cover_mainband_tx_training_cal_ends_to_strobe: cover property (
      clock_running_q && !ctrl_continuous && $past(rx_clock_cal_requested) &&
          !rx_clock_cal_requested
  );

  cover_mainband_tx_training_clock_runs_in_active: cover property (
      clock_running_q && must_be_active && tx_word_accepted && tx_vld == '0
  );

  // mainband_tx_controller assumes that clear is high outside Active, and no
  // RDI word reaches the controller while clear is high
  assert_mainband_tx_training_clear_outside_active: assert property (
      word_clear == !word_active
  );

  assert_mainband_tx_training_no_offer_while_cleared: assert property (
      word_clear |-> !word_offer
  );

  ////////////
  // Covers //
  ////////////
  // A word is sent while a pattern word waits, as during a pre-drive
  cover_mainband_tx_training_pattern_word_waits: cover property (
      tx_valid && tx_ready && pattern_valid && !pattern_ready
  );

  // RXCLKCAL clock at each rate, and a pattern word with Valid
  cover_mainband_tx_training_rx_clock_cal_quarter_rate: cover property (
      rx_clock_cal_requested && tx_word_accepted && ctrl_quarterRate
  );

  cover_mainband_tx_training_rx_clock_cal_half_rate: cover property (
      rx_clock_cal_requested && tx_word_accepted && !ctrl_quarterRate
  );

  cover_mainband_tx_training_pattern_word_with_valid: cover property (
      tx_word_accepted && pattern_word_accepted && tx_vld != '0
  );

  // RDI offers a word outside Active, which the domain holds back
  cover_mainband_tx_training_offer_outside_active: cover property (
      lp_valid && lp_irdy
  );

  // Pattern word with Data is sent
  cover_mainband_tx_training_pattern_word_with_data: cover property (
      tx_valid && tx_ready && pattern_valid && pattern_ready && tx_data != '0
  );

  // Controller interface that the domain guarantees and
  // mainband_tx_controller assumes. The clock waveform checks are bound below.
  tx_domain_to_controller_props #(.DOMAIN_IS_DUT(1'b1),
    .LFSR_WIDTH(N_LANES*SER_RATIO), .LANE_MAP_WIDTH(N_LANES + 6)) u_to_ctrl (
    .clk, .rst, .valid(word_valid), .ready(word_ready), .lfsr(word_lfsr),
    .clear(word_clear), .active(word_active), .park(word_park),
    .offer(word_offer),
    .map({dut.txController.io_ctrl_localTxFunctionalLanes,
      dut.txController.io_ctrl_negotiatedBy8,
      dut.txController.io_compose_laneReversal,
      dut.txController.io_ctrl_quarterRate,
      dut.txController.io_ctrl_stuckAtLaneMask}), .drivers_off);

endmodule

bind MainbandTxDomainView mainband_tx_domain_training_fv u_fv (
  .ltsm_state(), .rdi_active(), .drivers_on(), .*);

bind MainbandTxDomainView tx_clock_settings_props u_settings (
  .clk, .rst, .sep_build, .active(ctrl_mainbandActive),
  .clock_mode_training(ctrl_clockModeTraining),
  .park_low_only(ctrl_parkLowOnly), .postamble_words(ctrl_postambleWords),
  .clk_park_low_only(dut.clockWaveform.io_parkLowOnly),
  .clk_in_active(dut.clockWaveform.io_inActive),
  .clk_postamble_words(dut.clockWaveform.io_postambleWords));

// Clock waveform checks run on the real demand and rates of a whole Link
// cycle, with none of the assumptions of mainband_clock_waveform
bind MainbandClockWaveform mainband_clock_waveform_props #(
  .IS_IN_TX_DOMAIN(1'b1)
) u_wire (
  .clk(clock), .rst(reset), .tx_demand(io_txDemand),
  .burst_groups(io_burstGroups),
  .analog_ready(io_analogReady), .continuous(io_continuous),
  .quarter_rate(io_quarterRate), .in_active(io_inActive),
  .park_low_only(io_parkLowOnly),
  .postamble_words(io_postambleWords),
  .drivers_off(MainbandTxDomainView.u_fv.rules_suspended),
  .drop_burst(io_dropBurst), .clk_p(io_clkP),
  .clk_n(io_clkN), .in_idle(io_inIdle), .predrive_word(io_predriveWord),
  .owes_postamble(io_owesPostamble),
  .tx_last_bit({
    io_txLastBit_15, io_txLastBit_14, io_txLastBit_13, io_txLastBit_12,
    io_txLastBit_11, io_txLastBit_10, io_txLastBit_9, io_txLastBit_8,
    io_txLastBit_7, io_txLastBit_6, io_txLastBit_5, io_txLastBit_4,
    io_txLastBit_3, io_txLastBit_2, io_txLastBit_1, io_txLastBit_0}),
  .park_level({
    io_parkLevel_15, io_parkLevel_14, io_parkLevel_13, io_parkLevel_12,
    io_parkLevel_11, io_parkLevel_10, io_parkLevel_9, io_parkLevel_8,
    io_parkLevel_7, io_parkLevel_6, io_parkLevel_5, io_parkLevel_4,
    io_parkLevel_3, io_parkLevel_2, io_parkLevel_1, io_parkLevel_0}));

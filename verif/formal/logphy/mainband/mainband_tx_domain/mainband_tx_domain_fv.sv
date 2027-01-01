// Checks what mainband_tx_controller assumes of the TX clock domain. Also
// checks that one byte of one transfer reaches its lane from RDI, in any Active
// of a Link that trains, retrains to another rate or lane map and returns to
// Active.

module mainband_tx_domain_fv
  import verif_cfg_pkg::*;
  import spec_lfsr_pkg::*;
#(
  localparam int GROUPS_PER_WORD = SER_RATIO / 8,
  localparam int BYTE_INDEX_WIDTH = $clog2(N_BYTES),
  localparam int LANE_INDEX_WIDTH = $clog2(N_LANES)
) (
  input logic clk,
  input logic rst,
  input logic ctrl_mainbandActive,
  input logic ctrl_isActive,
  input logic ctrl_inLinkInit,
  input logic ctrl_inPatternState,
  input logic ctrl_rxClkCalSendFwClkPattern,
  input logic ctrl_rxClkCalSendTrkPattern,
  input logic ctrl_scramblerResetLfsr,
  input logic ctrl_stallDrain,
  input logic ctrl_trdyEnable,
  input logic ctrl_continuous,
  input logic ctrl_txTrackPattern,
  input logic ctrl_quarterRate,
  input logic [2:0] ctrl_localTxFunctionalLanes,
  input logic ctrl_negotiatedBy8,
  input logic ctrl_laneReversal,
  input logic [N_LANES-1:0] ctrl_stuckAtLaneMask,
  input logic ctrl_remoteRxTerminated,
  input logic sep_build,
  input logic ctrl_clockModeTraining,
  input logic [POSTAMBLE_WORDS_W-1:0] ctrl_postambleWords,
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
  input logic lp_irdy,
  input logic lp_valid,
  input logic [N_BYTES*8-1:0] lp_data,
  input logic pl_trdy,
  input logic trdy_open,
  input logic tx_ready,
  input logic tx_valid,
  input logic [SER_RATIO-1:0] tx_vld,
  input logic [SER_RATIO-1:0] tx_clkp,
  input logic [SER_RATIO-1:0] tx_clkn,
  input logic [N_LANES*SER_RATIO-1:0] tx_data,
  input logic [SER_RATIO-1:0] tx_trk,
  input logic word_track,
  input logic scr_step,
  input logic [$clog2(SER_RATIO/8+1)-1:0] scr_groups,
  input logic scr_reset,
  input logic word_valid,
  input logic word_ready,
  input logic word_park,
  input logic word_clear,
  input logic word_active,
  input logic word_offer,
  input logic [N_LANES*SER_RATIO-1:0] word_lfsr,

  // Left unconnected, so the formal tool may take any path of the LTSM and RDI
  // states, and track any transfer and byte
  input logic [2:0] ltsm_state,
  input logic rdi_active,
  input logic start_tracking,
  input logic [BYTE_INDEX_WIDTH-1:0] tracked_byte_index
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Phase-1 toggles every UI at half rate and every 2 UI at quarter rate
  function automatic logic is_clock_toggling(
      logic [SER_RATIO-1:0] clk_word, logic is_quarter_rate);
    for (int i = 1; i < SER_RATIO; i++) begin
      if (is_quarter_rate ? (i >= 2 &&
          clk_word[i] == clk_word[i-2]) : clk_word[i] == clk_word[i-1]) begin
        return 1'b0;
      end
    end
    return 1'b1;
  endfunction

  // The other wire of the clock pair is the complement of Phase-1 at half rate,
  // and Phase-1 delayed by one UI at quarter rate
  function automatic logic is_clock_pair(
      logic [SER_RATIO-1:0] clkp_word, logic [SER_RATIO-1:0] clkn_word,
      logic is_quarter_rate);
    for (int i = 1; i < SER_RATIO; i++) begin
      if (is_quarter_rate ?
          clkn_word[i] != clkp_word[i-1] : clkn_word[i] == clkp_word[i]) begin
        return 1'b0;
      end
    end
    return is_quarter_rate || clkn_word[0] != clkp_word[0];
  endfunction

  // Link environment drives every legal sequence of link states and their
  // signals
  logic out_of_reset, burst_armed, burst_completed, burst_open, drivers_off,
      training_abandoned, rules_suspended, levels_settled;
  logic mode_settled, rate_settled, map_settled, postamble_settled,
      may_be_active;
  logic must_be_active, scrambler_seeded;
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
    .out_of_reset, .burst_completed, .burst_open, .drivers_off,
    .training_abandoned, .rules_suspended, .levels_settled, .mode_settled,
    .rate_settled, .map_settled, .postamble_settled, .may_be_active,
    .must_be_active, .scrambler_seeded, .burst_armed(burst_armed),
    .has_valid(tx_valid && tx_vld != '0), .max_postamble_pending_ui());

  /////////////////////////////////
  // Byte path from RDI to lanes //
  /////////////////////////////////
  // Active lanes for each code of the Standard Package Logical Lane Map
  logic [2:0] log2_active_lanes;
  logic [LANE_INDEX_WIDTH-1:0] first_active_lane;
  always_comb begin
    case (ctrl_localTxFunctionalLanes)
      3'b001: begin
        {log2_active_lanes, first_active_lane} = {3'd3,
            LANE_INDEX_WIDTH'(0)};
      end
      3'b010: begin
        {log2_active_lanes, first_active_lane} = {3'd3,
            LANE_INDEX_WIDTH'(8)};
      end
      3'b100: begin
        {log2_active_lanes, first_active_lane} = {3'd2,
            LANE_INDEX_WIDTH'(0)};
      end
      3'b101: begin
        {log2_active_lanes, first_active_lane} = {3'd2,
            LANE_INDEX_WIDTH'(4)};
      end
      default: begin
        {log2_active_lanes, first_active_lane} = {3'd4,
            LANE_INDEX_WIDTH'(0)};
      end
    endcase
  end

  // Reversal mirrors the data lanes within the module, or within the lower 8
  // for a x8 Link
  function automatic logic [LANE_INDEX_WIDTH-1:0] reversed_lane(
      logic [LANE_INDEX_WIDTH-1:0] lane_index, logic is_reversed,
      logic is_x8_link);
    int reversal_width;
    reversal_width = is_x8_link ? 8 : N_LANES;
    return (is_reversed &&
        int'(lane_index) < reversal_width) ?
        LANE_INDEX_WIDTH'(reversal_width - 1 - int'(lane_index)) : lane_index;
  endfunction

  // Adapter holds an offer until it is accepted, so counting starts when an
  // offer first appears. Outside Active the domain and the RDI controller both
  // close their gate on the offer. A transfer that the gate cuts for LinkError
  // is lost until the domain clears, and nothing is pending with the drivers
  // off.
  logic offer, offer_seen_q, new_offer, tx_word_accepted, offer_withdrawn,
      offer_withdrawn_q, transfer_dropped;
  assign transfer_dropped = word_clear || drivers_off ||
      (offer_withdrawn || offer_withdrawn_q) && !trdy_open;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      offer_withdrawn_q <= 1'b0;
    end else begin
      offer_withdrawn_q <= (offer_withdrawn ||
          offer_withdrawn_q) && !word_clear;
    end
  end
  assign offer = lp_irdy && lp_valid && !word_clear && trdy_open;
  assign new_offer = offer && !offer_seen_q;
  assign tx_word_accepted = tx_valid && tx_ready;
  always_ff @(posedge clk) begin
    offer_seen_q <= !rst && offer && !pl_trdy;
  end

  // Valid byte of a data group is 0x0F. Training patterns use the same
  // value but carry no RDI data.
  logic [GROUPS_PER_WORD-1:0] group_has_data;
  always_comb begin
    for (int g = 0; g < GROUPS_PER_WORD; g++) begin
      group_has_data[g] = tx_word_accepted && word_active &&
          tx_vld[8*g +: 8] == 8'h0F;
    end
  end

  // Data groups of offered transfers that aren't yet on the lanes
  logic [15:0] groups_pending_q, groups_pending;
  logic [$clog2(GROUPS_PER_WORD+1)-1:0] data_groups_sent;
  assign data_groups_sent = $countones(group_has_data);
  assign groups_pending = groups_pending_q +
    (new_offer ? 16'(N_BYTES) >> log2_active_lanes : 16'd0);
  always_ff @(posedge clk) begin
    groups_pending_q <= rst ||
        transfer_dropped ? 16'd0 : groups_pending - data_groups_sent;
  end

  // Spec LFSR of each logical lane starts from its seed at LINKINIT and
  // advances one byte per data group on the lanes, matching how the remote die
  // descrambles. A training burst takes over the scrambler, and LINKINIT
  // follows the last burst.
  logic spec_lfsr_seeded;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) spec_lfsr_seeded <= 1'b0;
    else if (ctrl_scramblerResetLfsr) spec_lfsr_seeded <= 1'b1;
    else if (burst_armed) spec_lfsr_seeded <= 1'b0;
  end
  logic [N_LANES*SER_RATIO-1:0] spec_lfsr_bits;
  for (genvar lane_index = 0; lane_index < N_LANES; lane_index++) begin : g_spec
    logic [22:0] spec_state;
    logic [22:0] spec_state_ui[SER_RATIO+1];
    assign spec_state_ui[0] = spec_state;
    for (genvar u = 0; u < SER_RATIO; u++) begin : g_ui
      assign spec_state_ui[u+1] = spec_ui(spec_state_ui[u]);
      assign spec_lfsr_bits[lane_index*SER_RATIO + u] = spec_state_ui[u][22];
    end
    always_ff @(posedge clk) begin
      if (rst || ctrl_scramblerResetLfsr) spec_state <= SEED[lane_index % 8];
      else spec_state <= spec_state_ui[8 * data_groups_sent];
    end
  end

  // Tracked byte. `groups_ahead` counts the data groups sent before it.
  logic tracking_q, tracked_byte_sent_q, tracking_starts, tracking;
  logic [15:0] groups_ahead_q, groups_ahead;
  logic [7:0] tracked_byte_q, tracked_byte;
  assign tracking_starts = !tracking_q && !tracked_byte_sent_q &&
      start_tracking && new_offer;
  assign tracking = tracking_q || tracking_starts;
  assign groups_ahead = tracking_q ?
      groups_ahead_q :
      groups_pending_q + 16'(tracked_byte_index >> log2_active_lanes);
  assign tracked_byte = tracking_q ?
      tracked_byte_q : lp_data[8*tracked_byte_index +: 8];

  // Byte k is carried on active logical lane k mod width
  logic [LANE_INDEX_WIDTH-1:0] logical_lane, physical_lane;
  logic tracked_byte_on_lane;
  logic [7:0] sent_byte, scrambler_byte;
  assign logical_lane =
      first_active_lane + LANE_INDEX_WIDTH'(tracked_byte_index &
      ((1 << log2_active_lanes) - 1));
  assign physical_lane = reversed_lane(logical_lane, ctrl_laneReversal,
      ctrl_negotiatedBy8);
  always_comb begin
    tracked_byte_on_lane = 1'b0;
    sent_byte = 8'h00;
    scrambler_byte = 8'h00;
    for (int g = 0; g < GROUPS_PER_WORD; g++) begin
      if (group_has_data[g] &&
          $countones(group_has_data & GROUPS_PER_WORD'((1 << g) - 1)) ==
              groups_ahead)
      begin
        // LFSR byte of this group is the next one not yet used
        tracked_byte_on_lane = 1'b1;
        sent_byte = tx_data[physical_lane*SER_RATIO + 8*g +: 8];
        scrambler_byte = spec_lfsr_bits[logical_lane*SER_RATIO +
                        8*$countones(group_has_data &
                            GROUPS_PER_WORD'((1 << g) - 1)) +: 8];
      end
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      tracking_q <= 1'b0;
      tracked_byte_sent_q <= 1'b0;
    end else if (transfer_dropped) begin
      tracking_q <= 1'b0;
      tracked_byte_sent_q <= tracked_byte_sent_q || tracking;
    end else if (tracking) begin
      tracking_q <= !tracked_byte_on_lane;
      tracked_byte_sent_q <= tracked_byte_on_lane;
      groups_ahead_q <= groups_ahead - data_groups_sent;
      tracked_byte_q <= tracked_byte;
    end
  end

  /////////////////
  // Assumptions //
  /////////////////
  // The gate changes only after its copy in this domain has followed
  // (rdi_controller `assert_rdi_trdy_gate_gate_waits_for_echo`)
  assume_mainband_tx_domain_gate_moves_after_copy: assume property (
      out_of_reset && $changed(ctrl_trdyEnable) |->
        $past(ctrl_trdyEnable) == $past(trdy_open)
  );

  // RDI status at the Adapter. The domain drops its Active before the
  // status changes when a word is lost or a timer expires. RDI leaves Active
  // only after the gate and its copy are closed, and the gate opens only in
  // Active or for a drain (rdi_controller
  // `assert_rdi_trdy_gate_gate_closed_before_state_exit`,
  // `assert_rdi_ctrl_gate_opens_only_active_or_drain`).
  assume_mainband_tx_domain_active_follows_rdi: assume property (
      ctrl_mainbandActive |-> $past(rdi_active)
  );

  // RDI reaches Active in LINKINIT, before the LTSM enters ACTIVE, and the
  // domain Active falls only once during that time (rdi_controller
  // `assert_rdi_ctrl_rdi_active_only_before_ltsm_active`, logical_phy
  // `assert_logical_phy_tx_active_falls_once`)
  assume_mainband_tx_domain_rdi_active_before_ltsm: assume property (
      out_of_reset && $rose(rdi_active) |-> !ctrl_isActive
  );
  logic active_fell_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      active_fell_q <= 1'b0;
    end else begin
      active_fell_q <= rdi_active && ctrl_isActive &&
        (active_fell_q || $fell(ctrl_mainbandActive) &&
          $past(rdi_active && ctrl_isActive));
    end
  end

  assume_mainband_tx_domain_active_falls_once: assume property (
      active_fell_q |-> !ctrl_mainbandActive
  );

  assume_mainband_tx_domain_rdi_exit_with_gate_shut: assume property (
      out_of_reset && $fell(rdi_active) |-> !ctrl_trdyEnable && !trdy_open
  );

  assume_mainband_tx_domain_gate_opens_in_active_or_drain: assume property (
      out_of_reset && $rose(ctrl_trdyEnable) |->
        rdi_active || ctrl_stallDrain || $past(ctrl_stallDrain)
  );

  // Gate closes in Active on an acked stall or for LinkError. Its copy lags
  // only in the separate clock build, where prove.tcl covers a late offer.
  rdi_gate_cut_props #(.RDI_IS_DUT(1'b0),
      .GATE_COPY_IS_DELAYED(1'b0)) u_gate_cut (
    .clk, .rst, .active(ctrl_mainbandActive), .offer(lp_irdy && lp_valid),
    .trdy_enable(ctrl_trdyEnable), .trdy_open, .cut(offer_withdrawn));

  // Word was first offered while the gate was closed and its copy still open
  logic late_offer_withdrawn;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) late_offer_withdrawn <= 1'b0;
    else if (new_offer && !ctrl_trdyEnable && !$past(ctrl_trdyEnable) &&
             ctrl_mainbandActive) late_offer_withdrawn <= 1'b1;
  end

  // Drain starts with the gate closed, and Active follows a drain only after
  // a few cycles (rdi_controller
  // `assert_rdi_ctrl_drain_starts_on_shut_gate`,
  // `assert_rdi_ctrl_drain_apart_from_active`)
  logic [2:0] cycles_since_drain;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) begin
      cycles_since_drain <= '1;
    end else begin
      cycles_since_drain <= ctrl_stallDrain ? '0 :
                                 cycles_since_drain == '1 ?
                                     '1 : cycles_since_drain + 3'd1;
    end
  end

  assume_mainband_tx_domain_drain_starts_gate_shut: assume property (
      out_of_reset && $rose(ctrl_stallDrain) |-> !ctrl_trdyEnable && !trdy_open
  );

  assume_mainband_tx_domain_drain_apart_from_active: assume property (
      ctrl_mainbandActive |-> cycles_since_drain >= 3'd5
  );

  // Tracked byte index is fixed in each trace
  assume_mainband_tx_domain_byte_index_fixed: assume property (
      $stable(tracked_byte_index)
  );

  // Adapter holds an offer and its data until pl_trdy, which the Adapter
  // target proves. It may drop both once RDI shows that Active has ended, which
  // the domain copy shows one crossing later, but no sooner.
  adapter_to_rdi_tx_props #(.ADAPTER_IS_DUT(1'b0), .W(N_BYTES*8)) u_adapter (
    .clk, .rst, .lp_irdy, .lp_valid, .lp_data, .pl_trdy,
    .clear(!rdi_active));

  // Offer that is still held after the domain drops Active, and an offer
  // that drops together with RDI Active while the copy of Active is still high
  cover_mainband_tx_domain_offer_outlasts_active: cover property (
      $fell(ctrl_mainbandActive) && rdi_active && lp_irdy && lp_valid &&
      trdy_open
  );

  cover_mainband_tx_domain_offer_dropped_with_rdi: cover property (
      $fell(rdi_active) && !word_clear && $past(lp_irdy && lp_valid) &&
      !(lp_irdy && lp_valid)
  );

  ////////////////
  // Assertions //
  ////////////////
  // The domain Active follows the RDI and LTSM Active, one crossing later
  assert_mainband_tx_domain_active_follows_in_time: assert property (
      (must_be_active |-> word_active) and (word_active |-> may_be_active)
  );

  assert_mainband_tx_domain_lfsr_held_on_stall: assert property (
      word_valid && !word_ready |-> !scr_step && !scr_reset
  );

  assert_mainband_tx_domain_lfsr_steps_only_on_send: assert property (
      scr_step && word_active |-> word_valid && word_ready
  );

  assert_mainband_tx_domain_lfsr_steps_whole_word: assert property (
      word_active |-> 32'(scr_groups) == SER_RATIO / 8
  );

  assert_mainband_tx_domain_no_lfsr_reset_in_active: assert property (
      word_active |-> !scr_reset
  );

  assert_mainband_tx_domain_sent_word_reaches_lanes: assert property (
      word_valid && word_ready |-> tx_valid && tx_ready
  );

  // Word is sent only with a clock that toggles at rate, never in place of
  // the pre-drive word, whose clock is still gated so that nothing is sampled
  assert_mainband_tx_domain_sent_word_clocked: assert property (
      word_valid && word_ready && !drivers_off |->
        is_clock_toggling(tx_clkp, ctrl_quarterRate)
  );

  assert_mainband_tx_domain_sent_word_clock_pair: assert property (
      word_valid && word_ready && !drivers_off |->
        is_clock_pair(tx_clkp, tx_clkn, ctrl_quarterRate)
  );

  // mainband_tx_controller assumes that clear is high exactly outside Active
  assert_mainband_tx_domain_clear_outside_active: assert property (
      word_clear == !word_active
  );

  assert_mainband_tx_domain_park_only_idle: assert property (
      word_park |-> word_active && !(word_valid && word_ready)
  );

  // Level of each data lane during a word without data
  for (genvar p = 0; p < N_LANES; p++) begin : g_idle
    wire [LANE_INDEX_WIDTH-1:0] source_lane =
        reversed_lane(LANE_INDEX_WIDTH'(p), ctrl_laneReversal,
                                                            ctrl_negotiatedBy8);
    wire lane_in_use = source_lane >= first_active_lane &&
      int'(source_lane) < int'(first_active_lane) + (1 << log2_active_lanes);
    idle_data_props #(.SER_RATIO(SER_RATIO)) u_idle (
      .clk, .rst, .sent(tx_word_accepted && word_active && !drivers_off &&
          map_settled),
      .held_low(tx_word_accepted && !word_active ||
          drivers_off), .idle(tx_vld == '0),
      .terminated(ctrl_remoteRxTerminated), .quarter_rate(ctrl_quarterRate),
      .lane_on(lane_in_use && !ctrl_stuckAtLaneMask[p]),
      .word(tx_data[p*SER_RATIO +: SER_RATIO]));
  end

  // Track is in phase with Phase-1 of the forwarded clock and never runs
  // without it. Outside the pattern it holds a level.
  logic track_toggling;
  assign track_toggling = tx_trk != '0 && tx_trk != '1;

  assert_mainband_tx_domain_track_in_phase: assert property (
      track_toggling && word_active && tx_word_accepted && !drivers_off |->
          tx_trk == tx_clkp
  );

  assert_mainband_tx_domain_track_runs_with_data: assert property (
      word_track && word_active && tx_word_accepted && tx_vld != '0 &&
          !drivers_off |->
        track_toggling
  );

  // Once a recalibration requests Track, it runs in every word until the
  // request ends, with or without data, whether the clock was parked or free
  // running. The spec gives no start time, so TRACK_START_WORDS is a limit of
  // this checker. It allows for the crossing and for the low word sent to a
  // terminated remote die.
  localparam int TRACK_START_WORDS = 8;
  logic [$clog2(TRACK_START_WORDS+1)-1:0] words_since_track_request;
  logic free_running_seen_q;
  wire track_requested = ctrl_txTrackPattern && ctrl_continuous;
  wire track_required = words_since_track_request ==
      ($bits(words_since_track_request))'(TRACK_START_WORDS);
  always_ff @(posedge clk) begin
    if (rst || !track_requested || !word_active || drivers_off) begin
      words_since_track_request <= '0;
    end else if (tx_word_accepted && !track_required) begin
      words_since_track_request <= words_since_track_request + 1'b1;
    end
  end

  assert_mainband_tx_domain_track_runs_while_requested: assert property (
      track_requested && track_required && word_active && tx_word_accepted &&
          !drivers_off |->
        track_toggling
  );

  // Clock ran without data in free-running mode
  always_ff @(posedge clk) begin
    if (rst || !ctrl_continuous || !word_active) free_running_seen_q <= 1'b0;
    else if (tx_word_accepted && !ctrl_txTrackPattern && tx_vld == '0 &&
             is_clock_toggling(tx_clkp,
                 ctrl_quarterRate)) free_running_seen_q <= 1'b1;
  end

  cover_mainband_tx_domain_track_free_running: cover property (
      free_running_seen_q && track_required && tx_word_accepted &&
          track_toggling && tx_vld == '0
        ##1 (free_running_seen_q && tx_word_accepted && !ctrl_txTrackPattern &&
            !track_toggling) [->1]
  );

  cover_mainband_tx_domain_track_from_parked_clock: cover property (
      word_active && tx_word_accepted && !track_requested &&
          tx_clkp inside {'0, '1}
        ##1 (track_required && tx_word_accepted) [->1] ##0 tx_vld == '0
  );

  // Between patterns Track rests at one level, and the level alternates from
  // one pattern to the next. The change happens during the pattern, so it
  // causes no extra edge. A terminated remote die receives a low level.
  logic track_resting_word, track_ran_q, rest_level_flipped, rest_level_seen_q,
      rest_level_q;

  // On the separate clock build the remote termination level takes a few cycles
  // to cross into the transmit domain
  logic [3:0] termination_stable_q;
  logic termination_settled;
  assign termination_settled = termination_stable_q == '1 &&
      $stable(ctrl_remoteRxTerminated);
  assign track_resting_word = word_active && tx_word_accepted && !drivers_off &&
      !track_toggling;
  always_ff @(posedge clk) begin
    if (rst) begin
      {track_ran_q, rest_level_flipped, rest_level_seen_q, rest_level_q,
          termination_stable_q} <= '0;
    end else begin
      if (tx_word_accepted) track_ran_q <= word_active && track_toggling;
      if (tx_word_accepted && word_active && track_toggling && !track_ran_q) begin
        rest_level_flipped <= !rest_level_flipped;
      end
      if (track_resting_word && !ctrl_remoteRxTerminated &&
          termination_settled) begin
        rest_level_seen_q <= 1'b1;
        rest_level_q <= tx_trk[0] ^ rest_level_flipped;
      end
      termination_stable_q <= {termination_stable_q[2:0],
          $stable(ctrl_remoteRxTerminated)};
    end
  end

  assert_mainband_tx_domain_track_rest_level_alternates: assert property (
      track_resting_word && !ctrl_remoteRxTerminated && termination_settled &&
          rest_level_seen_q |->
        tx_trk == {SER_RATIO{rest_level_q ^ rest_level_flipped}}
  );

  assert_mainband_tx_domain_track_low_when_terminated: assert property (
      track_resting_word && ctrl_remoteRxTerminated && termination_settled |->
          tx_trk == '0
  );

  for (genvar lane_index = 0; lane_index < N_LANES;
       lane_index++) begin : g_stream
    assert_mainband_tx_domain_lfsr_matches_spec: assert property (
        spec_lfsr_seeded |-> word_lfsr[lane_index*SER_RATIO +: SER_RATIO] ==
          spec_lfsr_bits[lane_index*SER_RATIO +: SER_RATIO]
    );
  end

  assert_mainband_tx_domain_lfsr_seeded_before_active: assert property (
      word_active |-> spec_lfsr_seeded
  );

  // Each byte is sent on its lane and group, scrambled with the spec sequence
  // of that lane
  assert_mainband_tx_domain_byte_on_its_lane: assert property (
      tracking && tracked_byte_on_lane && !drivers_off |->
          (sent_byte ^ scrambler_byte) == tracked_byte
  );

  assert_mainband_tx_domain_no_extra_data: assert property (
      !drivers_off |-> data_groups_sent <= groups_pending
  );

  // Tracked byte is always sent unless Active ends or a LinkError cuts the
  // transfer
  assert_mainband_tx_domain_byte_arrives: assert property (
      tracking_q |-> s_eventually tracked_byte_sent_q
  );

  // Tracked byte in a second Active, after a retrain changed the rate or
  // the lane map
  logic retrain_rate_changed_q, retrain_map_changed_q;
  always_ff @(posedge clk or posedge rst) begin
    if (rst) {retrain_rate_changed_q, retrain_map_changed_q} <= '0;
    else if (must_be_active && u_link.was_active && u_link.retrain_seen) begin
      retrain_rate_changed_q <= u_link.rate_differs;
      retrain_map_changed_q <= u_link.lane_map_differs;
    end
  end

  cover_mainband_tx_domain_byte_after_rate_change: cover property (
      retrain_rate_changed_q && word_active && tracking && tracked_byte_on_lane
  );

  cover_mainband_tx_domain_byte_after_map_change: cover property (
      retrain_map_changed_q && word_active && tracking && tracked_byte_on_lane
  );

  // Last byte, on a reversed x8 Link and on a degraded x16
  cover_mainband_tx_domain_last_byte: cover property (
      tracking && tracked_byte_on_lane &&
          tracked_byte_index == BYTE_INDEX_WIDTH'(N_BYTES - 1)
  );

  cover_mainband_tx_domain_byte_reversed_x8: cover property (
      tracking && tracked_byte_on_lane && ctrl_laneReversal &&
          ctrl_negotiatedBy8 &&
      ctrl_localTxFunctionalLanes == 3'b101
  );

  cover_mainband_tx_domain_byte_on_degraded_link: cover property (
      tracking && tracked_byte_on_lane && ctrl_localTxFunctionalLanes == 3'b010
  );

  // Tracked byte follows other data, so the sequence has already advanced
  cover_mainband_tx_domain_byte_behind_other_data: cover property (
      tracking_q && tracked_byte_on_lane &&
          $past(tracking_q && data_groups_sent != '0) && scrambler_byte != 8'h00
  );

  cover_mainband_tx_domain_track_at_quarter_rate: cover property (
      word_track && word_active && ctrl_quarterRate && tx_word_accepted &&
        tx_vld != '0
  );

  cover_mainband_tx_domain_track_starts_on_parked_clock: cover property (
      word_active && tx_word_accepted && !track_toggling &&
          tx_clkp inside {'0, '1}
        ##1 tx_word_accepted [->1] ##1 tx_word_accepted [->1]
            ##0 word_active && track_toggling
  );

  // Two patterns, each followed by a rest, show both rest levels
  cover_mainband_tx_domain_track_both_rest_levels: cover property (
      track_resting_word && rest_level_seen_q && !ctrl_remoteRxTerminated &&
          tx_trk == '1
        ##1 (track_resting_word && !ctrl_remoteRxTerminated &&
            tx_trk == '0) [->1]
  );

  cover_mainband_tx_domain_track_rest_across_retrain: cover property (
      track_resting_word && rest_level_seen_q && !ctrl_remoteRxTerminated &&
          tx_trk == '1
        ##1 (!word_active) [->1]
        ##1 (track_resting_word && !ctrl_remoteRxTerminated &&
            tx_trk == '1) [->1]
  );

  cover_mainband_tx_domain_parked_word: cover property (
      word_park && word_valid
  );

  // RDI closes the gate between two words for a stall and reopens it on return
  // to Active, so no word is lost or duplicated
  assert_mainband_tx_domain_gate_shuts_between_words: assert property (
      ctrl_mainbandActive && rdi_active && !trdy_open && !transfer_dropped |->
        groups_pending_q == '0
  );
  logic gate_reopened_q;
  always_ff @(posedge clk) begin
    gate_reopened_q <= !rst && !transfer_dropped && ctrl_mainbandActive &&
        rdi_active &&
      (gate_reopened_q || $rose(trdy_open) && $past(ctrl_mainbandActive, 2));
  end

  cover_mainband_tx_domain_byte_after_stall: cover property (
      gate_reopened_q && tracking_starts
          ##[0:20] gate_reopened_q && tracked_byte_on_lane
  );

  cover_mainband_tx_domain_stalled_word: cover property (
      word_valid && !word_ready
  );

  cover_mainband_tx_domain_sent_word: cover property (word_valid && word_ready);

  // Controller interface that the domain guarantees and
  // mainband_tx_controller assumes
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

  // Reversal code of one Link width is never used with the other width
  // while data reaches the lanes
  wire reversed_data_word = word_valid && word_ready && word_active &&
      !drivers_off &&
    dut.txController.io_compose_laneReversal;
  wire reversal_x8_link = dut.txController.io_ctrl_negotiatedBy8;
  wire [2:0] reversal_width_code =
      dut.txController.io_ctrl_localTxFunctionalLanes;

  assert_mainband_tx_domain_reversal_code_fits_x8: assert property (
      reversed_data_word && reversal_x8_link |-> reversal_width_code != 3'b011
  );

  cover_mainband_tx_domain_reversal_x8: cover property (
      reversed_data_word && reversal_x8_link && reversal_width_code == 3'b001
  );

  assert_mainband_tx_domain_reversal_code_fits_x16: assert property (
      reversed_data_word && !reversal_x8_link |->
          !(reversal_width_code inside {3'b100, 3'b101})
  );

  cover_mainband_tx_domain_reversal_x16: cover property (
      reversed_data_word && !reversal_x8_link && reversal_width_code == 3'b011
  );

endmodule

bind MainbandTxDomainView mainband_tx_domain_fv u_fv (
  .ltsm_state(), .rdi_active(), .start_tracking(), .tracked_byte_index(), .*);

bind MainbandTxDomainView tx_clock_settings_props u_settings (
  .clk, .rst, .sep_build, .active(ctrl_mainbandActive),
  .clock_mode_training(ctrl_clockModeTraining),
  .park_low_only(ctrl_parkLowOnly), .postamble_words(ctrl_postambleWords),
  .clk_park_low_only(dut.clockWaveform.io_parkLowOnly),
  .clk_in_active(dut.clockWaveform.io_inActive),
  .clk_postamble_words(dut.clockWaveform.io_postambleWords));

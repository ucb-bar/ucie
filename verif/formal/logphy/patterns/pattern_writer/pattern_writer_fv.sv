// Checks every UI that the pattern writer sends against the patterns of the
// spec.

module pattern_writer_fv
  import verif_cfg_pkg::*;
#(
  // Fits a burst and its idle in UI, and one more word
  localparam int UI_COUNT_WIDTH = 18
) (
  input logic clk,
  input logic rst,
  input logic req_valid,
  input logic req_ready,
  input logic [1:0] req_type,
  input logic burst_enable,
  input logic [15:0] burst_count,
  input logic [15:0] idle_count,
  input logic [15:0] iteration_count,
  input logic quarter_rate,
  input logic complete,
  input logic stop,
  input logic out_valid,
  input logic out_ready,
  input logic [N_LANES*SER_RATIO-1:0] out_data,
  input logic [SER_RATIO-1:0] out_vld,
  input logic [SER_RATIO-1:0] out_clkp,
  input logic [SER_RATIO-1:0] out_clkn,
  input logic [SER_RATIO-1:0] out_trk,
  input logic drives_valid,
  input logic [SER_RATIO/8-1:0] burst_groups,
  input logic [N_LANES*SER_RATIO-1:0] lfsr_pattern,
  input logic lfsr_increment,
  input logic [$clog2(SER_RATIO/8+1)-1:0] lfsr_groups,
  input logic lfsr_reset,
  input logic lfsr_active
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [1:0] TYPE_CLOCK_REPAIR = 2'd0, TYPE_VALTRAIN = 2'd1,
      TYPE_PER_LANE_ID = 2'd2,
                         TYPE_LFSR = 2'd3;
  localparam int SER_RATIO_LOG2 = $clog2(SER_RATIO);

  // Clock repair sends 16 clock cycles and then 8 cycles low, bit 0 first
  localparam logic [47:0] CLOCK_REPAIR_PATTERN = 48'h0000_5555_5555;

  // VALTRAIN is four 1s and then four 0s
  localparam logic [7:0] VALTRAIN_WORD = 8'h0F;

  // Per Lane ID word is 0101, the Lane ID from bit 0, and 0101
  function automatic logic [15:0] per_lane_id(int lane);
    return {4'b1010, 8'(lane), 4'b1010};
  endfunction

  // Regular training sends 128 iterations, or 4K UI of LFSR
  function automatic logic [UI_COUNT_WIDTH-1:0] regular_training_ui(
      logic [1:0] ui_offset);
    case (ui_offset)
      TYPE_CLOCK_REPAIR:  return UI_COUNT_WIDTH'(128 * 48);
      TYPE_VALTRAIN:  return UI_COUNT_WIDTH'(128 * 8);
      TYPE_PER_LANE_ID:  return UI_COUNT_WIDTH'(128 * 16);
      default: return UI_COUNT_WIDTH'(4096);
    endcase
  endfunction

  logic req_accepted, word_sent;
  assign req_accepted = req_valid && req_ready;
  assign word_sent = out_valid && out_ready;

  // Burst is Burst Count UI of pattern followed by Idle Count UI of 0,
  // repeated Iteration Count times. Continuous mode sends Burst Count UI once.
  // Clock repair has no code in a start request, so neither mode applies to it.
  //
  // This design sends only bursts of whole Valid groups and whole Lane IDs. The
  // idle between them has to fill the rest of a burst's last word.
  logic req_is_burst, req_sendable_as_named, burst_count_sendable,
      count_sets_length, idle_fills_last_word;
  logic [UI_COUNT_WIDTH-1:0] req_pattern_ui, frame_ui;
  assign req_is_burst = burst_enable && req_type != TYPE_CLOCK_REPAIR;
  assign burst_count_sendable = burst_count != 0 && burst_count[2:0] == 0 &&
                    (req_type != TYPE_PER_LANE_ID || burst_count[3:0] == 0);
  assign idle_fills_last_word = iteration_count == 1 ||
      burst_count % SER_RATIO == 0 ||
                   burst_count % SER_RATIO + 32'(idle_count) >= SER_RATIO;
  assign req_sendable_as_named = burst_count_sendable && iteration_count != 0 &&
      idle_fills_last_word;

  // Continuous pattern has at least the UI that its count states. Valid is
  // sent in whole frames and a Lane ID takes two frames, so the last frame or
  // ID is completed. A count smaller than that is not a length, and the length
  // of the state applies.
  assign frame_ui = req_type == TYPE_PER_LANE_ID ?
      UI_COUNT_WIDTH'(16) : UI_COUNT_WIDTH'(8);
  assign count_sets_length = req_type != TYPE_CLOCK_REPAIR &&
                      (burst_enable ||
                          UI_COUNT_WIDTH'(burst_count) >= frame_ui);
  assign req_pattern_ui = !count_sets_length ? regular_training_ui(req_type) :
                  burst_enable ? UI_COUNT_WIDTH'(burst_count) :
                  (UI_COUNT_WIDTH'(burst_count) + frame_ui - 1'b1) &
                      ~(frame_ui - 1'b1);

  // What the writer crossing assumes of the writer
  pattern_writer_engine_props #(.ENGINE_IS_DUT(1'b1)) u_engine (
    .clk, .rst, .start(req_valid), .ready(req_ready), .complete,
    .stop, .acceptable(!req_is_burst || req_sendable_as_named));

  // Reference transmitter that counts UI. word_start_ui is the position of the
  // word's first UI in a burst and its idle.
  logic pattern_active, is_last_word;
  logic [1:0] active_type;
  logic [UI_COUNT_WIDTH-1:0] burst_ui, burst_period_ui, word_start_ui,
      word_end_ui;
  logic [15:0] bursts_pending;
  assign word_end_ui = word_start_ui + UI_COUNT_WIDTH'(SER_RATIO);

  // Short last burst can be entirely in the word in which the idle before it
  // ends
  assign is_last_word = pattern_active &&
      (bursts_pending == 1 && word_end_ui >= burst_ui ||
                                bursts_pending == 2 &&
                                    word_end_ui >= burst_period_ui + burst_ui);

  always_ff @(posedge clk) begin
    if (rst || stop) begin
      pattern_active <= 1'b0;
    end else if (req_accepted) begin
      pattern_active <= 1'b1;
      active_type <= req_type;
      word_start_ui <= '0;
      burst_ui <= req_pattern_ui;
      burst_period_ui <= req_pattern_ui + (req_is_burst ?
          UI_COUNT_WIDTH'(idle_count) : '0);
      bursts_pending <= req_is_burst ? iteration_count : 16'd1;
    end else if (word_sent && pattern_active) begin
      pattern_active <= !is_last_word;
      word_start_ui <= word_end_ui >= burst_period_ui ?
          word_end_ui - burst_period_ui : word_end_ui;
      if (word_end_ui >= burst_period_ui) begin
        bursts_pending <= bursts_pending - 1'b1;
      end
    end
  end

  // Clock continues through the idle. Its position in the pattern is
  // counted modulo 48.
  logic [5:0] clock_pattern_ui;
  logic [6:0] next_clock_pattern_ui;
  assign next_clock_pattern_ui = 7'(clock_pattern_ui) + 7'(SER_RATIO);
  always_ff @(posedge clk) begin
    if (req_accepted) clock_pattern_ui <= '0;
    else if (word_sent && pattern_active) begin
      clock_pattern_ui <= 6'(next_clock_pattern_ui >= 48 ?
          next_clock_pattern_ui - 7'd48 : next_clock_pattern_ui);
    end
  end

  // LFSR delivers one word at a time and is held during the idle. A word
  // that starts inside an output word ends in the next one, so it is kept.
  logic [N_LANES*SER_RATIO-1:0] lfsr_carried_word;
  logic [SER_RATIO-1:0] ui_in_burst, ui_carried_over, ui_starts_lfsr_word;

  // Idle that another burst follows
  logic [SER_RATIO-1:0] ui_in_idle_gap;
  logic lfsr_word_started, lfsr_word_ends_burst;
  assign lfsr_word_started = pattern_active && ui_starts_lfsr_word != '0;
  always_ff @(posedge clk) begin
    if (word_sent && lfsr_word_started) lfsr_carried_word <= lfsr_pattern;
  end

  logic [N_LANES*SER_RATIO-1:0] expected_data;
  logic [SER_RATIO-1:0] expected_valid, expected_clkp, expected_clkn,
      expected_trk;
  logic [SER_RATIO-1:0] ui_starts_last_word;
  assign lfsr_word_ends_burst = ui_starts_last_word != '0;
  logic [SER_RATIO-1:0][31:0] ui_lfsr_taken;
  logic [31:0] lfsr_ui_taken;
  always_comb begin
    lfsr_ui_taken = '0;
    for (int i = 0; i < SER_RATIO; i++) lfsr_ui_taken |= ui_lfsr_taken[i];
  end
  for (genvar i = 0; i < SER_RATIO; i++) begin : g_ui
    logic [UI_COUNT_WIDTH-1:0] ui_offset, burst_ui_index;
    logic in_next_burst;

    // Position of this UI in its burst, which may be the next burst
    assign ui_offset = word_start_ui + UI_COUNT_WIDTH'(i);
    assign in_next_burst = ui_offset >= burst_period_ui;
    assign burst_ui_index = in_next_burst ?
        ui_offset - burst_period_ui : ui_offset;
    assign ui_in_burst[i] = burst_ui_index < burst_ui && (!in_next_burst ||
        bursts_pending != 1);
    assign ui_in_idle_gap[i] = !ui_in_burst[i] &&
        bursts_pending > 16'(in_next_burst) + 16'd1;
    assign ui_carried_over[i] = ui_in_burst[i] &&
        burst_ui_index[SER_RATIO_LOG2-1:0] > SER_RATIO_LOG2'(i);
    assign ui_starts_lfsr_word[i] = ui_in_burst[i] &&
        burst_ui_index[SER_RATIO_LOG2-1:0] == 0;
    assign ui_starts_last_word[i] = ui_starts_lfsr_word[i] &&
        bursts_pending == 16'(in_next_burst) + 16'd1 &&
                        burst_ui_index + UI_COUNT_WIDTH'(SER_RATIO) >= burst_ui;

    // Burst uses all UI of the LFSR word that starts here, or only the rest
    // of its own UI
    wire [UI_COUNT_WIDTH-1:0] burst_ui_remaining = burst_ui - burst_ui_index;
    assign ui_lfsr_taken[i] = !ui_starts_lfsr_word[i] ? '0 :
      burst_ui_remaining >= UI_COUNT_WIDTH'(SER_RATIO) ?
          32'(SER_RATIO) : 32'(burst_ui_remaining);

    logic [6:0] clock_ui_index;
    logic clock_repair_bit, phase1_bit, phase2_bit;
    assign clock_ui_index = 7'(clock_pattern_ui) + 7'(i);
    assign clock_repair_bit = CLOCK_REPAIR_PATTERN[clock_ui_index >= 48 ?
        clock_ui_index - 7'd48 : clock_ui_index];

    // Phase-1 starts high, and Phase-2 is one UI later
    assign phase1_bit = quarter_rate ?
        clock_ui_index[1] == 1'b0 : clock_ui_index[0] == 1'b0;
    assign phase2_bit = quarter_rate ?
        clock_ui_index[1] != clock_ui_index[0] : clock_ui_index[0];
    assign expected_valid[i] = active_type != TYPE_CLOCK_REPAIR &&
        ui_in_burst[i] && VALTRAIN_WORD[burst_ui_index[2:0]];
    assign expected_clkp[i] = active_type == TYPE_CLOCK_REPAIR ?
        clock_repair_bit : phase1_bit;
    assign expected_clkn[i] = active_type == TYPE_CLOCK_REPAIR ?
        clock_repair_bit : phase2_bit;
    assign expected_trk[i] = active_type == TYPE_CLOCK_REPAIR ?
        clock_repair_bit : 1'b0;
    for (genvar lane_idx = 0; lane_idx < N_LANES; lane_idx++) begin : g_lane
      localparam logic [15:0] PER_LANE_ID_WORD = per_lane_id(lane_idx);
      logic [SER_RATIO-1:0] lane_lfsr_word;
      assign lane_lfsr_word = ui_carried_over[i] ?
          lfsr_carried_word[lane_idx*SER_RATIO +: SER_RATIO]
                                     : lfsr_pattern[lane_idx*SER_RATIO +:
                                         SER_RATIO];
      assign expected_data[lane_idx*SER_RATIO + i] = ui_in_burst[i] && (
        active_type == TYPE_PER_LANE_ID ?
            PER_LANE_ID_WORD[burst_ui_index[3:0]] :
        active_type == TYPE_LFSR ?
            lane_lfsr_word[burst_ui_index[SER_RATIO_LOG2-1:0]] : 1'b0);
    end
  end

  /////////////////
  // Assumptions //
  /////////////////
  // The TX side always accepts the next word at some time
  assume_pattern_writer_ready_eventually: assume property (
      s_eventually out_ready
  );

  // Scrambler advances only on request
  assume_pattern_writer_lfsr_stable_without_step: assume property (
      !lfsr_increment && !lfsr_reset |=> $stable(lfsr_pattern)
  );

  ////////////////
  // Assertions //
  ////////////////
  // A stop ends the pattern immediately
  assert_pattern_writer_valid_while_running: assert property (
      out_valid == pattern_active
  );

  assert_pattern_writer_no_req_while_running: assert property (
      req_ready |-> !pattern_active
  );

  // Burst that cannot be sent as requested is refused
  assert_pattern_writer_unsendable_burst_refused: assert property (
      req_valid && req_is_burst && !req_sendable_as_named |-> !req_ready
  );

  assert_pattern_writer_idle_accepts_req: assert property (
      req_valid && !pattern_active && (!req_is_burst || req_sendable_as_named) |->
          req_ready
  );

  cover_pattern_writer_accept_continuous: cover property (
      req_valid && req_ready && !req_is_burst
  );

  cover_pattern_writer_accept_burst: cover property (
      req_valid && req_ready && req_is_burst && req_sendable_as_named
  );

  for (genvar lane_idx = 0; lane_idx < N_LANES; lane_idx++) begin : g_data
    assert_pattern_writer_data_matches_reference: assert property (
        pattern_active |-> out_data[lane_idx*SER_RATIO +: SER_RATIO] ==
          expected_data[lane_idx*SER_RATIO +: SER_RATIO]
    );
  end

  assert_pattern_writer_valid_lane_matches_reference: assert property (
      pattern_active |-> out_vld == expected_valid
  );

  // Clock keeps its position through the idle. Its level in the idle
  // follows from the groups that a burst reaches, and mainband_clock_waveform
  // checks it.
  assert_pattern_writer_clock_matches_reference: assert property (
      pattern_active |-> out_clkp == expected_clkp && out_clkn == expected_clkn &&
        out_trk == expected_trk
  );

  // Clock idles for a multiple of 8 UI and is low immediately before a
  // burst. An idle of another length cannot meet both rules, so the clock
  // continues through it.
  logic clock_runs_through_idle;
  always_ff @(posedge clk) begin
    if (req_accepted) begin
      clock_runs_through_idle <= req_is_burst && idle_count[2:0] != '0;
    end
  end
  for (genvar group_idx = 0; group_idx < SER_RATIO / 8;
       group_idx++) begin : g_group
    assert_pattern_writer_burst_groups_match: assert property (
        pattern_active |-> burst_groups[group_idx] ==
          (ui_in_burst[group_idx*8 +: 8] != '0 ||
              clock_runs_through_idle && ui_in_idle_gap[group_idx*8 +: 8] != '0)
    );

    // Stopped clock requires an idle that starts and ends on a group boundary
    assert_pattern_writer_idle_is_whole_groups: assert property (
        pattern_active && !clock_runs_through_idle |->
            ui_in_burst[group_idx*8 +: 8] inside {'0, '1}
    );
  end

  assert_pattern_writer_complete_on_last_word: assert property (
      complete == (word_sent && is_last_word)
  );

  // Stalled word is held while the rate is stable. The rate is free here. The
  // LTSM (link_training_sm) holds it throughout a run, except across RESET,
  // when the Transmitters are off.
  assert_pattern_writer_stalled_word_held: assert property (
      out_valid && !out_ready && !stop |=> out_valid &&
        ($stable(quarter_rate) ->
           $stable({out_data, out_vld, out_clkp, out_clkn, out_trk}))
  );

  // Every word advances within its burst or to the next burst, so every pattern
  // ends. The tool did not prove a plain liveness assertion, so progress is
  // stated this way.
  assert_pattern_writer_word_makes_progress: assert property (
      word_sent && pattern_active |=>
          !pattern_active || bursts_pending < $past(bursts_pending) ||
        bursts_pending == $past(bursts_pending) &&
            word_start_ui > $past(word_start_ui)
  );

  assert_pattern_writer_running_pattern_sends: assert property (
      pattern_active |-> s_eventually (word_sent || stop)
  );

  // Clock repair sends no Valid, so it needs no postamble
  assert_pattern_writer_drives_valid_except_clock_repair: assert property (
      pattern_active |-> drives_valid == (active_type != TYPE_CLOCK_REPAIR)
  );

  assert_pattern_writer_lfsr_reset_at_lfsr_start: assert property (
      lfsr_reset == (req_accepted && req_type == TYPE_LFSR)
  );

  assert_pattern_writer_lfsr_active_while_lfsr_runs: assert property (
      lfsr_active == (pattern_active && active_type == TYPE_LFSR)
  );

  // LFSR steps only when the first UI of its word is sent, and never in the
  // idle
  assert_pattern_writer_lfsr_step_only_on_word_start: assert property (
      lfsr_increment |->
          word_sent && active_type == TYPE_LFSR && lfsr_word_started
  );

  // LFSR steps with every such word, except for the last word of a burst
  assert_pattern_writer_lfsr_step_every_word: assert property (
      word_sent && active_type == TYPE_LFSR && lfsr_word_started &&
          !lfsr_word_ends_burst |-> lfsr_increment
  );

  // LFSR steps by the number of UI that are sent, so the next burst
  // continues immediately after them
  assert_pattern_writer_lfsr_step_by_sent_ui: assert property (
      lfsr_increment |-> 32'(lfsr_groups) * 8 == lfsr_ui_taken
  );

  // Proof helpers that relate the model to the writer's counters. Up to the
  // start of the next burst, the reference is still in the previous one.
  logic [UI_COUNT_WIDTH-1:0] dut_burst_shift_ui, dut_ui_ahead,
      dut_burst_word_ui, dut_last_word_ui;
  logic dut_before_burst;
  assign dut_burst_shift_ui = UI_COUNT_WIDTH'(dut.burstShift);
  assign dut_burst_word_ui =
      (UI_COUNT_WIDTH'(dut.burstLimit) + 1'b1) << SER_RATIO_LOG2;
  assign dut_last_word_ui = UI_COUNT_WIDTH'(dut.uiInLastWord);
  assign dut_before_burst = dut.inIdleSpan ||
                      !dut.sendingTail && dut.cycleCount == 0 &&
                          dut_burst_shift_ui != 0;
  assign dut_ui_ahead = dut_burst_shift_ui +
    (dut.inIdleSpan ?
        UI_COUNT_WIDTH'(dut.idleWordsLeft) << SER_RATIO_LOG2 : '0);

  // These facts hold only together, so they form one rule. The pattern, its
  // lengths, the pending bursts and the position in the burst match those of
  // the writer. The writer is in only one part of the burst.
  assert_pattern_writer_inv_counters: assert property (
      pattern_active == dut.inProgress && (pattern_active ->
        active_type == dut.patternTypeReg && dut.itersLeft != 0 &&
        bursts_pending == dut.itersLeft + 16'(dut_before_burst) &&
        burst_ui == (dut_last_word_ui == 0 ? dut_burst_word_ui
                                    : dut_burst_word_ui -
                                        UI_COUNT_WIDTH'(SER_RATIO) +
                                        dut_last_word_ui) &&
        dut_last_word_ui[2:0] == 0 && burst_period_ui >= burst_ui &&
        clock_runs_through_idle == dut.clockRunsOn &&
        (clock_runs_through_idle || dut_burst_shift_ui[2:0] == 0 &&
                    (dut.itersLeft == 1 || dut.idleCount[2:0] == 0)) &&
        (bursts_pending == 1 ||
            burst_period_ui ==
            dut_burst_word_ui + UI_COUNT_WIDTH'(dut.idleCount)) &&

        word_start_ui < burst_period_ui && word_start_ui + dut_ui_ahead == (
          dut_before_burst ? burst_period_ui :
          dut.sendingTail ?
              dut_burst_word_ui :
              UI_COUNT_WIDTH'(dut.cycleCount) << SER_RATIO_LOG2) &&

        !(dut.inIdleSpan && dut.sendingTail) &&
        (dut.inIdleSpan -> dut.idleWordsLeft != 0) &&
        (dut.sendingTail -> dut_burst_shift_ui != 0 && dut.itersLeft == 1) &&
        dut.cycleCount <= dut.burstLimit &&
        (dut.inIdleSpan || dut.sendingTail -> dut.cycleCount == 0) &&
        (dut_before_burst -> dut_ui_ahead <=
            UI_COUNT_WIDTH'(dut.idleCount) + UI_COUNT_WIDTH'(SER_RATIO)))
  );

  // UI of a burst that did not fit into the previous word and start this one
  logic [SER_RATIO_LOG2:0] carried_ui;
  logic [SER_RATIO_LOG2-1:0] carried_shift;
  logic is_short_last_word;
  assign is_short_last_word = dut.cycleCount == dut.burstLimit &&
      dut_last_word_ui != 0;
  always_ff @(posedge clk) begin
    if (req_accepted) carried_ui <= '0;
    else if (word_sent && pattern_active) begin
      carried_shift <= dut.burstShift;
      carried_ui <= dut.inIdleSpan || dut.sendingTail ? '0 :
        !is_short_last_word ? (SER_RATIO_LOG2+1)'(dut.burstShift) :
        dut_burst_shift_ui + dut_last_word_ui > SER_RATIO
          ? (SER_RATIO_LOG2+1)'(dut_burst_shift_ui + dut_last_word_ui -
              UI_COUNT_WIDTH'(SER_RATIO)) : '0;
    end
  end

  // Carried UI end where the writer's last word of the burst ends, and
  // their number is at most the shift
  assert_pattern_writer_inv_carried_ui: assert property (
      pattern_active |->
          carried_ui == (SER_RATIO_LOG2+1)'(dut.carriedUi) &&
          UI_COUNT_WIDTH'(carried_ui) <= dut_ui_ahead &&
        (carried_ui != 0 -> SER_RATIO_LOG2'(word_start_ui) == -carried_shift &&
                      carried_ui <= (SER_RATIO_LOG2+1)'(carried_shift)) && (
        carried_ui != 0 ?
            word_start_ui + UI_COUNT_WIDTH'(carried_ui) == (dut_before_burst ||
            dut.sendingTail
                      ? burst_ui :
                          UI_COUNT_WIDTH'(dut.cycleCount) << SER_RATIO_LOG2)
                  : !dut.sendingTail &&
                      (dut_before_burst ? word_start_ui >= burst_ui
                                                    : dut_burst_shift_ui == 0))
  );

  // Each UI is a carried UI, a UI of this word, or idle
  for (genvar i = 0; i < SER_RATIO; i++) begin : g_inv_ui
    wire is_carried_ui = i < carried_ui;
    wire is_fresh_ui = !dut.inIdleSpan && !dut.sendingTail &&
        i >= dut.burstShift &&
      (!is_short_last_word ||
          UI_COUNT_WIDTH'(i) < dut_burst_shift_ui + dut_last_word_ui);

    assert_pattern_writer_inv_ui_source: assert property (
        pattern_active |->
            ui_in_burst[i] == (is_carried_ui ||
            is_fresh_ui) && ui_carried_over[i] == is_carried_ui &&
          (ui_in_burst[i] -> g_ui[i].burst_ui_index[SER_RATIO_LOG2-1:0] ==
              SER_RATIO_LOG2'(i) -
            (is_carried_ui ? carried_shift : dut.burstShift))
    );
  end

  // Clock position of the model is the one that belongs to the writer's
  // phase
  localparam logic [5:0] CLOCK_UI_BY_PHASE [3] = '{6'(0), 6'(SER_RATIO % 48),
                                         6'(2 * SER_RATIO % 48)};

  assert_pattern_writer_inv_clock_phase: assert property (
      pattern_active |-> active_type != TYPE_CLOCK_REPAIR ||
        dut.patternPhase < 3 &&
            clock_pattern_ui == CLOCK_UI_BY_PHASE[dut.patternPhase]
  );

  ////////////
  // Covers //
  ////////////
  cover_pattern_writer_clock_repair_complete: cover property (
      complete && active_type == TYPE_CLOCK_REPAIR
  );

  cover_pattern_writer_valtrain_complete: cover property (
      complete && active_type == TYPE_VALTRAIN
  );

  cover_pattern_writer_per_lane_id_complete: cover property (
      complete && active_type == TYPE_PER_LANE_ID
  );

  cover_pattern_writer_lfsr_complete: cover property (
      complete && active_type == TYPE_LFSR
  );

  // Continuous pattern with a length other than that of its state
  logic length_from_count;
  always_ff @(posedge clk) begin
    if (rst) length_from_count <= 1'b0;
    else if (req_accepted) begin
      length_from_count <= !burst_enable && count_sets_length &&
                             req_pattern_ui != regular_training_ui(req_type);
    end
  end

  cover_pattern_writer_count_sets_length: cover property (
      complete && length_from_count
  );

  // Count that ends within a frame, the longest count, and a count shorter
  // than a frame
  logic count_cuts_frame;
  always_ff @(posedge clk) begin
    if (rst) count_cuts_frame <= 1'b0;
    else if (req_accepted) begin
      count_cuts_frame <= !burst_enable && count_sets_length &&
      !burst_count_sendable;
    end
  end

  cover_pattern_writer_count_cuts_frame: cover property (
      complete && count_cuts_frame
  );

  cover_pattern_writer_longest_count: cover property (
      req_accepted && !burst_enable && req_pattern_ui == UI_COUNT_WIDTH'(65536)
  );

  cover_pattern_writer_count_below_frame: cover property (
      req_accepted && !burst_enable && req_type != TYPE_CLOCK_REPAIR &&
          burst_count != 0 &&
        !count_sets_length
  );

  // Idle between two bursts, including one shorter than a word
  cover_pattern_writer_short_burst_gap: cover property (
      word_sent && pattern_active && active_type == TYPE_PER_LANE_ID &&
          bursts_pending != 1 && word_end_ui >= burst_period_ui &&
        burst_period_ui - burst_ui == 4
  );

  // Burst that starts inside a word, and a last word that contains only the
  // end of the last burst
  cover_pattern_writer_burst_starts_inside_word: cover property (
      word_sent && pattern_active && active_type == TYPE_LFSR &&
          ui_starts_lfsr_word != '0 && !ui_starts_lfsr_word[0]
  );

  cover_pattern_writer_last_burst_tail_alone: cover property (
      complete && active_type == TYPE_LFSR && ui_carried_over != '0 &&
          ui_starts_lfsr_word == '0
  );

  cover_pattern_writer_valtrain_quarter_rate: cover property (
      word_sent && quarter_rate && active_type == TYPE_VALTRAIN
  );

  // Burst that ends inside a word, of only one Valid group, and a last word
  // that contains only the end of such a burst
  cover_pattern_writer_burst_ends_inside_word: cover property (
      word_sent && pattern_active && active_type == TYPE_LFSR && burst_ui == 8 &&
          bursts_pending != 1 &&
        burst_period_ui == SER_RATIO + 1
  );

  cover_pattern_writer_short_tail_alone: cover property (
      complete && active_type == TYPE_LFSR && burst_ui % SER_RATIO != 0 &&
        ui_carried_over != '0 && ui_starts_lfsr_word == '0
  );

  cover_pattern_writer_short_last_burst: cover property (
      complete && bursts_pending == 2 && ui_starts_lfsr_word != '0 &&
          !ui_starts_lfsr_word[0]
  );

  // Burst that cannot be sent as requested, because of its count or its idle
  cover_pattern_writer_refused_count: cover property (
      req_valid && req_is_burst && !burst_count_sendable
  );

  cover_pattern_writer_refused_idle: cover property (
      req_valid && req_is_burst && burst_count_sendable && iteration_count != 0 &&
          !idle_fills_last_word
  );

  // Stopped pattern followed by a complete one
  logic stop_seen;
  always_ff @(posedge clk) begin
    if (rst) stop_seen <= 1'b0;
    else if (stop && pattern_active && !is_last_word) stop_seen <= 1'b1;
  end

  cover_pattern_writer_complete_after_stop: cover property (
      stop_seen && complete
  );

  cover_pattern_writer_lfsr_word_stalled: cover property (
      out_valid && !out_ready && active_type == TYPE_LFSR
  );

endmodule

bind PatternWriterView pattern_writer_fv u_fv (.*);

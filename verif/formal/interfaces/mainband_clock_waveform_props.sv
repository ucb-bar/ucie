// Forwarded clock as the remote sees it, including gating and parking
// between bursts. mainband_clock_waveform checks it on the block alone.
// mainband_tx_domain_training checks it again with IS_IN_TX_DOMAIN set, driven
// by the real domain over the whole Link cycle instead of by assumptions.

module mainband_clock_waveform_props
  import verif_cfg_pkg::*;
#(
  parameter bit IS_IN_TX_DOMAIN = 1'b0,

  // Wide enough for the longest programmable postamble
  localparam int UI_COUNT_WIDTH = 11
) (
  input logic clk,
  input logic rst,
  input logic tx_demand,

  // Groups of 8 UI in this word that a burst needs the clock for
  input logic [SER_RATIO/8-1:0] burst_groups,
  input logic analog_ready,
  input logic [N_LANES-1:0] tx_last_bit,
  input logic continuous,
  input logic quarter_rate,
  input logic in_active,

  // Software requests a low park in Active too
  input logic park_low_only,

  // Whole words of postamble, 0 for the spec's
  input logic [POSTAMBLE_WORDS_W-1:0] postamble_words,

  // Burst was abandoned with the drivers off, so neither a postamble nor a
  // restart is required
  input logic drop_burst,

  // Drivers are off, or training was abandoned and they soon will be. The
  // clock then stays parked low whatever the wires did, so nothing left of an
  // old burst may run it once the drivers are back on.
  input logic drivers_off,
  input logic [SER_RATIO-1:0] clk_p,
  input logic [SER_RATIO-1:0] clk_n,
  input logic [N_LANES-1:0] park_level,
  input logic in_idle,
  input logic owes_postamble,
  input logic predrive_word
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // First word at a new rate has no edge to be measured from
  logic word_sent, data_word, burst_word, rate_q;
  wire rate_new = quarter_rate != rate_q;
  always_ff @(posedge clk) begin
    if (rst) rate_q <= quarter_rate;
    else if (word_sent) rate_q <= quarter_rate;
  end
  assign word_sent = analog_ready;
  assign data_word = word_sent && !in_idle;

  // Word with part of a burst in it. Other words can be the idle between two
  // bursts.
  assign burst_word = data_word && burst_groups != '0;

  // Clock parks low outside Active, and also in Active when software
  // requested that before the last data word of the gap was sent
  logic gap_parks_low;
  always_ff @(posedge clk) begin
    if (rst) gap_parks_low <= 1'b0;
    else if (data_word || (word_sent && !in_active)) begin
      gap_parks_low <= park_low_only;
    end
  end
  wire park_low = !in_active || gap_parks_low;

  // Gap's postamble is the one in force when its last burst word was sent
  logic [POSTAMBLE_WORDS_W-1:0] gap_postamble_words;
  always_ff @(posedge clk) begin
    if (rst) gap_postamble_words <= '0;
    else if (burst_word) gap_postamble_words <= postamble_words;
  end

  function automatic logic [UI_COUNT_WIDTH-1:0] postamble_ui(
      logic [POSTAMBLE_WORDS_W-1:0] words);

    // Spec's length is the minimum, whatever software requests
    automatic logic [UI_COUNT_WIDTH-1:0] least = quarter_rate ?
        UI_COUNT_WIDTH'(32) : UI_COUNT_WIDTH'(16);
    automatic logic [UI_COUNT_WIDTH-1:0] asked =
        UI_COUNT_WIDTH'(words) * UI_COUNT_WIDTH'(SER_RATIO);
    return asked > least ? asked : least;
  endfunction
  logic [UI_COUNT_WIDTH-1:0] gap_postamble_ui;
  assign gap_postamble_ui = postamble_ui(gap_postamble_words);

  // p1 and p2 are clk_p one and two UI earlier, carried over from the last word
  logic data_seen, clock_gated, parked_high, park_level_fell, park_seen,
      last_park_level, clkp_one_ui_ago, clkp_two_ui_ago;

  // Last word sent was a pre-drive, so this word requires the restart
  logic restart_pending;
  logic [3:0] low_ui_count;
  logic [UI_COUNT_WIDTH-1:0] ui_since_burst;
  logic [N_LANES-1:0] last_bits_in_active;

  logic clock_gated_next, parked_high_next, park_level_fell_next,
      park_seen_next, last_park_level_next, clkp_one_ui_ago_next,
      clkp_two_ui_ago_next;
  logic [3:0] low_ui_count_next;
  logic [UI_COUNT_WIDTH-1:0] ui_since_burst_next;
  logic postamble_error, gated_level_error, park_level_error, restart_error,
      free_running_error, data_clock_error, parked_pair_error;

  always_comb begin
    logic clkp_bit, clkn_bit, toggles_at_rate, pair_in_phase, parked_pair_legal,
        restarted_in_word, high_park_shortens_postamble;
    logic ui_in_burst, burst_ui_in_word;
    logic [UI_COUNT_WIDTH-1:0] full_postamble_ui, postamble_end_ui;
    restarted_in_word = 1'b0;
    burst_ui_in_word = 1'b0;
    {clock_gated_next, parked_high_next, park_level_fell_next, park_seen_next,
        last_park_level_next, clkp_one_ui_ago_next, clkp_two_ui_ago_next} =
      {clock_gated, parked_high, park_level_fell, park_seen, last_park_level,
          clkp_one_ui_ago, clkp_two_ui_ago};
    low_ui_count_next = low_ui_count;
    ui_since_burst_next = ui_since_burst;
    {postamble_error, gated_level_error, park_level_error, restart_error,
        free_running_error, data_clock_error, parked_pair_error} =
      '0;
    for (int i = 0; i < SER_RATIO; i++) begin
      clkp_bit = clk_p[i];
      clkn_bit = clk_n[i];

      // At half rate clk_p flips every UI. At quarter rate it flips every
      // 2 UI, with Phase-2 lagging.
      toggles_at_rate = quarter_rate ?
          clkp_bit != clkp_two_ui_ago_next : clkp_bit != clkp_one_ui_ago_next;
      pair_in_phase = quarter_rate ?
          clkn_bit == clkp_one_ui_ago_next : clkn_bit != clkp_bit;

      // When parked, a half rate pair stays differential and a quarter rate
      // pair holds both phases equal
      parked_pair_legal = quarter_rate ?
          clkn_bit == clkp_bit : clkn_bit != clkp_bit;

      // High park starts at the last fall of the postamble, which the
      // pre-drive returns, so the gap keeps its edges (UCIe Figure 5-68)
      high_park_shortens_postamble = !park_low && !clock_gated_next &&
             !(park_seen_next && last_park_level_next);
      ui_in_burst = data_word && burst_groups[i/8];
      full_postamble_ui = burst_ui_in_word ? postamble_ui(postamble_words) : gap_postamble_ui;
      postamble_end_ui = full_postamble_ui - (high_park_shortens_postamble ?
          (quarter_rate ? UI_COUNT_WIDTH'(2) : UI_COUNT_WIDTH'(1)) : '0);
      if (data_seen || burst_word) begin
        if (ui_in_burst) begin
          // Nothing to compare the first word against
          if (!(toggles_at_rate && pair_in_phase) && (data_seen && !rate_new ||
              i >= 2)) begin
            data_clock_error = 1'b1;
          end

          // It restarts after a low, on an 8 UI boundary
          if (clock_gated_next &&
              (i % 8 != 0 || low_ui_count_next == 0 ||
                  (parked_high_next && low_ui_count_next > 8))) begin
            restart_error = 1'b1;
          end
          clock_gated_next = 1'b0;
          burst_ui_in_word = 1'b1;
          ui_since_burst_next = '0;
        end else if (!clock_gated_next &&
            ui_since_burst_next < postamble_end_ui) begin
          if (!(toggles_at_rate && pair_in_phase)) postamble_error = 1'b1;
        end else if ((continuous ||
            restarted_in_word) && !clock_gated_next) begin
          if (!(toggles_at_rate && pair_in_phase) && (data_seen && !rate_new ||
              i >= 2)) begin
            free_running_error = 1'b1;
          end
        end else if ((continuous ||
            restart_pending && !burst_ui_in_word) &&
            clkp_bit != clkp_one_ui_ago_next &&
                     !(parked_high_next && !park_level_fell_next &&
                         !clkp_bit)) begin
          // Recalibration restarts a parked clock with no data, after the
          // same low time that a data restart needs and on an 8 UI boundary. A
          // pre-drive requires it too, even if the recalibration has ended, and
          // the word then runs to its end. A burst has already returned it, and
          // only its postamble follows it.
          if (i % 8 != 0 || low_ui_count_next == 0 ||
              (parked_high_next && low_ui_count_next > 8)) begin
            restart_error = 1'b1;
          end
          clock_gated_next = 1'b0;
          restarted_in_word = 1'b1;
        end else begin
          if (!parked_pair_legal) parked_pair_error = 1'b1;
          if (!clock_gated_next) begin
            clock_gated_next = 1'b1;
            parked_high_next = clkp_bit;
            park_level_fell_next = 1'b0;
            low_ui_count_next = '0;

            // Training parks low, and parks alternate only in Active
            if ((park_low ? clkp_bit : park_seen_next &&
                clkp_bit == last_park_level_next) ||
                (high_park_shortens_postamble && !clkp_bit)) begin
              park_level_error = 1'b1;
            end
            park_seen_next = 1'b1;
            last_park_level_next = clkp_bit;
          end else if (clkp_bit != clkp_one_ui_ago_next) begin
            // Only one fall from a high park is allowed
            if (!(parked_high_next && !park_level_fell_next && !clkp_bit)) begin
              gated_level_error = 1'b1;
            end

            // After the postamble a high park has to last for a while,
            // otherwise the gated period is all low and doesn't alternate
            if (!park_low && parked_high_next && ui_since_burst_next <= full_postamble_ui) begin
              park_level_error = 1'b1;
            end
            park_level_fell_next = 1'b1;
          end

          // Leaving Active turns a high park into a training park, which is low
          // once it has fallen
          if (park_low && !clkp_bit) parked_high_next = 1'b0;
          low_ui_count_next = clkp_bit ?
              4'd0 : (low_ui_count_next == 4'd15 ?
              4'd15 : low_ui_count_next + 1);
        end
        if (!ui_in_burst && ui_since_burst_next != '1) begin
          ui_since_burst_next = ui_since_burst_next + 1'b1;
        end
      end
      clkp_two_ui_ago_next = clkp_one_ui_ago_next;
      clkp_one_ui_ago_next = clkp_bit;
    end

    // In Active the postamble also counts from a word sent under a
    // recalibration or the restart that it required
    if ((continuous || restart_pending) && data_seen && in_active) begin
      ui_since_burst_next = '0;
    end

    // Word outside Active holds or parks the clock low, which counts as
    // the last park, so the first one in Active is always high
    if (park_low) {park_seen_next, last_park_level_next} = 2'b10;
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      {data_seen, clock_gated, park_seen} <= '0;
    end else if (drivers_off) begin
      clock_gated <= 1'b1;
      {parked_high, park_level_fell, park_seen, last_park_level,
          clkp_one_ui_ago, clkp_two_ui_ago} <= 6'b001000;
      low_ui_count <= '1;
    end else if (word_sent) begin
      data_seen <= data_seen || burst_word;
      {clock_gated, parked_high, park_level_fell, park_seen, last_park_level,
          clkp_one_ui_ago, clkp_two_ui_ago} <=
        {clock_gated_next, parked_high_next, park_level_fell_next,
            park_seen_next, last_park_level_next, clkp_one_ui_ago_next,
            clkp_two_ui_ago_next};
      low_ui_count <= low_ui_count_next;
    end
  end
  always_ff @(posedge clk) begin
    if (rst) begin
      ui_since_burst <= '1;
      restart_pending <= 1'b0;
    end else if (drop_burst || drivers_off) begin
      ui_since_burst <= '1;
      restart_pending <= 1'b0;
    end else if (word_sent) begin
      ui_since_burst <= ui_since_burst_next;
      restart_pending <= predrive_word;
    end
  end

  // Word outside Active holds the data lanes low, and Active idle keeps them
  // low until a word is sent. How the clock parks does not matter.
  always_ff @(posedge clk) begin
    if (rst || (word_sent && !in_active)) last_bits_in_active <= '0;
    else if (data_word) last_bits_in_active <= tx_last_bit;
  end

  // Edges on the pins in Active, modulo 8, as seen by a Receiver that counts
  // them to place its words. At quarter rate Phase-2 provides every other edge.
  logic clkp_pin_q, clkn_pin_q, data_seen_in_active;
  logic [2:0] edge_count, edge_count_next, edge_count_at_data;
  always_comb begin
    logic previous_clkp, previous_clkn;
    edge_count_next = edge_count;
    previous_clkp = clkp_pin_q;
    previous_clkn = clkn_pin_q;
    for (int i = 0; i < SER_RATIO; i++) begin
      edge_count_next = edge_count_next + 3'(clk_p[i] != previous_clkp) +
                3'(quarter_rate && clk_n[i] != previous_clkn);
      previous_clkp = clk_p[i];
      previous_clkn = clk_n[i];
    end
  end
  always_ff @(posedge clk) begin
    if (rst) begin
      {clkp_pin_q, clkn_pin_q, data_seen_in_active} <= '0;
      {edge_count, edge_count_at_data} <= '0;
    end else if (word_sent) begin
      {clkp_pin_q, clkn_pin_q} <= {clk_p[SER_RATIO-1], clk_n[SER_RATIO-1]};
      edge_count <= edge_count_next;
      data_seen_in_active <= in_active && (data_seen_in_active || data_word);
      if (data_word) edge_count_at_data <= edge_count_next;
    end
  end

  // Gap since the last data word held a recalibration
  logic recalibration_in_gap;
  always_ff @(posedge clk) begin
    if (rst || data_word) recalibration_in_gap <= 1'b0;
    else if (word_sent && continuous) recalibration_in_gap <= 1'b1;
  end

  // Used by the covers. Whether an earlier Active parked high, whether Active
  // was left since its last park, and the last bits of any word.
  logic clock_gating_starts, high_park_seen, outside_active_since_park,
      word_seen_in_active;
  logic [N_LANES-1:0] last_bits_of_any_word;
  assign clock_gating_starts = word_sent && clock_gated_next && !clock_gated;
  always_ff @(posedge clk) begin
    if (rst) begin
      {high_park_seen, outside_active_since_park, word_seen_in_active} <= '0;
      last_bits_of_any_word <= '0;
    end else begin
      if (clock_gating_starts && parked_high_next && !park_low) begin
        high_park_seen <= 1'b1;
      end
      if (word_sent && park_low) outside_active_since_park <= 1'b1;
      else if (clock_gating_starts) outside_active_since_park <= 1'b0;
      if (word_sent && !in_active) word_seen_in_active <= 1'b0;
      else if (data_word) word_seen_in_active <= 1'b1;
      if (data_word) last_bits_of_any_word <= tx_last_bit;
    end
  end

  /////////////////
  // Assumptions //
  /////////////////
  // The last word sent belonged to a pattern whose burst ended before the word
  // did
  logic pattern_ended_in_word;
  always_ff @(posedge clk) begin
    if (rst) pattern_ended_in_word <= 1'b0;
    else if (word_sent) begin
      pattern_ended_in_word <= data_word && !burst_groups[SER_RATIO/8-1];
    end
  end

  // LINKINIT holds the Lanes low between a pattern and Active
  property p_low_word_before_active;
    in_active |-> !pattern_ended_in_word;
  endproperty

  // Active has whole words of data only
  property p_whole_words_in_active;
    tx_demand && in_active |-> &burst_groups;
  endproperty

  // Serializer keeps accepting words
  assume_clock_waveform_serializer_ready_eventually: assume property (
      s_eventually analog_ready
  );
  if (!IS_IN_TX_DOMAIN) begin : g_alone
    // Rate is stable. Recalibration turns free running on and off at any
    // time, Active can be entered and left at any time, and demand may end at
    // any time, as a LinkError cancels a waiting word.
    assume_clock_waveform_rate_stable: assume property ($stable(quarter_rate));

    // Burst is abandoned only in RESET (logical_phy
    // `assert_logical_phy_pattern_stop_only_with_drivers_off`), and Active
    // comes only after a whole new training, whose patterns are words
    logic burst_drop_pending;
    always_ff @(posedge clk) begin
      if (rst) burst_drop_pending <= 1'b0;
      else if (drop_burst) burst_drop_pending <= 1'b1;
      else if (word_sent) burst_drop_pending <= 1'b0;
    end

    assume_clock_waveform_burst_dropped_only_outside_active: assume property (
        drop_burst || burst_drop_pending |-> !in_active
    );

    assume_clock_waveform_whole_words_in_active: assume property (
        p_whole_words_in_active
    );

    assume_clock_waveform_low_word_before_active: assume property (
        p_low_word_before_active
    );
  end else begin : g_wired
    assert_clock_waveform_whole_words_in_active: assert property (
        p_whole_words_in_active
    );

    assert_clock_waveform_low_word_before_active: assert property (
        p_low_word_before_active
    );
  end

  ////////////////
  // Assertions //
  ////////////////
  // The clock toggles at rate, as a pair, throughout a burst
  assert_clock_waveform_toggles_with_data: assert property (
      word_sent && !drivers_off |-> !data_clock_error
  );

  // Domain keeps the clock on the pins and the drivers on while a postamble
  // is pending, from the end of the data until a whole postamble has been sent.
  // Never later, as the drivers would then stay on needlessly.
  assert_clock_waveform_postamble_pending_after_data: assert property (
      !drivers_off && !tx_demand |->
        owes_postamble == (data_seen && ui_since_burst < gap_postamble_ui)
  );

  assert_clock_waveform_postamble_pending_only_in_gap: assert property (
      owes_postamble |-> !tx_demand
  );

  // Clock keeps toggling through the postamble after data
  assert_clock_waveform_toggles_during_postamble: assert property (
      word_sent && !drivers_off |-> !postamble_error
  );

  // Once gated the clock stays parked, apart from one fall from a high park
  assert_clock_waveform_gated_after_postamble: assert property (
      word_sent && !drivers_off |-> !gated_level_error
  );

  // Training parks low, and parks in Active alternate high and low
  assert_clock_waveform_park_level_alternates: assert property (
      word_sent && !drivers_off |-> !park_level_error
  );

  // Restart follows a low, at most 8 UI after a high park falls
  assert_clock_waveform_low_before_restart: assert property (
      word_sent && !drivers_off |-> !restart_error
  );

  // In continuous mode the clock never stops in a gap
  assert_clock_waveform_free_running_in_continuous_mode: assert property (
      word_sent && !drivers_off |-> !free_running_error
  );

  // Parked pair stays differential at half rate, and both phases match at
  // quarter rate
  assert_clock_waveform_parked_pair_levels: assert property (
      word_sent && !drivers_off |-> !parked_pair_error
  );

  // Idle data lanes in Active hold the last bit each one sent, or the low
  // held before Active if none has been sent since
  assert_clock_waveform_idle_lanes_hold_last_bit: assert property (
      word_sent && in_active && !data_word |-> park_level == last_bits_in_active
  );

  // Gap in Active is a whole number of 8 UI on the clock, so it has a
  // multiple of 8 edges whether the clock ran or stopped in it
  assert_clock_waveform_gap_is_whole_groups: assert property (
      data_word && data_seen_in_active && in_active |->
          edge_count == edge_count_at_data
  );

  // Waiting word is sent, unless its request ends first
  assert_clock_waveform_offered_word_sent: assert property (
      tx_demand |-> s_eventually (data_word || !tx_demand)
  );

  // Recalibration request restarts a gated clock, unless the drivers turn off
  assert_clock_waveform_recalibration_restarts_clock: assert property (
      clock_gated && continuous |->
          s_eventually (!clock_gated || !continuous || drivers_off)
  );

  ////////////
  // Covers //
  ////////////
  // A low park after an earlier park
  cover_clock_waveform_park_low: cover property (
      word_sent && clock_gated_next && !parked_high_next && park_seen
  );

  // Data after a training park
  cover_clock_waveform_restart_from_training_park: cover property (
      data_word && clock_gated && park_low
  );

  // Quarter rate restart from a park
  cover_clock_waveform_restart_at_quarter_rate: cover property (
      data_word && clock_gated && quarter_rate
  );

  // Gap just one postamble long, so the clock never gates
  cover_clock_waveform_gap_of_one_postamble: cover property (
      data_word && !clock_gated && quarter_rate &&
          ui_since_burst == gap_postamble_ui
  );

  // Gap over 64 UI in continuous mode
  cover_clock_waveform_long_free_running_gap: cover property (
      continuous && data_word && ui_since_burst > 64
  );

  // Programmed postamble of two words runs out and the clock parks, in
  // Active or in training from MBTRAIN.VALTRAINCENTER
  cover_clock_waveform_parks_after_long_postamble: cover property (
      clock_gating_starts && gap_postamble_words == POSTAMBLE_WORDS_W'(2)
  );

  // Postamble is dropped, and data is sent again after it
  logic postamble_dropped;
  always_ff @(posedge clk) begin
    if (rst) postamble_dropped <= 1'b0;
    else if ((drop_burst || drivers_off) && data_seen && !clock_gated) begin
      postamble_dropped <= 1'b1;
    end
  end

  cover_clock_waveform_restart_after_dropped_postamble: cover property (
      postamble_dropped && clock_gated && data_word
  );

  // Clock is gated between two bursts, across words at each rate and after
  // the end of a burst within one word
  for (genvar q = 0; q < 2; q++) begin : g_rate
    cover_clock_waveform_idle_between_pattern_bursts: cover property (
        data_word && clock_gated && burst_word && quarter_rate == q[0] ##0
          $past(data_word && !burst_word && !in_active)
    );
  end
  if (SER_RATIO > 16) begin : g_short
    cover_clock_waveform_idle_within_word: cover property (
        burst_word && clock_gated_next && !quarter_rate && !in_active
    );
  end

  // Covered on the block alone, where Active is a few cycles away
  if (!IS_IN_TX_DOMAIN) begin : g_active_cover
    // High park at half rate
    cover_clock_waveform_park_high: cover property (
        word_sent && clock_gated_next && parked_high_next && !quarter_rate
    );

    // Half rate restart from a high park
    cover_clock_waveform_restart_from_high_park: cover property (
        data_word && clock_gated && parked_high && !quarter_rate
    );

    // First park of a later Active is high, after a high park in the
    // previous one
    cover_clock_waveform_park_high_after_active_reentry: cover property (
        clock_gating_starts && parked_high_next && !park_low &&
            outside_active_since_park &&
          high_park_seen
    );

    // Idle in Active before its first word, after a training word that
    // ended high on some lane
    cover_clock_waveform_idle_before_first_active_word: cover property (
        word_sent && in_active && !data_word && !word_seen_in_active &&
          last_bits_of_any_word != '0
    );

    // Data after a recalibration that began and ended inside one gap
    cover_clock_waveform_restart_after_recalibration_in_gap: cover property (
        data_word && data_seen_in_active && recalibration_in_gap && clock_gated &&
            !continuous
    );

    // Clock parks low in Active with a Lane held high
    cover_clock_waveform_park_low_with_lane_high: cover property (
        clock_gating_starts && in_active && park_low &&
            last_bits_in_active != '0
    );
  end

endmodule

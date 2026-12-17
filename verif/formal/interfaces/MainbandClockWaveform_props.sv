// The forwarded clock as the remote sees it, including gating and parking
// between bursts. mainband_clock_waveform checks it on the block alone.
// mainband_tx_domain_training checks it again with IN_TRAINING set, driven by
// the real LTSM controls instead of assumptions.

module MainbandClockWaveform_props
  import verif_cfg_pkg::*;
#(
  parameter bit IN_TRAINING = 1'b0,
  // Holds the longest programmable postamble
  localparam int UI_W = 11
) (
  input logic clk,
  input logic rst,
  input logic tx_demand,
  input logic analog_ready,
  input logic [N_LANES-1:0] tx_last_bit,
  input logic continuous,
  input logic quarter_rate,
  // High outside Active
  input logic park_low,
  // Whole words of postamble, 0 for the spec's
  input logic [POSTAMBLE_WORDS_W-1:0] postamble_words,
  input logic [SER_RATIO-1:0] clk_p,
  input logic [SER_RATIO-1:0] clk_n,
  input logic [N_LANES-1:0] park_level,
  input logic in_idle,
  input logic predrive_word
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic sent, data_word;
  assign sent = analog_ready;
  assign data_word = sent && !in_idle;

  // A gap's postamble is the one in force when its last data word left
  logic [POSTAMBLE_WORDS_W-1:0] gap_words;
  always_ff @(posedge clk)
    if (rst) gap_words <= '0;
    else if (data_word) gap_words <= postamble_words;

  logic [UI_W-1:0] post_ui;
  assign post_ui = gap_words != '0 ? UI_W'(gap_words) * UI_W'(SER_RATIO) :
                   quarter_rate ? UI_W'(32) : UI_W'(16);

  // p1 and p2 are clk_p one and two UI back, carried over from the last word
  logic ever_data, gated, park, fell, have_park, last_park, p1, p2;
  // The last word sent was a pre-drive, so this one owes the restart
  logic owed;
  logic [3:0] low_run;
  logic [UI_W-1:0] idle_ui;
  logic [N_LANES-1:0] last_bits;

  logic gated_n, park_n, fell_n, have_park_n, last_park_n, p1_n, p2_n;
  logic [3:0] low_run_n;
  logic [UI_W-1:0] idle_ui_n;
  logic err_post, err_gated, err_park, err_tail, err_free, err_data, err_pair;

  always_comb begin
    logic p, n, at_rate, paired, parked_pair, restarted, hold;
    logic [UI_W-1:0] post_end;
    restarted = 1'b0;
    {gated_n, park_n, fell_n, have_park_n, last_park_n, p1_n, p2_n} =
      {gated, park, fell, have_park, last_park, p1, p2};
    low_run_n = low_run;
    idle_ui_n = idle_ui;
    {err_post, err_gated, err_park, err_tail, err_free, err_data, err_pair} =
      '0;
    for (int i = 0; i < SER_RATIO; i++) begin
      p = clk_p[i];
      n = clk_n[i];
      // At half rate clk_p flips every UI. At quarter rate it flips every
      // 2 UI, with Phase-2 lagging.
      at_rate = quarter_rate ? p != p2_n : p != p1_n;
      paired = quarter_rate ? n == p1_n : n != p;
      // When parked, a half rate pair stays differential and a quarter rate
      // pair holds both phases equal
      parked_pair = quarter_rate ? n == p : n != p;
      // A high park starts at the postamble's last fall, which the
      // pre-drive gives back, so the gap keeps its edges (UCIe Figure 5-68)
      hold = !park_low && !gated_n &&
             !(have_park_n && last_park_n);
      post_end = post_ui - (hold ? (quarter_rate ? UI_W'(2) : UI_W'(1)) : '0);
      if (ever_data || data_word) begin
        if (data_word) begin
          // Nothing to compare the first word against
          if (!(at_rate && paired) && (ever_data || i >= 2)) err_data = 1'b1;
          if (i == 0 && gated &&
              (low_run == 0 || (park && low_run > 8)))
            err_tail = 1'b1;
          gated_n = 1'b0;
        end else if (!gated_n && idle_ui_n < post_end) begin
          if (!(at_rate && paired)) err_post = 1'b1;
        end else if ((continuous || restarted) && !gated_n) begin
          if (!(at_rate && paired)) err_free = 1'b1;
        end else if ((continuous || owed) && p != p1_n &&
                     !(park_n && !fell_n && !p)) begin
          // A recal restarts a parked clock with no data, after the same low a
          // data restart needs and on an 8 UI boundary. A pre-drive owes it
          // too, even if recal has ended, and the word then runs to its end.
          if (i % 8 != 0 || low_run_n == 0 || (park_n && low_run_n > 8))
            err_tail = 1'b1;
          gated_n = 1'b0;
          restarted = 1'b1;
        end else begin
          if (!parked_pair) err_pair = 1'b1;
          if (!gated_n) begin
            gated_n = 1'b1;
            park_n = p;
            fell_n = 1'b0;
            low_run_n = '0;
            // Training parks low, and only Active alternates
            if ((park_low ? p : have_park_n && p == last_park_n) ||
                (hold && !p))
              err_park = 1'b1;
            have_park_n = 1'b1;
            last_park_n = p;
          end else if (p != p1_n) begin
            // The only move allowed is one fall from a high park
            if (!(park_n && !fell_n && !p)) err_gated = 1'b1;
            fell_n = 1'b1;
          end
          // Leaving Active turns a high park into a training one, which is
          // low once it has fallen
          if (park_low && !p) park_n = 1'b0;
          low_run_n = p ? 4'd0 : (low_run_n == 4'd15 ? 4'd15 : low_run_n + 1);
        end
        if (!data_word && idle_ui_n != '1) idle_ui_n = idle_ui_n + 1'b1;
      end
      p2_n = p1_n;
      p1_n = p;
    end
    if (data_word) idle_ui_n = '0;
    // A word outside Active holds or parks the clock low, which counts as
    // the last park, so the first one in Active is always high
    if (park_low) {have_park_n, last_park_n} = 2'b10;
  end

  always_ff @(posedge clk)
    if (rst) begin
      {ever_data, gated, have_park, owed} <= '0;
      idle_ui <= '0;
    end else if (sent) begin
      ever_data <= ever_data || data_word;
      owed <= predrive_word;
      {gated, park, fell, have_park, last_park, p1, p2} <=
        {gated_n, park_n, fell_n, have_park_n, last_park_n, p1_n, p2_n};
      low_run <= low_run_n;
      idle_ui <= idle_ui_n;
    end

  // A word outside Active holds the data lanes low, and Active idle
  // continues that low until a word is sent
  always_ff @(posedge clk)
    if (rst || (sent && park_low)) last_bits <= '0;
    else if (data_word) last_bits <= tx_last_bit;

  // For the covers. Whether an earlier Active parked high, whether Active
  // was left since its last park, and the last bits of any word.
  logic gating_start, high_park_before, left_active, active_word;
  logic [N_LANES-1:0] any_last_bits;
  assign gating_start = sent && gated_n && !gated;
  always_ff @(posedge clk)
    if (rst) begin
      {high_park_before, left_active, active_word} <= '0;
      any_last_bits <= '0;
    end else begin
      if (gating_start && park_n && !park_low) high_park_before <= 1'b1;
      if (sent && park_low) left_active <= 1'b1;
      else if (gating_start) left_active <= 1'b0;
      if (sent && park_low) active_word <= 1'b0;
      else if (data_word) active_word <= 1'b1;
      if (data_word) any_last_bits <= tx_last_bit;
    end

  // ==========================================================================
  // Assume
  // ==========================================================================
  // The serializer keeps taking words
  assume_mbclk_ready_fair: assume property (s_eventually analog_ready);
  if (!IN_TRAINING) begin : g_alone
    // The rate holds. Recal turns free running on and off at any time, and
    // entering and leaving Active is free.
    assume_mbclk_rate_fixed: assume property ($stable(quarter_rate));
    // The TX domain holds a word's demand until it leaves, as
    // mainband_tx_domain proves in Active. In training the LTSM may end a
    // request mid word, so the training target checks without this assume.
    TxDomainToClock_props #(.DOMAIN_IS_DUT(1'b0)) u_domain (
      .clk, .rst, .tx_demand, .analog_ready, .predrive_word);
  end

  // ==========================================================================
  // Assert
  // ==========================================================================
  // The clock toggles at rate, as a pair, under every data word
  assert_clk_toggles_with_data: assert property (sent |-> !err_data);
  // It keeps toggling through the postamble after data
  assert_clk_postamble: assert property (sent |-> !err_post);
  // Once gated it stays parked, apart from one fall from a high park
  assert_clk_gated_after_postamble: assert property (sent |-> !err_gated);
  // Training parks low, and parks in Active alternate high and low
  assert_clk_park_alternates: assert property (sent |-> !err_park);
  // A restart follows a low, at most 8 UI after a high park falls
  assert_clk_low_before_restart: assert property (sent |-> !err_tail);
  // In continuous mode the clock never stops in a gap
  assert_clk_free_running: assert property (sent |-> !err_free);
  // A parked pair stays differential at half rate, and both phases match at
  // quarter rate
  assert_clk_parked_pair: assert property (sent |-> !err_pair);
  if (!IN_TRAINING) begin : g_active
    // Idle data lanes in Active hold the last bit each one sent, or the low
    // held before Active if none has been sent since
    assert_park_data_holds: assert property (
      sent && !park_low && !data_word |-> park_level == last_bits);
    // A waiting word always goes out
    assert_clk_demand_served: assert property (
      tx_demand |-> s_eventually data_word);
    // A recal request restarts a gated clock
    assert_clk_recal_restarts: assert property (
      gated && continuous |-> s_eventually (!gated || !continuous));
  end else begin : g_training
    // A waiting word goes out unless the LTSM ends its request first
    assert_clk_demand_served_or_ended: assert property (
      tx_demand |-> s_eventually (data_word || !tx_demand));
  end

  // ==========================================================================
  // Cover
  // ==========================================================================
  // A low park after an earlier park
  cover_clk_park_low: cover property (sent && gated_n && !park_n && have_park);
  // Data after a training park
  cover_clk_training_park: cover property (data_word && gated && park_low);
  // A quarter rate restart from a park
  cover_clk_restart_quarter: cover property (
    data_word && gated && quarter_rate);
  // A gap just one postamble long, so the clock never gates
  cover_clk_gap_no_gating: cover property (
    data_word && !gated && quarter_rate && idle_ui == post_ui);
  // A gap over 64 UI in continuous mode
  cover_clk_free_running_gap: cover property (
    continuous && data_word && idle_ui > 64);
  // A programmed postamble of two words runs out and the clock parks, in
  // Active or in training from MBTRAIN.VALTRAINCENTER
  cover_clk_long_postamble_parks: cover property (
    gating_start && gap_words == POSTAMBLE_WORDS_W'(2));

  // Active only, so not reachable inside the training domain
  if (!IN_TRAINING) begin : g_active_cover
    // A high park at half rate
    cover_clk_park_high: cover property (
      sent && gated_n && park_n && !quarter_rate);
    // A half rate restart from a high park
    cover_clk_restart_from_high: cover property (
      data_word && gated && park && !quarter_rate);
    // The first park of a later Active is high, after a high park in the
    // one before
    cover_clk_park_high_reentry: cover property (
      gating_start && park_n && !park_low && left_active &&
        high_park_before);
    // Idle in Active before its first word, after a training word that
    // ended high on some lane
    cover_clk_active_idle_first: cover property (
      sent && !park_low && !data_word && !active_word &&
        any_last_bits != '0);
  end

endmodule

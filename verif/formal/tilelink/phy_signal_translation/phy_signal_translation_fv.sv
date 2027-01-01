// Checks how the PHY interface of the controller maps to the Chisel PHY. Words
// pass unchanged, except that the received words of the P clock lane and of
// Track pass through the clock repair detectors. While the controller owns the
// PHY, a disabled lane is tri-stated, and the controller sets Tx EQ and the Rx
// termination (every leg, or the code of the rate table), unless PhyTest keeps
// these two. Otherwise the settings of PhyTest reach the tiles unchanged.

module phy_signal_translation_fv
  import verif_cfg_pkg::*;
#(
  localparam int NUM_LANES = N_LANES,
  localparam int WORD_WIDTH = SER_RATIO,
  localparam int NUM_TILES = N_LANES + 4
) (
  input logic clk,
  input logic rst,
  input logic ctl_sel,
  input logic eq_from_phytest,
  input logic term_from_phytest,
  input logic term_from_rate_table,
  input logic [RES_W-1:0] term_code,
  input logic [NUM_LANES-1:0] tx_data_en,
  input logic tx_valid_en,
  input logic tx_track_en,
  input logic tx_clk_en,
  input logic idle_tx,
  input logic eq_en,
  input logic term_en,
  input logic pll_lock_in,
  input logic pll_lock_out,
  input logic freq_req, freq_ack,
  input logic [NUM_LANES*WORD_WIDTH-1:0] mb_tx_data,
  input logic [WORD_WIDTH-1:0] mb_tx_valid,
  input logic [WORD_WIDTH-1:0] mb_tx_trk,
  input logic [WORD_WIDTH-1:0] mb_tx_clkp,
  input logic [WORD_WIDTH-1:0] mb_tx_clkn,
  input logic [NUM_LANES*WORD_WIDTH-1:0] phy_tx_data,
  input logic [WORD_WIDTH-1:0] phy_tx_valid,
  input logic [WORD_WIDTH-1:0] phy_tx_track,
  input logic [WORD_WIDTH-1:0] phy_tx_clkp,
  input logic [WORD_WIDTH-1:0] phy_tx_clkn,
  input logic [NUM_LANES*WORD_WIDTH-1:0] phy_rx_data,
  input logic [WORD_WIDTH-1:0] phy_rx_valid,
  input logic [WORD_WIDTH-1:0] phy_rx_track,
  input logic [WORD_WIDTH-1:0] phy_rx_clkp,
  input logic [NUM_LANES*WORD_WIDTH-1:0] mb_rx_data,
  input logic [WORD_WIDTH-1:0] mb_rx_valid,
  input logic [WORD_WIDTH-1:0] mb_rx_trk,
  input logic [WORD_WIDTH-1:0] mb_rx_clkp,
  input logic [WORD_WIDTH-1:0] mb_rx_clkn,
  input logic rx_clk_from_txq_req_in,
  input logic rx_clk_from_txq_req_out,
  input logic rx_clk_from_txq_ack_in,
  input logic rx_clk_from_txq_ack_out,
  input logic [NUM_TILES*ENP_W-1:0] tx_enp_in,
  input logic [NUM_TILES*ENP_W-1:0] tx_enn_in,
  input logic [NUM_TILES*EQ_W-1:0] tx_enp_eq_in,
  input logic [NUM_TILES*EQ_W-1:0] tx_enn_eq_in,
  input logic [NUM_TILES*TX_REST_W-1:0] tx_rest_in,
  input logic [NUM_TILES*ENP_W-1:0] tx_enp_out,
  input logic [NUM_TILES*ENP_W-1:0] tx_enn_out,
  input logic [NUM_TILES*EQ_W-1:0] tx_enp_eq_out,
  input logic [NUM_TILES*EQ_W-1:0] tx_enn_eq_out,
  input logic [NUM_TILES*TX_REST_W-1:0] tx_rest_out,
  input logic [NUM_TILES*RES_W-1:0] rx_res_on_in,
  input logic [NUM_TILES*RX_REST_W-1:0] rx_rest_in,
  input logic [NUM_TILES*RES_W-1:0] rx_res_on_out,
  input logic [NUM_TILES*RX_REST_W-1:0] rx_rest_out,

  // Left unconnected, so the pattern may start at any UI of a word
  input logic [5:0] pattern_start_ui
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic [NUM_TILES-1:0] tx_tile_enable;
  assign tx_tile_enable = {
    tx_clk_en, tx_clk_en, tx_track_en, tx_valid_en, tx_data_en};

  ///////////
  // Words //
  ///////////
  assert_phy_signal_translation_tx_words_unchanged: assert property (
      phy_tx_data == mb_tx_data && phy_tx_valid == mb_tx_valid &&
      phy_tx_track == mb_tx_trk && phy_tx_clkp == mb_tx_clkp &&
      phy_tx_clkn == mb_tx_clkn
  );

  assert_phy_signal_translation_rx_words_unchanged: assert property (
      mb_rx_data == phy_rx_data && mb_rx_valid == phy_rx_valid
  );

  // REPAIRCLK checks the clock lanes and Track by the words that the remote
  // sent. A lane is reported as the reference pattern only if its last two
  // words match the pattern at some alignment, so a quiet lane never passes.
  // Both clock lanes are derived from the P lane, and all detected lanes have
  // the same phase.
  assert_phy_signal_translation_quiet_clk_not_detected: assert property (
      $past(phy_rx_clkp) == '0 && $past(phy_rx_clkp, 2) == '0 |->
        mb_rx_clkp == '0
  );

  assert_phy_signal_translation_quiet_track_not_detected: assert property (
      $past(phy_rx_track) == '0 && $past(phy_rx_track, 2) == '0 |->
        mb_rx_trk == '0
  );

  assert_phy_signal_translation_rx_clkn_equals_clkp: assert property (
      mb_rx_clkn == mb_rx_clkp
  );

  assert_phy_signal_translation_track_phase_equals_clk: assert property (
      mb_rx_clkp != '0 && mb_rx_trk != '0 |-> mb_rx_trk == mb_rx_clkp
  );

  cover_phy_signal_translation_clk_detected: cover property (mb_rx_clkp != '0);

  cover_phy_signal_translation_track_detected: cover property (mb_rx_trk != '0);

  // Clock repair pattern consists of 16 clock cycles followed by 8 cycles
  // with the clock low. A cycle is 2 UI, so the pattern repeats every 48 UI.
  localparam int PATTERN_PERIOD_UI = 48, PATTERN_TOGGLE_UI = 32;
  logic [PATTERN_PERIOD_UI+WORD_WIDTH-1:0] reference_pattern;
  for (genvar i = 0; i < PATTERN_PERIOD_UI + WORD_WIDTH; i++) begin : g_ref
    assign reference_pattern[i] =
      i % PATTERN_PERIOD_UI < PATTERN_TOGGLE_UI && i % 2 == 0;
  end
  function automatic logic [WORD_WIDTH-1:0] reference_word(logic [5:0] offset_ui);
    return WORD_WIDTH'(reference_pattern >> offset_ui);
  endfunction

  // Position in the pattern at which this word starts. Any value is possible
  // after reset, so a value past the end of the pattern wraps.
  logic [5:0] word_offset_ui, word_offset_ui_q;
  assign word_offset_ui = word_offset_ui_q < 6'(PATTERN_PERIOD_UI) ?
    word_offset_ui_q : word_offset_ui_q - 6'(PATTERN_PERIOD_UI);
  always_ff @(posedge clk) begin
    if (rst) begin
      word_offset_ui_q <= pattern_start_ui;
    end else begin
      word_offset_ui_q <=
        7'(word_offset_ui) + 7'(WORD_WIDTH) >= 7'(PATTERN_PERIOD_UI) ?
        6'(7'(word_offset_ui) + 7'(WORD_WIDTH) - 7'(PATTERN_PERIOD_UI)) :
        word_offset_ui + 6'(WORD_WIDTH);
    end
  end
  localparam int MAX_DETECT_WORDS = 3;
  logic [2:0] clk_pattern_word_count, track_pattern_word_count;
  logic [MAX_DETECT_WORDS*WORD_WIDTH-1:0] clk_word_history, track_word_history;
  always_ff @(posedge clk) begin
    if (rst) begin
      clk_pattern_word_count <= '0;
      track_pattern_word_count <= '0;
      clk_word_history <= '0;
      track_word_history <= '0;
    end else begin
      clk_pattern_word_count <=
        phy_rx_clkp != reference_word(word_offset_ui) ? '0 :
        clk_pattern_word_count == '1 ? clk_pattern_word_count :
        clk_pattern_word_count + 3'd1;
      track_pattern_word_count <=
        phy_rx_track != reference_word(word_offset_ui) ? '0 :
        track_pattern_word_count == '1 ? track_pattern_word_count :
        track_pattern_word_count + 3'd1;
      clk_word_history <= {
        phy_rx_clkp, clk_word_history[MAX_DETECT_WORDS*WORD_WIDTH-1:WORD_WIDTH]};
      track_word_history <= {
        phy_rx_track, track_word_history[MAX_DETECT_WORDS*WORD_WIDTH-1:WORD_WIDTH]};
    end
  end

  assert_phy_signal_translation_clk_pattern_detected: assert property (
      int'(clk_pattern_word_count) >= MAX_DETECT_WORDS |-> mb_rx_clkp != '0
  );

  assert_phy_signal_translation_track_pattern_detected: assert property (
      int'(track_pattern_word_count) >= MAX_DETECT_WORDS |-> mb_rx_trk != '0
  );

  // Lane without a low phase of 8 cycles is never reported as the pattern,
  // which includes a lane stuck high and a free-running clock. The first and
  // last UI of the low phase may be sampled at its edges, so they are excluded.
  localparam int MIN_LOW_PHASE_UI = PATTERN_PERIOD_UI - PATTERN_TOGGLE_UI - 2;
  function automatic logic has_low_phase(
    logic [MAX_DETECT_WORDS*WORD_WIDTH-1:0] received_words);
    has_low_phase = 1'b0;
    for (int i = 0; i <= MAX_DETECT_WORDS*WORD_WIDTH - MIN_LOW_PHASE_UI; i++) begin
      if (received_words[i +: MIN_LOW_PHASE_UI] == '0) has_low_phase = 1'b1;
    end
  endfunction

  assert_phy_signal_translation_clk_needs_low_phase: assert property (
      !has_low_phase(clk_word_history) |-> mb_rx_clkp == '0
  );

  assert_phy_signal_translation_track_needs_low_phase: assert property (
      !has_low_phase(track_word_history) |-> mb_rx_trk == '0
  );

  // The three words cover two periods, so both low phases have to be at their
  // positions in the pattern, 48 UI apart, with at least one high UI between
  function automatic logic low_phases_match_pattern(
    logic [MAX_DETECT_WORDS*WORD_WIDTH-1:0] received_words);
    logic is_match;
    low_phases_match_pattern = 1'b0;
    for (int offset_ui = 0; offset_ui < PATTERN_PERIOD_UI; offset_ui++) begin
      is_match = received_words != '0;
      for (int i = 0; i < MAX_DETECT_WORDS*WORD_WIDTH; i++) begin
        if ((offset_ui + i) % PATTERN_PERIOD_UI > PATTERN_TOGGLE_UI &&
            (offset_ui + i) % PATTERN_PERIOD_UI < PATTERN_PERIOD_UI - 1) begin
          is_match &= !received_words[i];
        end
      end
      low_phases_match_pattern |= is_match;
    end
  endfunction

  assert_phy_signal_translation_clk_low_phases_in_place: assert property (
      !low_phases_match_pattern(clk_word_history) |-> mb_rx_clkp == '0
  );

  assert_phy_signal_translation_track_low_phases_in_place: assert property (
      !low_phases_match_pattern(track_word_history) |-> mb_rx_trk == '0
  );

  // Pattern reader checks the forwarded words, so they equal the pattern. A
  // word starts at one of the three positions that the reader expects, and
  // while the lane carries the pattern the next word starts one word later.
  function automatic logic [1:0] pattern_phase(logic [WORD_WIDTH-1:0] received_words);
    pattern_phase = 2'd3;
    for (int phase_index = 0; phase_index < 3; phase_index++) begin
      if (received_words == reference_word(6'(phase_index * PATTERN_PERIOD_UI / 3))) begin
        pattern_phase = 2'(phase_index);
      end
    end
  endfunction

  // Advance of 32 UI leads to the previous position, because the pattern
  // repeats every 48 UI
  function automatic logic [1:0] next_pattern_phase(logic [1:0] phase_index);
    return phase_index == 2'd0 ? 2'd2 : phase_index - 2'd1;
  endfunction
  logic [1:0] clk_pattern_phase, track_pattern_phase;
  assign clk_pattern_phase = pattern_phase(mb_rx_clkp);
  assign track_pattern_phase = pattern_phase(mb_rx_trk);

  assert_phy_signal_translation_clk_word_is_pattern: assert property (
      mb_rx_clkp != '0 |-> clk_pattern_phase != 2'd3
  );

  assert_phy_signal_translation_track_word_is_pattern: assert property (
      mb_rx_trk != '0 |-> track_pattern_phase != 2'd3
  );

  assert_phy_signal_translation_clk_words_in_order: assert property (
      int'(clk_pattern_word_count) >= MAX_DETECT_WORDS ##1
      int'(clk_pattern_word_count) >= MAX_DETECT_WORDS |->
        clk_pattern_phase == next_pattern_phase($past(clk_pattern_phase))
  );

  assert_phy_signal_translation_track_words_in_order: assert property (
      int'(track_pattern_word_count) >= MAX_DETECT_WORDS ##1
      int'(track_pattern_word_count) >= MAX_DETECT_WORDS |->
        track_pattern_phase == next_pattern_phase($past(track_pattern_phase))
  );

  cover_phy_signal_translation_clk_detection_ends: cover property (
      int'(clk_pattern_word_count) >= MAX_DETECT_WORDS && mb_rx_clkp != '0 ##[1:8]
        mb_rx_clkp == '0 && phy_rx_clkp != '0 && !has_low_phase(clk_word_history)
  );

  assert_phy_signal_translation_rx_clk_req_unchanged: assert property (
      rx_clk_from_txq_req_out == rx_clk_from_txq_req_in
  );

  assert_phy_signal_translation_rx_clk_ack_unchanged: assert property (
      rx_clk_from_txq_ack_out == rx_clk_from_txq_ack_in
  );

  assert_phy_signal_translation_pll_lock_unchanged: assert property (
      pll_lock_out == pll_lock_in
  );

  // PLL lock of this PHY is deasserted in the cycle in which the rate
  // changes, so a new rate is acknowledged immediately. The clock registers
  // control that deassertion.
  assert_phy_signal_translation_freq_req_acknowledged: assert property (
      freq_ack == freq_req
  );

  ///////////////////
  // Tile controls //
  ///////////////////
  // Only PhyTest controls timing, delay and bit order
  assert_phy_signal_translation_other_tx_settings_kept: assert property (
      tx_rest_out == tx_rest_in
  );

  assert_phy_signal_translation_other_rx_settings_kept: assert property (
      rx_rest_out == rx_rest_in
  );

  assert_phy_signal_translation_phytest_owns_tx: assert property (
      !ctl_sel |->
        tx_enp_out == tx_enp_in && tx_enn_out == tx_enn_in &&
        tx_enp_eq_out == tx_enp_eq_in && tx_enn_eq_out == tx_enn_eq_in
  );

  assert_phy_signal_translation_phytest_owns_rx_term: assert property (
      !ctl_sel |-> rx_res_on_out == rx_res_on_in
  );

  for (genvar i = 0; i < NUM_TILES; i++) begin : g_lane
    logic [ENP_W-1:0] enp_in, enn_in, enp_out, enn_out;
    logic [EQ_W-1:0] enp_eq_in, enn_eq_in, enp_eq_out, enn_eq_out;
    assign enp_in = tx_enp_in[i*ENP_W +: ENP_W];
    assign enn_in = tx_enn_in[i*ENP_W +: ENP_W];
    assign enp_out = tx_enp_out[i*ENP_W +: ENP_W];
    assign enn_out = tx_enn_out[i*ENP_W +: ENP_W];
    assign enp_eq_in = tx_enp_eq_in[i*EQ_W +: EQ_W];
    assign enn_eq_in = tx_enn_eq_in[i*EQ_W +: EQ_W];
    assign enp_eq_out = tx_enp_eq_out[i*EQ_W +: EQ_W];
    assign enn_eq_out = tx_enn_eq_out[i*EQ_W +: EQ_W];

    // Lane that the controller disables is tri-stated, with every driver and
    // EQ segment off. ENP_EQ is active low.
    assert_phy_signal_translation_disabled_lane_tristated: assert property (
        ctl_sel && !tx_tile_enable[i] |->
          enp_out == '0 && enn_out == '0 && enp_eq_out == '1 && enn_eq_out == '0
    );

    // Enabled lane drives with the strength set by PhyTest, also in
    // electrical idle, which holds the lanes low with the Transmitters enabled
    assert_phy_signal_translation_enabled_lane_driven: assert property (
        ctl_sel && tx_tile_enable[i] |-> enp_out == enp_in && enn_out == enn_in
    );

    assert_phy_signal_translation_tx_eq_as_phytest_set: assert property (
        ctl_sel && tx_tile_enable[i] && (eq_en || eq_from_phytest) |->
          enp_eq_out == enp_eq_in && enn_eq_out == enn_eq_in
    );

    assert_phy_signal_translation_tx_eq_off: assert property (
        ctl_sel && tx_tile_enable[i] && !eq_en && !eq_from_phytest |->
          enp_eq_out == '1 && enn_eq_out == '0
    );
  end

  // Terminated lane uses every leg, or the code of the rate table
  logic [RES_W-1:0] expected_term_code;
  assign expected_term_code = term_from_rate_table ? term_code : '1;

  assert_phy_signal_translation_rx_term_from_controller: assert property (
      ctl_sel && !term_from_phytest |->
        rx_res_on_out == (term_en ? {NUM_TILES{expected_term_code}} : '0)
  );

  cover_phy_signal_translation_rx_term_from_rate_table: cover property (
      ctl_sel && !term_from_phytest && term_en && term_from_rate_table &&
        term_code != '0 && term_code != '1
  );

  cover_phy_signal_translation_rx_term_table_disabled: cover property (
      ctl_sel && !term_from_phytest && !term_en && term_from_rate_table &&
        term_code != '0
  );

  assert_phy_signal_translation_rx_term_from_phytest: assert property (
      ctl_sel && term_from_phytest |-> rx_res_on_out == rx_res_on_in
  );

  cover_phy_signal_translation_rx_term_disabled: cover property (
      ctl_sel && !term_from_phytest && !term_en &&
        rx_res_on_in[RES_W-1:0] != '0
  );

  cover_phy_signal_translation_rx_term_enabled: cover property (
      ctl_sel && !term_from_phytest && term_en &&
        rx_res_on_in[RES_W-1:0] == '0
  );

  cover_phy_signal_translation_tx_eq_from_phytest: cover property (
      ctl_sel && eq_from_phytest && !eq_en && tx_data_en[0] &&
        tx_enn_eq_in[EQ_W-1:0] != '0
  );

  cover_phy_signal_translation_idle_lane_driven: cover property (
      ctl_sel && idle_tx && tx_data_en[0] && tx_enp_in[ENP_W-1:0] != '0
  );

  cover_phy_signal_translation_one_lane_disabled: cover property (
      ctl_sel && !tx_data_en[0] && tx_data_en[1]
  );

endmodule

bind PhySignalTranslationView phy_signal_translation_fv u_fv (.*, .pattern_start_ui());

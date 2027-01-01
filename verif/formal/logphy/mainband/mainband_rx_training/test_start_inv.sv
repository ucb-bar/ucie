// Relates the state of the reader and the aligner in a test of known length to
// the words that arrived, for words of more than 8 UI

module test_start_inv
  import verif_cfg_pkg::*;
#(
  localparam int WORD_UI = SER_RATIO,
  localparam int UI_INDEX_WIDTH = $clog2(SER_RATIO)
) (
  input logic clk,
  input logic rst,
  input logic rx_valid,

  // Test, and the state of test_start_fv for it
  input logic opens,
  input logic done,
  input logic mine_now,
  input logic mine,
  input logic test_window,
  input logic test_window_q,
  input logic resp,
  input logic burst,
  input logic burst_q,
  input logic [1:0] test_type,
  input logic [1:0] test_type_q,
  input logic [15:0] burst_ui,
  input logic [15:0] burst_ui_q,
  input logic [15:0] iterations,
  input logic [15:0] iterations_q,
  input logic [15:0] test_threshold,
  input logic told,
  input logic first,
  input logic waits,
  input logic unsure,
  input logic doubt,
  input logic whole,
  input logic sure,
  input logic [$clog2(2*WORD_UI)-1:0] next_at,
  input logic [15:0] rest,
  input logic [23:0] wrong_ui_count,
  input logic [WORD_UI-1:0] word_wrong_ui,
  input logic [$clog2(2*WORD_UI)-1:0] from,
  input logic [31:0] size,

  // PHY words since the test opened, and whether the pattern has begun
  input logic [15:0] heard,
  input logic noisy_q,
  input logic began,
  input logic [23:0] arrived,

  // Aligner's test inputs, its position and its outputs
  input logic test_opens,
  input logic test_framed,
  input logic test_running,
  input logic test_one_group,
  input logic [UI_INDEX_WIDTH-1:0] test_first_ui,
  input logic active,
  input logic found,
  input logic start_waits,
  input logic [7:0] may_start,
  input logic [UI_INDEX_WIDTH-1:0] offset,

  // No word that the aligner received so far marks a start, and its state is as
  // first_start_inv describes
  input logic none_left,
  input logic aligner_ok,
  input logic had_word,
  input logic [WORD_UI-1:0] valid_q,
  input logic [WORD_UI-2:0] prev_vld,

  // Reader's copy of the request, and its counters. The pipe holds one
  // word, and the counter stops once it exceeds the threshold.
  input logic reads,
  input logic [1:0] type_reg,
  input logic in_a_row,
  input logic burst_reg,
  input logic [15:0] ui_reg,
  input logic [15:0] thr_reg,
  input logic [15:0] words_run,
  input logic [15:0] words_left,
  input logic [15:0] bursts_left,
  input logic saw,
  input logic takes,
  input logic [WORD_UI-1:0] now_off,
  input logic piped,
  input logic counted,
  input logic [WORD_UI-1:0] xor_vld,
  input logic [$clog2(WORD_UI):0] pop_vld,
  input logic [16:0] cnt_vld,
  input logic held_vld
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic live, known;
  logic [15:0] word_count;
  assign live = mine && !opens && (test_window_q || resp);
  assign known = live && !doubt && iterations_q != '0;
  assign word_count = 16'((32'(burst_ui_q) + WORD_UI - 1) / WORD_UI);

  // Reader has the test as requested
  assert_test_start_inv_typed: assert property (mine && !opens |->
    type_reg == test_type_q && reads == test_window_q && !in_a_row &&
    burst_reg == burst_q && ui_reg == burst_ui_q && thr_reg == test_threshold &&
    words_run == word_count && burst_ui_q != '0 && burst_ui_q[2:0] == '0 &&
    (burst_q || iterations_q == 16'd1));

  // Aligner receives the test request as long as the test is open
  assert_test_start_inv_asks: assert property (mine_now && test_window |->
    test_framed && !active && test_opens == opens &&
    test_first_ui == UI_INDEX_WIDTH'(burst_ui) &&
        test_one_group == (burst_ui == 16'd8));

  assert_test_start_inv_sure: assert property (doubt |-> told);

  // First word of 8 UI at the end of the last PHY word would have been output
  // with it
  logic [15:0] wrong_at_end;
  logic no_end;
  assign wrong_at_end = valid_q[WORD_UI-1 -: 16] ^ 16'h0F00;
  assign no_end = !(had_word && !told && burst_ui_q % WORD_UI == 8) ||
                  !$onehot0(wrong_at_end) && wrong_at_end != 16'h0300;

  // State up to the first word, and after it. These facts hold only together,
  // as the aligner depends on the reader and the reader on the aligner.
  logic wait_ok, run_ok, place_ok;
  assign wait_ok = waits == told && none_left && aligner_ok && no_end &&
    !test_running && !saw && words_left == word_count && rest == burst_ui_q &&
    wrong_ui_count == '0 && bursts_left == (burst_q ? iterations_q : '0) &&
        !piped && !counted;
  assign run_ok = saw && !waits &&
    (rest != '0 ? 32'(rest) == 32'(words_left) * WORD_UI &&
        words_left < word_count &&
                  bursts_left == (burst_q ? iterations_q : '0) :
                  burst_q ? bursts_left < iterations_q :
                  words_left == '0 && bursts_left == '0);
  assign place_ok = rest == '0 ||
    found && start_waits == waits && 32'(next_at) <= WORD_UI &&

    // No other start follows before that word
    may_start == '0 &&

    // Next word ends in the incoming PHY word
    32'(next_at) + (first &&
        burst_ui_q % WORD_UI != 0 ?
        32'(burst_ui_q % WORD_UI) : WORD_UI) > WORD_UI &&
    offset == UI_INDEX_WIDTH'(WORD_UI - 32'(next_at));
  logic state_ok;
  assign state_ok = (first ? wait_ok : told && run_ok) && (!told || place_ok) &&

    // Both hold the same last word
    (!told && !had_word || prev_vld == valid_q[WORD_UI-1:1]);

  assert_test_start_inv_state: assert property (
      known && test_window_q |-> state_ok
  );

  // State is kept for the verdict
  assert_test_start_inv_kept: assert property (known && !test_window_q |->
    (!first ? told && run_ok :
     words_left == word_count && rest == burst_ui_q && wrong_ui_count == '0 &&
     bursts_left == (burst_q ? iterations_q : '0) && !piped && !counted));

  assert_test_start_inv_none: assert property (known && first |-> !held_vld);

  // Reader accepts the same words, with the same wrong UI
  logic goes_on;
  assign goes_on = mine_now && test_window && iterations != '0 && !unsure &&
                   (opens || !doubt && !done &&
                             (!burst_q || !told || rest != '0));

  assert_test_start_inv_takes: assert property (
      goes_on && rx_valid |-> takes == whole
  );

  assert_test_start_inv_now: assert property (
      goes_on && whole && sure |-> now_off == word_wrong_ui
  );
  logic [WORD_UI-1:0] wrong_ui_q;
  logic whole_q, sure_q;
  always_ff @(posedge clk) {whole_q, sure_q} <= rst ? '0 : {whole, sure};
  always_ff @(posedge clk) if (whole) wrong_ui_q <= word_wrong_ui;

  assert_test_start_inv_pipe: assert property (
      known && (!burst_q || rest != '0 || whole_q) |-> piped == whole_q
  );

  assert_test_start_inv_piped: assert property (known && whole_q |->
    piped && (!sure_q || xor_vld == wrong_ui_q));

  assert_test_start_inv_number: assert property (known && piped |->
    32'(pop_vld) == $countones(xor_vld));

  // In Burst mode later bursts add to the total
  logic [23:0] total;
  assign total = 24'(cnt_vld) + (piped ? 24'(pop_vld) : 24'd0);

  assert_test_start_inv_count: assert property (
      known && cnt_vld <= 17'(test_threshold) |->
        total >= wrong_ui_count && (burst_q && rest == '0 ||
            total == wrong_ui_count)
  );

  assert_test_start_inv_held: assert property (
      known && !counted && held_vld |-> cnt_vld <= 17'(test_threshold)
  );

  // If only the end of an older pattern arrived, each UI of the length after
  // the words that the PHY had kept is silent. Half of the pattern's UI are
  // high, so half of the silent UI count as wrong.
  localparam int PHY_WORDS = RX_WORDS_IN_PHY;
  logic [15:0] silent_ui, chunk_ui, heard_now;
  logic [31:0] gone_ui, ui_until_now;
  function automatic logic [15:0] highs(logic [15:0] ui_count);
    highs = 16'(ui_count / 8 * 4) + (ui_count % 8 > 4 ?
        ui_count % 8 - 16'd4 : 16'd0);
  endfunction
  assign heard_now = opens ? '0 : heard;

  // UI of the output word that arrived after the words that the PHY had kept.
  // The output word ends in the incoming PHY word.
  assign chunk_ui = 32'(heard_now) > PHY_WORDS ? 16'(size) :
    32'(heard_now) < PHY_WORDS ? '0 :
    32'(from) + size - WORD_UI > 0 ? 16'(32'(from) + size - WORD_UI) : '0;
  always_ff @(posedge clk) begin
    if (rst || !mine_now) silent_ui <= '0;
    else if (whole) silent_ui <= (first || opens ? '0 : silent_ui) + chunk_ui;
    else if (opens) silent_ui <= '0;
  end
  logic only_old;
  assign only_old = known && noisy_q && !began;

  assert_test_start_inv_small: assert property (
      known |-> wrong_ui_count <= 24'(burst_ui_q - rest)
  );

  assert_test_start_inv_heard: assert property (
      known && test_window_q && (told || had_word) |-> heard != '0
  );

  assert_test_start_inv_quiet: assert property (
      only_old && test_window_q && 32'(heard) > PHY_WORDS |-> valid_q == '0
  );

  assert_test_start_inv_silent: assert property (only_old |->
    wrong_ui_count >= 24'(highs(silent_ui)) && silent_ui <= burst_ui_q - rest &&
    (!first && 32'(heard) > PHY_WORDS || silent_ui == '0));

  // The other UI arrived in the kept words
  assign ui_until_now = 32'(heard) == '0 ?
      0 : (32'(heard) - 1) * WORD_UI + 32'(next_at);

  assert_test_start_inv_within: assert property (only_old && told |->
    32'(burst_ui_q - rest - silent_ui) <= PHY_WORDS * WORD_UI &&
    (rest == '0 || !test_window_q ||
        32'(burst_ui_q - rest - silent_ui) <= ui_until_now));

  // Continuous pattern of which nothing arrived is still in the PHY
  assert_test_start_inv_sent: assert property (
      live && !began |->
      arrived == '0 && (test_window_q || burst_q ||
          32'(burst_ui_q) <= PHY_WORDS * WORD_UI)
  );

endmodule

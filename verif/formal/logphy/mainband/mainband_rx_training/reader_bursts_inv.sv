// Relates the state of pattern_reader between two words of a test to the words
// of the checkers, for the facts of aligner_bursts_inv. burst_errors_fv judges
// the test.

module reader_bursts_inv
  import verif_cfg_pkg::*;
#(
  localparam int WORD_UI = SER_RATIO
) (
  input logic clk,
  input logic rst,

  // Test of burst_errors_fv, and its words in aligner_bursts_fv
  input logic on,
  input logic opens,

  // burst_errors_fv also judges the test, and both remote models are at the
  // same position
  input logic judges,
  input logic same,
  input logic same_now,
  input logic [WORD_UI-1:0] same_ui,

  // Aligner outputs a word, by the model of aligner_bursts_fv
  input logic aligner_leaves,
  input logic [15:0] burst_ui,
  input logic [15:0] iterations,
  input logic burst,
  input logic [15:0] words,
  input logic [15:0] idle_place,
  input logic [15:0] over,
  input logic saw,

  // Reader's own state
  input logic [15:0] ui_reg,
  input logic burst_reg,
  input logic saw_reg,
  input logic [15:0] words_run,
  input logic [15:0] words_left,
  input logic [15:0] bursts_left,

  // Test up to its verdict, the position of its first word and its Lane
  input logic test,
  input logic mine,
  input logic [15:0] iterations_q,
  input logic test_window_q,
  input logic resp,
  input logic done,
  input logic is_id,
  input logic [1:0] test_type,
  input logic [1:0] typ_now,
  input logic uses,
  input logic is_burst,
  input logic lane_used,
  input logic [15:0] test_threshold,
  input logic [$clog2(N_LANES)-1:0] tracked_lane,
  input logic runs,
  input logic signed [18:0] at,
  input logic [15:0] nth,
  input logic [16:0] gap,
  input logic runs_now,
  input logic signed [18:0] at_now,
  input logic [15:0] nth_now,
  input logic signed [18:0] period,
  input logic [WORD_UI-1:0] last,
  input logic [WORD_UI-1:0] prev_lane,
  input logic [WORD_UI-1:0] prev_vld,

  // Last word in aligner_bursts_inv, valid after a first word
  input logic [WORD_UI-1:0] prev_too,
  input logic word_was,
  input logic [WORD_UI-1:0] previous_wrong,

  // Word is output, with its wrong UI. Bursts and wrong UI so far.
  input logic word,
  input logic leaves,
  input logic [WORD_UI-1:0] word_wrong,
  input logic [$clog2(WORD_UI)-1:0] ends_at,
  input logic [WORD_UI-1:0] mask,
  input logic [WORD_UI-1:0] want_vld,
  input logic [WORD_UI-1:0] want_data,
  input logic [15:0] came_count,
  input logic [23:0] error_count,

  // Reader's pipe, counters and verdicts for the slot of Valid and for the
  // slot of the tracked Lane
  input logic takes,
  input logic reads,
  input logic [1:0] type_reg,
  input logic in_a_row,
  input logic piped,
  input logic [WORD_UI-1:0] sent,
  input logic [WORD_UI-1:0] now_vld,
  input logic [WORD_UI-1:0] now_lane,
  input logic counted,
  input logic [15:0] thr_reg,
  input logic [WORD_UI-1:0] xor_vld,
  input logic [WORD_UI-1:0] xor_lane,
  input logic [$clog2(WORD_UI):0] pop_vld,
  input logic [$clog2(WORD_UI):0] pop_lane,
  input logic [16:0] cnt_vld,
  input logic [16:0] cnt_lane,
  input logic held_vld,
  input logic held_lane,

  // Events that fail a test immediately:
  // - words ahead of the start that look like the pattern
  // - a start in the middle of such a word
  // - words that never arrived
  input logic [4:0] words_ahead,
  input logic crowded_reg,
  input logic looked,
  input logic [23:0] arrived,
  input logic [15:0] heard,
  input logic last_right,
  input logic began
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic all_ok;
  assign all_ok = ui_reg == burst_ui && burst_reg == burst && saw_reg == saw &&
    words_run == words && over <= iterations &&
    words_left == (!saw ? words : idle_place < words ?
        words - idle_place : '0) &&
    (!saw || idle_place != '0) && (saw || idle_place == '0 && over == '0) &&
    (!saw || burst || (over != '0) == (idle_place >= words)) &&
    (!burst || bursts_left == iterations - over && (over < iterations ||
                                              !saw || idle_place >= words));

  assert_reader_bursts_inv_words: assert property (on && !opens |-> all_ok);

  assert_reader_bursts_inv_same: assert property (
      on |-> judges && (opens || same)
  );

  assert_reader_bursts_inv_sized: assert property (on |->
    burst_ui != '0 && burst_ui[2:0] == '0 && (burst ||
        iterations == 16'd1) && iterations != '0 &&
    (typ_now != 2'd2 || !burst_ui[3]));

  // Both models agree on this word too, first on its position and then on its
  // UI
  assert_reader_bursts_inv_same_now: assert property (on && word |-> same_now);
  for (genvar ui_index = 0; ui_index < WORD_UI; ui_index++) begin : g_same
    assert_reader_bursts_inv_same_ui: assert property (
        on && word |-> same_ui[ui_index]
    );
  end

  // Reader accepts exactly the words of the bursts. A word that arrives
  // with done is too late for the verdict.
  assert_reader_bursts_inv_as_aligned: assert property (
      on && word |-> takes == aligner_leaves
  );

  assert_reader_bursts_inv_takes: assert property (
      on && word && (opens || !done) |-> takes == leaves
  );

  // Burst from whose first UI `at` counts, and the number of completed
  // bursts
  logic signed [18:0] length, first_len, idle_len;
  assign length = 19'(signed'({1'b0, burst_ui}));
  assign first_len = burst_ui % WORD_UI == 0 ?
      19'(WORD_UI) : 19'(burst_ui % WORD_UI);
  assign idle_len = 19'(signed'({1'b0, gap}));

  assert_reader_bursts_inv_at: assert property (on && !opens && runs |->
    at >= 0 && nth <= iterations && (nth >= iterations ||
        at <= length + idle_len) &&
    (over == nth || nth < iterations && over == nth + 16'd1 && at >= length) &&
    (over != nth || nth >= iterations || at < length || at < 4) &&
    saw == (nth != '0 || at >= first_len));

  // Between two bursts all words of the last burst have arrived. Within a burst
  // their number follows from the position of the remote.
  assert_reader_bursts_inv_pos: assert property (
      on && !opens && runs && saw && idle_place < words |->
        over == nth && at >= first_len && at < length &&
        19'(idle_place) == 19'sd1 + ((at - first_len) >>> $clog2(WORD_UI))
  );

  assert_reader_bursts_inv_ran: assert property (on && !opens && saw |-> runs);

  // Both checkers of the aligner keep the same last word
  assert_reader_bursts_inv_same_prev: assert property (
      word_was |-> prev_too == prev_vld
  );

  // ID starts with each burst, and its UI so far were correct
  logic [15:0] id;
  logic lane_matches, valid_matches;
  assign id = {4'b1010, 8'(tracked_lane), 4'b1010};
  always_comb begin
    {lane_matches, valid_matches} = 2'b11;
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      logic signed [18:0] count_from;
      count_from = at - 19'(WORD_UI) + 19'(ui_index);
      if (count_from >= 0 && count_from < 19'(burst_ui) &&
          prev_lane[ui_index] != id[count_from[3:0]]) begin
        lane_matches = 1'b0;
      end
      if (count_from >= 0 && count_from < 19'(burst_ui) &&
          prev_vld[ui_index] != (!count_from[2] ^ previous_wrong[ui_index])) begin
        valid_matches = 1'b0;
      end
    end
  end

  assert_reader_bursts_inv_lane: assert property (
      on && !opens && runs && is_id |->
      lane_matches || over >= iterations
  );

  // Valid follows the pattern, except for the wrong UI
  assert_reader_bursts_inv_prev: assert property (on && !opens && runs |->
    valid_matches || over >= iterations);

  // UI of a word that count, and those that are wrong, for each position at
  // which the word can end. An ID begins with every word.
  localparam logic [WORD_UI-1:0] VALID_WORD = {WORD_UI/8{8'h0F}};
  logic [WORD_UI-1:0] id_bits;
  always_comb begin
    for (int ui_index =
        0; ui_index < WORD_UI; ui_index++) id_bits[ui_index] = id[ui_index % 16];
  end

  assert_reader_bursts_inv_sent: assert property (
      on && word && takes && (opens || !done) |-> sent == mask
  );
  for (genvar end_ui = 0; end_ui < WORD_UI; end_ui++) begin : g_ends
    assert_reader_bursts_inv_wrong_vld: assert property (
        on && leaves && 32'(ends_at) == end_ui |->
        ((want_vld ^ VALID_WORD) & mask) == word_wrong
    );

    assert_reader_bursts_inv_right_id: assert property (
        on && leaves && 32'(ends_at) == end_ui && typ_now == 2'd2 |->
          ((want_data ^ id_bits) & mask) == '0
    );
  end

  // Reader writes exactly this word into its pipe
  assert_reader_bursts_inv_now_vld: assert property (
      on && leaves |-> now_vld == word_wrong
  );

  assert_reader_bursts_inv_now_lane: assert property (
      on && leaves && typ_now == 2'd2 && uses |-> now_lane == '0
  );

  // Pipe holds the last output word, with its wrong UI
  logic live;
  assign live = test && !opens && (test_window_q || resp);
  logic [WORD_UI-1:0] wrong_piped;
  always_ff @(posedge clk) if (leaves) wrong_piped <= word_wrong;

  // aligner_bursts_fv judges the test as long as burst_errors_fv does
  assert_reader_bursts_inv_on: assert property (live && test_window_q |-> on);

  assert_reader_bursts_inv_typed: assert property (test && !opens |->
    test_type == type_reg && test_window_q == reads && !in_a_row &&
    is_burst == burst_reg);

  assert_reader_bursts_inv_in_pipe: assert property (
      live && piped |-> $past(leaves)
  );
  for (genvar ui_index = 0; ui_index < WORD_UI; ui_index++) begin : g_piped
    assert_reader_bursts_inv_piped_vld: assert property (live && piped |->
      xor_vld[ui_index] == wrong_piped[ui_index]);

    assert_reader_bursts_inv_piped_lane: assert property (
        live && piped && is_id && lane_used |-> !xor_lane[ui_index]
    );
  end

  assert_reader_bursts_inv_number: assert property (live && piped |->
    32'(pop_vld) == $countones(xor_vld) &&
    (is_id && lane_used -> 32'(pop_lane) == $countones(xor_lane)));

  // Counter stops once it is over the threshold
  logic [23:0] total;
  assign total = 24'(cnt_vld) + (piped ? 24'(pop_vld) : 24'd0);

  assert_reader_bursts_inv_count: assert property (
      live |-> thr_reg == test_threshold &&
      (total == error_count ||
          cnt_vld > test_threshold && error_count > 24'(test_threshold)) &&
      (is_id && lane_used -> cnt_lane == '0)
  );

  // Completed bursts by the remote's count and by the reader's. At most one
  // burst ends in a word, as two bursts never share a word.
  function automatic logic ends_here(logic signed [18:0] place);
    ends_here = place >= 0 && place < 19'(WORD_UI);
  endfunction
  logic one_ends, next_ends;
  assign one_ends = nth_now < iterations && ends_here(length - 19'sd1 - at_now);
  assign next_ends = 17'(nth_now) + 17'd1 < 17'(iterations) &&
                     ends_here(period + length - 19'sd1 - at_now);

  assert_reader_bursts_inv_one_last: assert property (
      on && word |-> $onehot0(last)
  );
  for (genvar ui_index = 0; ui_index < WORD_UI; ui_index++) begin : g_last
    assert_reader_bursts_inv_last_ui: assert property (
        on && word && runs_now |-> last[ui_index] ==
        (one_ends && length - 19'sd1 - at_now == 19'(ui_index) ||
         next_ends && period + length - 19'sd1 - at_now == 19'(ui_index))
    );
  end

  assert_reader_bursts_inv_last: assert property (
      on && word && runs_now |-> (last != '0) == (one_ends || next_ends)
  );

  assert_reader_bursts_inv_none_last: assert property (
      on && word && !runs_now |-> last == '0
  );

  assert_reader_bursts_inv_ended: assert property (live && on |->
    came_count == (!runs ? '0 : nth + 16'(nth < iterations && at >= length)));

  assert_reader_bursts_inv_came: assert property (live |->
    (!on || came_count == over) && came_count <= iterations &&
    (is_burst ? bursts_left == iterations - came_count :
                bursts_left == '0 && (came_count == '0 || words_left == '0)));

  // Continuous pattern is one burst
  assert_reader_bursts_inv_once: assert property (
      mine && !opens && !is_burst |-> iterations_q == 16'd1
  );

  // Verdict so far, once a word has been counted
  logic any_word_counted;
  always_ff @(posedge clk) begin
    if (rst || opens) any_word_counted <= 1'b0;
    else any_word_counted <= any_word_counted || piped;
  end

  assert_reader_bursts_inv_held: assert property (live |->
    (counted -> any_word_counted) && (came_count != '0 -> any_word_counted ||
        piped) &&
    (counted || held_vld == (any_word_counted && cnt_vld <= test_threshold)) &&
    (is_id && lane_used && !counted -> held_lane == any_word_counted));

  // Up to the start, the words that count as ahead are among those that the PHY
  // had kept. The last word is counted with the next one.
  localparam int PHY_WORDS = RX_WORDS_IN_PHY;

  assert_reader_bursts_inv_ahead: assert property (live |->
    32'(words_ahead) <= PHY_WORDS && !crowded_reg &&
    (!test_window_q || saw_reg || runs ||
     32'(words_ahead) + 32'(looked) <= 32'(heard) &&
     32'(words_ahead) + 32'(looked) <= PHY_WORDS));

  // Reader also finds enough high UI in a last word that is right. The UI
  // of a Continuous pattern that have arrived follow from the position of the
  // remote.
  assert_reader_bursts_inv_looked: assert property (
      live && last_right |-> looked
  );

  assert_reader_bursts_inv_arrived: assert property (on && !opens && !burst |->
    (runs ? at >= 0 && (over != '0 || arrived == 24'(at)) : arrived == '0));

  // Number of words missing at the end is at most what the PHY keeps
  assert_reader_bursts_inv_missing: assert property (
      live && !is_burst && !test_window_q |->
      32'(words_left) <= PHY_WORDS
  );

  assert_reader_bursts_inv_some: assert property (
      live && last_right |-> any_word_counted || piped
  );

  // Nothing is counted before the pattern begins
  assert_reader_bursts_inv_none: assert property (live && !began |->
    !(on && runs) && came_count == '0 && !any_word_counted && !piped);

endmodule

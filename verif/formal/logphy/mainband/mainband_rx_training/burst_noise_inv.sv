// Shows why a Burst mode test with no errors allowed fails if any UI of a burst
// was wrong, for words of more than 8 UI. Once the reader is behind the remote,
// it stays behind.

module burst_noise_inv
  import verif_cfg_pkg::*;
#(
  localparam int WORD_UI = SER_RATIO,
  localparam int UI_INDEX_WIDTH = $clog2(SER_RATIO),
  localparam int UI_POSITION_WIDTH = 20
) (
  input logic clk,
  input logic rst,

  // Test
  input logic opens,
  input logic mine,
  input logic test_window_q,
  input logic resp,
  input logic taken,
  input logic burst_q,
  input logic noisy_q,
  input logic other,
  input logic told,

  // Words of the first burst, as test_start_fv derives them from Valid
  // alone
  input logic first_goes_on,
  input logic whole,
  input logic begins_first,
  input logic [$clog2(2*WORD_UI)-1:0] whole_from,
  input logic [15:0] burst_ui_q,
  input logic [15:0] iterations_q,
  input logic [15:0] burst_ui,
  input logic [15:0] iterations,
  input logic [15:0] idle_length_q,
  input logic [15:0] test_threshold,

  // Remote
  input logic runs,
  input logic runs_now,
  input logic [15:0] nth,
  input logic [15:0] nth_now,
  input logic signed [18:0] at,
  input logic signed [18:0] at_next,
  input logic signed [18:0] period,
  input logic [16:0] gap,
  input logic [16:0] gap_now,
  input logic had_word,
  input logic [WORD_UI-1:0] in_burst,
  input logic [WORD_UI-1:0] wrong,

  // UI of the last word, by which burst_errors_fv judges the start
  input logic [WORD_UI-1:0] early_q,
  input logic [WORD_UI-1:0][2:0] place_q,

  // State of the aligner. It consists of the start of the next word, a waiting
  // start, the positions at the end of the last word where a start may be, and
  // the start of this word.
  input logic [UI_INDEX_WIDTH-1:0] shift_reg,
  input logic waits,
  input logic found,
  input logic [2:0] test_idle_ui,
  input logic [7:0] may_start,
  input logic as_it_starts,
  input logic [UI_INDEX_WIDTH-1:0] start_pos,
  input logic late,
  input logic [UI_INDEX_WIDTH-1:0] late_shift,

  // Reader
  input logic takes,
  input logic first_is_short,
  input logic saw,
  input logic [15:0] words_run,
  input logic [15:0] words_left,
  input logic [15:0] bursts_left,
  input logic passes,
  input logic over_noisy,
  input logic all_came,
  input logic [15:0] came_count,

  // Wrong UI of the bursts so far, as the rules count them
  input logic [33:0] wrong_ui,
  input logic rx_valid,
  input logic [WORD_UI-1:0] rx_vld,
  input logic [WORD_UI-1:0] valid_q,
  input logic [WORD_UI-1:0] now_off,
  input logic [$clog2(WORD_UI):0] pop_vld,
  input logic piped,
  input logic [WORD_UI-1:0] xor_vld,
  input logic [16:0] cnt_vld
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  typedef logic signed [UI_POSITION_WIDTH-1:0] count_t;
  logic ours, live, all_words_valid, in_words;
  assign ours = mine && !opens && (test_window_q ||
      resp) && burst_q && noisy_q &&
                iterations_q != '0;
  assign live = ours && !other && told;
  assign all_words_valid = cnt_vld == '0 && !(piped && xor_vld != '0);
  assign in_words = words_left != '0 && saw;

  // Position of the remote, which continues to count after the last burst
  count_t past, at_x;
  assign at_x = nth < iterations_q || !runs ? count_t'(at) : past;
  always_ff @(posedge clk) begin
    if (taken && runs_now) begin
      past <= nth_now < iterations ?
        count_t'(at_next) - (at_next >= period ?
            count_t'(period) : count_t'(0)) :
        past > count_t'(1 << (UI_POSITION_WIDTH - 3)) ?
            past : past + count_t'(WORD_UI);
    end
  end
  logic [16:0] previous_gap;
  always_ff @(posedge clk) begin
    if (taken && runs_now && at_next >= period && (opens || nth < iterations_q)) begin
      previous_gap <= gap_now;
    end
  end

  // Earliest start of the next word, counted from the first UI of the next PHY
  // word. If a burst starts where the last word of another burst would end, the
  // output word starts there, and the missing UI are low.
  count_t next_q, from, size, first_size, end_reg, place;
  assign next_q = count_t'({1'b0, shift_reg}) + count_t'(1) - count_t'(WORD_UI);
  assign first_size = burst_ui % WORD_UI == 0 ?
      count_t'(WORD_UI) : count_t'(burst_ui % WORD_UI);
  assign size = first_is_short ?
      count_t'(burst_ui % WORD_UI) : count_t'(WORD_UI);
  assign from = as_it_starts ? count_t'({1'b0, start_pos}) :
    late ? count_t'({1'b0,
        late_shift}) + count_t'(1) - count_t'(WORD_UI) : next_q;
  always_ff @(posedge clk) begin
    if (taken) begin
      end_reg <= !takes ? -count_t'(WORD_UI) :
                 from + size > count_t'(WORD_UI) ?
                     count_t'(0) : from + size - count_t'(WORD_UI);
    end
  end
  assign place = waits ? next_q : end_reg;

  // Burst of the remote at that position, and the UI in it. An idle counts
  // as the end of the preceding burst.
  logic [16:0] sent_burst_index, taken_burst_index, taken_ui, sent_burst_ui;
  count_t there, back;
  assign there = at_x + place;
  assign back = there + count_t'({1'b0, previous_gap}) + count_t'({1'b0,
      burst_ui_q});
  always_comb begin
    if (!runs || there < 0 && nth == '0) {sent_burst_index, sent_burst_ui} = '0;
    else if (there < 0) begin
      sent_burst_index = 17'(nth) - 17'd1;
      sent_burst_ui = back < 0 ? '0 : back > count_t'({1'b0, burst_ui_q}) ?
          17'(burst_ui_q) :
                                                            17'(back);
    end else begin
      sent_burst_index = 17'(nth);
      sent_burst_ui = nth >= iterations_q ? '0 :
        there > count_t'({1'b0, burst_ui_q}) ? 17'(burst_ui_q) : 17'(there);
    end
  end

  // The same for the reader
  assign taken_burst_index = 17'(iterations_q) - 17'(bursts_left);
  assign taken_ui = in_words ? 17'(burst_ui_q) - 17'({words_left,
      {UI_INDEX_WIDTH{1'b0}}}) : '0;

  // All bursts start on the grid of the Idle Count. on_grid also shows whether
  // the last burst of the reader did, relative to the positions of the remote's
  // bursts.
  logic on_grid;
  logic [2:0] last_burst_phase, grid_phase;
  assign last_burst_phase = 3'(taken_burst_index) - 3'(!in_words &&
      !waits) - 3'(nth);
  always_comb begin
    grid_phase = 3'(shift_reg) + 3'd1 + 3'(at_x);

    // Reader is one burst behind the remote's burst, or one or two ahead
    if (last_burst_phase == 3'd7) grid_phase += idle_length_q[2:0];
    if (last_burst_phase == 3'd6) grid_phase += {idle_length_q[1:0], 1'b0};
    if (last_burst_phase == 3'd1) grid_phase -= idle_length_q[2:0];
  end
  assign on_grid = grid_phase == '0;

  // Wrong UI ahead of that position
  logic wrong_earlier, wrong_ahead;
  logic [WORD_UI-1:0] wrong_q;
  always_ff @(posedge clk) begin
    if (rst || opens && !taken) {wrong_earlier, wrong_q} <= '0;
    else if (taken) begin
      wrong_q <= wrong & in_burst;
      wrong_earlier <= !opens && (wrong_earlier || wrong_q != '0);
    end
  end
  always_comb begin
    wrong_ahead = wrong_earlier;
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      if (wrong_q[ui_index] && count_t'(ui_index) - count_t'(WORD_UI) < place) begin
        wrong_ahead = 1'b1;
      end
    end
  end

  // Reader is level with the remote, behind it in the same burst, or behind
  // by one or more bursts. After a missed start the next start is at least 8 UI
  // late, and so is the end of that burst. The idle at that end then counts as
  // wrong UI, unless it is too short and off the grid. An idle of up to 4 UI
  // can pass for the low UI of a frame, so such bursts count as one.
  logic level, one_behind, far_behind, late_in_burst, grid_ok, waiting;
  assign waiting = taken_ui == '0 && !waits;
  assign grid_ok = idle_length_q >= 16'd8 || on_grid;
  assign level = !wrong_ahead && on_grid &&
    (sent_burst_index == taken_burst_index && sent_burst_ui == taken_ui ||
     taken_ui == '0 && sent_burst_index + 17'd1 == taken_burst_index &&
         sent_burst_ui == 17'(burst_ui_q));
  assign late_in_burst = sent_burst_index == taken_burst_index && (
    grid_ok && taken_ui + 17'd8 <= sent_burst_ui ||
    taken_ui == '0 && sent_burst_ui == 17'(burst_ui_q) ||
    waiting && on_grid && sent_burst_ui != '0);
  assign one_behind = sent_burst_index == taken_burst_index + 17'd1 &&
    (taken_ui <= sent_burst_ui ||
     previous_gap <= 17'd4 && on_grid &&
       taken_ui + 17'd8 <= 17'(burst_ui_q) + previous_gap + sent_burst_ui);
  assign far_behind = sent_burst_index > taken_burst_index + 17'd1;

  // Next word starts where the last one ended, unless a burst starts there
  logic places_ok;
  always_comb begin
    places_ok = (saw ? words_left < words_run : waits) && found &&
      bursts_left <= iterations_q &&
      (!in_words || !waits && end_reg == next_q && bursts_left != '0) &&
      (!waits || next_q >= end_reg && next_q + first_size > 0 &&
                 bursts_left != '0) &&
      end_reg >= -count_t'(WORD_UI) && end_reg <= count_t'(0);
    for (int ui_index = 0; ui_index < 8; ui_index++) begin
      if (may_start[ui_index] && (in_words || waits ||
          end_reg > -count_t'(ui_index + 1))) begin
        places_ok = 1'b0;
      end
    end
  end
  logic seen_one, pass_held;
  assign pass_held = live && saw;
  assign seen_one = live && test_window_q;

  assert_burst_noise_inv_places: assert property (seen_one |-> places_ok);

  // Word that the reader accepts is the data that arrived at that position,
  // and the pipe does not change it
  logic [WORD_UI-1:0] wrong_here, wrong_before;
  logic taken_q;
  assign wrong_here = (WORD_UI'({rx_vld,
      valid_q} >> (from + count_t'(WORD_UI))) ^ {WORD_UI/8{8'h0F}}) &
                    ({WORD_UI{1'b1}} >> (count_t'(WORD_UI) - size));
  always_ff @(posedge clk) taken_q <= !rst && taken && takes;
  always_ff @(posedge clk) if (taken && takes) wrong_before <= wrong_here;

  assert_burst_noise_inv_from: assert property (
      live && taken && takes |-> from >= -count_t'(WORD_UI) &&
        (from + size <= count_t'(WORD_UI) ||
            as_it_starts && from + count_t'(8) <= count_t'(WORD_UI))
  );

  assert_burst_noise_inv_word: assert property (live && taken && takes |->
    now_off == wrong_here);

  assert_burst_noise_inv_piped: assert property (live |-> piped == taken_q &&
    (!piped || xor_vld == wrong_before));

  assert_burst_noise_inv_number: assert property (live && piped |->
    32'(pop_vld) == $countones(xor_vld));

  // First burst starts where Valid marked it
  assert_burst_noise_inv_first: assert property (
      first_goes_on && rx_valid && whole && begins_first |->
      from == count_t'({1'b0, whole_from}) - count_t'(WORD_UI)
  );

  // Wrong UI remains recorded until the test ends
  assert_burst_noise_inv_clean: assert property (
      live && !all_words_valid ##1 live |-> !all_words_valid
  );

  // Aligner has the Idle Count of the test
  assert_burst_noise_inv_idle: assert property (
      ours && test_window_q |-> test_idle_ui == idle_length_q[2:0]
  );

  // Bursts that have arrived up to their last UI
  assert_burst_noise_inv_came: assert property (ours && test_window_q |->
    came_count == (runs ? nth + 16'(nth < iterations_q &&
        at_x >= count_t'({1'b0, burst_ui_q})) :
                    '0));

  // Limits of the remote's position, also after its last burst
  assert_burst_noise_inv_nth: assert property (ours && test_window_q |->
    (runs ? had_word || told : nth == '0) &&
    nth <= iterations_q && (nth < iterations_q ||
     past >= 0 &&
         past <= count_t'(1 << (UI_POSITION_WIDTH - 3)) + count_t'(WORD_UI)) &&
    (nth == '0 || at >= 0) && (nth < iterations_q || at <= count_t'(WORD_UI)) &&
    (!runs || nth >= iterations_q ||
        at_x >= (nth == '0 ? -count_t'(WORD_UI) : count_t'(0)) &&
     at_x <= count_t'({1'b0, burst_ui_q}) + count_t'({1'b0, gap}) &&
     (at_x <= count_t'(WORD_UI) ||
         at_x < count_t'({1'b0, burst_ui_q}) + count_t'({1'b0, gap}))));

  assert_burst_noise_inv_runs: assert property (seen_one |-> runs);

  assert_burst_noise_inv_old: assert property (
      ours && test_window_q && wrong_earlier |->
      runs && (nth != '0 || at_x > count_t'(WORD_UI))
  );

  // Idles that the remote may send
  function automatic logic fits(logic [16:0] gap_length);
    fits = gap_length[2:0] == idle_length_q[2:0] &&
        gap_length <= 17'(idle_length_q) + 17'(WORD_UI - 8) &&
      gap_length >= (idle_length_q <= 16'd16 ?
          17'(idle_length_q) : 17'd16 + 17'(idle_length_q[2:0]));
  endfunction

  assert_burst_noise_inv_gap: assert property (ours && test_window_q && runs |->
    (nth >= iterations_q || fits(gap)) && (nth == '0 || fits(previous_gap)));

  // Last word is the pattern with its wrong UI, and is low in an idle.
  // Ahead of the first burst the word is arbitrary.
  for (genvar ui_index = 0; ui_index < WORD_UI; ui_index++) begin : g_last
    count_t was, was_back;
    logic burst_seen;
    assign was = at_x - count_t'(WORD_UI) + count_t'(ui_index);
    assign was_back = was + count_t'({1'b0, previous_gap}) + count_t'({1'b0,
        burst_ui_q});
    assign burst_seen = runs && (
      was >= 0 && nth < iterations_q && was < count_t'({1'b0, burst_ui_q}) ||
      was < 0 && nth != '0 && was_back >= 0 &&
          was_back < count_t'({1'b0, burst_ui_q}));

    assert_burst_noise_inv_early: assert property (
        ours && test_window_q && had_word |->
        early_q[ui_index] == (!runs || was < 0 && (
          nth == '0 || nth == 16'd1 && was_back < 0))
    );

    assert_burst_noise_inv_place: assert property (
        ours && test_window_q && had_word && runs |->
        early_q[ui_index] || was >= 0 && nth >= iterations_q ||
        place_q[ui_index] == 3'(was < 0 ? was_back : was)
    );

    assert_burst_noise_inv_bad: assert property (
        ours && test_window_q && wrong_q[ui_index] |-> burst_seen
    );

    assert_burst_noise_inv_vld: assert property (
        ours && test_window_q && (told || had_word) |->
        nth == '0 && (!runs || was < 0) || nth == 16'd1 && was_back < 0 ||
        valid_q[ui_index] == (burst_seen &&
            !(was < 0 ? was_back[2] : was[2]) ^ wrong_q[ui_index])
    );
  end

  // Rule excludes the time ahead of the first burst, where an older pattern
  // may have arrived
  assert_burst_noise_inv_after: assert property (seen_one |->
    there >= 0 || nth > 16'd1 || nth == 16'd1 && back >= 0);

  assert_burst_noise_inv_behind: assert property (
      seen_one && all_words_valid |->
      level || late_in_burst || one_behind || far_behind
  );

  // All bursts are accepted only if none was missed and nothing was wrong
  assert_burst_noise_inv_all: assert property (
      pass_held && all_words_valid && bursts_left == '0 |->
      all_came && !wrong_earlier && wrong_q == '0
  );

  assert_burst_noise_inv_none: assert property (
      ours && !wrong_earlier && wrong_q == '0 |->
      wrong_ui == '0
  );

  assert_burst_noise_inv_passes: assert property (
      over_noisy && !other && burst_q && passes && test_threshold == '0 |->
        told && saw && all_words_valid && bursts_left == '0
  );

endmodule

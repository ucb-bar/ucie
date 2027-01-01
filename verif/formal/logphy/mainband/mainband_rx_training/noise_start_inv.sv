// Relates the counts of burst_errors_fv from the start that Valid marked to the
// wrong UI that test_start_fv finds there, for a Continuous pattern that noise
// may affect

module noise_start_inv
  import verif_cfg_pkg::*;
#(
  localparam int WORD_UI = SER_RATIO
) (
  input logic clk,
  input logic rst,
  input logic rx_valid,
  input logic opens,
  input logic mine,
  input logic test_window_q,
  input logic resp,
  input logic burst_q,
  input logic noisy_q,
  input logic [15:0] burst_ui_q,
  input logic [15:0] iterations_q,

  // Position of the remote's next word, and the wrong UI of this word
  input logic runs,
  input logic [15:0] nth,
  input logic signed [18:0] at,
  input logic [16:0] gap,
  input logic [WORD_UI-1:0] in_burst,
  input logic [WORD_UI-1:0] wrong,

  // Start and the counts of burst_errors_fv
  input logic told,
  input logic had_word,
  input logic waits,
  input logic [WORD_UI-1:0] valid_q,
  input logic [WORD_UI-1:0] high_1,
  input logic [WORD_UI-1:0] high_2,
  input logic other,
  input logic [WORD_UI-1:0] early_q,
  input logic [WORD_UI-1:0][2:0] place_q,
  input logic [$clog2(WORD_UI+1)-1:0] ui_in_word,
  input logic [$clog2(WORD_UI+1)-1:0] missing_ui,
  input logic [23:0] behind_start,
  input logic [23:0] charged,
  input logic [2:0] in_group,
  input logic [23:0] charged_now,
  input logic [2:0] in_group_now,
  input logic [15:0] came_count,
  input logic [15:0] idle_words,

  // Last word that the reader examined had enough high UI for a pattern
  input logic looked,

  // Noisy test that passes ends
  input logic ends,
  input logic [23:0] lost,
  input logic [23:0] lost_now,
  input logic [23:0] arrived,
  input logic began,

  // Effect of this word on the start and the counts
  input logic mine_now,
  input logic taken,
  input logic burst,
  input logic noisy,
  input logic [15:0] iterations,
  input logic tells,
  input logic other_now,
  input logic [$clog2(2*WORD_UI)-1:0] told_at,
  input logic signed [18:0] at_now,
  input logic runs_now,
  input logic [15:0] nth_now,
  input logic [23:0] from_start_now,

  // Same signals of test_start_fv
  input logic told_too,
  input logic had_too,
  input logic waits_too,
  input logic [WORD_UI-1:0] vld_too,
  input logic [WORD_UI-1:0] high_too,
  input logic [WORD_UI-1:0] high_2_too,
  input logic doubt,
  input logic first,
  input logic [$clog2(2*WORD_UI)-1:0] next_at,
  input logic [15:0] rest,
  input logic whole,
  input logic [$clog2(2*WORD_UI)-1:0] from,
  input logic [31:0] size_now,
  input logic [WORD_UI-1:0] word_wrong_ui,
  input logic [23:0] wrong_ui_count
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  logic live;
  assign live = mine && !opens && (test_window_q || resp) && noisy_q &&
                iterations_q != '0;

  // Both checkers mark the same start
  assert_noise_start_inv_words: assert property (
      valid_q == vld_too && high_1 == high_too && high_2 == high_2_too
  );

  assert_noise_start_inv_told: assert property (
      mine && !opens && test_window_q |->
      told == told_too && (told || had_word == had_too && !waits && !waits_too)
  );

  assert_noise_start_inv_doubt: assert property (
      mine && !opens && doubt |-> other
  );

  // Continuous pattern is one burst, and after it the position of the remote
  // does not change
  assert_noise_start_inv_range: assert property (live && test_window_q |->
    (!runs || told || had_word) && (nth == '0 || runs) &&
    (nth != '0 || !runs || at > -19'sd1 * WORD_UI &&
                           at < signed'(19'(burst_ui_q)) + signed'(19'(gap))) &&
    (nth == '0 || burst_q || at >= 0 && at < 19'(WORD_UI)));

  // Nothing is counted up to the start, and the positions of the last word are
  // those of the remote
  logic early_ok;
  always_comb begin
    early_ok = 1'b1;
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      logic signed [18:0] ui_at;
      ui_at = at - 19'(WORD_UI) + 19'(ui_index);
      if (nth == '0 && (early_q[ui_index] != (!runs || ui_at < 0) ||
                        runs &&
                            place_q[ui_index] != ui_at[2:0])) early_ok = 1'b0;
    end
  end

  assert_noise_start_inv_early: assert property (
      live && test_window_q && !told && had_word |-> early_ok
  );

  assert_noise_start_inv_none: assert property (
      live && test_window_q && !told |-> ui_in_word == '0 && behind_start == '0
  );

  // Next word begins a multiple of 8 UI after the start of the pattern. It
  // begins no earlier than the number of UI already output allows.
  logic counts, over;
  logic signed [18:0] next;
  assign counts = live && test_window_q && told && !other && !burst_q;
  assign next = at - 19'(WORD_UI) + 19'(next_at);
  assign over = nth != '0;

  assert_noise_start_inv_place: assert property (counts |-> runs &&
    (over || (rest == '0 ? at >= signed'(19'(burst_ui_q)) :
      next[2:0] == '0 && next >= signed'(19'(burst_ui_q - rest)))));

  // Ahead of a wrong UI the positions in its word are consecutive, back to the
  // first position of the pattern
  logic [WORD_UI-1:0] wrong_q, to_come;
  logic wrong_ok;
  always_ff @(posedge clk) if (rx_valid) wrong_q <= wrong & in_burst;
  always_comb begin
    wrong_ok = 1'b1;
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      if (wrong_q[ui_index]) begin
        if (valid_q[ui_index] != place_q[ui_index][2]) wrong_ok = 1'b0;
        for (int below_ui = 0; below_ui < ui_index; below_ui++) begin
          if (!early_q[below_ui] &&
              place_q[below_ui] != place_q[ui_index] - 3'(ui_index - below_ui)) begin
            wrong_ok = 1'b0;
          end
        end
      end
    end
  end

  assert_noise_start_inv_bad: assert property (
      live && test_window_q && !burst_q && (told || had_word) |-> wrong_ok
  );

  // From the start of the next word on, each wrong UI of the last PHY word also
  // differs from a pattern that starts there
  logic last_ok;
  always_comb begin
    last_ok = 1'b1;
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      logic [31:0] place;
      place = 32'(ui_index) - 32'(next_at);
      to_come[ui_index] = 32'(ui_index) >= 32'(next_at) && wrong_q[ui_index];
      if (to_come[ui_index] && valid_q[ui_index] != place[2]) last_ok = 1'b0;
    end
  end

  assert_noise_start_inv_last: assert property (
      counts && rest != '0 |-> last_ok
  );

  // Number of UI that are missing from the incomplete word
  logic [31:0] size;
  assign size = first &&
      burst_ui_q % WORD_UI != 0 ? 32'(burst_ui_q % WORD_UI) : WORD_UI;

  assert_noise_start_inv_lacks: assert property (counts |->
    rest == '0 ?
        ui_in_word == '0 : 32'(missing_ui) == size - WORD_UI + 32'(next_at));
  logic clean_now;

  // Next word to be output starts in the last PHY word or directly after
  // it. A word that is output has at least 8 UI, so it starts at least 8 UI
  // ahead of the end of this PHY word.
  assert_noise_start_inv_span: assert property (
      (counts && rest != '0 |-> next_at != '0 && 32'(next_at) <= WORD_UI) and
      (clean_now && whole |-> from != '0 && 32'(from) <= 2 * WORD_UI - 8)
  );
  for (genvar ui_index = 1; ui_index <= WORD_UI; ui_index++) begin : g_at
    // Wrong UI of the incomplete word, for each position at which it can
    // begin
    assert_noise_start_inv_word: assert property (
        counts && rest != '0 && 32'(next_at) == ui_index |->
          32'(ui_in_word) <= $countones(wrong_q >> ui_index)
    );
  end

  // For an output word burst_errors_fv counts no more wrong UI than
  // test_start_fv finds in it
  logic [23:0] wrong_added;
  logic [WORD_UI-1:0] wrong_ui, chunk_wrong;
  assign clean_now = mine_now && taken && !burst && noisy && iterations != '0 &&
    (told && !opens ? !other : tells && !other_now);
  assign wrong_ui = wrong & in_burst;
  assign chunk_wrong = WORD_UI'({wrong_ui,
      wrong_q} >> from) & ({WORD_UI{1'b1}} >> (WORD_UI - size_now));
  assign wrong_added = from_start_now - (opens ? '0 : behind_start);

  assert_noise_start_inv_off: assert property (
      clean_now && whole |-> (chunk_wrong & ~word_wrong_ui) == '0
  );

  assert_noise_start_inv_fewer: assert property (
      clean_now && whole |->
          $countones(chunk_wrong) <= $countones(word_wrong_ui)
  );
  for (genvar ui_index = 1; ui_index <= 2 * WORD_UI - 8;
       ui_index++) begin : g_from
    assert_noise_start_inv_grew: assert property (
        clean_now && whole && 32'(from) == ui_index |->
          32'(wrong_added) <= $countones(chunk_wrong)
    );
  end

  assert_noise_start_inv_still: assert property (
      clean_now && !whole |-> wrong_added == '0
  );

  assert_noise_start_inv_count: assert property (
      live && told && !other && !burst_q |-> behind_start <= wrong_ui_count
  );

  // Position of the last word. After the pattern Valid is silent, as noise
  // affects only the pattern, so a start is marked within the pattern.
  logic signed [18:0] ui_at_q;
  logic previous_runs, over_q;
  logic [WORD_UI-1:0] in_q;
  always_ff @(posedge clk) begin
    if (rx_valid) begin
      {ui_at_q, previous_runs, over_q, in_q} <=
        {at_now, runs_now, nth_now != '0, in_burst};
    end
  end
  logic waits_for, had;
  assign waits_for = live && test_window_q && !burst_q && !told;
  assign had = waits_for && had_word;

  assert_noise_start_inv_moved: assert property (had |-> over ?
    over_q ||
        previous_runs && ui_at_q + 19'(WORD_UI) >= signed'(19'(burst_ui_q)) :
    !over_q && (!previous_runs || at == ui_at_q + 19'(WORD_UI)));
  for (genvar ui_index = 0; ui_index < WORD_UI; ui_index++) begin : g_was
    logic signed [18:0] ui_at;
    logic up_to_end;
    assign ui_at = ui_at_q + 19'(ui_index);
    assign up_to_end = previous_runs && !over_q &&
        ui_at < signed'(19'(burst_ui_q));

    assert_noise_start_inv_was: assert property (had |->
      in_q[ui_index] == (up_to_end && ui_at >= 0) &&
      early_q[ui_index] == (!over_q && (!previous_runs || ui_at < 0)) &&
      (!up_to_end || place_q[ui_index] == ui_at[2:0]) &&
      (early_q[ui_index] || in_q[ui_index] || !valid_q[ui_index]));
  end

  // Idle after the pattern compensates for wrong UI that noise hid ahead of
  // the start. idle_start_place is the position of that start, and idle_place
  // the position at which the next word begins. Both are counted from the first
  // UI of the pattern.
  logic signed [18:0] idle_start_place, idle_place, idle_place_now, start_at;
  logic [WORD_UI-1:0] chunk_in, chunk_idle;
  logic [23:0] hit, idle_in;
  logic begins_now;
  logic [23:0] hit_now;
  assign hit_now = (begins_now ? '0 : hit) +
                   (whole ? 24'($countones(chunk_wrong)) : '0);
  assign begins_now = tells && !(told && !opens);
  assign start_at = 32'(told_at) >= WORD_UI ?
      at_now - 19'(WORD_UI) + 19'(told_at) :
                                        ui_at_q + 19'(told_at);
  assign idle_place_now = begins_now ? start_at : idle_place;
  logic [WORD_UI-1:0] chunk_ui;
  assign chunk_ui = {WORD_UI{1'b1}} >> (WORD_UI - size_now);
  assign chunk_in = WORD_UI'({in_burst, in_q} >> from) & chunk_ui;
  assign chunk_idle = ~chunk_in & chunk_ui;
  always_ff @(posedge clk) begin
    if (rst) {idle_start_place, idle_place, hit, idle_in} <= '0;
    else if (taken) begin
      if (begins_now) idle_start_place <= start_at;
      idle_place <= idle_place_now + (whole ? 19'(size_now) : '0);
      hit <= hit_now;
      idle_in <= (begins_now ? '0 : idle_in) +
                 (whole ? 24'($countones(chunk_idle)) : '0);
    end
  end

  // Position of the remote while the pattern runs
  assert_noise_start_inv_pos: assert property (counts && rest != '0 |->
    idle_start_place >= 0 && idle_start_place[2:0] == '0 &&
        idle_start_place < signed'(19'(burst_ui_q)) &&
    idle_place == idle_start_place + signed'(19'(burst_ui_q - rest)) &&
    (over ?
        idle_place + 19'(WORD_UI) - 19'(next_at) >= signed'(19'(burst_ui_q)) :
        next == idle_place));
  for (genvar ui_index = 1; ui_index < WORD_UI; ui_index++) begin : g_in
    // Part of the last word that belongs to the pattern. The rest is
    // silent.
    assert_noise_start_inv_in: assert property (
        counts && rest != '0 && 32'(next_at) <= ui_index |->
          in_q[ui_index] ==
              (idle_place + 19'(ui_index) -
              19'(next_at) < signed'(19'(burst_ui_q))) &&
          (in_q[ui_index] || !valid_q[ui_index])
    );
  end

  // Half of the idle UI in a word are wrong
  assert_noise_start_inv_idle: assert property (clean_now && whole |->
    (chunk_idle & {WORD_UI/8{8'h0F}} & ~word_wrong_ui) == '0 &&
    (chunk_idle & chunk_wrong) == '0);
  for (genvar group_index = 0; group_index < WORD_UI / 8;
       group_index++) begin : g_byte
    assert_noise_start_inv_byte: assert property (clean_now && whole |->
      chunk_idle[8*group_index+:8] inside {8'h00, 8'hFF});
  end

  assert_noise_start_inv_half: assert property (clean_now && whole |->
    2 * $countones(chunk_idle & {WORD_UI/8{8'h0F}}) == $countones(chunk_idle));

  assert_noise_start_inv_both: assert property (clean_now && whole |->
    2 * $countones(chunk_wrong) + $countones(chunk_idle) <=
      2 * $countones(word_wrong_ui));
  logic made;
  assign made = live && told && !other && !burst_q;

  assert_noise_start_inv_made: assert property (
      made |-> 26'(wrong_ui_count) * 2 >= 26'(hit) * 2 + 26'(idle_in)
  );

  assert_noise_start_inv_idle_in: assert property (made |-> idle_in ==
    (idle_place > signed'(19'(burst_ui_q)) ?
        24'(idle_place - signed'(19'(burst_ui_q))) : '0));

  assert_noise_start_inv_all: assert property (made && rest == '0 |->
    idle_start_place >= 0 && idle_start_place < signed'(19'(burst_ui_q)) &&
    idle_place == idle_start_place + signed'(19'(burst_ui_q)));

  // Checker charges at most 4 of each 8 UI ahead of the start. From the
  // start on it charges every wrong UI, for the words already output and for
  // the next one.
  logic group_ok;
  logic [23:0] all_wrong_ui, all_wrong_ui_now;

  // Sum from each position on, of which one is selected. A change of the
  // position then selects another sum and does not change any.
  function automatic logic [$clog2(
      WORD_UI+1)-1:0] bad_from(
    logic [WORD_UI-1:0] word_bits,
      int first_one);
    logic [WORD_UI:0][$clog2(WORD_UI+1)-1:0] sums;
    sums[WORD_UI] = '0;
    for (int ui_index = WORD_UI - 1; ui_index >= 0; ui_index--) begin
      sums[ui_index] =
          sums[ui_index+1] + ($clog2(WORD_UI+1))'(word_bits[ui_index]);
    end
    bad_from = first_one <= 0 ? sums[0] : first_one >= WORD_UI ? '0 :
                                          sums[first_one];
  endfunction
  assign group_ok = over || (!runs || at <= 0) && charged == '0 ||
    runs && at > 0 && 32'(charged) <=
      32'(at[18:3]) * 4 + (at[2:0] != '0 ? 32'(in_group) : 0);

  // One word adds at most 4 for each of its groups, also if the last word ended
  // within a group
  logic quiet_now;
  assign quiet_now = mine_now && taken && !burst && noisy && iterations != '0 &&
                     !(told && !opens);

  assert_noise_start_inv_group: assert property (
      waits_for |-> in_group <= 3'd4
  );
  for (genvar ui_index = 0; ui_index < 8; ui_index++) begin : g_phase
    assert_noise_start_inv_adds: assert property (
        quiet_now && !tells && !opens && runs && !over && at >= 0 &&
        at[2:0] == ui_index |->
          32'(charged_now) + (ui_index != 0 ? 32'(in_group) : 0) <=
            32'(charged) + WORD_UI / 2 + (ui_index != 0 ? 32'(in_group_now) : 0)
    );
  end

  // Nothing is charged ahead of the pattern, so its first word starts at 0
  assert_noise_start_inv_zero: assert property (
      waits_for && !runs |-> charged == '0
  );
  for (genvar ui_index = 0; ui_index < WORD_UI; ui_index++) begin : g_begins
    assert_noise_start_inv_first: assert property (
        quiet_now && !tells && (opens || !runs) && runs_now &&
        at_now == -19'sd1 * ui_index |->
          32'(charged_now) <= (WORD_UI - ui_index) / 8 * 4 +
                              ((WORD_UI - ui_index) % 8 != 0 ?
                                  32'(in_group_now) : 0)
    );
  end

  assert_noise_start_inv_charged: assert property (waits_for |-> group_ok);
  for (genvar ui_index = WORD_UI - 8; ui_index < WORD_UI;
       ui_index++) begin : g_late
    assert_noise_start_inv_late: assert property (
        waits_for && had_word && previous_runs && !over_q &&
            ui_at_q + 19'(ui_index) >= 0 &&
        3'(ui_at_q + 19'(ui_index)) == '0 |->
          32'(charged) <= 32'(ui_at_q + 19'(ui_index)) / 2 + 32'(bad_from(wrong_q,
              ui_index))
    );
  end
  always_ff @(posedge clk) begin
    if (rst) all_wrong_ui <= '0;
    else if (taken) all_wrong_ui <= all_wrong_ui_now;
  end
  assign all_wrong_ui_now =
    !begins_now ? all_wrong_ui + 24'(bad_from(wrong_ui, 0)) :
    32'(told_at) >= WORD_UI ? 24'(bad_from(wrong_ui, 32'(told_at) - WORD_UI)) :
    24'(bad_from(wrong_q, 32'(told_at))) + 24'(bad_from(wrong_ui, 0));
  for (genvar ui_index = WORD_UI - 8; ui_index <=
      2 * WORD_UI - 8; ui_index++) begin : g_tells
    assert_noise_start_inv_tells: assert property (
        quiet_now && tells && !other_now && 32'(told_at) == ui_index |->
          32'(charged_now) <= 32'(start_at) / 2 + (ui_index >= WORD_UI ?
            32'(bad_from(wrong_ui, ui_index - WORD_UI)) :
            32'(bad_from(wrong_q, ui_index)) + 32'(bad_from(wrong_ui, 0)))
    );
  end

  // After the start is marked, each wrong UI is charged. The sum is built 8 UI
  // at a time, each part on the previous one.
  logic [WORD_UI:0][23:0] sum;
  logic [WORD_UI:0][$clog2(WORD_UI+1)-1:0] part;
  always_comb begin
    sum[0] = charged;
    part[0] = '0;
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      sum[ui_index+1] = sum[ui_index] + 24'(wrong_ui[ui_index]);
      part[ui_index+1] =
          part[ui_index] + ($clog2(WORD_UI+1))'(wrong_ui[ui_index]);
    end
  end
  for (genvar group_index = 0; group_index < WORD_UI / 8;
       group_index++) begin : g_sum
    assert_noise_start_inv_sum: assert property (
        sum[8*group_index+8] - sum[8*group_index] ==
        24'(part[8*group_index+8]) - 24'(part[8*group_index])
    );
  end

  assert_noise_start_inv_grows: assert property (
      mine_now && taken && told && !opens |->
      charged_now == sum[WORD_UI] && bad_from(wrong_ui, 0) == part[WORD_UI]
  );

  // All wrong UI are those of the words already output (`hit`) and those that
  // follow in the last word. When a word is output, its wrong UI move from the
  // second part to the first.
  function automatic logic [$clog2(2*WORD_UI+1)-1:0] ahead_of(int first_one);
    ahead_of = ($clog2(2*WORD_UI+1))'(bad_from(wrong_q, first_one)) +
               ($clog2(2*WORD_UI+1))'(bad_from(wrong_ui, first_one - WORD_UI));
  endfunction
  logic tallied;
  assign tallied = all_wrong_ui == hit + 24'(bad_from(wrong_q, 32'(next_at)));

  // Sum in steps of 8 UI
  logic [2*WORD_UI-1:0] both_wrong;
  assign both_wrong = {wrong_ui, wrong_q};
  for (genvar ui_index = 0; ui_index <= 2 * WORD_UI - 8;
       ui_index++) begin : g_eight
    assert_noise_start_inv_eight: assert property (32'(ahead_of(ui_index)) ==
      32'(ahead_of(ui_index + 8)) + $countones(both_wrong[ui_index+:8]));
  end
  logic [31:0] in_chunk;
  always_comb begin
    in_chunk = '0;
    for (int group_index =
        0; group_index < WORD_UI / 8; group_index++) begin
      in_chunk += $countones(
          chunk_wrong[8*group_index+:8]);
    end
  end

  assert_noise_start_inv_chunk: assert property (
      $countones(chunk_wrong) == in_chunk
  );
  for (genvar ui_index = 1; ui_index <= 2 * WORD_UI - 8;
       ui_index++) begin : g_next
    assert_noise_start_inv_share: assert property (
        clean_now && whole && 32'(from) == ui_index |->
          32'(ahead_of(ui_index)) ==
              in_chunk + 32'(ahead_of(ui_index + size_now))
    );

    assert_noise_start_inv_next: assert property (
        clean_now && whole && 32'(from) == ui_index &&
        (begins_now ? 32'(told_at) == ui_index : ui_index <= WORD_UI &&
            tallied) |->
          all_wrong_ui_now == hit_now + left_now
    );
  end

  // Remainder is also registered, as a sum up to a changing position is
  // hard to relate from one word to the next
  logic [23:0] left_now, left;
  assign left_now = 24'(ahead_of(32'(from) + (whole ? size_now : 0)));
  always_ff @(posedge clk) begin
    if (rst) left <= '0;
    else if (taken) left <= left_now;
  end

  assert_noise_start_inv_left: assert property (counts && rest != '0 |->
    left == 24'(bad_from(wrong_q, 32'(next_at))));

  // Start in the next word, before any word is output
  assert_noise_start_inv_begun: assert property (
      clean_now && !whole && begins_now ##1 counts && rest != '0 |-> tallied
  );

  assert_noise_start_inv_after: assert property (
      clean_now && whole ##1 counts && rest == '0 |-> left == '0
  );

  assert_noise_start_inv_parts: assert property (
      counts && rest != '0 |-> tallied
  );

  assert_noise_start_inv_quiet: assert property (
      clean_now && !whole && !begins_now && rest == '0 |-> wrong_ui == '0
  );

  assert_noise_start_inv_no_more: assert property (
      made && rest == '0 |-> all_wrong_ui == hit
  );

  // Total stays far below an overflow
  assert_noise_start_inv_fits: assert property (
      live && !other |-> rest <= burst_ui_q
  );

  assert_noise_start_inv_bound: assert property (
      made && (test_window_q || rest == '0) |->
          all_wrong_ui <= 24'(burst_ui_q) + 24'(WORD_UI)
  );

  assert_noise_start_inv_charge: assert property (
      made |-> 32'(charged) <= 32'(idle_start_place) / 2 + 32'(all_wrong_ui)
  );

  // Burst has ended once its last UI has arrived
  assert_noise_start_inv_came: assert property (
      live && test_window_q && !burst_q |->
      came_count == 16'(over || runs && at >= signed'(19'(burst_ui_q)))
  );

  assert_noise_start_inv_in_time: assert property (
      made && rest == '0 |-> came_count == 16'd1
  );

  // With a complete word of idle after the pattern, the last examined word is
  // in that idle and does not look like a pattern. A test with missing UI
  // therefore fails.
  assert_noise_start_inv_looked: assert property (
      live && !burst_q && idle_words != '0 |-> !looked && came_count == 16'd1
  );

  assert_noise_start_inv_looks: assert property (
      ends && !burst_q && !doubt && rest != '0 |-> looked
  );

  // Missing UI by the remote's count. The checker counts all UI up to the word
  // in which the start is marked as lost, also those after the start in the
  // previous word. extra is the number of the latter.
  logic [$clog2(WORD_UI+1)-1:0] extra;
  always_ff @(posedge clk) begin
    if (rst) extra <= '0;
    else if (taken && begins_now) begin
      extra <= 32'(told_at) < WORD_UI ?
          ($bits(extra))'(WORD_UI - 32'(told_at)) : '0;
    end
  end

  assert_noise_start_inv_arrived: assert property (
      live && test_window_q && !burst_q |->
      32'(arrived) == (over ||
          runs && at >= signed'(19'(burst_ui_q)) ? 32'(burst_ui_q) :
                       runs && at > 0 ? 32'(at) : 0)
  );

  assert_noise_start_inv_gone: assert property (waits_for |-> lost == arrived);
  for (genvar ui_index = WORD_UI - 8; ui_index <=
      2 * WORD_UI - 8; ui_index++) begin : g_gone
    assert_noise_start_inv_ahead: assert property (
        quiet_now && tells && !other_now && 32'(told_at) == ui_index |->
          32'(lost_now) == 32'(start_at) + (ui_index < WORD_UI ?
              WORD_UI - ui_index : 0)
    );
  end

  assert_noise_start_inv_lost: assert property (
      made |-> 32'(lost) == 32'(idle_start_place) + 32'(extra)
  );

  assert_noise_start_inv_near: assert property (counts && rest != '0 |->
    32'(next_at) + 32'(extra) <= WORD_UI &&
    (idle_words != '0 || idle_place < signed'(19'(burst_ui_q) + 19'(next_at))));

  assert_noise_start_inv_short: assert property (
      made && rest != '0 && idle_words == '0 |->
        lost + 24'(burst_ui_q) - arrived <= 24'(rest) + 24'(WORD_UI - 1)
  );

  // Unless `other` is high, the marked start lies in the pattern
  assert_noise_start_inv_began: assert property (
      mine && !opens && iterations_q != '0 && noisy_q && told && !other |->
          began
  );

endmodule

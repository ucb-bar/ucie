// Helper facts about the aligner between two words of a test that
// aligner_bursts_fv judges, for words of more than 8 UI.

module aligner_bursts_inv
  import verif_cfg_pkg::*;
#(
  localparam int WORD_UI = SER_RATIO,
  localparam int UI_INDEX_WIDTH = $clog2(SER_RATIO),
  localparam int UI_POSITION_WIDTH = 19
) (
  input logic clk,
  input logic rst,
  input logic word_valid,
  input logic [WORD_UI-1:0] in_vld,
  input logic [UI_INDEX_WIDTH-1:0] offset,

  // Test and remote of the checker
  input logic on_q,
  input logic test_opens,
  input logic test_bursts,
  input logic test_ending,
  input logic test_two_left,
  input logic [15:0] ui,
  input logic [15:0] asked,
  input logic [15:0] words,
  input logic [15:0] pos,
  input logic [15:0] over,
  input logic saw,
  input logic runs,
  input logic signed [UI_POSITION_WIDTH-1:0] at,
  input logic signed [UI_POSITION_WIDTH-1:0] at_now,
  input logic signed [UI_POSITION_WIDTH-1:0] at_next,
  input logic signed [UI_POSITION_WIDTH-1:0] period,
  input logic [16:0] gap_now,
  input logic [15:0] nth,
  input logic [15:0] nth_now,
  input logic runs_now,
  input logic on,
  input logic [2:0] first_grid,
  input logic [WORD_UI-1:0] older,
  input logic [WORD_UI-1:0] wrong_q,
  input logic [16:0] gap,
  input logic [15:0] idle,
  input logic hit,
  input logic near_q,
  input logic fresh_q,

  // State of the aligner. The first burst is found, a start waits for the rest
  // of its first word, and for each position at the end of the word, whether a
  // burst may start there and which errors its frame has so far.
  input logic found,
  input logic waits,

  // Starts that are accepted in this word, starts from the previous word, and a
  // next start after one of those
  input logic [WORD_UI-1:0] usable,
  input logic [7:0] late_starts,
  input logic [WORD_UI-1:0] next_starts,
  input logic [WORD_UI-2:0] prev_valid,
  input logic [7:0] last_group,
  input logic [7:0] may_start,
  input logic [7:0] none_wrong,
  input logic [7:0] one_wrong,
  input logic [7:0] two_lost,

  // Output word that the checker expects, and how the aligner forms it,
  // either from the first start in this word or from a position in the last two
  // words
  input logic leaves,
  input logic at_once,
  input logic [31:0] from_ui,
  input logic [WORD_UI-1:0] mask,
  input logic [WORD_UI-1:0] want_vld,
  input logic [WORD_UI-1:0] want_data,
  input logic [WORD_UI-1:0] prev_lane,
  input logic [WORD_UI-1:0] out_vld,
  input logic [WORD_UI-1:0] out_lane,
  input logic [WORD_UI-2:0] prev_lane_kept,
  input logic [WORD_UI-1:0] lane_data,
  input logic as_it_starts,

  // Burst starts where the output word would end, so the remaining UI are no
  // word
  input logic no_word,
  input logic [UI_INDEX_WIDTH-1:0] shift
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Idle after the burst before the one that `at` counts from
  logic [16:0] previous_gap;
  always_ff @(posedge clk) begin
    if (word_valid && on && runs_now && nth_now < asked && at_next >= period) begin
      previous_gap <= gap_now;
    end
  end

  // Word of the test has arrived since it opened
  logic had_word;
  always_ff @(posedge clk) begin
    if (rst) had_word <= 1'b0;
    else had_word <= on && (word_valid || had_word && !test_opens);
  end
  logic word_seen;
  always_ff @(posedge clk) begin
    if (rst) word_seen <= 1'b0;
    else word_seen <= word_seen || word_valid;
  end
  logic [WORD_UI-1:0] prev;
  always_ff @(posedge clk) if (word_valid) prev <= in_vld;

  logic signed [UI_POSITION_WIDTH-1:0] first_len, ui_into_burst, idle_length;

  // Lengths as signed numbers, for the burst, the idles after and before it,
  // and the whole groups of 8 UI in these idles
  logic signed [UI_POSITION_WIDTH-1:0] burst, idle_before_length, groups,
      previous_groups;
  assign burst = {3'b0, ui};
  assign idle_before_length = {2'b0, previous_gap};
  assign groups = {2'b0, gap[16:3], 3'b0};
  assign previous_groups = {2'b0, previous_gap[16:3], 3'b0};
  logic is_current_burst, live;
  assign first_len = ui % WORD_UI == 0 ?
      UI_POSITION_WIDTH'(WORD_UI) : UI_POSITION_WIDTH'(ui % WORD_UI);

  // Aligner has detected the burst that `at` counts from. The first burst
  // needs its whole frame, or the last UI of a short first word. A later one
  // needs 4 UI.
  assign is_current_burst = nth < asked && (nth == '0 ? found : at >= 4);

  // State is meaningful until the next test opens
  logic open;
  assign open = on && !test_opens;
  assign live = open && runs;
  assign ui_into_burst = at - first_len;
  assign idle_length = is_current_burst ? at - burst : at + idle_before_length;

  // Each fact is a separate bit, as each follows only from all of them together
  localparam int LATE_UI = 8;
  logic unfound_ok, nth_ok, found_ok, waits_ok, place_ok, saw_ok, over_ok;
  logic pos_ok;
  assign unfound_ok = !(open && !(runs && found)) ||
    !waits && !saw && pos == '0 && over == '0;
  assign nth_ok = !live ||
    nth <= asked && at >= (nth == '0 ? 1 : 0) && (nth >= asked || at <= period);
  assign found_ok = !open ||
    found == (runs && (nth != '0 || at > 8 || at == 8 && first_len == 8));
  assign waits_ok = !live || waits == (is_current_burst && at < first_len);
  assign place_ok = !live ||
    (!is_current_burst ||
        offset == UI_INDEX_WIDTH'(at < first_len ? at : ui_into_burst)) &&
    (is_current_burst || nth == '0 || nth >= asked ||
        offset == UI_INDEX_WIDTH'(idle_length));
  assign saw_ok = !live || saw == (nth != '0 || found && at >= first_len);
  assign over_ok = !live ||
    over == nth + 16'(is_current_burst && at >= burst);
  logic in_words;
  assign in_words = is_current_burst && at >= first_len && at < burst;

  // Word count continues after a burst
  assign pos_ok = !live || !saw ||
    (in_words ? 32'(pos) == 1 + (32'(ui_into_burst) >> UI_INDEX_WIDTH) &&
        pos < words :
                pos >= words);

  // Positions where a burst may start
  logic [LATE_UI-1:0] may_ok;
  always_comb begin
    for (int ui_index = 0; ui_index < LATE_UI; ui_index++) begin
      may_ok[ui_index] = !open || (!found ? may_start[ui_index] == had_word :
        !live || nth >= asked ||
        (!(nth != '0 && 32'(at) == ui_index + 1 && ui_index < 3) ||
            may_start[ui_index]) &&
        (!may_start[ui_index] || UI_POSITION_WIDTH'(ui_index) < idle_length));
    end
  end

  // Errors so far in the frames that continue into the next word
  logic [LATE_UI-1:0] late_ok;
  always_comb begin
    for (int ui_index = 0; ui_index < LATE_UI; ui_index++) begin
      logic [15:0] wrong_bits;
      for (int k = 0; k < 16; k++) begin
        wrong_bits[k] = k <= 8 + ui_index &&
          prev[(2 * WORD_UI - 9 - ui_index + k) % WORD_UI] !=
              (k inside {[8:11]});
      end
      late_ok[ui_index] = !word_seen ?
        !none_wrong[ui_index] && !one_wrong[ui_index] && !two_lost[ui_index] :
        none_wrong[ui_index] == (wrong_bits == '0) &&
            one_wrong[ui_index] == $onehot0(wrong_bits) &&
        two_lost[ui_index] == (wrong_bits == (ui_index == 0 ?
            16'h100 : 16'h300));
    end
  end

  // Last word, as the remote sent it and with its wrong UI
  logic prev_ok, kept_ok, sent_ok;
  assign kept_ok = (!open || fresh_q != had_word) &&
    (word_seen || !had_word) && (had_word || !live) &&
    (!had_word || prev_valid == prev[WORD_UI-1:1]) &&
    last_group == (word_seen ? prev[WORD_UI-1 -: 8] : 8'hFF);

  // After reset no UI counts as a postamble
  assign prev_ok = word_seen ? (older ^ wrong_q) == prev :
    older == {WORD_UI/8{8'h0F}} && wrong_q == '0;
  logic [WORD_UI-1:0] sent;
  always_comb begin
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      logic signed [UI_POSITION_WIDTH-1:0] from_ui, back_ui;
      from_ui = at - UI_POSITION_WIDTH'(WORD_UI) + UI_POSITION_WIDTH'(ui_index);
      back_ui = from_ui + idle_before_length + burst;
      if (from_ui >= 0) begin
        sent[ui_index] = from_ui < burst && !from_ui[2];
      end else begin
        sent[ui_index] = nth != '0 && back_ui >= 0 && back_ui < burst &&
                       !back_ui[2];
      end
    end
  end

  // Older pattern can precede the postamble ahead of the first burst
  assign sent_ok = !live || nth >= asked ||
    ((older ^ sent) >>
      (nth == '0 &&
          at < UI_POSITION_WIDTH'(WORD_UI) - 16 ?
          WORD_UI - 16 - 32'(at) : 0)) == '0;

  // Older pattern has whole frames
  logic tail_ok;
  always_comb begin
    tail_ok = 1'b1;
    for (int ui_index = 8; ui_index < WORD_UI; ui_index++) begin
      if (open && had_word && !runs) begin
        if (older[ui_index] && !older[ui_index-1] &&
            older[ui_index-8 +: 8] != 8'h0F) begin
          tail_ok = 1'b0;
        end
        if (older[ui_index] && older[ui_index-4 +: 4] == 4'hF) tail_ok = 1'b0;
        if (!older[ui_index] && older[ui_index-1] &&
            older[ui_index-4 +: 4] != 4'hF) begin
          tail_ok = 1'b0;
        end
      end
    end
  end

  // In a word of 16 UI a start that is 8 UI late reaches back to the first UI
  // of the word, so the frames in its first 8 UI are checked as well
  if (WORD_UI == 16) begin : g_whole
    logic whole;
    always_comb begin
      whole = 1'b1;
      for (int ui_index = 1; ui_index < 8; ui_index++) begin
        for (int j = 0; j < ui_index; j++) begin
          if (older[ui_index] && !older[ui_index-1] &&
              older[j] != (ui_index - j > 4)) begin
            whole = 1'b0;
          end
          if (!older[ui_index] && older[ui_index-1] && ui_index - j <= 4 &&
              !older[j]) begin
            whole = 1'b0;
          end
        end
      end
    end

    assert_aligner_bursts_inv_whole_frames: assert property (
        open && had_word && !runs |-> whole
    );
  end

  // Idles have a length that the remote may send
  logic gap_ok;
  logic [16:0] min_gap;
  assign min_gap = idle <= 16'd16 ? 17'(idle) : 17'd16 + 17'(idle[2:0]);
  function automatic logic fits(logic [16:0] gap_length);
    fits = gap_length[2:0] == idle[2:0] && gap_length >= min_gap &&
        gap_length <= 17'(idle) + 17'(WORD_UI - 8);
  endfunction
  assign gap_ok = !live ||
    (nth >= asked || fits(gap)) && (nth == '0 || nth >= asked ||
        fits(previous_gap));

  // Wrong UI in the group that continues into the next word, on the grid of the
  // next burst, and at most one in each group of the last word
  logic [2:0] grid_q, part;
  logic hit_ok, grid_ok, groups_ok, near_ok, pair_ok;
  always_ff @(posedge clk) if (on) grid_q <= first_grid;
  assign grid_ok = !open || runs || first_grid == grid_q;
  logic behind;
  assign behind = at >= period - groups;
  assign part = !runs ? 3'(0 - grid_q) : behind ? 3'(at - period) : at[2:0];
  assign hit_ok = !(open && had_word && (!runs || nth < asked)) ||
    part == '0 || hit == (WORD_UI'(wrong_q >> (WORD_UI - 32'(part))) != '0);
  always_comb begin
    groups_ok = 1'b1;
    pair_ok = 1'b1;
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      logic signed [UI_POSITION_WIDTH-1:0] from_ui;
      logic [2:0] group;
      logic counts;
      from_ui = at - UI_POSITION_WIDTH'(WORD_UI) + UI_POSITION_WIDTH'(ui_index);
      group = runs && from_ui >= period - groups ?
        3'(from_ui - period) : runs ? from_ui[2:0] : 3'(ui_index - 32'(grid_q));
      counts = open && had_word && (!runs || nth < asked &&
        (from_ui >= period - groups || from_ui < 8 &&
         (nth == '0 || from_ui >= -previous_groups)));
      for (int j = 1; j < 8; j++) begin
        if (ui_index + j < WORD_UI && 32'(group) + j < 8 && counts &&
            wrong_q[ui_index] &&
            wrong_q[(ui_index + j) % WORD_UI]) groups_ok = 1'b0;
      end
      if (open && had_word && (!runs || nth == '0 && from_ui < -1) &&
          ui_index + 1 < WORD_UI && wrong_q[ui_index] &&
              wrong_q[(ui_index + 1) % WORD_UI]) pair_ok = 1'b0;
    end
  end

  // At most one wrong UI near the start of the first burst
  logic [WORD_UI-1:0] near_wrong;
  always_comb begin
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      near_wrong[ui_index] = wrong_q[ui_index] &&
          at - UI_POSITION_WIDTH'(WORD_UI) + UI_POSITION_WIDTH'(ui_index) >=
          -8 &&
                      at - UI_POSITION_WIDTH'(WORD_UI) +
                          UI_POSITION_WIDTH'(ui_index) <= (ui == 16'd8 ? 7 : 8);
    end
  end
  assign near_ok = !(live && nth == '0 && at <= 8) ||
    near_q == (near_wrong != '0) && $onehot0(near_wrong);

  // Test in which Valid doesn't show the start is excluded
  logic told_ok;
  function automatic logic was_wrong(
      logic signed [UI_POSITION_WIDTH-1:0] from_ui);
    was_wrong = at - from_ui >= 1 && at - from_ui <= WORD_UI &&
                wrong_q[unsigned'(WORD_UI + 32'(from_ui) - 32'(at)) % WORD_UI];
  endfunction
  assign told_ok = !(live && nth == '0 && WORD_UI > 8) ||
    (ui == 16'd8 ? !was_wrong(-1) && !was_wrong(3) :
     !(first_len == 8 && at == 8 && (was_wrong(-1) || was_wrong(0))) &&
     !(first_len == 8 && at == 7 && was_wrong(-1)));

  // Each fact is proven one step at a time, as it needs all facts of the
  // previous clock
  localparam int FACTS = 19 + 2 * LATE_UI;
  logic [FACTS-1:0] facts;
  logic all_facts;
  assign facts = {
    late_ok, may_ok, told_ok, near_ok, pair_ok, groups_ok, grid_ok, hit_ok,
    gap_ok, tail_ok, sent_ok, kept_ok, prev_ok, pos_ok, over_ok, saw_ok,
    place_ok, waits_ok, found_ok, nth_ok, unfound_ok};
  assign all_facts = facts == '1;

  // Where a burst starts in this word, and whether the aligner accepts the
  // start in this word. The first burst needs its whole frame and one more UI,
  // or the end of a short first word. A later one needs 4 UI.
  logic starts_now, first_here, next_here;
  logic signed [UI_POSITION_WIDTH-1:0] first_start_place, next_place,
      period_now;
  assign starts_now = all_facts && on && word_valid;
  assign period_now = burst + UI_POSITION_WIDTH'(signed'({1'b0, gap_now}));
  assign first_start_place = -at_now;
  assign next_place = period_now - at_now;
  assign first_here = runs_now && nth_now < asked && first_start_place >= 0 &&
                      first_start_place < WORD_UI;
  assign next_here = runs_now && 17'(nth_now) + 17'd1 < 17'(asked) &&
                     next_place >= 0 && next_place < WORD_UI;
  logic [LATE_UI-1:0] late_here;
  logic [WORD_UI-1:0] seen, seen_next;
  always_comb begin
    for (int j = 0; j < LATE_UI; j++) begin
      late_here[j] = live && nth < asked && 32'(at) == j + 1 &&
          !is_current_burst &&
                     (nth == '0 || j < 3);
    end
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      seen_next[ui_index] = next_here && 32'(next_place) == ui_index &&
          ui_index <= WORD_UI - 4;
      seen[ui_index] = seen_next[ui_index] ||
          first_here && 32'(first_start_place) == ui_index &&
        (nth_now != '0 ? ui_index <= WORD_UI - 4 :
                         ui_index <= WORD_UI - 9 ||
                             ui_index == WORD_UI - 8 && first_len == 8);
    end
  end

  // Aligner uses the first position that fits. A later position may fit as
  // well, as a frame with its first UI wrong fits as well as one that starts a
  // UI later. A start is accepted with 4 UI of its burst in the word. In a word
  // that ends another start, which had at most 8 UI in the previous word, the
  // next start follows a word length after that one, as the burst and its idle
  // fill a word.
  localparam int GROUP_UI = 8;
  localparam int LAST_TAKEN = WORD_UI - GROUP_UI / 2;
  localparam int FIRST_NEXT = WORD_UI - GROUP_UI;

  assert_aligner_bursts_inv_seen_else: assert property (
      starts_now && late_here == '0 |-> usable >> (LAST_TAKEN + 1) == '0
  );

  assert_aligner_bursts_inv_next_else: assert property (
      starts_now && late_here != '0 && test_ending && test_two_left &&
          test_bursts |->
        next_starts >> (LAST_TAKEN + 1) == '0 &&
        next_starts << (WORD_UI - FIRST_NEXT) == '0
  );
  for (genvar ui_index = 0; ui_index <= LAST_TAKEN; ui_index++) begin : g_place
    localparam logic [WORD_UI-1:0] UP_TO =
        {WORD_UI{1'b1}} >> (WORD_UI - 1 - ui_index);

    assert_aligner_bursts_inv_seen: assert property (
        starts_now && late_here == '0 && seen[ui_index] |-> usable[ui_index]
    );

    assert_aligner_bursts_inv_seen_only: assert property (
        starts_now && late_here == '0 && usable[ui_index] |->
            (seen & UP_TO) != '0
    );
  end
  for (genvar ui_index = FIRST_NEXT; ui_index <= LAST_TAKEN;
       ui_index++) begin : g_next
    localparam logic [WORD_UI-1:0] UP_TO =
        {WORD_UI{1'b1}} >> (WORD_UI - 1 - ui_index);

    assert_aligner_bursts_inv_next: assert property (
        starts_now && late_here != '0 && test_ending && test_two_left &&
            test_bursts &&
        seen_next[ui_index] |-> next_starts[ui_index]
    );

    assert_aligner_bursts_inv_next_only: assert property (
        starts_now && late_here != '0 && test_ending && test_two_left &&
            test_bursts &&
        next_starts[ui_index] |-> (seen_next & UP_TO) != '0
    );
  end
  for (genvar j = 0; j < LATE_UI; j++) begin : g_late
    assert_aligner_bursts_inv_late: assert property (
        starts_now && late_here[j] |-> late_starts[j]
    );

    assert_aligner_bursts_inv_late_only: assert property (
        starts_now && !test_opens && late_starts[j] |-> (late_here >> j) != '0
    );
  end
  for (genvar f = 0; f < FACTS; f++) begin : g_step
    assert_aligner_bursts_inv_step: assert property (all_facts |=> facts[f]);
  end

  assert_aligner_bursts_inv_all_facts: assert property (all_facts);

  /////////////////
  // Output word //
  /////////////////
  assert_aligner_bursts_inv_kept: assert property (
      word_seen |-> prev_lane_kept == prev_lane[WORD_UI-1:1]
  );

  assert_aligner_bursts_inv_shift: assert property (
      all_facts && leaves && !at_once |->
      !as_it_starts && !no_word && 32'(shift) == from_ui - 1
  );

  assert_aligner_bursts_inv_at_once: assert property (
      all_facts && leaves && at_once |->
      as_it_starts
  );

  // Word that is output at once has at least the first 8 UI of a burst
  localparam int LAST_AT_ONCE = WORD_UI - GROUP_UI;
  for (genvar ui_index = 0; ui_index <= LAST_AT_ONCE;
       ui_index++) begin : g_first
    localparam logic [WORD_UI-1:0] BELOW = ~({WORD_UI{1'b1}} << ui_index);

    assert_aligner_bursts_inv_first: assert property (
        all_facts && leaves && at_once && 32'(from_ui) == WORD_UI + ui_index |->
          usable[ui_index] && (usable & BELOW) == '0
    );

    assert_aligner_bursts_inv_word_now: assert property (
        all_facts && leaves && at_once && 32'(from_ui) == WORD_UI + ui_index |->
          (out_vld & mask) == want_vld && (out_lane & mask) == want_data
    );
  end
  for (genvar ui_index = 0; ui_index < WORD_UI; ui_index++) begin : g_from
    assert_aligner_bursts_inv_shifted: assert property (
        on && word_valid && !as_it_starts && !no_word &&
            32'(shift) == ui_index |->
          out_vld == WORD_UI'({in_vld, prev_valid} >> ui_index) &&
          out_lane == WORD_UI'({lane_data, prev_lane_kept} >> ui_index)
    );

    // Start position in the last word
    assert_aligner_bursts_inv_word_late: assert property (
        all_facts && leaves && !at_once && 32'(from_ui) == ui_index + 1 |->
          (out_vld & mask) == want_vld && (out_lane & mask) == want_data
    );
  end

  assert_aligner_bursts_inv_from: assert property (leaves |->
    at_once ? 32'(from_ui) >= WORD_UI &&
        32'(from_ui) <= WORD_UI + LAST_AT_ONCE :
              32'(from_ui) - 1 < WORD_UI);

endmodule

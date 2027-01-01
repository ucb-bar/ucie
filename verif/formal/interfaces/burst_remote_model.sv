// Model of a remote's Burst mode test as the PHY delivers it. The idle behind
// each burst is the Idle Count modulo 8, as a gated clock stops and a PHY fills
// in whole groups of 8 UI. The first burst begins at any UI, and Valid UI may
// be wrong. The checker leaves `begins`, `first_burst_ui`, `wrong` and
// `next_gap_ui` unconnected, so the formal tool chooses them.

module burst_remote_model #(
  parameter int S = 32,

  // Only a target with noisy tests needs assumptions about noise
  parameter bit HAS_NOISE = 1'b0
) (
  input logic clk,
  input logic rst,

  // Test of this kind opens, or is open. opens applies to any test.
  input logic opens,
  input logic on,
  input logic word,
  input logic [S-1:0] valid_ui,

  // "Burst Count", "Iteration Count" and "Idle Count"
  input logic [15:0] ui,
  input logic [15:0] asked,
  input logic [15:0] idle,

  // First burst begins in this word, and at which UI
  input logic begins,
  input logic [$clog2(S)-1:0] first_burst_ui,

  // UI of Valid that differ from what the remote sent
  input logic [S-1:0] wrong,

  // Noisy Link, where any UI of Valid within a burst may be wrong
  input logic noisy,

  // Idle that follows a burst that starts in this word
  input logic [16:0] next_gap_ui,

  // First burst has begun, either earlier or in this word
  output logic runs_now,
  output logic runs,

  // Which burst this word starts in, and how long the idle behind that one is
  output logic [15:0] nth_now,
  output logic [16:0] gap_now,

  // Flags for each UI:
  // - before the first burst
  // - inside a burst
  // - last UI of a burst
  // - one of the first S UI of a burst
  // - last UI of a word that the bursts are cut into
  // The first of these words is short, and all others have S UI.
  output logic [S-1:0] early,
  output logic [S-1:0] in_burst,
  output logic [S-1:0] last,
  output logic [S-1:0] in_first_word,
  output logic [S-1:0] word_ends,

  // UI within a burst, modulo 16
  output logic [S-1:0][3:0] place,

  // Wrong UI from 8 UI before the start of the first burst to 8 UI after it,
  // and whether any precedes the UI just before the start. Valid doesn't
  // determine the start if a UI is unsure, so the checkers skip such a test.
  output logic [16:0] near,
  output logic ahead,
  output logic unsure
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int GROUP_UI = 8;
  localparam int PLACE_W = $clog2(S);
  localparam int UI_POSITION_WIDTH = 19;

  // Clock has "fixed 16 UI (8 cycles) of postamble" once Valid is low, and
  // the "total clock-gated period must be an integer multiple of 8 UI". So at
  // least the excess of an Idle Count over 16 UI remains. A PHY may insert
  // whole groups, less than a word of them in total.
  logic [16:0] min_gap_ui;
  assign min_gap_ui = idle <= 16'd16 ? 17'(idle) : 17'd16 + 17'(idle[2:0]);

  assume_burst_remote_gap_length: assume property (
      on |-> next_gap_ui[2:0] == idle[2:0] && next_gap_ui >= min_gap_ui &&
        next_gap_ui <= 17'(idle) + 17'(S - GROUP_UI)
  );

  // Burst and its idle fill the last word of the burst, a limit of this
  // design that software has to respect. A single burst has no idle between
  // bursts.
  assume_burst_remote_burst_and_idle_fill_word: assume property (
      on && asked > 16'd1 |-> 32'(ui % S == 0 ? S : ui % S) + 32'(idle) >= S
  );

  // "The transmission is a Burst Count number of UI followed by an Idle Count
  // number of UI of 0 repeating for an Iteration Count number of times". at is
  // where the word's first UI is, counted from the first UI of a burst.
  logic signed [UI_POSITION_WIDTH-1:0] at, word_start_ui, next_word_start_ui,
      burst_period_ui;
  logic [16:0] gap;
  logic [15:0] nth;
  logic [S-1:0] sent, in_checked_group, next_burst_in_same_word;
  logic [S-1:0][2:0] ui_in_group;
  assign runs_now = opens ? begins && word : runs || begins && word;
  assign word_start_ui = !opens && runs ? at :
                  runs_now ?
                      -UI_POSITION_WIDTH'(first_burst_ui) :
                      -UI_POSITION_WIDTH'(S) -
                      UI_POSITION_WIDTH'(first_burst_ui);
  assign nth_now = opens || !runs ? '0 : nth;
  assign gap_now = opens || !runs ? next_gap_ui : gap;
  assign burst_period_ui = UI_POSITION_WIDTH'(ui) + UI_POSITION_WIDTH'(gap_now);
  always_comb begin
    for (int i = 0; i < S; i++) begin
      logic signed [UI_POSITION_WIDTH-1:0] ui_position, ends;
      logic [16:0] burst, idle_length_ui;
      logic in_idle_before_next_burst;
      ui_position = word_start_ui + UI_POSITION_WIDTH'(i);
      burst = 17'(nth_now);
      idle_length_ui = gap_now;
      if (ui_position >= burst_period_ui && nth_now < asked) begin
        ui_position -= burst_period_ui;
        burst += 17'd1;
        idle_length_ui = next_gap_ui;
      end
      ends = UI_POSITION_WIDTH'(ui) + UI_POSITION_WIDTH'(idle_length_ui);
      early[i] = ui_position < 0;
      in_burst[i] = !early[i] && ui_position < UI_POSITION_WIDTH'(ui) &&
          burst < 17'(asked);
      last[i] = in_burst[i] &&
          ui_position == UI_POSITION_WIDTH'(ui) - UI_POSITION_WIDTH'(1);
      in_first_word[i] = in_burst[i] && ui_position < UI_POSITION_WIDTH'(S);
      word_ends[i] = in_burst[i] &&
          PLACE_W'(UI_POSITION_WIDTH'(ui) - UI_POSITION_WIDTH'(1) -
          ui_position) == '0;
      place[i] = ui_position[3:0];
      sent[i] = in_burst[i] && !ui_position[2];

      // Idle behind the last UI of a burst is shorter than requested, and
      // the next burst starts in the same word regardless
      next_burst_in_same_word[i] = last[i] && idle_length_ui < 17'(idle) &&
                     32'(i) + 32'(idle_length_ui) + 1 < S;

      // Groups of an idle are aligned to the following burst. The part of
      // the idle before the first whole group is no group.
      in_idle_before_next_burst = !early[i] && burst < 17'(asked) &&
               ui_position >=
                   ends - UI_POSITION_WIDTH'(
                   32'(idle_length_ui) / GROUP_UI * GROUP_UI);
      ui_in_group[i] = in_idle_before_next_burst ?
          3'(ui_position - ends) : ui_position[2:0];
      in_checked_group[i] = burst < 17'(asked) && (in_idle_before_next_burst ||
          ui_position < UI_POSITION_WIDTH'(GROUP_UI));
    end
  end
  assign next_word_start_ui = word_start_ui + UI_POSITION_WIDTH'(S);
  always_ff @(posedge clk) begin
    if (rst) {runs, nth, at, gap} <= '0;
    else if (word && on && runs_now) begin
      runs <= 1'b1;
      gap <= gap_now;

      // It stops after the last burst
      if (nth_now < asked) begin
        at <= next_word_start_ui >= burst_period_ui ?
            next_word_start_ui - burst_period_ui : next_word_start_ui;
        nth <= next_word_start_ui >= burst_period_ui ?
            nth_now + 16'd1 : nth_now;
        if (next_word_start_ui >= burst_period_ui) gap <= next_gap_ui;
      end
    end else if (opens) {runs, nth, at, gap} <= '0;
  end

  // Idle is shorter than requested only where the clock stopped, and before
  // that the PHY delivered the word with the last UI of the burst
  assume_burst_remote_gated_idle_starts_new_word: assume property (
      on && word && runs_now |-> next_burst_in_same_word == '0
  );

  // Valid with the wrong UI removed. The first PHY words can hold the end of an
  // older pattern, frame by frame up to its postamble of 16 UI. No start of
  // that pattern is among them, and none runs into them. The history resets to
  // frames, so no silence after reset counts as a postamble.
  localparam int HISTORY_UI = S < 16 ? 16 : S;
  logic [S-1:0] valid_without_errors;
  logic [HISTORY_UI-1:0] earlier_valid, wrong_q;
  logic first_word_of_test, first_word_of_test_q;
  assign first_word_of_test = opens || first_word_of_test_q;
  always_ff @(posedge clk) begin
    first_word_of_test_q <= !rst && first_word_of_test &&
        !word;
  end
  assign valid_without_errors = valid_ui ^ wrong;
  always_ff @(posedge clk) begin
    if (rst) begin
      earlier_valid <= {HISTORY_UI/8{8'h0F}};
      wrong_q <= '0;
    end else if (word) begin
      earlier_valid <= HISTORY_UI'({valid_without_errors, earlier_valid} >> S);
      wrong_q <= HISTORY_UI'({wrong, wrong_q} >> S);
    end
  end
  function automatic logic framed(
      logic [S-1:0] w, logic [HISTORY_UI-1:0] q, logic includes_history);
    logic [HISTORY_UI+S-1:0] b;
    b = {w, q};
    framed = 1'b1;
    for (int i = HISTORY_UI - 7; i < HISTORY_UI + S; i++) begin
      if (i >= HISTORY_UI || includes_history) begin
        if (b[i] && !b[i-1] && b[i-8 +: 8] != 8'h0F) framed = 1'b0;
        if (b[i] && b[i-4 +: 4] == 4'hF) framed = 1'b0;
        if (!b[i] && b[i-1] && b[i-4 +: 4] != 4'hF) framed = 1'b0;
      end
    end
  endfunction

  assume_burst_remote_valid_follows_bursts: assume property (
      on && word |-> ((valid_without_errors ^ sent) & ~early) == '0
  );

  assume_burst_remote_earlier_pattern_framed: assume property (
      on && word && early != '0 |->
        framed(valid_without_errors & early, earlier_valid, first_word_of_test)
  );

  assume_burst_remote_postamble_before_first_burst: assume property (
      on && word && runs_now && (opens || !runs) |->
        16'({valid_without_errors,
            earlier_valid} >> (HISTORY_UI + 32'(first_burst_ui) - 16)) == '0
  );

  // Two wrong UI in a group of 8 can make an idle look like a frame or a frame
  // like an idle, which no Receiver can detect. So there is at most one per
  // whole group of idle and in the first group of a burst. After the last burst
  // the test has ended, and any UI may be wrong.
  logic group_has_wrong_ui, group_has_wrong_ui_now, two_wrong_ui_in_group;
  always_comb begin
    group_has_wrong_ui_now = group_has_wrong_ui && !first_word_of_test;
    two_wrong_ui_in_group = 1'b0;

    // Last UI before a test also precede its first burst
    for (int i = 0; i < HISTORY_UI; i++) begin
      if (3'(32'(ui_in_group[0]) + i - HISTORY_UI) == '0) begin
        group_has_wrong_ui_now = 1'b0;
      end
      if (first_word_of_test && wrong_q[i]) begin
        two_wrong_ui_in_group |= group_has_wrong_ui_now;
        group_has_wrong_ui_now = 1'b1;
      end
    end
    if (!first_word_of_test) group_has_wrong_ui_now = group_has_wrong_ui;
    for (int i = 0; i < S; i++) begin
      if (ui_in_group[i] == '0) group_has_wrong_ui_now = 1'b0;
      if (wrong[i]) begin
        two_wrong_ui_in_group |= group_has_wrong_ui_now && in_checked_group[i];
        group_has_wrong_ui_now = 1'b1;
      end
    end
  end
  always_ff @(posedge clk) begin
    if (rst) group_has_wrong_ui <= 1'b0;
    else if (word && on) group_has_wrong_ui <= group_has_wrong_ui_now;
  end

  assume_burst_remote_one_wrong_ui_per_group: assume property (
      on && word && !noisy |-> !two_wrong_ui_in_group
  );
  if (HAS_NOISE) begin : g_noise
    assume_burst_remote_wrong_ui_only_in_bursts: assume property (
        on && word && noisy |-> (wrong & ~in_burst) == '0
    );
  end

  assume_burst_remote_no_wrong_ui_without_word: assume property (
      !(word && on) |-> wrong == '0
  );

  // Groups before the first burst are aligned to it as well
  assume_burst_remote_groups_aligned_to_first_burst: assume property (
      on && !opens && !runs |->
          first_burst_ui[2:0] == $past(first_burst_ui[2:0])
  );

  // Only Valid identifies the start of the first burst. A frame is identified
  // by 17 UI, its own 8, the 8 before it and the one after it. A burst of one
  // frame doesn't need the last one. Two wrong UI among them can create a
  // different frame. `wrong_ui_near_start_q` holds the wrong UI of earlier
  // words, and those in the last words before the first word of the burst count
  // with that word.
  logic wrong_ui_near_start_q, first_burst_begun;
  assign first_burst_begun = runs && !opens;
  always_comb begin
    near = '0;
    ahead = 1'b0;
    for (int i = 0; i < HISTORY_UI + S; i++) begin
      logic signed [UI_POSITION_WIDTH-1:0] from;
      logic bad;
      from = word_start_ui + UI_POSITION_WIDTH'(i - HISTORY_UI);
      bad = i < HISTORY_UI ?
          wrong_q[i % HISTORY_UI] : wrong[(i - HISTORY_UI) % S];
      if (nth_now == '0 && bad && (i >= HISTORY_UI || !first_burst_begun)) begin
        if (from < -UI_POSITION_WIDTH'(1)) ahead = 1'b1;
        if (runs_now && from >= -UI_POSITION_WIDTH'(8) &&
            from <= UI_POSITION_WIDTH'(8) &&
            (from != UI_POSITION_WIDTH'(8) || ui != 16'd8)) begin
          near[32'(from) + 8] = 1'b1;
        end
      end
    end
  end
  always_ff @(posedge clk) begin
    if (rst) wrong_ui_near_start_q <= 1'b0;
    else if (word && on) begin
      wrong_ui_near_start_q <= wrong_ui_near_start_q && first_burst_begun ||
      near != '0;
    end else if (opens) wrong_ui_near_start_q <= 1'b0;
  end

  assume_burst_remote_one_wrong_ui_near_first_burst: assume property (
      on && word && S > 8 && !noisy |->
        $countones(near) + 32'(wrong_ui_near_start_q && first_burst_begun) <= 1
  );

  // Some PHYs lose the first two UI of a burst after a gated clock, and the
  // aligner still finds such a burst. Two adjacent wrong UI before the first
  // burst would look like the rest of its first frame, so they are excluded.
  logic [HISTORY_UI+S-1:0] wrong_ui_with_history;
  logic adjacent_wrong_ui;
  assign wrong_ui_with_history = {wrong, wrong_q};
  always_comb begin
    adjacent_wrong_ui = 1'b0;
    for (int i = 1; i < HISTORY_UI + S; i++) begin
      if (nth_now == '0 && (i > HISTORY_UI ||
          !first_burst_begun) && wrong_ui_with_history[i] &&
          wrong_ui_with_history[i-1] &&
              word_start_ui + UI_POSITION_WIDTH'(i -
              HISTORY_UI) < 0) adjacent_wrong_ui = 1'b1;
    end
  end

  assume_burst_remote_no_adjacent_wrong_ui_before_first_burst: assume property (
      on && word && S > 8 && !noisy |-> !adjacent_wrong_ui
  );

  // Cases where the start of the first burst cannot be determined, with near[8]
  // as its UI 0:
  // - Word of 8 UI is sent on before its frame ends, so a wrong UI before the
  //   burst or up to its UI 4 can move the start.
  // - Burst of one frame has nothing after it. If the UI before it is high or
  //   its last high UI is low, a frame one UI earlier fits just as well.
  // - Short first word of one frame is sent on with its last UI, as the clock
  //   may stop there. If that is also the last UI of the raw word, no later UI
  //   helps. A wrong UI before the burst or in UI 0 can move the start, and so
  //   can one before a burst that starts one UI later.
  logic [PLACE_W-1:0] ui_to_word_end;
  assign ui_to_word_end = PLACE_W'(word_start_ui);
  assign unsure =
    S == 8 ? near[12:7] != '0 || ahead :
    ui == 16'd8 ? near[7] || near[11] :
    32'(ui) % S == 8 && (ui_to_word_end == PLACE_W'(8) && near[8:7] != '0 ||
                         ui_to_word_end == PLACE_W'(7) && near[7]);

endmodule

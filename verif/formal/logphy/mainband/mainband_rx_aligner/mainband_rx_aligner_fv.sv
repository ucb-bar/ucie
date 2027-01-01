// Checks the RX aligner from the last training burst into Active, with a remote
// that sends on an 8-UI grid at an unknown phase.

module mainband_rx_aligner_fv
  import verif_cfg_pkg::*;
#(
  localparam int GROUPS_PER_WORD = SER_RATIO / 8,

  // Groups of one RDI word on each Lane at full width, which is the lowest
  // number
  localparam int GROUPS_PER_RDI_WORD = N_BYTES / N_LANES,
  localparam int LANE_IDX_W = $clog2(N_LANES),

  // Two positions in a word that aren't on a group boundary, for the covers
  localparam int EARLY_UI = SER_RATIO * 9 / 32,
  localparam int LATE_UI = SER_RATIO * 21 / 32
) (
  input logic clk,
  input logic rst,
  input logic word_valid,
  input logic active,
  input logic [N_LANES*SER_RATIO-1:0] in_data,
  input logic [SER_RATIO-1:0] in_vld,
  input logic [N_LANES*SER_RATIO-1:0] out_data,
  input logic [SER_RATIO-1:0] out_vld,

  // To the RX domain, high if a burst begins in this word
  input logic burst_start,

  // To the pattern reader, high if this output word is the first of a burst
  input logic word_start,

  // To the pattern reader, high if this word doesn't continue the previous one
  input logic word_moved,

  // Requirements of the open test of the reader on the offset
  input logic test_hunt,
  input logic test_held,
  input logic test_continuous,
  input logic test_running,
  input logic test_ending,
  input logic test_opens,

  // UI in the first word of a burst, 0 for a whole word
  input logic [$clog2(SER_RATIO)-1:0] test_first_ui,

  // Test has a known pattern, the test has bursts, and the Idle Count
  // modulo 8
  input logic test_framed,
  input logic test_bursts,
  input logic [2:0] test_idle_ui,
  input logic test_one_group,

  // High if aligner_bursts_fv or first_start_fv judges the test
  input logic test_elsewhere,

  // Aligner's count of low UI, its lock and the kept word, used only by the
  // helpers
  input logic [3:0] idle_run,
  input logic open_burst,

  // Last burst that began still waits for its first word, and its first
  // group hasn't ended
  input logic start_waits,
  input logic first_open,

  // Last word changed the position of the next one, or lost Valid
  input logic place_moved,

  // Without its first UI, which the aligner drops
  input logic [SER_RATIO-1:1] kept_vld,
  input logic [N_LANES*(SER_RATIO-1)-1:0] kept_data,

  // Position in the remote's word at which the aligner's word starts
  input logic [$clog2(SER_RATIO)-1:0] offset,

  // Left unconnected, so the formal tool may pick any value. `remote_phase` is
  // the grid of the remote.
  input logic [2:0] remote_phase,
  input logic [LANE_IDX_W-1:0] tracked_lane,
  input logic [1:0] picked_group,
  input logic pick_now,

  // Remote sent data in the group that the Link corrupted
  input logic picked_group_sent
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  // Previous raw word, for groups that straddle two words
  logic [SER_RATIO-1:0] prev_valid_bits, prev_tracked_data, tracked_data;
  assign tracked_data = in_data[tracked_lane*SER_RATIO +: SER_RATIO];
  always_ff @(posedge clk) begin
    if (rst) begin
      prev_valid_bits <= '0;
      prev_tracked_data <= '0;
    end else if (word_valid) begin
      prev_valid_bits <= in_vld;
      prev_tracked_data <= tracked_data;
    end
  end

  // Word has arrived since reset, so `prev_valid_bits` is a received word
  logic has_prev_word;
  always_ff @(posedge clk) begin
    if (rst) has_prev_word <= 1'b0;
    else if (word_valid) has_prev_word <= 1'b1;
  end
  logic active_q;
  always_ff @(posedge clk) active_q <= !rst && active;

  // Previous raw word arrived in this same Active
  logic prev_word_in_active;
  always_ff @(posedge clk) begin
    if (rst || !active) prev_word_in_active <= 1'b0;
    else if (word_valid) prev_word_in_active <= 1'b1;
  end

  // Each Active locks to the grid that the remote uses at its start. Off the
  // grid means that the remote has changed its phase since. Once it sends data
  // there, the framing error that follows causes a retrain, so nothing after it
  // in that Active is checked.
  logic seen_data, off_grid, phase_moved;
  logic [2:0] grid_phase, locked_phase_q, locked_phase;
  assign grid_phase = remote_phase;
  assign locked_phase = active && !active_q ? remote_phase : locked_phase_q;
  assign off_grid = active && (phase_moved || remote_phase != locked_phase);
  always_ff @(posedge clk) begin
    if (rst) begin
      locked_phase_q <= '0;
      phase_moved <= 1'b0;
    end else begin
      locked_phase_q <= locked_phase;
      phase_moved <= off_grid && (phase_moved || |in_group_seen);
    end
  end
  logic [2*SER_RATIO-1:0] valid_window, data_window;

  // Remote groups that end in this word, as it sent them. Bit 0 of each window
  // is the first UI of the previous word.
  logic [6:0] first_group_ui;
  logic [GROUPS_PER_WORD-1:0] in_group_seen, in_group_idle, in_group_data,
      in_group_legal;
  logic [GROUPS_PER_WORD-1:0] in_group_sent, in_group_near;
  logic [7:0] in_group_valid[GROUPS_PER_WORD],
      in_group_flips [GROUPS_PER_WORD];
  logic [7:0] in_group_byte[GROUPS_PER_WORD];
  assign valid_window = {in_vld, prev_valid_bits};
  assign data_window = {tracked_data, prev_tracked_data};
  assign first_group_ui =
    7'(SER_RATIO - 7) + 7'((grid_phase + 3'd7) & 3'd7);
  always_comb begin
    for (int group_idx = 0; group_idx < GROUPS_PER_WORD; group_idx++) begin
      in_group_valid[group_idx] =
          valid_window[first_group_ui + 8*group_idx +: 8];
      in_group_legal[group_idx] = in_group_valid[group_idx] inside {8'h0F,
          8'h00};
      in_group_sent[group_idx] = in_group_legal[group_idx] ?
          in_group_valid[group_idx][0] : picked_group_sent;
      in_group_seen[group_idx] = word_valid && in_group_sent[group_idx];
      in_group_idle[group_idx] = !in_group_sent[group_idx];
      in_group_byte[group_idx] = data_window[first_group_ui + 8*group_idx +: 8];

      // At most three UI differ from what the remote sent, all in words of this
      // Active
      in_group_flips[group_idx] =
          in_group_valid[group_idx] ^ (in_group_sent[group_idx] ?
          8'h0F : 8'h00);
      in_group_near[group_idx] = $countones(in_group_flips[group_idx]) <= 3;
      for (int ui_bit = 0; ui_bit < 8; ui_bit++) begin
        if (first_group_ui + 7'(8*group_idx + ui_bit) < 7'(SER_RATIO) &&
            !prev_word_in_active &&
            in_group_flips[group_idx][ui_bit]) begin
          in_group_near[group_idx] = 1'b0;
        end
      end
    end
  end

  // The two groups before those that end in this word
  logic prior_groups_legal;
  always_comb begin
    prior_groups_legal = 1'b1;
    for (int nth = 1; nth <= 2; nth++) begin
      if (32'(first_group_ui) >= 8*nth &&
          !(8'(valid_window >> (32'(first_group_ui) - 8*nth)) inside {8'h0F,
              8'h00})) begin
        prior_groups_legal = 1'b0;
      end
    end
  end

  // Valid may have wrong UI in a test that another checker judges. After the
  // test, or when Active ends it, a word counts as clean once TRAINED_UI UI
  // were right, all on one grid. Training sends far more than this before the
  // first Active.
  localparam int TRAINED_UI = 32, TRAINED_WORDS = TRAINED_UI / SER_RATIO;
  logic noisy_q, noisy, prev_noisy, word_as_sent;
  logic [2:0] word_phase;
  logic [$clog2(TRAINED_WORDS+1)-1:0] clean_words;
  wire trained = clean_words == ($bits(clean_words))'(TRAINED_WORDS);
  assign noisy = test_elsewhere || noisy_q && !trained;
  assign word_as_sent = !noisy ||
    &in_group_legal && prior_groups_legal && remote_phase == word_phase;
  always_ff @(posedge clk) begin
    if (rst) noisy_q <= 1'b0;
    else noisy_q <= test_elsewhere || noisy && !word_valid;
  end
  always_ff @(posedge clk) begin
    if (word_valid) word_phase <= remote_phase;
  end
  always_ff @(posedge clk) begin
    if (rst) {prev_noisy, clean_words} <= '0;
    else if (word_valid) begin
      prev_noisy <= !word_as_sent;
      clean_words <= !word_as_sent ? '0 : trained ?
          clean_words : clean_words + 1'b1;
    end
  end

  // Remote's Active data starts after at least 16 idle UI, the clock
  // postamble or longer. Data groups before that in Active are the tail of the
  // last training burst, which a gated clock delivers late. They are not Active
  // data, so they must never be output as data.
  logic [1:0] idle_tail, idle_end;
  logic [1:0] idle_before[GROUPS_PER_WORD];
  logic data_started;
  logic [GROUPS_PER_WORD-1:0] started_by_group, started_before_group,
      one_idle_before, tail_group;
  always_comb begin
    logic is_started;
    is_started = data_started;
    for (int group_idx = 0; group_idx < GROUPS_PER_WORD; group_idx++) begin
      if (group_idx == 0) idle_before[group_idx] = idle_tail;
      else if (!in_group_idle[group_idx-1]) idle_before[group_idx] = 2'd0;
      else if (idle_before[group_idx-1] == 2'd2) idle_before[group_idx] = 2'd2;
      else idle_before[group_idx] = idle_before[group_idx-1] + 2'd1;
      one_idle_before[group_idx] = idle_before[group_idx] == 2'd1;
      started_before_group[group_idx] = is_started;
      if (active && in_group_seen[group_idx] && idle_before[group_idx] == 2'd2) begin
        is_started = 1'b1;
      end
      started_by_group[group_idx] = is_started;
    end
    if (!in_group_idle[GROUPS_PER_WORD-1]) idle_end = 2'd0;
    else if (idle_before[GROUPS_PER_WORD-1] == 2'd2) idle_end = 2'd2;
    else idle_end = idle_before[GROUPS_PER_WORD-1] + 2'd1;
  end
  assign in_group_data = active ? in_group_seen & started_by_group : '0;
  assign tail_group = active ? in_group_seen & ~started_by_group : '0;

  // Reset counts as busy, as in the aligner, which detects no gap before its
  // first word
  always_ff @(posedge clk) begin
    if (rst) idle_tail <= 2'd0;
    else if (word_valid) idle_tail <= idle_end;
  end
  always_ff @(posedge clk) begin
    if (rst || !active) data_started <= 1'b0;
    else data_started <= started_by_group[GROUPS_PER_WORD-1];
  end

  always_ff @(posedge clk) begin
    if (rst || !active) seen_data <= 1'b0;
    else if (|in_group_data) seen_data <= 1'b1;
  end

  // Groups at the output of the aligner
  logic [GROUPS_PER_WORD-1:0] out_group_data;
  logic out_framing_error, error_in_active;
  always_comb begin
    out_framing_error = 1'b0;
    for (int group_idx = 0; group_idx < GROUPS_PER_WORD; group_idx++) begin
      out_group_data[group_idx] = word_valid &&
          out_vld[8*group_idx +: 8] == 8'h0F;
      if (word_valid && !(out_vld[8*group_idx +: 8] inside {8'h0F, 8'h00})) begin
        out_framing_error = 1'b1;
      end
    end
  end
  always_ff @(posedge clk) begin
    if (rst || !active) error_in_active <= 1'b0;
    else if (out_framing_error) error_in_active <= 1'b1;
  end

  // Link has corrupted a group in this Active
  logic corrupt_now, corrupt_seen, link_corrupted;
  assign corrupt_now = word_valid && !(&in_group_legal);
  assign link_corrupted = active && (corrupt_seen || corrupt_now);
  always_ff @(posedge clk) begin
    if (rst || !active) corrupt_seen <= 1'b0;
    else if (corrupt_now) corrupt_seen <= 1'b1;
  end

  // Last word had a corrupted group
  logic corrupt_last_word;
  always_ff @(posedge clk) begin
    if (rst) corrupt_last_word <= 1'b0;
    else if (word_valid) corrupt_last_word <= !(&in_group_legal);
  end

  // Data groups received but not yet output
  logic [4:0] pending, pending_now, in_count, out_count;
  assign in_count = 5'($countones(in_group_data));
  assign out_count = 5'($countones(out_group_data));
  assign pending_now = pending + in_count;
  always_ff @(posedge clk) begin
    if (rst || !active) pending <= '0;
    else pending <= pending_now - out_count;
  end

  // Group that the checker tracks. `skip` counts the data groups that are
  // output before it.
  logic armed, done, arm_now, tracking, hit;
  logic [4:0] skip, current_skip;
  logic [7:0] wanted_byte, current_wanted_byte, out_byte;
  assign arm_now =
    active && !off_grid && !armed && !done && pick_now &&
        in_group_data[picked_group];
  assign tracking = active && (armed || arm_now);
  assign current_skip = armed ? skip : pending + 5'($countones(
                      in_group_data &
                          GROUPS_PER_WORD'((1 << picked_group) - 1)));
  assign current_wanted_byte = armed ?
      wanted_byte : in_group_byte[picked_group];
  always_comb begin
    hit = 1'b0;
    out_byte = 8'h00;
    for (int group_idx = 0; group_idx < GROUPS_PER_WORD; group_idx++) begin
      if (out_group_data[group_idx] &&
          $countones(out_group_data & GROUPS_PER_WORD'((1 << group_idx) - 1)) ==
              current_skip)
      begin
        hit = 1'b1;
        out_byte = out_data[tracked_lane*SER_RATIO + 8*group_idx +: 8];
      end
    end
  end
  always_ff @(posedge clk) begin
    if (rst || !active) begin
      armed <= 1'b0;
      done <= 1'b0;
    end else if (tracking) begin
      armed <= !hit;
      done <= hit;
      skip <= current_skip - out_count;
      wanted_byte <= current_wanted_byte;
    end
  end

  // RDI word is sent once the last group of each Lane has arrived. A group
  // with the wrong byte, or an extra group, must therefore cause an error no
  // later than the last group of its word. `groups_left` counts the remaining
  // groups of that word.
  logic wrong_byte_now, wrong_byte_seen, spoiled;
  logic [4:0] out_group_idx, hit_group_idx, groups_left_now, groups_left;
  assign hit_group_idx =
      5'((out_group_idx + current_skip) % GROUPS_PER_RDI_WORD);
  assign wrong_byte_now = tracking && hit && out_byte != current_wanted_byte &&
      !wrong_byte_seen;
  assign groups_left_now = 5'(GROUPS_PER_RDI_WORD - 1) - hit_group_idx;
  assign spoiled = wrong_byte_seen ? out_count >= groups_left
    : wrong_byte_now && out_count >= current_skip + 5'd1 + groups_left_now;
  always_ff @(posedge clk) begin
    if (rst || !active) begin
      out_group_idx <= '0;
      wrong_byte_seen <= 1'b0;
      groups_left <= '0;
    end else begin
      out_group_idx <= 5'((out_group_idx + out_count) % GROUPS_PER_RDI_WORD);
      if (wrong_byte_now) begin
        wrong_byte_seen <= 1'b1;
        groups_left <= groups_left_now + current_skip + 5'd1 - out_count;
      end else if (wrong_byte_seen) groups_left <= groups_left - out_count;
    end
  end

  // First high UI of Valid in a group
  function automatic logic h_is_first_high(
      logic [7:0] group_valid, logic [2:0] ui);
    return group_valid[ui] && (group_valid & 8'((9'd1 << ui) - 9'd1)) == 8'h00;
  endfunction

  // Part that the aligner still holds of the group that continues past the
  // last word. Only the helper below reads these.
  logic opened, h_on_first_grid, h_nothing_held, h_late_rise;
  logic h_four_high, h_group_open, h_second_corrupt;
  logic [2:0] h_rise_shift;

  // UI of the group that continues past the word, on the grid of the first
  // transfer and on the current grid
  logic [2:0] h_part_ui, h_run_ui;
  assign h_run_ui = 3'd0 - remote_phase;
  logic [6:0] h_window_start;
  logic [1:0] h_out_total;
  assign h_window_start = 7'(SER_RATIO) - 7'(offset[2:0]);
  assign h_on_first_grid = h_window_start[2:0] == locked_phase_q;
  assign h_part_ui = 3'd0 - locked_phase_q;

  // Last whole group of the word has more high UI of Valid than an idle one
  // can have after three flips, or is a corrupted one that the window of the
  // aligner hasn't passed yet
  logic [7:0] h_last_group, h_next_group;
  assign h_last_group = prev_valid_bits[SER_RATIO - 8 - h_part_ui +: 8];

  // Second corrupted group has begun, which no next word may complete
  assign h_next_group = h_part_ui == 3'd0 ? 8'h00 :
    8'(prev_valid_bits >> (6'(SER_RATIO) - 6'(h_part_ui)));
  assign h_second_corrupt = corrupt_seen && h_next_group != 8'h00 &&
                            h_next_group !=
                                (8'h0F & 8'((9'd1 << h_part_ui) - 9'd1));
  assign h_rise_shift = h_window_start[2:0] - locked_phase_q;
  assign h_four_high = $countones(h_last_group) > 3;
  assign h_group_open = h_rise_shift > h_part_ui &&
      !(h_last_group inside {8'h0F, 8'h00});

  // Group that continues into the next word rose late, and the window
  // starts at its rise
  assign h_late_rise = h_rise_shift != 3'd0 &&
    (idle_tail != 2'd0 || h_rise_shift >= 3'd4) &&
    h_window_start == 7'(SER_RATIO) - 7'(h_part_ui) + 7'(h_rise_shift) &&
    h_is_first_high(h_next_group, h_rise_shift);
  assign h_nothing_held = pending == '0 && !armed && !wrong_byte_seen;

  // Idle time of the Link at the end of the last word, in the aligner's count
  // and in whole groups
  logic [3:0] h_low_ui;
  logic [1:0] h_idle_groups;
  logic h_all_legal, h_one_corrupt, h_rise_after_gap;
  always_comb begin
    h_low_ui = '0;
    for (int ui_bit = 0; ui_bit < SER_RATIO; ui_bit++) begin
      h_low_ui = prev_valid_bits[ui_bit] ? 4'd0 : h_low_ui == 4'd8 ?
          4'd8 : h_low_ui + 4'd1;
    end
    h_rise_after_gap = 1'b0;
    for (int ui_bit = 8; ui_bit < SER_RATIO; ui_bit++) begin
      if (prev_valid_bits[ui_bit] && prev_valid_bits[ui_bit-8 +: 8] == 8'h00) begin
        h_rise_after_gap = 1'b1;
      end
    end
    h_idle_groups = 2'd0;
    h_all_legal = 1'b1;
    h_one_corrupt = 1'b1;
    for (int group_idx = 0; group_idx < GROUPS_PER_WORD; group_idx++) begin
      if (7'(remote_phase) + 7'(8*group_idx + 8) <= 7'(SER_RATIO)) begin
        if (prev_valid_bits[7'(remote_phase) + 8*group_idx +: 8] != 8'h00) begin
          h_idle_groups = 2'd0;
        end else if (h_idle_groups != 2'd2) h_idle_groups = h_idle_groups + 2'd1;
        if (!(prev_valid_bits[7'(remote_phase) +
            8*group_idx +: 8] inside {8'h0F, 8'h00})) begin
          if (!h_all_legal ||
              $countones(prev_valid_bits[7'(remote_phase) +
                  8*group_idx +: 8]) > 3 &&
              $countones(prev_valid_bits[7'(remote_phase) +
                  8*group_idx +: 8] ^ 8'h0F) > 3) begin
            h_one_corrupt = 1'b0;
          end
          h_all_legal = 1'b0;
        end
      end
    end
  end
  always_ff @(posedge clk) begin
    if (rst || !active) begin
      opened <= 1'b0;
      h_out_total <= '0;
    end else begin
      if (burst_start) opened <= 1'b1;
      if (h_out_total + out_count >= 5'd2) h_out_total <= 2'd2;
      else h_out_total <= h_out_total + out_count[1:0];
    end
  end

  /////////////////
  // Assumptions //
  /////////////////
  // The tracked lane and group are fixed per run
  assume_mainband_rx_aligner_tracked_group_fixed: assume property (
      $stable(tracked_lane) && $stable(picked_group) &&
          32'(picked_group) < GROUPS_PER_WORD
  );

  // Last pattern before Active is the one of LINKSPEED, which the spec
  // sends in Continuous mode with Valid framed, so its tail has no idle group
  // and no burst start
  assume_mainband_rx_aligner_tail_has_no_burst_start: assume property (
      active |-> (in_group_seen & ~started_before_group & one_idle_before) == '0
  );

  // Remote sends its first flit only after two sideband messages that
  // follow the local die's Active, so its Active data never starts in a word
  // from before Active
  assume_mainband_rx_aligner_live_data_from_active: assume property (
      active && !data_started && first_group_ui < 7'(SER_RATIO) &&
          !prev_word_in_active |->
        !(in_group_seen[0] && idle_before[0] == 2'd2)
  );

  cover_mainband_rx_aligner_active_without_word: cover property (
      active && !active_q && !word_valid
  );

  // Training tail group reaches Active, alone and next to Active data
  cover_mainband_rx_aligner_tail_in_active: cover property (|tail_group);

  // Both in one word, with the two idle groups between them
  if (GROUPS_PER_WORD >= 4) begin : g_both
    cover_mainband_rx_aligner_tail_then_data: cover property (
        |tail_group && |in_group_data
    );
  end

  // Remote keeps its grid, from training through Active. Before the first
  // test of Valid nothing drives the Lane, and mainband_rx_training allows any
  // value on it. None of that remains here in Active, as the aligner keeps one
  // word and takes its offset from the last burst.
  //
  // Link may flip up to three UI of Valid in one group of an Active, as the
  // two codes differ enough to detect that many. The words of training arrived
  // before it, so the aligner has counted how long the Link was idle.
  assume_mainband_rx_aligner_remote_keeps_grid: assume property (
      word_valid && !noisy |-> &in_group_legal ||
        active && trained && !corrupt_seen && !off_grid &&
        $onehot(~in_group_legal) && &in_group_near
  );

  // After such a test the words are right again
  assume_mainband_rx_aligner_clean_after_noisy_test: assume property (
      word_valid && noisy && !test_elsewhere |->
          &in_group_legal && prior_groups_legal
  );

  // Group of training that continues into the next word is legal so far
  logic [7:0] run_on_group;
  assign run_on_group = 8'({8'h00, in_vld} >> (SER_RATIO - 8 +
                           32'((3'(remote_phase - 3'd1)) + 4'd1)));

  assume_mainband_rx_aligner_run_on_group_legal: assume property (
      word_valid && !active && !test_elsewhere && remote_phase != 3'd0 |->
        run_on_group == 8'h00 ||
            run_on_group == (8'h0F & 8'((9'd1 << (4'd8 - 4'(remote_phase))) -
                                                             9'd1))
  );

  // Remote changes to a new phase only during idle, as no burst spans the
  // change. In Active the phase holds until after the first data.
  assume_mainband_rx_aligner_phase_moves_in_idle: assume property (
      !$stable(remote_phase) |-> word_valid && (noisy && !active ||
        (!active || seen_data) && !link_corrupted && valid_window == 0)
  );

  // Pattern of LINKSPEED before Active is longer than this
  logic noisy_untrained;
  always_ff @(posedge clk) begin
    if (rst) noisy_untrained <= 1'b0;
    else noisy_untrained <= (test_elsewhere || noisy_untrained) && !trained;
  end

  assume_mainband_rx_aligner_trained_before_active: assume property (
      active |-> !(noisy_untrained && !trained)
  );

  // LTSM opens no test in Active. The last test can still be open there if
  // the clock stopped before the end of the test had crossed.
  assume_mainband_rx_aligner_no_test_opens_in_active: assume property (
      active |-> !test_opens
  );

  cover_mainband_rx_aligner_test_left_open: cover property (
      active && word_valid && test_hunt ##1 active && word_valid
      ##[1:$] !active && test_opens ##[1:$] word_start
  );
  rx_test_grid_props #(.READER_IS_DUT(1'b0)) u_grid (
    .clk, .rst, .opens(test_opens), .hunt(test_hunt),
    .continuous(test_continuous), .first_word_ui(test_first_ui),
    .framed(test_framed), .bursts(test_bursts), .idle_ui(test_idle_ui),
    .is_single_group(test_one_group));

  // Active returns only through a retrain, whose words arrive long after a
  // group that the Link corrupted
  assume_mainband_rx_aligner_active_after_clean_word: assume property (
      active && !active_q |-> !corrupt_last_word
  );

  ////////////////
  // Assertions //
  ////////////////
  // State of the checker and the aligner between two words. Each fact depends
  // on the others, so they are proven as one. On the grid of the remote's first
  // transfer no whole group is held. Off that grid the corrupted group is the
  // only one that could pass as a good one.
  logic [18:0] h_inv;
  logic active_held;
  assign active_held = active_q && active;

  // Kept word is the last one, and the count of low UI runs up to its end
  assign h_inv[0] = !has_prev_word || idle_run == h_low_ui;
  assign h_inv[1] = !opened ||
    {kept_vld,
        prev_valid_bits[0]} >> h_window_start ==
        prev_valid_bits >> h_window_start;
  assign h_inv[2] = !has_prev_word ||
    kept_data[tracked_lane*(SER_RATIO-1) +: SER_RATIO-1] ==
      prev_tracked_data[SER_RATIO-1:1];
  assign h_inv[3] = has_prev_word || prev_valid_bits == '0 && kept_vld == '0 &&
    idle_run == 4'd0 && offset == '0 && idle_tail == 2'd0 && !opened;

  // Whole groups of the last word are legal, except one that the Link
  // corrupted, or wrong UI in a test that another checker judges
  wire h_word_noisy = prev_noisy ||
    (noisy || noisy_untrained) && !(trained && remote_phase == word_phase);
  assign h_inv[4] = !has_prev_word || h_word_noisy ||
      h_one_corrupt && (corrupt_last_word || h_all_legal);
  assign h_inv[5] = !has_prev_word || h_word_noisy ||
    (corrupt_last_word ?
        idle_tail >= h_idle_groups : idle_tail == h_idle_groups);
  assign h_inv[6] = idle_tail <= 2'd2;
  assign h_inv[7] = !(active_q && corrupt_last_word) || corrupt_seen;
  assign h_inv[8] = !corrupt_seen || prev_word_in_active;

  // Before the first burst of an Active no group is in flight. A rise after a
  // gap opens the burst, and a gap that the remote left is also a gap for the
  // aligner.
  assign h_inv[9] = opened == open_burst;
  assign h_inv[10] = opened || h_nothing_held && !data_started && !seen_data &&
    !error_in_active && !phase_moved && h_out_total == 2'd0 &&
        out_group_idx == 5'd0;
  assign h_inv[11] = !(prev_word_in_active && h_rise_after_gap) || opened;
  assign h_inv[12] = !(corrupt_seen && !opened && idle_tail == 2'd2) ||
    h_low_ui == 4'd8;

  // Phase holds until data has arrived, and also once a group is corrupted
  assign h_inv[13] = !active_held || seen_data && !corrupt_seen ||
    remote_phase == locked_phase_q && !phase_moved;

  // Off the grid the first group may still be in progress. An error is caused
  // by a corrupted group or by that one.
  assign h_inv[14] = !active_held || remote_phase == locked_phase_q ||
      phase_moved ||
    idle_tail == 2'd2 && prev_valid_bits << h_run_ui == '0 &&
      (error_in_active || prev_valid_bits << h_part_ui == '0);
  assign h_inv[15] = !(active_held && error_in_active) || corrupt_seen ||
      phase_moved ||
    remote_phase != locked_phase_q && prev_valid_bits != '0;
  assign h_inv[16] = !(active_q && phase_moved) || error_in_active;

  // Burst has begun, and its first group continues into the next word
  assign h_inv[17] = !opened || data_started || error_in_active ||
      h_second_corrupt ||
    h_nothing_held && !seen_data && h_out_total == 2'd0 &&
        out_group_idx == 5'd0 &&
      (h_on_first_grid ? idle_tail != 2'd0 && h_part_ui != 3'd0 &&
                prev_valid_bits[SER_RATIO - h_part_ui]
              : !(corrupt_seen && h_four_high));

  // State held once the burst has begun
  assign h_inv[18] = !opened || h_second_corrupt ||
    error_in_active && (corrupt_seen ||
      (phase_moved ||
          remote_phase != locked_phase_q) && !armed && !wrong_byte_seen) ||
    h_on_first_grid && !wrong_byte_seen && !armed && (phase_moved ||
        pending == '0) ||
    !h_on_first_grid && !corrupt_seen && h_nothing_held && h_late_rise &&
        !data_started &&
      h_out_total == 2'd0 && out_group_idx == 5'd0 ||
    !h_on_first_grid && corrupt_seen && h_out_total != 2'd2 &&
      (h_out_total == 2'd0 ?
        h_group_open && h_is_first_high(h_last_group, h_rise_shift) &&
            (!armed || skip == 5'd0) :
        !h_group_open && h_rise_shift == 3'd1 && !armed) &&
      out_group_idx == 5'(32'(h_out_total) % GROUPS_PER_RDI_WORD) &&
      (!wrong_byte_seen ||
          h_out_total == 2'd1 && groups_left == 5'(GROUPS_PER_RDI_WORD - 1));

  // These facts depend on the last word alone, which has two whole groups only
  // at 32 UI. With shorter words the rules prove without them.
  if (GROUPS_PER_WORD == 4) begin : g_between_words
    assert_mainband_rx_aligner_h_inv: assert property (&h_inv);
  end

  // Spoiled word still has a remaining group until the error is reported
  assert_mainband_rx_aligner_h_left: assert property (
      active_q && wrong_byte_seen && !error_in_active |-> groups_left != 5'd0
  );

  // Legal stream never causes a framing error at the output
  assert_mainband_rx_aligner_no_false_framing_error: assert property (
      active && !off_grid && !link_corrupted |-> !out_framing_error
  );

  // Tracked group is output in order with its own byte
  assert_mainband_rx_aligner_group_in_order: assert property (
      tracking && hit && !link_corrupted |-> out_byte == current_wanted_byte
  );

  // Once the Link has corrupted a group, no RDI word with a wrong byte is
  // complete unless the error has been reported by then
  assert_mainband_rx_aligner_spoiled_word_flagged: assert property (
      active && spoiled |-> out_framing_error || error_in_active
  );

  // No data group is output that wasn't received
  assert_mainband_rx_aligner_no_extra_group: assert property (
      active && !off_grid && !link_corrupted |-> out_count <= pending_now
  );

  // No data group remains in the aligner either
  assert_mainband_rx_aligner_no_group_waits: assert property (
      active && !off_grid && !link_corrupted |-> pending_now == out_count
  );

  // Remote may stop its clock 16 UI after a burst, so the word in which a
  // group ends may be the last one. The group is therefore output with that
  // word, and all later stages accept it on the edge of that word.
  assert_mainband_rx_aligner_group_out_at_once: assert property (
      arm_now && !link_corrupted |-> hit
  );

  // Group of a corrupted transfer is output by the next word, or the error is
  // reported by then
  assert_mainband_rx_aligner_bad_group_out_or_error: assert property (
      active && armed && word_valid |->
        hit || out_framing_error || error_in_active
  );

  // Clock that the local PHY needs after a burst. The word fills, the PHY hands
  // it over, and one more edge captures it.
  localparam int PHY_HANDOFF_UI = 32;
  localparam int NEED_UI = SER_RATIO - 1 + PHY_HANDOFF_UI + SER_RATIO;

  // RDI shuts the receive side once the remote's message to leave Active has
  // arrived. The remote sends this message after its data. It takes 64 UI on a
  // sideband no faster than the local clock, and each local cycle is 5 UI or
  // more, so the last word has been output well before.
  localparam int SB_MSG_UI = 64, UI_PER_CLK = 5;
  if (SB_MSG_UI * UI_PER_CLK < NEED_UI) begin : g_exit_check
    initial $error("The last word may not be output yet when the receive side shuts");
  end

  // RX domain holds every word back until a burst starts in Active, and the
  // unsynchronized rise of Active is safe only if idle words stay held. The
  // flag is therefore never high on an idle word, and always high on the first
  // word of a burst.
  assert_mainband_rx_aligner_burst_start_not_idle: assert property (
      burst_start |-> word_valid && |in_vld
  );

  assert_mainband_rx_aligner_burst_start_flagged: assert property (
      word_valid && |in_vld && has_prev_word && prev_valid_bits == '0 |->
          burst_start
  );

  // Data off the locked grid causes a framing error by the next word
  assert_mainband_rx_aligner_off_grid_flagged: assert property (
      active && phase_moved && word_valid |->
          out_framing_error || error_in_active
  );

  //////////////
  // Training //
  //////////////
  // A burst starts with the first high UI after a gap of eight. Its words are
  // output complete from there, at any phase. Only the first is marked, so the
  // pattern reader can leave out what an older burst left in the PHY.
  //
  // Remote may stop its clock 16 UI after a burst, too early for a last
  // word that isn't complete. A burst that isn't a multiple of a word therefore
  // has its short word first, which is output as soon as it has arrived.
  //
  // Running Continuous pattern or burst of known length has no gap, so the
  // offset holds, and the errors of a lost group reach the test. The word in
  // which a burst ends can also contain the start of the next one, after its
  // last UI.
  localparam int OFFSET_W = $clog2(SER_RATIO);

  // Test left open in Active has ended. The words after Active then belong to
  // no test until the next one opens. The same applies to the words after a
  // test that aligner_bursts_fv judges. There a start needs a whole frame, and
  // from the second burst on the Idle Count gives its position, so the rises of
  // Valid below don't show it.
  logic test_over_q;
  wire test_over = test_over_q && !test_opens;
  always_ff @(posedge clk) begin
    if (rst) begin
      test_over_q <= 1'b0;
    end else begin
      test_over_q <= test_over || test_elsewhere ||
                          active && (test_hunt || test_continuous);
    end
  end
  wire training_checked = !active && !test_over && !test_elsewhere;
  logic [SER_RATIO-1:0] train_starts, train_usable;
  logic train_holds, train_hunts;
  assign train_hunts = test_hunt && training_checked;
  assign train_holds = test_continuous && training_checked && !test_opens &&
                       (test_running || train_start_waits);
  logic [OFFSET_W-1:0] train_start_ui, train_place;
  logic train_start_now, train_start_fits, train_offset_known,
      train_start_waits;
  always_comb begin
    train_start_ui = '0;
    for (int ui_idx = SER_RATIO - 1; ui_idx >= 0; ui_idx--) begin
      train_starts[ui_idx] = in_vld[ui_idx] && (has_prev_word || ui_idx >= 8) &&
                             valid_window[SER_RATIO + ui_idx - 8 +: 8] == 8'h00;
      train_usable[ui_idx] = train_starts[ui_idx] &&
                             (!train_holds || test_ending && offset != '0 &&
                                ui_idx >= SER_RATIO - 32'(offset));
      if (train_usable[ui_idx]) train_start_ui = OFFSET_W'(ui_idx);
    end
  end
  assign train_start_now = word_valid && training_checked && |train_usable;

  // First word is complete in the raw word in which it starts
  assign train_start_fits = train_start_ui == '0 || test_first_ui != '0 &&
                            32'(train_start_ui) + 32'(test_first_ui) <=
                                SER_RATIO;

  // Test that may follow a floating Valid can't rely on a start alone. The
  // position in a group then also follows the first fall of every word, four UI
  // after the start of a group, until the test has found its pattern.
  // mainband_rx_training allows any Valid before that.
  logic [SER_RATIO-1:0] train_falls;
  logic [OFFSET_W-1:0] train_fall_ui;
  logic train_follows_fall;
  assign train_falls = ~in_vld & {in_vld[SER_RATIO-2:0],
      prev_valid_bits[SER_RATIO-1]};
  always_comb begin
    train_fall_ui = '0;
    for (int ui_idx = SER_RATIO - 1; ui_idx >= 0; ui_idx--) begin
      if (train_falls[ui_idx]) train_fall_ui = OFFSET_W'(ui_idx);
    end
  end
  assign train_follows_fall = train_hunts && !test_held && word_valid &&
      !train_start_now && |train_falls;

  // Offset is the position in the next raw word at which the next output
  // word begins. A burst that still waits when a test opens doesn't belong to
  // the test, so its position isn't followed.
  logic [OFFSET_W-1:0] train_offset, train_offset_next;
  always_comb begin
    train_offset_next = train_start_waits ?
        train_offset - test_first_ui : train_offset;
    if (train_follows_fall) train_offset_next[2:0] = 3'(4 - 32'(train_fall_ui));
  end
  always_ff @(posedge clk) begin
    if (rst || !training_checked) {train_offset_known, train_offset} <= '0;
    else if (train_start_now) begin
      {train_offset_known, train_offset} <= {1'b1,
          -(train_start_fits ?
          train_start_ui + test_first_ui : train_start_ui)};
    end else if (test_opens && train_start_waits) train_offset_known <= 1'b0;
    else if (word_valid) train_offset <= train_offset_next;
  end

  // Same position in the last raw word
  assign train_place = -train_offset;

  // Active may rise and fall between two words, so it does not clear this flag.
  // A test that opens clears it.
  always_ff @(posedge clk) begin
    if (rst || test_over) train_start_waits <= 1'b0;
    else if (word_valid) begin
      train_start_waits <= train_start_now && !train_start_fits;
    end else if (test_opens) train_start_waits <= 1'b0;
  end
  wire [SER_RATIO-1:0] train_valid = SER_RATIO'(valid_window >>
    (train_place == '0 ? SER_RATIO : 32'(train_place)));
  wire [SER_RATIO-1:0] train_data = SER_RATIO'(data_window >>
    (train_place == '0 ? SER_RATIO : 32'(train_place)));
  wire [SER_RATIO-1:0] out_lane = out_data[tracked_lane*SER_RATIO +: SER_RATIO];

  assert_mainband_rx_aligner_h_train: assert property (
      train_offset_known && training_checked |-> offset == train_offset
  );

  assert_mainband_rx_aligner_train_word: assert property (
      train_offset_known && word_valid && training_checked && !train_start_now |->
        out_vld == train_valid && out_lane == train_data
  );

  // Run is output complete up to its last word, at any position of the next
  // start. The idle between them fills the UI that the first word leaves open.
  logic train_rest_fills;
  assign train_rest_fills = !train_start_now || test_first_ui == '0 ||
    32'(train_start_ui) + 32'(test_first_ui) >= 32'(train_place) + SER_RATIO;

  assert_mainband_rx_aligner_run_out_whole: assert property (
      train_holds && train_offset_known && word_valid && train_rest_fills |->
        out_vld == train_valid && out_lane == train_data
  );

  assert_mainband_rx_aligner_train_first_word: assert property (
      train_start_now && train_start_fits |->
        out_vld == in_vld >> train_start_ui &&
            out_lane == tracked_data >> train_start_ui
  );

  // Every burst start outside Active is marked on its first word and on no
  // other. A burst can start in the last word of Active and be output after it,
  // so a mark then only needs a start in the previous word.
  logic train_prev_checked, train_late_mark_ok;
  always_ff @(posedge clk) begin
    if (rst) {train_prev_checked, train_late_mark_ok} <= 2'b10;
    else if (word_valid) begin
      train_prev_checked <= training_checked || test_elsewhere;
      train_late_mark_ok <= |train_usable && train_start_ui != '0;
    end else if (test_opens) train_late_mark_ok <= 1'b0;
  end

  assert_mainband_rx_aligner_train_start_marked: assert property (
      training_checked && train_prev_checked |->
        word_start == (word_valid && (train_start_waits && !test_opens ||
                                      train_start_now && train_start_fits))
  );

  assert_mainband_rx_aligner_mark_only_on_start: assert property (
      word_start && !test_over && !test_elsewhere |->
        word_valid && (train_late_mark_ok && !test_opens ||
            |train_usable && train_start_fits)
  );

  assert_mainband_rx_aligner_hunt_offset: assert property (
      train_follows_fall && train_prev_checked |=>
          offset[2:0] == 3'(4 - 32'($past(train_fall_ui)))
  );

  // Offset holds once the test holds its position
  assert_mainband_rx_aligner_hunt_offset_held: assert property (
      train_hunts && test_held && word_valid && train_offset_known &&
          !train_start_now && !train_start_waits |=>
        offset == $past(offset)
  );

  // `word_moved` reports a word that does not continue the previous one, as a
  // run of good iterations can't continue through it. This includes a word
  // whose position changed. A burst continues what precedes it if only silence
  // lies between them, and a waiting start is lost if the next word starts
  // another burst.
  //
  // No run is counted in a test that has its own bursts, or that follows such a
  // test or Active, so those words are left out. `train_end_ui` is the position
  // in the last raw word where the last output word ended. `train_ui_lost` is
  // high if Valid was high between it and the start after it.
  logic [OFFSET_W:0] train_end_ui, train_from_ui;
  logic train_ui_lost, train_start_behind, train_words_whole;
  function automatic logic [SER_RATIO-1:0] mask_from_ui(logic [OFFSET_W:0] ui);
    return SER_RATIO'({SER_RATIO{1'b1}} << ui);
  endfunction
  assign train_from_ui = (OFFSET_W+1)'(SER_RATIO) - (OFFSET_W+1)'(offset);
  always_ff @(posedge clk) begin
    if (rst) train_words_whole <= 1'b1;
    else if (word_valid) begin
      train_words_whole <= train_prev_checked && !test_elsewhere &&
          test_first_ui == '0;
    end
  end
  always_ff @(posedge clk) begin
    if (word_valid) begin
      train_start_behind <= train_start_now && !train_start_fits;
      train_end_ui <= !(train_start_now && train_start_fits) ? train_from_ui :
        train_start_ui == '0 && test_first_ui == '0 ? (OFFSET_W+1)'(SER_RATIO) :
        (OFFSET_W+1)'(train_start_ui) + (OFFSET_W+1)'(test_first_ui);
      train_ui_lost <= (OFFSET_W+1)'(train_start_ui) < train_from_ui ?
        |(prev_valid_bits & mask_from_ui(train_from_ui)) ||
            |(in_vld & ~mask_from_ui({1'b0, train_start_ui})) :
        |(in_vld & mask_from_ui(train_from_ui) & ~mask_from_ui({1'b0,
            train_start_ui}));
    end
  end
  logic train_start_at_zero, train_word_moved;
  assign train_start_at_zero = train_start_now && train_start_ui == '0;
  assign train_word_moved = train_start_behind ? train_start_at_zero ||
      train_ui_lost :
    train_from_ui != train_end_ui ||
        train_start_at_zero && |(prev_valid_bits & mask_from_ui(train_end_ui));

  // Only Active drops the UI ahead of its first burst
  assert_mainband_rx_aligner_h_kept: assert property (
      has_prev_word && train_prev_checked |->
          kept_vld == prev_valid_bits[SER_RATIO-1:1]
  );

  assert_mainband_rx_aligner_h_moved: assert property (
      has_prev_word && train_prev_checked && train_words_whole |->
        place_moved == (train_start_behind ?
            train_ui_lost : train_from_ui != train_end_ui)
  );

  assert_mainband_rx_aligner_moved_word_flagged: assert property (
      has_prev_word && training_checked && train_prev_checked &&
          train_words_whole && test_first_ui == '0 |->
        word_moved == train_word_moved
  );

  // Valid group that was never output is always reported. With words of 8 UI
  // there is none, as the 8 low UI ahead of a start are the whole previous
  // word.
  if (GROUPS_PER_WORD > 1) begin : g_left_over
    assert_mainband_rx_aligner_lost_group_shows: assert property (
        word_valid && has_prev_word && training_checked && train_prev_checked &&
            train_words_whole && train_start_at_zero &&
        test_first_ui == '0 && |(prev_valid_bits & mask_from_ui(train_end_ui)) |->
            word_moved
    );

    cover_mainband_rx_aligner_hunt_left_over: cover property (
        train_hunts && train_start_at_zero && train_from_ui != train_end_ui &&
            |(prev_valid_bits & mask_from_ui(train_end_ui))
    );
  end

  // Between two consecutive words no UI is lost or output twice. The word
  // before a waiting start contains none of the burst.
  assert_mainband_rx_aligner_no_ui_skipped: assert property (
      word_valid && has_prev_word && train_prev_checked && training_checked &&
          !train_start_now |->
        out_vld == SER_RATIO'(valid_window >> train_from_ui)
  );

  assert_mainband_rx_aligner_waiting_start_once: assert property (
      train_start_now && !train_start_fits && train_prev_checked |->
        out_vld == ((OFFSET_W+1)'(train_start_ui) < train_from_ui ? '0 :
                    SER_RATIO'(valid_window >> train_from_ui))
  );

  // If Valid is lost in a Continuous pattern, the offset holds once the first
  // group of the pattern has fallen, except for the step after a short first
  // word
  logic train_first_group_done;

  assert_mainband_rx_aligner_test_holds_offset: assert property (
      train_holds && train_first_group_done && word_valid && !train_start_now |=>
        offset == $past(offset) - ($past(train_start_waits) ?
            $past(test_first_ui) : '0)
  );
  always_ff @(posedge clk) begin
    if (rst) train_first_group_done <= 1'b0;
    else if (word_valid) begin
      train_first_group_done <= train_start_now ?
          |(train_falls >> train_start_ui) :
                              train_first_group_done && !test_opens ||
                                  |train_falls;
    end else if (test_opens) train_first_group_done <= 1'b0;
  end

  // Whether a start waits, and its position. Its first group continues into the
  // next word only if the start is in the last four UI of a word.
  logic train_start_was_late, train_state_known, train_was_framed;
  logic [SER_RATIO-1:0] train_low_mask;
  assign train_state_known = training_checked && train_prev_checked &&
      !test_opens;
  always_ff @(posedge clk) begin
    if (word_valid) begin
      train_start_was_late <= train_start_now &&
          32'(train_start_ui) > SER_RATIO - 5;
      train_was_framed <= test_framed;
    end
  end

  // 8 UI ahead of the start, as far as they are in the last word
  assign train_low_mask =
      SER_RATIO'(((SER_RATIO+8)'(8'hFF) << train_from_ui) >> 8);

  assert_mainband_rx_aligner_h_judged: assert property (
      test_framed |-> !training_checked
  );

  assert_mainband_rx_aligner_h_marks: assert property (
      (!train_offset_known || train_prev_checked) && (!train_start_waits ||
          train_start_behind) &&
      !(training_checked && !test_opens && start_waits && train_was_framed) &&
      !(has_prev_word && train_was_framed && train_start_behind)
  );

  assert_mainband_rx_aligner_h_waits: assert property (
      train_state_known |-> start_waits == train_start_waits
  );

  assert_mainband_rx_aligner_h_place: assert property (
      start_waits && !train_was_framed |-> offset != '0 && has_prev_word &&
        prev_valid_bits[-offset] && (prev_valid_bits & train_low_mask) == '0
  );

  assert_mainband_rx_aligner_h_first: assert property (first_open |->
    prev_valid_bits[SER_RATIO-1] && !(train_state_known &&
        train_first_group_done) &&
    (!train_state_known || prev_noisy || train_start_was_late));

  cover_mainband_rx_aligner_held_test_loses_start: cover property (
      train_holds && test_running && train_first_group_done && |train_starts &&
          !train_start_now &&
        word_valid
  );

  // Next burst starts in the word in which the last one ends, at a new
  // phase
  cover_mainband_rx_aligner_next_burst_same_word: cover property (
      train_holds && test_running && train_start_now &&
          32'(train_place) == EARLY_UI &&
      32'(train_start_ui) == LATE_UI ##1 word_start[->1]
  );

  cover_mainband_rx_aligner_hunt_moves_word: cover property (
      train_hunts && word_moved && word_valid
  );

  cover_mainband_rx_aligner_hunt_start_after_silence: cover property (
      train_hunts && train_start_waits && word_valid && !word_moved &&
          train_from_ui != train_end_ui
  );

  // Short first word that is output at once, one that just fits and one that
  // waits for its last UI
  if (GROUPS_PER_WORD > 1) begin : g_short
    localparam int HALF = SER_RATIO / 2;

    cover_mainband_rx_aligner_short_word_fits: cover property (
        train_holds && train_start_now && train_start_fits &&
            32'(train_start_ui) == EARLY_UI &&
        32'(test_first_ui) == HALF
        ##1 word_valid && train_holds && 32'(train_place) == EARLY_UI + HALF
    );

    cover_mainband_rx_aligner_short_word_just_fits: cover property (
        word_start && train_start_now && 32'(train_start_ui) == SER_RATIO - 8 &&
        32'(test_first_ui) == 8
    );

    cover_mainband_rx_aligner_short_word_waits: cover property (
        train_start_now && 32'(train_start_ui) == SER_RATIO - 7 &&
            32'(test_first_ui) == 8
        ##1 word_start ##1 word_valid && 32'(train_place) == 1
    );
  end

  cover_mainband_rx_aligner_train_late_start: cover property (
      train_offset_known && train_start_now && 32'(train_start_ui) == LATE_UI
  );

  // Tail of the last burst, then a new burst
  cover_mainband_rx_aligner_train_tail_then_burst: cover property (
      train_offset_known && word_valid && !active && !train_start_now &&
          out_vld != '0 && !word_start
      ##[1:$] word_start && 32'(train_place) == EARLY_UI
  );

  ////////////
  // Covers //
  ////////////
  // The Link corrupts the first transfer of an Active, and a later one
  cover_mainband_rx_aligner_bad_first_group: cover property (
      corrupt_now && active && !seen_data && |(in_group_data & ~in_group_legal)
  );

  cover_mainband_rx_aligner_bad_later_group: cover property (
      corrupt_now && active && seen_data && |(in_group_data & ~in_group_legal)
  );

  // First group that is read two UI late causes an error only with a later
  // group
  cover_mainband_rx_aligner_late_framing_error: cover property (
      wrong_byte_seen && !error_in_active && out_framing_error
  );

  cover_mainband_rx_aligner_phase_0: cover property (
      tracking && hit && remote_phase == 0
  );

  cover_mainband_rx_aligner_phase_5: cover property (
      tracking && hit && remote_phase == 5
  );

  cover_mainband_rx_aligner_burst_in_active: cover property (
      active && burst_start
  );

  // Gap of one group inside a burst, for a word with room for it
  if (GROUPS_PER_WORD > 2) begin : g_gap_in_word
    cover_mainband_rx_aligner_one_group_gap: cover property (
        active && in_group_data[0] && !in_group_data[1] && in_group_data[2]
    );
  end

  // Burst that ends within its word, then idle
  if (GROUPS_PER_WORD > 1) begin : g_part_of_word
    cover_mainband_rx_aligner_short_burst: cover property (
        active &&
            in_group_data == GROUPS_PER_WORD'((1 << GROUPS_PER_WORD / 2) - 1) ##1
        word_valid && in_group_data == '0
    );
  end

  cover_mainband_rx_aligner_back_to_back: cover property (
      active && &in_group_data ##1 &in_group_data
  );

  cover_mainband_rx_aligner_same_grid_after_idle: cover property (
      active && seen_data && idle_tail == 2'd2 && |in_group_data && !off_grid
  );

  cover_mainband_rx_aligner_off_grid: cover property (
      off_grid && |in_group_data
  );

  // Group tracked to the output in a later Active, at a new phase
  cover_mainband_rx_aligner_relock_new_phase: cover property (
      active ##1 !active
          ##[1:$] active && !active_q && remote_phase != locked_phase_q ##[1:$]
      tracking && hit
  );

endmodule

bind MainbandRxAlignerView mainband_rx_aligner_fv u_fv (
  .test_elsewhere(u_bursts.on || u_first.on),
  .remote_phase(), .tracked_lane(), .picked_group(), .pick_now(),
      .picked_group_sent(),
  .idle_run(dut.idleRun), .open_burst(dut.activeRise),
  .start_waits(dut.startWaits), .first_open(dut.inFirstGroup),
  .place_moved(dut.wordMoved),
  .kept_vld(dut.prevValid),
  .kept_data({
    dut.prevData_15, dut.prevData_14, dut.prevData_13, dut.prevData_12,
    dut.prevData_11, dut.prevData_10, dut.prevData_9, dut.prevData_8,
    dut.prevData_7, dut.prevData_6, dut.prevData_5, dut.prevData_4,
    dut.prevData_3, dut.prevData_2, dut.prevData_1, dut.prevData_0}), .*);

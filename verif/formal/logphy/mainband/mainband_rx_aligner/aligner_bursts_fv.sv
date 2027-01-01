// Checks the RX aligner in a test with a known pattern and with wrong UI of
// Valid. Wrong UI must neither hide the start of a burst nor create a false
// one.

module aligner_bursts_fv
  import verif_cfg_pkg::*;
#(
  // Set with the real pattern_reader, which proves what is otherwise assumed of
  // it
  parameter bit READER_IS_DUT = 1'b0,
  localparam int WORD_UI = SER_RATIO,
  localparam int LANE_INDEX_WIDTH = $clog2(N_LANES)
) (
  input logic clk,
  input logic rst,
  input logic word_valid,
  input logic active,
  input logic [N_LANES*WORD_UI-1:0] in_data,
  input logic [WORD_UI-1:0] in_vld,
  input logic [N_LANES*WORD_UI-1:0] out_data,
  input logic [WORD_UI-1:0] out_vld,
  input logic word_start,

  // UI ahead of the first burst weren't idle
  input logic start_crowded,

  // Low once the test has ended
  input logic open,
  input logic test_opens,
  input logic test_continuous,
  input logic test_running,
  input logic test_ending,
  input logic [$clog2(WORD_UI)-1:0] test_first_ui,
  input logic test_framed,
  input logic test_bursts,
  input logic test_one_group,
  input logic test_one_comes,
  input logic test_two_left,
  input logic [2:0] test_idle_ui,
  input logic [LANE_INDEX_WIDTH-1:0] tracked_lane,

  // High while such a test is open, as the rules here then judge it. A test may
  // remain open in Active, where it has no effect.
  output logic on,

  // Left unconnected, so the formal tool may pick any value. The counts are the
  // request of software, and the others are the choices of the remote in
  // burst_remote_model.
  input logic [15:0] burst_count,
  input logic [15:0] iteration_count,
  input logic [15:0] idle_count,
  input logic begins,
  input logic [$clog2(WORD_UI)-1:0] first_burst_ui,
  input logic [WORD_UI-1:0] wrong,
  input logic [16:0] next_gap_ui
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  //////////////////////////
  // Pattern reader state //
  //////////////////////////
  logic on_q;
  assign on = test_framed && !active && open && (test_opens || on_q);
  always_ff @(posedge clk) on_q <= !rst && on;

  // rx_test_grid_props has the rules that hold while the test is open
  property p_opened;
    test_opens && test_framed ##1 !test_opens |-> test_continuous;
  endproperty

  // LTSM opens no test in Active. The last test before it is in LINKSPEED
  // and has no bursts, and mainband_rx_aligner_fv covers the change of the Link
  // to Active.
  property p_not_active;
    !(test_bursts && open && active);
  endproperty

  assume_aligner_bursts_tracked_lane_fixed: assume property (
      $stable(tracked_lane)
  );
  property p_request;
    on && !test_opens |-> $stable(burst_count) && $stable(iteration_count) &&
                          $stable(idle_count);
  endproperty
  property p_count;
    on |-> burst_count != '0 && burst_count[2:0] == '0 &&
           (test_bursts ? iteration_count != '0 : iteration_count == 16'd1) &&
           32'(test_first_ui) == 32'(burst_count) % WORD_UI;
  endproperty
  property p_one_group;
    on |-> test_one_group == (burst_count == 16'd8);
  endproperty
  property p_idle;
    test_bursts && open && !test_opens |-> test_idle_ui == idle_count[2:0];
  endproperty

  // Counts the words of a burst from the marked one, and the bursts that have
  // ended
  logic [15:0] burst_words, word_in_burst, word_in_burst_now, bursts_over,
      bursts_over_now;
  logic burst_seen, within_burst, burst_starts, word_counts;
  assign burst_words = 16'((17'(burst_count) + 17'(WORD_UI - 1)) / WORD_UI);
  assign within_burst = burst_seen && word_in_burst < burst_words;
  assign bursts_over_now = test_opens ? '0 : bursts_over;
  assign burst_starts = word_start && (test_opens || !burst_seen ||
    test_bursts && !within_burst && bursts_over < iteration_count);
  assign word_counts = word_valid && (burst_starts ||
      burst_seen && !test_opens);
  assign word_in_burst_now = test_opens || burst_starts ? '0 : word_in_burst;
  always_ff @(posedge clk) begin
    if (rst) begin
      {burst_seen, word_in_burst, bursts_over} <= '0;
    end else begin
      burst_seen <= !test_opens && burst_seen || burst_starts && word_valid;
      word_in_burst <= word_in_burst_now + 16'(word_counts &&
          word_in_burst_now != '1);
      bursts_over <= bursts_over_now + 16'(word_counts &&
          word_in_burst_now + 1'b1 == burst_words);
    end
  end
  property p_running;
    on && !test_opens |->
        test_running == (test_bursts ? within_burst : burst_seen);
  endproperty
  property p_ending;
    on && !test_opens |->
      test_ending == (test_bursts &&
                      (within_burst ?
                          word_in_burst + 1'b1 == burst_words :
                          burst_words == 16'd1));
  endproperty

  property p_one_comes;
    test_bursts && open && !test_opens |->
      test_one_comes ==
          (17'(bursts_over) + 17'(within_burst) < 17'(iteration_count));
  endproperty
  property p_two_left;
    test_bursts && open && !test_opens |->
      test_two_left == (17'(bursts_over) + 17'd1 < 17'(iteration_count));
  endproperty

  if (READER_IS_DUT) begin : g_real
    assert_aligner_bursts_opened: assert property (p_opened);

    assert_aligner_bursts_not_active: assert property (p_not_active);

    assert_aligner_bursts_request_held: assert property (p_request);

    assert_aligner_bursts_burst_count_legal: assert property (p_count);

    assert_aligner_bursts_one_group: assert property (p_one_group);

    assert_aligner_bursts_idle_count_known: assert property (p_idle);

    assert_aligner_bursts_running: assert property (p_running);

    assert_aligner_bursts_ending: assert property (p_ending);

    assert_aligner_bursts_one_comes: assert property (p_one_comes);

    assert_aligner_bursts_two_left: assert property (p_two_left);
  end else begin : g_free
    assume_aligner_bursts_opened: assume property (p_opened);

    assume_aligner_bursts_not_active: assume property (p_not_active);

    assume_aligner_bursts_request_held: assume property (p_request);

    assume_aligner_bursts_burst_count_legal: assume property (p_count);

    assume_aligner_bursts_one_group: assume property (p_one_group);

    assume_aligner_bursts_idle_count_known: assume property (p_idle);

    assume_aligner_bursts_running: assume property (p_running);

    assume_aligner_bursts_ending: assume property (p_ending);

    assume_aligner_bursts_one_comes: assume property (p_one_comes);

    assume_aligner_bursts_two_left: assume property (p_two_left);
  end

  //////////////////
  // Remote model //
  //////////////////
  logic [15:0] nth_now;
  logic [16:0] gap_now;
  logic [WORD_UI-1:0] in_burst, in_first_word, word_ends;
  logic [16:0] near;
  logic ahead, unsure;
  burst_remote_model #(.S(WORD_UI)) u_remote (
    .clk, .rst, .opens(test_opens), .on, .word(word_valid), .valid_ui(in_vld),
    .ui(burst_count), .asked(iteration_count), .idle(idle_count), .begins,
    .first_burst_ui, .wrong, .noisy(1'b0), .next_gap_ui, .runs_now(), .runs(),
        .nth_now,
    .gap_now, .early(), .in_burst, .last(), .in_first_word, .word_ends,
    .place(), .near,
    .ahead, .unsure);

  // First frame of Valid shows where the first burst starts
  assume_aligner_bursts_first_start_known: assume property (
      on && word_valid |-> !unsure
  );

  //////////////////
  // Output words //
  //////////////////
  // A word is output with the raw word that contains its last UI, as the clock
  // of the remote may stop before the next one. `ends_at` is that UI.
  logic [WORD_UI-1:0] prev_valid_bits, prev_tracked_data, tracked_data;
  assign tracked_data = in_data[tracked_lane*WORD_UI +: WORD_UI];
  always_ff @(posedge clk) begin
    if (rst) {prev_valid_bits, prev_tracked_data} <= '0;
    else if (word_valid) begin
      {prev_valid_bits, prev_tracked_data} <= {in_vld, tracked_data};
    end
  end
  logic [$clog2(WORD_UI)-1:0] ends_at;
  always_comb begin
    ends_at = '0;
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      if (word_ends[ui_index]) ends_at = ($clog2(WORD_UI))'(ui_index);
    end
  end
  logic leaves, is_first_burst, at_once;
  logic [31:0] burst_size, mask_from_ui;
  logic [WORD_UI-1:0] mask, wanted_valid, wanted_data;
  assign leaves = on && word_valid && word_ends != '0;
  assign is_first_burst = in_first_word[ends_at];
  assign burst_size = is_first_burst &&
      test_first_ui != '0 ? 32'(test_first_ui) : WORD_UI;

  // Start of the word, counted from the start of the previous raw word
  assign mask_from_ui = WORD_UI + 32'(ends_at) + 1 - burst_size;
  assign at_once = is_first_burst && mask_from_ui >= WORD_UI;
  assign mask = {WORD_UI{1'b1}} >> (WORD_UI - burst_size);
  assign wanted_valid = WORD_UI'({in_vld,
      prev_valid_bits} >> mask_from_ui) & mask;
  assign wanted_data = WORD_UI'({tracked_data,
      prev_tracked_data} >> mask_from_ui) & mask;

  assert_aligner_bursts_one_word_per_raw_word: assert property (
      on && word_valid |-> $onehot0(word_ends)
  );

  // First word of each burst is marked, and no other word
  assert_aligner_bursts_first_word_marked: assert property (
      on |-> word_start == (leaves && is_first_burst)
  );

  // UI that such a test may have wrong ahead of its first burst are too few
  // to count as anything but idle
  assert_aligner_bursts_not_crowded: assert property (
      leaves && is_first_burst && (test_opens || !burst_seen) |-> !start_crowded
  );

  // Output words are complete from the first UI of the burst. The UI after
  // a short first word aren't checked.
  assert_aligner_bursts_valid_out: assert property (
      leaves |-> (out_vld & mask) == wanted_valid
  );

  assert_aligner_bursts_data_out: assert property (
      leaves |->
          (out_data[tracked_lane*WORD_UI +: WORD_UI] & mask) == wanted_data
  );

  ////////////
  // Covers //
  ////////////
  // Start of a later burst
  logic later;
  assign later = leaves && is_first_burst && nth_now != '0;

  // Bursts of one word. One is output late, and the next starts after it in the
  // same raw word.
  logic next_behind;
  assign next_behind = leaves && is_first_burst && !at_once &&
      burst_words == 16'd1 &&
    nth_now + 16'd1 < iteration_count &&
        32'(ends_at) + 1 + 32'(gap_now) < WORD_UI;
  for (genvar k = 0; k < 8; k++) begin : g_idle
    cover_aligner_bursts_later_burst: cover property (
        later && idle_count[2:0] == 3'(k) && word_start
    );
    for (genvar p = 0; p < 8; p++) begin : g_place
      cover_aligner_bursts_next_behind: cover property (
          next_behind && idle_count[2:0] == 3'(k) && ends_at[2:0] == 3'(p)
          ##1 later
      );
    end
  end

  cover_aligner_bursts_no_idle: cover property (
      later && idle_count == '0 && word_start
  );

  // First burst with a wrong UI in its first frame and with one ahead of
  // it, and the start of a Continuous pattern with a wrong UI
  if (WORD_UI > 8) begin : g_first
    cover_aligner_bursts_first_burst: cover property (
        leaves && is_first_burst && nth_now == '0 && at_once && word_start &&
          near[12:8] != '0
    );

    cover_aligner_bursts_wrong_ahead_of_first: cover property (
        on && ahead ##[0:2] leaves && is_first_burst && nth_now == '0
    );

    cover_aligner_bursts_continuous: cover property (
        leaves && is_first_burst && !test_bursts && near[12:8] != '0 && word_start
        ##1 leaves
    );
  end

  // Continuous pattern of one frame, with a wrong UI in the frame and ahead
  // of it
  if (WORD_UI > 8) begin : g_one_frame
    cover_aligner_bursts_one_frame: cover property (
        leaves && !test_bursts && burst_count == 16'd8 && near[15:8] != '0 &&
          word_start
    );

    cover_aligner_bursts_one_frame_ahead: cover property (
        leaves && !test_bursts && burst_count == 16'd8 && near[7:0] != '0 &&
          word_start
    );

    // Remote sends more frames after it, as the length in the state of the
    // remote is different
    cover_aligner_bursts_one_frame_on: cover property (
        leaves && !test_bursts && burst_count == 16'd8 && near[15:8] != '0 &&
          word_start && 32'(ends_at) == 7 && in_vld[15:8] == 8'h0F
    );
  end

  // A later burst whose first word waits for the next raw word, which needs a
  // word that is short or starts late
  cover_aligner_bursts_later_burst_waits: cover property (later && !at_once);

  // A later burst whose first UI is wrong
  cover_aligner_bursts_first_wrong: cover property (
      later && at_once && wrong[mask_from_ui - WORD_UI] &&
          wanted_valid[7:0] == 8'h0E
  );

  // Single wrong UI in the idle between two bursts
  cover_aligner_bursts_idle_wrong: cover property (
      on && word_valid && nth_now != '0 && nth_now < iteration_count &&
        |(wrong & ~in_burst) ##1 later
  );

  // Idle that is too short because the clock stopped in it, and one that is
  // too long because the PHY filled it up
  cover_aligner_bursts_shorter_idle: cover property (
      on && word_valid && gap_now < 17'(idle_count) ##[1:3] later
  );

  cover_aligner_bursts_longer_idle: cover property (
      on && word_valid && gap_now > 17'(idle_count) ##[1:3] later
  );

  // Burst of three words
  cover_aligner_bursts_three_word_burst: cover property (
      leaves && is_first_burst && burst_words == 16'd3 && nth_now != '0 ##1 leaves
          ##1
      leaves && test_ending
  );

endmodule

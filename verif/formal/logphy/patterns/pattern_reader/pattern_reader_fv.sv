// Checks the pattern reader's pass or fail result for each Lane against a UI by
// UI model of pattern comparison and error counting.

module pattern_reader_fv
  import verif_cfg_pkg::*;
(
  input logic clk,
  input logic rst,
  input logic req_valid,
  input logic req_ready,
  input logic [1:0] req_type,
  input logic req_aggregate,
  input logic [15:0] req_threshold,
  input logic req_consecutive,
  input logic req_burst,

  // UI of the pattern, or of each burst in Burst mode. 0 if the length is
  // unknown.
  input logic [15:0] req_ui,

  // Iteration Count of the request
  input logic [15:0] req_iterations,

  // Idle Count between bursts, modulo 8
  input logic [2:0] req_idle_ui,
  input logic done,
  input logic resp_valid,
  input logic resp_ready,
  input logic [N_LANES-1:0] resp_lanes,
  input logic resp_aggregate,
  input logic resp_valid_lane,
  input logic verdict_final,
  input logic [2:0] remote_func_lanes,
  input logic [N_LANES-1:0] lane_mask,
  input logic [3:0] words_in_phy,
  input logic in_valid,
  input logic [N_LANES*SER_RATIO-1:0] in_data,
  input logic [SER_RATIO-1:0] in_vld,

  // Valid Lane ahead of the aligner
  input logic [SER_RATIO-1:0] in_raw,

  // First word of a burst, as marked by the aligner
  input logic in_start,

  // UI ahead of the burst were not idle
  input logic in_crowded,

  // Word is not contiguous with the previous one
  input logic in_moved,

  // What the open test requires of the aligner's word offset
  input logic grid_hunt,
  input logic grid_held,
  input logic grid_continuous,
  input logic grid_running,
  input logic grid_ending,

  // UI in the first word of a burst, or 0 for a full word
  input logic [$clog2(SER_RATIO)-1:0] grid_first_ui,
  input logic grid_opens,

  // Known properties of the pattern, which are where it has no gap and, for
  // bursts, the idle between them
  input logic grid_one_group,
  input logic grid_one_comes,
  input logic grid_two_left,
  input logic grid_framed,
  input logic grid_bursts,
  input logic [2:0] grid_idle_ui,
  input logic [SER_RATIO-1:0] in_clkp,
  input logic [SER_RATIO-1:0] in_clkn,
  input logic [SER_RATIO-1:0] in_trk,
  input logic [N_LANES*SER_RATIO-1:0] lfsr_pattern,
  input logic lfsr_increment,
  input logic [$clog2(SER_RATIO/8+1)-1:0] lfsr_groups,
  input logic lfsr_reset
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam int LANE_COUNT = N_LANES;
  localparam int WORD_UI = SER_RATIO;
  localparam logic [1:0] TYPE_CLOCK_REPAIR = 2'd0, TYPE_VALTRAIN = 2'd1,
      TYPE_PER_LANE_ID = 2'd2,
                         TYPE_LFSR = 2'd3;
  localparam logic [4:0] PASSING_RUN_LENGTH = 5'd16;

  // One Valid frame is 8 UI, so only words of whole frames are supported
  if (WORD_UI % 8 != 0) begin : g_word_size_check
    initial begin
      $error(
          "pattern_reader_fv needs words of whole groups of Valid");
    end
  end

  localparam logic [WORD_UI-1:0] VALTRAIN_WORD = {(WORD_UI/8){8'h0F}};

  // 16 clock cycles and 16 UI low, first UI in bit 0. A word starts only at
  // multiples of the greatest common divisor of the pattern length and the word
  // size.
  localparam int CLOCK_PATTERN_UI = 48;
  function automatic int greatest_common_divisor(int dividend, int divisor);
    while (dividend % divisor != 0) begin
      int remainder;
      remainder = dividend % divisor;
      dividend = divisor;
      divisor = remainder;
    end
    return divisor;
  endfunction
  localparam int CLOCK_START_STEP_UI = greatest_common_divisor(CLOCK_PATTERN_UI,
      WORD_UI);
  localparam int CLOCK_START_COUNT = CLOCK_PATTERN_UI / CLOCK_START_STEP_UI;
  localparam int CLOCK_START_WIDTH = $clog2(CLOCK_START_COUNT);
  localparam logic [CLOCK_PATTERN_UI-1:0] CLOCK_REPAIR_PATTERN =
      48'h0000_5555_5555;
  typedef logic [CLOCK_START_COUNT-1:0][5:0] clock_start_list_t;

  // Start of each word within the pattern
  function automatic clock_start_list_t clock_start_list();
    for (int p = 0; p < CLOCK_START_COUNT; p++) begin
      clock_start_list[p] = 6'((p * WORD_UI) % CLOCK_PATTERN_UI);
    end
  endfunction
  localparam clock_start_list_t CLOCK_STARTS = clock_start_list();
  function automatic logic is_clock_word_start(logic [5:0] start_sum);
    is_clock_word_start = 1'b0;
    for (int p = 0; p < CLOCK_START_COUNT; p++) begin
      is_clock_word_start |= start_sum == CLOCK_STARTS[p];
    end
  endfunction
  localparam logic [CLOCK_START_WIDTH-1:0] CLOCK_START_LAST =
      CLOCK_START_WIDTH'(CLOCK_START_COUNT - 1);

  // Words of the longest pattern, plus one
  localparam int WORD_COUNT_WIDTH = 17 - $clog2(WORD_UI);

  function automatic logic [15:0] lane_id_value(int lane);
    return {4'b1010, 8'(lane), 4'b1010};
  endfunction

  function automatic logic [LANE_COUNT-1:0] active_lane_mask(logic [2:0] code);
    case (code)
      3'b001: return LANE_COUNT'(16'h00FF);
      3'b010: return LANE_COUNT'(16'hFF00);
      3'b011: return LANE_COUNT'(16'hFFFF);
      3'b100: return LANE_COUNT'(16'h000F);
      3'b101: return LANE_COUNT'(16'h00F0);
      default: return '0;
    endcase
  endfunction

  ////////////////////////////////
  // Window and handshake model //
  ////////////////////////////////
  logic req_accepted;
  assign req_accepted = req_valid;

  logic test_window_q, verdict_pending, pattern_seen, is_aggregate,
      is_consecutive, is_burst;
  logic [1:0] test_type, test_type_now;
  logic [15:0] test_threshold;
  logic is_data_pattern, is_data_pattern_now, valid_is_idle, word_is_gap,
      pattern_word;
  assign is_data_pattern = test_type == TYPE_PER_LANE_ID ||
      test_type == TYPE_LFSR;

  // Spec has no preamble, so after a stopped clock the first remote word
  // may arrive on the edge that opens the window. The settings of the request
  // apply to that word.
  assign test_type_now = req_accepted ? req_type : test_type;
  assign is_data_pattern_now = test_type_now == TYPE_PER_LANE_ID ||
      test_type_now == TYPE_LFSR;

  // Valid word of zeros is idle. Idle ahead of the pattern is not part of the
  // test, and neither are the last words of an earlier burst. A remote die may
  // gate its clock 16 UI after a burst, and those words leave the PHY only when
  // the clock restarts. The test begins with the first word of a burst.
  //
  // Continuous pattern has no gap, and both ends step on every UI. So a later
  // idle word is a word that lost its Valid, and it is compared. The pattern
  // also ends after Burst Count UI, "the number of UI of transmission".
  //
  // Burst is Burst Count UI from its first UI, and only the idle between
  // bursts is a gap. With an unknown length every idle word is a gap.
  //
  // Valid alone cannot mark the start of a pattern, since one wrong UI would be
  // enough for a start. So a word belongs to a pattern of known length only if
  // the aligner marks a start and bursts of the Iteration Count are still
  // expected. If the length is not a multiple of a word, the short word comes
  // first.
  assign valid_is_idle = test_type_now != TYPE_CLOCK_REPAIR && in_vld == '0;

  // Words of the pattern ahead of the current word, per burst in Burst mode,
  // and whether the current word lies inside the known length. The first word
  // may be short, because the remote clock may stop too early for a short last
  // word. A run of 16 passes anywhere, so consecutive mode uses no length.
  logic [15:0] pattern_length_ui_q, pattern_length_ui;
  logic [WORD_COUNT_WIDTH-1:0] word_in_burst, word_in_burst_now,
      burst_length_words;
  logic is_in_burst, is_burst_now, is_consecutive_now, is_short_first_word;
  logic [WORD_UI-1:0] sent_ui_mask;
  assign is_burst_now = req_accepted ? req_burst : is_burst;
  assign pattern_length_ui = !req_accepted ?
      pattern_length_ui_q : req_consecutive ? '0 : req_ui;
  assign burst_length_words =
      WORD_COUNT_WIDTH'((17'(pattern_length_ui) + 17'(WORD_UI - 1)) / WORD_UI);
  assign is_in_burst = pattern_seen && word_in_burst < burst_length_words;
  assign word_in_burst_now = req_accepted ||
      is_burst && pattern_seen && in_start && !is_in_burst &&
                          (pattern_length_ui_q == '0 ||
                              more_bursts_expected) ? '0 : word_in_burst;
  assign is_consecutive_now = req_accepted ? req_consecutive : is_consecutive;
  assign is_short_first_word = pattern_length_ui % WORD_UI != 0 &&
      word_in_burst_now == '0;
  assign sent_ui_mask = is_short_first_word ?
      WORD_UI'((33'd1 << (pattern_length_ui % WORD_UI)) - 33'd1) : '1;

  // Valid is undriven in MBINIT ahead of the Valid test, so noise can hide the
  // start, and the test accepts any word. The Lane ID test does the same, as a
  // run of Lane IDs passes at any position.
  logic is_hunting;
  assign is_hunting = test_window_q && !req_accepted && is_consecutive &&
      (test_type == TYPE_VALTRAIN || test_type == TYPE_PER_LANE_ID);

  // Bursts requested by the test and bursts completed
  logic [15:0] bursts_requested, bursts_completed;
  logic has_known_length, has_known_burst_length, more_bursts_expected;
  assign has_known_length = pattern_length_ui != '0;
  assign has_known_burst_length = is_burst_now && has_known_length;
  assign more_bursts_expected = req_accepted || !pattern_seen ||
      is_burst && bursts_completed < bursts_requested;
  assign word_is_gap = test_type_now == TYPE_CLOCK_REPAIR ? 1'b0 :
    has_known_length ? !(in_start && more_bursts_expected) && (req_accepted ||
        !is_in_burst) :
    (req_accepted || !pattern_seen) && !in_start && !is_hunting ||
      valid_is_idle && (req_accepted || !pattern_seen ||
          is_burst && !is_in_burst);
  assign pattern_word = (test_window_q ||
      req_accepted) && in_valid && !word_is_gap;

  always_ff @(posedge clk) begin
    if (rst) begin
      test_window_q <= 1'b0;
      verdict_pending <= 1'b0;
      pattern_seen <= 1'b0;
    end else if (req_accepted) begin
      test_window_q <= 1'b1;
      verdict_pending <= 1'b0;
      pattern_seen <= pattern_word;
      test_type <= req_type;
      is_aggregate <= req_aggregate;
      is_consecutive <= req_consecutive;
      is_burst <= req_burst;
      test_threshold <= req_consecutive ?
          16'(PASSING_RUN_LENGTH) : req_threshold;
    end else begin
      if (pattern_word) pattern_seen <= 1'b1;
      if (test_window_q && done) begin
        test_window_q <= 1'b0;
        verdict_pending <= 1'b1;
      end else if (verdict_pending && resp_ready) begin
        verdict_pending <= 1'b0;
      end
    end
  end

  always_ff @(posedge clk) begin
    if (rst) begin
      {word_in_burst, pattern_length_ui_q} <= '0;
    end else begin
      pattern_length_ui_q <= pattern_length_ui;

      // Word that arrives with done is too late for the compare
      word_in_burst <=
          pattern_word && (req_accepted || !done) && word_in_burst_now != '1 ?
          word_in_burst_now + 1'b1 : word_in_burst_now;
    end
  end

  // Result uses the Lane map and mask of the window. The LTSM may change
  // both after the window.
  logic [2:0] test_lane_map_q, test_lane_map;
  logic [LANE_COUNT-1:0] test_lane_mask_q, test_lane_mask;
  always_ff @(posedge clk) begin
    if (rst) begin
      test_lane_map_q <= 3'b011;
      test_lane_mask_q <= '0;
    end else if (req_accepted) begin
      test_lane_map_q <= remote_func_lanes;
      test_lane_mask_q <= lane_mask;
    end
  end
  assign test_lane_map = req_accepted ? remote_func_lanes : test_lane_map_q;
  assign test_lane_mask = req_accepted ? lane_mask : test_lane_mask_q;

  // One slot for each Lane, slot LANE_COUNT for Valid beside data Lanes, and
  // one for the aggregate, as "Lane errors are ORed to generate a module-level
  // error". Per Lane results exist in both modes.
  localparam int AGGREGATE_SLOT = LANE_COUNT + 1;
  logic [LANE_COUNT-1:0] mapped_lanes, masked_lanes, masked_lanes_now;
  logic [AGGREGATE_SLOT:0] slot_tested;
  assign mapped_lanes = active_lane_mask(test_lane_map);
  assign masked_lanes = is_data_pattern ? test_lane_mask : '0;
  assign masked_lanes_now = is_data_pattern_now ? test_lane_mask : '0;
  always_comb begin
    slot_tested[LANE_COUNT] = is_data_pattern;
    slot_tested[AGGREGATE_SLOT] = is_aggregate;
    for (int l = 0; l < LANE_COUNT; l++) begin
      case (test_type)
        TYPE_CLOCK_REPAIR: slot_tested[l] = l < 3;
        TYPE_VALTRAIN: slot_tested[l] = l == 0;
        default: slot_tested[l] = mapped_lanes[l] && !masked_lanes[l];
      endcase
    end
  end

  /////////////
  // Compare //
  /////////////
  logic clock_word;
  logic [2:0][WORD_UI-1:0] clock_lanes;
  assign clock_word = pattern_word && test_type_now == TYPE_CLOCK_REPAIR;
  assign clock_lanes = {in_trk, in_clkn, in_clkp};

  // Position in the Lane ID at the start of the word, since a word of 8 UI
  // holds half an ID. Each burst starts with a whole ID. A consecutive test has
  // no known start, so its first word counts as one.
  localparam int LANE_ID_UI = 16;
  logic [3:0] id_start_ui, piped_id_start_ui;
  if (WORD_UI % LANE_ID_UI == 0) begin : g_whole_ids
    assign id_start_ui = '0;
  end else begin : g_part_ids
    logic [3:0] next_id_start_ui;
    assign id_start_ui = req_accepted ||
        has_known_length && word_in_burst_now == '0 ? '0 : next_id_start_ui;
    always_ff @(posedge clk) begin
      if (rst) begin
        next_id_start_ui <= '0;
      end else begin
        next_id_start_ui <= pattern_word &&
            test_type_now == TYPE_PER_LANE_ID ?
            id_start_ui + 4'($countones(sent_ui_mask)) :
                                                 id_start_ui;
      end
    end
  end
  function automatic logic [WORD_UI-1:0] lane_id_word(
      int lane, logic [3:0] from);
    logic [15:0] id;
    id = lane_id_value(lane);
    for (int i = 0; i < WORD_UI; i++) lane_id_word[i] = id[from + 4'(i)];
  endfunction

  // Mismatches per slot. VALTRAIN uses slot 0 for Valid. Beside data Lanes,
  // Valid carries VALTRAIN in its own slot. A data Lane is judged on its own
  // UI, with or without Valid.
  logic [WORD_UI-1:0] mismatches[LANE_COUNT+1];
  logic [WORD_UI-1:0] any_mismatches;

  // ID spans two Valid frames, so an ID may also start in the second frame
  // of the assumed position. A UI that was not sent counts as wrong.
  logic [WORD_UI-1:0] late_mismatches[LANE_COUNT];
  always_comb begin
    for (int l = 0; l < LANE_COUNT; l++) begin
      late_mismatches[l] = in_data[l*WORD_UI +: WORD_UI] ^ lane_id_word(l,
          id_start_ui + 4'd8) | ~sent_ui_mask;
    end
  end
  always_comb begin
    mismatches[LANE_COUNT] = is_data_pattern_now ?
        (in_vld ^ VALTRAIN_WORD) & sent_ui_mask : '0;
    any_mismatches = mismatches[LANE_COUNT];
    for (int l = 0; l < LANE_COUNT; l++) begin
      mismatches[l] = '0;
      case (test_type_now)
        TYPE_CLOCK_REPAIR: ;  // has its own counts below
        TYPE_VALTRAIN: begin
          if (l == 0) mismatches[l] = in_vld ^ VALTRAIN_WORD;
        end
        TYPE_PER_LANE_ID: begin
          if (mapped_lanes[l] && !masked_lanes_now[l]) begin
            mismatches[l] = in_data[l*WORD_UI +: WORD_UI] ^ lane_id_word(l,
                id_start_ui);
          end
        end
        default: begin
          if (mapped_lanes[l] && !masked_lanes_now[l]) begin
            mismatches[l] =
                in_data[l*WORD_UI +: WORD_UI] ^
                lfsr_pattern[l*WORD_UI +: WORD_UI];
          end
        end
      endcase
      mismatches[l] &= sent_ui_mask;
      any_mismatches |= mismatches[l];
    end
  end

  // Moved word, or a new start in a pattern without gaps, means that UI are
  // missing. A run of 16 continues across bursts, but not from words ahead of
  // the test's first burst, which belong to the previous test.
  logic burst_start_seen, run_continues;
  assign run_continues = is_burst && burst_start_seen;
  always_ff @(posedge clk) begin
    if (rst || req_accepted) burst_start_seen <= 1'b0;
    else if (in_valid && in_start) burst_start_seen <= 1'b1;
  end

  // Counts are one cycle later than the word. A restart drops the word in
  // the pipe and counts the new one.
  logic piped_valid, piped_moved, piped_run_broken;
  logic [WORD_UI-1:0] piped_mismatches[AGGREGATE_SLOT+1];
  logic [WORD_UI-1:0] piped_late_mismatches[LANE_COUNT];
  logic count_word;
  assign count_word = piped_valid && !req_accepted;

  // Clock repair and Valid repair have their own models below
  logic is_valtrain_test, is_repair_test;
  assign is_valtrain_test = test_type == TYPE_VALTRAIN && is_consecutive;
  assign is_repair_test = test_type == TYPE_CLOCK_REPAIR || is_valtrain_test;

  always_ff @(posedge clk) begin
    if (rst) begin
      piped_valid <= 1'b0;
    end else begin
      // Request in the same cycle as done keeps the window open, and its
      // first word counts
      piped_valid <= pattern_word && (req_accepted || !done);
      for (int l = 0; l <= LANE_COUNT; l++) begin
        piped_mismatches[l] <=
            mismatches[l];
      end
      piped_mismatches[AGGREGATE_SLOT] <= any_mismatches;
      piped_late_mismatches <= late_mismatches;
      piped_id_start_ui <= id_start_ui;
      piped_moved <= is_hunting && in_moved && in_valid;
      piped_run_broken <= is_hunting && in_valid && (in_moved ||
          in_start && !run_continues);
    end
  end

  ////////////
  // Counts //
  ////////////
  // Error count mode adds every wrong UI. Consecutive mode counts iterations
  // without an error in a row, up to 16. UI after the pattern do not count. The
  // count saturates far above the highest threshold of 65535, so 65536 errors
  // still fail.
  typedef logic [19:0] error_count_t;
  localparam error_count_t ERROR_COUNT_CAP = 20'h80000;
  error_count_t error_count [AGGREGATE_SLOT+1];
  logic [4:0] clean_iterations[AGGREGATE_SLOT+1];

  // ID that continues in the next word already has a wrong UI
  logic iteration_has_error[AGGREGATE_SLOT+1];

  // The same for IDs that start in the other frame
  logic is_searching_ids;
  logic [4:0] late_clean_iterations[LANE_COUNT];
  logic late_iteration_has_error[LANE_COUNT];
  logic [AGGREGATE_SLOT:0] late_run_meets;
  assign is_searching_ids = is_consecutive && test_type == TYPE_PER_LANE_ID;
  assign late_run_meets[AGGREGATE_SLOT:LANE_COUNT] = '0;
  logic word_counted;
  logic [AGGREGATE_SLOT:0] slot_passes;
  logic bursts_missing;

  always_ff @(posedge clk) begin
    if (rst || req_accepted) word_counted <= 1'b0;
    else if (count_word) word_counted <= 1'b1;
  end

  for (genvar l = 0; l <= AGGREGATE_SLOT; l++) begin : g_lane
    logic [$clog2(WORD_UI+1)-1:0] error_ui_in_word;
    error_count_t error_count_next, error_sum;
    logic [4:0] clean_iterations_next;
    logic iteration_has_error_next;
    assign error_ui_in_word =
        $bits(error_ui_in_word)'($countones(piped_mismatches[l]));
    assign error_sum = error_count[l] + error_count_t'(error_ui_in_word);
    assign error_count_next = error_count[l] >= ERROR_COUNT_CAP ||
        error_sum >= ERROR_COUNT_CAP ? ERROR_COUNT_CAP : error_sum;

    always_comb begin
      logic ends_iteration;

      // Missing UI end a run that has not reached 16
      clean_iterations_next = piped_run_broken &&
          clean_iterations[l] != PASSING_RUN_LENGTH ? '0 : clean_iterations[l];

      // Word holds whole VALTRAIN iterations. A Lane ID may begin in the
      // previous word, and is incomplete if UI are missing in between.
      iteration_has_error_next = l != LANE_COUNT && (iteration_has_error[l] ||
          piped_run_broken && piped_id_start_ui != '0);
      for (int i = 0; i < WORD_UI; i++) begin
        ends_iteration = l == LANE_COUNT ?
            i % 8 == 7 : piped_id_start_ui + 4'(i) == 4'd15;
        iteration_has_error_next = iteration_has_error_next ||
            piped_mismatches[l][i];
        if (ends_iteration) begin
          clean_iterations_next = clean_iterations_next == PASSING_RUN_LENGTH ?
              PASSING_RUN_LENGTH : iteration_has_error_next ?
              '0 : clean_iterations_next + 1'b1;
          iteration_has_error_next = 1'b0;
        end
      end
    end

    always_ff @(posedge clk) begin
      if (rst || req_accepted) begin
        error_count[l] <= '0;
        clean_iterations[l] <= '0;
        iteration_has_error[l] <= 1'b0;
      end else if (count_word && slot_tested[l] && !is_repair_test) begin
        if (is_consecutive) begin
          {clean_iterations[l],
          iteration_has_error[l]} <= {clean_iterations_next,
          iteration_has_error_next};
        end else begin
          error_count[l] <= error_count_next;
        end
      end
    end

    // Pass condition over all words so far, including the word in the pipe. A
    // window without a word fails.
    error_count_t error_count_now;
    logic [4:0] clean_iterations_now;
    assign error_count_now = count_word &&
        slot_tested[l] ? error_count_next : error_count[l];
    assign clean_iterations_now = count_word &&
        slot_tested[l] ? clean_iterations_next : clean_iterations[l];
    assign slot_passes[l] = (word_counted ||
        count_word) && !bursts_missing && !has_uncompared_ui &&
      (is_consecutive ? clean_iterations_now == PASSING_RUN_LENGTH ||
          late_run_meets[l] :
        error_count_now <= error_count_t'(test_threshold));
  end

  // Lane passes on 16 good IDs in a row from either starting frame. The first
  // late ID, and the first one after missing UI, does not count, as it is only
  // the end of an ID.
  for (genvar l = 0; l < LANE_COUNT; l++) begin : g_late_id
    logic [4:0] late_iterations_next;
    logic late_iteration_has_error_next;
    always_comb begin
      late_iterations_next = piped_run_broken &&
          late_clean_iterations[l] != PASSING_RUN_LENGTH ?
          '0 : late_clean_iterations[l];
      late_iteration_has_error_next = late_iteration_has_error[l] ||
          piped_run_broken && piped_id_start_ui != 4'd8;
      for (int i = 0; i < WORD_UI; i++) begin
        late_iteration_has_error_next = late_iteration_has_error_next ||
            piped_late_mismatches[l][i];
        if (piped_id_start_ui + 4'(i) == 4'd7) begin
          late_iterations_next = late_iterations_next == PASSING_RUN_LENGTH ?
              PASSING_RUN_LENGTH :
                   late_iteration_has_error_next ?
                       '0 : late_iterations_next + 1'b1;
          late_iteration_has_error_next = 1'b0;
        end
      end
    end
    always_ff @(posedge clk) begin
      if (rst || req_accepted) begin
        late_clean_iterations[l] <= '0;
        late_iteration_has_error[l] <= 1'b1;
      end else if (count_word && slot_tested[l] && is_searching_ids) begin
        late_clean_iterations[l] <= late_iterations_next;
        late_iteration_has_error[l] <= late_iteration_has_error_next;
      end
    end
    assign late_run_meets[l] = is_searching_ids &&
      (count_word && slot_tested[l] ? late_iterations_next :
          late_clean_iterations[l]) == PASSING_RUN_LENGTH;

    cover_pattern_reader_late_id_run_passes: cover property (
        resp_valid && slot_tested[l] && late_run_meets[l] &&
            clean_iterations[l] != PASSING_RUN_LENGTH
    );

    // Run restarts after errors in every other ID
    cover_pattern_reader_late_id_found_after_errors: cover property (
        test_window_q && is_searching_ids && slot_tested[l] &&
            late_clean_iterations[l] == 5'd1 ##1
        test_window_q && slot_tested[l] && late_clean_iterations[l] == 5'd0
            ##[1:16*LANE_ID_UI/WORD_UI+14]
        resp_valid && slot_tested[l] && late_run_meets[l]
    );
  end

  ////////////
  // Bursts //
  ////////////
  // In Burst mode the remote die sends Iteration Count bursts. A missing burst
  // looks like a longer gap, so only the count reveals it. A burst counts once
  // all its UI have been compared. Wrong UI are included, and count against the
  // threshold. Extra bursts are ignored, since the fault cannot be attributed.
  logic [15:0] bursts_completed_now;
  logic word_taken, burst_ends;
  assign word_taken = in_valid && (req_accepted || test_window_q && !done);
  assign bursts_completed_now = req_accepted ? '0 : bursts_completed;
  assign burst_ends = word_taken && pattern_word && is_burst_now &&
      word_in_burst_now + 1'b1 == burst_length_words;
  always_ff @(posedge clk) begin
    if (rst) begin
      {bursts_requested, bursts_completed} <= '0;
    end else begin
      if (req_accepted) bursts_requested <= req_iterations;
      bursts_completed <= burst_ends && bursts_completed_now != '1 ?
          bursts_completed_now + 16'd1 : bursts_completed_now;
    end
  end

  cover_pattern_reader_valid_high_in_burst_idle: cover property (
      test_window_q && !req_accepted && in_valid && has_known_burst_length &&
          word_is_gap && in_vld != '0 &&
        bursts_completed != '0 && bursts_completed < bursts_requested
  );

  cover_pattern_reader_valid_high_behind_last_burst: cover property (
      test_window_q && !req_accepted && in_valid && has_known_burst_length &&
          word_is_gap && in_start &&
        bursts_completed == bursts_requested && bursts_requested != '0
  );

  ///////////////////
  // Uncompared UI //
  ///////////////////
  // The Receiver compares "each UI during the pattern transmission". Errors on
  // Valid can delay the detected start, so that an unknown number of UI is not
  // compared. Such a test must fail at any threshold.
  //
  // Start is late if the aligner received activity other than idle ahead of
  // it, or if more words that look like the pattern preceded it than the PHY
  // retains from the previous pattern. If words of the known length are
  // missing, the start is late or the tail is lost.
  //
  // Remote die requests results only after it has sent everything. So only
  // words still held in the PHY may be missing, and only if the last word in
  // time belonged to the pattern.
  localparam int MIN_VALID_HIGH_UI = 3 * WORD_UI / 8;

  // Retention count that software had set when the window opened
  logic [$bits(words_in_phy)-1:0] words_in_phy_q;
  always_ff @(posedge clk) begin
    if (rst) words_in_phy_q <= '0;
    else if (req_accepted) words_in_phy_q <= words_in_phy;
  end
  wire [31:0] phy_held_words = 32'(words_in_phy_q);
  logic has_known_start, pattern_begins, start_was_crowded,
      last_word_looked_like_pattern, has_uncompared_ui;
  logic [15:0] words_before_start;
  logic [WORD_COUNT_WIDTH-1:0] pattern_length_words;
  assign pattern_length_words =
      WORD_COUNT_WIDTH'((17'(pattern_length_ui_q) +
      17'(WORD_UI - 1)) / WORD_UI);
  assign has_known_start = test_type_now != TYPE_CLOCK_REPAIR &&
      (!is_burst_now || has_known_length) &&
    !(is_consecutive_now && (test_type_now == TYPE_VALTRAIN ||
        test_type_now == TYPE_PER_LANE_ID));
  assign pattern_begins = (test_window_q ||
      req_accepted) && has_known_start && (req_accepted || !pattern_seen) &&
                  in_valid && in_start;
  always_ff @(posedge clk) begin
    if (rst) begin
      {start_was_crowded, last_word_looked_like_pattern,
      words_before_start} <= '0;
    end else begin
      start_was_crowded <= pattern_begins ? in_crowded : start_was_crowded &&
          !req_accepted;
      if (req_accepted || test_window_q && !done && in_valid) begin
        last_word_looked_like_pattern <= in_valid &&
            $countones(in_raw) >= MIN_VALID_HIGH_UI;
      end
      if (req_accepted) words_before_start <= '0;
      else if (test_window_q && has_known_start && !pattern_seen && in_valid &&
          !in_start && last_word_looked_like_pattern &&
               words_before_start != '1) begin
        words_before_start <= words_before_start + 16'd1;
      end
    end
  end
  assign has_uncompared_ui = start_was_crowded ||
      32'(words_before_start) > phy_held_words ||
    32'(word_in_burst) + phy_held_words < 32'(pattern_length_words) ||
    !last_word_looked_like_pattern && word_in_burst < pattern_length_words;

  // Bursts of unknown length cannot be counted, so it cannot be shown that all
  // of them arrived
  assign bursts_missing = is_burst && !is_consecutive &&
      test_type != TYPE_CLOCK_REPAIR &&
    (pattern_length_ui_q == '0 || bursts_completed < bursts_requested);

  /////////////////
  // Assumptions //
  /////////////////
  // The LTSM holds the Lane map while a window is open. Software may write the
  // mask (Training Setup 3) at any time, so the window uses the mask sampled at
  // its start.
  assume_pattern_reader_lane_map_held_in_window: assume property (
      test_window_q && !req_accepted |-> $stable(remote_func_lanes)
  );

  // Request types that the clients use, proven in the targets of the clients
  pattern_reader_request_props #(.CLIENT_IS_DUT(1'b0)) u_req (
    .clk, .rst, .req_valid, .req_type, .req_aggregate, .req_consecutive,
    .req_burst, .req_ui);

  // mainband_rx_domain proves that the receive LFSR changes only when it is
  // stepped or reset, and that it shows the seed word on the reset edge
  assume_pattern_reader_lfsr_held_when_idle: assume property (
      !lfsr_increment && !lfsr_reset |=> lfsr_reset || $stable(lfsr_pattern)
  );

  ////////////////
  // Assertions //
  ////////////////
  // Handshake, as the clock crossing of the reader assumes it
  pattern_reader_engine_props #(.ENGINE_IS_DUT(1'b1)) u_engine (
    .clk, .rst, .start(req_accepted), .done, .resp_ready, .req_ready,
        .resp_valid,
    .verdict_final);

  // Clock crossing relies on final results holding until the next request
  assert_pattern_reader_results_held_once_final: assert property (
      verdict_final && !req_accepted |=>
        req_valid || $stable({resp_lanes, resp_aggregate, resp_valid_lane})
  );

  // Crossing can read the results while the clock is stopped, and the 16 UI
  // postamble provides no further edge after the last word. So an edge without
  // a word must not change the results. The Valid test counts every word, also
  // one in which the aligner has not found Valid yet.
  assert_pattern_reader_results_held_without_word: assert property (
      !req_accepted && !(is_valtrain_test ? in_valid : pattern_word) |=>
        req_valid || $stable({resp_lanes, resp_aggregate, resp_valid_lane})
  );

  // Result must be current after every word, since the clock may stop after
  // the last one, and must hold until it is read
  logic verdict_shown;
  assign verdict_shown = test_window_q && !req_accepted || resp_valid;
  for (genvar l = 0; l < LANE_COUNT; l++) begin : g_verdict
    assert_pattern_reader_lane_pass_matches_model: assert property (
        verdict_shown && slot_tested[l] && !is_repair_test |->
            resp_lanes[l] == slot_passes[l]
    );
  end

  assert_pattern_reader_valid_pass_matches_model: assert property (
      verdict_shown && !is_repair_test |->
        resp_valid_lane == (is_data_pattern ?
            slot_passes[LANE_COUNT] : slot_passes[0])
  );

  // Masked Lane must report Pass, so that REPAIRMB does not drop it
  assert_pattern_reader_masked_lane_passes: assert property (
      resp_valid |-> (resp_lanes & masked_lanes) == masked_lanes
  );

  // Cumulative result covers every compared Lane and Valid. In Aggregate
  // mode the total count is judged instead.
  assert_pattern_reader_aggregate_matches_model: assert property (
      verdict_shown |->
          resp_aggregate == (is_aggregate ? slot_passes[AGGREGATE_SLOT] :
        &({resp_valid_lane, resp_lanes} | ~slot_tested[LANE_COUNT:0]))
  );

  // MBINIT's clock and Valid tests send 128 iterations, and a Lane passes "if
  // at least 16 consecutive" iterations are detected, anywhere and regardless
  // of other Lanes. Clock repair is 16 clock cycles and 16 UI low on the word
  // grid. The Valid pattern may start at any UI, since Valid is undriven ahead
  // of its test. The spec leaves open whether a word that arrives with done
  // counts, and this model ignores such a word.
  logic clock_word_compared, valtrain_word_compared;
  assign clock_word_compared = clock_word && (req_accepted || !done);
  assign valtrain_word_compared = in_valid && (req_accepted ||
      test_window_q && !done) && test_type_now == TYPE_VALTRAIN &&
                    is_consecutive_now;
  logic [2:0] clock_lane_found;
  logic [2:0][CLOCK_START_COUNT-1:0][4:0] clock_run_length, clock_run_longest;
  logic [2:0][CLOCK_START_COUNT-1:0][5:0] clock_run_start_ui;
  logic [2:0][CLOCK_START_COUNT-1:0] clock_run_open, clock_run_fits;
  for (genvar l = 0; l < 3; l++) begin : g_clock_lane
    pattern_runs_model #(
      .S(WORD_UI), .UI(CLOCK_PATTERN_UI), .PATTERN(CLOCK_REPAIR_PATTERN),
          .STEP(CLOCK_START_STEP_UI)
    ) u_runs (
      .clk, .rst, .start(req_accepted), .word(clock_word_compared),
          .lane(clock_lanes[l]),
      .found(clock_lane_found[l]), .len(clock_run_length[l]),
          .most(clock_run_longest[l]),
      .open(clock_run_open[l]), .pos(clock_run_start_ui[l]),
          .fits(clock_run_fits[l]));

    assert_pattern_reader_clock_lane_with_run_passes: assert property (
        verdict_shown && test_type == TYPE_CLOCK_REPAIR && clock_lane_found[l] |->
            resp_lanes[l]
    );

    assert_pattern_reader_clock_lane_without_run_fails: assert property (
        verdict_shown && test_type == TYPE_CLOCK_REPAIR &&
            !clock_lane_found[l] |-> !resp_lanes[l]
    );
  end
  logic valtrain_found;
  logic [7:0][4:0] valtrain_run_length, valtrain_run_longest;
  logic [7:0] valtrain_run_open, valtrain_run_fits;
  pattern_runs_model #(.S(WORD_UI), .UI(8), .PATTERN(8'h0F),
      .STEP(1)) u_valtrain_runs (
    .clk, .rst, .start(req_accepted), .word(valtrain_word_compared),
        .lane(in_raw), .found(valtrain_found),
    .len(valtrain_run_length), .most(valtrain_run_longest),
        .open(valtrain_run_open), .pos(),
    .fits(valtrain_run_fits));

  assert_pattern_reader_valid_with_run_passes: assert property (
      verdict_shown && is_valtrain_test && valtrain_found |->
          resp_lanes[0] && resp_valid_lane
  );

  assert_pattern_reader_valid_without_run_fails: assert property (
      verdict_shown && is_valtrain_test && !valtrain_found |->
          !resp_lanes[0] && !resp_valid_lane
  );

  // From every start position, exactly 16 iterations with wrong UI around them
  // pass, and 15 fail
  logic clock_test_done, valtrain_test_done;
  assign clock_test_done = resp_valid && test_type == TYPE_CLOCK_REPAIR;
  assign valtrain_test_done = resp_valid && is_valtrain_test;
  for (genvar p = 0; p < CLOCK_START_COUNT; p++) begin : g_clock_start
    cover_pattern_reader_clock_from_start: cover property (
        clock_test_done && clock_run_fits[0][p] && clock_run_fits[1][p] &&
            clock_run_fits[2][p] &&
          resp_lanes[2:0] == '1
    );

    cover_pattern_reader_clock_just_enough_iterations: cover property (
        clock_test_done && clock_run_longest[0][p] == PASSING_RUN_LENGTH &&
            clock_run_length[0][p] == '0 &&
          clock_run_fits[0] == '0 && resp_lanes[0]
    );

    cover_pattern_reader_clock_one_iteration_short: cover property (
        clock_test_done && clock_run_longest[0][p] == PASSING_RUN_LENGTH - 5'd1 &&
            clock_run_length[0][p] == '0 &&
          clock_run_fits[0] == '0 && !resp_lanes[0]
    );
  end
  for (genvar p = 0; p < 8; p++) begin : g_valtrain_start
    cover_pattern_reader_valid_just_enough_iterations: cover property (
        valtrain_test_done && valtrain_run_longest[p] == PASSING_RUN_LENGTH &&
            valtrain_run_length[p] == '0 &&
          valtrain_run_fits == '0 && resp_lanes[0]
    );

    cover_pattern_reader_valid_one_iteration_short: cover property (
        valtrain_test_done &&
            valtrain_run_longest[p] == PASSING_RUN_LENGTH - 5'd1 &&
            valtrain_run_length[p] == '0 &&
          valtrain_run_fits == '0 && !resp_lanes[0]
    );
  end
  logic [2:0] clock_lane_silent;
  always_ff @(posedge clk) begin
    for (int l = 0; l < 3; l++) begin
      clock_lane_silent[l] <= (req_accepted ||
          clock_lane_silent[l]) && (!clock_word_compared ||
          clock_lanes[l] == '0);
    end
  end
  for (genvar l = 0; l < 3; l++) begin : g_clock_silent
    cover_pattern_reader_clock_lane_silent: cover property (
        clock_test_done && clock_lane_silent == 3'b1 << l &&
            resp_lanes[2:0] == ~(3'b1 << l)
    );
  end

  // Each Lane is good from a different start position
  if (CLOCK_START_COUNT > 2) begin : g_clock_apart
    cover_pattern_reader_clock_lanes_at_different_starts: cover property (
        clock_test_done && clock_run_longest[0][0] >= PASSING_RUN_LENGTH &&
            clock_run_longest[1][1] >= PASSING_RUN_LENGTH &&
          clock_run_longest[2][2] >= PASSING_RUN_LENGTH && resp_lanes[2:0] == '1
    );
  end

  assert_pattern_reader_aggregate_pass_needs_lanes: assert property (
      verdict_shown && is_aggregate && resp_aggregate |->
        &({resp_valid_lane, resp_lanes} | ~slot_tested[LANE_COUNT:0])
  );

  // Missing burst must fail Valid, every Lane and the aggregate
  assert_pattern_reader_missing_burst_fails_valid: assert property (
      resp_valid && bursts_missing |-> !resp_valid_lane
  );

  assert_pattern_reader_missing_burst_fails_lanes: assert property (
      resp_valid && bursts_missing |->
          (resp_lanes & slot_tested[LANE_COUNT-1:0]) == '0
  );

  assert_pattern_reader_missing_burst_fails_aggregate: assert property (
      resp_valid && bursts_missing |-> !resp_aggregate
  );

  // Late start or a lost tail must fail them too
  assert_pattern_reader_uncompared_ui_fails_valid: assert property (
      resp_valid && has_uncompared_ui && is_data_pattern |-> !resp_valid_lane
  );

  assert_pattern_reader_uncompared_ui_fails_lanes: assert property (
      resp_valid && has_uncompared_ui && test_type != TYPE_CLOCK_REPAIR &&
          !is_valtrain_test |->
        (resp_lanes & slot_tested[LANE_COUNT-1:0]) == '0
  );

  assert_pattern_reader_uncompared_ui_fails_aggregate: assert property (
      resp_valid && has_uncompared_ui && test_type != TYPE_CLOCK_REPAIR &&
          !is_valtrain_test |->
        !resp_aggregate
  );

  // Each cause alone, with no wrong UI among the compared ones
  cover_pattern_reader_crowded_start_fails: cover property (
      resp_valid && test_type == TYPE_VALTRAIN && !is_burst &&
          test_threshold == '0 && start_was_crowded &&
        words_before_start == '0 && word_in_burst == burst_length_words &&
        g_lane[0].error_count_now == '0 && !resp_lanes[0]
  );

  cover_pattern_reader_words_before_start_fail: cover property (
      resp_valid && test_type == TYPE_VALTRAIN && !is_burst &&
          test_threshold == '0 && !start_was_crowded &&
        32'(words_before_start) > phy_held_words &&
            word_in_burst == burst_length_words &&
        g_lane[0].error_count_now == '0 && !resp_lanes[0]
  );

  cover_pattern_reader_cut_short_fails: cover property (
      resp_valid && test_type == TYPE_VALTRAIN && !is_burst &&
          test_threshold == '0 && !start_was_crowded &&
        words_before_start == '0 && last_word_looked_like_pattern &&
            g_lane[0].error_count_now == '0 &&
        !resp_lanes[0] &&
            32'(word_in_burst) + phy_held_words + 1 == 32'(pattern_length_words)
  );

  // Idle after the pattern proves that the PHY holds no more words
  cover_pattern_reader_idle_behind_ends_pattern: cover property (
      resp_valid && test_type == TYPE_VALTRAIN && !is_burst &&
          test_threshold == '0 && !start_was_crowded &&
        words_before_start == '0 && !last_word_looked_like_pattern &&
            g_lane[0].error_count_now == '0 &&
        !resp_lanes[0] && pattern_seen &&
            word_in_burst + 1'b1 == pattern_length_words
  );

  // Words up to the PHY's retention count may be missing on either side
  cover_pattern_reader_phy_held_words_pass: cover property (
      resp_valid && test_type == TYPE_VALTRAIN && !is_burst &&
          test_threshold == '0 && resp_lanes[0] &&
        32'(words_before_start) == phy_held_words &&
        32'(word_in_burst) + phy_held_words == 32'(pattern_length_words)
  );

  // Lowest and highest retention count
  cover_pattern_reader_no_phy_held_words: cover property (
      resp_valid && test_type == TYPE_VALTRAIN && !is_burst &&
          test_threshold == '0 && !resp_lanes[0] &&
        phy_held_words == 0 && last_word_looked_like_pattern &&
            32'(word_in_burst) + 1 == 32'(pattern_length_words) &&
        g_lane[0].error_count_now == '0
  );

  cover_pattern_reader_most_phy_held_words: cover property (
      resp_valid && test_type == TYPE_VALTRAIN && !is_burst &&
          test_threshold == '0 && resp_lanes[0] &&
        phy_held_words == 15 &&
            32'(word_in_burst) + phy_held_words == 32'(pattern_length_words)
  );

  assert_pattern_reader_lfsr_reset_on_start: assert property (
      lfsr_reset == (req_accepted && req_type == TYPE_LFSR)
  );

  // Aligner follows every Valid frame in MBINIT's Valid test, and holds its
  // offset in a running Continuous pattern and in a burst
  logic grid_is_known;
  assign grid_is_known = test_window_q &&
      !(is_consecutive && (test_type == TYPE_VALTRAIN ||
      test_type == TYPE_PER_LANE_ID)) &&
                 (!is_burst || pattern_length_ui_q != '0);

  assert_pattern_reader_aligner_follows_test: assert property (
      grid_hunt == is_hunting && grid_opens == req_accepted &&
          grid_continuous == grid_is_known &&
      (grid_is_known &&
          !req_accepted -> grid_running == (is_burst ?
          is_in_burst : pattern_seen))
  );

  // Word that fits a Lane and Valid proves that the pattern was found, so
  // wrong UI must not move the offset. A broken Lane can fit by chance while
  // Valid is wrong, which proves nothing. Detection needs 16 Valid iterations,
  // so the offset is released once Valid has been wrong for that long.
  localparam int PLACE_LOST_WORDS = 16 * 8 / WORD_UI;
  logic place_held, word_fits, valid_word_correct;
  logic [$clog2(PLACE_LOST_WORDS+1)-1:0] wrong_valid_words,
      wrong_valid_words_next;
  always_comb begin
    word_fits = 1'b0;
    for (int l = 0; l < LANE_COUNT; l++) begin
      word_fits |= slot_tested[l] &&
              (piped_mismatches[l] == '0 ||
                  is_searching_ids && piped_late_mismatches[l] == '0);
    end
    valid_word_correct = piped_mismatches[test_type == TYPE_VALTRAIN ?
        0 : LANE_COUNT] == '0;

    // Moved word is the first one at the new offset
    wrong_valid_words_next = (piped_moved ? '0 : wrong_valid_words) + 1'b1;
  end
  always_ff @(posedge clk) begin
    if (rst || req_accepted || in_start) begin
      {place_held, wrong_valid_words} <= '0;
    end else if (count_word && is_hunting) begin
      wrong_valid_words <= valid_word_correct ||
          32'(wrong_valid_words_next) == PLACE_LOST_WORDS ?
          '0 : wrong_valid_words_next;
      if (valid_word_correct) place_held <= place_held || word_fits;
      else if (32'(wrong_valid_words_next) == PLACE_LOST_WORDS) begin
        place_held <= 1'b0;
      end
    end
  end

  assert_pattern_reader_aligner_holds_place: assert property (
      is_hunting |-> grid_held == place_held
  );

  assert_pattern_reader_inv_place: assert property (
      test_window_q && !req_accepted |-> dut.placeHeld == place_held &&
        32'(dut.validMissed) == 32'(wrong_valid_words) &&
            dut.burstStarted == burst_start_seen
  );

  assert_pattern_reader_place_held_only_on_fitting_word: assert property (
      is_hunting && $rose(grid_held) |->
        $past(count_word && word_fits && valid_word_correct && !in_start)
  );

  cover_pattern_reader_place_given_up: cover property (
      is_hunting && $fell(grid_held)
  );

  cover_pattern_reader_place_kept_after_bad_words: cover property (
      is_hunting && place_held && wrong_valid_words == '1 >> 1
          ##1 is_hunting && place_held && wrong_valid_words == '0
  );

  // First word holds the remainder of the length
  assert_pattern_reader_grid_first_word_ui: assert property (
      grid_is_known && !req_accepted |->
        32'(grid_first_ui) == (is_consecutive ?
            32'd0 : 32'(pattern_length_ui_q) % WORD_UI)
  );

  // Next burst may start in the word that ends the current one, so the
  // offset is released after the last word and never ahead of it
  assert_pattern_reader_grid_ending_on_last_word: assert property (
      grid_is_known && !req_accepted && is_burst && is_in_burst |->
        grid_ending == (word_in_burst + 1'b1 == burst_length_words)
  );

  // Burst of one word ends with that word
  assert_pattern_reader_grid_ending_on_one_word_burst: assert property (
      grid_is_known && !req_accepted && is_burst && !is_in_burst |->
        grid_ending == (burst_length_words == WORD_COUNT_WIDTH'(1))
  );

  assert_pattern_reader_grid_no_ending_in_continuous: assert property (
      grid_is_known && !req_accepted && !is_burst |-> !grid_ending
  );
  rx_test_grid_props #(.READER_IS_DUT(1'b1)) u_grid (
    .clk, .rst, .opens(grid_opens), .hunt(grid_hunt),
    .continuous(grid_continuous), .first_word_ui(grid_first_ui),
    .is_single_group(grid_one_group), .framed(grid_framed),
        .bursts(grid_bursts),
    .idle_ui(grid_idle_ui));

  // Derived from the request, valid from the opening cycle
  logic is_framed_now, has_framed_bursts_now;
  assign is_framed_now = test_type_now != TYPE_CLOCK_REPAIR && (!is_burst_now ||
      pattern_length_ui != '0) &&
                    !(is_consecutive_now && (test_type_now == TYPE_VALTRAIN ||
                        test_type_now == TYPE_PER_LANE_ID));
  assign has_framed_bursts_now = is_framed_now && is_burst_now;

  assert_pattern_reader_grid_framed_matches_request: assert property (
      grid_framed == ((req_accepted || test_window_q) && is_framed_now)
  );

  assert_pattern_reader_grid_one_group_matches_length: assert property (
      req_accepted || test_window_q |->
          grid_one_group == (pattern_length_ui == 8)
  );

  assert_pattern_reader_grid_bursts_matches_request: assert property (
      grid_bursts == ((req_accepted || test_window_q) && has_framed_bursts_now)
  );

  // Aligner expects no further burst after the last one
  assert_pattern_reader_grid_one_burst_to_come: assert property (
      grid_bursts && !req_accepted |->
        grid_one_comes ==
            (17'(bursts_completed) + 17'(is_in_burst) < 17'(bursts_requested))
  );

  assert_pattern_reader_grid_two_bursts_left: assert property (
      grid_bursts && !req_accepted |->
        grid_two_left == (17'(bursts_completed) + 17'd1 < 17'(bursts_requested))
  );
  logic [2:0] test_idle_ui;
  always_ff @(posedge clk) begin
    if (rst) test_idle_ui <= '0;
    else if (req_accepted) test_idle_ui <= req_idle_ui;
  end

  assert_pattern_reader_grid_idle_count_matches: assert property (
      grid_idle_ui == test_idle_ui
  );

  // RX domain advances the LFSR from the seed, so the word of the start
  // edge must step it too
  assert_pattern_reader_lfsr_steps_on_each_word: assert property (
      lfsr_increment == (pattern_word && test_type_now == TYPE_LFSR)
  );

  // Remote LFSR holds in idle, so only UI that were sent step the local one
  assert_pattern_reader_lfsr_steps_by_sent_ui: assert property (
      lfsr_increment |->
        32'(lfsr_groups) == $countones(sent_ui_mask) / 8
  );

  // RX domain relies on this in LINKINIT
  assert_pattern_reader_lfsr_steps_in_window: assert property (
      lfsr_increment |-> (test_window_q || req_accepted) && in_valid &&
        (in_start || pattern_seen && !req_accepted)
  );

  // VALTRAIN repeats every 8 UI and Per Lane ID every 16. A word of whole
  // periods always starts at the first UI, so the phase must stay 0. A narrower
  // word must advance it.
  assert_pattern_reader_valtrain_phase_stays_zero: assert property (
      dut.validPhaseReg == '0 && dut.validPhasePipe == '0
  );
  if (WORD_UI % LANE_ID_UI == 0) begin : g_whole_periods
    assert_pattern_reader_id_phase_stays_zero: assert property (
        dut.perLaneIdPhaseReg == '0 && dut.perLaneIdPhasePipe == '0
    );

    // No ID continues into the next word
    assert_pattern_reader_inv_id_pipe: assert property (
        count_word |-> piped_id_start_ui == '0
    );
    for (genvar l = 0; l < LANE_COUNT; l++) begin : g_lane
      assert_pattern_reader_inv_iteration_error: assert property (
          test_window_q || verdict_pending |-> !iteration_has_error[l]
      );
    end
  end else begin : g_part_periods
    // Each length is a number of whole IDs, so a burst ends with one
    assert_pattern_reader_inv_id_start: assert property (
        test_window_q && !req_accepted && test_type == TYPE_PER_LANE_ID |->
          8 * 32'(dut.perLaneIdPhaseReg) == 32'(g_part_ids.next_id_start_ui) &&
          pattern_length_ui_q[3:0] == '0 &&
          (pattern_length_ui_q == '0 ||
              g_part_ids.next_id_start_ui == 4'(32'(word_in_burst) * WORD_UI))
    );

    assert_pattern_reader_inv_id_pipe: assert property (
        count_word && test_type == TYPE_PER_LANE_ID |->
          8 * 32'(dut.perLaneIdPhasePipe) == 32'(piped_id_start_ui)
    );
    logic [LANE_COUNT-1:0] design_has_error;
    assign design_has_error = {
      dut.iterDirtyReg_15, dut.iterDirtyReg_14, dut.iterDirtyReg_13,
      dut.iterDirtyReg_12, dut.iterDirtyReg_11, dut.iterDirtyReg_10,
      dut.iterDirtyReg_9, dut.iterDirtyReg_8, dut.iterDirtyReg_7,
      dut.iterDirtyReg_6, dut.iterDirtyReg_5, dut.iterDirtyReg_4,
      dut.iterDirtyReg_3, dut.iterDirtyReg_2, dut.iterDirtyReg_1,
      dut.iterDirtyReg_0};
    for (genvar l = 0; l < LANE_COUNT; l++) begin : g_lane
      assert_pattern_reader_inv_iteration_error: assert property (
          (test_window_q ||
              verdict_pending) && is_searching_ids && slot_tested[l] |->
              design_has_error[l] == iteration_has_error[l]
      );
    end
  end

  // Invariants that relate the model to the reader's registers
  error_count_t design_count [AGGREGATE_SLOT+1];
  logic design_pass_held[AGGREGATE_SLOT+1];
  logic [WORD_UI-1:0] design_mismatches[LANE_COUNT+1];
  logic [5:0] design_error_ui[AGGREGATE_SLOT+1];
  assign design_count[0] = dut.patternCounterReg_0;
  assign design_count[1] = dut.patternCounterReg_1;
  assign design_count[2] = dut.patternCounterReg_2;
  assign design_count[3] = dut.patternCounterReg_3;
  assign design_count[4] = dut.patternCounterReg_4;
  assign design_count[5] = dut.patternCounterReg_5;
  assign design_count[6] = dut.patternCounterReg_6;
  assign design_count[7] = dut.patternCounterReg_7;
  assign design_count[8] = dut.patternCounterReg_8;
  assign design_count[9] = dut.patternCounterReg_9;
  assign design_count[10] = dut.patternCounterReg_10;
  assign design_count[11] = dut.patternCounterReg_11;
  assign design_count[12] = dut.patternCounterReg_12;
  assign design_count[13] = dut.patternCounterReg_13;
  assign design_count[14] = dut.patternCounterReg_14;
  assign design_count[15] = dut.patternCounterReg_15;
  assign design_count[16] = dut.patternCounterReg_16;
  assign design_count[17] = dut.patternCounterReg_17;
  assign design_pass_held[0] = dut.slotPassHeld_0;
  assign design_pass_held[1] = dut.slotPassHeld_1;
  assign design_pass_held[2] = dut.slotPassHeld_2;
  assign design_pass_held[3] = dut.slotPassHeld_3;
  assign design_pass_held[4] = dut.slotPassHeld_4;
  assign design_pass_held[5] = dut.slotPassHeld_5;
  assign design_pass_held[6] = dut.slotPassHeld_6;
  assign design_pass_held[7] = dut.slotPassHeld_7;
  assign design_pass_held[8] = dut.slotPassHeld_8;
  assign design_pass_held[9] = dut.slotPassHeld_9;
  assign design_pass_held[10] = dut.slotPassHeld_10;
  assign design_pass_held[11] = dut.slotPassHeld_11;
  assign design_pass_held[12] = dut.slotPassHeld_12;
  assign design_pass_held[13] = dut.slotPassHeld_13;
  assign design_pass_held[14] = dut.slotPassHeld_14;
  assign design_pass_held[15] = dut.slotPassHeld_15;
  assign design_pass_held[16] = dut.slotPassHeld_16;
  assign design_pass_held[17] = dut.slotPassHeld_17;
  assign design_mismatches[0] = dut.xorPipe_0;
  assign design_mismatches[1] = dut.xorPipe_1;
  assign design_mismatches[2] = dut.xorPipe_2;
  assign design_mismatches[3] = dut.xorPipe_3;
  assign design_mismatches[4] = dut.xorPipe_4;
  assign design_mismatches[5] = dut.xorPipe_5;
  assign design_mismatches[6] = dut.xorPipe_6;
  assign design_mismatches[7] = dut.xorPipe_7;
  assign design_mismatches[8] = dut.xorPipe_8;
  assign design_mismatches[9] = dut.xorPipe_9;
  assign design_mismatches[10] = dut.xorPipe_10;
  assign design_mismatches[11] = dut.xorPipe_11;
  assign design_mismatches[12] = dut.xorPipe_12;
  assign design_mismatches[13] = dut.xorPipe_13;
  assign design_mismatches[14] = dut.xorPipe_14;
  assign design_mismatches[15] = dut.xorPipe_15;
  assign design_mismatches[16] = dut.xorPipe_16;
  assign design_error_ui[0] = dut.popCountPipe_0;
  assign design_error_ui[1] = dut.popCountPipe_1;
  assign design_error_ui[2] = dut.popCountPipe_2;
  assign design_error_ui[3] = dut.popCountPipe_3;
  assign design_error_ui[4] = dut.popCountPipe_4;
  assign design_error_ui[5] = dut.popCountPipe_5;
  assign design_error_ui[6] = dut.popCountPipe_6;
  assign design_error_ui[7] = dut.popCountPipe_7;
  assign design_error_ui[8] = dut.popCountPipe_8;
  assign design_error_ui[9] = dut.popCountPipe_9;
  assign design_error_ui[10] = dut.popCountPipe_10;
  assign design_error_ui[11] = dut.popCountPipe_11;
  assign design_error_ui[12] = dut.popCountPipe_12;
  assign design_error_ui[13] = dut.popCountPipe_13;
  assign design_error_ui[14] = dut.popCountPipe_14;
  assign design_error_ui[15] = dut.popCountPipe_15;
  assign design_error_ui[16] = dut.popCountPipe_16;
  assign design_error_ui[17] = dut.popCountPipe_17;

  logic [LANE_COUNT:0] late_pass_held;
  logic [4:0] design_late_iterations[LANE_COUNT];
  logic design_late_has_error[LANE_COUNT];
  logic [WORD_UI/8-1:0] design_late_wrong_groups[LANE_COUNT];
  assign design_late_iterations[0] = dut.lateCount_0;
  assign design_late_has_error[0] = dut.lateDirty_0;
  assign design_late_wrong_groups[0] = dut.lateWrongPipe_0;
  assign design_late_iterations[1] = dut.lateCount_1;
  assign design_late_has_error[1] = dut.lateDirty_1;
  assign design_late_wrong_groups[1] = dut.lateWrongPipe_1;
  assign design_late_iterations[2] = dut.lateCount_2;
  assign design_late_has_error[2] = dut.lateDirty_2;
  assign design_late_wrong_groups[2] = dut.lateWrongPipe_2;
  assign design_late_iterations[3] = dut.lateCount_3;
  assign design_late_has_error[3] = dut.lateDirty_3;
  assign design_late_wrong_groups[3] = dut.lateWrongPipe_3;
  assign design_late_iterations[4] = dut.lateCount_4;
  assign design_late_has_error[4] = dut.lateDirty_4;
  assign design_late_wrong_groups[4] = dut.lateWrongPipe_4;
  assign design_late_iterations[5] = dut.lateCount_5;
  assign design_late_has_error[5] = dut.lateDirty_5;
  assign design_late_wrong_groups[5] = dut.lateWrongPipe_5;
  assign design_late_iterations[6] = dut.lateCount_6;
  assign design_late_has_error[6] = dut.lateDirty_6;
  assign design_late_wrong_groups[6] = dut.lateWrongPipe_6;
  assign design_late_iterations[7] = dut.lateCount_7;
  assign design_late_has_error[7] = dut.lateDirty_7;
  assign design_late_wrong_groups[7] = dut.lateWrongPipe_7;
  assign design_late_iterations[8] = dut.lateCount_8;
  assign design_late_has_error[8] = dut.lateDirty_8;
  assign design_late_wrong_groups[8] = dut.lateWrongPipe_8;
  assign design_late_iterations[9] = dut.lateCount_9;
  assign design_late_has_error[9] = dut.lateDirty_9;
  assign design_late_wrong_groups[9] = dut.lateWrongPipe_9;
  assign design_late_iterations[10] = dut.lateCount_10;
  assign design_late_has_error[10] = dut.lateDirty_10;
  assign design_late_wrong_groups[10] = dut.lateWrongPipe_10;
  assign design_late_iterations[11] = dut.lateCount_11;
  assign design_late_has_error[11] = dut.lateDirty_11;
  assign design_late_wrong_groups[11] = dut.lateWrongPipe_11;
  assign design_late_iterations[12] = dut.lateCount_12;
  assign design_late_has_error[12] = dut.lateDirty_12;
  assign design_late_wrong_groups[12] = dut.lateWrongPipe_12;
  assign design_late_iterations[13] = dut.lateCount_13;
  assign design_late_has_error[13] = dut.lateDirty_13;
  assign design_late_wrong_groups[13] = dut.lateWrongPipe_13;
  assign design_late_iterations[14] = dut.lateCount_14;
  assign design_late_has_error[14] = dut.lateDirty_14;
  assign design_late_wrong_groups[14] = dut.lateWrongPipe_14;
  assign design_late_iterations[15] = dut.lateCount_15;
  assign design_late_has_error[15] = dut.lateDirty_15;
  assign design_late_wrong_groups[15] = dut.lateWrongPipe_15;

  assert_pattern_reader_inv_control: assert property (
      test_window_q == (dut.state == 2'd1) &&
          verdict_pending == (dut.state == 2'd2) &&
        dut.funcLanes_r == test_lane_map_q &&
            dut.laneMask_r == test_lane_mask_q &&
        pattern_seen == dut.sawBurst &&
        piped_valid == (dut.detectPipeValid && dut.state == 2'd1) &&
        (test_window_q || verdict_pending -> test_type == dut.patternTypeReg &&
          is_aggregate == dut.comparisonModeReg &&
              is_consecutive == dut.doConsecutiveCountReg &&
          is_burst == dut.burstModeReg &&
              test_threshold == dut.errorThresholdReg &&
          (is_consecutive -> test_threshold == 16'(PASSING_RUN_LENGTH)))
  );

  assert_pattern_reader_inv_lane_map: assert property (
      test_window_q && !req_accepted |-> remote_func_lanes == test_lane_map_q
  );

  // Consecutive tests have no length, and nothing is counted ahead of the first
  // word
  assert_pattern_reader_inv_run_broken: assert property (
      piped_valid && test_window_q |-> piped_run_broken == dut.runBrokenPipe
  );

  assert_pattern_reader_inv_test_kinds: assert property (
      test_window_q || verdict_pending |->
          (is_consecutive -> test_type != TYPE_LFSR && !is_aggregate &&
          pattern_length_ui_q == '0) &&
        (test_type == TYPE_CLOCK_REPAIR -> is_consecutive) &&
            (is_valtrain_test -> !is_burst)
  );

  assert_pattern_reader_inv_before_first_word: assert property (
      (test_window_q || verdict_pending) && !pattern_seen |->
          word_in_burst == '0 && bursts_completed == '0 && !word_counted
  );

  assert_pattern_reader_inv_word_pipe: assert property (
      piped_valid && test_window_q |-> pattern_seen
  );
  for (genvar l = 0; l <= LANE_COUNT; l++) begin : g_helper
    assert_pattern_reader_inv_word_mismatches: assert property (
        count_word && slot_tested[l] |->
            piped_mismatches[l] == design_mismatches[l] &&
          g_lane[l].error_ui_in_word == design_error_ui[l]
    );

    // Both counts are equal up to the threshold
    assert_pattern_reader_inv_error_count: assert property (
        (test_window_q ||
            verdict_pending) && !is_consecutive && slot_tested[l] |->
          (error_count[l] <= error_count_t'(test_threshold) ?
              design_count[l] == error_count[l] :
            design_count[l] > error_count_t'(test_threshold))
    );

    assert_pattern_reader_inv_clean_iterations: assert property (
        (test_window_q ||
            verdict_pending) && is_consecutive && slot_tested[l] &&
            !is_repair_test |->
          design_count[l] == error_count_t'(clean_iterations[l]) &&
              clean_iterations[l] <= PASSING_RUN_LENGTH
    );

    // Untested slot holds no count, although the next request may test the
    // slot while the old result is still shown
    assert_pattern_reader_inv_untested_slot: assert property (
        (test_window_q ||
            verdict_pending) && !req_accepted && !slot_tested[l] &&
            !is_repair_test |->
          error_count[l] == '0 && clean_iterations[l] == '0 &&
              design_count[l] == '0 && !iteration_has_error[l] &&
          (l == LANE_COUNT || late_clean_iterations[l % LANE_COUNT] == '0) &&
          (dut.validCounted ?
              word_counted : design_pass_held[l] == (word_counted &&
              !is_consecutive))
    );

    // One assertion for each pattern type, since each reduces to a different
    // expression. VALTRAIN tests only slot 0, and clock and Valid repair use no
    // held result.
    for (genvar t = 0; t < 4; t++) begin : g_type
      if (t > 1 || t == 1 && l == 0) begin : g_used
        assert_pattern_reader_inv_pass_held: assert property (
            (test_window_q ||
                verdict_pending) && !req_accepted && slot_tested[l] &&
                test_type == 2'(t) && !is_repair_test |->
              (dut.validCounted ?
                  word_counted : design_pass_held[l] == (word_counted &&
                (is_consecutive ? clean_iterations[l] == PASSING_RUN_LENGTH ||
                    late_pass_held[l] : error_count[l] <= test_threshold)))
        );
      end else if (t == 1 || l > 2) begin : g_unused
        assert_pattern_reader_inv_unused_slot: assert property (
            (test_window_q ||
                verdict_pending) && !req_accepted && test_type == 2'(t) |->
                !slot_tested[l]
        );
      end
    end
  end

  // Aggregate has no run, and its count is never below the count of a Lane
  assert_pattern_reader_inv_aggregate_word_errors: assert property (
      count_word && is_aggregate |->
          g_lane[AGGREGATE_SLOT].error_ui_in_word ==
          design_error_ui[AGGREGATE_SLOT]
  );

  assert_pattern_reader_inv_aggregate_count: assert property (
      (test_window_q || verdict_pending) && is_aggregate |-> !is_consecutive &&
        (error_count[AGGREGATE_SLOT] <= test_threshold ?
            design_count[AGGREGATE_SLOT] == error_count[AGGREGATE_SLOT] :
            design_count[AGGREGATE_SLOT] > test_threshold)
  );

  assert_pattern_reader_inv_aggregate_pass_held: assert property (
      (test_window_q || verdict_pending) && !req_accepted && is_aggregate |->
        (dut.validCounted ?
            word_counted : design_pass_held[AGGREGATE_SLOT] == (word_counted &&
            error_count[AGGREGATE_SLOT] <= test_threshold))
  );
  for (genvar l = 0; l <= LANE_COUNT; l++) begin : g_most
    // Compared frame by frame, since the tool cannot prove the whole sum at
    // once
    for (genvar g = 0; g < WORD_UI / 8; g++) begin : g_group
      assert_pattern_reader_inv_most_errors_group: assert property (
          count_word && is_aggregate && slot_tested[l] |->
            $countones(piped_mismatches[l][8*g +: 8]) <=
                $countones(piped_mismatches[AGGREGATE_SLOT][8*g +: 8])
      );
    end

    assert_pattern_reader_inv_most_errors_word: assert property (
        count_word && is_aggregate && slot_tested[l] |->
            g_lane[l].error_ui_in_word <=
            g_lane[AGGREGATE_SLOT].error_ui_in_word
    );

    // Checked for every Lane, since a new start selects other Lanes while the
    // old counts remain
    assert_pattern_reader_inv_aggregate_at_least_lane: assert property (
        (test_window_q || verdict_pending) && is_aggregate |->
            error_count[l] <= error_count[AGGREGATE_SLOT]
    );
  end
  assign late_pass_held[LANE_COUNT] = 1'b0;
  for (genvar l = 0; l < LANE_COUNT; l++) begin : g_late_helper
    assign late_pass_held[l] = is_searching_ids &&
        late_clean_iterations[l] == PASSING_RUN_LENGTH;

    // Only a test that searches for IDs counts the ones that start in the other
    // frame
    assert_pattern_reader_inv_late_iterations: assert property (
        test_window_q || verdict_pending |->
            design_late_iterations[l] == late_clean_iterations[l] &&
            late_clean_iterations[l] <= PASSING_RUN_LENGTH &&
          (is_searching_ids || late_clean_iterations[l] == '0) &&
          design_late_has_error[l] == late_iteration_has_error[l]
    );
    logic [WORD_UI/8-1:0] late_wrong_groups;
    always_comb begin
      for (int g = 0; g < WORD_UI / 8; g++) begin
        late_wrong_groups[g] =
            |piped_late_mismatches[l][8*g +: 8];
      end
    end

    assert_pattern_reader_inv_late_word_groups: assert property (
        count_word && slot_tested[l] && is_searching_ids |->
            design_late_wrong_groups[l] == late_wrong_groups
    );
  end

  // Reader indexes clock counts by the word expected next, and its counts
  // are one word late
  logic [2:0][CLOCK_START_COUNT-1:0][4:0] design_clock_count, clock_count_next;
  logic [2:0][CLOCK_START_COUNT-1:0] design_clock_open, clock_open_next;
  logic [2:0][CLOCK_START_COUNT-1:0][WORD_UI/CLOCK_START_STEP_UI-1:0]
      design_clock_wrong;
  `define CONNECT_CLOCK_OPEN(l, v) \
    if (CLOCK_START_COUNT > v) begin : g_design_clock_open_``l``_``v \
      assign design_clock_open[l][v] = dut.clkDirty_``l``_``v; \
    end
  `define CONNECT_CLOCK_COUNT(l, v) \
    if (CLOCK_START_COUNT > v) begin : g_design_clock_``l``_``v \
      assign design_clock_count[l][v] = dut.clkCount_``l``_``v; \
      assign design_clock_wrong[l][v] = dut.clkWrongPipe_``l``_``v; \
    end
  `define CONNECT_CLOCK_LANE(l) \
    assign design_clock_open[l][0] = 1'b0; \
    `CONNECT_CLOCK_OPEN(l, 1) `CONNECT_CLOCK_OPEN(l, 2) `CONNECT_CLOCK_OPEN(l, \
        3) `CONNECT_CLOCK_OPEN(l, 4) \
    `CONNECT_CLOCK_OPEN(l, 5) `CONNECT_CLOCK_COUNT(l, \
        0) `CONNECT_CLOCK_COUNT(l, 1) `CONNECT_CLOCK_COUNT(l, 2) \
    `CONNECT_CLOCK_COUNT(l, 3) `CONNECT_CLOCK_COUNT(l, \
        4) `CONNECT_CLOCK_COUNT(l, 5)
  `CONNECT_CLOCK_LANE(0)
  `CONNECT_CLOCK_LANE(1)
  `CONNECT_CLOCK_LANE(2)
  `undef CONNECT_CLOCK_LANE
  `undef CONNECT_CLOCK_COUNT
  `undef CONNECT_CLOCK_OPEN
  always_comb begin
    {clock_count_next, clock_open_next} = {design_clock_count,
        design_clock_open};
    if (piped_valid) begin
      for (int l = 0; l < 3; l++) begin
        for (int v = 0; v < CLOCK_START_COUNT; v++) begin
          logic [4:0] count_next;
          logic has_error;
          {count_next, has_error} = {design_clock_count[l][v],
              design_clock_open[l][v]};
          for (int g = 0; g < WORD_UI / CLOCK_START_STEP_UI; g++) begin
            has_error |= design_clock_wrong[l][v][g];
            if ((v * WORD_UI + CLOCK_START_STEP_UI * g) % CLOCK_PATTERN_UI ==
                CLOCK_PATTERN_UI - CLOCK_START_STEP_UI) begin
              count_next = count_next == PASSING_RUN_LENGTH ?
                  PASSING_RUN_LENGTH : has_error ? '0 : count_next + 5'd1;
              has_error = 1'b0;
            end
          end
          clock_count_next[l][(v + 1) % CLOCK_START_COUNT] = count_next;
          clock_open_next[l][(v + 1) % CLOCK_START_COUNT] = has_error;
        end
      end
    end
  end
  logic is_clock_test_live;
  assign is_clock_test_live = (test_window_q ||
      verdict_pending) && !req_accepted && test_type == TYPE_CLOCK_REPAIR;
  for (genvar l = 0; l < 3; l++) begin : g_clock_of
    for (genvar p = 0; p < CLOCK_START_COUNT; p++) begin : g_at
      logic [6:0] start_sum;
      assign start_sum =
          7'(clock_run_start_ui[l][0]) + 7'(CLOCK_START_STEP_UI * p);

      assert_pattern_reader_inv_clock_next_start: assert property (
          is_clock_test_live |-> is_clock_word_start(clock_run_start_ui[l][p]) &&
            clock_run_start_ui[l][p] == 6'(start_sum >= CLOCK_PATTERN_UI ?
                start_sum - CLOCK_PATTERN_UI : start_sum)
      );

      assert_pattern_reader_inv_clock_longest_run: assert property (
          is_clock_test_live |->
              clock_run_length[l][p] <= clock_run_longest[l][p]
      );
      for (genvar v = 0; v < CLOCK_START_COUNT; v++) begin : g_word
        assert_pattern_reader_inv_clock_count: assert property (
            is_clock_test_live && clock_run_start_ui[l][p] == CLOCK_STARTS[v] |->
              clock_count_next[l][v] ==
                  (clock_run_longest[l][p] >= PASSING_RUN_LENGTH ?
                  PASSING_RUN_LENGTH :
                                  clock_run_length[l][p]) &&
              clock_open_next[l][v] == clock_run_open[l][p]
        );
      end
    end
  end

  // Reader indexes Valid counts by the last UI of an iteration, and keeps
  // the last UI of the previous word for iterations that span two words
  logic [7:0][4:0] design_valtrain_count, valtrain_count_next;
  assign design_valtrain_count = {
    dut.valCount_7, dut.valCount_6, dut.valCount_5, dut.valCount_4,
    dut.valCount_3, dut.valCount_2, dut.valCount_1, dut.valCount_0};
  always_comb begin
    valtrain_count_next = design_valtrain_count;
    if (dut.valPipeValid && dut.state == 2'd1) begin
      for (int i = 0; i < WORD_UI; i++) begin
        if (valtrain_count_next[i % 8] != PASSING_RUN_LENGTH) begin
          valtrain_count_next[i % 8] = dut.valWrongPipe[i] ?
              '0 : valtrain_count_next[i % 8] + 5'd1;
        end
      end
    end
  end
  logic is_valtrain_test_live;
  assign is_valtrain_test_live = (test_window_q ||
      verdict_pending) && !req_accepted && is_valtrain_test;
  for (genvar p = 0; p < 8; p++) begin : g_valtrain_at
    assert_pattern_reader_inv_valtrain_longest_run: assert property (
        is_valtrain_test_live |->
            valtrain_run_length[p] <= valtrain_run_longest[p]
    );

    assert_pattern_reader_inv_valtrain_count: assert property (
        is_valtrain_test_live |-> valtrain_count_next[7 - p] ==
          (valtrain_run_longest[p] >= PASSING_RUN_LENGTH ?
              PASSING_RUN_LENGTH : valtrain_run_length[p])
    );
    if (p == 0) begin : g_whole
      assert_pattern_reader_inv_valtrain_open_run: assert property (
          is_valtrain_test_live |-> !valtrain_run_open[p]
      );
    end else begin : g_cut
      assert_pattern_reader_inv_valtrain_open_run: assert property (
          test_window_q && !req_accepted && is_valtrain_test |->
              valtrain_run_open[p] == (!dut.valFollows ||
            dut.valTail[7-p +: p] != p'(8'h0F))
      );
    end
  end

  assert_pattern_reader_inv_words_left: assert property (
      test_window_q || verdict_pending |-> WORD_COUNT_WIDTH'(dut.wordsLeft) ==
        (word_in_burst < pattern_length_words ?
            pattern_length_words - word_in_burst : '0)
  );

  assert_pattern_reader_inv_pattern_ui: assert property (
      test_window_q && !req_accepted |->
          dut.patternUiReg == pattern_length_ui_q &&
        32'(dut.wordsPerRunReg) == 32'(burst_length_words)
  );

  assert_pattern_reader_inv_uncompared_signs: assert property (
      test_window_q || verdict_pending |->
          start_was_crowded == dut.startCrowded &&
          last_word_looked_like_pattern == dut.lastLooked &&
        32'(dut.wordsAhead) == (32'(words_before_start) > phy_held_words ?
          phy_held_words + 1 : 32'(words_before_start))
  );

  assert_pattern_reader_inv_bursts_left: assert property (
      test_window_q || verdict_pending |-> dut.burstsLeft ==
        (!is_burst || is_consecutive || test_type == TYPE_CLOCK_REPAIR ? 16'd0 :
         pattern_length_ui_q == '0 ? 16'd1 : bursts_requested > bursts_completed ?
             bursts_requested - bursts_completed : 16'd0)
  );

  // Bursts start only while more are expected, so the invariants of the window,
  // the words and the bursts are proven together
  assert_pattern_reader_inv_window: assert property (
      test_window_q == (dut.state == 2'd1) &&
          verdict_pending == (dut.state == 2'd2) &&
        pattern_seen == dut.sawBurst &&
        piped_valid == (dut.detectPipeValid && dut.state == 2'd1) &&
        (test_window_q || verdict_pending -> test_type == dut.patternTypeReg &&
          is_consecutive == dut.doConsecutiveCountReg &&
              is_burst == dut.burstModeReg &&
          dut.burstsLeft ==
            (!is_burst || is_consecutive ||
                test_type == TYPE_CLOCK_REPAIR ? 16'd0 :
             pattern_length_ui_q == '0 ?
                 16'd1 : bursts_requested > bursts_completed ?
                 bursts_requested - bursts_completed : 16'd0)) &&
        (test_window_q ||
            verdict_pending -> dut.patternUiReg == pattern_length_ui_q &&
          32'(dut.wordsPerRunReg) == 32'(pattern_length_words) &&
          WORD_COUNT_WIDTH'(dut.wordsLeft) ==
            (word_in_burst < pattern_length_words ?
                pattern_length_words - word_in_burst : '0))
  );

  assert_pattern_reader_inv_valid_counted: assert property (
      dut.validCounted |-> test_window_q || verdict_pending
  );

  ////////////
  // Covers //
  ////////////
  cover_pattern_reader_clock_repair_passes: cover property (
      resp_valid && test_type == TYPE_CLOCK_REPAIR && resp_lanes[2:0] == 3'b111
  );

  cover_pattern_reader_valtrain_passes: cover property (
      resp_valid && test_type == TYPE_VALTRAIN && resp_lanes[0]
  );

  cover_pattern_reader_valtrain_passes_with_errors: cover property (
      resp_valid && test_type == TYPE_VALTRAIN && !is_consecutive &&
          resp_lanes[0] && error_count[0] != 0
  );

  cover_pattern_reader_upper_x8_lane_id_passes: cover property (
      resp_valid && test_type == TYPE_PER_LANE_ID && test_lane_map == 3'b010 &&
        resp_lanes[15:8] == 8'hFF
  );

  cover_pattern_reader_lane_map_moves_behind_window: cover property (
      verdict_pending && !req_accepted && $changed(remote_func_lanes) &&
          resp_lanes[3]
  );

  cover_pattern_reader_lfsr_lane_fails: cover property (
      resp_valid && test_type == TYPE_LFSR && !resp_lanes[3] && slot_tested[3]
  );

  cover_pattern_reader_aggregate_fails: cover property (
      resp_valid && is_aggregate && !resp_aggregate
  );

  cover_pattern_reader_aggregate_one_lane_dead: cover property (
      resp_valid && is_aggregate && !resp_aggregate && test_type == TYPE_LFSR &&
          slot_tested[7] &&
      !resp_lanes[4] && resp_lanes[0] && resp_lanes[7] && resp_valid_lane
  );

  // Every Lane is within the threshold, but the total is not
  cover_pattern_reader_aggregate_fails_on_sum: cover property (
      resp_valid && is_aggregate && !resp_aggregate && resp_valid_lane &&
      &(resp_lanes | ~slot_tested[LANE_COUNT-1:0])
  );

  cover_pattern_reader_masked_lane: cover property (
      resp_valid && test_type == TYPE_PER_LANE_ID && masked_lanes[5]
  );

  // Leftover words of the previous burst arrive first, and a good test still
  // passes
  logic leftover_words_seen;
  always_ff @(posedge clk) begin
    if (rst) leftover_words_seen <= 1'b0;
    else if (req_accepted || test_window_q && !pattern_seen) begin
      leftover_words_seen <= (leftover_words_seen && !req_accepted) ||
          in_valid && !valid_is_idle && !pattern_word;
    end
  end

  cover_pattern_reader_leftover_words_pass: cover property (
      resp_valid && leftover_words_seen && test_type == TYPE_LFSR &&
          resp_valid_lane &&
        resp_aggregate && slot_tested[3] && test_threshold == '0
  );

  cover_pattern_reader_valid_passes_after_noise: cover property (
      resp_valid && is_consecutive && test_type == TYPE_VALTRAIN &&
          resp_lanes[0] && moved_after_noise
  );
  logic moved_after_noise;
  always_ff @(posedge clk) begin
    if (rst || req_accepted) moved_after_noise <= 1'b0;
    else if (count_word && piped_moved && is_valtrain_test &&
        valtrain_run_fits == '0) begin
      moved_after_noise <= 1'b1;
    end
  end

  cover_pattern_reader_restart: cover property (test_window_q && req_accepted);
  logic valid_lost;
  always_ff @(posedge clk) begin
    if (rst || req_accepted) valid_lost <= 1'b0;
    else if (count_word && is_data_pattern &&
        piped_mismatches[LANE_COUNT] == VALTRAIN_WORD) begin
      valid_lost <= 1'b1;
    end
  end

  cover_pattern_reader_valid_lost_mid_pattern: cover property (
      resp_valid && valid_lost && is_data_pattern && !resp_valid_lane &&
          resp_lanes[3] &&
        slot_tested[3] && !resp_aggregate
  );
  logic last_valid_lost;
  always_ff @(posedge clk) begin
    if (rst || req_accepted) last_valid_lost <= 1'b0;
    else if (count_word) begin
      last_valid_lost <= piped_mismatches[LANE_COUNT] == VALTRAIN_WORD;
    end
  end

  cover_pattern_reader_valid_lost_at_tail: cover property (
      resp_valid && last_valid_lost && test_type == TYPE_LFSR &&
          !resp_valid_lane &&
        resp_lanes[3] && slot_tested[3] && !resp_aggregate &&
            test_threshold == '0
  );

  cover_pattern_reader_passes_with_words_in_phy: cover property (
      resp_valid && pattern_seen && word_in_burst != '0 &&
          test_type == TYPE_LFSR && !is_burst &&
        32'(word_in_burst) + phy_held_words == 32'(burst_length_words) &&
        resp_valid_lane && resp_aggregate && slot_tested[3] &&
            test_threshold == '0
  );

  // Good test must pass although silence or wrong Valid UI follow the
  // pattern, since the clock continues
  logic silence_behind_seen, valid_high_behind_seen;
  always_ff @(posedge clk) begin
    if (rst || req_accepted) begin
      {silence_behind_seen, valid_high_behind_seen} <= '0;
    end else if (test_window_q && !done && in_valid && pattern_seen && !is_burst &&
        pattern_length_ui_q != '0 &&
             !is_in_burst) begin
      if (valid_is_idle) silence_behind_seen <= 1'b1;
      else if (silence_behind_seen) valid_high_behind_seen <= 1'b1;
    end
  end

  cover_pattern_reader_silence_behind_passes: cover property (
      resp_valid && silence_behind_seen && test_type == TYPE_LFSR &&
          resp_valid_lane &&
        resp_aggregate && slot_tested[3] && test_threshold == '0
  );

  cover_pattern_reader_valid_high_behind_passes: cover property (
      resp_valid && valid_high_behind_seen && test_type == TYPE_LFSR &&
          resp_valid_lane &&
        resp_aggregate && slot_tested[3] && test_threshold == '0
  );

  cover_pattern_reader_valtrain_high_behind_passes: cover property (
      resp_valid && valid_high_behind_seen && test_type == TYPE_VALTRAIN &&
          !is_consecutive && resp_lanes[0] &&
        test_threshold == '0
  );

  cover_pattern_reader_broken_valtrain_run_fails: cover property (
      valtrain_test_done && !resp_lanes[0] && valtrain_run_longest[0] == 5'd12 &&
          valtrain_run_length[0] == 5'd4
  );
  if (WORD_UI > 8) begin : g_part_word
    cover_pattern_reader_partial_word_length_passes: cover property (
        resp_valid && !is_burst && test_type == TYPE_LFSR &&
            pattern_length_ui_q % WORD_UI != 0 &&
          word_in_burst == burst_length_words && resp_valid_lane &&
              resp_aggregate && slot_tested[3] &&
          test_threshold == '0
    );
  end
  logic gap_seen;
  always_ff @(posedge clk) begin
    if (rst || req_accepted) gap_seen <= 1'b0;
    else if (pattern_seen && in_valid && word_is_gap) gap_seen <= 1'b1;
  end
  logic valid_lost_in_burst, valid_lost_at_burst_end;
  always_ff @(posedge clk) begin
    if (rst || req_accepted) begin
      {valid_lost_in_burst, valid_lost_at_burst_end} <= '0;
    end else if (test_window_q && pattern_word && is_burst && valid_is_idle) begin
      valid_lost_in_burst <= 1'b1;
      if (word_in_burst + 1'b1 == burst_length_words) begin
        valid_lost_at_burst_end <= 1'b1;
      end
    end
  end

  cover_pattern_reader_valid_lost_mid_burst: cover property (
      resp_valid && valid_lost_in_burst && !valid_lost_at_burst_end && gap_seen &&
          is_data_pattern && slot_tested[3] &&
        !resp_valid_lane && resp_lanes[3]
  );

  cover_pattern_reader_valid_lost_at_burst_end: cover property (
      resp_valid && valid_lost_at_burst_end && gap_seen && is_data_pattern &&
          slot_tested[3] &&
        !resp_valid_lane && resp_lanes[3]
  );

  cover_pattern_reader_burst_of_16_ui_passes: cover property (
      resp_valid && gap_seen && is_burst && pattern_length_ui_q == 16'd16 &&
          test_type == TYPE_PER_LANE_ID &&
        resp_aggregate && slot_tested[3] && test_threshold == '0
  );

  cover_pattern_reader_burst_of_48_ui_passes: cover property (
      resp_valid && gap_seen && is_burst && pattern_length_ui_q == 16'd48 &&
          test_type == TYPE_LFSR &&
        resp_aggregate && slot_tested[3] && test_threshold == '0
  );

  cover_pattern_reader_burst_with_gap_passes: cover property (
      resp_valid && gap_seen && is_burst && test_type == TYPE_LFSR &&
          resp_aggregate &&
        slot_tested[3] && test_threshold == '0
  );

  cover_pattern_reader_burst_of_unknown_length: cover property (
      resp_valid && gap_seen && is_burst && pattern_length_ui_q == '0 &&
          is_data_pattern && slot_tested[3] &&
        !resp_valid_lane && !resp_lanes[3]
  );

  cover_pattern_reader_first_word_with_done: cover property (
      resp_valid && pattern_seen && !word_counted && is_data_pattern &&
          slot_tested[3] && !resp_lanes[3]
  );

  cover_pattern_reader_first_word_on_start_edge: cover property (
      req_accepted && pattern_word && req_type == TYPE_LFSR
          ##1 (!req_accepted throughout resp_valid [->1])
        ##0 resp_lanes[3] && slot_tested[3]
  );

  // Idle lengths after the first, second and latest burst, and whether any UI
  // was wrong on any Lane or on Valid, including Valid activity between bursts
  // and stray start marks
  logic [4:0] first_gap_words, second_gap_words, gap_words;
  logic wrong_ui_seen, wrong_valid_seen, between_bursts, stray_valid;
  assign between_bursts = req_accepted || !is_in_burst;
  assign stray_valid = word_taken &&
      (in_start ? !between_bursts : between_bursts && in_vld != '0);
  always_ff @(posedge clk) begin
    if (rst || req_accepted) begin
      {first_gap_words, second_gap_words, gap_words} <= '0;
      wrong_ui_seen <= stray_valid || pattern_word && any_mismatches != '0;
      wrong_valid_seen <= stray_valid ||
          pattern_word && ((in_vld ^ VALTRAIN_WORD) & sent_ui_mask) != '0;
    end else if (word_taken) begin
      if (is_in_burst || in_start) gap_words <= '0;
      else if (gap_words != '1) gap_words <= gap_words + 5'd1;
      if (in_start && !is_in_burst && bursts_completed == 16'd1) begin
        first_gap_words <= gap_words;
      end
      if (in_start && !is_in_burst && bursts_completed == 16'd2) begin
        second_gap_words <= gap_words;
      end
      if (stray_valid || pattern_word && any_mismatches != '0) begin
        wrong_ui_seen <= 1'b1;
      end
      if (stray_valid ||
          pattern_word && ((in_vld ^ VALTRAIN_WORD) & sent_ui_mask) != '0) begin
        wrong_valid_seen <= 1'b1;
      end
    end
  end
  for (genvar t = TYPE_VALTRAIN; t <= TYPE_LFSR; t++) begin : g_bursts
    cover_pattern_reader_one_burst_passes: cover property (
        resp_valid && is_burst && test_type == 2'(t) &&
            pattern_length_ui_q == 16'd64 && test_threshold == '0 &&
          bursts_requested == 16'd1 && bursts_completed == 16'd1 &&
              !wrong_ui_seen && resp_valid_lane &&
          resp_aggregate
    );

    cover_pattern_reader_four_bursts_pass: cover property (
        resp_valid && is_burst && test_type == 2'(t) &&
            pattern_length_ui_q == 16'd64 && test_threshold == '0 &&
          bursts_requested == 16'd4 && bursts_completed == 16'd4 &&
              first_gap_words != '0 && !wrong_ui_seen &&
          resp_valid_lane && resp_aggregate
    );

    // Last burst is missing, and enough time for it has passed
    cover_pattern_reader_last_burst_missing: cover property (
        resp_valid && bursts_missing && test_type == 2'(t) &&
            pattern_length_ui_q == 16'd64 && test_threshold == '0 &&
          bursts_requested == 16'd4 && bursts_completed == 16'd3 &&
              first_gap_words != '0 && second_gap_words == first_gap_words &&
          gap_words >= first_gap_words + 5'd2 && !wrong_ui_seen &&
              !resp_valid_lane && !resp_aggregate
    );

    cover_pattern_reader_middle_burst_missing: cover property (
        resp_valid && bursts_missing && test_type == 2'(t) &&
            pattern_length_ui_q == 16'd64 && test_threshold == '0 &&
          bursts_requested == 16'd4 && bursts_completed == 16'd3 &&
              first_gap_words != '0 &&
          second_gap_words == 5'(first_gap_words * 2 + 2) && !wrong_valid_seen &&
              !resp_valid_lane &&
          !resp_aggregate
    );
  end

  // Continuous mode and MBINIT's run of 16 ignore the Iteration Count
  cover_pattern_reader_continuous_ignores_iterations: cover property (
      resp_valid && !is_burst && test_type == TYPE_LFSR &&
          bursts_requested == 16'd4 && test_threshold == '0 &&
        resp_aggregate && slot_tested[3]
  );

  cover_pattern_reader_valtrain_ignores_iterations: cover property (
      resp_valid && is_consecutive && test_type == TYPE_VALTRAIN &&
          bursts_requested == 16'd4 && resp_lanes[0]
  );

endmodule

bind PatternReaderView pattern_reader_fv u_fv (.*);

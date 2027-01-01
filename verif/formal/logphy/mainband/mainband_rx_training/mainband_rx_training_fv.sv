// Checks a training test from the PHY's words to the verdict, through the real
// aligner and pattern reader. The first words of a test may hold earlier
// samples.

module mainband_rx_training_fv
  import verif_cfg_pkg::*;
#(
  localparam int WORD_UI = SER_RATIO,
  localparam int LANE_COUNT = N_LANES,

  // Width of a position in a word, WORD_UI included
  localparam int WORD_PLACE_WIDTH = $clog2(WORD_UI) + 1
) (
  input logic clk,
  input logic rst,
  input logic ctrl_mainbandActive,
  input logic ctrl_activeParked,
  input logic ctrl_activeEcho,
  input logic rx_valid,
  input logic [WORD_UI-1:0] rx_vld,
  input logic [LANE_COUNT*WORD_UI-1:0] rx_data,
  input logic rd_start,
  input logic rd_done,
  input logic rd_increment,
  input logic [1:0] rd_type,
  input logic rd_aggregate,
  input logic [15:0] rd_threshold,
  input logic rd_consecutive,
  input logic rd_burst,
  input logic [15:0] rd_ui,
  input logic [15:0] rd_iterations,

  // Idle Count modulo 8
  input logic [2:0] rd_idle_ui,
  input logic [2:0] rd_lanes,
  input logic [LANE_COUNT-1:0] rd_lane_mask,
  input logic rd_resp_valid,
  input logic [LANE_COUNT-1:0] rd_resp_lanes,
  input logic rd_resp_valid_lane,

  // Left unconnected, so the formal tool may pick any value
  input logic [$clog2(WORD_UI)-1:0] remote_phase,
  input logic [$clog2(LANE_COUNT)-1:0] tracked_lane,
  input logic burst_begin,

  // Any position in a raw word
  input logic [WORD_PLACE_WIDTH-1:0] raw_place
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [1:0] TYPE_VALID = 2'd1, TYPE_PER_LANE_ID = 2'd2;

  // Test window from its start edge on, and the request of the test
  logic test_window_q, test_window, aggregate_q, burst_q;
  logic [1:0] test_type_q, test_type;
  logic is_consecutive_q, is_consecutive;
  logic [15:0] test_threshold_q, burst_ui_q, iterations_q;
  assign test_window = test_window_q || rd_start;
  assign test_type = rd_start ? rd_type : test_type_q;
  assign is_consecutive = rd_start ? rd_consecutive : is_consecutive_q;
  always_ff @(posedge clk) begin
    if (rst) begin
      test_window_q <= 1'b0;
    end else begin
      test_window_q <= rd_start || test_window_q && !rd_done;
      if (rd_start) begin
        {test_type_q, is_consecutive_q, aggregate_q, burst_q, test_threshold_q,
            burst_ui_q, iterations_q} <=
          {rd_type, rd_consecutive, rd_aggregate, rd_burst, rd_threshold,
           rd_ui, rd_iterations};
      end
    end
  end

  /////////////////////////
  // Floating Valid Lane //
  /////////////////////////
  // MBINIT.REPAIRVAL is the first test of Valid. The remote driver is off until
  // the first UI of the pattern, and the local Receiver samples the floating
  // Lane during all of clock repair. The driver is off again after the last UI
  // while the clock runs its postamble, so MBINIT.REVERSALMB starts the same
  // way with the Lane IDs.
  //
  // PHY may hold PHY_SAMPLE_UI of those samples, and the word in which the
  // pattern starts can hold more, so the first words are arbitrary. Every later
  // word is the pattern at any phase.
  localparam int PHY_SAMPLE_UI = 32;
  localparam int JUNK_WORDS = (PHY_SAMPLE_UI + 2*WORD_UI - 2) / WORD_UI;

  // Valid is counted as received, so any 16 iterations pass. The aligner
  // searches for the position of the Lane IDs and may first have to leave a
  // position that noise produced. So 24 of the 128 iterations and a margin of
  // some words are required there.
  localparam int ENOUGH_ID_WORDS = 384 / WORD_UI + 8;
  logic [WORD_UI-1:0] valid_word;
  always_comb begin
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      valid_word[ui_index] = 3'(3'(ui_index) - remote_phase[2:0]) < 3'd4;
    end
  end

  logic [$clog2(JUNK_WORDS+1)-1:0] junk_words, junk_words_now;
  function automatic logic [15:0] per_lane_id(
      logic [$clog2(LANE_COUNT)-1:0] lane_index);
    return {4'b1010, 8'(lane_index), 4'b1010};
  endfunction
  function automatic logic [WORD_UI-1:0] id_word(
      logic [$clog2(LANE_COUNT)-1:0] lane_index, logic [3:0] id_offset);
    logic [15:0] id;
    id = per_lane_id(lane_index);
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      id_word[ui_index] =
          id[4'(4'(ui_index) - id_offset)];
    end
  endfunction
  logic good_word;
  assign good_word = rx_vld == valid_word &&
    (test_type != TYPE_PER_LANE_ID ||
        rx_data[tracked_lane*WORD_UI +: WORD_UI] == id_word(tracked_lane,
        4'(remote_phase)));

  logic [$clog2(ENOUGH_ID_WORDS+1)-1:0] good_words, good_words_now;
  assign junk_words_now = rd_start ? '0 : junk_words;
  assign good_words_now = rd_start ? '0 : good_words;
  always_ff @(posedge clk) begin
    if (rst) begin
      {junk_words, good_words} <= '0;
    end else begin
      junk_words <= junk_words_now;
      good_words <= good_words_now;
      if (test_window && rx_valid && (rd_start || !rd_done)) begin
        if (32'(junk_words_now) != JUNK_WORDS) begin
          junk_words <= junk_words_now + 1'b1;
        end else if (32'(good_words_now) != ENOUGH_ID_WORDS) begin
          good_words <= good_word ? good_words_now + 1'b1 : '0;
        end
      end
    end
  end

  // LTSM holds the Lane map while a window is open
  assume_mainband_rx_training_lanes_held: assume property (
      test_window_q && !rd_start |-> $stable(rd_lanes)
  );

  // Only a Lane in use has a verdict
  logic lane_used, lane_in_map;
  always_comb begin
    case (rd_lanes)
      3'b001: lane_in_map = 32'(tracked_lane) < LANE_COUNT/2;
      3'b010: lane_in_map = 32'(tracked_lane) >= LANE_COUNT/2;
      3'b011: lane_in_map = 1'b1;
      3'b100: lane_in_map = 32'(tracked_lane) < LANE_COUNT/4;
      3'b101: begin
        lane_in_map = 32'(tracked_lane) >= LANE_COUNT/4 &&
            32'(tracked_lane) < LANE_COUNT/2;
      end
      default: lane_in_map = 1'b0;
    endcase
  end
  always_ff @(posedge clk) begin
    if (rd_start) lane_used <= lane_in_map && !rd_lane_mask[tracked_lane];
  end

  assume_mainband_rx_training_fixed: assume property ($stable(tracked_lane));

  // One pattern, so one phase in each test
  assume_mainband_rx_training_phase: assume property (
      rd_start || $stable(remote_phase)
  );

  // Active is down in every window, which the LTSM proves
  assume_mainband_rx_training_no_active: assume property (
      test_window |-> !ctrl_mainbandActive
  );

  // No window opens before the falling edge of Active has shut the gate. The
  // gate then stays shut, as in mainband_rx_domain.
  logic gate_shut, gate_was_shut;
  logic [2:0] edges_since_active;
  mainband_rx_gate_model #(.SEPARATE(SEPARATE)) u_gate (
    .clk, .rst, .active(ctrl_mainbandActive), .parked(ctrl_activeParked),
    .echo(ctrl_activeEcho), .edges_since_active, .shut(gate_shut));
  always_ff @(posedge clk) begin
    gate_was_shut <= rst || !ctrl_mainbandActive && (gate_shut ||
        gate_was_shut);
  end

  assume_mainband_rx_training_no_start_late: assume property (
      rd_start |-> gate_shut
  );

  assume_mainband_rx_training_gate_keeps_shut: assume property (
      gate_was_shut && !ctrl_mainbandActive |-> gate_shut
  );
  pattern_reader_request_props #(.CLIENT_IS_DUT(1'b0)) u_req (
    .clk, .rst, .req_valid(rd_start), .req_type(rd_type),
    .req_aggregate(rd_aggregate), .req_consecutive(rd_consecutive),
    .req_burst(rd_burst), .req_ui(rd_ui));

  // Valid passes "if at least 16 consecutive iterations" were detected, and
  // only then. Any 16 iterations in this window count.
  logic valid_word_in, valid_run_found, valid_verdict;
  logic [7:0][4:0] valid_run_length, valid_longest_run;
  logic [7:0] valid_run_open, valid_run_fits;
  assign valid_word_in = rx_valid && (rd_start || test_window_q && !rd_done) &&
                       test_type == TYPE_VALID && is_consecutive;
  assign valid_verdict = rd_resp_valid && test_type_q == TYPE_VALID &&
      is_consecutive_q;
  pattern_runs_model #(.S(WORD_UI), .UI(8), .PATTERN(8'h0F),
      .STEP(1)) u_val_runs (
    .clk, .rst, .start(rd_start), .word(valid_word_in), .lane(rx_vld),
    .found(valid_run_found), .len(valid_run_length), .most(valid_longest_run),
        .open(valid_run_open),
    .pos(), .fits(valid_run_fits));

  assert_mainband_rx_training_valid_passes: assert property (
      valid_verdict && valid_run_found |-> rd_resp_lanes[0]
  );

  assert_mainband_rx_training_valid_sound: assert property (
      valid_verdict && !valid_run_found |-> !rd_resp_lanes[0]
  );

  // Exactly 16 iterations with wrong UI on both sides, and 15 iterations, from
  // each UI
  for (genvar id_offset = 0; id_offset < 8; id_offset++) begin : g_val_from
    cover_mainband_rx_training_valid_just: cover property (
        valid_verdict && valid_longest_run[id_offset] == 5'd16 &&
            valid_run_length[id_offset] == '0 &&
          valid_run_fits == '0 && rd_resp_lanes[0]
    );

    cover_mainband_rx_training_valid_short: cover property (
        valid_verdict && valid_longest_run[id_offset] == 5'd15 &&
            valid_run_length[id_offset] == '0 &&
          valid_run_fits == '0 && !rd_resp_lanes[0]
    );
  end

  // Good Lane also passes the test of Lane IDs, regardless of errors on the
  // other Lanes
  logic [LANE_COUNT*WORD_UI-1:0] previous_data;
  always_ff @(posedge clk) begin
    if (rst) previous_data <= '0;
    else if (rx_valid) previous_data <= rx_data;
  end

  // Edge that starts the next test already masks with the Lanes of that
  // test. The models here take a whole ID per word, so with words of 8 UI only
  // pattern_reader judges the tests of consecutive IDs.
  logic lane_id_test;
  assign lane_id_test = WORD_UI > 8 && rd_resp_valid && !rd_start &&
      test_type_q == TYPE_PER_LANE_ID &&
                   is_consecutive_q && !aggregate_q;

  assert_mainband_rx_training_id_passes: assert property (
      lane_id_test && 32'(good_words) == ENOUGH_ID_WORDS |->
        rd_resp_valid_lane && (rd_resp_lanes[tracked_lane] || !lane_used)
  );

  cover_mainband_rx_training_id_passes: cover property (
      lane_id_test && 32'(good_words) == ENOUGH_ID_WORDS && lane_used &&
          4'(remote_phase) >= 4'd8
  );

  // Pass also requires 16 consecutive IDs. In Burst mode, used only by debug
  // tests, a run may continue after an idle.
  localparam int ID_RUN_WORDS = 256 / WORD_UI - 1;
  logic [3:0] id_run, longest_id_run;
  logic [WORD_UI-1:0] last_id_word, lane_word;
  logic is_id;
  assign lane_word = rx_data[tracked_lane*WORD_UI +: WORD_UI];
  always_comb begin
    is_id = 1'b0;
    for (int id_offset = 0; id_offset < 16; id_offset++) begin
      is_id |= lane_word ==
          id_word(tracked_lane, 4'(id_offset));
    end
  end
  always_ff @(posedge clk) begin
    if (rst) {id_run, longest_id_run} <= '0;
    else if (test_window && rx_valid) begin
      logic [3:0] run_length;
      run_length = !is_id ? 4'd0 :
          rd_start || id_run == 0 || lane_word != last_id_word ? 4'd1 :
          32'(id_run) == ID_RUN_WORDS ? id_run : id_run + 4'd1;
      id_run <= run_length;
      last_id_word <= lane_word;
      longest_id_run <= rd_start ||
          run_length > longest_id_run ? run_length : longest_id_run;
    end else if (rd_start) {id_run, longest_id_run} <= '0;
  end

  assert_mainband_rx_training_id_sound: assert property (
      lane_id_test && !burst_q && lane_used && rd_resp_lanes[tracked_lane] &&
        passed_now == raw_place |-> 32'(longest_id_run) == ID_RUN_WORDS
  );

  ////////////////////////////////
  // Lane IDs after a low Valid //
  ////////////////////////////////
  // After Valid was low for 8 UI, its rising edge shows where a group starts.
  // From then on a Lane passes only on 16 consecutive IDs. Their position, the
  // data ahead of them and errors on the other Lanes make no difference. An ID
  // is two groups long. The IDs may start with either group, as the first group
  // may have been lost.
  localparam int LOST_WORDS = 128 / WORD_UI;
  logic from_quiet, from_quiet_now, quiet_begin, word_whole;
  logic [WORD_UI-1:0] previous_valid;
  logic [2*WORD_UI-1:0] valid_two_words;
  always_ff @(posedge clk) begin
    if (rst) previous_valid <= '1;
    else if (rx_valid) previous_valid <= rx_vld;
  end
  assign valid_two_words = {rx_vld, previous_valid};

  // Only the first rising edge of a word counts
  logic rose_before;
  always_comb begin
    rose_before = 1'b0;
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      rose_before |= ui_index < 32'(remote_phase) && rx_vld[ui_index] &&
                     (valid_two_words >> (WORD_UI + ui_index - 8) &
                         (2*WORD_UI)'(8'hFF)) == '0;
    end
  end
  assign quiet_begin = test_window && is_consecutive &&
      test_type == TYPE_PER_LANE_ID && rx_valid &&
    burst_begin &&
        (valid_two_words >> (WORD_UI + 32'(remote_phase) - 8) &
        (2*WORD_UI)'(8'hFF)) == '0 &&
    !rose_before && (rx_vld >> remote_phase) == (valid_word >> remote_phase);
  assign from_quiet_now = quiet_begin ||
    from_quiet && !rd_start && (!rx_valid || rx_vld == valid_word);

  // Remote's word that this PHY word completes
  assign word_whole = rx_valid && (rd_start || !rd_done) && from_quiet_now &&
    (remote_phase == '0 || !quiet_begin);
  function automatic logic in_map(logic [2:0] map, int lane_index);
    case (map)
      3'b001: return lane_index < LANE_COUNT/2;
      3'b010: return lane_index >= LANE_COUNT/2;
      3'b011: return 1'b1;
      3'b100: return lane_index < LANE_COUNT/4;
      3'b101: return lane_index >= LANE_COUNT/4 && lane_index < LANE_COUNT/2;
      default: return 1'b0;
    endcase
  endfunction
  logic [LANE_COUNT-1:0] lane_mask_q, shows_id;
  logic [WORD_UI-1:0] sent_word[LANE_COUNT];
  for (genvar lane_index = 0; lane_index < LANE_COUNT;
       lane_index++) begin : g_sent
    assign sent_word[lane_index] = remote_phase == '0 ?
        rx_data[lane_index*WORD_UI +: WORD_UI] :
      WORD_UI'({rx_data[lane_index*WORD_UI +: WORD_UI],
          previous_data[lane_index*WORD_UI +: WORD_UI]} >> remote_phase);
    assign shows_id[lane_index] = in_map(rd_lanes, lane_index) &&
      !(rd_start ? rd_lane_mask[lane_index] : lane_mask_q[lane_index]) &&
      sent_word[lane_index] ==
          WORD_UI'({(WORD_UI/16+1){per_lane_id(
          $bits(tracked_lane)'(lane_index))}});
  end

  // First index is the group at which the IDs start. Groups of the next
  // word may also be complete in this PHY word, and the reader may already have
  // received them, so last_id covers them.
  logic [1:0][4:0] id_bits, ids_now, ids_next;
  logic [1:0] front, front_now, front_next;
  logic had_sixteen, had_sixteen_now, last_id, last_id_now;
  logic [2*WORD_UI-1:0] lane_two_words;
  assign lane_two_words = {rx_data[tracked_lane*WORD_UI +: WORD_UI],
      previous_data[tracked_lane*WORD_UI +: WORD_UI]};
  always_comb begin
    logic [15:0] id;
    logic [7:0] group;
    id = per_lane_id(tracked_lane);
    ids_next = quiet_begin ? '0 : id_bits;
    front_next = quiet_begin ? '0 : front;
    ids_now = ids_next;
    front_now = front_next;
    had_sixteen_now = !quiet_begin && had_sixteen;
    last_id_now = 1'b0;
    for (int group_index =
        0; group_index < 2 * WORD_UI / 8; group_index++) begin
      int start_ui;
      start_ui = 8 * group_index + (remote_phase == '0 ?
          WORD_UI : 32'(remote_phase));
      group = 8'(lane_two_words >> start_ui);
      if (start_ui + 8 <= 2 * WORD_UI) begin
        for (int id_group = 0; id_group < 2; id_group++) begin
          if (group_index % 2 == id_group) begin
            front_next[id_group] = group == id[7:0];
          end else begin
            ids_next[id_group] = !(front_next[id_group] &&
                group == id[15:8]) ? '0 :
              ids_next[id_group] == 5'd16 ? 5'd16 : ids_next[id_group] + 5'd1;
            if (ids_next[id_group] == 5'd16) begin
              if (group_index < WORD_UI / 8) had_sixteen_now = 1'b1;
              else last_id_now = 1'b1;
            end
          end
        end
      end
      if (group_index == WORD_UI / 8 - 1) begin
        {ids_now, front_now} = {ids_next, front_next};
      end
    end
  end
  always_ff @(posedge clk) begin
    if (rst) begin
      {from_quiet, id_bits, front, had_sixteen, last_id} <= '0;
      lane_mask_q <= '0;
    end else begin
      from_quiet <= from_quiet_now;
      if (rd_start) lane_mask_q <= rd_lane_mask;
      if (word_whole) begin
        {id_bits, front, had_sixteen, last_id} <=
          {ids_now, front_now, had_sixteen_now, last_id_now};
      end else if (quiet_begin) {id_bits, front, had_sixteen, last_id} <= '0;
    end
  end

  // An earlier run may already have passed the Lane. So the second rule applies
  // only if Valid was low until the pattern and the Lane had not yet received
  // 16 IDs.
  logic valid_low_so_far, first_begin;
  always_ff @(posedge clk) begin
    if (rst) begin
      {valid_low_so_far, first_begin} <= '0;
    end else begin
      if (test_window && rx_valid) begin
        valid_low_so_far <= (rd_start || valid_low_so_far) && rx_vld == '0;
      end else if (rd_start) valid_low_so_far <= 1'b1;
      if (quiet_begin) begin
        first_begin <=
          (rd_start ||
              valid_low_so_far && 32'(longest_id_run) != ID_RUN_WORDS) &&
          (rx_vld & ~({WORD_UI{1'b1}} << remote_phase)) == '0;
      end else if (rd_start) first_begin <= 1'b0;
    end
  end

  assert_mainband_rx_training_id_all: assert property (
      lane_id_test && !burst_q && from_quiet && lane_used && had_sixteen |->
        rd_resp_lanes[tracked_lane]
  );

  assert_mainband_rx_training_id_only: assert property (
      lane_id_test && !burst_q && from_quiet && lane_used && first_begin &&
        rd_resp_lanes[tracked_lane] && passed_now == raw_place |->
            had_sixteen || last_id
  );

  // The same in Burst mode, where a run may continue from before the idle
  assert_mainband_rx_training_id_all_burst: assert property (
      lane_id_test && burst_q && from_quiet && lane_used && had_sixteen |->
        rd_resp_lanes[tracked_lane]
  );

  assert_mainband_rx_training_id_only_burst: assert property (
      lane_id_test && burst_q && from_quiet && lane_used && first_begin &&
        rd_resp_lanes[tracked_lane] && passed_now == raw_place |->
            had_sixteen || last_id
  );

  // Any Lane can be the tracked one
  for (genvar lane_index = 0; lane_index < LANE_COUNT;
       lane_index++) begin : g_watched
    cover_mainband_rx_training_watched: cover property (
        32'(tracked_lane) == lane_index && lane_id_test && lane_used
    );
  end

  // Lane passes although a word before its run was wrong on every Lane
  logic all_wrong;
  always_ff @(posedge clk) begin
    if (rst || quiet_begin) all_wrong <= 1'b0;
    else if (word_whole && shows_id == '0) all_wrong <= 1'b1;
  end

  cover_mainband_rx_training_id_exact: cover property (
      lane_id_test && from_quiet && lane_used && all_wrong && had_sixteen &&
          4'(remote_phase) >= 4'd8
  );

  cover_mainband_rx_training_id_late: cover property (
      lane_id_test && from_quiet && lane_used && had_sixteen &&
          id_bits[1] == 5'd16
  );

  // If the reader was not given the burst length, the bursts may arrive in any
  // form
  logic unknown_length_q;
  assign unknown_length_q = burst_q && !is_consecutive_q && burst_ui_q == '0;
  burst_errors_fv #(.WORD_UI(WORD_UI), .LANE_COUNT(LANE_COUNT)) u_burst (
    .mine_now(), .mine(), .begins(), .first_burst_ui(),
    .wrong(), .idle_count(), .next_gap_ui(), .noise(),
    .clk, .rst, .rx_valid, .rx_vld, .rx_data, .rd_start, .rd_done, .rd_type,
    .rd_threshold, .rd_consecutive, .rd_burst, .rd_ui, .rd_iterations,
    .rd_idle_ui, .rd_resp_valid, .rd_resp_lanes, .rd_resp_valid_lane,
    .tracked_lane, .lane_used, .rd_increment);

  // `io_test_framed` shows the aligner a known pattern only while such a test
  // is open. The reader's outputs to the aligner are proven here for an open
  // test, and the aligner's own checkers assume them while that signal is high.
  assert_mainband_rx_training_framed: assert property (
      dut.aligner.io_test_framed |-> test_window && u_burst.mine_now
  );

  // Verdict is visible during the whole test, for the words so far
  logic shown;
  assign shown = test_window_q && !rd_start || rd_resp_valid;

  // Bursts of unknown length cannot be distinguished, so a missing one could
  // not be detected. Such a test therefore never passes, at any threshold.
  assert_mainband_rx_training_unknown_fails: assert property (
      shown && !rd_start && unknown_length_q |->
        !rd_resp_valid_lane &&
        (test_type_q == TYPE_VALID ?
            !rd_resp_lanes[0] : !rd_resp_lanes[tracked_lane] || !lane_used)
  );

  // Such a test still gets its verdict on the edge that accepts done
  assert_mainband_rx_training_verdict_comes: assert property (
      test_window_q && !rd_start && rd_done |=> rd_resp_valid
  );

  // State of the reader between two words of a test, one entry for each slot.
  // The last slot is that of Valid.
  logic [16:0] pattern_count[LANE_COUNT+1];
  logic [WORD_UI-1:0] wrong_in_pipe [LANE_COUNT+1], wrong_result[LANE_COUNT+1];
  logic [WORD_PLACE_WIDTH-1:0] wrong_count[LANE_COUNT+1];
  logic pass_held[LANE_COUNT+1];
  assign pattern_count[0] = dut.patternReader.patternCounterReg_0;
  assign wrong_in_pipe[0] = dut.patternReader.xorPipe_0;
  assign wrong_result[0] = dut.patternReader.xorResult_0;
  assign wrong_count[0] = dut.patternReader.popCountPipe_0;
  assign pass_held[0] = dut.patternReader.slotPassHeld_0;
  assign pattern_count[1] = dut.patternReader.patternCounterReg_1;
  assign wrong_in_pipe[1] = dut.patternReader.xorPipe_1;
  assign wrong_result[1] = dut.patternReader.xorResult_1;
  assign wrong_count[1] = dut.patternReader.popCountPipe_1;
  assign pass_held[1] = dut.patternReader.slotPassHeld_1;
  assign pattern_count[2] = dut.patternReader.patternCounterReg_2;
  assign wrong_in_pipe[2] = dut.patternReader.xorPipe_2;
  assign wrong_result[2] = dut.patternReader.xorResult_2;
  assign wrong_count[2] = dut.patternReader.popCountPipe_2;
  assign pass_held[2] = dut.patternReader.slotPassHeld_2;
  assign pattern_count[3] = dut.patternReader.patternCounterReg_3;
  assign wrong_in_pipe[3] = dut.patternReader.xorPipe_3;
  assign wrong_result[3] = dut.patternReader.xorResult_3;
  assign wrong_count[3] = dut.patternReader.popCountPipe_3;
  assign pass_held[3] = dut.patternReader.slotPassHeld_3;
  assign pattern_count[4] = dut.patternReader.patternCounterReg_4;
  assign wrong_in_pipe[4] = dut.patternReader.xorPipe_4;
  assign wrong_result[4] = dut.patternReader.xorResult_4;
  assign wrong_count[4] = dut.patternReader.popCountPipe_4;
  assign pass_held[4] = dut.patternReader.slotPassHeld_4;
  assign pattern_count[5] = dut.patternReader.patternCounterReg_5;
  assign wrong_in_pipe[5] = dut.patternReader.xorPipe_5;
  assign wrong_result[5] = dut.patternReader.xorResult_5;
  assign wrong_count[5] = dut.patternReader.popCountPipe_5;
  assign pass_held[5] = dut.patternReader.slotPassHeld_5;
  assign pattern_count[6] = dut.patternReader.patternCounterReg_6;
  assign wrong_in_pipe[6] = dut.patternReader.xorPipe_6;
  assign wrong_result[6] = dut.patternReader.xorResult_6;
  assign wrong_count[6] = dut.patternReader.popCountPipe_6;
  assign pass_held[6] = dut.patternReader.slotPassHeld_6;
  assign pattern_count[7] = dut.patternReader.patternCounterReg_7;
  assign wrong_in_pipe[7] = dut.patternReader.xorPipe_7;
  assign wrong_result[7] = dut.patternReader.xorResult_7;
  assign wrong_count[7] = dut.patternReader.popCountPipe_7;
  assign pass_held[7] = dut.patternReader.slotPassHeld_7;
  assign pattern_count[8] = dut.patternReader.patternCounterReg_8;
  assign wrong_in_pipe[8] = dut.patternReader.xorPipe_8;
  assign wrong_result[8] = dut.patternReader.xorResult_8;
  assign wrong_count[8] = dut.patternReader.popCountPipe_8;
  assign pass_held[8] = dut.patternReader.slotPassHeld_8;
  assign pattern_count[9] = dut.patternReader.patternCounterReg_9;
  assign wrong_in_pipe[9] = dut.patternReader.xorPipe_9;
  assign wrong_result[9] = dut.patternReader.xorResult_9;
  assign wrong_count[9] = dut.patternReader.popCountPipe_9;
  assign pass_held[9] = dut.patternReader.slotPassHeld_9;
  assign pattern_count[10] = dut.patternReader.patternCounterReg_10;
  assign wrong_in_pipe[10] = dut.patternReader.xorPipe_10;
  assign wrong_result[10] = dut.patternReader.xorResult_10;
  assign wrong_count[10] = dut.patternReader.popCountPipe_10;
  assign pass_held[10] = dut.patternReader.slotPassHeld_10;
  assign pattern_count[11] = dut.patternReader.patternCounterReg_11;
  assign wrong_in_pipe[11] = dut.patternReader.xorPipe_11;
  assign wrong_result[11] = dut.patternReader.xorResult_11;
  assign wrong_count[11] = dut.patternReader.popCountPipe_11;
  assign pass_held[11] = dut.patternReader.slotPassHeld_11;
  assign pattern_count[12] = dut.patternReader.patternCounterReg_12;
  assign wrong_in_pipe[12] = dut.patternReader.xorPipe_12;
  assign wrong_result[12] = dut.patternReader.xorResult_12;
  assign wrong_count[12] = dut.patternReader.popCountPipe_12;
  assign pass_held[12] = dut.patternReader.slotPassHeld_12;
  assign pattern_count[13] = dut.patternReader.patternCounterReg_13;
  assign wrong_in_pipe[13] = dut.patternReader.xorPipe_13;
  assign wrong_result[13] = dut.patternReader.xorResult_13;
  assign wrong_count[13] = dut.patternReader.popCountPipe_13;
  assign pass_held[13] = dut.patternReader.slotPassHeld_13;
  assign pattern_count[14] = dut.patternReader.patternCounterReg_14;
  assign wrong_in_pipe[14] = dut.patternReader.xorPipe_14;
  assign wrong_result[14] = dut.patternReader.xorResult_14;
  assign wrong_count[14] = dut.patternReader.popCountPipe_14;
  assign pass_held[14] = dut.patternReader.slotPassHeld_14;
  assign pattern_count[15] = dut.patternReader.patternCounterReg_15;
  assign wrong_in_pipe[15] = dut.patternReader.xorPipe_15;
  assign wrong_result[15] = dut.patternReader.xorResult_15;
  assign wrong_count[15] = dut.patternReader.popCountPipe_15;
  assign pass_held[15] = dut.patternReader.slotPassHeld_15;
  assign pattern_count[16] = dut.patternReader.patternCounterReg_16;
  assign wrong_in_pipe[16] = dut.patternReader.xorPipe_16;
  assign wrong_result[16] = dut.patternReader.validXor;
  assign wrong_count[16] = dut.patternReader.popCountPipe_16;
  assign pass_held[16] = dut.patternReader.slotPassHeld_16;
  logic piped;

  // Aligner's output word, for the proof helpers
  logic [LANE_COUNT*WORD_UI-1:0] aligned;
  assign aligned = {
    dut.aligner.io_out_data_15, dut.aligner.io_out_data_14,
    dut.aligner.io_out_data_13, dut.aligner.io_out_data_12,
    dut.aligner.io_out_data_11, dut.aligner.io_out_data_10,
    dut.aligner.io_out_data_9, dut.aligner.io_out_data_8,
    dut.aligner.io_out_data_7, dut.aligner.io_out_data_6,
    dut.aligner.io_out_data_5, dut.aligner.io_out_data_4,
    dut.aligner.io_out_data_3, dut.aligner.io_out_data_2,
    dut.aligner.io_out_data_1, dut.aligner.io_out_data_0};
  assign piped = dut.patternReader.detectPipeValid;

  // Reader uses the request with which the test opened
  assert_mainband_rx_training_h_ctrl: assert property (
      test_window_q == (dut.patternReader.state == 2'd1) &&
        (test_window_q ||
            rd_resp_valid -> dut.patternReader.patternTypeReg == test_type_q &&
          dut.patternReader.doConsecutiveCountReg == is_consecutive_q &&
          dut.patternReader.comparisonModeReg == aggregate_q &&
          dut.patternReader.burstModeReg == burst_q &&
          (is_consecutive_q -> dut.patternReader.burstsLeft == '0) &&
          dut.patternReader.patternUiReg == (is_consecutive_q ?
              '0 : burst_ui_q) &&
          (is_consecutive_q ||
              dut.patternReader.errorThresholdReg == test_threshold_q))
  );

  assert_mainband_rx_training_h_used: assert property (
      test_window_q && !rd_start |->
        lane_used == (lane_in_map &&
            !dut.patternReader.laneMask_r[tracked_lane])
  );
  logic [WORD_UI-1:0] raw_lane_words[LANE_COUNT];
  assign raw_lane_words[0] = {dut.aligner.prevData_0, previous_data[0*WORD_UI]};
  assign raw_lane_words[1] = {dut.aligner.prevData_1, previous_data[1*WORD_UI]};
  assign raw_lane_words[2] = {dut.aligner.prevData_2, previous_data[2*WORD_UI]};
  assign raw_lane_words[3] = {dut.aligner.prevData_3, previous_data[3*WORD_UI]};
  assign raw_lane_words[4] = {dut.aligner.prevData_4, previous_data[4*WORD_UI]};
  assign raw_lane_words[5] = {dut.aligner.prevData_5, previous_data[5*WORD_UI]};
  assign raw_lane_words[6] = {dut.aligner.prevData_6, previous_data[6*WORD_UI]};
  assign raw_lane_words[7] = {dut.aligner.prevData_7, previous_data[7*WORD_UI]};
  assign raw_lane_words[8] = {dut.aligner.prevData_8, previous_data[8*WORD_UI]};
  assign raw_lane_words[9] = {dut.aligner.prevData_9, previous_data[9*WORD_UI]};
  assign raw_lane_words[10] = {dut.aligner.prevData_10,
      previous_data[10*WORD_UI]};
  assign raw_lane_words[11] = {dut.aligner.prevData_11,
      previous_data[11*WORD_UI]};
  assign raw_lane_words[12] = {dut.aligner.prevData_12,
      previous_data[12*WORD_UI]};
  assign raw_lane_words[13] = {dut.aligner.prevData_13,
      previous_data[13*WORD_UI]};
  assign raw_lane_words[14] = {dut.aligner.prevData_14,
      previous_data[14*WORD_UI]};
  assign raw_lane_words[15] = {dut.aligner.prevData_15,
      previous_data[15*WORD_UI]};

  ////////////////////
  // Lane ID search //
  ////////////////////
  // aligner_ui is the UI of the last raw word at which an output word starts.
  // The position matches Valid if that UI starts a group. The IDs then start
  // there or one group later. left_place is the position of the last output
  // word.
  logic lane_id_search, place_frames, place_right, held_on, fresh, moved_in,
      broken_in;
  logic was_framed, was_right, pipe_vld, pipe_lane, pipe_late;
  logic late_dirty;
  logic [3:0] aligner_ui;
  logic [4:0] lane_run, late_run, valid_run;
  logic [WORD_PLACE_WIDTH-1:0] left_place, left_place_q;
  logic [$clog2(LOST_WORDS)-1:0] valid_missed;
  logic [4:0] late_count[LANE_COUNT];
  logic [3:0] late_wrong[LANE_COUNT];
  logic [LANE_COUNT-1:0] late_open;
  assign late_count[0] = dut.patternReader.lateCount_0;
  assign late_wrong[0] = dut.patternReader.lateWrongPipe_0;
  assign late_open[0] = dut.patternReader.lateDirty_0;
  assign late_count[1] = dut.patternReader.lateCount_1;
  assign late_wrong[1] = dut.patternReader.lateWrongPipe_1;
  assign late_open[1] = dut.patternReader.lateDirty_1;
  assign late_count[2] = dut.patternReader.lateCount_2;
  assign late_wrong[2] = dut.patternReader.lateWrongPipe_2;
  assign late_open[2] = dut.patternReader.lateDirty_2;
  assign late_count[3] = dut.patternReader.lateCount_3;
  assign late_wrong[3] = dut.patternReader.lateWrongPipe_3;
  assign late_open[3] = dut.patternReader.lateDirty_3;
  assign late_count[4] = dut.patternReader.lateCount_4;
  assign late_wrong[4] = dut.patternReader.lateWrongPipe_4;
  assign late_open[4] = dut.patternReader.lateDirty_4;
  assign late_count[5] = dut.patternReader.lateCount_5;
  assign late_wrong[5] = dut.patternReader.lateWrongPipe_5;
  assign late_open[5] = dut.patternReader.lateDirty_5;
  assign late_count[6] = dut.patternReader.lateCount_6;
  assign late_wrong[6] = dut.patternReader.lateWrongPipe_6;
  assign late_open[6] = dut.patternReader.lateDirty_6;
  assign late_count[7] = dut.patternReader.lateCount_7;
  assign late_wrong[7] = dut.patternReader.lateWrongPipe_7;
  assign late_open[7] = dut.patternReader.lateDirty_7;
  assign late_count[8] = dut.patternReader.lateCount_8;
  assign late_wrong[8] = dut.patternReader.lateWrongPipe_8;
  assign late_open[8] = dut.patternReader.lateDirty_8;
  assign late_count[9] = dut.patternReader.lateCount_9;
  assign late_wrong[9] = dut.patternReader.lateWrongPipe_9;
  assign late_open[9] = dut.patternReader.lateDirty_9;
  assign late_count[10] = dut.patternReader.lateCount_10;
  assign late_wrong[10] = dut.patternReader.lateWrongPipe_10;
  assign late_open[10] = dut.patternReader.lateDirty_10;
  assign late_count[11] = dut.patternReader.lateCount_11;
  assign late_wrong[11] = dut.patternReader.lateWrongPipe_11;
  assign late_open[11] = dut.patternReader.lateDirty_11;
  assign late_count[12] = dut.patternReader.lateCount_12;
  assign late_wrong[12] = dut.patternReader.lateWrongPipe_12;
  assign late_open[12] = dut.patternReader.lateDirty_12;
  assign late_count[13] = dut.patternReader.lateCount_13;
  assign late_wrong[13] = dut.patternReader.lateWrongPipe_13;
  assign late_open[13] = dut.patternReader.lateDirty_13;
  assign late_count[14] = dut.patternReader.lateCount_14;
  assign late_wrong[14] = dut.patternReader.lateWrongPipe_14;
  assign late_open[14] = dut.patternReader.lateDirty_14;
  assign late_count[15] = dut.patternReader.lateCount_15;
  assign late_wrong[15] = dut.patternReader.lateWrongPipe_15;
  assign late_open[15] = dut.patternReader.lateDirty_15;
  assign lane_id_search = WORD_UI > 8 && test_window_q && !rd_start &&
      test_type_q == TYPE_PER_LANE_ID && is_consecutive_q &&
               !aggregate_q;
  assign aligner_ui = 4'(dut.aligner.shiftReg) + 4'd1;
  assign place_frames = aligner_ui[2:0] == remote_phase[2:0];
  assign place_right = aligner_ui == 4'(remote_phase);
  assign held_on = dut.patternReader.placeHeld;
  assign valid_missed = dut.patternReader.validMissed;
  assign fresh = dut.aligner.wordMoved;
  assign moved_in = dut.patternReader.wordMovedPipe;
  assign broken_in = dut.patternReader.runBrokenPipe;
  assign was_framed = left_place[2:0] == remote_phase[2:0];
  assign was_right = left_place[3:0] == 4'(remote_phase);
  assign pipe_vld = wrong_in_pipe[LANE_COUNT] == '0;
  assign pipe_lane = wrong_in_pipe[tracked_lane] == '0;
  assign pipe_late = late_wrong[tracked_lane] == '0;
  assign lane_run = pattern_count[tracked_lane][4:0];
  assign late_run = late_count[tracked_lane];
  assign late_dirty = late_open[tracked_lane];
  assign valid_run = pattern_count[LANE_COUNT][4:0];

  // After enough good words any word may follow
  logic id_past;
  always_ff @(posedge clk) begin
    if (rst || rd_start) id_past <= 1'b0;
    else if (rx_valid && 32'(good_words) == ENOUGH_ID_WORDS) id_past <= 1'b1;
  end

  // No burst starts inside the pattern, so only its first good word can start
  // one. From the third good word on, the pipe holds data of two good words and
  // shows whether the position of that data is right.
  assert_mainband_rx_training_h_id_words: assert property (
      lane_id_search && !id_past |->
        (good_words >= 1 -> dut.aligner.prevValid == valid_word[WORD_UI-1:1] &&
           raw_lane_words[tracked_lane] == id_word(tracked_lane,
               4'(remote_phase))) &&
        (good_words >= 2 -> !dut.aligner.startWaits &&
            !dut.aligner.inFirstGroup &&
           fresh ==
               (left_place != WORD_PLACE_WIDTH'(dut.aligner.shiftReg) + 1'b1)) &&
        (good_words >= 3 && piped -> pipe_vld == was_framed &&
           (!lane_used || pipe_lane == was_right &&
                     pipe_late == (was_framed && !was_right)))
  );

  // Position from which the last moved word was output matches Valid
  assert_mainband_rx_training_h_id_place: assert property (
      lane_id_search && !id_past && good_words >= 4 |->
          !(fresh && !place_frames)
  );

  // Reader uses the Lane map unchanged and compares whole words from the
  // first UI of an ID, so no ID is compared only in part. The count saturates
  // at 16.
  assert_mainband_rx_training_h_id_whole: assert property (
      lane_id_search |-> dut.patternReader.validPhaseReg == '0 &&
        dut.patternReader.validPhasePipe == '0 &&
        dut.patternReader.perLaneIdPhaseReg == '0 &&
        dut.patternReader.perLaneIdPhasePipe == '0 &&
        dut.patternReader.errorThresholdReg == 16'd16 &&
        dut.patternReader.funcLanes_r == rd_lanes &&
        32'(pattern_count[tracked_lane]) <= 16 &&
            32'(pattern_count[LANE_COUNT]) <= 16 && 32'(late_run) <= 16 &&
        dut.patternReader.patternUiReg == '0 &&
        dut.patternReader.wordsLeft == '0
  );
  for (genvar lane_index = 0; lane_index < LANE_COUNT;
       lane_index++) begin : g_kept
    assert_mainband_rx_training_h_id_kept: assert property (
        lane_id_search && good_words != '0 |->
            previous_data[lane_index*WORD_UI +: WORD_UI] ==
            raw_lane_words[lane_index]
    );
  end

  // Upper bound of the words that the Lane still needs from the current
  // position of the search. A position that matches Valid needs 16 consecutive
  // IDs from the next word that breaks the run, and one more word if the IDs
  // start in the middle of a word. A position that does not match Valid is left
  // after 16 iterations of Valid, and the next word moves.
  localparam int ID_WORDS = 256 / WORD_UI;
  function automatic int words_for(int run_length, int per_word);
    return run_length >= 16 ? 0 : (16 - run_length + per_word - 1) / per_word;
  endfunction
  int words_needed, valid_words_needed, leave_words;
  always_comb begin
    leave_words = !held_on ? 1 :
            LOST_WORDS + 2 - 32'(piped) - (moved_in ? 0 : 32'(valid_missed));
    if (lane_run == 5'd16 || late_run == 5'd16) words_needed = 0;
    else if (!place_frames) words_needed = leave_words + ID_WORDS + 1;
    else if (place_right) begin
      words_needed = fresh || piped && !pipe_lane ? ID_WORDS :
        words_for((broken_in ? 0 : 32'(lane_run)) + (piped ? WORD_UI/16 : 0),
            WORD_UI/16);
    end else if (fresh || piped && !pipe_late) words_needed = ID_WORDS + 1;

    // First group of a word ends an ID, which counts if its first half was
    // right
    else if (piped) begin
      words_needed = words_for(broken_in || late_dirty ? WORD_UI/16 - 1 :
                                                 32'(late_run) + WORD_UI/16,
                                                     WORD_UI/16);
    end else begin
      words_needed = late_dirty ?
          ID_WORDS + 1 : words_for(32'(late_run), WORD_UI/16);
    end
    if (valid_run == 5'd16) valid_words_needed = 0;
    else if (!place_frames) valid_words_needed = leave_words + LOST_WORDS;
    else if (fresh || piped && !pipe_vld) begin
      valid_words_needed = LOST_WORDS;
    end else begin
      valid_words_needed = words_for((broken_in ? 0 : 32'(valid_run)) + (piped ?
          WORD_UI/8 : 0),
                           WORD_UI/8);
    end
  end

  assert_mainband_rx_training_h_id_need: assert property (
      lane_id_search && lane_used && !id_past && good_words >= 4 |->
          32'(good_words) + words_needed <= ENOUGH_ID_WORDS
  );

  assert_mainband_rx_training_h_id_valid: assert property (
      lane_id_search && !id_past && good_words >= 4 |->
          32'(good_words) + valid_words_needed <= ENOUGH_ID_WORDS
  );

  // After the pass the count stays, for any words that follow
  assert_mainband_rx_training_h_id_past: assert property (
      lane_id_search && id_past |->
          (!lane_used || words_needed == 0) && valid_words_needed == 0
  );

  // Run of 16 is visible in the verdict two cycles later
  logic reached;
  assign reached = lane_run == 5'd16 || late_run == 5'd16;

  assert_mainband_rx_training_h_id_held: assert property (
      lane_id_search |->
        (pattern_count[LANE_COUNT] == 16'd16 -> pass_held[LANE_COUNT] ||
            dut.patternReader.validCounted) &&
        (id_past -> (pattern_count[LANE_COUNT] == 16'd16 || piped) &&
                    (!lane_used || reached || piped)) &&
        (lane_used && (good_words >= 3 || id_past) && reached ->
           pass_held[tracked_lane] || dut.patternReader.validCounted || piped)
  );

  assert_mainband_rx_training_h_id_judged: assert property (
      lane_id_test && 32'(good_words) == ENOUGH_ID_WORDS |->
        pattern_count[LANE_COUNT] == 16'd16 && (!lane_used || reached) &&
        (dut.patternReader.validCounted ||
            pass_held[LANE_COUNT] && (!lane_used || pass_held[tracked_lane]))
  );

  // Broken Lane that sends its ID off the groups of Valid holds the reader at
  // a wrong position. The good Lane passes nevertheless.
  logic misled;
  always_ff @(posedge clk) begin
    if (rst || rd_start) misled <= 1'b0;
    else if (lane_id_search && good_words >= 4 && piped && !place_frames &&
             dut.patternReader.laneMatches) begin
      misled <= 1'b1;
    end
  end

  cover_mainband_rx_training_id_misled: cover property (
      lane_id_test && 32'(good_words) == ENOUGH_ID_WORDS && lane_used && misled &&
          rd_resp_lanes[tracked_lane]
  );

  // Raw words contain every run that leads to a pass. raw_place is one
  // arbitrary position in the raw words. While the reader takes its words from
  // that position, the consecutive IDs counted there are at least the reader's
  // count. The position of the reader when its count reached 16 decides, and
  // raw_place covers all positions.
  logic [3:0] raw_run, longest_raw_run;
  logic [WORD_UI-1:0] last_raw_word;

  assume_mainband_rx_training_seam_fixed: assume property (
      ##1 $stable(raw_place)
  );

  assume_mainband_rx_training_seam: assume property (
      raw_place != '0 && raw_place <= WORD_PLACE_WIDTH'(WORD_UI)
  );
  always_ff @(posedge clk) begin
    if (rst) begin
      {raw_run, longest_raw_run} <= '0;
      left_place <= WORD_PLACE_WIDTH'(WORD_UI);
    end else if (rx_valid || rd_start) begin
      {raw_run, longest_raw_run} <= rd_start ? '0 : {id_run, longest_id_run};
      if (rx_valid) begin
        last_raw_word <= raw_lane_words[tracked_lane];
        left_place <= dut.aligner.wholeWord ? WORD_PLACE_WIDTH'(WORD_UI) :
                   WORD_PLACE_WIDTH'(dut.aligner.shiftReg) + 1'b1;
        left_place_q <= left_place;
      end
    end
  end
  logic [WORD_UI-1:0] raw_place_word;

  // Count of the IDs that start with a word, count of those that start with its
  // second group, and whether the first half of the next such ID is wrong
  typedef struct packed {
    logic [4:0] first, second;
    logic spoiled;
  } runs_t;
  localparam runs_t NO_RUNS = '{first: '0, second: '0, spoiled: 1'b1};
  runs_t runs, previous_runs;
  function automatic runs_t step_id(runs_t prior_runs, logic [15:0] word_bits);
    logic [15:0] id;
    id = per_lane_id(tracked_lane);
    prior_runs.second = prior_runs.spoiled || word_bits[7:0] != id[15:8] ? '0 :
               prior_runs.second == 5'd16 ?
                   prior_runs.second : prior_runs.second + 5'd1;
    prior_runs.spoiled = word_bits[15:8] != id[7:0];
    prior_runs.first = word_bits != id ? '0 : prior_runs.first == 5'd16 ?
        prior_runs.first : prior_runs.first + 5'd1;
    return prior_runs;
  endfunction
  function automatic runs_t step_runs(
      runs_t prior_runs, logic [WORD_UI-1:0] word_bits);
    for (int group_index =
        0; group_index < WORD_UI / 16; group_index++) begin
      prior_runs =
          step_id(prior_runs, 16'(word_bits >> (16 * group_index)));
    end
    return prior_runs;
  endfunction

  // High if a run reaches 16 anywhere in this word, as the run can break
  // directly after it
  function automatic logic reaches_16(
      runs_t prior_runs, logic [WORD_UI-1:0] word_bits);
    logic [15:0] id;
    logic full;
    id = per_lane_id(tracked_lane);
    full = 1'b0;
    for (int group_index = 0; group_index < WORD_UI / 8; group_index += 2) begin
      full |= !prior_runs.spoiled &&
          word_bits[8*group_index +: 8] == id[15:8] &&
          prior_runs.second >= 5'd15;
      full |= 16'(word_bits >> (8 * group_index)) == id &&
          prior_runs.first >= 5'd15;
      prior_runs = step_id(prior_runs, 16'(word_bits >> (8 * group_index)));
    end
    return full;
  endfunction
  assign raw_place_word = WORD_UI'({lane_word,
      previous_data[tracked_lane*WORD_UI +: WORD_UI]} >> raw_place);
  always_ff @(posedge clk) begin
    if (rst) {runs, previous_runs} <= {2{NO_RUNS}};
    else if (rx_valid) begin
      runs <= step_runs(rd_start ? NO_RUNS : runs, raw_place_word);
      previous_runs <= rd_start ? NO_RUNS : runs;
    end else if (rd_start) {runs, previous_runs} <= {2{NO_RUNS}};
  end

  // High if the last ui_count UI up to end_place are IDs that start at UI
  // start_ui of a raw word. whole is the run of raw words up to the older word.
  function automatic logic run_backed(
      logic [9:0] ui_count, logic [WORD_PLACE_WIDTH-1:0] end_place,
      logic [3:0] start_ui, logic [3:0] whole, logic [WORD_UI-1:0] now,
      logic [WORD_UI-1:0] older);
    logic [9:0] words;
    logic [WORD_UI-1:0] own;
    words = ui_count < 10'(end_place) ?
        '0 : (ui_count - 10'(end_place)) >> $clog2(WORD_UI);
    own = id_word(tracked_lane, start_ui);
    run_backed = words <= 10'(whole) && (words == 0 || older == own);
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      if (WORD_PLACE_WIDTH'(ui_index) < end_place &&
          10'(ui_index) + ui_count >= 10'(end_place)) begin
        run_backed &= now[ui_index] == own[ui_index];
      end
    end
  endfunction

  // Groups of a word that are wrong if an ID starts with the second group
  function automatic logic [WORD_UI/8-1:0] late_groups(
      logic [WORD_UI-1:0] word_bits);
    logic [15:0] id;
    id = per_lane_id(tracked_lane);
    for (int group_index = 0; group_index < WORD_UI / 8; group_index++) begin
      late_groups[group_index] = word_bits[8*group_index +: 8] !=
          (group_index % 2 == 0 ? id[15:8] : id[7:0]);
    end
  endfunction

  // Run of the newer raw word follows from that of the older one
  function automatic logic [3:0] step_run(
      logic [WORD_UI-1:0] now, logic [WORD_UI-1:0] older,
      logic [3:0] run_length);
    step_run = '0;
    for (int id_offset = 0; id_offset < 16; id_offset++) begin
      if (now == id_word(tracked_lane, 4'(id_offset))) begin
        step_run = run_length == 0 || now != older ? 4'd1 :
                   32'(run_length) == ID_RUN_WORDS ?
                       run_length : run_length + 4'd1;
      end
    end
  endfunction
  logic id_seen;
  always_ff @(posedge clk) begin
    if (rst || rd_start) id_seen <= !rst && rx_valid;
    else if (rx_valid) id_seen <= 1'b1;
  end

  assert_mainband_rx_training_h_id_steps: assert property (
      lane_id_search |->
          (id_seen ? id_run == step_run(raw_lane_words[tracked_lane],
          last_raw_word, raw_run) &&
                         last_id_word == raw_lane_words[tracked_lane] :
                         {id_run, raw_run, longest_raw_run} == '0 &&
                             runs == NO_RUNS &&
                         previous_runs == NO_RUNS) &&
        (id_seen -> runs == step_runs(previous_runs,
                                      WORD_UI'({raw_lane_words[tracked_lane],
                                          last_raw_word} >> raw_place))) &&
        id_run <= longest_id_run && raw_run <= longest_raw_run &&
            longest_raw_run <= longest_id_run &&
        32'(longest_id_run) <= ID_RUN_WORDS &&
        32'(runs.first) <= 16 && 32'(runs.second) <= 16 &&
        32'(previous_runs.first) <= 16 && 32'(previous_runs.second) <= 16
  );

  // These counts and the runs of whole raw words are independent of the design.
  // An ID that starts with the second group has its first half in the previous
  // word, and no run of 16 broke inside the last word.
  assert_mainband_rx_training_h_id_seam: assert property (
      lane_id_search && 32'(longest_raw_run) != ID_RUN_WORDS |->
        runs.first < 5'd16 && runs.second < 5'd16 &&
        !(id_seen &&
          reaches_16(previous_runs, WORD_UI'({raw_lane_words[tracked_lane],
              last_raw_word} >> raw_place))) &&
        run_backed(10'(runs.first) << 4, raw_place, raw_place[3:0], raw_run,
                   raw_lane_words[tracked_lane], last_raw_word) &&
        (runs.spoiled ||
         run_backed((10'(runs.second) << 4) + 10'd8, raw_place,
             raw_place[3:0] ^ 4'd8,
                    raw_run, raw_lane_words[tracked_lane], last_raw_word))
  );

  // Reader's counts are not larger than these, for the last word that the
  // reader received
  function automatic logic runs_backed(runs_t prior_runs);
    return (lane_run == 5'd16 || lane_run <= prior_runs.first) &&
           (late_run == 5'd16 || late_run <= prior_runs.second) &&
           (late_dirty || !prior_runs.spoiled);
  endfunction

  // Position from which the reader took the word that completed 16 IDs
  logic passed;
  logic [WORD_PLACE_WIDTH-1:0] passed_at, passed_now;
  assign passed = lane_run == 5'd16 || late_run == 5'd16;
  assign passed_now = passed ? passed_at : left_place;
  always_ff @(posedge clk) passed_at <= passed_now;

  assert_mainband_rx_training_h_id_left: assert property (
      left_place != '0 && left_place <= WORD_PLACE_WIDTH'(WORD_UI)
  );

  // Applies with and without a word in the pipe. A word from a different
  // position breaks the run, so the aligner has to signal every move.
  logic none_yet;
  assign none_yet = lane_run == '0 && late_run == '0 && late_dirty;

  assert_mainband_rx_training_h_id_run: assert property (
      lane_id_search && lane_used && !burst_q |->
        (piped || !none_yet -> dut.patternReader.sawBurst && id_seen) &&
        (left_place == WORD_PLACE_WIDTH'(dut.aligner.shiftReg) + 1'b1 || fresh ||
         dut.aligner.startWaits || !piped && none_yet) &&
        (piped ?
           (left_place == left_place_q || broken_in || none_yet) &&
           wrong_in_pipe[tracked_lane] == (WORD_UI'({raw_lane_words[tracked_lane],
               last_raw_word} >> left_place) ^
                          WORD_UI'({(WORD_UI/16+1){
                              per_lane_id(tracked_lane)}})) &&
           late_wrong[tracked_lane] ==
               late_groups(WORD_UI'({raw_lane_words[tracked_lane],
               last_raw_word} >> left_place)) &&
           (left_place_q == raw_place -> runs_backed(previous_runs)) :
           (left_place == raw_place -> runs_backed(runs)))
  );

  assert_mainband_rx_training_h_id_read: assert property (
      (lane_id_search || lane_id_test) && lane_used && !burst_q |->
        (pass_held[tracked_lane] -> passed) &&
        (passed &&
            passed_now == raw_place -> 32'(longest_raw_run) == ID_RUN_WORDS &&
                                         32'(longest_id_run) == ID_RUN_WORDS)
  );

  ///////////////////////////
  // Valid iteration count //
  ///////////////////////////
  // The reader keeps one count for each UI that can end an iteration, and its
  // counts are one word late. It keeps the last UI of the previous word for
  // iterations that span two words. A word that arrives with done is not
  // counted.
  logic valid_test;
  assign valid_test = test_window_q && !rd_start && test_type_q == TYPE_VALID &&
      is_consecutive_q;
  logic [7:0][4:0] design_valid_count, valid_count_after;
  assign design_valid_count = {
    dut.patternReader.valCount_7, dut.patternReader.valCount_6,
    dut.patternReader.valCount_5, dut.patternReader.valCount_4,
    dut.patternReader.valCount_3, dut.patternReader.valCount_2,
    dut.patternReader.valCount_1, dut.patternReader.valCount_0};
  always_comb begin
    valid_count_after = design_valid_count;
    if (dut.patternReader.valPipeValid && dut.patternReader.state == 2'd1) begin
      for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
        if (valid_count_after[ui_index % 8] != 5'd16) begin
          valid_count_after[ui_index % 8] =
              dut.patternReader.valWrongPipe[ui_index] ? '0 :
                             valid_count_after[ui_index % 8] + 5'd1;
        end
      end
    end
  end
  for (genvar id_offset = 0; id_offset < 8; id_offset++) begin : g_val_at
    assert_mainband_rx_training_h_val_most: assert property (
        valid_test || valid_verdict |->
            valid_run_length[id_offset] <= valid_longest_run[id_offset]
    );

    assert_mainband_rx_training_h_val_count: assert property (
        valid_test || valid_verdict |->
          valid_count_after[7 - id_offset] ==
              (valid_longest_run[id_offset] >= 5'd16 ?
              5'd16 : valid_run_length[id_offset])
    );
    if (id_offset == 0) begin : g_whole
      assert_mainband_rx_training_h_val_open: assert property (
          valid_test |-> !valid_run_open[id_offset]
      );
    end else begin : g_cut
      assert_mainband_rx_training_h_val_open: assert property (
          valid_test |->
              valid_run_open[id_offset] == (!dut.patternReader.valFollows ||
                    dut.patternReader.valTail[7-id_offset +: id_offset] !=
                        id_offset'(8'h0F))
      );
    end
  end

  // After a low Valid the position is the start of the pattern and stays there.
  // So the reader's counts are the IDs received from that position, unless the
  // Lane passed before. A word that starts inside a PHY word is output with the
  // next one.
  logic whole_seen, quiet_test;
  runs_t quiet_runs, quiet_runs_1, quiet_step, reads;
  assign quiet_test = lane_id_search && from_quiet && lane_used && !burst_q;
  assign quiet_runs = '{first: id_bits[0], second: id_bits[1],
      spoiled: !front[1]};
  assign quiet_step =
    step_runs(quiet_runs_1, WORD_UI'({raw_lane_words[tracked_lane],
        last_raw_word} >> left_place));
  assign reads = '{first: lane_run, second: late_run, spoiled: late_dirty};
  always_ff @(posedge clk) begin
    if (rst) begin
      whole_seen <= 1'b0;
      quiet_runs_1 <= NO_RUNS;
    end else if (word_whole) begin
      whole_seen <= 1'b1;
      quiet_runs_1 <= quiet_begin ? NO_RUNS : quiet_runs;
    end else if (quiet_begin) whole_seen <= 1'b0;
  end

  assert_mainband_rx_training_h_id_quiet: assert property (
      quiet_test |->
        32'(dut.aligner.shiftReg) ==
            (32'(remote_phase) + WORD_UI - 1) % WORD_UI &&
        (previous_valid >> remote_phase) == (valid_word >> remote_phase) &&
        (whole_seen ?
           previous_valid == valid_word && !dut.aligner.startWaits && !fresh &&
           !dut.aligner.inFirstGroup &&
           32'(left_place) == (remote_phase == '0 ? WORD_UI : 32'(remote_phase)) :
           remote_phase != '0 && dut.aligner.startWaits &&
               quiet_runs == NO_RUNS &&
           dut.aligner.inFirstGroup == (32'(remote_phase) + 4 >= WORD_UI))
  );

  assert_mainband_rx_training_h_id_quiet_runs: assert property (
      quiet_test && whole_seen |->
        quiet_runs == quiet_step &&
        (!piped ? passed || reads == quiet_runs :
         broken_in ? quiet_runs_1 == NO_RUNS :
                     passed || reads == quiet_runs_1)
  );

  // In Burst mode the reader skips the idle, so its counts contain these IDs
  // and possibly some from before the idle. Before a first burst there are
  // none.
  logic quiet_burst;
  assign quiet_burst = lane_id_search && from_quiet && lane_used && burst_q;
  function automatic logic has(
      runs_t prior_runs, runs_t read_runs, logic exact);
    return exact ? prior_runs == read_runs :
      prior_runs.first >= read_runs.first &&
          prior_runs.second >= read_runs.second && (!prior_runs.spoiled ||
          read_runs.spoiled);
  endfunction

  assert_mainband_rx_training_h_id_burst: assert property (
      quiet_burst |->
        32'(dut.aligner.shiftReg) ==
            (32'(remote_phase) + WORD_UI - 1) % WORD_UI &&
        (previous_valid >> remote_phase) == (valid_word >> remote_phase) &&
        dut.aligner.prevValid == previous_valid[WORD_UI-1:1] &&
        raw_lane_words[tracked_lane] ==
            previous_data[tracked_lane*WORD_UI +: WORD_UI] &&
        (whole_seen ? dut.patternReader.sawBurst &&
           previous_valid == valid_word && !dut.aligner.startWaits && !fresh &&
           !dut.aligner.inFirstGroup &&
           32'(left_place) == (remote_phase == '0 ? WORD_UI : 32'(remote_phase)) :
           remote_phase != '0 && dut.aligner.startWaits &&
               quiet_runs == NO_RUNS &&
           dut.aligner.inFirstGroup == (32'(remote_phase) + 4 >= WORD_UI))
  );

  assert_mainband_rx_training_h_id_burst_runs: assert property (
      quiet_burst && whole_seen |->
        quiet_runs == quiet_step &&
        (piped -> wrong_in_pipe[tracked_lane] ==
            (WORD_UI'({raw_lane_words[tracked_lane],
            last_raw_word} >> left_place) ^
                          WORD_UI'({(WORD_UI/16+1){
                              per_lane_id(tracked_lane)}})) &&
           late_wrong[tracked_lane] ==
               late_groups(WORD_UI'({raw_lane_words[tracked_lane],
               last_raw_word} >> left_place))) &&
        (!piped ? passed || has(reads, quiet_runs, first_begin) :
         broken_in ? quiet_runs_1 == NO_RUNS :
                     passed || has(reads, quiet_runs_1, first_begin))
  );

  // If the last word is low, the aligner's copy of it is low too
  assert_mainband_rx_training_h_id_prev: assert property (
      previous_valid == '0 |-> dut.aligner.prevValid == '0
  );

  // Before the first burst the reader receives at most one word that remains
  // from before the test. The start of the burst ends that run.
  assert_mainband_rx_training_h_id_burst_low: assert property (
      lane_id_search && lane_used && burst_q &&
      (valid_low_so_far || first_begin && from_quiet && !whole_seen) |->
        !dut.patternReader.burstStarted && (piped -> none_yet) &&
        lane_run <= 5'(WORD_UI/16) && late_run <= 5'(WORD_UI/16) &&
        (valid_low_so_far -> !dut.aligner.startWaits &&
                       (previous_valid == '0 || none_yet && !piped))
  );

  assert_mainband_rx_training_h_id_burst_held: assert property (
      (lane_id_search ||
          lane_id_test) && lane_used && burst_q && pass_held[tracked_lane] |->
          passed
  );

  // Pass in the first burst comes only from the IDs of that burst
  assert_mainband_rx_training_h_id_burst_first: assert property (
      first_begin && passed &&
      (quiet_burst || lane_id_test && from_quiet && lane_used && burst_q) |->
          had_sixteen
  );

  assert_mainband_rx_training_h_id_burst_had: assert property (
      (quiet_burst && whole_seen -> (ran_sixteen -> had_sixteen) &&
         (had_sixteen -> passed || piped && ran_sixteen) &&
         (passed && !piped -> dut.patternReader.validCounted ||
             pass_held[tracked_lane])) &&
      (quiet_burst && !whole_seen -> !had_sixteen) &&
      (lane_id_test && from_quiet && lane_used && burst_q && had_sixteen ->
         passed && (dut.patternReader.validCounted || pass_held[tracked_lane]))
  );

  // Run can reach 16 and break within the same word
  logic ran_sixteen, quiet_read;
  assign ran_sixteen =
    reaches_16(quiet_runs_1, WORD_UI'({raw_lane_words[tracked_lane],
        last_raw_word} >> left_place));
  assign quiet_read = lane_id_test && from_quiet && lane_used && !burst_q;

  // Run of 16 is visible in the verdict
  assert_mainband_rx_training_h_id_had: assert property (
      (quiet_test && whole_seen -> (ran_sixteen -> had_sixteen) &&
         (had_sixteen -> passed || piped && ran_sixteen) &&
         (passed && !piped -> dut.patternReader.validCounted ||
             pass_held[tracked_lane])) &&
      (quiet_test && !whole_seen -> !had_sixteen) &&
      (quiet_read && had_sixteen ->
         passed && (dut.patternReader.validCounted || pass_held[tracked_lane]))
  );

  // If nothing preceded the pattern, only its IDs set the verdict
  assert_mainband_rx_training_h_id_first: assert property (
      first_begin && (quiet_test || quiet_read) |->
        (whole_seen || !quiet_test || 32'(longest_raw_run) != ID_RUN_WORDS) &&
        (passed && passed_now == raw_place -> had_sixteen)
  );

  // Number of low UI at the end of the last word, up to 8
  logic [3:0] trailing_low_ui;
  always_comb begin
    trailing_low_ui = '0;
    for (int ui_index = 1; ui_index <= 8; ui_index++) begin
      if ((previous_valid >> (WORD_UI - ui_index)) == '0) begin
        trailing_low_ui = 4'(ui_index);
      end
    end
  end

  assert_mainband_rx_training_h_idle: assert property (
      dut.aligner.idleRun == trailing_low_ui
  );

  // If bursts cannot be distinguished, the reader waits for one that never
  // arrives, as a burst without a length has no last word
  assert_mainband_rx_training_h_owes: assert property (
      (test_window_q || rd_resp_valid) && unknown_length_q |->
        dut.patternReader.burstsLeft == 16'd1 &&
        dut.patternReader.wordsPerRunReg == '0 &&
        dut.patternReader.wordsLeft == '0
  );

  // Only a test that searches for Lane IDs counts at the second position
  assert_mainband_rx_training_h_lates: assert property (
      (test_window_q ||
          rd_resp_valid) && !(is_consecutive_q &&
          test_type_q == TYPE_PER_LANE_ID) |->
        late_count[0] == '0 && late_count[tracked_lane] == '0
  );

  // Bursts of unknown length that arrive without an error still end with a
  // verdict
  logic all_words_valid, any_valid_seen;
  always_ff @(posedge clk) begin
    if (rst || rd_start) {all_words_valid, any_valid_seen} <= {1'b1, 1'b0};
    else if (rx_valid && test_window_q) begin
      all_words_valid <= all_words_valid &&
          rx_vld inside {'0, {(WORD_UI/8){8'h0F}}};
      any_valid_seen <= any_valid_seen || rx_vld == {(WORD_UI/8){8'h0F}};
    end
  end

  cover_mainband_rx_training_unknown_ends: cover property (
      test_window_q && unknown_length_q && all_words_valid && any_valid_seen &&
          !rx_valid ##1 rd_resp_valid
  );
endmodule

bind MainbandRxDomainView mainband_rx_training_fv u_fv (
  .remote_phase(), .tracked_lane(), .burst_begin(), .raw_place(), .*);

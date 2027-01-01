// Checks an error-counting test from the PHY's words to the verdict. Any UI of
// Valid may be wrong, and each idle is the Idle Count modulo 8.

module burst_errors_fv
  import verif_cfg_pkg::*;
#(
  parameter int WORD_UI = 32,
  parameter int LANE_COUNT = 16
) (
  input logic clk,
  input logic rst,
  input logic rx_valid,
  input logic [WORD_UI-1:0] rx_vld,
  input logic [LANE_COUNT*WORD_UI-1:0] rx_data,
  input logic rd_start,
  input logic rd_done,
  input logic [1:0] rd_type,
  input logic [15:0] rd_threshold,
  input logic rd_consecutive,
  input logic rd_burst,
  input logic [15:0] rd_ui,
  input logic [15:0] rd_iterations,

  // Idle Count modulo 8
  input logic [2:0] rd_idle_ui,
  input logic rd_resp_valid,
  input logic [LANE_COUNT-1:0] rd_resp_lanes,
  input logic rd_resp_valid_lane,

  // One data Lane, and whether the test uses it
  input logic [$clog2(LANE_COUNT)-1:0] tracked_lane,
  input logic lane_used,

  // Tests that this checker judges
  output logic mine_now,
  output logic mine,

  // Left unconnected, so the formal tool may pick any value for:
  // - whether the first burst begins in this word, and at which UI
  // - the wrong UI of Valid
  // - the Idle Count that software requested
  // - the idle after a burst that starts in this word
  input logic begins,
  input logic [$clog2(WORD_UI)-1:0] first_burst_ui,
  input logic [WORD_UI-1:0] wrong,
  input logic [15:0] idle_count,
  input logic [16:0] next_gap_ui,

  // Any UI of Valid may be wrong in this test
  input logic noise,
  input logic rd_increment
);

  default clocking cb @(posedge clk); endclocking
  default disable iff (rst);

  localparam logic [1:0] TYPE_VALID = 2'd1, TYPE_PER_LANE_ID = 2'd2,
                          TYPE_LFSR = 2'd3;

  //////////////////
  // Test request //
  //////////////////
  logic test_window_q, test_window, taken;
  logic [1:0] test_type_q, test_type;
  logic [15:0] test_threshold, burst_ui_q, burst_ui, iterations_q, iterations,
      idle_length_q, idle_length;
  logic burst_q, burst;
  assign test_window = test_window_q || rd_start;

  // Word that comes with done is too late for the verdict
  assign taken = rx_valid && test_window && (rd_start || !rd_done);
  assign mine_now = rd_start ?
    !rd_consecutive && rd_ui != '0 &&
      rd_type inside {TYPE_VALID, TYPE_PER_LANE_ID, TYPE_LFSR} : mine;
  assign test_type = rd_start ? rd_type : test_type_q;
  assign burst_ui = rd_start ? rd_ui : burst_ui_q;
  assign burst = rd_start ? rd_burst : burst_q;
  assign iterations = !rd_start ? iterations_q : rd_burst ?
      rd_iterations : 16'd1;
  assign idle_length = rd_start ? idle_count : idle_length_q;
  always_ff @(posedge clk) begin
    if (rst) begin
      {test_window_q, mine} <= '0;
    end else begin
      test_window_q <= rd_start || test_window_q && !rd_done;
      mine <= mine_now;
      if (rd_start) begin
        {test_type_q, burst_q, test_threshold, burst_ui_q, iterations_q,
            idle_length_q} <=
          {rd_type, rd_burst, rd_threshold, rd_ui, iterations, idle_count};
      end
    end
  end
  logic noisy, noisy_q;
  assign noisy = rd_start ? noise : noisy_q;
  always_ff @(posedge clk) noisy_q <= !rst && noisy;

  assume_burst_errors_phase: assume property (
      rd_start && mine_now && rd_burst |-> rd_idle_ui == idle_count[2:0]
  );

  //////////////////
  // Remote model //
  //////////////////
  logic runs_now;
  logic [15:0] nth_now;
  logic [16:0] gap_now;
  logic [WORD_UI-1:0] in_burst, last, early, word_ends, in_first_word;
  logic [WORD_UI-1:0][3:0] place;
  logic [16:0] near;
  logic now_ahead, now_unsure;
  burst_remote_model #(.S(WORD_UI), .HAS_NOISE(1'b1)) u_remote (
    .clk, .rst, .opens(rd_start), .on(mine_now && test_window), .word(rx_valid),
    .valid_ui(rx_vld), .ui(burst_ui), .asked(iterations), .idle(idle_length), .begins,
        .first_burst_ui, .wrong,
        .noisy,
    .next_gap_ui,
    .runs_now, .runs(), .nth_now, .gap_now, .early, .in_burst, .last,
    .in_first_word, .word_ends, .place, .near, .ahead(now_ahead),
    .unsure(now_unsure));

  // Burst arrives in words of S UI, and only its first word can be short. At
  // most one burst word ends in each PHY word.
  assert_burst_errors_one_word: assert property (
      mine_now && test_window && rx_valid |-> $onehot0(word_ends)
  );

  // ID starts with each burst. During the idle a Lane may carry any data.
  function automatic logic id_at(logic [3:0] id_offset);
    logic [15:0] id;
    id = {4'b1010, 8'(tracked_lane), 4'b1010};
    return id[id_offset];
  endfunction
  logic [WORD_UI-1:0] lane_wrong;
  always_comb begin
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      lane_wrong[ui_index] = in_burst[ui_index] &&
          rx_data[32'(tracked_lane) * WORD_UI + ui_index] !=
                                     id_at(place[ui_index]);
    end
  end

  assume_burst_errors_data: assume property (
      mine_now && test_type == TYPE_PER_LANE_ID && test_window && rx_valid |->
          lane_wrong == '0
  );

  /////////////
  // Verdict //
  /////////////
  // Wrong UI are counted with the output word that contains them. The last UI
  // of a burst is always the last UI of such a word.
  logic [WORD_UI-1:0] previous_wrong, word_wrong;
  logic [$clog2(WORD_UI)-1:0] ends_at;
  logic leaves;
  logic [31:0] size;
  always_ff @(posedge clk) begin
    if (rst) previous_wrong <= '0;
    else if (rx_valid) previous_wrong <= wrong;
  end
  always_comb begin
    ends_at = '0;
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      if (word_ends[ui_index]) ends_at = ($clog2(WORD_UI))'(ui_index);
    end
  end
  assign leaves = taken && mine_now && word_ends != '0;
  assign size = in_first_word[ends_at] &&
      burst_ui % WORD_UI != 0 ? 32'(burst_ui % WORD_UI) : WORD_UI;
  assign word_wrong = WORD_UI'({wrong,
      previous_wrong} >> (WORD_UI + 32'(ends_at) + 1 - size)) &
                      ({WORD_UI{1'b1}} >> (WORD_UI - size));

  // Tests are left out if Valid does not mark their first burst
  localparam int ERROR_COUNT_WIDTH = 24;
  logic [15:0] came_count;
  logic [ERROR_COUNT_WIDTH-1:0] error_count;
  logic unsure;
  always_ff @(posedge clk) begin
    if (rst) {came_count, error_count, unsure} <= '0;
    else if (taken) begin
      came_count <= (rd_start ? '0 : came_count) + 16'($countones(last));
      error_count <= !rd_start &&
          error_count[ERROR_COUNT_WIDTH-1] ? error_count :
        (rd_start ? '0 : error_count) + (leaves ?
            ERROR_COUNT_WIDTH'($countones(word_wrong)) : '0);
      unsure <= !rd_start && unsure || now_unsure;
    end else if (rd_start) {came_count, error_count, unsure} <= '0;
  end

  // All bursts have arrived up to their last UI. The clock may stop there.
  logic judged, passes;
  assign judged = rd_resp_valid && !rd_start && mine &&
                  iterations_q != '0 && came_count == iterations_q && !unsure &&
                      !noisy_q;
  assign passes = test_type_q == TYPE_VALID ?
      rd_resp_lanes[0] : rd_resp_valid_lane;

  assert_burst_errors_exact: assert property (
      judged |-> passes == (error_count <= ERROR_COUNT_WIDTH'(test_threshold))
  );

  // Wrong UI of Valid do not affect a data Lane
  assert_burst_errors_lane: assert property (
      judged && test_type_q == TYPE_PER_LANE_ID && lane_used |->
          rd_resp_lanes[tracked_lane]
  );

  // Verdict is also visible while the test runs, for the words so far
  logic shown;
  assign shown = test_window_q && !rd_start && mine && iterations_q != '0 &&
                 came_count == iterations_q && !unsure && !noisy_q;

  assert_burst_errors_exact_early: assert property (
      shown |-> passes == (error_count <= ERROR_COUNT_WIDTH'(test_threshold))
  );

  assert_burst_errors_lane_early: assert property (
      shown && test_type_q == TYPE_PER_LANE_ID && lane_used |->
          rd_resp_lanes[tracked_lane]
  );

  // Test with a missing burst never passes, at any threshold
  logic short_test;
  assign short_test = (test_window_q ||
      rd_resp_valid) && !rd_start && mine && burst_q &&
                      !noisy_q && came_count < iterations_q;

  assert_burst_errors_short: assert property (short_test |-> !passes);

  // With an Iteration Count of 0 no burst is expected. Nothing is compared, and
  // the test passes.
  cover_burst_errors_none_asked: cover property (
      rd_resp_valid && !rd_start && mine && burst_q && iterations_q == '0 &&
          passes
  );

  // Older pattern ended before this test opened, so only the words that the
  // PHY had kept can still arrive
  logic [15:0] heard, heard_now;
  assign heard_now = rd_start ? '0 : heard;
  always_ff @(posedge clk) begin
    if (rst) heard <= '0;
    else heard <= heard_now + 16'(rx_valid && heard_now != '1);
  end

  assume_burst_errors_old_ends: assume property (
      mine_now && test_window && rx_valid && 32'(heard_now) >= RX_WORDS_IN_PHY |->
        (rx_vld & early & ~wrong) == '0
  );

  // Remote sends the full count before it requests the results. At that time
  // the PHY keeps at most a few words of it.
  localparam int KEPT_UI = RX_WORDS_IN_PHY * WORD_UI;
  logic [ERROR_COUNT_WIDTH-1:0] arrived;
  always_ff @(posedge clk) begin
    if (rst || rd_start && !taken) arrived <= '0;
    else if (taken) begin
      arrived <= (rd_start ?
          '0 : arrived) + ERROR_COUNT_WIDTH'($countones(in_burst));
    end
  end

  assume_burst_errors_all_sent: assume property (
      test_window_q && rd_done && mine && !burst_q |->
        ERROR_COUNT_WIDTH'(burst_ui_q) <= arrived + ERROR_COUNT_WIDTH'(KEPT_UI)
  );

  // Continuous pattern is therefore judged by the words that arrived. The
  // last one has to look like the pattern, as an idle there would show that the
  // rest is lost. The tolerance of S / 8 lost UI is a limit of this design, not
  // of the spec.
  logic kept_some, last_right;
  always_ff @(posedge clk) begin
    if (rst || rd_start && !taken) last_right <= 1'b0;
    else if (taken) begin
      last_right <= in_burst == '1 && $countones(wrong) <= WORD_UI / 8;
    end
  end
  assign kept_some = rd_resp_valid && !rd_start && mine &&
                     !burst_q && !noisy_q && !unsure && came_count == '0;

  assert_burst_errors_kept_fails: assert property (
      kept_some && error_count > ERROR_COUNT_WIDTH'(test_threshold) |-> !passes
  );

  assert_burst_errors_kept_passes: assert property (
      kept_some && last_right &&
          error_count <= ERROR_COUNT_WIDTH'(test_threshold) |-> passes
  );

  assert_burst_errors_kept_lane: assert property (
      kept_some && last_right && test_type_q == TYPE_PER_LANE_ID && lane_used |->
          rd_resp_lanes[tracked_lane]
  );
  if (RX_WORDS_IN_PHY != 0) begin : g_kept
    cover_burst_errors_kept: cover property (
        kept_some && test_type_q == TYPE_PER_LANE_ID && lane_used && passes &&
            rd_resp_lanes[tracked_lane] &&
          arrived >= ERROR_COUNT_WIDTH'(2 * WORD_UI) &&
              ERROR_COUNT_WIDTH'(burst_ui_q) ==
              arrived + ERROR_COUNT_WIDTH'(KEPT_UI)
    );

    cover_burst_errors_kept_fails: cover property (
        kept_some && last_right &&
            error_count > ERROR_COUNT_WIDTH'(test_threshold) &&
            test_threshold != '0
    );
  end

  // LFSR steps with the words of the pattern and with nothing before it
  logic clean_test;
  assign clean_test = mine_now && test_window && !noisy && iterations != '0 &&
                      !now_unsure && (rd_start || !unsure);

  assert_burst_errors_step: assert property (
      clean_test && rd_increment |-> rx_valid && word_ends != '0
  );

  cover_burst_errors_step: cover property (
      clean_test && rd_increment && nth_now == '0 && first_burst_ui == 'd9
  );

  ////////////////
  // Noisy Link //
  ////////////////
  // On this Link any UI of a burst may be wrong. A test with more wrong UI than
  // the threshold fails. If noise hides the start, the idle after the pattern
  // is compared in place of the hidden UI, and 4 of each 8 idle UI are wrong.
  // So at most 4 of each 8 UI are counted up to the start that Valid marks.
  logic told, told_now, tells, told_unsure;
  logic [$clog2(2*WORD_UI)-1:0] told_at;
  first_start_model #(.S(WORD_UI)) u_start (
    .clk, .rst, .opens(rd_start),
    .on(mine_now && test_window && !told_now && (rd_start || !rd_done)),
    .word(rx_valid), .valid_ui(rx_vld),
        .first_word_ui(burst_ui[$clog2(WORD_UI)-1:0]),
    .is_single_group(burst_ui == 16'd8), .begins(tells), .at(told_at),
        .leaves(),
        .waits(),
    .crowded(), .unsure(told_unsure), .had_word(), .vld_1(), .high_1(),
    .high_2(), .crowded_q());
  assign told_now = told && !rd_start;

  // Tests are left out if a Receiver cannot distinguish the received data from
  // a right pattern. Noise that is wrong in 2d UI of each 8 can move the whole
  // pattern by d UI. The end of an older pattern is a start if the UI ahead of
  // it are wrong. A first word of 8 UI is ambiguous if it starts with the last
  // 8 UI of the PHY word and has a wrong UI on either side of its start.
  logic other, other_now;
  logic [WORD_UI-1:0] early_q;
  logic [WORD_UI-1:0][2:0] place_q;
  always_ff @(posedge clk) begin
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      if (rx_valid) begin
        {early_q[ui_index], place_q[ui_index]} <= {early[ui_index],
        place[ui_index][2:0]};
      end
    end
  end
  assign other_now = told_unsure || (32'(told_at) >= WORD_UI ?
    early[told_at % WORD_UI] || place[told_at % WORD_UI][2:0] != '0 :
    early_q[told_at % WORD_UI] || place_q[told_at % WORD_UI] != '0);
  logic [ERROR_COUNT_WIDTH-1:0] charged, charged_now;
  logic [2:0] in_group, in_group_now;

  // Wrong UI in the complete words from that start on, and the pattern's UI
  // ahead of it
  logic [ERROR_COUNT_WIDTH-1:0] behind_start, from_start_now, lost, lost_now;

  // Wrong UI in the incomplete word, and the UI that are still missing from it
  logic [$clog2(WORD_UI+1)-1:0] ui_in_word, ui_in_word_now, missing_ui,
      missing_ui_now, first_size;
  assign first_size = burst_ui % WORD_UI == 0 ? ($bits(first_size))'(WORD_UI) :
                                    ($bits(first_size))'(burst_ui % WORD_UI);

  // Complete words of idle received after the last burst
  logic [15:0] idle_words;
  always_comb begin
    charged_now = rd_start ? '0 : charged;
    lost_now = rd_start ? '0 : lost;
    from_start_now = rd_start ? '0 : behind_start;
    ui_in_word_now = rd_start ? '0 : ui_in_word;
    missing_ui_now = rd_start || !told ? first_size : missing_ui;
    in_group_now = rd_start ? '0 : in_group;
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      if (in_burst[ui_index]) begin
        logic missed;
        missed = !told_now && !(tells && 32'(told_at) <= WORD_UI + ui_index);
        if (place[ui_index][2:0] == '0) in_group_now = '0;
        if (missed) lost_now += 1'b1;
        if (wrong[ui_index] && !(missed && in_group_now == 3'd4)) begin
          charged_now += 1'b1;
          if (in_group_now != 3'd4) in_group_now += 1'b1;
        end
      end
    end

    // If the start is in the previous word, some of its UI are in that word
    if (tells && 32'(told_at) < WORD_UI) begin
      missing_ui_now -= ($bits(missing_ui_now))'(WORD_UI - 32'(told_at));
    end
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      if (told_now || tells && 32'(told_at) <= WORD_UI + ui_index) begin
        if (wrong[ui_index] && in_burst[ui_index]) ui_in_word_now += 1'b1;
        missing_ui_now -= 1'b1;
        if (missing_ui_now == '0) begin
          from_start_now += ERROR_COUNT_WIDTH'(ui_in_word_now);
          ui_in_word_now = '0;
          missing_ui_now = ($bits(missing_ui_now))'(WORD_UI);
        end
      end
    end
  end
  always_ff @(posedge clk) begin
    if (rst || rd_start && !taken) begin
      {told, charged, lost, behind_start, in_group, idle_words,
       other, ui_in_word, missing_ui} <= '0;
    end else if (taken) begin
      told <= told_now || tells;
      if (tells) other <= other_now;
      else if (rd_start) other <= 1'b0;
      charged <= charged_now;
      lost <= lost_now;
      behind_start <= from_start_now;
      {ui_in_word, missing_ui} <= {ui_in_word_now, missing_ui_now};
      in_group <= in_group_now;
      idle_words <= rd_start ? '0 :
        idle_words + 16'(came_count == iterations_q && idle_words != '1);
    end
  end

  // The only exemption applies if words are missing, no more than the PHY can
  // keep, and no complete word of idle arrived. The same Valid occurs in a test
  // whose rest is still in the PHY, and that test has to pass
  // (`assert_burst_errors_kept_passes`).
  logic over_noisy, all_came, exempt;
  logic [15:0] rest;
  assign over_noisy = rd_resp_valid && !rd_start && mine &&
                      noisy_q && iterations_q != '0 && !other;
  assign all_came = came_count == iterations_q;
  assign exempt = idle_words == '0 && !burst_q &&
                  rest != '0 && 32'(rest) <= KEPT_UI;
  if (WORD_UI > 8) begin : g_noise
    assert_burst_errors_noise: assert property (
        over_noisy && !burst_q && passes && !exempt |->
          all_came && charged <= ERROR_COUNT_WIDTH'(test_threshold)
    );

    // Missing UI then exceed those that the PHY can keep by less than one
    // word
    assert_burst_errors_noise_exempt: assert property (
        over_noisy && passes && exempt |->
          lost + ERROR_COUNT_WIDTH'(burst_ui_q) - arrived <=
              ERROR_COUNT_WIDTH'(KEPT_UI + WORD_UI - 1)
    );

    // From the start on every wrong UI counts
    assert_burst_errors_noise_told: assert property (
        over_noisy && !burst_q && passes |->
            behind_start <= ERROR_COUNT_WIDTH'(test_threshold)
    );

    cover_burst_errors_noise_fails: cover property (
        over_noisy && !passes && !burst_q && lost > ERROR_COUNT_WIDTH'(KEPT_UI)
    );

    cover_burst_errors_noise_passes: cover property (
        over_noisy && passes && !burst_q && lost == ERROR_COUNT_WIDTH'(WORD_UI) &&
            !exempt &&
          test_threshold == 16'(WORD_UI / 2)
    );

    cover_burst_errors_noise_exempt: cover property (
        over_noisy && passes && !burst_q && exempt &&
            charged > ERROR_COUNT_WIDTH'(test_threshold)
    );

    cover_burst_errors_noise_made_up: cover property (
        over_noisy && passes && !burst_q && rest == '0 && lost != '0
    );
    if (RX_WORDS_IN_PHY != 0) begin : g_kept_more
      // Test that passes only through the exemption. For example, Valid is
      // silent in the first 168 of 192 UI, which counts as 84 wrong UI, and the
      // test passes at a threshold of 4.
      cover_burst_errors_noise_exempt_more: cover property (
          over_noisy && passes && exempt &&
              charged > ERROR_COUNT_WIDTH'(test_threshold) &&
            lost + ERROR_COUNT_WIDTH'(burst_ui_q) -
                arrived > ERROR_COUNT_WIDTH'(KEPT_UI)
      );
    end

    cover_burst_errors_noise_in_bursts: cover property (
        over_noisy && passes && burst_q && iterations_q >= 16'd2 &&
            error_count > 24'd4 &&
          error_count <= ERROR_COUNT_WIDTH'(test_threshold)
    );
  end

  if (WORD_UI > 8) begin : g_bursts
    burst_noise_fv u_noise (
      .clk, .rst, .rd_start, .taken, .burst_q, .iterations, .idle_length,
      .test_threshold, .over_noisy, .all_came, .passes, .runs_now, .nth_now,
      .gap_now, .in_burst, .wrong);
  end

  // Test cannot pass at any threshold if nothing of its pattern arrived
  logic began;
  always_ff @(posedge clk) begin
    if (rst) began <= 1'b0;
    else began <= !rd_start && began || taken && runs_now;
  end
  if (WORD_UI > 8) begin : g_nothing
    logic nothing;
    assign nothing = rd_resp_valid && !rd_start && mine &&
                     iterations_q != '0 && !began;

    assert_burst_errors_nothing: assert property (
        nothing && !noisy_q |-> !passes
    );

    // End of an older pattern is a right pattern for any Receiver if noise
    // silenced the UI ahead of it
    assert_burst_errors_noise_nothing: assert property (
        nothing && noisy_q && !other |-> !passes
    );

    cover_burst_errors_noise_nothing: cover property (
        nothing && noisy_q && !other
    );
  end

  // Total of wrong UI, and the distance from the last UI of the last burst
  // to the last wrong UI after it. The clock stops there after a postamble.
  logic [1:0] in_all;
  logic [7:0] ended, ended_now, behind, behind_now;
  logic [15:0] came_now;
  always_comb begin
    ended_now = rd_start ? '0 : ended;
    behind_now = rd_start ? '0 : behind;
    came_now = rd_start ? '0 : came_count;
    for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
      if (came_now == iterations && ended_now != '1) ended_now += 8'd1;
      if (last[ui_index]) came_now += 16'd1;
      if (wrong[ui_index]) behind_now = ended_now;
    end
  end
  always_ff @(posedge clk) begin
    if (rst || rd_start && !taken) {in_all, ended, behind} <= '0;
    else if (taken) begin
      in_all <= $countones(wrong) + 32'(rd_start ? 2'd0 : in_all) > 2 ? 2'd3 :
        (rd_start ? 2'd0 : in_all) + 2'($countones(wrong));
      ended <= ended_now;
      behind <= behind_now;
    end
  end

  cover_burst_errors_behind: cover property (
      judged && burst_q && iterations_q >= 16'd2 && in_all == 2'd1 &&
        behind != '0 && passes
  );

  // Wrong UI in the last four UI of a burst, in a burst after the first, and in
  // an idle (none, one or more). as_asked is high while each idle was as
  // requested.
  logic near_end, second, as_asked;
  logic [1:0] in_idle;
  logic [WORD_UI-1:0] idle_wrong;
  assign idle_wrong = wrong & ~early & ~in_burst;
  always_ff @(posedge clk) begin
    if (rst || rd_start && !(taken && runs_now)) begin
      {near_end, second, in_idle} <= '0;
      as_asked <= 1'b1;
    end else if (taken && runs_now) begin
      as_asked <= (rd_start || as_asked) &&
                  (nth_now >= iterations || gap_now == 17'(idle_length));
      in_idle <= idle_wrong == '0 ? (rd_start ? 2'd0 : in_idle) :
        (rd_start || in_idle == '0) && $onehot(idle_wrong) ? 2'd1 : 2'd2;
      second <= !rd_start && (second ||
                              nth_now != '0 && (wrong & in_burst) != '0);
      if (rd_start) near_end <= 1'b0;
      for (int ui_index = 0; ui_index < WORD_UI; ui_index++) begin
        for (int ui_offset = 0; ui_offset < 4; ui_offset++) begin
          if (ui_index + ui_offset < WORD_UI && wrong[ui_index] &&
              last[ui_index+ui_offset]) begin
            near_end <= 1'b1;
          end
        end
      end
    end
  end
  for (genvar ui_offset = 0; ui_offset <= 24; ui_offset += 4) begin : g_idle
    cover_burst_errors_right: cover property (
        judged && idle_length_q == 16'(ui_offset) && iterations_q >= 16'd2 &&
            error_count == '0 && passes
    );

    cover_burst_errors_at_threshold: cover property (
        judged && idle_length_q == 16'(ui_offset) && iterations_q >= 16'd2 &&
            test_threshold == 16'd2 &&
          error_count == 2 && passes
    );

    cover_burst_errors_over: cover property (
        judged && idle_length_q == 16'(ui_offset) && iterations_q >= 16'd2 &&
            test_threshold == 16'd1 &&
          error_count == 2 && !passes
    );
  end

  cover_burst_errors_in_idle: cover property (
      judged && in_idle == 2'd2 && error_count == '0 && iterations_q >= 16'd2 &&
        passes
  );

  cover_burst_errors_near_end: cover property (
      judged && near_end && iterations_q >= 16'd2 && passes
  );

  // The same for a Continuous pattern, also with its last UI wrong
  cover_burst_errors_behind_one: cover property (
      judged && !burst_q && in_all == 2'd1 && behind > 8'd64 &&
          test_threshold == '0 &&
        passes
  );

  cover_burst_errors_last_ui: cover property (
      judged && !burst_q && error_count == 1 && near_end &&
          test_threshold == '0 && !passes
  );

  // Only the last group is wrong, in a length that is not a multiple of a word
  if (WORD_UI > 8) begin : g_part
    cover_burst_errors_last_group: cover property (
        judged && !burst_q && error_count == 1 && near_end &&
            test_threshold == '0 && !passes &&
          burst_ui_q == 16'(WORD_UI + 8)
    );
  end

  // One burst ends and the next starts in the same word, and the clock stops
  // with the word that contains the last UI
  logic shared, stops_there;
  always_ff @(posedge clk) begin
    if (rst || rd_start && !taken) {shared, stops_there} <= '0;
    else if (taken) begin
      shared <= !rd_start && shared ||
                last != '0 && in_burst[WORD_UI-1] && !last[WORD_UI-1];
      stops_there <= last != '0;
    end
  end

  cover_burst_errors_shared: cover property (
      judged && shared && error_count == '0 && iterations_q >= 16'd2 && passes
  );

  cover_burst_errors_stops_there: cover property (
      judged && stops_there && error_count == '0 && iterations_q >= 16'd2 &&
          passes
  );

  cover_burst_errors_short: cover property (
      short_test && rd_resp_valid && iterations_q == 16'd3 &&
          came_count == 16'd2 &&
        error_count == '0
  );

  cover_burst_errors_later_burst: cover property (
      judged && second && iterations_q >= 16'd3 && passes &&
          test_type_q == TYPE_PER_LANE_ID && lane_used &&
        rd_resp_lanes[tracked_lane]
  );

  // Wrong UI in the first frame of the first burst, and one ahead of it
  logic first_wrong, ahead;
  always_ff @(posedge clk) begin
    if (rst) {first_wrong, ahead} <= '0;
    else if (taken) begin
      first_wrong <= !rd_start && first_wrong || near[12:8] != '0;
      ahead <= !rd_start && ahead || now_ahead;
    end else if (rd_start) {first_wrong, ahead} <= '0;
  end
  if (WORD_UI > 8) begin : g_first
    cover_burst_errors_first_wrong: cover property (
        judged && first_wrong && error_count == 1 && passes
    );

    cover_burst_errors_ahead: cover property (judged && ahead && passes);

    cover_burst_errors_ahead_id: cover property (
        judged && ahead && test_type_q == TYPE_PER_LANE_ID && lane_used &&
            rd_resp_lanes[tracked_lane] &&
          iterations_q >= 16'd2
    );
  end

  // Continuous pattern of one frame, with a wrong UI in the frame or ahead of
  // it. The limits are those of a burst of one frame.
  logic [16:0] near_all;
  always_ff @(posedge clk) begin
    if (rst) near_all <= '0;
    else if (taken) near_all <= (rd_start ? '0 : near_all) | near;
    else if (rd_start) near_all <= '0;
  end
  if (WORD_UI > 8) begin : g_one_frame
    for (genvar ui_index = 0; ui_index < 16; ui_index++) begin : g_ui
      if (ui_index != 7 && ui_index != 11) begin : g_told
        cover_burst_errors_one_frame: cover property (
            judged && !burst_q && burst_ui_q == 16'd8 && near_all[ui_index] &&
                passes
        );
      end
    end
  end

  // Single burst does not fill its last word
  if (WORD_UI > 8) begin : g_alone
    cover_burst_errors_alone: cover property (
        judged && iterations_q == 16'd1 && idle_length_q == '0 &&
            burst_ui_q == 16'(WORD_UI + 8) &&
          passes
    );
  end

  // Idle longer than requested, and a shorter one
  cover_burst_errors_longer: cover property (
      judged && !as_asked && idle_length_q == '0 && iterations_q >= 16'd2 &&
          passes
  );

  cover_burst_errors_shorter: cover property (
      judged && idle_length_q == 16'd48 && iterations_q == 16'd3 &&
          burst_ui_q == 16'(WORD_UI) &&
        !as_asked && passes
  );

  // Rules for Valid alone, with any received data
  test_start_fv u_test (.nothing(noisy_q && !began), .rest,
    .clk, .rst, .rx_valid, .rx_vld, .rd_start, .rd_done, .rd_resp_valid,
    .mine_now, .mine, .test_window, .burst, .burst_q, .burst_ui, .iterations,
    .iterations_q, .test_threshold, .passes);

endmodule

// Injects a few bit errors into the remote's pattern in the tests in which the
// design compares the number of errors with a threshold
class test_error_planner extends uvm_subscriber #(sideband_packet);
  remote_link_status status;
  remote_transmitter transmitter;
  counted_errors counted;
  channel_faults wires;

  // Lanes that the design doesn't compare, so any number of errors is allowed
  lane_set_t masked_lanes;

  int unsigned spoiled_percent;

  // Test that the remote's next pattern belongs to, regardless of the side
  // that started it
  pattern_settings settings;
  bit is_sweep;

  local bit trains_valid;
  local bit is_count_cut;

  // Design's latest request, and whether the pattern belongs to it
  local pattern_settings local_settings;
  local bit is_local_test;
  int unsigned local_patterns_spoiled;
  int unsigned patterns_spoiled;

  // Results that the remote requested while its pattern was still on the wires
  // when the complete request had arrived. Either the count was complete or
  // part of it was still missing
  int unsigned requested_after_pattern;
  int unsigned requested_early;

  // For the test that just ended, the number of missing UI, and the number of
  // UI received after the count
  int unsigned missing_ui;
  int unsigned surplus_ui;
  int unsigned masked_patterns;

  // Tests of Valid with the number of wrong UI below, equal to and above the
  // threshold
  int unsigned valid_below;
  int unsigned valid_equal;
  int unsigned valid_above;

  // Every second test of Valid in bursts has its errors where the local
  // Receiver searches for the start of a burst
  bit spoils_starts;
  bit spoils_first_words;
  int unsigned starts_spoiled;
  local int unsigned start_turn;
  local bit is_start_next;

  // Each test of Valid in bursts has its errors at the end of a burst, in the
  // idle time, or none
  bit spoils_gaps;
  int unsigned gaps_spoiled;
  local int unsigned gap_turn;

  // Every second test in bursts has a high UI of Valid after its last burst
  bit spoils_ends;
  int unsigned ends_spoiled;

  // Uses each position in the postamble in turn, separately for each pattern,
  // starting with this one
  bit has_ends_in_turn;
  int unsigned first_end;
  local int unsigned ends_of[pattern_kind_e];

  // Same after each pattern without bursts. If enabled, every second
  // pattern of the remote that exceeds the length of the state loses Valid
  // instead, from a point after that length on
  bit spoils_pattern_ends;
  bit drops_pattern_ends;
  bit drops_last_frames;
  int unsigned ends_lost;

  // Pattern ends without a false high UI, because the clock stops too early for
  // it
  int unsigned ends_without_room;
  local bit is_loss_next;
  localparam int unsigned FARTHEST_BEHIND = 200;

  // In aggregate mode some of the wrong UI are on Valid
  bit mixes_valid;
  int unsigned valid_mixed;
  int unsigned above_threshold_with_valid;
  int unsigned within_with_valid;

  // Patterns in bursts or with a partial frame that had errors on data, by
  // whether the design requested the test
  int unsigned irregular_patterns_changed[2];

  // Local PHY, for the number of words that it holds. A pattern of up to
  // this length may be completely inside of the PHY, and this many more groups
  // flush all of it
  phy_model_config phy;

  // Words of the pattern that were still in the PHY at the remote's request
  int unsigned words_missing;
  int unsigned words_missing_most;

  // Part of the pattern didn't arrive, and the last received word was idle. So
  // the design can determine that the PHY holds no more words
  bit is_end_lost;

  // Missing UI, and whether the last word received was idle, with or
  // without missing words
  local int unsigned missing_in_phy;
  local bit has_idle_word;

  phy_receiver receiver;

  // Words in the PHY at the start of the pattern contain the late start of
  // the previous one. They equal the beginning of a pattern whose Valid was
  // then static for some time, so the design has to keep that start and may
  // fail a good test
  bit is_after_stale_start;
  int unsigned stale_starts;

  // Each pattern of the remote without bursts has a random Valid in front
  bit spoils_fronts;
  int unsigned fronts_spoiled;
  localparam int unsigned WORDS_AT_END = 4;
  localparam int unsigned DROP_MOST = 64;
  localparam int unsigned DEAD_PERCENT = 25;

  // Possible outcomes of a test with too many wrong UI at the front, if the
  // noise contains a position that a Receiver may take for the start:
  // - Receiver counts the idle time after the pattern as its end, which
  //   adds some wrong UI for a late start. The sum with those after the start
  //   may be within the threshold.
  // - Clock stops while the PHY still holds words, a limit of the design.
  // - Pattern continues after its count, so a complete pattern follows the
  //   late start. No Receiver can detect that.
  // - Same after noise with a continuous clock. A Receiver has no
  //   information about the UI of the start, and the whole count was correct
  //   from that UI.
  typedef enum int {NoisyStartMustFail, NoisyStartFewErrorsPossible, NoisyStartWordsHeldInPhy,
      NoisyStartCompleteFromLateStart,
      NoisyStartAfterDisturbedIdle} noisy_start_outcome_e;

  // Design continues the comparison until the request arrives
  localparam realtime TIME_FOR_REQUEST = 100ns;

  // Percentage of the tests planned as one of the last three. A request takes
  // 80 ns on the wire, plus the delay until it is sent
  localparam int unsigned EXCUSED_PERCENT = 5;
  localparam int unsigned TRIES_MOST = 50;
  localparam realtime LONGEST_REQUEST = 100ns;
  localparam int unsigned BEHIND_PERCENT = 30;

  // Share of tests with wrong UI before a late start and after it, each within
  // the threshold
  localparam int unsigned SPLIT_PERCENT = 15;

  // Set by a test that needs at least one pattern with too many wrong UI and no
  // exception. After `FRONTS_FREE` spoiled patterns without one, each further
  // pattern is planned that way until one has occurred. With
  // `starts_a_word_late` only the total number of missing words may show it
  bit ensures_failure;

  // Number of pattern words before each late start, if not 0
  int unsigned words_ahead_least;
  int unsigned words_ahead_most;
  int unsigned above_threshold_unexempted;
  int unsigned fronts_ensured;
  localparam int unsigned FRONTS_FREE = 4;

  int unsigned words_in_phy;
  local virtual control_if control_vif;
  int unsigned errors_planned_after_start;

  // Late starts with a false start in the last words, for a PHY that holds them
  int unsigned late_near_end;

  // Late starts that are visible only in the second idle group, or only in the
  // total number of missing words
  int unsigned above_threshold_in_burst_group;
  int unsigned above_threshold_in_words;

  // Smallest number that exceeds what the PHY may hold, as the postamble
  // pushes some words of the pattern out
  localparam int unsigned WORDS_LATE_MOST =
      2 + (HALF_RATE_POSTAMBLE + WORD_UI - 1) / WORD_UI;
  localparam int unsigned LANES_PERCENT = 40;
  localparam int unsigned CLEAN_PERCENT = 40;
  localparam int unsigned COSTLY_PERCENT = 20;
  localparam int unsigned COSTLY_THRESHOLD = 16;

  // The remote requests the result before the end, and all errors have to occur
  // before that
  bit skips_later_half;

  // Every other front reaches into the last words and ends with idle
  bit reaches_last_words;

  // Starts one to three words late, so few enough that a PHY could hold them
  bit starts_a_word_late;

  // Masked patterns in aggregate mode
  int unsigned masked_in_aggregate;

  covergroup masked_errors with function sample(bit is_aggregate, bit is_local_test);
    option.per_instance = 1;
    option.comment = "CMP-03, errors on masked Lanes alone";
    counts_as_one: coverpoint is_aggregate {
      bins each_lane = {0};
      bins all_lanes = {1};
    }
    requested_by_local: coverpoint is_local_test;
    both: cross counts_as_one, requested_by_local;
  endgroup

  covergroup gaps with function sample(
      int unsigned idle_ui, valid_error_place_e where, bit allows_errors,
      bit is_too_much, bit is_clock_free);
    option.per_instance = 1;
    option.comment = "Bursts of Valid, a wrong UI between two of them";
    idle: coverpoint idle_ui {
      bins counts[] = {0, 1, 2, 3, 4, 7, 8, 16, 24, 40};
    }
    place: coverpoint where;
    threshold: coverpoint allows_errors;
    above: coverpoint is_too_much;
    clock: coverpoint is_clock_free;

    // Pattern without idle time has no position in it, and an error there
    // needs a threshold
    all: cross idle, place, threshold, clock {
      ignore_bins no_idle = binsof(idle) intersect {0} &&
                            binsof(place) intersect {ValidErrorPlaceIdle};
      ignore_bins has_no_vote = binsof(threshold) intersect {0} &&
                           binsof(place) intersect {ValidErrorPlaceIdle};
    }
    both_ways: cross place, above {
      ignore_bins none_too_much = binsof(place) intersect {ValidErrorPlaceNone} &&
                                  binsof(above) intersect {1};
    }
  endgroup

  covergroup spoiled_ends with function sample(
      int unsigned place, pattern_kind_e kind, bit is_clock_free);
    option.per_instance = 1;
    option.comment = "Valid high for one UI after the last burst of a test";
    where: coverpoint place {bins groups[4] = {[0:WORD_UI-1]};}
    pattern: coverpoint kind {
      bins kinds[] = {PatternKindLfsr, PatternKindLaneId, PatternKindValid};
    }
    clock: coverpoint is_clock_free;
    in_postamble: coverpoint place {
      bins places[] = {[0:HALF_RATE_POSTAMBLE-1]};
    }
    all: cross where, pattern, clock;
    each: cross in_postamble, pattern;
  endgroup

  covergroup pattern_ends with function sample(
      int unsigned place, pattern_kind_e kind, bit is_clock_free,
      bit ends_in_word);
    option.per_instance = 1;
    option.comment = "Valid high for one UI after a pattern without bursts";
    where: coverpoint place {
      bins first_word = {[0:WORD_UI-1]};
      bins second_word = {[WORD_UI:2*WORD_UI-1]};
      bins near = {[2*WORD_UI:4*WORD_UI-1]};
      bins far = {[4*WORD_UI:FARTHEST_BEHIND]};
    }
    pattern: coverpoint kind {
      bins kinds[] = {PatternKindLfsr, PatternKindLaneId, PatternKindValid};
    }
    clock: coverpoint is_clock_free;
    in_word: coverpoint ends_in_word;
    all: cross where, pattern, in_word;
  endgroup

  covergroup lost_ends with function sample(
      int unsigned ui_lost, pattern_kind_e kind, bit is_clock_free,
      bit ends_in_word);
    option.per_instance = 1;
    option.comment = "A long pattern without bursts loses Valid at its end";
    how_many: coverpoint ui_lost {
      bins frame = {GROUP_UI};
      bins word = {[GROUP_UI+1:WORD_UI]};
      bins more = {[WORD_UI+1:$]};
    }
    pattern: coverpoint kind {
      bins kinds[] = {PatternKindLfsr, PatternKindLaneId, PatternKindValid};
    }
    clock: coverpoint is_clock_free;
    in_word: coverpoint ends_in_word;
    all: cross how_many, pattern;
    ends: cross pattern, clock, in_word;
  endgroup

  covergroup noisy_fronts with function sample(
      int unsigned first_right, int unsigned length, bit is_too_much,
      pattern_kind_e kind, bit is_masked, bit is_clock_free,
      int unsigned drop_ui);
    option.per_instance = 1;
    option.comment = "Valid random in front of a pattern and right after that";
    ends: coverpoint (length - first_right) / WORD_UI {
      bins last_words = {[0:WORDS_AT_END]};
      bins last_quarter = {[WORDS_AT_END+1:31]};
      bins earlier = {[32:$]};
    }
    above: coverpoint is_too_much;
    pattern: coverpoint kind {bins kinds[] = {PatternKindLfsr, PatternKindValid};}
    masked: coverpoint is_masked;
    clock: coverpoint is_clock_free;
    drop: coverpoint drop_ui {
      bins none = {[0:GROUP_UI-1]};
      bins less_than_idle = {[GROUP_UI:2*GROUP_UI-1]};
      bins like_idle = {[2*GROUP_UI:$]};
    }
    all: cross ends, pattern, masked, clock, drop;
  endgroup

  covergroup lone_starts with function sample(
      int unsigned place, bit is_first, bit is_too_much, bit is_clock_free);
    option.per_instance = 1;
    option.comment = "One wrong UI where the design searches for a burst of Valid";
    where: coverpoint place {
      bins in_frame[] = {[0:GROUP_UI-1]};
      bins behind = {GROUP_UI};
      bins before_start = {GROUP_UI + 1};
    }
    first: coverpoint is_first;
    above: coverpoint is_too_much;
    clock: coverpoint is_clock_free;
    all: cross where, first, above {
      ignore_bins only_first = binsof(first) intersect {0} &&
                               binsof(where) intersect {[GROUP_UI:GROUP_UI+1]};
    }
  endgroup

  `uvm_component_utils(test_error_planner)

  // Injected fault of the run, because two of them require errors on the
  // wires
  local string fault;

  function new(string name, uvm_component parent);
    super.new(name, parent);
    masked_errors = new();
    gaps = new();
    lone_starts = new();
    spoiled_ends = new();
    pattern_ends = new();
    lost_ends = new();
    noisy_fronts = new();
    fault = injected_fault::name();
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    if (!uvm_config_db #(virtual control_if)::get(this, "", "control", control_vif))
      `uvm_fatal("missing_interface", "no control_if named control")
  endfunction

  virtual function void write(sideband_packet t);
    if (t.is_clock_pattern) begin
      // End of a link may have interrupted the test that these errors were
      // planned for
      counted.clear();
      return;
    end
    if (t.direction != SidebandDirectionFromRemote) begin
      if (t.message inside {SidebandMsgStartRxInitDToCPointTestReq,
                            SidebandMsgStartRxInitDToCEyeSweepReq})
        local_settings = settings_of(t);
      return;
    end
    case (t.message)
      SidebandMsgStartTxInitDToCPointTestReq, SidebandMsgStartTxInitDToCEyeSweepReq:
      begin
        settings = settings_of(t);
        is_local_test = 0;
        is_sweep = t.message == SidebandMsgStartTxInitDToCEyeSweepReq;
        counted.clear();
      end
      SidebandMsgStartRxInitDToCPointTestResp,
      SidebandMsgStartRxInitDToCEyeSweepResp: begin
        settings = local_settings;
        is_local_test = 1;
        counted.clear();
      end
      SidebandMsgLfsrClearErrorReq: begin
        counted_errors::is_word_cut = 0;
        words_in_phy = 32'(control_vif.words_held_most);
        plan();
      end
      SidebandMsgTxInitDToCResultsReq, SidebandMsgRxInitDToCResultsReq,
      SidebandMsgRxInitDToCTxCountDoneReq: begin
        note_time_of_request(t.message == SidebandMsgTxInitDToCResultsReq);
        counted.disarm();
        words_missing = counted_errors::words_inside;
        counted_errors::words_missing = words_missing;
        missing_in_phy = counted_errors::ui_inside;
        has_idle_word = receiver.is_last_word_idle();
        is_end_lost = words_missing != 0 && has_idle_word;
        counted_errors::is_end_inside = is_end_lost;
        counted_errors::is_end_hidden = phy.ends_at_last_high &&
            counted.is_end_lost && !status.is_clock_running_free;
        if (words_missing > words_missing_most)
          words_missing_most = words_missing;
        if (settings != null) begin
          if ((is_count_cut || settings.is_burst_mode) && counted.has_struck())
            irregular_patterns_changed[is_local_test]++;
          counted.judge_tolerated(32'(settings.error_threshold));
          counted.note_what_decides(settings);
        end
        counted_errors::has_lanes_with_noise = settings != null &&
            is_start_hidden() &&
            (counted.failed_lanes(32'(settings.error_threshold)) &
             ~masked_lanes) != 0;
        counted_errors::is_lane_sum_above_threshold =
            settings != null && settings.is_aggregate &&
            counted.lane_errors() > 32'(settings.error_threshold);
        note_sum_with_valid();
        note_errors_after_start();
        note_errors_so_far();
        counted_errors::is_masked_lane_above_threshold = settings != null &&
            (counted.failed_lanes(32'(settings.error_threshold)) &
             masked_lanes) != 0;
        counted_errors::is_valid_above_threshold = settings != null &&
            counted.valid_errors() > 32'(settings.error_threshold);
        counted_errors::is_each_lane_full = settings != null &&
            wires.spoiled_at(status.rate) == '0 && has_full_lanes();
        note_full_lanes();
      end
      default: ;
    endcase
  endfunction

  // Finds sums that exceed the threshold only with the errors on Valid, or only
  // if a UI counts twice
  local function void note_sum_with_valid();
    lane_set_t lanes = lanes_of(status.transmit_map) &
                       lanes_of(status.remote_receive_map) & ~masked_lanes;
    int unsigned start = settings == null ? 0 : excused_ui();
    int unsigned together = counted.wrong_ui(lanes, .counts_valid(1),
                                             .valid_from(start));
    int unsigned apart = counted.wrong_ui(lanes) + counted.valid_errors();
    int unsigned threshold = settings == null ? 0 :
                             32'(settings.error_threshold);
    bit is_sum = settings != null && settings.is_aggregate && !trains_valid;
    counted_errors::is_above_threshold_with_valid =
        is_sum && counted.wrong_ui(lanes) <= threshold && together > threshold;
    counted_errors::is_twice_with_valid =
        is_sum && !counted.has_leading_noise && counted.valid_errors() <= threshold &&
        together <= threshold && apart > threshold;
    above_threshold_with_valid += 32'(counted_errors::is_above_threshold_with_valid);
    within_with_valid += 32'(counted_errors::is_twice_with_valid);
  endfunction

  // Errors before the start are excused, and the errors after it alone
  // exceed the threshold
  local function void note_errors_after_start();
    int unsigned start = settings == null ? 0 : excused_ui();
    counted_errors::is_stale_start_only =
        is_after_stale_start && !is_start_hidden();
    counted_errors::is_above_threshold_after_start = start != 0 &&
        counted.valid_errors_from(start) > 32'(settings.error_threshold);
    counted_errors::is_above_threshold_in_burst_group = settings != null && start == 0 &&
        counted.valid_errors() > 32'(settings.error_threshold) &&
        find_excuse(1, start) != NoisyStartMustFail;
    above_threshold_in_burst_group += 32'(counted_errors::is_above_threshold_in_burst_group);
    counted_errors::is_above_threshold_in_words = settings != null &&
        counted.valid_errors() > 32'(settings.error_threshold) &&
        find_excuse(0, start) == NoisyStartMustFail && misses_too_many();
    above_threshold_in_words += 32'(counted_errors::is_above_threshold_in_words);
    above_threshold_unexempted += 32'(settings != null && is_start_hidden() &&
        counted.valid_errors() > 32'(settings.error_threshold) &&
        find_excuse(0, start) == NoisyStartMustFail);
    counted_errors::is_above_threshold_by_one_word =
        counted_errors::is_above_threshold_in_words && has_a_word_too_many();
    counted_errors::is_above_threshold_in_sum = settings != null && is_start_hidden() &&
        find_excuse(0, start) == NoisyStartMustFail && is_split_by_start();
    counted_errors::is_above_threshold_after_idle = settings != null &&
        is_start_hidden() && is_end_lost &&
        counted.valid_errors() > 32'(settings.error_threshold) &&
        find_excuse(0, start) == NoisyStartMustFail;
  endfunction

  // Applies with a few UI missing. Words that the PHY may hold aren't counted
  local function void note_errors_so_far();
    int unsigned open_ui = missing_ui + words_in_phy * WORD_UI;
    int unsigned length = settings == null ? 0 : 32'(settings.burst_ui);
    int unsigned threshold = settings == null ? 0 :
                             32'(settings.error_threshold);
    lane_set_t lanes = lanes_of(status.transmit_map) &
                       lanes_of(status.remote_receive_map) & ~masked_lanes;
    counted_errors::is_above_threshold_without_end =
        missing_ui != 0 && length > open_ui && !is_start_hidden() &&
        (counted.valid_errors_before(length - open_ui) > threshold ||
         !trains_valid &&
             ((counted.failed_lanes_before(length - open_ui, threshold) &
               lanes) != 0 ||
              settings.is_aggregate &&
                  counted.wrong_ui(lanes, .counts_valid(1),
                                   .end_at(length - open_ui)) > threshold));
  endfunction

  local function void note_time_of_request(bit is_of_remote);
    int unsigned out = transmitter.pattern_ui_out();
    int unsigned length = settings == null || settings.is_burst_mode ? 0 :
                          32'(settings.burst_ui);
    counted_errors::is_still_running =
        is_of_remote && transmitter.is_sending_pattern();
    missing_ui = is_of_remote && out < length ? length - out : 0;
    surplus_ui = is_of_remote && length != 0 && out > length ? out - length : 0;
    requested_after_pattern += 32'(counted_errors::is_still_running && missing_ui == 0);
    requested_early += 32'(missing_ui != 0);
    counted_errors::is_far_too_early = missing_ui > counted_errors::LATE_MOST;
  endfunction

  local function pattern_settings settings_of(sideband_packet t);
    trains_valid = status.state inside {
        StateMbTrainValVref, StateMbTrainValTrainCenter, StateMbTrainValTrainVref};
    settings_of = pattern_settings::from_message(t.message_info, t.data,
                                                 trains_valid);
    is_count_cut = !settings_of.is_burst_mode &&
        32'(settings_of.burst_ui) % settings_of.frame_ui() != 0;
    settings_of.keep_whole_frames();
  endfunction

  local function void note_full_lanes();
    lane_levels_s spoiled = wires.spoiled_at(status.rate);
    counted_errors::full_lanes = '0;
    counted_errors::full_sum_lanes = '0;
    if (settings == null) return;
    if (settings.is_aggregate && spoiled == '0)
      counted.note_full_sum(lanes_of(status.transmit_map) &
                                lanes_of(status.remote_receive_map) &
                                ~masked_lanes,
                            32'(settings.error_threshold));
    for (int unsigned lane = 0; lane < DATA_LANES; lane++)
      counted_errors::full_lanes[lane] =
          !spoiled.data[lane] && !masked_lanes[lane] &&
          counted.errors_on(lane) == 32'(settings.error_threshold);
  endfunction

  local function bit has_full_lanes();
    for (int unsigned lane = 0; lane < DATA_LANES; lane++)
      if (counted.errors_on(lane) != 32'(settings.error_threshold)) return 0;
    return 1;
  endfunction

  // State that looks for consecutive clean iterations has no threshold. In
  // LINKSPEED a failing Lane reduces the width, so no Lane fails there
  local function void plan();
    is_after_stale_start =
        !status.is_clock_running_free && receiver.has_start_inside();
    counted_errors::is_after_stale_start = is_after_stale_start;
    stale_starts += 32'(is_after_stale_start);
    plan_errors();
    late_near_end += 32'(counted.has_late_start(
        32'(settings == null ? 0 : settings.burst_ui)));
    transmitter.groups_to_drain =
        phy.words_held_now() != 0 && needs_all_words() ?
        phy.ui_held_most() / GROUP_UI : 0;
  endfunction

  // Requirement of the local PHY in words of the controller, for bursts, for
  // short patterns and before data. An error in the last words has no effect
  // while these words stay in the PHY
  local function bit needs_all_words();
    int unsigned length = settings == null ? 0 : 32'(settings.burst_ui);
    return drains_by_length() || counted.reaches(length - fits_in_phy_ui());
  endfunction

  local function int unsigned fits_in_phy_ui();
    return phy.ui_held_most() + WORD_UI;
  endfunction

  local function bit drains_by_length();
    int unsigned length = settings == null ? 0 : 32'(settings.burst_ui);
    return length <= fits_in_phy_ui() || settings.is_burst_mode ||
           status.state == StateMbTrainLinkSpeed;
  endfunction

  local function void plan_errors();
    lane_set_t lanes = lanes_of(status.transmit_map) &
                       lanes_of(status.remote_receive_map);
    counted.clear();
    counted_errors::at_design = counted;
    counted_errors::counts_any_lane = settings != null && settings.is_aggregate;
    counted_errors::is_each_lane_full = 0;
    counted_errors::full_lanes = '0;
    counted_errors::full_sum_lanes = '0;
    if (settings == null || !happens(spoiled_percent) ||
        !(status.state inside {[StateMbTrainValVref:StateMbTrainLinkSpeed]})) return;
    if (spoils_ends && !is_local_test && settings.is_burst_mode &&
        (has_ends_in_turn || $urandom_range(1))) begin
      spoil_end();
      return;
    end
    if (spoils_fronts) begin
      if (!is_local_test && !settings.is_burst_mode &&
          status.state != StateMbTrainLinkSpeed) spoil_front();
      return;
    end
    if (spoils_pattern_ends && !settings.is_burst_mode) begin
      spoil_pattern_end();
      return;
    end
    if (trains_valid) begin
      plan_valid();
      return;
    end
    if ((lanes & masked_lanes) != 0 && $urandom_range(1)) begin
      counted.overrun(settings, lanes & masked_lanes);
      masked_patterns++;
      if (settings.is_aggregate) masked_in_aggregate++;
      masked_errors.sample(settings.is_aggregate, is_local_test);
      counted.arm();
      return;
    end
    if (mixes_valid && settings.is_aggregate && settings.error_threshold != 0 &&
        !settings.is_burst_mode && !is_local_test && (lanes & ~masked_lanes) != 0 &&
        status.state != StateMbTrainLinkSpeed) begin
      counted.overlap_valid(settings, lanes & ~masked_lanes);
      valid_mixed++;
      counted.arm();
      return;
    end

    // Counts at the threshold are the most significant ones for a comparison.
    // With a threshold of 0 only a single error remains
    if (settings.error_threshold == 0) begin
      if (status.state != StateMbTrainLinkSpeed) counted.overrun(settings, lanes);
    end else randcase
      1: counted.spread(settings, lanes);
      2: counted.overlap(settings, lanes);
      1: if (status.state != StateMbTrainLinkSpeed)
           counted.overrun(settings, lanes);
    endcase
    if (counted.is_empty()) return;
    patterns_spoiled++;
    if (is_local_test) local_patterns_spoiled++;
    counted_errors::misses_one =
        fault == (is_local_test ? "own_error_missed" : "error_missed") ? fault : "";
    counted.arm();
  endfunction

  // Directly below the threshold, at it and directly above it. A failed test of
  // the design would end the training, so those tests stay within the threshold
  local function void plan_valid();
    int unsigned threshold = 32'(settings.error_threshold);
    int unsigned wanted;
    counted_errors::tolerates_later_words =
        fault == "valid_later_words_forgiven";
    counted_errors::tolerates_first_words =
        fault == "valid_first_word_forgiven";
    if (spoils_gaps && !is_local_test && settings.is_burst_mode) begin
      spoil_gap();
      return;
    end
    is_start_next = !is_start_next;
    if (spoils_starts && is_start_next && !is_local_test && settings.is_burst_mode)
    begin
      start_turn++;
      if (!spoils_first_words && start_turn % 5 != 0)
        spoil_each_start(start_turn % 5);
      else spoil_start();
      return;
    end
    wanted = $urandom_range(threshold + (is_local_test ? 0 : 1),
                                         threshold == 0 ? 0 : threshold - 1);
    counted.plan_valid(settings, wanted);
    if (counted.is_empty()) return;
    if (wanted > threshold) valid_above++;
    else if (wanted == threshold) valid_equal++;
    else valid_below++;
    counted.arm();
  endfunction

  // Each position in turn, in half of the cases with additional errors that
  // exceed the threshold by one
  local function void spoil_gap();
    int unsigned threshold = 32'(settings.error_threshold);
    valid_error_place_e where = valid_error_place_e'(gap_turn % 3);
    bit is_too_much = gap_turn / 3 % 2 == 1;
    int unsigned others = 0;
    gap_turn++;
    if (where == ValidErrorPlaceIdle && (settings.idle_ui == 0 || threshold == 0))
      where = ValidErrorPlaceEndOfBurst;
    if (where == ValidErrorPlaceEndOfBurst && threshold == 0) is_too_much = 1;
    if (where == ValidErrorPlaceNone) is_too_much = 0;
    if (is_too_much) others = threshold + (where == ValidErrorPlaceIdle ? 1 : 0);
    counted_errors::tolerates_end = fault == "valid_end_forgiven";
    counted.plan_valid_gap(settings, where, others,
                           status.is_clock_running_free);
    gaps.sample(32'(settings.idle_ui), where, threshold != 0, is_too_much,
                status.is_clock_running_free);
    if (where != ValidErrorPlaceNone) gaps_spoiled++;
    counted.arm();
  endfunction

  local function void spoil_end();
    int unsigned turn = first_end + ends_of[settings.kind]++;
    int unsigned place;
    if (!counted.plan_after_last(
        settings, status.is_clock_running_free,
        status.state == StateMbTrainLinkSpeed,
        has_ends_in_turn ? turn % HALF_RATE_POSTAMBLE : counted_errors::ANY,
        place)) return;
    spoiled_ends.sample(place, settings.kind, status.is_clock_running_free);
    `uvm_info("valid_after_end", $sformatf(
        "UI %0d after %0d bursts of %0d UI of %s, idle %0d, at %s", place,
        settings.iterations, settings.burst_ui, settings.kind.name(),
        settings.idle_ui, status.rate.name()), UVM_LOW)
    ends_spoiled++;
    counted.arm();
  endfunction

  // More frames than the threshold tolerates, and none within the length of the
  // state. LINKSPEED would reduce the width
  local function void spoil_pattern_end();
    int unsigned length = 32'(settings.burst_ui);
    int unsigned usual = 32'(pattern_settings::length_of(settings.kind));
    int unsigned frames_least =
        32'(settings.error_threshold) / (GROUP_UI / 2) + 1;
    bit ends_in_word = length % WORD_UI != 0;
    int unsigned frames_most = length > usual ? (length - usual) / GROUP_UI : 0;
    bit can_drop_message;
    int unsigned place;
    if (drops_last_frames && frames_most > 1) frames_most = 1;
    can_drop_message = drops_pattern_ends && !is_local_test &&
               status.state != StateMbTrainLinkSpeed && frames_most >= frames_least;
    is_loss_next = can_drop_message && !is_loss_next;
    if (is_loss_next) begin
      int unsigned few = frames_least + WORD_UI / GROUP_UI;
      int unsigned ui_lost;
      randcase
        2: frames_most = frames_least;
        1: if (frames_most > few) frames_most = few;
        1: ;
      endcase
      ui_lost = $urandom_range(frames_most, frames_least) * GROUP_UI;
      counted.plan_valid_loss(settings, length - ui_lost);
      lost_ends.sample(ui_lost, settings.kind, status.is_clock_running_free,
                       ends_in_word);
      ends_lost++;
    end else begin
      int unsigned drained = phy.words_held_now() != 0 && drains_by_length() ?
                             phy.ui_held_most() : 0;
      if (!counted.plan_after_pattern(settings, status.is_clock_running_free,
                                       FARTHEST_BEHIND, drained,
                                       phy.words_held_now(), place)) begin
        ends_without_room++;
        return;
      end
      pattern_ends.sample(place, settings.kind, status.is_clock_running_free,
                          ends_in_word);
      ends_spoiled++;
    end
    counted.arm();
  endfunction

  function bit is_failure_due();
    bit has_none = starts_a_word_late && !status.is_clock_running_free ?
                   above_threshold_in_words == 0 : above_threshold_unexempted == 0;
    return ensures_failure && has_none && fronts_spoiled >= FRONTS_FREE;
  endfunction

  // Plans one of two failures. Either the start is three words late after a
  // constantly low Valid, which exceeds the limit together with the words that
  // the PHY holds. Or half of the pattern has noise without a false start in
  // the words that the PHY may hold
  local function void plan_sure_failure();
    int unsigned length = 32'(settings.burst_ui);
    fronts_ensured++;
    if (starts_a_word_late) begin
      int unsigned late_ui = WORDS_LATE_MOST * WORD_UI;
      counted.plan_valid_noise(settings, late_ui, late_ui, 0,
                               counted_errors::ValidNoiseEndAnywhere);
      return;
    end
    for (int unsigned i = 0; i < TRIES_MOST; i++) begin
      counted.plan_valid_noise(settings, length / 2 / GROUP_UI * GROUP_UI,
                               2 * GROUP_UI, PERCENT / 2,
                               counted_errors::ValidNoiseEndAnywhere);
      if (is_start_hidden() && !has_start_within(fits_in_phy_ui())) break;
    end
  endfunction

  local function bit has_start_within(int unsigned most_ui);
    for (int unsigned ui = 1; ui <= most_ui; ui++)
      if (counted.looks_like_start(ui)) return 1;
    return 0;
  endfunction

  // Errors end anywhere in the pattern, or in its last words, or after
  // about as many wrong UI as the threshold allows
  local function void spoil_front();
    int unsigned length = 32'(settings.burst_ui);
    int unsigned threshold = 32'(settings.error_threshold);
    int unsigned low_ui;
    int unsigned first_right;
    int unsigned wrong_percent;
    counted_errors::valid_noise_end_e start = counted_errors::ValidNoiseEndAnywhere;
    bit is_split = threshold > 0 && happens(SPLIT_PERCENT);
    bit plans_exempted_start = happens(EXCUSED_PERCENT) || starts_a_word_late ||
                        is_split;
    if (words_ahead_most != 0) begin
      counted.plan_pattern_ahead(settings, WORD_UI *
          $urandom_range(words_ahead_most, words_ahead_least));
      fronts_spoiled++;
      counted.arm();
      return;
    end
    if (is_failure_due()) begin
      plan_sure_failure();
      fronts_spoiled++;
      counted.arm();
      return;
    end
    if (!trains_valid && happens(LANES_PERCENT)) begin
      lane_set_t lanes = lanes_of(status.transmit_map) &
                         lanes_of(status.remote_receive_map);
      if ($urandom_range(1)) counted.overrun(settings, lanes);
      else counted.overlap(settings, lanes);
    end
    if (!trains_valid && happens(CLEAN_PERCENT))
      start = $urandom_range(1) ? counted_errors::ValidNoiseEndAtCorrectStart :
                                  counted_errors::ValidNoiseEndAtSingleErrorStart;
    for (int unsigned i = 0; i < TRIES_MOST; i++) begin
      draw_front(low_ui, first_right, wrong_percent);
      counted.plan_valid_noise(settings, first_right, low_ui, wrong_percent,
                               start);
      if (could_be_excused() == plans_exempted_start) break;
    end

    // Most of the excused patterns have one error too many after the start
    if (is_split)
      errors_planned_after_start += 32'(counted.plan_after_start(
          settings, $urandom_range(threshold, least_after_start())));
    else if (happens(plans_exempted_start ? PERCENT - BEHIND_PERCENT :
                                     BEHIND_PERCENT))
      errors_planned_after_start += 32'(counted.plan_after_start(
          settings, threshold + (plans_exempted_start ? 1 : $urandom_range(1))));
    noisy_fronts.sample(first_right, length,
                        counted.valid_errors_most(1) > threshold, settings.kind,
                        masked_lanes != 0, status.is_clock_running_free,
                        counted.drop_ui);
    fronts_spoiled++;
    counted.arm();
  endfunction

  // Fewest wrong UI after the start that exceed the threshold together with
  // those before it, assuming three wrong UI in each frame there
  local function int unsigned least_after_start();
    int unsigned threshold = 32'(settings.error_threshold);
    int unsigned before_start = counted.late_ui() * 3 / GROUP_UI;
    return threshold > before_start ? threshold - before_start : 1;
  endfunction

  local function void draw_front(output int unsigned low_ui,
                                 output int unsigned first_right,
                                 output int unsigned wrong_percent);
    int unsigned length = 32'(settings.burst_ui);
    int unsigned threshold = 32'(settings.error_threshold);
    wrong_percent = PERCENT / 2;
    randcase
      1: first_right = $urandom_range(length - WORD_UI, 1);
      1: first_right = length - $urandom_range(WORDS_AT_END * WORD_UI, WORD_UI);
      1: first_right = $urandom_range(4 * threshold + GROUP_UI, 1);
    endcase

    // Valid may stop and return with a whole frame, which looks like a start.
    // Otherwise Valid is static until then
    randcase
      1: low_ui = 0;
      1: low_ui = $urandom_range(2 * GROUP_UI, GROUP_UI);
      1: low_ui = $urandom_range(DROP_MOST, 2 * GROUP_UI);
    endcase
    if (happens(DEAD_PERCENT)) low_ui = length;

    // Number of errors exceeds the errors that the idle time after the
    // pattern would cause
    if (threshold >= COSTLY_THRESHOLD && happens(COSTLY_PERCENT)) begin
      low_ui = GROUP_UI;
      first_right = threshold * 7 / 4;
      wrong_percent = PERCENT * 9 / 10;
    end
    if (reaches_last_words && $urandom_range(1)) begin
      first_right = length - $urandom_range(WORDS_AT_END * WORD_UI, WORD_UI);
      low_ui = 2 * GROUP_UI;
    end
    if (skips_later_half && first_right > length / 2) first_right /= 2;
    if (low_ui != 0) first_right = (first_right / GROUP_UI + 1) * GROUP_UI;
    if (starts_a_word_late) draw_late_word(low_ui, first_right);
  endfunction

  // Valid is static before it, so that the start is unambiguous
  local function void draw_late_word(output int unsigned low_ui,
                                     output int unsigned first_right);
    low_ui = 2 * GROUP_UI;
    first_right = GROUP_UI *
                  $urandom_range(WORDS_LATE_MOST * WORD_UI / GROUP_UI,
                                 WORD_UI / GROUP_UI + 1);
  endfunction

  // Based on the plan, because the end of the test isn't known yet
  local function bit could_be_excused();
    if (!is_start_hidden()) return 0;
    for (int unsigned ui = 1; ui <= counted.late_ui(); ui++)
      if (counted.looks_like_start(ui) && !counted.has_consecutive_messages(ui) &&
          has_excuse_there(ui)) return 1;
    return 0;
  endfunction

  local function bit has_excuse_there(int unsigned start);
    realtime unit = unit_interval_of(status.rate);
    if (start / 2 <= 32'(settings.error_threshold)) return 1;
    if (transmitter.choices.runs_on_ns > 0)
      return start * unit <= LONGEST_REQUEST + TIME_FOR_REQUEST;
    return may_leave_words(start);
  endfunction

  // Clock stops with words in the PHY, and no complete idle word showed the
  // end of the pattern
  local function bit may_leave_words(int unsigned late_ui);
    int unsigned postamble_ui = GROUP_UI * transmitter.postamble_length();
    return words_in_phy != 0 && !status.is_clock_running_free &&
           postamble_ui < 2 * WORD_UI &&
           late_ui <= words_in_phy * WORD_UI + postamble_ui;
  endfunction

  // 1 if the design is allowed to miss the start
  function bit is_start_hidden();
    return settings != null && counted.has_leading_noise &&
           counted.is_first_burst_hidden(settings);
  endfunction

  // Uses the last position with an excuse, because it leaves the fewest errors
  // after it
  local function noisy_start_outcome_e find_excuse(bit tolerates_burst_groups,
                                     output int unsigned start);
    noisy_start_outcome_e kind = NoisyStartMustFail;
    start = 0;
    if (!is_start_hidden()) return NoisyStartMustFail;
    for (int unsigned ui = 1; ui <= counted.late_ui() + GROUP_UI; ui++) begin
      if (!counted.looks_like_start(ui) ||
          counted.has_consecutive_messages(ui) && !tolerates_burst_groups ||
          excuse_at(ui) == NoisyStartMustFail) continue;
      kind = excuse_at(ui);
      start = ui;
    end
    return kind;
  endfunction

  // Words before a start that look like a pattern also count, so with more of
  // them than a PHY holds the design can detect that the start is late. A
  // continuous clock has flushed all old words, so a single such word is
  // sufficient there, and other noise gives no information
  local function noisy_start_outcome_e excuse_at(int unsigned start);
    int unsigned held_ui = status.is_clock_running_free ? 0 :
                           words_in_phy * WORD_UI;
    int unsigned request_ui =
        $rtoi(TIME_FOR_REQUEST / unit_interval_of(status.rate));
    int unsigned noise_ui = counted.noise_ui < start ? counted.noise_ui : start;
    if (counted_errors::is_still_running) begin
      if (surplus_ui + request_ui < start) return NoisyStartMustFail;
      if (noise_ui <= held_ui) return NoisyStartCompleteFromLateStart;
      return status.is_clock_running_free && !counted.has_pattern_ahead(start) ?
             NoisyStartAfterDisturbedIdle : NoisyStartMustFail;
    end
    if (words_missing == 0 && cost_of(start) <= 32'(settings.error_threshold))
      return NoisyStartFewErrorsPossible;
    return ends_without_idle() && fits_in_phy(start) ? NoisyStartWordsHeldInPhy :
        NoisyStartMustFail;
  endfunction

  local function int unsigned cost_of(int unsigned start);
    return counted.valid_errors_missed(start) +
           counted.valid_errors_from(start);
  endfunction

  local function bit is_split_by_start();
    int unsigned threshold = 32'(settings.error_threshold);
    if (words_missing != 0 || counted_errors::is_still_running) return 0;
    for (int unsigned ui = 1; ui <= counted.late_ui(); ui++)
      if (counted.looks_like_start(ui) && !counted.has_consecutive_messages(ui) &&
          counted.valid_errors_missed(ui) <= threshold &&
          counted.valid_errors_from(ui) <= threshold &&
          cost_of(ui) > threshold) return 1;
    return 0;
  endfunction

  // Clock stopped before an idle word marked the end of the pattern
  local function bit ends_without_idle();
    return words_in_phy != 0 && !status.is_clock_running_free && !has_idle_word;
  endfunction

  // Design can't distinguish UI missed at the front from those still in the
  // PHY, but it can determine their total. The start may lie anywhere in its
  // word, so the total may exceed the words held by less than one word
  local function bit fits_in_phy(int unsigned start, int unsigned more = 0);
    return start + missing_in_phy < (words_in_phy + more + 1) * WORD_UI;
  endfunction

  local function bit has_a_word_too_many();
    for (int unsigned ui = 1; ui <= counted.late_ui(); ui++)
      if (counted.looks_like_start(ui) && !counted.has_consecutive_messages(ui) &&
          !fits_in_phy(ui) && fits_in_phy(ui, 1)) return 1;
    return 0;
  endfunction

  // Postamble longer than the PHY's capacity leaves no word inside
  function bit may_hold_words();
    return GROUP_UI * transmitter.postamble_length() <= words_in_phy * WORD_UI;
  endfunction

  function int unsigned held_back_ui();
    return excused_ui() + missing_in_phy;
  endfunction

  local function bit misses_too_many();
    if (!is_start_hidden() || is_end_lost || words_missing == 0 ||
        counted_errors::is_still_running) return 0;
    for (int unsigned ui = 1; ui <= counted.late_ui(); ui++)
      if (counted.looks_like_start(ui) && !counted.has_consecutive_messages(ui) &&
          ends_without_idle() && !fits_in_phy(ui) &&
          ui + words_missing * WORD_UI <=
              (words_in_phy + WORDS_LATE_MOST) * WORD_UI) return 1;
    return 0;
  endfunction

  function noisy_start_outcome_e noisy_start_outcome();
    int unsigned start;
    return find_excuse(0, start);
  endfunction

  // Number of UI before a late start that the design is allowed to miss
  function int unsigned excused_ui();
    int unsigned start;
    void'(find_excuse(0, start));
    return start;
  endfunction

  // One error has to count like any other. So one test has it within the
  // threshold together with others, and the next test has one too many. Two
  // errors have an excuse in the first burst and use separate tests
  local function void spoil_each_start(int unsigned turn);
    int unsigned threshold = 32'(settings.error_threshold);
    bit is_too_much = turn % 2 == 0;
    int unsigned burst = turn <= 2 ? 0 :
                         $urandom_range(32'(settings.iterations) - 1, 1);
    int unsigned place = $urandom_range(burst == 0 ? GROUP_UI :
                                                     GROUP_UI - 1);
    bit is_before_start = burst == 0 && status.is_clock_running_free &&
                   $urandom_range(1);
    int unsigned others = is_too_much ? threshold : threshold - 1;
    counted_errors::guesses_first_burst = fault == "first_burst_guessed";
    counted_errors::keeps_wrong_start = 0;
    counted_errors::tolerates_start = 0;
    if (is_before_start) begin
      place = GROUP_UI + 1;
      if (is_too_much) others++;
    end
    counted.plan_single_start(settings, burst, place, others);
    lone_starts.sample(place, burst == 0, is_too_much,
                       status.is_clock_running_free);
    starts_spoiled++;
    counted.arm();
  endfunction

  // In the first half of the bursts, so that enough bursts follow to show
  // whether those are misaligned as well. Two errors in the first frame may
  // look like idle time, and only the first burst has an excuse for that
  local function void spoil_start();
    int unsigned burst = $urandom_range(32'(settings.iterations) / 2 - 1);
    bit is_alone = !spoils_first_words && $urandom_range(1);
    bit [4:0] wrong = spoils_first_words || is_alone ?
                      1 : 5'($urandom_range(31, 1));
    counted_errors::keeps_wrong_start = fault == "start_kept";
    counted_errors::tolerates_start = fault == "valid_burst_forgiven";
    if (spoils_first_words || !$onehot(wrong)) burst = 0;
    counted.plan_valid_start(settings, burst, wrong, spoils_first_words);
    starts_spoiled++;
    counted.arm();
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("counted_errors_summary", $sformatf(
        {"%0d patterns had some, %0d of them for tests of the design, and %0d ",
         "had them on masked Lanes alone"},
        patterns_spoiled, local_patterns_spoiled, masked_patterns), UVM_LOW)
    `uvm_info("valid_errors_summary", $sformatf(
        "%0d below the threshold, %0d at it and %0d above", valid_below,
        valid_equal, valid_above), UVM_LOW)
    if (masked_patterns != 0)
      `uvm_info("masked_lane_errors", $sformatf("%0d of %0d in aggregate mode",
          masked_in_aggregate, masked_patterns), UVM_LOW)
  endfunction
endclass

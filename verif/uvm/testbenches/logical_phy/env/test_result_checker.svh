// Design's results for the remote's patterns have to match the errors that
// the channel injected
class test_result_checker extends uvm_subscriber #(sideband_packet);
  remote_link_status status;
  channel_faults wires;
  remote_choices choices;
  phy_model_config phy;
  message_spoiler spoiler;

  test_error_planner tests;

  // Lanes that the local software excluded from the comparison
  lane_set_t masked_lanes;

  int unsigned results_checked;

  // Tests of Valid that may fail or pass because of a known limit of the
  // design, and the number of them whose result differs from the wires
  int unsigned ambiguous_results_seen;
  int unsigned failed_within;
  int unsigned passed_above;

  // One wrong UI among these of the first burst can move its start
  localparam int unsigned UNCLEAR_START_UI = 5;

  // Tests that lost their end with a PHY that drops the samples after the last
  // high UI, and the number of them that passed. No rule checks them
  int unsigned not_checked;
  int unsigned passed_unchecked;

  // Tests with a random or static Valid before the pattern, by the allowed
  // results of those with too many errors. A test may fail within the
  // threshold. Above the threshold no test may pass, except where the errors
  // before a late start are decisive in one of the three kinds that the planner
  // distinguishes
  int unsigned tests_with_noisy_start;

  // With a correct first frame all the usual rules apply
  int unsigned clear_starts;
  int unsigned noisy_starts_failed_within_threshold;
  int unsigned noisy_starts_above_threshold[test_error_planner::noisy_start_outcome_e];
  int unsigned noisy_starts_passed[test_error_planner::noisy_start_outcome_e];
  int unsigned longest_noise[test_error_planner::noisy_start_outcome_e];

  // Of the three kinds, the tests that also have too many errors after the
  // start
  int unsigned above_threshold_after_start_count;

  // Of the tests of data among them, how many had a Lane with too many wrong
  // UI, and how many had the right Lanes reported good, bad, or some of each
  int unsigned noise_lanes_above_threshold;
  int unsigned lanes_reported_good;
  int unsigned lanes_reported_failed;
  int unsigned lanes_reported_mixed;

  // Tests whose result the remote requested before the count was complete. The
  // design counts the missing words and fails the test if more are missing than
  // its PHY may hold. The design has some time to process the request, and with
  // fewer missing words both results are allowed
  int unsigned early_judged;
  int unsigned early_left_open;
  int unsigned early_errors_exceeded;
  int unsigned early_sums_above_threshold;

  // Tests with a correct start and words still in the PHY after an idle one
  int unsigned ends_lost;

  // Tests that began with a stale start in the PHY's words. Some failed
  // although the wires were good, and some had to fail and were reported with
  // more errors than they had
  int unsigned stale_starts_judged;
  int unsigned failed_by_stale_start;
  int unsigned errors_added_by_stale_start;

  // Failures of this kind that reduced the rate of the link
  int unsigned rates_lost;

  int unsigned excused_by_words;
  local int unsigned most_held_back;

  // Passed tests by the number of pattern words that were still in the PHY
  int unsigned passed_with_words[int unsigned];

  // Known deviation, only in the first test of REVERSALMB, which determines
  // the Lane order. Samples of an undriven Valid before the pattern may hide
  // its start, so the design may miss this many IDs. After that its words may
  // also be aligned late by whole groups, and the last UI of the pattern don't
  // fill a word
  localparam int unsigned IDS_UNCOUNTED_MOST = 8;
  localparam int unsigned LAST_UI_UNCOUNTED = WORD_UI - GROUP_UI;

  localparam int unsigned DETECTED_BIT = 0;
  localparam int unsigned CLOCK_P_BIT = 0;
  localparam int unsigned CLOCK_N_BIT = 1;
  localparam int unsigned TRACK_BIT = 2;
  localparam int unsigned ALL_PASS_BIT = 4;
  localparam int unsigned VALID_PASS_BIT = 5;

  covergroup held_words with function sample(
      int unsigned words, bit allows_errors, bit passes, pattern_kind_e kind);
    option.per_instance = 1;
    option.comment = "Words of the pattern that the local PHY keeps at its end";
    count: coverpoint words {
      bins numbers[] = {[0:phy_model_config::WORDS_KEPT_MOST]};
    }
    threshold: coverpoint allows_errors;
    result: coverpoint passes;
    pattern: coverpoint kind {
      bins kinds[] = {PatternKindLfsr, PatternKindLaneId, PatternKindValid};
    }
    both: cross count, threshold, result;
    of_kinds: cross count, pattern;
  endgroup

  `uvm_component_utils(test_result_checker)

  function new(string name, uvm_component parent);
    super.new(name, parent);
    held_words = new();
  endfunction

  // Result in transmission when the training was interrupted still belongs to
  // that training, while the remote has already cleared its width
  virtual function void write(sideband_packet t);
    remote_link_status newest = status;
    if (t.direction != SidebandDirectionToRemote || spoiler.disturbs_training) return;
    if (status.state inside {StateTrainError, StateReset, StateSbInit} &&
        status.broken != null) status = status.broken;
    judge(t);
    status = newest;
  endfunction

  local function void judge(sideband_packet t);
    case (t.message)
      SidebandMsgTxInitDToCResultsResp, SidebandMsgRxInitDToCResultsResp: judge_test(t);
      SidebandMsgMbInitRepairClkResultResp: judge_clock_lanes(t);
      SidebandMsgMbInitRepairValResultResp:
        expect_bit(t, DETECTED_BIT, !is_valid_spoiled() && is_valid_found());
      SidebandMsgMbInitReversalMbResultResp: begin
        expect_no_more_lanes(t);
        if (status.is_reversed == wires.is_reversed) expect_lanes(t);
        else expect_no_lanes(t);
      end
      default: ;
    endcase
  endfunction

  local function void judge_clock_lanes(sideband_packet t);
    lane_levels_s spoiled = wires.spoiled_at(status.rate);
    expect_bit(t, CLOCK_P_BIT, !spoiled.clock_p && is_found(CLOCK_P_BIT));
    expect_bit(t, CLOCK_N_BIT, !spoiled.clock_n && is_found(CLOCK_N_BIT));
    expect_bit(t, TRACK_BIT, !spoiled.track && is_found(TRACK_BIT));
  endfunction

  local function bit is_found(int unsigned lane);
    return phy.clock_script == null || phy.clock_script.is_detected(lane);
  endfunction

  local function bit is_valid_found();
    return phy.valid_script == null || phy.valid_script.is_detected();
  endfunction

  local function void judge_test(sideband_packet t);
    if (tests.missing_ui != 0) begin
      judge_early(t);
      return;
    end
    if (phy.ends_at_last_high && wires.counted.is_end_lost &&
        !status.is_clock_running_free) begin
      not_checked++;
      passed_unchecked += 32'(t.message_info[VALID_PASS_BIT]);
      return;
    end
    note_held_words(t);
    if (tests.is_after_stale_start && !tests.is_start_hidden()) begin
      judge_after_stale_start(t);
      return;
    end
    if (!tests.is_start_hidden() && tests.is_end_lost) begin
      judge_lost_end(t);
      return;
    end
    if (tests.is_start_hidden()) begin
      judge_noisy_start(t);
      return;
    end
    clear_starts += 32'(wires.counted.has_leading_noise);
    if (is_valid_ambiguous() || is_first_start_unclear()) begin
      ambiguous_results_seen++;
      failed_within += 32'(valid_passes() && !t.message_info[VALID_PASS_BIT]);
      passed_above += 32'(!valid_passes() && t.message_info[VALID_PASS_BIT]);
    end else expect_bit(t, VALID_PASS_BIT, valid_passes());
    expect_no_more_lanes(t);
    if (!wires.counted.is_through())
      `uvm_error("errors_as_planned", wires.counted.convert2string())

    // Contract of this design. The table names bit 4 and the Lanes for any
    // test, and the spec doesn't define them for a test that compares only
    // Valid. This design reports only Valid in both
    if (trains_valid()) begin
      expect_bit(t, ALL_PASS_BIT, is_valid_ambiguous() || is_first_start_unclear() ?
                                  t.message_info[VALID_PASS_BIT] :
                                  valid_passes());
      return;
    end
    expect_lanes(t, lanes_above_threshold());
    expect_bit(t, ALL_PASS_BIT, passing_lanes() == lanes_in_use() &&
                                valid_passes() && !is_above_threshold_together());
  endfunction

  // Start is correct, but the end is still in the PHY and the last received
  // word was idle, so no Lane passes. A rule of this design fails the test in
  // that case, and the wires have to confirm the case
  local function void judge_lost_end(sideband_packet t);
    ends_lost++;
    if (valid_passes())
      `uvm_error("errors_as_planned", {
          "the testbench is wrong, the end was lost after an idle word with few ",
          "wrong UI", last_reported_test()})
    expect_no_more_lanes(t);
    expect_bit(t, VALID_PASS_BIT, 0);
    expect_bit(t, ALL_PASS_BIT, 0);
    if (!trains_valid()) expect_lanes(t, ~masked_lanes);
  endfunction

  // Lane that is reported good has to be good, and a reported failure is
  // allowed. With the stale start the pattern is misaligned on each Lane, so
  // either all of them fail for this reason or none does. This ends with the
  // next test, because the words of this pattern precede that test
  local function void judge_after_stale_start(sideband_packet t);
    lane_set_t compared = lanes_in_use() & ~masked_lanes;
    lane_set_t good = t.data[DATA_LANES-1:0] & compared;
    bit may_pass = valid_passes() && !tests.is_end_lost;
    lane_set_t wanted = tests.is_end_lost ? '0 : passing_lanes() & compared;
    bit is_right;
    bit is_good;
    expect_no_more_lanes(t);
    expect_one_verdict(t);
    if (!may_pass) expect_bit(t, VALID_PASS_BIT, 0);
    if (!trains_valid() && good != wanted && good != 0)
      `uvm_error("result_matches_lanes", $sformatf(
          "in %s expected good Lanes %04h or none, actual %s%s",
          status.state.name(), wanted, t.convert2string(), last_reported_test()))
    is_good = may_pass && (trains_valid() || wanted == compared) &&
              !is_above_threshold_together();
    if (!is_good) expect_bit(t, ALL_PASS_BIT, 0);
    is_right = t.message_info[VALID_PASS_BIT] == may_pass &&
               (trains_valid() || good == wanted);

    // Lane ID may be aligned after the stale start, and the idle time that
    // is taken as its end can then exceed the threshold of the aggregate result
    // alone
    if (is_good && is_right && tests.settings.kind != PatternKindLaneId)
      expect_bit(t, ALL_PASS_BIT, 1);
    stale_starts_judged++;
    failed_by_stale_start += 32'(!is_right && is_good);
    errors_added_by_stale_start += 32'(!is_right && !is_good);
    rates_lost +=
        32'(!is_right && is_good && status.state == StateMbTrainLinkSpeed);
    if (!is_right)
      `uvm_info("stale_start", {"failed after a start in the words of the ",
                "test before, ", t.convert2string(), last_reported_test()}, UVM_LOW)
  endfunction

  local function void note_held_words(sideband_packet t);
    bit passes = t.message_info[ALL_PASS_BIT] && t.message_info[VALID_PASS_BIT];
    if (tests.settings == null) return;
    held_words.sample(tests.words_missing, tests.settings.error_threshold != 0,
                      passes, tests.settings.kind);
    if (passes) passed_with_words[tests.words_missing]++;
  endfunction

  // No other result is correct for an incomplete pattern
  local function void judge_early(sideband_packet t);
    realtime missing_time;
    if (choices.early_request_ns == 0)
      `uvm_error("remote_request_early", $sformatf(
          "the testbench is wrong, %0d UI were missing at the remote's request",
          tests.missing_ui))
    missing_time =
        tests.missing_ui * unit_interval_of(status.rate) -
        test_error_planner::TIME_FOR_REQUEST;
    if (missing_time <=
        tests.words_in_phy * WORD_UI * unit_interval_of(status.rate)) begin
      early_left_open++;
      judge_open(t);
      return;
    end
    early_judged++;
    expect_bit(t, VALID_PASS_BIT, 0);
    expect_bit(t, ALL_PASS_BIT, 0);
    if (!trains_valid()) expect_lanes(t, ~masked_lanes);
  endfunction

  // Regardless of the missing part, too many errors before it and before the
  // words that the PHY may hold fail a test
  local function void judge_open(sideband_packet t);
    int unsigned open_ui = tests.missing_ui + tests.words_in_phy * WORD_UI;
    int unsigned length = 32'(tests.settings.burst_ui);
    int unsigned threshold = 32'(tests.settings.error_threshold);
    int unsigned judged_ui = length > open_ui ? length - open_ui : 0;
    lane_set_t wrong_lanes = wires.counted.failed_lanes_before(judged_ui, threshold) &
                     lanes_in_use() & ~masked_lanes;
    expect_no_more_lanes(t);
    if (!trains_valid() && (t.data[DATA_LANES-1:0] & wrong_lanes) != 0)
      `uvm_error("result_matches_lanes", $sformatf(
          "in %s expected Lanes %04h as bad, actual %s%s",
          status.state.name(), wrong_lanes, t.convert2string(), last_reported_test()))
    expect_one_verdict(t);
    early_errors_exceeded += 32'(counted_errors::is_above_threshold_without_end);
    if (tests.settings.is_aggregate && !trains_valid() &&
        wires.counted.wrong_ui(lanes_in_use() & ~masked_lanes,
            .counts_valid(1),
            .valid_from(tests.is_start_hidden() ? judged_ui : 0),
            .end_at(judged_ui)) > threshold) begin
      early_sums_above_threshold++;
      expect_bit(t, ALL_PASS_BIT, 0);
    end
    if (tests.is_start_hidden() ||
        wires.counted.valid_errors_before(judged_ui) <= threshold) return;
    expect_bit(t, VALID_PASS_BIT, 0);
    expect_bit(t, ALL_PASS_BIT, 0);
  endfunction

  // Errors of Valid before a late start are excluded from the count of
  // Valid and from the aggregate where the design is allowed to miss them. A
  // reported failure is never wrong
  local function void judge_noisy_start(sideband_packet t);
    test_error_planner::noisy_start_outcome_e kind = tests.noisy_start_outcome();
    int unsigned start = tests.excused_ui();
    bit may_pass = !is_valid_spoiled() &&
                   wires.counted.valid_errors_from(start) <=
                   32'(tests.settings.error_threshold);
    expect_no_more_lanes(t);
    if (!wires.counted.is_through())
      `uvm_error("errors_as_planned", wires.counted.convert2string())
    tests_with_noisy_start++;
    expect_one_verdict(t);
    if (!trains_valid()) judge_lanes_with_noise(t, start);
    if (valid_passes()) begin
      noisy_starts_failed_within_threshold += 32'(!t.message_info[VALID_PASS_BIT]);
      return;
    end
    noisy_starts_above_threshold[kind]++;
    if (longest_noise[kind] < wires.counted.noise_ui)
      longest_noise[kind] = wires.counted.noise_ui;
    noisy_starts_passed[kind] += 32'(t.message_info[VALID_PASS_BIT]);
    above_threshold_after_start_count +=
        32'(kind != test_error_planner::NoisyStartMustFail && !may_pass);
    if (may_pass && t.message_info[VALID_PASS_BIT]) begin
      if (kind == test_error_planner::NoisyStartWordsHeldInPhy) note_excused_by_words();
      return;
    end
    expect_bit(t, VALID_PASS_BIT, 0);
    expect_bit(t, ALL_PASS_BIT, 0);
  endfunction

  // Limit of the design that the proof of the pattern reader exempts as well
  local function void note_excused_by_words();
    excused_by_words++;
    if (tests.held_back_ui() > most_held_back)
      most_held_back = tests.held_back_ui();
    if (!tests.may_hold_words())
      `uvm_error("exempted_by_words_in_phy", $sformatf(
          "expected no word left in the PHY after a clock of this length, %s%s",
          "actual a test excused by some", last_reported_test()))
  endfunction

  // Bit 4 is 1 only if Valid and each Lane passed. In that case it is always 1,
  // unless the test uses the aggregate
  local function void expect_one_verdict(sideband_packet t);
    lane_set_t compared = lanes_in_use() & ~masked_lanes;
    bit all_good = t.message_info[VALID_PASS_BIT] &&
        (trains_valid() || (~t.data[DATA_LANES-1:0] & compared) == 0);
    if (!all_good || !tests.settings.is_aggregate || trains_valid())
      expect_bit(t, ALL_PASS_BIT, all_good);
  endfunction

  // With a missed start a Lane may be reported bad, but never good with too
  // many wrong UI on it
  local function void judge_lanes_with_noise(sideband_packet t, int unsigned start);
    lane_set_t compared = lanes_in_use() & ~masked_lanes;
    lane_set_t good = t.data[DATA_LANES-1:0] & compared;
    lane_set_t wanted = passing_lanes() & compared;
    judging_log::note(get_name());
    results_checked++;
    if ((good & ~wanted) != 0)
      `uvm_error("result_matches_lanes", $sformatf(
          "in %s expected good Lanes of %04h alone, actual %s%s",
          status.state.name(), wanted, t.convert2string(), last_reported_test()))
    if (wanted != compared || is_above_threshold_together(start))
      expect_bit(t, ALL_PASS_BIT, 0);
    noise_lanes_above_threshold += 32'(wanted != compared);
    if (wanted == '0) return;
    if (good == wanted) lanes_reported_good++;
    else if (good == '0) lanes_reported_failed++;
    else lanes_reported_mixed++;
  endfunction

  function bit trains_valid();
    return status.state inside {StateMbTrainValVref, StateMbTrainValTrainCenter,
                                StateMbTrainValTrainVref};
  endfunction

  // Valid has the same threshold as a Lane of data
  function bit valid_passes();
    return !is_valid_spoiled() &&
           (tests.settings == null || wires.counted.valid_errors() <=
                                      32'(tests.settings.error_threshold));
  endfunction

  // If wrong UI hide the start of a burst, the design may count other UI
  local function bit is_valid_ambiguous();
    int unsigned threshold;
    if (tests.settings == null || is_valid_spoiled()) return 0;
    threshold = 32'(tests.settings.error_threshold);
    return wires.counted.valid_errors() <= threshold &&
           wires.counted.valid_errors_most() > threshold;
  endfunction

  // With one frame per word a wrong UI at the start of the first burst can
  // move the start that the design finds. Such a test may fail within its
  // threshold, but never pass above it
  local function bit is_first_start_unclear();
    return WORD_UI == GROUP_UI && trains_valid() && valid_passes() &&
           wires.counted.valid_errors_before(UNCLEAR_START_UI) != 0;
  endfunction

  // Lanes that have to pass with the current pattern on the wires
  function lane_set_t passing_lanes();
    return lanes_in_use() & ~spoiled_lanes() & ~lanes_above_threshold();
  endfunction

  // In aggregate mode each Lane may be within the threshold while the sum of
  // their errors exceeds it. "Any Lane within the module" is interpreted as
  // including Valid, and the result is that of all Lanes and not only of the
  // data Lanes
  local function bit is_above_threshold_together(int unsigned start = 0);
    return tests.settings.is_aggregate &&
           wires.counted.wrong_ui(lanes_in_use() & ~masked_lanes,
                                  .counts_valid(1), .valid_from(start)) >
               32'(tests.settings.error_threshold);
  endfunction

  local function lane_set_t lanes_above_threshold();
    return wires.counted.failed_lanes(32'(tests.settings.error_threshold)) &
           ~masked_lanes;
  endfunction

  // Design's Receiver is narrower than the remote's Transmitter while only
  // the design reported failing Lanes, and the remainder of its report isn't
  // relevant during that time
  function lane_set_t lanes_in_use();
    return lanes_of(status.transmit_map) & lanes_of(status.remote_receive_map);
  endfunction

  // Lane that software masks isn't compared, regardless of its state. All
  // tests of the Lanes, including those in MBINIT, are per-Lane comparisons
  local function lane_set_t spoiled_lanes();
    return lanes_that_fail() & ~masked_lanes;
  endfunction

  // Pattern that is one iteration too short isn't detected
  local function lane_set_t lanes_that_fail();
    lane_levels_s spoiled = wires.spoiled_at(status.rate);
    if (has_id_script())
      return choices.id_script.failing_lanes() | spoiled.data;
    if (choices.is_undetectable(status.state))
      return choices.spoiled_lanes | spoiled.data;
    return spoiled.clock_p || spoiled.clock_n ? '1 :
           spoiled.data;
  endfunction

  local function bit has_id_script();
    return choices.id_script != null &&
           choices.detection_state == status.state;
  endfunction

  local function lane_set_t ambiguous_lanes();
    if (!has_id_script() || status.state != StateMbInitReversalMb ||
        status.is_reversed || phy.front == null || !phy.front.has_high_valid)
      return '0;
    return choices.id_script.ambiguous_lanes(IDS_UNCOUNTED_MOST,
                                             LAST_UI_UNCOUNTED);
  endfunction

  local function bit is_valid_spoiled();
    lane_levels_s spoiled = wires.spoiled_at(status.rate);
    return spoiled.valid || spoiled.clock_p || spoiled.clock_n;
  endfunction

  local function void expect_bit(sideband_packet t, int unsigned place,
                                 bit wanted);
    judging_log::note(get_name());
    results_checked++;
    if (t.message_info[place] != wanted)
      `uvm_error("result_matches_lanes", $sformatf(
          "in %s expected bit %0d as %0d, actual %s%s", status.state.name(),
          place, wanted, t.convert2string(), last_reported_test()))
  endfunction

  local function void expect_lanes(sideband_packet t,
                                   lane_set_t failed_lanes = '0);
    lane_set_t reported = t.data[DATA_LANES-1:0] & lanes_in_use();
    lane_set_t wanted = lanes_in_use() & ~spoiled_lanes() & ~failed_lanes;
    lane_set_t missed = wanted & ~reported & ambiguous_lanes();
    judging_log::note(get_name());
    results_checked++;
    if (missed != 0)
      `uvm_info("lane_ids_missed", $sformatf(
          "Lanes %04h after %0d UI of %s", missed, phy.front.ui,
          phy.front.noise.name()), UVM_LOW)
    if ((reported | missed) != wanted)
      `uvm_error("result_matches_lanes", $sformatf(
          "in %s expected good Lanes %04h, actual %s%s", status.state.name(),
          wanted, t.convert2string(), last_reported_test()))
  endfunction

  // Field has 64 bits, and those of Lanes that the module doesn't have are
  // 0. Lane that a degrade disabled isn't one of these
  local function void expect_no_more_lanes(sideband_packet t);
    if ((t.data >> status.module_lanes()) != 0)
      `uvm_error("no_lanes_outside_module", $sformatf(
          "expected %0d Lanes at most, actual %s", status.module_lanes(),
          t.convert2string()))
  endfunction

  // No Lane receives the ID of the Lane at the other end
  local function void expect_no_lanes(sideband_packet t);
    judging_log::note(get_name());
    results_checked++;
    if ((t.data[DATA_LANES-1:0] & lanes_in_use()) != 0)
      `uvm_error("result_matches_lanes", $sformatf(
          "expected no good Lane in the wrong order, actual %s",
          t.convert2string()))
  endfunction

  local function string last_reported_test();
    if (tests.settings == null) return "";
    return {" after ", tests.settings.convert2string(), " where ",
            wires.counted.convert2string(), !wires.counted.has_leading_noise ? "" :
            $sformatf(" with %0d UI of noise and %0d low ones in front",
                      wires.counted.noise_ui, wires.counted.drop_ui)};
  endfunction

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("test_results_summary", $sformatf(
        "%0d checked, excused are two wrong UI at the first start",
        results_checked), UVM_LOW)
    if (noisy_starts_above_threshold[test_error_planner::NoisyStartWordsHeldInPhy] != 0)
      `uvm_info("exempted_by_words_in_phy", $sformatf(
          {"%0d of %0d tests passed by the words that the PHY may hold, with ",
           "%0d UI missing at most"}, excused_by_words,
          noisy_starts_above_threshold[test_error_planner::NoisyStartWordsHeldInPhy],
              most_held_back), UVM_LOW)
    if (ambiguous_results_seen != 0)
      `uvm_info("ambiguous_results", $sformatf(
          {"%0d, of them %0d failed within the threshold and %0d passed ",
           "above it"}, ambiguous_results_seen, failed_within, passed_above),
          UVM_LOW)
  endfunction
endclass

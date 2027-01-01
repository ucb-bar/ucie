// Valid is random or constant at the start of a pattern without bursts and
// correct from some UI on, in some tests only in the last words. A test with
// more wrong UI than the threshold allows has to fail, because each UI of the
// pattern counts
class noisy_start_test extends every_rate_test;
  localparam int unsigned THRESHOLD_MOST = 64;
  localparam int unsigned TESTS = 6;

  `uvm_component_utils(noisy_start_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Seed selects whether software masks the data Lanes, whether errors are
  // allowed, and whether the clock runs long enough to empty any PHY, so that 8
  // consecutive seeds cover all combinations
  protected virtual function void adjust_config();
    int unsigned all_out_ui;
    int unsigned seed = $get_initial_random_seed();
    super.adjust_config();
    all_out_ui = cfg.phy.ui_held_most() + WORD_UI;
    cfg.masked_lanes = seed[0] ? '1 : '0;
    cfg.remote.error_threshold =
        16'(seed[1] ? $urandom_range(THRESHOLD_MOST, 1) : 0);
    cfg.remote.extra_postamble_groups = seed[2] ? all_out_ui / GROUP_UI : 0;
    cfg.remote.fewest_tests = TESTS;
    cfg.remote.most_tests = TESTS;
    cfg.spoiled_tests_percent = PERCENT;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    env.test_errors.spoils_fronts = 1;
    env.test_errors.ensures_failure = has_to_judge_noise();
    super.run_stimulus();
  endtask

  // Good test that fails in LINKSPEED reduces the rate by exactly one step
  protected virtual function void check_link();
    expected_rate = data_rate_e'(32'(expected_rate) -
                                 env.test_results.rates_lost);
    super.check_link();
  endfunction

  virtual function void check_phase(uvm_phase phase);
    test_error_planner::noisy_start_outcome_e kind;
    string counts;
    super.check_phase(phase);
    kind = kind.first();
    repeat (kind.num()) begin
      counts = {counts, $sformatf(
          ", %s %0d of %0d with up to %0d UI of noise", kind.name(),
          env.test_results.noisy_starts_passed[kind],
          env.test_results.noisy_starts_above_threshold[kind],
          env.test_results.longest_noise[kind])};
      kind = kind.next();
    end
    `uvm_info("starts_with_noise", $sformatf(
        {"%0d with a right first frame and %0d other tests, %0d failed ",
         "within a threshold of %0d, above it passed%s, %0d words in ",
         "the PHY and %0d more groups of clock"},
        env.test_results.clear_starts, env.test_results.tests_with_noisy_start,
        env.test_results.noisy_starts_failed_within_threshold,
        cfg.remote.error_threshold, counts, env.test_errors.words_in_phy,
        cfg.remote.extra_postamble_groups), UVM_LOW)
    `uvm_info("errors_after_start", $sformatf(
        "wrong UI planned there in %0d tests, too many in %0d excused ones",
        env.test_errors.errors_planned_after_start,
            env.test_results.above_threshold_after_start_count),
        UVM_LOW)
    `uvm_info("concurrent_requests", $sformatf(
        "%0d tests that only the second idle group ahead tells of",
        env.test_errors.above_threshold_in_burst_group),
        UVM_LOW)
    `uvm_info("errors_in_every_word", $sformatf(
        "%0d tests that only the words missing in all tell of",
        env.test_errors.above_threshold_in_words), UVM_LOW)
    `uvm_info("failing_test_ensured", $sformatf(
        "%0d fronts planned to have to fail, as none had to until then",
        env.test_errors.fronts_ensured), UVM_LOW)
    `uvm_info("lost_end_messages", $sformatf(
        {"words left in the PHY after an idle one in %0d tests with a right ",
         "start"}, env.test_results.ends_lost), UVM_LOW)
    `uvm_info("stale_starts", $sformatf(
        {"%0d patterns with a late start in their last words, %0d tests with ",
         "one in the words ahead, %0d good ones of them failed, %0d bad ones ",
         "were reported worse, %0d rates lost"},
        env.test_errors.late_near_end, env.test_results.stale_starts_judged,
        env.test_results.failed_by_stale_start,
        env.test_results.errors_added_by_stale_start, env.test_results.rates_lost),
        UVM_LOW)
    `uvm_info("lanes_with_noise", $sformatf(
        {"right ones reported good in %0d tests, bad in %0d and some of each in ",
         "%0d, one has too many wrong UI in %0d"},
        env.test_results.lanes_reported_good, env.test_results.lanes_reported_failed,
        env.test_results.lanes_reported_mixed,
        env.test_results.noise_lanes_above_threshold), UVM_LOW)
    if (has_to_judge_noise() &&
        env.test_results.noisy_starts_above_threshold[test_error_planner::NoisyStartMustFail] == 0)
      `uvm_error("start_errors_injected",
                 "expected a test with too many wrong UI, actual none")
  endfunction

  protected virtual function bit has_to_judge_noise();
    return 1;
  endfunction
endclass

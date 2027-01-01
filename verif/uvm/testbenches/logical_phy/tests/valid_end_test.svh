// Valid is high for one UI after the last burst of a test, in the postamble or
// while the clock continues. The test has ended by then, so this must not
// change its result for any pattern
class valid_end_test extends every_rate_test;
  localparam int unsigned WORDS_MOST = 16;
  localparam int unsigned BURSTS_LEAST = 2;
  localparam int unsigned BURSTS_MOST = 12;
  localparam int unsigned IDLE_MOST = 40;
  localparam int unsigned THRESHOLD_MOST = 8;
  localparam int unsigned TESTS = 6;

  // First group of seeds is followed by one of equal size with the longest
  // burst twice and a clock that runs long enough to deliver the last word in
  // any case, so that each position in the postamble is covered. An odd idle
  // time ends within a group
  localparam int unsigned SEEDS_FOR_ALL = 4;
  localparam int unsigned UNEVEN_IDLE = 17;
  localparam int unsigned EXTRA_FOR_ALL = 3;
  localparam int unsigned VALID_TESTS = 6;

  // With this length every state can find its Lane IDs in a burst
  localparam int unsigned LANE_ID_WORDS = 8;

  local bit has_all_places;

  `uvm_component_utils(valid_end_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Seed selects the pattern, the clock and whether errors are allowed. A
  // design that counts the UI after the end fails only a test without a margin
  protected virtual function void adjust_config();
    int unsigned seed = $get_initial_random_seed();
    bit has_lane_ids = seed % 2 == 1;
    pattern_settings settings = pattern_settings::continuous(
        has_lane_ids ? PatternKindLaneId : PatternKindLfsr);
    super.adjust_config();
    has_all_places = seed / SEEDS_FOR_ALL % 2 == 1;
    settings.is_burst_mode = 1;
    settings.burst_ui = 16'(WORD_UI *
        (has_all_places ? WORDS_MOST :
         $urandom_range(WORDS_MOST, has_lane_ids ? LANE_ID_WORDS : 1)));
    settings.idle_ui =
        16'(has_all_places ? UNEVEN_IDLE : $urandom_range(IDLE_MOST));
    settings.iterations = 16'(has_all_places ? BURSTS_LEAST :
        $urandom_range(BURSTS_MOST, BURSTS_LEAST));
    cfg.requests_running_clock = seed / 2 % 2 == 1;
    cfg.remote.extra_postamble_groups =
        $urandom_range(remote_choices::EXTRA_POSTAMBLE_MOST,
                       has_all_places ? EXTRA_FOR_ALL : 0);
    cfg.remote.debug_settings = settings;
    cfg.remote.sends_valid_in_bursts = 1;
    cfg.remote.error_threshold =
        16'(^seed ? 0 : $urandom_range(THRESHOLD_MOST, 1));
    cfg.remote.fewest_tests = TESTS;
    cfg.remote.most_tests = TESTS;
    cfg.spoiled_tests_percent = PERCENT;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    env.test_errors.spoils_ends = 1;
    env.test_errors.has_ends_in_turn = has_all_places;

    // Run has six or seven tests of Valid
    env.test_errors.first_end = $get_initial_random_seed() /
                                (2 * SEEDS_FOR_ALL) * VALID_TESTS;
    super.run_stimulus();
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (env.test_errors.ends_spoiled == 0)
      `uvm_error("end_errors_injected",
                 "expected Valid high after a test, actual none")
  endfunction
endclass

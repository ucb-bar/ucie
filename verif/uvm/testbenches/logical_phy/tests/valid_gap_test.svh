// Bursts of Valid without a gap or with any idle time between them, and one
// error at the end of a burst or in the idle time. No burst may be lost, so the
// wires alone determine the result
class valid_gap_test extends every_rate_test;
  localparam int unsigned IDLE_COUNTS[] = '{0, 1, 2, 3, 4, 7, 8, 16, 24,
                                              40};
  localparam int unsigned WORDS_LEAST = 2;
  localparam int unsigned WORDS_MOST = 8;
  localparam int unsigned BURSTS_LEAST = 14;
  localparam int unsigned BURSTS_MOST = 20;
  localparam int unsigned THRESHOLD_MOST = 8;
  localparam int unsigned TESTS = 6;

  `uvm_component_utils(valid_gap_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Seed selects the idle time, whether an error is allowed and the clock,
  // and 40 consecutive seeds cover all combinations
  protected virtual function void adjust_config();
    int unsigned seed = $get_initial_random_seed();
    int unsigned round = seed / IDLE_COUNTS.size();
    pattern_settings settings = pattern_settings::continuous(PatternKindLfsr);
    super.adjust_config();
    settings.is_burst_mode = 1;
    settings.burst_ui =
        16'($urandom_range(WORDS_MOST, WORDS_LEAST) * WORD_UI);
    settings.idle_ui = 16'(IDLE_COUNTS[seed % IDLE_COUNTS.size()]);
    settings.iterations = 16'($urandom_range(BURSTS_MOST, BURSTS_LEAST));
    cfg.requests_running_clock = round / 2 % 2 == 1;
    cfg.remote.debug_settings = settings;
    cfg.remote.sends_valid_in_bursts = 1;
    cfg.remote.error_threshold =
        round % 2 == 0 ? 0 : 16'($urandom_range(THRESHOLD_MOST, 1));
    cfg.remote.fewest_tests = TESTS;
    cfg.remote.most_tests = TESTS;
    cfg.spoiled_tests_percent = PERCENT;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    env.test_errors.spoils_gaps = 1;
    super.run_stimulus();
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (env.test_errors.gaps_spoiled == 0)
      `uvm_error("idle_errors_injected", "expected wrong UI at a gap, actual none")
  endfunction
endclass

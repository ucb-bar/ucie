// Valid starts late as in noisy_start_test, and the pattern is still running
// when the remote requests its result. Either the request precedes the end of
// the count, which violates the spec and always fails, or it follows the count
// and requires the correct result
class noisy_early_test extends noisy_start_test;
  // Sufficient for the words that any PHY holds and for the request itself
  localparam int unsigned EARLY_NS_LEAST = 160;
  localparam int unsigned EARLY_NS_MOST = 400;
  localparam int unsigned RUNS_ON_NS_LEAST = 120;
  localparam int unsigned RUNS_ON_NS_MOST = 600;

  `uvm_component_utils(noisy_early_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Long patterns at a low rate, so that a request fits into them. The seed
  // selects this case instead of the postamble, which isn't relevant here
  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.maximum_rate = $urandom_range(1) ? DataRate8Gt : DataRate4Gt;
    cfg.remote.extra_postamble_groups = 0;
    cfg.remote.debug_settings =
        pattern_settings::type_id::create("debug_settings");
    cfg.remote.debug_settings.draw_length(PatternKindLfsr, 1, $urandom_range(1));
    cfg.remote.debug_valid_ui = pattern_settings::UI_MOST;
    if (sends_early_request())
      cfg.remote.early_request_ns = $urandom_range(EARLY_NS_MOST, EARLY_NS_LEAST);
    else
      cfg.remote.runs_on_ns = $urandom_range(RUNS_ON_NS_MOST, RUNS_ON_NS_LEAST);
    cfg.remote.request_delay.set_range(0, 0);

    // Tests without errors also have to fail or pass in these cases
    cfg.spoiled_tests_percent = PERCENT / 2;
    cfg.post_randomize();
  endfunction

  protected virtual function bit sends_early_request();
    int unsigned seed = $get_initial_random_seed();
    return seed[2];
  endfunction

  virtual task run_stimulus();
    env.test_errors.skips_later_half = 1;
    super.run_stimulus();
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    `uvm_info("remote_request_early", $sformatf(
        {"%0d results before the end of the count, of them %0d checked and ",
         "%0d open, %0d of those with a sum over the threshold, %0d after ",
         "it with the pattern still running"},
        env.test_errors.requested_early, env.test_results.early_judged,
        env.test_results.early_left_open, env.test_results.early_sums_above_threshold,
        env.test_errors.requested_after_pattern),
        UVM_LOW)
    if (sends_early_request() ? env.test_results.early_judged == 0 :
        env.test_errors.requested_early != 0 ||
        env.test_errors.requested_after_pattern == 0)
      `uvm_error("remote_request_early",
                 "expected requests while the pattern runs, actual none")
  endfunction

  protected virtual function bit has_to_judge_noise();
    return !sends_early_request();
  endfunction
endclass

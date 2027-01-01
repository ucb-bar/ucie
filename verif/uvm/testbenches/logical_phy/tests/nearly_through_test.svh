// The remote requests its result shortly before the end of its pattern, which
// violates the spec. The missing UI are so few that they may be in the PHY or
// on the wire when the request arrives, and the test may end either way. With
// too many errors in the received part it has to fail regardless
class nearly_through_test extends every_rate_test;
  localparam int unsigned EARLY_NS_LEAST = 10;
  localparam int unsigned EARLY_NS_MOST = 90;
  localparam int unsigned THRESHOLD_MOST = 3;
  localparam int unsigned TESTS = 12;

  `uvm_component_utils(nearly_through_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Long patterns at a low rate, so that a request fits into them. The seed
  // selects how the errors count, because the aggregate has a separate rule
  protected virtual function void adjust_config();
    int unsigned seed = $get_initial_random_seed();
    super.adjust_config();
    cfg.maximum_rate = seed[1] ? DataRate8Gt : DataRate4Gt;
    cfg.remote.debug_settings =
        pattern_settings::type_id::create("debug_settings");
    cfg.remote.debug_settings.draw_length(PatternKindLfsr, 1, $urandom_range(1));
    cfg.remote.debug_valid_ui = pattern_settings::UI_MOST;
    cfg.remote.early_request_ns = $urandom_range(EARLY_NS_MOST, EARLY_NS_LEAST);
    cfg.remote.request_delay.set_range(0, 0);
    cfg.remote.aggregate_percent = seed[0] ? PERCENT : 0;
    cfg.remote.error_threshold = 16'($urandom_range(THRESHOLD_MOST));
    cfg.remote.fewest_tests = TESTS;
    cfg.remote.most_tests = TESTS;
    cfg.spoiled_tests_percent = PERCENT;
    cfg.post_randomize();
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    `uvm_info("training_nearly_complete", $sformatf(
        {"%0d results slightly early, %0d checked as too early, %0d open, of ",
         "those %0d with too many wrong UI by then, %0d by their sum"},
        env.test_errors.requested_early, env.test_results.early_judged,
        env.test_results.early_left_open, env.test_results.early_errors_exceeded,
        env.test_results.early_sums_above_threshold), UVM_LOW)
    if (env.test_results.early_left_open == 0 ||
        env.test_results.early_errors_exceeded == 0)
      `uvm_error("training_nearly_complete", {
          "expected requests with a few UI missing and too many wrong ones, ",
          "actual none"})
  endfunction
endclass

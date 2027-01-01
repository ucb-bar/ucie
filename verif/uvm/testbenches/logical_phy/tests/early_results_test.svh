// The remote requests its result once the count of its pattern is complete, and
// the pattern without bursts continues. Alternatively its clock stops inside
// the last word after exactly the required postamble. Each UI is correct, so
// each test has to pass although the threshold is 0
class early_results_test extends every_rate_test;

  // Request takes 80 ns on the wire
  localparam int unsigned RUNS_ON_NS_LEAST = 120;
  localparam int unsigned RUNS_ON_NS_MOST = 600;
  localparam int unsigned TESTS = 6;

  `uvm_component_utils(early_results_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Seed selects one of the two cases, the rate and the pattern, so that 8
  // consecutive seeds cover all of them. The long patterns are still in
  // progress at 32 GT/s when the request arrives
  protected virtual function void adjust_config();
    int unsigned seed = $get_initial_random_seed();
    pattern_kind_e kind = seed[2] ? PatternKindLaneId : PatternKindLfsr;
    bit runs_on = seed[0];
    super.adjust_config();
    cfg.maximum_rate = seed[1] ? DataRate32Gt : DataRate4Gt;
    cfg.remote.maximum_rate = DataRate32Gt;
    cfg.remote.debug_settings =
        pattern_settings::type_id::create("debug_settings");
    cfg.remote.debug_settings.draw_length(kind, runs_on || $urandom_range(1),
                                          $urandom_range(1));
    cfg.remote.debug_valid_ui = pattern_settings::draw_valid_length(
        runs_on || $urandom_range(1), $urandom_range(1));
    if (runs_on)
      cfg.remote.runs_on_ns =
          $urandom_range(RUNS_ON_NS_MOST, RUNS_ON_NS_LEAST);
    else begin
      cfg.remote.extra_postamble_groups = 0;
      cfg.phy.words_wanted = 0;
    end
    cfg.remote.request_delay.set_range(0, 0);
    cfg.remote.error_threshold = 0;
    cfg.remote.fewest_tests = TESTS;
    cfg.remote.most_tests = TESTS;
    cfg.spoiled_tests_percent = 0;
    cfg.post_randomize();
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (cfg.remote.runs_on_ns == 0) begin
      int unsigned cut = env.phy.receiver.words_cut_short;
      `uvm_info("clock_stops_early", $sformatf(
          "%0d words weren't full as the clock stopped", cut), UVM_LOW)

      // At serRatio 8 the clock can only stop between two words
      if (cut == 0 && GROUPS_PER_WORD > 1 && !cfg.requests_running_clock)
        `uvm_error("clock_stops_early",
                   "expected a clock that stops within a word, actual none")
      return;
    end
    `uvm_info("pattern_continues_after_count", $sformatf(
        "%0d results requested during the pattern, for %0d ns at %s",
        env.test_errors.requested_after_pattern, cfg.remote.runs_on_ns,
        cfg.maximum_rate.name()), UVM_LOW)
    if (env.test_errors.requested_after_pattern == 0 ||
        env.test_errors.requested_early != 0)
      `uvm_error("pattern_continues_after_count", $sformatf(
          "expected requests after the count, actual %0d and %0d before it",
          env.test_errors.requested_after_pattern, env.test_errors.requested_early))
  endfunction
endclass

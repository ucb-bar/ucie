// Local PHY still holds words of a pattern when the remote's clock stops,
// up to the number that the controller supports. No errors are allowed and none
// occur, so each test has to pass
class words_held_test extends every_rate_test;
  localparam int unsigned TESTS = 6;

  // For the longer of the two postambles and each possible end of a pattern
  localparam int unsigned PUSHED_OUT_MOST =
      (QUARTER_RATE_POSTAMBLE + WORD_UI - 1) / WORD_UI;

  `uvm_component_utils(words_held_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Seed selects the number of words, and six consecutive seeds cover all
  // values. The remote stops its clock as early as the spec allows
  protected virtual function void adjust_config();
    int unsigned seed = $get_initial_random_seed();
    super.adjust_config();
    cfg.phy.words_wanted = seed % (cfg.phy.words_held_most + 1);
    cfg.remote.extra_postamble_groups = 0;
    cfg.remote.error_threshold = 0;
    cfg.remote.fewest_tests = TESTS;
    cfg.remote.most_tests = TESTS;
    cfg.spoiled_tests_percent = 0;
    cfg.post_randomize();
  endfunction

  virtual function void check_phase(uvm_phase phase);
    int unsigned kept = cfg.phy.words_held;
    string counts;
    super.check_phase(phase);
    foreach (env.test_results.passed_with_words[words])
      counts = {counts, $sformatf(", %0d with %0d",
                                  env.test_results.passed_with_words[words],
                                  words)};
    `uvm_info("words_held_in_phy", $sformatf(
        "a PHY that keeps up to %0d words, tests passed%s", kept, counts),
        UVM_LOW)

    // Postamble fills the word in which the pattern ends, and each word
    // that it fills releases one from the PHY. A longer one after a pattern
    // that ends at a word boundary starts one more word, which releases another
    // one. Each run has tests without that. The case in which all of them
    // remain in the PHY is a bin of held_words
    if (!cfg.requests_running_clock && kept > PUSHED_OUT_MOST &&
        env.test_errors.words_missing_most + PUSHED_OUT_MOST < kept)
      `uvm_error("words_held_in_phy", $sformatf(
          "expected a test with %0d words in the PHY, actual %0d at most",
          kept - PUSHED_OUT_MOST, env.test_errors.words_missing_most))
  endfunction
endclass

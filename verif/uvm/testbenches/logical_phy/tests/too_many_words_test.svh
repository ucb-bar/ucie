// Late start combined with words that the PHY still holds when the remote's
// clock stops. Each number of missing words is allowed separately, but not both
// together. The design can't detect where the UI are missing, but it can count
// them, so each such test has to fail
class too_many_words_test extends noisy_start_test;
  localparam int unsigned FEW_ERRORS = 8;

  `uvm_component_utils(too_many_words_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // With all data Lanes masked only the result of Valid remains, and no other
  // rule detects a false pass
  protected virtual function void adjust_config();
    int unsigned seed = $get_initial_random_seed();
    super.adjust_config();

    // Postamble of a quarter rate clock may push out all words of a short
    // word size
    if (WORD_UI < QUARTER_RATE_POSTAMBLE) cfg.requests_quarter_rate = 0;
    cfg.masked_lanes = '1;
    cfg.remote.error_threshold = 16'(seed[1] ? $urandom_range(FEW_ERRORS) : 0);
    cfg.remote.extra_postamble_groups = 0;
    cfg.phy.words_wanted = cfg.phy.words_held_most;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    env.test_errors.starts_a_word_late = 1;
    super.run_stimulus();
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (!cfg.requests_running_clock && env.test_errors.above_threshold_in_words == 0)
      `uvm_error("errors_in_every_word",
                 "expected a test with too many words missing, actual none")
  endfunction
endclass

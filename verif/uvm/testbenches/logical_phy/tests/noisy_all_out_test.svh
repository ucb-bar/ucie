// Late starts in the last words of a pattern, with no word left in the PHY
// after any of them. Either the PHY withholds no word, or the remote's clock
// runs long enough. A test therefore never receives the start of the previous
// one
class noisy_all_out_test extends noisy_start_test;
  `uvm_component_utils(noisy_all_out_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Seed selects one of the two cases, and the Lanes and the threshold as
  // in noisy_start_test
  protected virtual function void adjust_config();

    // One word more than the PHY may withhold
    int unsigned all_out_ui;
    int unsigned seed = $get_initial_random_seed();
    super.adjust_config();
    all_out_ui = cfg.phy.ui_held_most() + WORD_UI;
    cfg.remote.extra_postamble_groups = seed[2] ? all_out_ui / GROUP_UI : 0;
    cfg.phy.words_wanted = seed[2] ? cfg.phy.words_held_most : 0;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    env.test_errors.reaches_last_words = 1;
    super.run_stimulus();
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (env.test_errors.late_near_end == 0 || env.test_errors.stale_starts != 0)
      `uvm_error("all_lanes_failed", $sformatf(
          {"expected late starts in the last words and none of them inside ",
           "the PHY later, actual %0d and %0d"},
          env.test_errors.late_near_end, env.test_errors.stale_starts))
  endfunction
endclass

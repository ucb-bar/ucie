// Counts tests that pass although their last frame was lost. A PHY that takes
// the last high UI of Valid as the end of a burst may drop the last word, and
// the controller can't detect this. Such tests are counted here and not checked
class early_phy_end_test extends pattern_end_test;
  `uvm_component_utils(early_phy_end_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.phy.end_low_ui = phy_model_config::END_LOW_UI;
    cfg.phy.ends_at_last_high = 1;
    cfg.requests_running_clock = 0;
    cfg.remote.error_threshold = 0;
    cfg.remote.extra_postamble_groups = 0;

    // This kind of PHY withholds no words
    cfg.post_randomize();
  endfunction

  protected virtual function bit drops_ends();
    return 1;
  endfunction

  virtual task run_stimulus();
    env.test_errors.drops_last_frames = 1;
    super.run_stimulus();
  endtask

  virtual function void report_phase(uvm_phase phase);
    super.report_phase(phase);
    `uvm_info("message_not_checked", $sformatf(
        "%0d tests without their last frame, %0d of them passed",
        env.test_results.not_checked, env.test_results.passed_unchecked),
        UVM_LOW)
  endfunction
endclass

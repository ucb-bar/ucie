// Tests that count all Lanes as one, with errors on Valid as well. A UI counts
// once, even if several Lanes are wrong in it. A test may therefore exceed the
// threshold only because of Valid, or stay within it only because some UI have
// both kinds of errors
class aggregate_valid_test extends every_rate_test;
  localparam int unsigned THRESHOLD_MOST = 64;
  localparam int unsigned TESTS = 6;

  `uvm_component_utils(aggregate_valid_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.remote.aggregate_percent = PERCENT;
    cfg.remote.error_threshold = 16'($urandom_range(THRESHOLD_MOST, 2));
    cfg.remote.fewest_tests = TESTS;
    cfg.remote.most_tests = TESTS;
    cfg.spoiled_tests_percent = PERCENT;
    cfg.post_randomize();
  endfunction

  virtual task run_stimulus();
    env.test_errors.mixes_valid = 1;
    super.run_stimulus();
  endtask

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    `uvm_info("valid_errors_in_total", $sformatf(
        "%0d tests with both, %0d over by Valid and %0d within by shared UI",
        env.test_errors.valid_mixed, env.test_errors.above_threshold_with_valid,
        env.test_errors.within_with_valid), UVM_LOW)
    if (env.test_errors.above_threshold_with_valid == 0 ||
        env.test_errors.within_with_valid == 0)
      `uvm_error("valid_errors_in_total", "expected tests of both kinds, actual none")
  endfunction
endclass

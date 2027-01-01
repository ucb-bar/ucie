// The remote requests tests whose errors are counted per Lane or for all Lanes
// together. Some Lanes are dead, and the others have few errors
class comparison_mode_test extends degrade_test;
  localparam int unsigned TESTS = 3;
  localparam int unsigned THRESHOLD_MOST = 64;
  localparam int unsigned LONG_TIMEOUT = 200000;

  // In the remaining tests all Lanes are good
  localparam int unsigned SPOILED_PERCENT = 80;

  // In one of this many seeds the Lanes fail from the lowest rate on, so the
  // first test, which searches for failed Lanes, already detects them
  localparam int unsigned SEEDS_FOR_EARLY = 4;

  `uvm_component_utils(comparison_mode_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.state_timeout = LONG_TIMEOUT;
    cfg.spoiled_tests_percent = SPOILED_PERCENT;
    cfg.remote.aggregate_percent = PERCENT / 2;
    cfg.remote.aggregate_detection_percent = PERCENT / 2;
    cfg.remote.sweep_percent = PERCENT / 2;
    cfg.remote.error_threshold = 16'($urandom_range(THRESHOLD_MOST));
    cfg.remote.fewest_tests = TESTS;
    cfg.remote.most_tests = TESTS;
    cfg.post_randomize();
  endfunction

  protected virtual function void choose_failing_lanes();
    super.choose_failing_lanes();
    if ($get_initial_random_seed() % SEEDS_FOR_EARLY != 0) return;
    local_failing_lanes = '0;
    remote_failing = draw_lanes_in_one_half();
    env.from_remote.faults.fails_from = DataRate4Gt;
  endfunction
endclass

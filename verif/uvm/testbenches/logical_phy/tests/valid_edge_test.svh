// Single errors on Valid next to the edges of its frames, in the tests of
// Valid. No PHY takes them as the end of a burst, because the clock indicates
// that, so only the number of errors may determine the result
class valid_edge_test extends every_rate_test;
  localparam int unsigned TESTS = 8;

  `uvm_component_utils(valid_edge_test)

  covergroup edges with function sample(bit is_last);
    option.per_instance = 1;
    option.comment = "wrong UI of Valid at an edge of a frame's high half";
    struck: coverpoint is_last {
      bins first_high_ui = {0};
      bins last_high_ui = {1};
    }
  endgroup

  function new(string name, uvm_component parent);
    super.new(name, parent);
    edges = new();
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();

    // Errors in the last frame count even if the clock stops
    if ($get_initial_random_seed() % 2 == 1)
      cfg.remote.extra_postamble_groups =
          $urandom_range(remote_choices::EXTRA_POSTAMBLE_MOST, 1);
    cfg.spoiled_tests_percent = PERCENT;
    cfg.remote.fewest_tests = TESTS;
    cfg.remote.most_tests = TESTS;
    cfg.remote.error_threshold = $urandom_range(20, 1);
    cfg.post_randomize();
  endfunction

  virtual function void check_phase(uvm_phase phase);
    int unsigned planned[2] = env.from_remote.faults.counted.edges_planned;
    super.check_phase(phase);
    foreach (planned[i]) if (planned[i] != 0) edges.sample(i[0]);
    if (planned[0] + planned[1] == 0 ||
        env.from_remote.faults.counted.plans_abandoned != 0)
      `uvm_error("edge_errors_injected",
                 "expected a wrong UI at an edge of a frame, actual none")
    if (env.test_errors.valid_equal + env.test_errors.valid_above == 0)
      `uvm_error("valid_at_threshold", $sformatf(
          "expected tests at the threshold or above, actual %0d below",
          env.test_errors.valid_below))
  endfunction
endclass

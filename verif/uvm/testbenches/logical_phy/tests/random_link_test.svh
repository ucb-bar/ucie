// Remote randomizes each choice that the spec leaves open, with random
// delays. The checks are those of width_test
class random_link_test extends width_test;
  // Several sweeps of many steps at the lowest rate fit into a state
  localparam int unsigned LONG_TIMEOUT = 200000;

  `uvm_component_utils(random_link_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    draw_termination();
    draw_threshold();
    cfg.state_timeout = LONG_TIMEOUT;
    cfg.is_x8 = happens(X8_PERCENT);
    cfg.remote.is_x8 = happens(X8_PERCENT);
    cfg.remote.vary_times();

    // Separate test covers an early release of Valid
    cfg.remote.holds_valid_after_pattern = 1;
    cfg.post_randomize();
  endfunction
endclass

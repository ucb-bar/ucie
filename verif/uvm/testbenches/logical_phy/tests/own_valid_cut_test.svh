// Software of the local die tunes the link and also tests Valid, with a count
// that cuts a frame. The hardware never tests Valid without the other Lanes
class own_valid_cut_test extends cut_count_test;
  localparam int unsigned LONG_TIMEOUT = 400000;

  `uvm_component_utils(own_valid_cut_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Frame of the LFSR pattern is as long as one of Valid, so that the count
  // cuts both
  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.test_setup.draw_cut(PatternKindLfsr, cut);
    cfg.state_timeout = LONG_TIMEOUT;
    cfg.post_randomize();
  endfunction

  protected virtual function int unsigned side_in_use(int unsigned seed);
    return ONLY_WE;
  endfunction

  protected virtual function bit tests_local_valid();
    return 1;
  endfunction

  virtual task run_stimulus();
    env.software.jobs_least = 1;
    env.software.keeps_phase = 1;
    env.software.is_running = 1;
    control_vif.software_tunes = 1;
    super.run_stimulus();
  endtask
endclass

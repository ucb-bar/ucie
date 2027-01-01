// Remote's scrambler continues between two bursts, which is the other
// interpretation of the spec. The test shows the design's behavior with such a
// remote. Neither result is an error, so the results are only reported
class idle_scrambler_test extends burst_mode_test;
  `uvm_component_utils(idle_scrambler_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void adjust_config();
    super.adjust_config();
    cfg.test_setup.kind = PatternKindLfsr;
    if (cfg.remote.debug_settings == null)
      cfg.remote.debug_settings =
          pattern_settings::type_id::create("debug_settings");
    cfg.remote.debug_settings.copy(cfg.test_setup);
    cfg.remote.scrambles_idle = 1;
    cfg.may_fail_trainings = 1;
  endfunction

  virtual task run_stimulus();
    testbench_clock_vif.apply_reset();
    start_training();
    fork
      begin
        fork
          bring_up_link();
          wait (env.remote.status.state inside {StateTrainError, StateLinkInit});
        join_any
        disable fork;
      end
    join
    `uvm_info("idle_scrambler", $sformatf("the first training ended in %s",
              env.remote.status.state.name()), UVM_LOW)
  endtask
endclass

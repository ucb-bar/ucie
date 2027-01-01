// The remote answers no register request, and software uses any threshold
class register_dead_remote_test extends register_base_test;
  `uvm_component_utils(register_dead_remote_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Sequence itself controls when the remote answers
  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_dead_remote_sequence stimulus =
        register_dead_remote_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.timeout_cycles = timeout_cycles;
    stimulus.threshold = env.m_adapter_register_agent.driver.access_threshold;
    return stimulus;
  endfunction
endclass

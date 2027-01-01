// Request of an access that software has started is lost with the link, or
// its answer arrives just before the end. Software has to read the result of
// its own access each time, and the trigger must never stay set
class register_lost_request_test extends register_base_test;
  `uvm_component_utils(register_lost_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // No other agent may use up the credits or take the link down
  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    env.m_adapter_register_agent.driver.access_threshold = '1;
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.transition_delay.set_range(0, 0);
    cfg.m_remote_agent_cfg.silent_percent = 0;
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_lost_request_sequence stimulus =
        register_lost_request_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    if (!uvm_config_db #(virtual rdi_if)::get(env, "", "vif",
                                              stimulus.rdi_vif))
      `uvm_fatal("no_vif", "no RDI for the stimulus")
    return stimulus;
  endfunction
endclass

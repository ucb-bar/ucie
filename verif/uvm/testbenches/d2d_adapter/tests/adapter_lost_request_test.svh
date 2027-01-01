// Request of the mailbox is lost with the link before it has left or just as
// it leaves. The states change without a delay, so that the two are close
class adapter_lost_request_test extends adapter_base_test;
  `uvm_component_utils(adapter_lost_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // No other agent may use up the credits or take the link down
  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  // Timeouts of the accesses that the link ends would otherwise add up and end
  // a later link
  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    env.m_adapter_register_agent.driver.access_threshold = '1;
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.transition_delay.set_range(0, 0);
    cfg.m_remote_agent_cfg.silent_percent = 0;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_lost_request_sequence stimulus =
        adapter_lost_request_sequence::type_id::create("stimulus");
    stimulus.timeout_cycles = timeout_cycles;
    stimulus.shows_scenes = 1;
    stimulus.clock_reset_vif = clock_reset_vif;
    if (!uvm_config_db #(virtual rdi_if)::get(env, "", "vif",
                                              stimulus.rdi_vif))
      `uvm_fatal("no_vif", "no RDI for the stimulus")
    return stimulus;
  endfunction
endclass

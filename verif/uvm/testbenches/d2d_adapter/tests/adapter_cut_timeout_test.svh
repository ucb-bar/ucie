// Time of an access ends just as the link goes down. That isn't a lost
// access, so nothing may be logged and no LinkError may follow, even if
// software permits no timeout
class adapter_cut_timeout_test extends adapter_base_test;
  localparam int unsigned NEVER_ANSWERS = 100;

  `uvm_component_utils(adapter_cut_timeout_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  protected virtual function int unsigned choose_timeout(
      int unsigned by_default);
    return by_default;
  endfunction

  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    env.m_adapter_register_agent.driver.access_threshold = 1;
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.transition_delay.set_range(0, 0);
    cfg.m_remote_agent_cfg.silent_percent = NEVER_ANSWERS;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_cut_timeout_sequence stimulus =
        adapter_cut_timeout_sequence::type_id::create("stimulus");
    stimulus.timeout_cycles = timeout_cycles;
    stimulus.clock_reset_vif = clock_reset_vif;
    if (!uvm_config_db #(virtual rdi_if)::get(env, "", "vif",
                                              stimulus.rdi_vif))
      `uvm_fatal("no_vif", "no RDI for the stimulus")
    return stimulus;
  endfunction
endclass

// Software resets the link while a register request waits for a credit
class register_held_access_test extends register_base_test;
  `uvm_component_utils(register_held_access_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.withholds_wake = $urandom_range(1);
  endfunction

  // More consecutive timeouts than the test creates would end the link
  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    env.m_adapter_register_agent.driver.access_threshold = '1;
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_held_access_sequence stimulus =
        register_held_access_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.timeout_cycles = timeout_cycles;
    return stimulus;
  endfunction
endclass

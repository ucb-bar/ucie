// Remote accesses have a timeout of 1 to 8 clocks, and the remote answers
// within it or slightly later
class adapter_short_timeout_test extends adapter_base_test;
  localparam int unsigned LATEST_ANSWER = 10;

  `uvm_component_utils(adapter_short_timeout_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  // Many consecutive timeouts are permitted here
  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    env.m_adapter_register_agent.driver.access_threshold = '1;
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_remote_agent_cfg.response_delay.set_range(0, LATEST_ANSWER);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_short_timeout_sequence stimulus =
        adapter_short_timeout_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.settings = env.m_adapter_register_agent.driver;
    stimulus.cfg = cfg;
    stimulus.timeout_cycles = timeout_cycles;
    return stimulus;
  endfunction
endclass

// Software resets the link while its request waits in the queue of the Adapter
// for the wake of the PHY, and the time of the access ends during that wait
class register_canceled_request_test extends register_base_test;
  `uvm_component_utils(register_canceled_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // No other agent may use up the credits or take the link down
  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  // Each round takes the whole time of an access
  protected virtual function int unsigned slow_percent();
    return 0;
  endfunction

  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    env.m_adapter_register_agent.driver.access_threshold = '1;
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_canceled_request_sequence stimulus =
        register_canceled_request_sequence::type_id::create("stimulus");
    stimulus.timeout_cycles = timeout_cycles;
    return stimulus;
  endfunction
endclass

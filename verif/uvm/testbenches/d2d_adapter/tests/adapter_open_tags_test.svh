// The remote answers few requests or answers late, until every tag is in use
class adapter_open_tags_test extends adapter_base_test;
  `uvm_component_utils(adapter_open_tags_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // No other agent may use up the credits or take the link down
  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  // More consecutive timeouts than the test creates would end the link
  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    env.m_adapter_register_agent.driver.access_threshold = '1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_open_tags_sequence stimulus =
        adapter_open_tags_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.timeout_cycles = timeout_cycles;
    return stimulus;
  endfunction
endclass

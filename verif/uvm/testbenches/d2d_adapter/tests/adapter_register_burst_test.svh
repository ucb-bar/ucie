// Bursts of register reads in which refused reads leave before the others are
// answered
class adapter_register_burst_test extends adapter_base_test;
  `uvm_component_utils(adapter_register_burst_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // They couldn't be answered in time, which would be an error of the testbench
  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_register_burst_sequence stimulus =
        adapter_register_burst_sequence::type_id::create("stimulus");
    if (env.m_register_target_agent == null)
      `uvm_fatal("no_target", "the registers of this design can't be held")
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.registers = env.m_register_target_agent.driver;
    return stimulus;
  endfunction
endclass

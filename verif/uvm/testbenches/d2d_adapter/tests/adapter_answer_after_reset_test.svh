// Software sends another request right after a reset of the link, before the
// remote has answered the last one
class adapter_answer_after_reset_test extends adapter_base_test;
  `uvm_component_utils(adapter_answer_after_reset_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  // Access ended by the reset may count as a timeout
  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    env.m_adapter_register_agent.driver.access_threshold = '1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_answer_after_reset_sequence stimulus =
        adapter_answer_after_reset_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.cfg = cfg;
    stimulus.timeout_cycles = timeout_cycles;
    return stimulus;
  endfunction
endclass

// Requests find no credit until their access has timed out, and the Adapter has
// to withdraw them
class register_withdrawn_request_test extends register_base_test;
  `uvm_component_utils(register_withdrawn_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  // Many consecutive timeouts must neither take long nor end the link
  protected virtual function int unsigned slow_percent();
    return 0;
  endfunction

  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    env.m_adapter_register_agent.driver.access_threshold = '1;
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_withdrawn_request_sequence stimulus =
        register_withdrawn_request_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    situation_log::expect_one("request_withdrawn");
    repeat (env.mailbox_judge.withdrawn)
      situation_log::note("request_withdrawn");
  endfunction
endclass

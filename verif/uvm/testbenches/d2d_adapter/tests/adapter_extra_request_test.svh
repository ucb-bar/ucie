// Remote sends more register requests than it has credits as the link
// starts
class adapter_extra_request_test extends adapter_base_test;
  `uvm_component_utils(adapter_extra_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    expected_error_catcher extra_errors =
        expected_error_catcher::type_id::create("extra_errors");
    super.build_phase(phase);

    // Registers are held for longer than an answer may take
    extra_errors.tolerated_ids = '{"sideband_link_register_credit_available",
                                   "register_access_training_access_answered"};
    uvm_report_cb::add(null, extra_errors);
  endfunction

  // They couldn't be answered in time, which would be an error of the testbench
  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_extra_request_sequence stimulus =
        adapter_extra_request_sequence::type_id::create("stimulus");
    if (env.m_register_target_agent == null)
      `uvm_fatal("no_target", "the registers of this design can't be held")
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.registers = env.m_register_target_agent.driver;
    return stimulus;
  endfunction
endclass

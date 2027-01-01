// Remote sends Stalls for requests that aren't open, which must not extend
// a wait
class adapter_foreign_stall_test extends adapter_timeout_test;
  // Remote breaks a rule here, which its own monitor reports
  local remote_fault_catcher remote_fault;

  `uvm_component_utils(adapter_foreign_stall_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    remote_fault = remote_fault_catcher::type_id::create("remote_fault");
    remote_fault.expected_id = "sideband_link_response_has_request";
    uvm_report_cb::add(null, remote_fault);
  endfunction

  // Those would take the credits that the test withholds
  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_foreign_stall_sequence stimulus =
        adapter_foreign_stall_sequence::type_id::create("stimulus");
    stimulus.timeout = cfg.exchange_timeout;
    stimulus.clock_period = cfg.clock_period;
    return stimulus;
  endfunction
endclass

// Remote sends answers in time that don't fit their request. The spec
// doesn't define this case, so the access has to continue until its time ends
class adapter_broken_answer_test extends adapter_open_tags_test;
  // Remote breaks a rule here, which its own monitor reports
  local remote_fault_catcher remote_fault;

  localparam string REMOTE_FAULT = "sideband_link_completion_echoes_request";

  `uvm_component_utils(adapter_broken_answer_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    remote_fault = remote_fault_catcher::type_id::create("remote_fault");
    remote_fault.expected_id = REMOTE_FAULT;
    remote_fault.tolerated_ids = '{"sideband_link_completion_fits_request"};
    uvm_report_cb::add(null, remote_fault);
    cfg.remote_breaks_answers = 1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_broken_answer_sequence stimulus =
        adapter_broken_answer_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.timeout_cycles = timeout_cycles;
    return stimulus;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (!remote_fault.caught.is_on())
      `uvm_error("not_caught", {"expected ", REMOTE_FAULT, ", actual none"})
  endfunction
endclass

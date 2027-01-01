// Completions arrive without a request, with the tag of a request that is just
// being sent
class adapter_unasked_answer_test extends adapter_base_test;
  // Remote breaks a rule here, which its own monitor reports
  local remote_fault_catcher remote_fault;

  localparam string REMOTE_FAULT = "sideband_link_completion_has_request";

  `uvm_component_utils(adapter_unasked_answer_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    remote_fault = remote_fault_catcher::type_id::create("remote_fault");
    remote_fault.expected_id = REMOTE_FAULT;

    // Completion right behind the request counts as its answer, but its
    // header doesn't match the request exactly
    remote_fault.tolerated_ids = '{"sideband_link_completion_fits_request",
                                   "sideband_link_completion_echoes_request"};
    uvm_report_cb::add(null, remote_fault);
    cfg.remote_breaks_answers = 1;
  endfunction

  // Some runs have no gap between two packets of the remote
  protected virtual function void configure();
    super.configure();
    if ($urandom_range(1)) cfg.m_rdi_agent_cfg.gap_delay.set_range(0, 0);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_unasked_answer_sequence stimulus =
        adapter_unasked_answer_sequence::type_id::create("stimulus");
    stimulus.clock_period = cfg.clock_period;
    stimulus.shows_scenes = 1;
    return stimulus;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (!remote_fault.caught.is_on())
      `uvm_error("not_caught", {"expected ", REMOTE_FAULT, ", actual none"})
  endfunction
endclass

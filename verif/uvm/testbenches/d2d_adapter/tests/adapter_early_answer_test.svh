// Remote sends a completion with the tag of a request that is just being
// sent, while every other tag is in use
class adapter_early_answer_test extends adapter_open_tags_test;
  // Remote breaks a rule here, which its own monitor reports
  local remote_fault_catcher remote_fault;

  localparam string REMOTE_FAULT = "sideband_link_completion_has_request";

  `uvm_component_utils(adapter_early_answer_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  virtual function void build_phase(uvm_phase phase);
    super.build_phase(phase);
    remote_fault = remote_fault_catcher::type_id::create("remote_fault");
    remote_fault.expected_id = REMOTE_FAULT;

    // Completion that begins after the request counts as its answer, although
    // it was built without the request
    remote_fault.tolerated_ids = '{"sideband_link_completion_fits_request",
                                   "sideband_link_completion_echoes_request"};
    uvm_report_cb::add(null, remote_fault);
    cfg.remote_breaks_answers = 1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_open_tags_sequence stimulus;
    if (!$cast(stimulus, super.create_sequence()))
      `uvm_fatal("stimulus", "not the one for open tags")
    stimulus.answers_early = 1;
    stimulus.settings = env.m_adapter_register_agent.driver;
    return stimulus;
  endfunction

  virtual function void check_phase(uvm_phase phase);
    super.check_phase(phase);
    if (!remote_fault.caught.is_on())
      `uvm_error("not_caught", {"expected ", REMOTE_FAULT, ", actual none"})
  endfunction
endclass

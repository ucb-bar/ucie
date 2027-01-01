// Answers arrive for the mailbox of software that don't come from the registers
// of the remote
class register_forged_answer_test extends register_base_test;
  `uvm_component_utils(register_forged_answer_test)

  local bit fills_tags = $urandom_range(1);

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.sends_spoiled_packets = 1;
    cfg.m_rdi_agent_cfg.sends_any_destination = 1;
  endfunction

  localparam int unsigned HIGHEST_THRESHOLD_PERCENT = 50;

  // With fewer consecutive timeouts the link would end before a tag is used
  // again
  virtual function void end_of_elaboration_phase(uvm_phase phase);
    super.end_of_elaboration_phase(phase);
    if (fills_tags || happens(HIGHEST_THRESHOLD_PERCENT))
      env.m_adapter_register_agent.driver.access_threshold = '1;
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_forged_answer_sequence stimulus =
        register_forged_answer_sequence::type_id::create("stimulus");
    stimulus.fills_tags = fills_tags;
    return stimulus;
  endfunction
endclass

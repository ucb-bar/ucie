// Answers arrive for a waiting request that don't come from the registers of
// the remote
class adapter_forged_answer_test extends adapter_spoiled_packet_test;
  `uvm_component_utils(adapter_forged_answer_test)

  local bit fills_tags = $urandom_range(1);

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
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

  protected virtual function adapter_base_sequence create_sequence();
    adapter_forged_answer_sequence stimulus =
        adapter_forged_answer_sequence::type_id::create("stimulus");
    stimulus.fills_tags = fills_tags;
    stimulus.shows_scenes = 1;
    return stimulus;
  endfunction
endclass

// Register requests of the Protocol Layer and of the remote are in the Adapter
// at the same time
class adapter_meeting_requests_test extends adapter_base_test;
  `uvm_component_utils(adapter_meeting_requests_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.gap_delay.set_range(0, 0);
    cfg.m_fdi_agent_cfg.gap_delay.set_range(0, 0);
  endfunction

  protected virtual function bit has_broken_requests();
    return 1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_meeting_requests_sequence stimulus =
        adapter_meeting_requests_sequence::type_id::create("stimulus");
    stimulus.writes_no_register = !cfg.plays_registers;
    return stimulus;
  endfunction
endclass

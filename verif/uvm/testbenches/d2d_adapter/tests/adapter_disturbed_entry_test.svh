// RDI leaves Active in the clocks in which both Adapters agree on Active
class adapter_disturbed_entry_test extends adapter_base_test;
  localparam int unsigned RESPONSE_MOST = 10;
  localparam int unsigned TRANSITION_MOST = 2;

  `uvm_component_utils(adapter_disturbed_entry_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Both sides are fast, so that most rounds hit the handshake
  protected virtual function void configure();
    super.configure();
    cfg.m_remote_agent_cfg.response_delay.set_range(0, RESPONSE_MOST);
    cfg.m_rdi_agent_cfg.transition_delay.set_range(0, TRANSITION_MOST);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_disturbed_entry_sequence::type_id::create("stimulus");
  endfunction
endclass

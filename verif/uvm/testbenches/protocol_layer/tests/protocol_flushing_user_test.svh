// User withdraws its waiting word each time the link goes down. No old word
// may be sent later, and a new word may arrive when none is waiting.
class protocol_flushing_user_test extends protocol_corner_test;
  `uvm_component_utils(protocol_flushing_user_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_protocol_user_agent_cfg.flush_percent = 100;
  endfunction
endclass

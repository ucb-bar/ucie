// Violates the spec, in which LinkError lasts at least 16 ms. Here LinkError
// ends before a slow transmitter has detected it.
class protocol_quick_linkerror_test extends protocol_robustness_test;
  `uvm_component_utils(protocol_quick_linkerror_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_fdi_agent_cfg.linkerror_residency = 0;
  endfunction

  protected virtual function protocol_base_sequence create_sequence();
    return protocol_quick_linkerror_sequence::type_id::create("stimulus");
  endfunction
endclass

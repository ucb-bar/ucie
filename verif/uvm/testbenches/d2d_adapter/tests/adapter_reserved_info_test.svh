// Remote sends requests with reserved bits set, also those of MsgInfo
class adapter_reserved_info_test extends adapter_base_test;
  `uvm_component_utils(adapter_reserved_info_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.sends_reserved_bits = 1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_reserved_info_sequence::type_id::create("stimulus");
  endfunction
endclass

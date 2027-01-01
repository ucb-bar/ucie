// Sends packets with a wrong parity, and messages to a destination that doesn't
// exist
class adapter_spoiled_packet_test extends adapter_base_test;
  `uvm_component_utils(adapter_spoiled_packet_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_fdi_agent_cfg.sends_spoiled_packets = 1;
    cfg.m_rdi_agent_cfg.sends_spoiled_packets = 1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_spoiled_packet_sequence::type_id::create("stimulus");
  endfunction
endclass

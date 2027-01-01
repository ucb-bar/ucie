// Fills every buffer that holds a request or its data with random bits.
// Software keeps the bus busy, so requests of the remote accumulate in the
// Adapter
class register_random_packet_test extends register_base_test;
  `uvm_component_utils(register_random_packet_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();
    cfg.m_remote_agent_cfg.request_returns_credit = 1;
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    return register_random_traffic_sequence::type_id::create("stimulus");
  endfunction
endclass

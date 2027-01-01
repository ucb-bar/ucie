// Software resets the link while its request waits behind other packets, with a
// timeout of a few clocks for the access
class adapter_canceled_request_test extends adapter_short_timeout_test;
  `uvm_component_utils(adapter_canceled_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_canceled_request_sequence stimulus =
        adapter_canceled_request_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.settings = env.m_adapter_register_agent.driver;
    stimulus.cfg = cfg;
    stimulus.timeout_cycles = timeout_cycles;
    return stimulus;
  endfunction
endclass

// Software writes a longer timeout after the Adapter has reported one, while
// the PHY is still entering LinkError
class adapter_extended_timeout_test extends adapter_timeout_test;
  `uvm_component_utils(adapter_extended_timeout_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function int unsigned choose_timeout(
      int unsigned by_default);
    return by_default;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_extended_timeout_sequence stimulus =
        adapter_extended_timeout_sequence::type_id::create("stimulus");
    stimulus.timeout = cfg.exchange_timeout;
    stimulus.clock_period = cfg.clock_period;
    stimulus.cfg = cfg;
    stimulus.settings = env.m_adapter_register_agent.driver;
    stimulus.timeout_cycles = timeout_cycles;
    return stimulus;
  endfunction
endclass

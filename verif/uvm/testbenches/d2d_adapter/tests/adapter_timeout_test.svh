// Remote omits one message, so the Adapter has to time out. The next Link
// has to come up
class adapter_timeout_test extends adapter_base_test;
  `uvm_component_utils(adapter_timeout_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();

    // Remote breaks this rule on purpose
    cfg.m_remote_agent_cfg.remote_may_be_late = 1;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_timeout_sequence stimulus =
        adapter_timeout_sequence::type_id::create("stimulus");
    stimulus.timeout = cfg.exchange_timeout;
    stimulus.clock_period = cfg.clock_period;
    return stimulus;
  endfunction
endclass

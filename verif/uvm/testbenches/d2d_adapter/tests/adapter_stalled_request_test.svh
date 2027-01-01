// Exit request can't leave while the remote prolongs the exchange
class adapter_stalled_request_test extends adapter_base_test;
  `uvm_component_utils(adapter_stalled_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function void configure();
    super.configure();

    // Remote breaks this rule on purpose
    cfg.m_remote_agent_cfg.remote_may_be_late = 1;
  endfunction

  // Those would also need the credits
  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_stalled_request_sequence stimulus =
        adapter_stalled_request_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.timeout = cfg.exchange_timeout;
    return stimulus;
  endfunction
endclass

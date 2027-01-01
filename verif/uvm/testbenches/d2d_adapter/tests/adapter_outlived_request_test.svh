// Our request is still open as both dies leave the state for another reason
class adapter_outlived_request_test extends adapter_base_test;
  localparam int unsigned LONGER_TIMEOUT = 4;

  `uvm_component_utils(adapter_outlived_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function int unsigned slow_percent();
    return 0;
  endfunction

  // Remote may still use registers as the link goes down
  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  protected virtual function void configure();
    super.configure();

    // Remote breaks this rule on purpose
    cfg.m_remote_agent_cfg.remote_may_be_late = 1;
  endfunction

  protected virtual function int unsigned choose_timeout(
      int unsigned by_default);
    return LONGER_TIMEOUT * by_default;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_outlived_request_sequence stimulus =
        adapter_outlived_request_sequence::type_id::create("stimulus");
    stimulus.timeout_cycles = timeout_cycles;
    stimulus.clock_period = cfg.clock_period;
    return stimulus;
  endfunction
endclass

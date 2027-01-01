// Link retrains while the Adapter waits for a message that never arrives
class adapter_retrained_wait_test extends adapter_timeout_test;
  localparam int unsigned LONGER_TIMEOUT = 4;

  `uvm_component_utils(adapter_retrained_wait_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Entry into Retrain counts as well, so it is short compared with the
  // timeout
  protected virtual function void configure();
    super.configure();
    cfg.m_rdi_agent_cfg.transition_delay.set_range(0, 0);
  endfunction

  protected virtual function int unsigned choose_timeout(
      int unsigned by_default);
    return LONGER_TIMEOUT * by_default;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_retrained_wait_sequence stimulus =
        adapter_retrained_wait_sequence::type_id::create("stimulus");
    stimulus.timeout = cfg.exchange_timeout;
    stimulus.clock_period = cfg.clock_period;
    return stimulus;
  endfunction
endclass

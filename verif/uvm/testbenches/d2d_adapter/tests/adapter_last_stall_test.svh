// Remote sends a Stall just before the timeout, once for each message that
// allows it, and never sends the message
class adapter_last_stall_test extends adapter_timeout_test;
  `uvm_component_utils(adapter_last_stall_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_last_stall_sequence stimulus =
        adapter_last_stall_sequence::type_id::create("stimulus");
    stimulus.timeout = cfg.exchange_timeout;
    stimulus.clock_period = cfg.clock_period;
    return stimulus;
  endfunction

  // Test waits for many timeouts
  protected virtual function int unsigned slow_percent();
    return 0;
  endfunction
endclass

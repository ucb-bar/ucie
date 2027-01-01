// Base class of the tests whose sequence keeps a request open while the state
// of the link changes
virtual class adapter_open_request_test extends adapter_outlived_request_test;
  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  pure virtual protected function adapter_open_request_sequence create_steps();

  protected virtual function adapter_base_sequence create_sequence();
    adapter_open_request_sequence steps = create_steps();
    steps.timeout_cycles = timeout_cycles;
    steps.clock_period = cfg.clock_period;
    steps.clock_reset_vif = clock_reset_vif;
    return steps;
  endfunction
endclass

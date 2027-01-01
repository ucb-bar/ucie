// Remote sends every kind of capability message in its Stall form, and each
// has to restart the wait for the advertisement
class adapter_stalled_exchange_test extends adapter_timeout_test;
  `uvm_component_utils(adapter_stalled_exchange_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_timeout_sequence stimulus;
    if (!$cast(stimulus, super.create_sequence()))
      `uvm_fatal("factory", "expected a sequence of timeouts")
    stimulus.stalls_exchange = 1;
    return stimulus;
  endfunction
endclass

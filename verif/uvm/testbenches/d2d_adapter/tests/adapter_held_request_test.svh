// Requests and advertisements that can never leave the Adapter
class adapter_held_request_test extends adapter_base_test;
  `uvm_component_utils(adapter_held_request_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function bit may_wait_for_ever();
    return 1;
  endfunction

  // Those would also need the credits and the wake
  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    adapter_held_request_sequence stimulus =
        adapter_held_request_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.timeout = cfg.handshake_timeout;
    return stimulus;
  endfunction
endclass

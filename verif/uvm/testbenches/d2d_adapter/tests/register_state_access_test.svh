// Remote accesses registers while the Link trains after LinkReset or
// Disabled, and the Protocol Layer after a refused power state
class register_state_access_test extends register_base_test;
  `uvm_component_utils(register_state_access_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Sequence has its own accesses
  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    return register_state_access_sequence::type_id::create("stimulus");
  endfunction
endclass

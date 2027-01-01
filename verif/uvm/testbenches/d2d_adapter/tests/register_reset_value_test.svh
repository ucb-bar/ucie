// Reads every register after a domain reset, over the bus and from the remote
class register_reset_value_test extends register_base_test;
  `uvm_component_utils(register_reset_value_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Sequence itself holds the training for the accesses of the remote
  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    return create_reset_value_sequence();
  endfunction
endclass

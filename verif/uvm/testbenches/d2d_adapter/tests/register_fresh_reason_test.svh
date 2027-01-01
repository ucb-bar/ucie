// Software clears the log of a timeout just as the next one occurs
class register_fresh_reason_test extends register_base_test;
  `uvm_component_utils(register_fresh_reason_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Both waits end at a clock that the sequence has measured
  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    return create_fresh_reason_sequence();
  endfunction
endclass

// Firmware sets the capabilities before and after software has written the
// target speed and width
class register_target_default_test extends register_base_test;
  `uvm_component_utils(register_target_default_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  // Link may only train once the sequence permits it
  protected virtual function bit has_training_accesses();
    return 0;
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    return create_target_default_sequence();
  endfunction
endclass

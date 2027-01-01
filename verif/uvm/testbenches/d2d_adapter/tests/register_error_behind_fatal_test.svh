// Error follows a fatal one, and its own pin has to be distinguished from
// the pin of the fatal error
class register_error_behind_fatal_test extends register_base_test;
  `uvm_component_utils(register_error_behind_fatal_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_error_behind_fatal_sequence stimulus =
        register_error_behind_fatal_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass

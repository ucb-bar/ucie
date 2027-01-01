// Fatal error occurs as LinkError ends, and still has to show on its pin
class register_exit_error_test extends register_base_test;
  `uvm_component_utils(register_exit_error_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_exit_error_sequence stimulus =
        register_exit_error_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass

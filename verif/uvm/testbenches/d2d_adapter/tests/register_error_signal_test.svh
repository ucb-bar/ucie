// Each error occurs, and has to show only on the pin that software selected for
// it, or on none
class register_error_signal_test extends register_base_test;
  `uvm_component_utils(register_error_signal_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_error_signal_sequence stimulus =
        register_error_signal_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass

// The Protocol Layer requests an exit while the PHY leaves LinkError on its own
class register_reset_in_error_test extends register_base_test;
  `uvm_component_utils(register_reset_in_error_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_reset_in_error_sequence stimulus =
        register_reset_in_error_sequence::type_id::create("stimulus");
    stimulus.clock_period = cfg.clock_period;
    return stimulus;
  endfunction
endclass

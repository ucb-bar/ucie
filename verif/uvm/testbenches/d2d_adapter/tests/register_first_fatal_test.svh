// Several errors occur, and the registers have to keep naming the first one
class register_first_fatal_test extends register_base_test;
  `uvm_component_utils(register_first_fatal_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_first_fatal_sequence stimulus =
        register_first_fatal_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass

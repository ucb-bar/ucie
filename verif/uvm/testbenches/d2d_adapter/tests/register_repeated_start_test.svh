// Software requests a repair without a pause, in every state of the link
class register_repeated_start_test extends register_base_test;
  `uvm_component_utils(register_repeated_start_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_repeated_start_sequence stimulus =
        register_repeated_start_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass

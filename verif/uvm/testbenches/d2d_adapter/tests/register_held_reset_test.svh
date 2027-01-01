// Remote accesses registers while software holds them in reset
class register_held_reset_test extends register_base_test;
  `uvm_component_utils(register_held_reset_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_held_reset_sequence stimulus =
        register_held_reset_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.timeout_cycles = timeout_cycles;
    return stimulus;
  endfunction
endclass

// Software reads the training bit of Link Status in the states that the PHY
// usually leaves quickly
class register_training_read_test extends register_base_test;
  `uvm_component_utils(register_training_read_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_training_read_sequence stimulus =
        register_training_read_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass

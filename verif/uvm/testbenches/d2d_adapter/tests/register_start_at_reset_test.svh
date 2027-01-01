// Software requests a repair while a reset of the controller ends the earlier
// one
class register_start_at_reset_test extends register_base_test;
  `uvm_component_utils(register_start_at_reset_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_start_at_reset_sequence stimulus =
        register_start_at_reset_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    if (!uvm_config_db #(virtual training_state_if)::get(
            this, "", "training_states", stimulus.training_state_vif))
      `uvm_fatal("no_interface", "no training_state_if named training_states")
    return stimulus;
  endfunction
endclass

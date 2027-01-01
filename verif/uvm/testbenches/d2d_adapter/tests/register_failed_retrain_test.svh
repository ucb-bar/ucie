// Software reads Link Status after the PHY has abandoned a Retrain that RDI
// still shows
class register_failed_retrain_test extends register_base_test;
  `uvm_component_utils(register_failed_retrain_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_failed_retrain_sequence stimulus =
        register_failed_retrain_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass

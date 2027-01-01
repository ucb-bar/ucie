// Software reads the status during a Retrain in which FDI returns last
class register_slow_retrain_test extends register_base_test;
  `uvm_component_utils(register_slow_retrain_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_slow_retrain_sequence stimulus =
        register_slow_retrain_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    stimulus.link_checker = env.link_checker;
    return stimulus;
  endfunction
endclass

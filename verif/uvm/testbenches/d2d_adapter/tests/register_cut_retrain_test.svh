// Link degrades in a Retrain and ends, or software has made it narrower
class register_cut_retrain_test extends register_base_test;
  `uvm_component_utils(register_cut_retrain_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_cut_retrain_sequence stimulus =
        register_cut_retrain_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass

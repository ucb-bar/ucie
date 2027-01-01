// PHY retrains a new Link while the capabilities are exchanged and
// software reads the result
class register_cut_exchange_test extends register_base_test;
  `uvm_component_utils(register_cut_exchange_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_cut_exchange_sequence stimulus =
        register_cut_exchange_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass

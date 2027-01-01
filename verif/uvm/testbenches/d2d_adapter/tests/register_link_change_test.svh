// Link degrades and recovers, and the registers have to show its speed and
// width
class register_link_change_test extends register_base_test;
  `uvm_component_utils(register_link_change_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_link_change_sequence stimulus =
        register_link_change_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass

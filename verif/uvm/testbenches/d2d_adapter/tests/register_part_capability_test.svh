// Software describes the PHY in the vendor register, which the remote must not
// change, and the PHY capability has to follow
class register_part_capability_test extends register_base_test;
  `uvm_component_utils(register_part_capability_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_part_capability_sequence stimulus =
        register_part_capability_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass

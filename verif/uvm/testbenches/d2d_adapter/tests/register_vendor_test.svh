// Accesses the registers that the spec leaves to the vendor
class register_vendor_test extends register_base_test;
  `uvm_component_utils(register_vendor_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_vendor_sequence stimulus =
        register_vendor_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    return stimulus;
  endfunction
endclass

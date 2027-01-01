// The PHY reports each sideband fault, and every side tries to write the
// register that shows them
class register_sideband_fault_test extends register_base_test;
  `uvm_component_utils(register_sideband_fault_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_sideband_fault_sequence stimulus =
        register_sideband_fault_sequence::type_id::create("stimulus");
    stimulus.clock_reset_vif = clock_reset_vif;
    if (!uvm_config_db #(virtual phy_fault_if)::get(this, "", "phy_faults",
                                                   stimulus.phy_fault_vif))
      `uvm_fatal("no_interface", "no phy_fault_if named phy_faults")
    return stimulus;
  endfunction
endclass

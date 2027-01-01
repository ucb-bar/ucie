// Software writes the settings for the PHY in the registers of the spec, and
// the PHY has to receive them
class register_phy_setting_test extends register_base_test;
  `uvm_component_utils(register_phy_setting_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    return create_phy_setting_sequence();
  endfunction
endclass

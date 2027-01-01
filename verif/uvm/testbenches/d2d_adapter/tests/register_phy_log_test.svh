// The PHY reports results and errors of its training, and software reads them
// in the registers
class register_phy_log_test extends register_base_test;
  `uvm_component_utils(register_phy_log_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function register_base_sequence create_register_sequence();
    register_phy_log_sequence::expect_each();
    return create_phy_log_sequence();
  endfunction
endclass

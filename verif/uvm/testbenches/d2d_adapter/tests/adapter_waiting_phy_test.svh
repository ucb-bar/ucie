// PHY keeps pl_trdy low after a stall until it samples lp_irdy, which the
// spec permits
class adapter_waiting_phy_test extends adapter_base_test;
  `uvm_component_utils(adapter_waiting_phy_test)

  function new(string name, uvm_component parent);
    super.new(name, parent);
  endfunction

  protected virtual function adapter_base_sequence create_sequence();
    return adapter_waiting_phy_sequence::type_id::create("stimulus");
  endfunction
endclass
